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
    @ObservationIgnored private let vdp = TMS9918AVDP.shared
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

    var statusReg: UInt8 = 0 {
        didSet { applyEdit { vdp.statusRegister = statusReg } }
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


    /// Forwards a user edit to the VDP when the CPU is paused, then re-reads so the
    /// field shows the value that actually took effect.
    private func applyEdit(_ write: () -> Void) {
        guard !isRefreshing, !cpu.isRunning else { return }
        write()
        refresh()
    }

    func refresh() {
        isRefreshing = true
        defer { isRefreshing = false }

        let status = vdp.statusRegister

        update(\.isCPURunning, to: cpu.isRunning)
        update(\.vdpAddress, to: vdp.address)
        update(\.reg0, to: vdp.registers[0])
        update(\.reg1, to: vdp.registers[1])
        update(\.reg2, to: vdp.registers[2])
        update(\.reg3, to: vdp.registers[3])
        update(\.reg4, to: vdp.registers[4])
        update(\.reg5, to: vdp.registers[5])
        update(\.reg6, to: vdp.registers[6])
        update(\.reg7, to: vdp.registers[7])
        update(\.statusReg, to: status)
        update(\.debug, to: vdp.debug)
        update(\.mode, to: vdp.mode)
        update(\.screenBaseAddr, to: vdp.screenBaseAddr)
        update(\.screenLastAddr, to: vdp.screenLastAddr)
        update(\.colorBaseAddr, to: vdp.colorBaseAddr)
        update(\.colorLastAddr, to: vdp.colorLastAddr)
        update(\.characterPatternBaseAddr, to: vdp.characterPatternBaseAddr)
        update(\.characterPatternLastAddr, to: vdp.characterPatternLastAddr)
        update(\.spriteAttributeBaseAddr, to: vdp.spriteAttributeBaseAddr)
        update(\.spriteAttributeLastAddr, to: vdp.spriteAttributeLastAddr)
        update(\.spritePatternBaseAddr, to: vdp.spritePatternBaseAddr)
        update(\.spritePatternLastAddr, to: vdp.spritePatternLastAddr)
        update(\.numActiveSprites, to: vdp.numActiveSprites)
        update(\.fifthSpriteNumber, to: String(status & 0x1f).leftPad(toLength: 2))
    }
}
