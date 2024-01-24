//
//  ContentView.swift
//  TI994A
//
//  Created by Mike Riccio on 1/21/24.
//

import SwiftUI

struct ContentView: View {
    var body: some View {
        VStack {
            TMS9900View(TMS9900Model.shared)
            Spacer()
            MemoryPoolView(MemoryModel.shared.mainMemory)
        }
        .padding()
    }
}

#Preview {
    ContentView()
}
