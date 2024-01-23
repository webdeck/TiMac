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
            MemoryView(MemoryModel.shared)
        }
        .padding()
    }
}

#Preview {
    ContentView()
}
