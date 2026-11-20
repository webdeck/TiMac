//
//  TMS9918AViewModel.swift
//  TI994A
//
//  Created by Mike Riccio on 2/11/24.
//

import Foundation


@MainActor
@Observable
final class TMS9918AViewModel: RefreshableViewModel {
    /// The VDP fitted, which Settings can change.
    private var vdp: VideoDisplayProcessor { VDP.current }
    @ObservationIgnored private let cpu = TMS9900CPU.shared

    /// True while `refresh()` is writing values read from the VDP. The editable
    /// properties below only forward user edits to the VDP when this is false.
    @ObservationIgnored private var isRefreshing = false

    // MARK: Editable fields (writes are honoured only while the CPU is paused)

    var vdpAddress: UInt16 = 0 {
        didSet { applyEdit { vdp.address = vdpAddress } }
    }

    var reg0: UInt8 = 0 {
        didSet { applyEdit { vdp.setRegister(0, reg0) } }
    }

    var reg1: UInt8 = 0 {
        didSet { applyEdit { vdp.setRegister(1, reg1) } }
    }

    var reg2: UInt8 = 0 {
        didSet { applyEdit { vdp.setRegister(2, reg2) } }
    }

    var reg3: UInt8 = 0 {
        didSet { applyEdit { vdp.setRegister(3, reg3) } }
    }

    var reg4: UInt8 = 0 {
        didSet { applyEdit { vdp.setRegister(4, reg4) } }
    }

    var reg5: UInt8 = 0 {
        didSet { applyEdit { vdp.setRegister(5, reg5) } }
    }

    var reg6: UInt8 = 0 {
        didSet { applyEdit { vdp.setRegister(6, reg6) } }
    }

    var reg7: UInt8 = 0 {
        didSet { applyEdit { vdp.setRegister(7, reg7) } }
    }

    var debug: Bool = SettingsModel.getDebugVDP() {
        didSet {
            guard !isRefreshing else { return }
            vdp.debug = debug
        }
    }

    // MARK: Read-only fields

    /// Register edits only take effect while the CPU is paused.
    private(set) var isCPURunning = false

    /// The VDP alone sets and clears its status, so it isn't editable.
    private(set) var statusReg: UInt8 = 0

    private(set) var chipName = ""
    private(set) var isUnlocked = false
    private(set) var mode: TMS9918AVDPMode = .graphics1

    private(set) var screenBaseAddr: UInt16 = 0
    private(set) var screenLastAddr: UInt16 = 0
    private(set) var colorBaseAddr: UInt16 = 0
    private(set) var colorLastAddr: UInt16 = 0
    private(set) var characterPatternBaseAddr: UInt16 = 0
    private(set) var characterPatternLastAddr: UInt16 = 0
    private(set) var spriteAttributeBaseAddr: UInt16 = 0
    private(set) var spriteAttributeLastAddr: UInt16 = 0
    private(set) var spritePatternBaseAddr: UInt16 = 0
    private(set) var spritePatternLastAddr: UInt16 = 0

    private(set) var numActiveSprites = 0
    private(set) var fifthSpriteNumber: String = "  "

    // MARK: F18A (an F18A-class chip, unlocked)
    //
    // Kept apart so each part of the F18A panel re-renders only when its own values change:
    // the status counters change on every refresh, the palette rarely.

    /// The F18A panel is shown (and the window is wider).
    private(set) var hasF18A = false
    private(set) var f18aRegisters = [UInt8](repeating: 0, count: 64)
    private(set) var f18aStatus = [UInt8](repeating: 0, count: 16)
    private(set) var f18aPalette = [UInt16](repeating: 0, count: 64)
    private(set) var gpu = F18AGPUState()


    /// Forwards a user edit to the VDP when the CPU is paused, then re-reads so the
    /// field shows the value that actually took effect.
    private func applyEdit(_ write: () -> Void) {
        guard !isRefreshing, !cpu.isRunning else { return }
        write()
        refresh()
    }

    /// An F18A register edit (VR0–VR63) from the F18A panel, while paused.
    func setF18ARegister(_ register: Int, _ value: UInt8) {
        applyEdit { vdp.setRegister(register, value) }
    }

    func refresh() {
        isRefreshing = true
        defer { isRefreshing = false }

        let vdp = self.vdp
        let status = vdp.statusRegister
        let registers = vdp.registers
        let tables = VDPRegisterTables(registers: registers)

        update(\.isCPURunning, to: cpu.isRunning)
        update(\.vdpAddress, to: vdp.address)
        update(\.reg0, to: registers[0])
        update(\.reg1, to: registers[1])
        update(\.reg2, to: registers[2])
        update(\.reg3, to: registers[3])
        update(\.reg4, to: registers[4])
        update(\.reg5, to: registers[5])
        update(\.reg6, to: registers[6])
        update(\.reg7, to: registers[7])
        update(\.statusReg, to: status)
        update(\.debug, to: vdp.debug)
        update(\.chipName, to: vdp.chipName)
        update(\.isUnlocked, to: vdp.isUnlocked)
        update(\.mode, to: tables.mode)
        update(\.screenBaseAddr, to: tables.screenBaseAddr)
        update(\.screenLastAddr, to: tables.screenLastAddr)
        update(\.colorBaseAddr, to: tables.colorBaseAddr)
        update(\.colorLastAddr, to: tables.colorLastAddr)
        update(\.characterPatternBaseAddr, to: tables.characterPatternBaseAddr)
        update(\.characterPatternLastAddr, to: tables.characterPatternLastAddr)
        update(\.spriteAttributeBaseAddr, to: tables.spriteAttributeBaseAddr)
        update(\.spriteAttributeLastAddr, to: tables.spriteAttributeLastAddr)
        update(\.spritePatternBaseAddr, to: tables.spritePatternBaseAddr)
        update(\.spritePatternLastAddr, to: tables.spritePatternLastAddr)
        update(\.numActiveSprites, to: vdp.numActiveSprites)
        update(\.fifthSpriteNumber, to: String(status & 0x1f).leftPad(toLength: 2))

        let f18a = vdp.f18aState
        update(\.hasF18A, to: f18a != nil)
        if let f18a = f18a {
            update(\.f18aRegisters, to: f18a.registers)
            update(\.f18aStatus, to: f18a.status)
            update(\.f18aPalette, to: f18a.palette)
            update(\.gpu, to: F18AGPUState(isRunning: f18a.isGPURunning, pc: f18a.gpuPC, wp: f18a.gpuWP,
                                           status: f18a.gpuStatus, registers: f18a.gpuRegisters))
        }
    }
}


/// The F18A GPU as the VDP Explorer shows it.
struct F18AGPUState: Equatable {
    var isRunning = false
    var pc: UInt16 = 0
    var wp: UInt16 = 0
    var status: UInt16 = 0
    var registers = [UInt16](repeating: 0, count: 16)
}
