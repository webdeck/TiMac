//
//  VDPGPUView.swift
//  TI994A
//
//  The VDP Explorer's GPU tab: the F18A's TMS9900 coprocessor, editable and steppable while
//  the emulator is paused, with a disassembly from the PC.
//

import SwiftUI


struct VDPGPUTab: View {
    let model: VDPViewModel

    var body: some View {
        HStack(alignment: .top, spacing: 20) {
            VDPGPUState(model: model)
                .frame(width: 330, alignment: .leading)
            Divider()
            VDPGPUDisassembly(model: model)
        }
    }
}


private struct VDPGPUState: View {
    let model: VDPViewModel

    var body: some View {
        let gpu = model.gpu
        let st = UInt8(gpu.status >> 8)
        let isEditable = !model.isCPURunning
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(gpu.isRunning ? "Running" : "Idle")
                Text(gpu.isArmed ? "Armed" : "Not armed")
                    .foregroundStyle(.secondary)
                    .help("A GPU trigger is waiting")
            }
            HStack {
                Text("PC").bold()
                HexField(value: Binding(get: { model.gpu.pc }, set: { model.setGPUPC($0) }), isEditable: isEditable)
                Text("WP").bold()
                HexField(value: Binding(get: { model.gpu.wp }, set: { model.setGPUWP($0) }), isEditable: isEditable)
                Text("ST").bold()
                HexField(value: Binding(get: { model.gpu.status }, set: { model.setGPUStatus($0) }), isEditable: isEditable)
            }
            HStack(spacing: 6) {
                BitView(label: "L>", value: st, bitMask: 0x80)
                BitView(label: "A>", value: st, bitMask: 0x40)
                BitView(label: "=", value: st, bitMask: 0x20)
                BitView(label: "C", value: st, bitMask: 0x10)
                BitView(label: "O", value: st, bitMask: 0x08)
                BitView(label: "P", value: st, bitMask: 0x04)
            }
            Grid(alignment: .leading, horizontalSpacing: 10, verticalSpacing: 4) {
                ForEach(0..<8, id: \.self) { row in
                    GridRow {
                        ForEach(0..<2, id: \.self) { column in
                            let register = row + column * 8
                            HStack(spacing: 4) {
                                Text(verbatim: "R\(register)").bold()
                                    .frame(width: 34, alignment: .leading)
                                HexField(value: Binding(get: { model.gpu.registers[register] },
                                                        set: { model.setGPURegister(register, $0) }),
                                         isEditable: isEditable)
                            }
                        }
                    }
                }
            }
            HStack {
                Button("Step") { model.stepGPU(1) }
                Button("Step 10") { model.stepGPU(10) }
                Button("Step 100") { model.stepGPU(100) }
            }
            // The core runs a slice only for a program that's armed or running
            .disabled(!isEditable || !(gpu.isRunning || gpu.isArmed))
            .padding(.top, 6)
            Text("Pause the emulator to edit or step. Stepping needs a GPU program armed or running (the guest starts one by writing R55 or R56). The screen shows a step's effect from the next frame.")
                .font(.callout)
                .foregroundStyle(.secondary)
        }
    }
}


private struct VDPGPUDisassembly: View {
    let model: VDPViewModel

    var body: some View {
        let pc = model.gpu.pc & 0xfffe
        ScrollView {
            VStack(alignment: .leading, spacing: 2) {
                ForEach(model.disassembly) { line in
                    HStack(spacing: 8) {
                        Text(line.address == pc ? "▶" : " ")
                            .foregroundStyle(Color.accentColor)
                        Text(verbatim: ">" + line.address.hex())
                            .foregroundStyle(.secondary)
                        Text(verbatim: line.words.map { $0.hex() }.joined(separator: " "))
                            .frame(width: 130, alignment: .leading)
                            .foregroundStyle(.secondary)
                        Text(verbatim: line.text)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}
