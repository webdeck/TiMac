//
//  HexTextField.swift
//  TI994A
//
//  Created by Mike Riccio on 1/24/24.
//

import SwiftUI

struct HexTextFieldSizeModifier: ViewModifier {
    var numCharacters: Int

    func body(content: Content) -> some View {
        content
            .font(.body.monospaced())
            .frame(width: 8 * CGFloat(numCharacters) + 9) // horrible hack
            .fixedSize()
    }
}

extension TextField {
    func hexByteSize() -> some View {
        modifier(HexTextFieldSizeModifier(numCharacters: 2))
    }
}

extension TextField {
    func hexWordSize() -> some View {
        modifier(HexTextFieldSizeModifier(numCharacters: 4))
    }
}
