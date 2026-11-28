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

    func hexWordSize() -> some View {
        modifier(HexTextFieldSizeModifier(numCharacters: 4))
    }
}


// From https://serialcoder.dev/text-tutorials/swift-tutorials/implementing-a-custom-formatter-in-swift/
// and https://github.com/fatbobman/TextFieldFomatAndValidateDemo/blob/main/TextFieldFomatAndValidate/ByPureSwiftUI.swift
// and https://developer.apple.com/library/archive/documentation/Cocoa/Conceptual/DataFormatting/Articles/CreatingACustomFormatter.html#//apple_ref/doc/uid/20000196

class HexWordFormatter: Formatter {
    let hexInvalidCharacterSet = CharacterSet(charactersIn: "0123456789ABCDEFabcdef").inverted
        
    private func isValidHex(_ value: String) -> Bool {
        guard let invalidHexRange = value.rangeOfCharacter(from: hexInvalidCharacterSet) else {
            return true
        }
        return invalidHexRange.isEmpty
    }
    
    override func string(for obj: Any?) -> String? {
        guard let value = obj as? UInt16 else { return nil }
        return String(format:"%04X", value)
    }
    
    override func getObjectValue(_ obj: AutoreleasingUnsafeMutablePointer<AnyObject?>?,
                                 for string: String,
                                 errorDescription error: AutoreleasingUnsafeMutablePointer<NSString?>?) -> Bool {
        if (isValidHex(string)) {
            if let value = UInt(string, radix: 16) {
                let word = UInt16(value & UInt(0xffff))
                obj?.pointee = word as AnyObject
                return true
            }
        }
        return false
    }
}

class HexByteFormatter: Formatter {
    let hexInvalidCharacterSet = CharacterSet(charactersIn: "0123456789ABCDEFabcdef").inverted
        
    private func isValidHex(_ value: String) -> Bool {
        guard let invalidHexRange = value.rangeOfCharacter(from: hexInvalidCharacterSet) else {
            return true
        }
        return invalidHexRange.isEmpty
    }
    
    override func string(for obj: Any?) -> String? {
        guard let value = obj as? UInt8 else { return nil }
        return String(format:"%02X", value)
    }
    
    override func getObjectValue(_ obj: AutoreleasingUnsafeMutablePointer<AnyObject?>?,
                                 for string: String,
                                 errorDescription error: AutoreleasingUnsafeMutablePointer<NSString?>?) -> Bool {
        if (isValidHex(string)) {
            if let value = UInt(string, radix: 16) {
                let word = UInt8(value & UInt(0xff))
                obj?.pointee = word as AnyObject
                return true
            }
        }
        return false
    }
}


/// Hex for `TextField(value:format:)` with an optional binding: empty text is nil.
struct HexFormatStyle: ParseableFormatStyle {
    var digits = 4

    var parseStrategy: Strategy { Strategy() }

    func format(_ value: UInt16) -> String {
        let s = String(value, radix: 16, uppercase: true)
        return String(repeating: "0", count: max(0, digits - s.count)) + s
    }

    struct Strategy: ParseStrategy {
        func parse(_ value: String) throws -> UInt16 {
            guard let v = UInt16(value.trimmingCharacters(in: .whitespaces).trimmingPrefix(">"), radix: 16) else {
                throw CocoaError(.formatting)
            }
            return v
        }
    }
}

struct HexTextField_Previews_Container: PreviewProvider {
    struct Container: View {
        @State var word: UInt16 = 0
        @State var byte: UInt8 = 0

        var body: some View {
            VStack(alignment: .leading) {
                TextField("", value: $word, formatter: HexWordFormatter())
                    .hexWordSize()
                    .onSubmit {
                        print("word=\(word.hex())")
                }
                TextField("", value: $byte, formatter: HexByteFormatter())
                    .hexByteSize()
                    .onSubmit {
                        print("byte=\(byte.hex())")
                }
            }
        }
    }
  
    static var previews: some View {
        Container()
    }
}
    


/// A hex value that is editable only when `isEditable` is true.
///
/// While the emulator runs, values change many times a second and edits are ignored
/// anyway. A plain `Text` is far cheaper to update than an AppKit-backed `TextField`,
/// which re-formats and re-measures itself on every change. Both states use the same
/// width so the surrounding layout does not shift when the CPU pauses or resumes.
struct HexField<Value: FixedWidthInteger & UnsignedInteger>: View {
    @Binding var value: Value
    let isEditable: Bool

    private var digits: Int { Value.bitWidth / 4 }

    var body: some View {
        if isEditable {
            TextField("", value: $value, formatter: digits == 2 ? HexByteFormatter() : HexWordFormatter())
                .modifier(HexTextFieldSizeModifier(numCharacters: digits))
        } else {
            Text(verbatim: hexString)
                .font(.body.monospaced())
                .padding(.leading, 4)   // line up with the text inset of the editable field
                .frame(width: 8 * CGFloat(digits) + 9, alignment: .leading)
                .fixedSize()
        }
    }

    private var hexString: String {
        let s = String(value, radix: 16, uppercase: true)
        return String(repeating: "0", count: max(0, digits - s.count)) + s
    }
}
