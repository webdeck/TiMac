//
//  HexbusInterface.swift
//  TiMac
//
//  TI's Hexbus Interface (PHP1300) for the TI-99/4A, CRU >1700: a bus controller chip behind CRU bits, and an 8K DSR.
//  Not in MAME. From TI's DSR source listing (September 19, 1983) and the chip's data sheet in TI's Hex-Bus
//  specifications. See docs/hx5102.md.
//

import Foundation


final class HexbusInterface: DSRMemoryPool {
    static let cruBase: UInt16 = 0x1700

    /// The chip, whose own handshake isn't a nibble to take
    private final class Chip: HexbusController {
        var bavFell: () -> Void = {}

        override func busChanged(_ bus: Hexbus) {
            let wasBAVLow = controller.isBAVLow
            super.busChanged(bus)
            if (controller.isBAVLow && !wasBAVLow) { bavFell() }
        }

        var status: UInt8 {
            let state: UInt8 = controller.hasMessageStarted ? 0x0c : controller.hasInterrupt ? 0x08
                : controller.isDisabled || controller.isInhibited ? 0x04 : 0
            return state | (controller.isBAVLow ? 0x02 : 0) | (controller.isHSKLow ? 0x01 : 0)
        }

        func write(_ nibble: UInt8, toControl: Bool) {
            guard toControl else {
                controller.transmit = nibble << 4
                return
            }
            writeControl(nibble << 4)
            if (nibble & 1 != 0) {
                controller.hasMessageStarted = false
            } else {
                controller.isAnswering = false
            }
        }
    }

    struct SavedState: Codable {
        fileprivate var latch: UInt8, hasServiceRequest: Bool, controller: HexbusController.Registers, ownLines: UInt8
    }

    let hexbus = Hexbus()
    private let chip = Chip()
    private var rom = [UInt8](repeating: 0xff, count: dsrMemorySize)
    private(set) var hasROM = false
    /// CRU bits 0-7: 1-4 the nibble, 5 selects control and status, 6 the chip's strobe (low), 7 the interrupt enable
    private var latch: UInt8 = 0
    /// A device pulled BAV* low while interrupts were enabled
    private var hasServiceRequest = false {
        didSet {
            if (hasServiceRequest != oldValue) { TMS9901CRU.shared.setPeripheralInterrupt(.hexbus, asserted: hasServiceRequest) }
        }
    }

    init() {
        super.init(cruAddress: Self.cruBase / 2)
        isEnabled = false
        hexbus.connect(chip)
        chip.bavFell = { [unowned self] in if (latch & 0x80 != 0) { hasServiceRequest = true } }
    }

    override func resetCard() {
        latch = 0
        hasServiceRequest = false
        chip.controller = HexbusController.Registers()
        chip.releaseLines()
    }

    override func disable() { resetCard() }


    // MARK: ROM

    func loadROM() {
        let data = BIOSStore.shared.data(.hexbusDSR)
        hasROM = data?.count == Self.dsrMemorySize
        if let data, hasROM { rom = Array(data) }
    }

    override func dsrImageByte(_ offset: Int) -> UInt8 { rom[offset & 0x1fff] }
    override func getWord(_ address: UInt16) -> UInt16 {
        let offset = Int(address & 0x1ffe)
        return UInt16(rom[offset]) << 8 | UInt16(rom[offset + 1])
    }
    override func getByte(_ address: UInt16) -> UInt8 { rom[Int(address & 0x1fff)] }


    // MARK: CRU

    override func cruBitName(_ bit: Int) -> String? {
        switch bit {
        case 0: return "card select (ROM at >4000); read: service request"
        case 1...4: return "Hexbus controller data \(bit - 1)"
        case 5: return "Hexbus controller register: 1 control and status, 0 data"
        case 6: return "Hexbus controller strobe (active low)"
        case 7: return "interrupt enable"
        default: return nil
        }
    }

    override func readCRUBit(_ cruAddress: UInt16) -> Bool? {
        let bit = cruAddress & 0x7f
        switch bit {
        case 0: return hasServiceRequest
        case 1...4: return (latch & 0x20 != 0 ? chip.status : chip.controller.received) & (1 << (bit - 1)) != 0
        case 5...7: return latch & (1 << bit) != 0
        default: return nil
        }
    }

    override func writeCRUBit(_ cruAddress: UInt16, _ value: Bool) {
        let bit = cruAddress & 0x7f
        guard bit < 8 else { return }
        let wasStrobed = latch & 0x40 == 0
        latch = value ? latch | 1 << bit : latch & ~(1 << bit)
        // The chip takes a nibble as the strobe ends
        if (bit == 6 && value && wasStrobed) { chip.write(latch >> 1 & 0x0f, toControl: latch & 0x20 != 0) }
        if (bit == 7 && !value) { hasServiceRequest = false }
    }


    // MARK: Saved state

    var savedState: SavedState {
        SavedState(latch: latch, hasServiceRequest: hasServiceRequest, controller: chip.controller, ownLines: chip.ownLines)
    }

    func restore(_ state: SavedState) {
        latch = state.latch
        chip.restoreLines(state.ownLines)
        chip.controller = state.controller
        hasServiceRequest = state.hasServiceRequest
    }
}
