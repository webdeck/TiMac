//
//  MemoryView.swift
//  TI994A
//
//  Created by Mike Riccio on 1/21/24.
//

import SwiftUI

struct MemoryPoolView: View {
    @Bindable private var model: MemoryPoolViewModel
    private let id: AppWindowId
    private let title: String

    /// - Parameters:
    ///   - model: The window's memory view model, owned by `AppModel`.
    ///   - id: Window this view lives in, used for visibility tracking.
    ///   - title: Optional label shown before "Address:".
    init(model: MemoryPoolViewModel, id: AppWindowId, title: String? = nil) {
        self.model = model
        self.id = id
        if let t = title {
            self.title = t + " "
        } else {
            self.title = ""
        }
    }

    var body: some View {
        ZStack {
            HostingWindowFinder { window in
                if let window = window {
                    AppModel.shared.registerWindow(self.id, window.windowNumber)
                }
            }

            VStack(alignment: .leading) {
                HStack {
                    Text("\(title) Address:").bold()
                    TextField("", value: $model.startAddress, formatter: HexWordFormatter())
                        .hexWordSize()
                        .fixedSize()
                    Spacer()
                }

                Text("")

                // Rows are preformatted by the model and only change when the bytes do.
                // Equatable rows let SwiftUI skip the ones whose text is unchanged.
                ForEach(model.rows) { row in
                    MemoryRowView(row: row)
                        .equatable()
                }
            }
            .padding(20.0)
        .font(.body.monospaced())
        }
    }
}


/// One line of a memory dump.
private struct MemoryRowView: View, Equatable {
    let row: MemoryRow

    var body: some View {
        HStack {
            Text(verbatim: row.address).bold()
            Text(verbatim: row.hex)
            Text(" ")
            Text(verbatim: row.ascii)
        }
    }
}


#Preview {
    MemoryPoolView(model: AppModel.shared.cpuMemoryViewModel, id: .memoryExplorer, title: "CPU")
}
