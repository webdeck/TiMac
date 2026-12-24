import Foundation

func check(_ isOK: Bool, _ message: String, line: Int = #line) {
    if (!isOK) { print("FAIL line \(line): \(message)"); exit(1) }
}

func insertBlank(_ drive: FloppyDrive) {
    drive.insert(FloppyImage(tracks: drive.tracks, heads: 2, formFactor: FloppyImage.ff525), format: HFEFormat(), readOnly: false)
}

// MARK: The 8272A

let scheduler = EmulatedScheduler()
let drive = FloppyDrive(scheduler: scheduler, driveType: .drive525DD)
let fdc = I8272A(scheduler: scheduler)
var irq = false, drq = false
fdc.irqCallback = { irq = $0 }
fdc.drqCallback = { drq = $0 }
insertBlank(drive)
drive.monW(0)
fdc.setFloppy(drive)

/// Runs a command: its bytes, the host's data as the chip asks for it. Returns the result and what was read.
func run(_ command: [UInt8], sending data: [UInt8] = []) -> (result: [UInt8], data: [UInt8]) {
    for byte in command {
        check(fdc.status() & 0xc0 == 0x80, "ready for a command")
        fdc.writeData(byte)
    }
    var sent = 0, received: [UInt8] = []
    let isRead = command[0] & 0x1f == 0x06
    let limit = scheduler.now + .seconds(3)
    // Busy, and not yet with a result
    while (fdc.status() & 0xd0 == 0x10 || fdc.status() & 0x30 == 0x30) {
        scheduler.advance(by: 1000)
        check(scheduler.now < limit, "command >\(command[0].hex()) ends")
        guard drq else { continue }
        if (isRead) { received.append(fdc.readDMA()) } else {
            fdc.writeDMA(sent < data.count ? data[sent] : 0)
            sent += 1
        }
    }
    var result: [UInt8] = []
    while (fdc.status() & 0xd0 == 0xd0) { result.append(fdc.readData()) }
    return (result, received)
}

fdc.setReset(true)
fdc.setReset(false)
scheduler.advance(by: .msec(1))
check(irq, "an interrupt after a reset")
for unit in 0..<4 { check(run([0x08]).result == [0xc0 | UInt8(unit), 0], "ready change of drive \(unit)") }
check(run([0x08]).result == [0x80], "no more interrupts")
_ = run([0x03, 0xdf, 0x02])

for (name, mfm, gap, sectors) in [("FM", UInt8(0), UInt8(0x16), UInt8(9)), ("MFM", 0x40, 0x20, 18)] {
    for head in 0..<2 as Range<UInt8> {
        let h = head << 2
        let ids = (0..<sectors).flatMap { sector -> [UInt8] in [0, head, sector, 1] }
        check(run([0x0d | mfm, h, 1, sectors, gap, 0xe5], sending: ids).result[0..<3] == [h, 0, 0], "\(name) format")
        check(run([0x0a | mfm, h]).result[0..<3] == [h, 0, 0], "\(name) read ID")
        let blank = run([0x06 | mfm, h, 0, head, 3, 1, 3, 0x0a, 0xff])
        check(blank.data == [UInt8](repeating: 0xe5, count: 256), "\(name) formatted data")
        check(blank.result == [0x40 | h, 0x80, 0, 0, head, 3, 1], "\(name) read result \(blank.result)")
        let sector = (0..<256).map { UInt8($0) ^ 0xa1 }
        check(run([0x05 | mfm, h, 0, head, 3, 1, 3, 0x0a, 0xff], sending: sector).result[0..<3] == [0x40 | h, 0x80, 0], "\(name) write")
        check(run([0x11 | mfm, h, 0, head, 3, 1, 3, 0x0a, 1], sending: sector).result[2] == 0x08, "\(name) scan of the same data")
        check(run([0x11 | mfm, h, 0, head, 4, 1, 4, 0x0a, 1], sending: sector).result[2] == 0x04, "\(name) scan of other data")
        let both = run([0x06 | mfm, h, 0, head, 2, 1, 4, 0x0a, 0xff])
        check(both.data == blank.data + sector + blank.data, "\(name) read of three sectors")
        check(run([0x06 | mfm, h, 0, head, 60, 1, 60, 0x0a, 0xff]).result[0..<3] == [0x40 | h, 0x04, 0], "\(name) missing sector")
        check(run([0x06 | (mfm ^ 0x40), h, 0, head, 3, 1, 3, 0x0a, 0xff]).result[1] == 0x01, "\(name) disk, wrong density")
    }
}
// Disk Manager 3 leaves a volume record with 40 sectors a track after formatting through the Hexbus Interface
do {
    var dump = [UInt8](repeating: 0xe5, count: 2 * 40 * 16 * 256)
    dump.replaceSubrange(10..<20, with: [5, 0, 40, 0x44, 0x53, 0x4b, 0x20, 40, 2, 2])
    let format = TI99SectorDumpFormat()
    let image = FloppyDrive.loadImage(ImageBytes(dump), format: format, driveType: .drive525DD)!
    var saved = ImageBytes()
    check(format.save(&saved, variants: FloppyDriveType.drive525DD.variants, image: image) && saved.bytes == dump, "a wrong sector count in the volume record")
}

print("8272A OK")


// MARK: The drive

/// The computer's end of the Hexbus, nibble by nibble
final class Master: HexbusDevice {
    func set(_ nibble: UInt8, isBAVLow: Bool, isHSKLow: Bool) {
        setLines(Hexbus.lines(nibble: nibble, isBAVLow: isBAVLow, isHSKLow: isHSKLow))
    }
}
let hfdc = MyarcHFDC(), hexbus = Hexbus(), master = Master(), hx = HX5102(hfdc: hfdc)
guard hx.hasROM else {
    print("No HX5102 ROMs given, so its firmware wasn't checked")
    exit(0)
}
hexbus.connect(master)
insertBlank(hfdc.floppies[0])
hx.fit(on: hexbus)
hx.advance(cycles: 6_000_000)

func wait(_ what: String, seconds: Double, _ isDone: () -> Bool) {
    let end = hfdc.scheduler.now + .seconds(seconds)
    while (!isDone()) {
        hx.advance(cycles: 10)
        check(hfdc.scheduler.now < end, what)
    }
}

/// One Hexbus message: device, command, unit, record, buffer length, data. Returns the answer's data and status.
/// Commands: 0 opens a file, 1 closes it, 6 deletes it, 13 formats.
func send(_ command: UInt8, unit: UInt8 = 0, record: Int = 0, buffer: Int = 0, _ data: [UInt8] = [], seconds: Double = 10) -> (data: [UInt8], status: UInt8) {
    func word(_ value: Int) -> [UInt8] { [UInt8(value & 0xff), UInt8(value >> 8)] }
    let message = [101, command, unit] + word(record) + word(buffer) + word(data.count) + data
    master.set(0, isBAVLow: true, isHSKLow: false)
    hx.advance(cycles: 300)
    for nibble in message.flatMap({ [$0 & 0x0f, $0 >> 4] }) {
        master.set(nibble, isBAVLow: true, isHSKLow: true)
        hx.advance(cycles: 40)
        master.set(nibble, isBAVLow: true, isHSKLow: false)
        wait("command >\(command.hex()): a nibble is taken", seconds: seconds) { !hexbus.isHSKLow }
    }
    func receive() -> UInt8 {
        let nibbles = (0..<2).map { _ -> UInt8 in
            wait("command >\(command.hex()): an answer", seconds: seconds) { hexbus.isHSKLow }
            let nibble = hexbus.nibble
            master.latchHSK()
            hx.advance(cycles: 200)
            master.set(0x0f, isBAVLow: true, isHSKLow: false)
            wait("command >\(command.hex()): the handshake ends", seconds: 1) { !hexbus.isHSKLow }
            return nibble
        }
        return nibbles[0] | nibbles[1] << 4
    }
    let count = Int(receive()) | Int(receive()) << 8
    let answer = (0..<count).map { _ in receive() }
    let status = receive()
    master.set(0x0f, isBAVLow: false, isHSKLow: false)
    hx.advance(cycles: 3000)
    return (answer, status)
}

check(send(6, Array("NOFILE".utf8)).status != 0, "deleting from a blank disk fails")
check(send(13, seconds: 300).status == 0, "the firmware formats a blank disk")
let log = DiskCommandLog.shared.snapshot()
// Every track is formatted, and every sector written is compared by the firmware
check(log.filter { $0.text.hasPrefix("Format Track MFM") }.count == 80, "80 tracks are formatted")
check(!log.contains { $0.isError && $0.text.hasPrefix("Format") }, "formatting without errors")
check(log.last?.text.hasPrefix("Scan MFM C0 H0 S0: ST0 >40 ST1 >80 ST2 >08") == true, "the volume record is written and compared")
check(!hx.hasOpenFiles, "no file open")
// Open: buffer length, attributes (0x80 output), name
check(send(0, unit: 1, buffer: 80, [80, 0, 0x80] + Array("FILE".utf8)).status == 0 && hx.hasOpenFiles, "a file opens")
check(send(1, unit: 1).status == 0 && !hx.hasOpenFiles, "and closes")
check(send(0, unit: 1, buffer: 80, [80, 0, 0x40] + Array("FILE".utf8)).status == 0, "it's there to read")
check(send(1, unit: 1).status == 0, "and closes again")
print("HX5102 OK")
