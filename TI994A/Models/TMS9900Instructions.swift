//
//  TMS9900Instructions.swift
//  TI994A
//
//  Created by Mike Riccio on 1/25/24.
//

import Foundation

enum TMS9900AddressingMode {
    case register
    case registerIndirect
    case registerIndirectIncrement
    case direct
    case indexed
    case immediate
    case pcRelative
    case cruRelative
}

struct TMS9900Operand: CustomStringConvertible {
    var mode: TMS9900AddressingMode
    var register: UInt?
    var address: UInt16?
    var value: UInt16?
    var offset: Int?
    
    var description: String {
        switch mode {
        case .register:
            return "R\(register!)"
        case .registerIndirect:
            return "*R\(register!)"
        case .registerIndirectIncrement:
            return "*R\(register!)+"
        case .direct:
            return "@>\(address!.hex())"
        case .indexed:
            return "@>\(address!.hex())(R\(register!))"
        case .immediate:
            return ">\(value!.hex())"
        case .pcRelative:
            return ">\(address!.hex())"
        case .cruRelative:
            return "\(offset!)"
        }
    }
}


class TMS9900Instruction: CustomStringConvertible {
    var address: UInt16
    var words: [UInt16]
    var opcodeName: String?
    var cycles: Int = 0
    var isByte: Bool = false
    var operand1: TMS9900Operand?
    var operand2: TMS9900Operand?
    var executor: (TMS9900Model, TMS9900Instruction) -> Void = { _,_  in fatalError("TMS9900Instruction: Undefined instruction executor") }
    
    init(address: UInt16, words: [UInt16]) {
        self.address = address
        self.words = words
    }
    
    var description: String {
        let opName = opcodeName ?? "DATA"
        var s = opName.padding(toLength: 5, withPad: " ", startingAt: 0)
        if let op1 = operand1 {
            s = s + op1.description
            if let op2 = operand2 {
                s = s + "," + op2.description
            }
        }
        else if let op2 = operand2 {
            s = s + op2.description
        }
        
        return s
    }
    
    var wordsAsString: String {
        // max is 3 words per instruction, always 14 characters long
        var s = String()
        for word in words {
            s = s + word.hex() + " "
        }
        return s.padding(toLength: 14, withPad: " ", startingAt: 0)
    }
    
    func execute(model: TMS9900Model) {
        executor(model, self)
    }
}
