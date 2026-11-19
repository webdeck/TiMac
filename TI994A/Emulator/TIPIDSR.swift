//
//  TIPIDSR.swift
//  TI994A
//
//  Created by Mike Riccio on 7/18/24.
//

import Foundation
import Logging
import NWWebSocket
import Network
import DequeModule

// Derived from: https://github.com/mamedev/mame/blob/master/src/devices/bus/ti99/peb/tipi.cpp
// license:LGPL-2.1+
// copyright-holders:Michael Zapf
/****************************************************************************

    TIPI adapter card
    designed and realized by Matthew Splett (aka jedimatt42), Peter and others

    The TIPI system (pronouced "tipee") is an expansion for the TI-99/4A and
    other computers of this family. It consists of a Raspberry Pi computer
    attached to an adapter card that fits into the PEB (Peripheral Expansion
    Box) or to the console side connector.

    The adapter card provides an interface between the TI system and the
    Raspberry Pi, in particular for exchanging files. More than that, features
    of the Raspberry like network connectivity, may be offered to the TI
    system.

    The general concept is that there is a set of memory-mapped ports between
    the TI and the Raspberry Pi.

    0x5ff9 (RC):  PI Control Signal (input from RPi)
    0x5ffb (RD):  PI Data (input)
    0x5ffd (TC):  TI Control Signal (output to RPi)
    0x5fff (TD):  TI Data (output)

    CRU map
    -------
    1x00: Activate the card and its ROM  (x=0...f)
    1x02: Send RESET to Raspberry Pi

    TI-TIPI protocol [2]
    --------------------

       Byte layer protocol
       ----------------
       Reset-sync:
          TI: rs -> TC            rs = f1
          PI: (TC==rs) rs -> RC
          PIemu: (TC==rs) rs -> RC; (mode==sync) send("SYNC")

       Write-byte(byte):
          TI: byte -> TD
              wb   -> TC          wb = 02 / 03 (alternating)
          PI: (TC==wb) send (TD); (TC) -> RC
          PIemu: (TC==wb) q.append(TD); (TC) -> RC


       byte=Read-byte:
          TI: rb -> TC            rb = 06 / 07 (alternating)
              (RC==rb) return (RD)
          PI: (TC==rb) byte -> RD; (TC) -> RC
          PIemu: (TC==rb) (q.length > 0) q.pop -> RD; (TC) -> RC

       Message layer protocol
       ----------------------
       Send-message(c1,c2,...,cn), n = (n1<<8)+n2:
          Write-byte(n1)
          Write-byte(n2)
          for i=1..n: Write-byte(c[i])

       (c1,...cn) = Receive-message:
          n1=Read-byte
          n2=Read-byte
          for i=1..(n1<<8)+n2: c[i] = Read-byte

       Communication layer protocol
       ----------------------------
       Communication:
          Reset-sync
          Send-message(ms)
          rm = Receive-message

       Emulation adaptation
       --------------------
       Send-messageEmu(c1,c2,...,cn), n = (n1<<8)+n2:
          Write-byte(n1)
          Write-byte(n2)
          for i=1..n: Write-byte(c[i])
          send(q.content)


    Raspberry connection
    --------------------
    The good thing in terms of emulation is that the Raspberry Pi is completely
    outside of the emulation. It allows for connecting via a WebSocket, which
    is especially provided for emulators. In the real machine, the Raspberry Pi
    gets the data from the adapter card.

    It is recommended to run a virtual Raspberry Pi as a QEMU image. An image
    is available on the TIPI website.

    The connection is specified by -conn rpi.<hostname>[:<port>],
    like "-conn rpi.localhost" or "-conn rpi.some.host.net"

    This will create a file in the current directory of that name, which is
    a side effect of the MAME image handling. The port default is 9901.


    Mouse support
    -------------
    The websocket server accepts messages for mouse movements and button actions
    from the mouse input of the connected emulator. However, in MAME, mouse
    input is only available if there is a proper mouse device, like the busmouse
    or the Mechatronics mouse. Hence, we cannot send any mouse input to the
    Raspberry without one of these mice connected.

    However, if a mouse is connected to the real or virtual Raspberry Pi,
    the mouse operations can be polled from the Raspberry in the
    intended way.

    Logging
    -------
    Since we use a background thread for the websocket client, and logging
    is not thread-safe, log output may look broken at some times (in particular
    when setting the LOG_PORTS flag).


    Michael Zapf
    March 20222

    References

    [1] TIPI description on Github: https://github.com/jedimatt42/tipi
    [2] TIPI Protocol: https://github.com/jedimatt42/tipi/wiki/TIPI-Protocol

*****************************************************************************/
    

class TIPIDSR : DSRMemoryPool, WebSocketConnectionDelegate {
    static let cruAddress: UInt16 = 0x0800
    static let dsrFilename: String = "tipi"
    static var tipiAddress: String = SettingsModel.getTIPIAddress()
    
    static var debug: Bool = SettingsModel.getDebugTIPI()
    
    private var readControl: UInt8 = 0x00
    private var readData: UInt8 = 0x00
    private var writeControl: UInt8 = 0x00
    private var writeData: UInt8 = 0x00
    private var pendingRead = false
    private var syncMode = true
    private var messageIndex = 0
    private var messageLength = 0
    private var messageBuffer: [UInt8]? = nil
    private var readBuffer: Deque<UInt8> = []
    
    private let connectionLock = NSRecursiveLock()
    private var connection: TIPIWebSocketConnection? = nil
    private var connecting = false
    private var connected = false
    private var connectionViable = false
    private var connectionAttempts = 0
    private let maxConnectionAttempts = 5
    
    private static let portAddressMask: UInt16 =        0x1ff8
    private static let piControlSignalAddr: UInt16 =    0x1ff9  // RCIN -  RPi control signal input from Pi
    private static let piDataAddr: UInt16 =             0x1ffb  // RDIN -  RPi data input from Pi
    private static let tiControlSignalAddr: UInt16 =    0x1ffd  // TCOUT - TI control signal output to Pi
    private static let tiDataAddr: UInt16 =             0x1fff  // TDOUT - TI data output to Pi
    
    private static let controlWriteByteA: UInt8 =    0x02
    private static let controlWriteByteB: UInt8 =    0x03
    private static let controlReadByteA: UInt8 =     0x06
    private static let controlReadByteB: UInt8 =     0x07
    private static let controlReset: UInt8 =         0xf1

    /// When the TI last sent a message byte to the Pi, and last took one from it, in
    /// `DispatchTime` uptime nanoseconds (0 = never). Written on the CPU thread and read by the
    /// menu bar light on the main thread without a lock, like `MyarcHFDC.driveActivity`.
    /// Real time, not emulated: the TIPI is a network device, and the HFDC's scheduler only
    /// runs while that card is enabled.
    private(set) var lastSendTime: UInt64 = 0
    private(set) var lastReceiveTime: UInt64 = 0

    /// Connected to the TIPI's WebSocket with a viable path (read without the lock).
    var isConnected: Bool { return connected && connectionViable }

    
    init() {
        super.init(cruAddress: Self.cruAddress)
        if (!loadBIOSFile(name: Self.dsrFilename, count: DSRMemoryPool.dsrMemorySize)) {
            fatalError("Missing TIPI DSR ROM: \(Self.dsrFilename)")
        }
        
        isEnabled = SettingsModel.getTIPIEnabled()
        if (isEnabled) {
            connectToTIPI()
        }
    }
    
    override func enable() {
        reconnectToTIPI()
        super.enable()
    }
    
    override func disable() {
        disconnectTIPI()
        super.disable()
    }
    
    static func setTIPIAddress(_ address: String) {
        if (address != tipiAddress) {
            tipiAddress = address
            if let dsr = MemoryBus.shared.getDSRfor(cruAddress: Self.cruAddress) {
                if (dsr.isEnabled) {
                    // Force a reconnect
                    dsr.isEnabled = false
                    dsr.isEnabled = true
                }
            }
        }
    }
        
    
    // MARK: CRU Operations
    
    override func readCRUBit(_ cruAddress: UInt16) -> Bool? {
        // No bits to read
        return nil
    }
    
    override func writeCRUBit(_ cruAddress: UInt16, _ bit: Bool) {
        // Only bit is bit 1 which sends reset
        if (cruAddress == UInt16(0x0001) && bit) {
            sendMessage(string: "RESET")
        }
    }


    // MARK: Memory Operations
    
    override func getByte(_ address: UInt16) -> UInt8 {
        let addr = address & 0x1fff
        if ((addr & Self.portAddressMask) == Self.portAddressMask) {
            if ((addr & 0x0005) == 0x0001) {
                var result: UInt8 = 0x00
                connectionLock.withLock {
                    if ((addr & 0x0002) != 0) {
                        if (Self.debug) {
                            print("TIPIDSR: readData: \(readData.hex())")
                        }
                        result = readData
                    } else {
                        if (Self.debug) {
                            print("TIPIDSR: readControl: \(readControl.hex())")
                        }
                        result = readControl
                    }
                }
                return result
            }
        }

        return super.getByte(addr)
    }
    
    override func getWord(_ address: UInt16) -> UInt16 {
        let addr = address & 0x1ffe
        if ((addr & Self.portAddressMask) == Self.portAddressMask) {
            let msb: UInt16 = UInt16(getByte(addr))
            let lsb: UInt16 = UInt16(getByte(addr.addingReportingOverflow(UInt16(0x0001)).partialValue))
            return (msb << 8) | lsb
        }
        else {
            return super.getWord(addr)
        }
    }
    
    override func setByte(_ address: UInt16, _ value: UInt8) {
        let addr = address & 0x1fff
        if ((addr & Self.portAddressMask) == Self.portAddressMask) {
            if ((addr & 0x0001) != 0) {
                connectionLock.withLock {
                    if ((addr & 0x0002) != 0) {
                        writeData = value
                    } else {
                        setWriteControl(value)
                    }
                }
            }
        }
    }
    
    override func setWord(_ address: UInt16, _ value: UInt16) {
        let addr = address & 0x1ffe
        if ((addr & Self.portAddressMask) == Self.portAddressMask) {
            let msb: UInt8 = UInt8((value & 0xff00) >> 8)
            let lsb: UInt8 = UInt8(value & 0x00ff)
            setByte(addr, msb)
            setByte(addr.addingReportingOverflow(UInt16(0x0001)).partialValue, lsb)
        }
    }
    

    // MARK: Managing Connection to TIPI
    
    private func connectToTIPI() {
        connectionLock.withLock {
            if (connected || connecting || connectionViable) {
                return
            }
            
            connected = false
            connecting = true
            connectionViable = false
        }
        
        if let tipiURL = URL(string: Self.tipiAddress) {
            print("TIPIDSR: connecting to \(tipiURL)")
            let c = TIPIWebSocketConnection(url: tipiURL, connectAutomatically: true)
            connection = c
            c.delegate = self
        }
        else {
            print("TIPIDSR: Invalid connection address: \(Self.tipiAddress)")
            isEnabled = false
        }
    }
    
    private func disconnectTIPI() {
        let oldConnection = connection
        
        connectionLock.withLock {
            connection = nil
        }
        
        if let c = oldConnection {
            DispatchQueue.main.async() {
                print("TIPIDSR: Closing connection")
                c.disconnect(closeCode: .protocolCode(.goingAway))
            }
        }
    }
    
    private func reconnectToTIPI() {
        let oldConnection = connection
        
        connectionLock.withLock {
            if (connected || connecting) {
                return
            }
            if (connectionAttempts > maxConnectionAttempts) {
                isEnabled = false
                print("TIPIDSR: Too many connection failures - aborting")
                return
            }
            
            connected = false
            connecting = false
            connectionViable = false
            connectionAttempts += 1
            connection = nil
        }
        
        if let c = oldConnection {
            print("TIPIDSR: Closing connection")
            c.disconnect(closeCode: .protocolCode(.goingAway))
        }
    
        DispatchQueue.main.asyncAfter(deadline: .now() + DispatchTimeInterval.seconds(connectionAttempts)) {
            self.connectToTIPI()
        }
    }
    
    private func isActiveConnection(_ connection: WebSocketConnection) -> Bool {
        if let c = self.connection {
            if let c2 = connection as? TIPIWebSocketConnection {
                return (c == c2)
            }
        }
        return false
    }
        
    
    // MARK: Sending Messages to TIPI
    
    private func sendMessage(string: String) {
        if (Self.debug) {
            print("TIPIDSR: sendMessage \(string)")
        }
        if let s = connection {
            if (connectionViable) {
                s.send(string: string)
            }
        }
    }
    
    private func sendMessage(data: Data) {
        if (Self.debug) {
            print("TIPIDSR: sendMessage \(data)")
        }
        if let s = connection {
            if (connectionViable) {
                s.send(data: data)
            }
        }
    }

    
    /*
        Process the command submitted to the TC register.
        The TSRSET only sends a sync to the Pi in sync mode; the current TIPI
        implementation normally uses the async mode.

        Apart from that, TSRSET resets the pointers in preparation of getting a
        received message or composing a message to be sent.

        TSWB: Write a byte. Instead of sending single bytes, the message is composed
              in an array and sent when it is complete.
        TSRB: Read a byte. This requires a message to be available in the input
              queue. If the queue is empty, the read operation is not acknowledged.
              This is done in webSocketDidReceiveMessage.
    */
    private func setWriteControl(_ data: UInt8) {
        connectionLock.withLock {
            if (writeControl == data) {
                return;
            }
            writeControl = data
            
            if (writeControl == Self.controlReset) {
                if (Self.debug) {
                    print("TIPIDSR: RESET")
                }
                readControl = writeControl
                writeControl = 0
                messageIndex = -2
                if (syncMode) {
                    sendMessage(string: "SYNC")
                }
            }
            else if (writeControl == Self.controlWriteByteA || writeControl == Self.controlWriteByteB) {
                if (messageIndex == -2) {
                    messageLength = Int(writeData) << 8
                }
                else if (messageIndex == -1) {
                    messageLength |= Int(writeData)
                    messageBuffer = Array(repeating: UInt8(0x00), count: messageLength)
                }
                else {
                    if (messageBuffer != nil) {
                        messageBuffer![messageIndex] = writeData
                    } else {
                        print("TIPIDSR: writeByte(\(writeData.hex())): messageBuffer is nil - messageIndex = \(messageIndex)")
                    }
                }
                
                messageIndex += 1
                lastSendTime = DispatchTime.now().uptimeNanoseconds

                if (messageIndex == messageLength) {
                    if let mb = messageBuffer {
                        sendMessage(data: Data(mb))
                        messageBuffer = nil
                    } else {
                        print("TIPIDSR: writeByte(\(writeData.hex())): messageBuffer is nil - messageIndex == messageLength \(messageIndex)")
                    }
                }
                
                readControl = writeControl
            }
            else if (writeControl == Self.controlReadByteA || writeControl == Self.controlReadByteB) {
                if let data = readBuffer.popFirst() {
                    readControl = writeControl
                    readData = data
                    lastReceiveTime = DispatchTime.now().uptimeNanoseconds
                }
                else {
                    pendingRead = true
                }
            }
        }
    }
    
    private func checkForPendingRead() {
        connectionLock.withLock {
            if (pendingRead) {
                if let d = readBuffer.popFirst() {
                    readControl = writeControl
                    readData = d
                    pendingRead = false
                    lastReceiveTime = DispatchTime.now().uptimeNanoseconds
                }
            }
        }
    }
    
    
    // MARK: WebSocket callbacks
    
    func webSocketDidConnect(connection: WebSocketConnection) {
        // Respond to a WebSocket connection event
        if (isActiveConnection(connection)) {
            print("TIPIDSR: webSocketDidConnect")
            connectionLock.withLock {
                connected = true
                connecting = false
                connectionAttempts = 0
            }
        }
    }

    func webSocketDidDisconnect(connection: WebSocketConnection,
                                closeCode: NWProtocolWebSocket.CloseCode, reason: Data?) {
        // Respond to a WebSocket disconnection event
        if (isActiveConnection(connection)) {
            print("TIPIDSR: webSocketDidDisconnect")
            connectionLock.withLock {
                connected = false
                connecting = false
                connectionViable = false
            }
            reconnectToTIPI()
        }
    }

    func webSocketViabilityDidChange(connection: WebSocketConnection, isViable: Bool) {
        // Respond to a WebSocket connection viability change event
        if (isActiveConnection(connection)) {
            print("TIPIDSR: webSocketViabilityDidChange: isViable=\(isViable)")
            connectionLock.withLock {
                connectionViable = isViable
            }
            if (!isViable) {
                reconnectToTIPI()
            }
        }
    }

    func webSocketDidAttemptBetterPathMigration(result: Result<WebSocketConnection, NWError>) {
        // Respond to when a WebSocket connection migrates to a better network path
        // (e.g. A device moves from a cellular connection to a Wi-Fi connection)
        print("TIPIDSR: webSocketDidAttemptBetterPathMigration")
    }

    func webSocketDidReceiveError(connection: WebSocketConnection, error: NWError) {
        // Respond to a WebSocket error event
        if (isActiveConnection(connection)) {
            print("TIPIDSR: webSocketDidReceiveError: \(error)")
            connectionLock.withLock {
                connected = false
                connecting = false
                connectionViable = false
            }
            reconnectToTIPI()
        }
    }

    func webSocketDidReceivePong(connection: WebSocketConnection) {
        // Respond to a WebSocket connection receiving a Pong from the peer
        print("TIPIDSR: webSocketDidReceivePong")
    }

    func webSocketDidReceiveMessage(connection: WebSocketConnection, string: String) {
        // Respond to a WebSocket connection receiving a `String` message
        if (isActiveConnection(connection)) {
            if (Self.debug) {
                print("TIPIDSR: webSocketDidReceiveMessage: \(string)")
            }
            connectionLock.withLock {
                if (string.starts(with: "RD=")) {
                    if let value = Int(string.dropFirst(3)) {
                        readBuffer.append(UInt8(value & 0xff))
                        checkForPendingRead()
                    }
                }
                else if (string.starts(with: "RC=")) {
                    if let value = Int(string.dropFirst(3)) {
                        readControl = UInt8(value & 0xff)
                    }
                }
                else if (string.starts(with: "ASYNC")) {
                    syncMode = false
                }
            }
        }
    }

    func webSocketDidReceiveMessage(connection: WebSocketConnection, data: Data) {
        // Respond to a WebSocket connection receiving a binary `Data` message
        if (isActiveConnection(connection)) {
            if (Self.debug) {
                print("TIPIDSR: webSocketDidReceiveMessage: \(data)")
            }
            connectionLock.withLock {
                readBuffer.append(UInt8((data.count >> 8) & 0xff))
                readBuffer.append(UInt8(data.count & 0xff))
                for i in 0..<data.count {
                    readBuffer.append(UInt8(data[i]))
                }
            
                checkForPendingRead()
            }
        }
    }
}


class TIPIWebSocketConnection: NWWebSocket, Equatable {
    let uuid = UUID()

    static func == (lhs: TIPIWebSocketConnection, rhs: TIPIWebSocketConnection) -> Bool {
        return (lhs.uuid == rhs.uuid)
    }
}
