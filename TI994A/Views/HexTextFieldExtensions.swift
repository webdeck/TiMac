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
    
