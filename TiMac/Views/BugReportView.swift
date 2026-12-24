//
//  BugReportView.swift
//  TiMac
//
//  Help > Report a Bug…: asks what happened, then saves the report (see BugReport.swift).
//  The emulator pauses while it's open, so the saved state shows the moment of the bug.
//

import SwiftUI

struct BugReportView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var description = BugReport.Description()
    @State private var includeState = true
    @State private var isSaving = false
    @State private var resumeOnClose = false

    private var isComplete: Bool {
        [description.happened, description.steps].allSatisfy {
            $0.trimmingCharacters(in: .whitespacesAndNewlines).count >= BugReport.minimumLength
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("The emulator is paused. Describe the bug, then save the report and attach it to the GitHub issue that opens.")
                .fixedSize(horizontal: false, vertical: true)
            field("What happened?", $description.happened)
            field("Steps to reproduce (cartridge, disk, what you typed)", $description.steps)
            field("What did you expect? (optional)", $description.expected)
            Toggle("Include a saved state of the emulator", isOn: $includeState)
            Text("The report holds the screen, settings, recent log output, TiMac's crash reports and the loaded cartridge, disk and tape file names and checksums, not their contents.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                if (isSaving) {
                    ProgressView().controlSize(.small)
                }
                Spacer()
                Button("Cancel") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Save Report…") {
                    isSaving = true
                    BugReport.saveWithPanel(description, includeState: includeState) { saved in
                        isSaving = false
                        if (saved) {
                            dismiss()
                        }
                    }
                }
                .keyboardShortcut(.defaultAction)
                .disabled(!isComplete || isSaving)
                .help(isComplete ? "" : "Write at least \(BugReport.minimumLength) characters in each of the first two boxes")
            }
        }
        .padding()
        .frame(width: 520)
        .onAppear {
            let cpu = AppModel.shared.cpuViewModel
            resumeOnClose = cpu.isRunning
            cpu.pause()
        }
        .onDisappear {
            AppModel.shared.setWindowOpen(.bugReport, false)
            if (resumeOnClose) {
                AppModel.shared.cpuViewModel.resume()
            }
        }
    }

    private func field(_ title: String, _ text: Binding<String>) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.headline)
            TextEditor(text: text)
                .font(.body)
                .frame(height: 80)
                .overlay(RoundedRectangle(cornerRadius: 4).stroke(.separator))
        }
    }
}
