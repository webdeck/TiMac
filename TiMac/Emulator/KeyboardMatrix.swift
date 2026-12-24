//
//  KeyboardModel.swift
//  TiMac
//
//  Created by Mike Riccio on 1/31/24.
//

import SwiftUI
import CoreGraphics

struct KeyboardMatrixLocation: Equatable {
    var row: Int
    var col: Int
}

class KeyboardMatrix {
    static let shared: KeyboardMatrix = KeyboardMatrix()
    
    /// The TI-99/8's columns come after the others', from `firstColumn998`
    var matrix: [[Bool]] = Array(repeating: Array(repeating: false, count: 32),
                                 count: 8)
    var lastShiftedKey: CGKeyCode? = nil
    
    // Regular Mac keys that map to TI key matrix
    // row corresponds to cru bit (row+3)
    private static let keyMatrixMap: [CGKeyCode: [KeyboardMatrixLocation]] = [
        .kVK_ANSI_Equal:        [KeyboardMatrixLocation(row: 0, col: 0)],
        .kVK_ANSI_Period:       [KeyboardMatrixLocation(row: 0, col: 1)],
        .kVK_ANSI_Comma:        [KeyboardMatrixLocation(row: 0, col: 2)],
        .kVK_ANSI_M:            [KeyboardMatrixLocation(row: 0, col: 3)],
        .kVK_ANSI_N:            [KeyboardMatrixLocation(row: 0, col: 4)],
        .kVK_ANSI_Slash:        [KeyboardMatrixLocation(row: 0, col: 5)],

        .kVK_Space:             [KeyboardMatrixLocation(row: 1, col: 0)],
        .kVK_ANSI_L:            [KeyboardMatrixLocation(row: 1, col: 1)],
        .kVK_ANSI_K:            [KeyboardMatrixLocation(row: 1, col: 2)],
        .kVK_ANSI_J:            [KeyboardMatrixLocation(row: 1, col: 3)],
        .kVK_ANSI_H:            [KeyboardMatrixLocation(row: 1, col: 4)],
        .kVK_ANSI_Semicolon:    [KeyboardMatrixLocation(row: 1, col: 5)],
        .kVK_LeftArrow:         [KeyboardMatrixLocation(row: 4, col: 0),    // Function
                                 KeyboardMatrixLocation(row: 5, col: 1)],   // S

        .kVK_Return:            [KeyboardMatrixLocation(row: 2, col: 0)],
        .kVK_ANSI_O:            [KeyboardMatrixLocation(row: 2, col: 1)],
        .kVK_ANSI_I:            [KeyboardMatrixLocation(row: 2, col: 2)],
        .kVK_ANSI_U:            [KeyboardMatrixLocation(row: 2, col: 3)],
        .kVK_ANSI_Y:            [KeyboardMatrixLocation(row: 2, col: 4)],
        .kVK_ANSI_P:            [KeyboardMatrixLocation(row: 2, col: 5)],
        .kVK_RightArrow:        [KeyboardMatrixLocation(row: 4, col: 0),    // Function
                                 KeyboardMatrixLocation(row: 5, col: 2)],   // D

        // nothing              [KeyboardMatrixLocation(row: 3, col: 0)],
        .kVK_ANSI_9:            [KeyboardMatrixLocation(row: 3, col: 1)],
        .kVK_ANSI_8:            [KeyboardMatrixLocation(row: 3, col: 2)],
        .kVK_ANSI_7:            [KeyboardMatrixLocation(row: 3, col: 3)],
        .kVK_ANSI_6:            [KeyboardMatrixLocation(row: 3, col: 4)],
        .kVK_ANSI_0:            [KeyboardMatrixLocation(row: 3, col: 5)],
        .kVK_DownArrow:         [KeyboardMatrixLocation(row: 4, col: 0),    // Function
                                 KeyboardMatrixLocation(row: 7, col: 1)],   // X

        .kVK_Option:            [KeyboardMatrixLocation(row: 4, col: 0)],
        .kVK_ANSI_2:            [KeyboardMatrixLocation(row: 4, col: 1)],
        .kVK_ANSI_3:            [KeyboardMatrixLocation(row: 4, col: 2)],
        .kVK_ANSI_4:            [KeyboardMatrixLocation(row: 4, col: 3)],
        .kVK_ANSI_5:            [KeyboardMatrixLocation(row: 4, col: 4)],
        .kVK_ANSI_1:            [KeyboardMatrixLocation(row: 4, col: 5)],
        .kVK_UpArrow:           [KeyboardMatrixLocation(row: 4, col: 0),    // Function
                                 KeyboardMatrixLocation(row: 6, col: 2)],   // E
        .kVK_CapsLock:          [KeyboardMatrixLocation(row: 4, col: 8)],

        .kVK_Shift:             [KeyboardMatrixLocation(row: 5, col: 0)],
        .kVK_ANSI_S:            [KeyboardMatrixLocation(row: 5, col: 1)],
        .kVK_ANSI_D:            [KeyboardMatrixLocation(row: 5, col: 2)],
        .kVK_ANSI_F:            [KeyboardMatrixLocation(row: 5, col: 3)],
        .kVK_ANSI_G:            [KeyboardMatrixLocation(row: 5, col: 4)],
        .kVK_ANSI_A:            [KeyboardMatrixLocation(row: 5, col: 5)],
        // nothing              [KeyboardMatrixLocation(row: 5, col: 6)],
        // nothing              [KeyboardMatrixLocation(row: 5, col: 7)],
        
        .kVK_Control:           [KeyboardMatrixLocation(row: 6, col: 0)],
        .kVK_ANSI_W:            [KeyboardMatrixLocation(row: 6, col: 1)],
        .kVK_ANSI_E:            [KeyboardMatrixLocation(row: 6, col: 2)],
        .kVK_ANSI_R:            [KeyboardMatrixLocation(row: 6, col: 3)],
        .kVK_ANSI_T:            [KeyboardMatrixLocation(row: 6, col: 4)],
        .kVK_ANSI_Q:            [KeyboardMatrixLocation(row: 6, col: 5)],
        // nothing              [KeyboardMatrixLocation(row: 6, col: 6)],
        // nothing              [KeyboardMatrixLocation(row: 6, col: 7)],
        
        // nothing              [KeyboardMatrixLocation(row: 7, col: 0)],
        .kVK_ANSI_X:            [KeyboardMatrixLocation(row: 7, col: 1)],
        .kVK_ANSI_C:            [KeyboardMatrixLocation(row: 7, col: 2)],
        .kVK_ANSI_V:            [KeyboardMatrixLocation(row: 7, col: 3)],
        .kVK_ANSI_B:            [KeyboardMatrixLocation(row: 7, col: 4)],
        .kVK_ANSI_Z:            [KeyboardMatrixLocation(row: 7, col: 5)],
        // nothing              [KeyboardMatrixLocation(row: 7, col: 6)],
        // nothing              [KeyboardMatrixLocation(row: 7, col: 7)],
        
        // Regular keys that map to shift keys...
        .kVK_ANSI_Minus:        [KeyboardMatrixLocation(row: 5, col: 0),    // - = Shift-/
                                 KeyboardMatrixLocation(row: 0, col: 5)],

        // Regular keys that map to function keys...
        .kVK_ANSI_LeftBracket:  [KeyboardMatrixLocation(row: 4, col: 0),    // [ = Function-R
                                 KeyboardMatrixLocation(row: 6, col: 3)],
        .kVK_ANSI_RightBracket: [KeyboardMatrixLocation(row: 4, col: 0),    // ] = Function-T
                                 KeyboardMatrixLocation(row: 6, col: 4)],
        .kVK_ANSI_Quote:        [KeyboardMatrixLocation(row: 4, col: 0),    // ' = Function-O
                                 KeyboardMatrixLocation(row: 2, col: 1)],
        .kVK_ANSI_Backslash:    [KeyboardMatrixLocation(row: 4, col: 0),    // \ = Function-Z
                                 KeyboardMatrixLocation(row: 7, col: 5)],
        .kVK_ANSI_Grave:        [KeyboardMatrixLocation(row: 4, col: 0),    // ` = Function-C
                                 KeyboardMatrixLocation(row: 7, col: 2)],
        .kVK_ForwardDelete:     [KeyboardMatrixLocation(row: 4, col: 0),    // fwd-delete = Function-1
                                 KeyboardMatrixLocation(row: 4, col: 5)]
    ]
    
    // Shifted Mac keys that map to function keys
    // row corresponds to cru bit (row+3) - for when shift modifier is in effect
    private static let keyShiftMatrixMap: [CGKeyCode: [KeyboardMatrixLocation]] = [
        .kVK_ANSI_Grave:        [KeyboardMatrixLocation(row: 4, col: 0),    // ~ = Function-W
                                 KeyboardMatrixLocation(row: 6, col: 1)],
        .kVK_ANSI_Minus:        [KeyboardMatrixLocation(row: 4, col: 0),    // _ = Function-U
                                 KeyboardMatrixLocation(row: 2, col: 3)],
        .kVK_ANSI_Slash:        [KeyboardMatrixLocation(row: 4, col: 0),    // ? = Function-I
                                 KeyboardMatrixLocation(row: 2, col: 2)],
        .kVK_ANSI_Quote:        [KeyboardMatrixLocation(row: 4, col: 0),    // " = Function-P
                                 KeyboardMatrixLocation(row: 2, col: 5)],
        .kVK_ANSI_Backslash:    [KeyboardMatrixLocation(row: 4, col: 0),    // | = Function-A
                                 KeyboardMatrixLocation(row: 5, col: 5)],
        .kVK_ANSI_LeftBracket:  [KeyboardMatrixLocation(row: 4, col: 0),    // { = Function-F
                                 KeyboardMatrixLocation(row: 5, col: 3)],
        .kVK_ANSI_RightBracket: [KeyboardMatrixLocation(row: 4, col: 0),    // } = Function-G
                                 KeyboardMatrixLocation(row: 5, col: 4)]
    ]

    // The TI-99/4's 40-key keyboard (MAME INPUT_PORTS_START(ti99_4)): columns 0-4, upper case
    // only, no FCTN, CTRL or Alpha Lock. SHIFT gives the symbols and the function keys
    // (SHIFT-E/S/D/X are the arrows). Row corresponds to cru bit (row+3).
    private static let keyMatrixMap994: [CGKeyCode: [KeyboardMatrixLocation]] = [
        // Column 0
        .kVK_Return:            [KeyboardMatrixLocation(row: 0, col: 0)],
        .kVK_ANSI_L:            [KeyboardMatrixLocation(row: 1, col: 0)],
        .kVK_ANSI_P:            [KeyboardMatrixLocation(row: 2, col: 0)],
        .kVK_ANSI_0:            [KeyboardMatrixLocation(row: 3, col: 0)],
        .kVK_Shift:             [KeyboardMatrixLocation(row: 4, col: 0)],
        .kVK_Space:             [KeyboardMatrixLocation(row: 5, col: 0)],
        .kVK_ANSI_Q:            [KeyboardMatrixLocation(row: 6, col: 0)],
        .kVK_ANSI_1:            [KeyboardMatrixLocation(row: 7, col: 0)],

        // Column 1
        .kVK_ANSI_Period:       [KeyboardMatrixLocation(row: 0, col: 1)],
        .kVK_ANSI_K:            [KeyboardMatrixLocation(row: 1, col: 1)],
        .kVK_ANSI_O:            [KeyboardMatrixLocation(row: 2, col: 1)],
        .kVK_ANSI_9:            [KeyboardMatrixLocation(row: 3, col: 1)],
        .kVK_ANSI_Z:            [KeyboardMatrixLocation(row: 4, col: 1)],
        .kVK_ANSI_A:            [KeyboardMatrixLocation(row: 5, col: 1)],
        .kVK_ANSI_W:            [KeyboardMatrixLocation(row: 6, col: 1)],
        .kVK_ANSI_2:            [KeyboardMatrixLocation(row: 7, col: 1)],

        // Column 2
        .kVK_ANSI_M:            [KeyboardMatrixLocation(row: 0, col: 2)],
        .kVK_ANSI_J:            [KeyboardMatrixLocation(row: 1, col: 2)],
        .kVK_ANSI_I:            [KeyboardMatrixLocation(row: 2, col: 2)],
        .kVK_ANSI_8:            [KeyboardMatrixLocation(row: 3, col: 2)],
        .kVK_ANSI_X:            [KeyboardMatrixLocation(row: 4, col: 2)],
        .kVK_ANSI_S:            [KeyboardMatrixLocation(row: 5, col: 2)],
        .kVK_ANSI_E:            [KeyboardMatrixLocation(row: 6, col: 2)],
        .kVK_ANSI_3:            [KeyboardMatrixLocation(row: 7, col: 2)],

        // Column 3
        .kVK_ANSI_N:            [KeyboardMatrixLocation(row: 0, col: 3)],
        .kVK_ANSI_H:            [KeyboardMatrixLocation(row: 1, col: 3)],
        .kVK_ANSI_U:            [KeyboardMatrixLocation(row: 2, col: 3)],
        .kVK_ANSI_7:            [KeyboardMatrixLocation(row: 3, col: 3)],
        .kVK_ANSI_C:            [KeyboardMatrixLocation(row: 4, col: 3)],
        .kVK_ANSI_D:            [KeyboardMatrixLocation(row: 5, col: 3)],
        .kVK_ANSI_R:            [KeyboardMatrixLocation(row: 6, col: 3)],
        .kVK_ANSI_4:            [KeyboardMatrixLocation(row: 7, col: 3)],

        // Column 4
        .kVK_ANSI_B:            [KeyboardMatrixLocation(row: 0, col: 4)],
        .kVK_ANSI_G:            [KeyboardMatrixLocation(row: 1, col: 4)],
        .kVK_ANSI_Y:            [KeyboardMatrixLocation(row: 2, col: 4)],
        .kVK_ANSI_6:            [KeyboardMatrixLocation(row: 3, col: 4)],
        .kVK_ANSI_V:            [KeyboardMatrixLocation(row: 4, col: 4)],
        .kVK_ANSI_F:            [KeyboardMatrixLocation(row: 5, col: 4)],
        .kVK_ANSI_T:            [KeyboardMatrixLocation(row: 6, col: 4)],
        .kVK_ANSI_5:            [KeyboardMatrixLocation(row: 7, col: 4)],

        // Arrows
        .kVK_LeftArrow:         [KeyboardMatrixLocation(row: 4, col: 0),
                                  KeyboardMatrixLocation(row: 5, col: 2)],   // Shift-S
        .kVK_RightArrow:        [KeyboardMatrixLocation(row: 4, col: 0),
                                  KeyboardMatrixLocation(row: 5, col: 3)],   // Shift-D
        .kVK_DownArrow:         [KeyboardMatrixLocation(row: 4, col: 0),
                                  KeyboardMatrixLocation(row: 4, col: 2)],   // Shift-X
        .kVK_UpArrow:           [KeyboardMatrixLocation(row: 4, col: 0),
                                  KeyboardMatrixLocation(row: 6, col: 2)],   // Shift-E

        // Mac symbol keys that are shifted keys on the TI-99/4
        .kVK_ANSI_Comma:        [KeyboardMatrixLocation(row: 4, col: 0),
                                  KeyboardMatrixLocation(row: 0, col: 1)],   // , = Shift-.
        .kVK_ANSI_Equal:        [KeyboardMatrixLocation(row: 4, col: 0),
                                  KeyboardMatrixLocation(row: 1, col: 0)],   // = = Shift-L
        .kVK_ANSI_Slash:        [KeyboardMatrixLocation(row: 4, col: 0),
                                  KeyboardMatrixLocation(row: 1, col: 1)],   // / = Shift-K
        .kVK_ANSI_Minus:        [KeyboardMatrixLocation(row: 4, col: 0),
                                  KeyboardMatrixLocation(row: 2, col: 2)],   // - = Shift-I
        .kVK_ANSI_Semicolon:    [KeyboardMatrixLocation(row: 4, col: 0),
                                  KeyboardMatrixLocation(row: 0, col: 2)],   // ; = Shift-M
        .kVK_ANSI_Quote:        [KeyboardMatrixLocation(row: 4, col: 0),
                                  KeyboardMatrixLocation(row: 3, col: 4)],   // ' = Shift-6
    ]

    /// The TI-99/8's 54-key keyboard (MAME INPUT_PORTS_START(ti99_8)): columns 0-13, rows 1-4 (INT7* to INT10*). It has a
    /// key for every character, so the Mac's go to the same ones. Its right SHIFT is a key of its own, (1, 11).
    private static let keyMatrixMap998: [CGKeyCode: [KeyboardMatrixLocation]] = {
        var map: [CGKeyCode: [KeyboardMatrixLocation]] = [
            .kVK_CapsLock: [KeyboardMatrixLocation(row: 4, col: 0)], .kVK_Option: [fctn998], .kVK_Control: [KeyboardMatrixLocation(row: 2, col: 0)],
            .kVK_Shift: [KeyboardMatrixLocation(row: 1, col: 0)], .kVK_Return: [KeyboardMatrixLocation(row: 2, col: 12)],
            .kVK_Space: [KeyboardMatrixLocation(row: 1, col: 12)],
        ]
        let rows: [(row: Int, keys: [CGKeyCode])] = [
            (4, [.kVK_ANSI_1, .kVK_ANSI_2, .kVK_ANSI_3, .kVK_ANSI_4, .kVK_ANSI_5, .kVK_ANSI_6, .kVK_ANSI_7,
                 .kVK_ANSI_8, .kVK_ANSI_9, .kVK_ANSI_0, .kVK_ANSI_Equal, .kVK_ANSI_Minus, .kVK_ANSI_Backslash]),
            (3, [.kVK_ANSI_Q, .kVK_ANSI_W, .kVK_ANSI_E, .kVK_ANSI_R, .kVK_ANSI_T, .kVK_ANSI_Y, .kVK_ANSI_U,
                 .kVK_ANSI_I, .kVK_ANSI_O, .kVK_ANSI_P, .kVK_ANSI_LeftBracket, .kVK_ANSI_RightBracket, .kVK_ANSI_Grave]),
            (2, [.kVK_ANSI_A, .kVK_ANSI_S, .kVK_ANSI_D, .kVK_ANSI_F, .kVK_ANSI_G, .kVK_ANSI_H, .kVK_ANSI_J,
                 .kVK_ANSI_K, .kVK_ANSI_L, .kVK_ANSI_Semicolon, .kVK_ANSI_Quote]),
            (1, [.kVK_ANSI_Z, .kVK_ANSI_X, .kVK_ANSI_C, .kVK_ANSI_V, .kVK_ANSI_B, .kVK_ANSI_N, .kVK_ANSI_M,
                 .kVK_ANSI_Comma, .kVK_ANSI_Period, .kVK_ANSI_Slash]),
        ]
        for (row, keys) in rows {
            for (n, key) in keys.enumerated() { map[key] = [KeyboardMatrixLocation(row: row, col: n + 1)] }
        }
        for (key, letter) in [(CGKeyCode.kVK_LeftArrow, CGKeyCode.kVK_ANSI_S), (.kVK_RightArrow, .kVK_ANSI_D), (.kVK_UpArrow, .kVK_ANSI_E),
                              (.kVK_DownArrow, .kVK_ANSI_X), (.kVK_ForwardDelete, .kVK_ANSI_1)] {
            map[key] = [fctn998] + map[letter]!
        }
        return map
    }()
    private static let fctn998 = KeyboardMatrixLocation(row: 3, col: 0)
    static let firstColumn998 = 16

    // Shifted Mac keys on the TI-99/4. Mac Shift already holds the TI's SHIFT, so these add the key.
    private static let keyShiftMatrixMap994: [CGKeyCode: [KeyboardMatrixLocation]] = [
        .kVK_ANSI_Equal:        [KeyboardMatrixLocation(row: 2, col: 1)],   // + = Shift-O
        .kVK_ANSI_Minus:        [KeyboardMatrixLocation(row: 2, col: 3)],   // _ = Shift-U
        .kVK_ANSI_Semicolon:    [KeyboardMatrixLocation(row: 0, col: 3)],   // : = Shift-N
        .kVK_ANSI_Quote:        [KeyboardMatrixLocation(row: 2, col: 0)],   // " = Shift-P
        .kVK_ANSI_Comma:        [KeyboardMatrixLocation(row: 1, col: 3)],   // < = Shift-H
        .kVK_ANSI_Period:       [KeyboardMatrixLocation(row: 2, col: 4)],   // > = Shift-Y
        .kVK_ANSI_Slash:        [KeyboardMatrixLocation(row: 0, col: 4)],   // ? = Shift-B
        .kVK_ANSI_6:            [KeyboardMatrixLocation(row: 1, col: 2)],   // ^ = Shift-J
    ]

    private var keyMap: [CGKeyCode: [KeyboardMatrixLocation]] {
        [Self.keyMatrixMap, Self.keyMatrixMap994, Self.geneveKeys, Self.keyMatrixMap998][Console.current.keyboard.rawValue]
    }

    private var keyShiftMap: [CGKeyCode: [KeyboardMatrixLocation]] {
        [Self.keyShiftMatrixMap, Self.keyShiftMatrixMap994, [:], [:]][Console.current.keyboard.rawValue]
    }

    private init() {
        keyMaps = KeyboardKind.allCases.map { KeyMap(saved: UserDefaults.standard.object(forKey: Self.keyMapKey($0)), $0) ?? Self.defaultKeyMap($0) }
        joystickKeyCodes = Self.savedJoystickKeyCodes()
        joystickKeys = Self.joystickKeys(from: joystickKeyCodes, keyMaps: keyMaps)
    }
    
    
    // MARK: - The Geneve's keyboard

    private var geneveKeyboard: GeneveKeyboard? { MemoryBus.shared.geneve?.keyboard }

    /// The Mac keys at the places of a PC's (US layout), Option as Alt, as "cells": key number >> 4, & 0xF.
    /// The Mac's Clear is where Num Lock is; F13-F15 and Help are Print Screen, Scroll Lock, Pause and Insert.
    private static let geneveKeys: [CGKeyCode: [KeyboardMatrixLocation]] = {
        let rows: [(first: Int, keys: [CGKeyCode])] = [
            (0x01, [.kVK_Escape, .kVK_ANSI_1, .kVK_ANSI_2, .kVK_ANSI_3, .kVK_ANSI_4, .kVK_ANSI_5, .kVK_ANSI_6, .kVK_ANSI_7, .kVK_ANSI_8,
                    .kVK_ANSI_9, .kVK_ANSI_0, .kVK_ANSI_Minus, .kVK_ANSI_Equal, .kVK_Delete, .kVK_Tab]),
            (0x10, [.kVK_ANSI_Q, .kVK_ANSI_W, .kVK_ANSI_E, .kVK_ANSI_R, .kVK_ANSI_T, .kVK_ANSI_Y, .kVK_ANSI_U, .kVK_ANSI_I, .kVK_ANSI_O,
                    .kVK_ANSI_P, .kVK_ANSI_LeftBracket, .kVK_ANSI_RightBracket, .kVK_Return, .kVK_Control]),
            (0x1e, [.kVK_ANSI_A, .kVK_ANSI_S, .kVK_ANSI_D, .kVK_ANSI_F, .kVK_ANSI_G, .kVK_ANSI_H, .kVK_ANSI_J, .kVK_ANSI_K, .kVK_ANSI_L,
                    .kVK_ANSI_Semicolon, .kVK_ANSI_Quote, .kVK_ANSI_Grave, .kVK_Shift, .kVK_ANSI_Backslash]),
            (0x2c, [.kVK_ANSI_Z, .kVK_ANSI_X, .kVK_ANSI_C, .kVK_ANSI_V, .kVK_ANSI_B, .kVK_ANSI_N, .kVK_ANSI_M, .kVK_ANSI_Comma,
                    .kVK_ANSI_Period, .kVK_ANSI_Slash]),
            (0x37, [.kVK_ANSI_KeypadMultiply, .kVK_Option, .kVK_Space]),
            (0x3b, [.kVK_F1, .kVK_F2, .kVK_F3, .kVK_F4, .kVK_F5, .kVK_F6, .kVK_F7, .kVK_F8, .kVK_F9, .kVK_F10, .kVK_ANSI_KeypadClear, .kVK_F14,
                    .kVK_ANSI_Keypad7, .kVK_ANSI_Keypad8, .kVK_ANSI_Keypad9, .kVK_ANSI_KeypadMinus, .kVK_ANSI_Keypad4, .kVK_ANSI_Keypad5,
                    .kVK_ANSI_Keypad6, .kVK_ANSI_KeypadPlus, .kVK_ANSI_Keypad1, .kVK_ANSI_Keypad2, .kVK_ANSI_Keypad3, .kVK_ANSI_Keypad0,
                    .kVK_ANSI_KeypadDecimal]),
            (0x56, [.kVK_ISO_Section, .kVK_F11, .kVK_F12]),
            (0x60, [.kVK_ANSI_KeypadEnter]),
            (0x63, [.kVK_ANSI_KeypadDivide, .kVK_Home, .kVK_UpArrow, .kVK_PageUp, .kVK_LeftArrow, .kVK_RightArrow, .kVK_End, .kVK_DownArrow,
                    .kVK_PageDown, .kVK_Help, .kVK_ForwardDelete, .kVK_F13, .kVK_F15]),
        ]
        return Dictionary(uniqueKeysWithValues: rows.flatMap { row in
            row.keys.enumerated().map { ($1, [KeyboardMatrixLocation(row: (row.first + $0) >> 4, col: (row.first + $0) & 0xf)]) }
        })
    }()


    // MARK: - The Mac keyboard's map (Settings > Keyboard)

    static let keyMapKeys = ["KeyboardMap", "KeyboardMap994", "KeyboardMapGeneve", "KeyboardMap998"]
    static func keyMapKey(_ keyboard: KeyboardKind) -> String { keyMapKeys[keyboard.rawValue] }

    static func defaultKeyMap(_ keyboard: KeyboardKind) -> KeyMap {
        switch keyboard {
        case .ti99_4a: return KeyMap(plain: keyMatrixMap, shifted: keyShiftMatrixMap, keyboard)
        case .ti99_4: return KeyMap(plain: keyMatrixMap994, shifted: keyShiftMatrixMap994, keyboard)
        case .geneve: return KeyMap(plain: geneveKeys, shifted: [:], keyboard)
        case .ti99_8: return KeyMap(plain: keyMatrixMap998, shifted: [:], keyboard)
        }
    }

    /// One per KeyboardKind. Main thread.
    private var keyMaps: [KeyMap]

    func macKeyMap(_ keyboard: KeyboardKind) -> KeyMap { keyMaps[keyboard.rawValue] }

    func setMacKeyMap(_ map: KeyMap, _ keyboard: KeyboardKind) {
        releaseAllKeys()
        keyMaps[keyboard.rawValue] = map
        let keys = Self.joystickKeys(from: joystickKeyCodes, keyMaps: keyMaps)
        TMS9900CPU.shared.synchronized { joystickKeys = keys }
        if (map == Self.defaultKeyMap(keyboard)) {
            UserDefaults.standard.removeObject(forKey: Self.keyMapKey(keyboard))
        } else {
            UserDefaults.standard.set(map.saved, forKey: Self.keyMapKey(keyboard))
        }
    }

    private struct HeldKey {
        let mac: MacKey
        let ti: TIKey
        var isKeyDelayed = false    // the 99/4's SHIFT is down, and the key follows
    }
    // The Mac keys that are down, and the matrix cells they hold
    private var heldKeys: [CGKeyCode: HeldKey] = [:]
    private var heldCells: [KeyboardMatrixLocation] = []

    /// A Mac key going down or up. The entry found when it went down is the one released, whatever
    /// the modifiers are by then. Returns false if it's no TI key.
    private func setMacKeyPressed(keyCode: CGKeyCode, isPressed: Bool, modifierFlags: NSEvent.ModifierFlags) -> Bool {
        if (IRHandsets.shared.applyKeyEvent(keyCode, isPressed: isPressed)) { return true }
        let isGeneve = geneveKeyboard != nil
        let joystickKey = joystickKeys.firstIndex { $0.code == keyCode }
        if let joystickKey {
            matrix[joystickKeys[joystickKey].row][6 + joystickKeys[joystickKey].stick] = isPressed
            if (!isPressed) {
                joystickKeyPressTime[joystickKey] = 0
            }
        }
        guard isPressed else {
            guard let held = heldKeys.removeValue(forKey: keyCode) else { return joystickKey != nil }
            if (held.ti == .paperFeed) { MemoryBus.shared.thermalPrinter.pressFeed(false) }
            updateHeldCells()
            return true
        }
        guard heldKeys[keyCode] == nil else { return true }
        let fortyKey = Console.current.hasFortyKeyKeyboard
        let found = macKeyMap(Console.current.keyboard).lookup(keyCode, modifiers: Self.modifierBits(modifierFlags))
        if (found?.ti == .paperFeed) {
            guard MemoryBus.shared.thermalPrinter.isEnabled else { return joystickKey != nil }
            MemoryBus.shared.thermalPrinter.pressFeed(true)
        } else if let joystickKey, (found?.mac.modifierBits ?? 0) == 0 {
            if (isGeneve) {
                // Its keyboard sends the key too, unless software is reading that joystick
                let sinceScan = DispatchTime.now().uptimeNanoseconds &- lastJoystickScanTime[joystickKeys[joystickKey].stick]
                if (sinceScan < Self.joystickScanWindowNanoseconds) { return true }
            } else {
                // Its own cells are read through joystickKeyPressTime
                isJoystickKeyPasted[joystickKey] = false
                joystickKeyPressTime[joystickKey] = max(DispatchTime.now().uptimeNanoseconds, 1)
                return true
            }
        }
        guard let found else { return false }
        var held = HeldKey(mac: found.mac, ti: found.ti)
        // The 99/4's KSCAN reads SHIFT before the key's column, so the key follows it (as setFortyKeyCombo)
        held.isKeyDelayed = fortyKey && (found.ti.layer == .shift) && !heldCells.contains(Self.shift994)
        heldKeys[keyCode] = held
        updateHeldCells()
        if (held.isKeyDelayed) {
            let epoch = pacingEpoch
            DispatchQueue.main.asyncAfter(deadline: .now() + .nanoseconds(Int(Self.fortyKeyComboDelayNanoseconds))) { [self] in
                guard epoch == pacingEpoch, heldKeys[keyCode]?.mac == found.mac else { return }
                heldKeys[keyCode]?.isKeyDelayed = false
                updateHeldCells()
            }
        }
        return true
    }

    /// Presses the held keys' cells. A Mac modifier that's part of a held key's entry isn't a TI key meanwhile.
    private func updateHeldCells() {
        let keyboard = Console.current.keyboard
        let usedModifiers = heldKeys.values.reduce(0) { $0 | $1.mac.modifierBits }
        var modifierCells: [KeyboardMatrixLocation] = []
        var keyCells: [KeyboardMatrixLocation] = []
        for (code, held) in heldKeys where !MacKey.modifiers.contains(where: { ($0.key == code) && (usedModifiers & $0.bit != 0) }) {
            let cells = held.ti.cells(keyboard)
            modifierCells += cells.dropLast()
            if (!held.isKeyDelayed) { keyCells += cells.suffix(1) }
        }
        let cells = modifierCells + keyCells
        // Keys go up before modifiers, and down after them
        for loc in heldCells.reversed() where !cells.contains(loc) { setCell(loc, false) }
        for loc in cells where !heldCells.contains(loc) { setCell(loc, true) }
        heldCells = cells
    }

    private func setCell(_ loc: KeyboardMatrixLocation, _ isPressed: Bool) {
        if let geneveKeyboard {
            geneveKeyboard.setKey(UInt8(loc.row << 4 | loc.col), isPressed)
        } else {
            matrix[loc.row][loc.col + (Console.current.isTI998 ? Self.firstColumn998 : 0)] = isPressed
        }
    }

    private static func modifierBits(_ flags: NSEvent.ModifierFlags) -> Int {
        (flags.contains(.shift) ? MacKey.shift : 0) | (flags.contains(.control) ? MacKey.control : 0) | (flags.contains(.option) ? MacKey.option : 0)
    }

    // MARK: - TextPaster's keys, on the built-in map

    // Returns false if key is not part of the emulated keyboard
    func setKeyPressed(keyCode: CGKeyCode, isPressed: Bool, modifierFlags: NSEvent.ModifierFlags) -> Bool {
        if (geneveKeyboard != nil) {
            guard let key = Self.geneveKeys[keyCode]?.last else { return false }
            setCell(key, isPressed)
            return true
        }
        let joystickKey = joystickKeys.firstIndex { $0.code == keyCode }
        if let joystickKey {
            // The joystick line goes in the matrix; the key's own cells are read through joystickKeyPressTime
            matrix[joystickKeys[joystickKey].row][6 + joystickKeys[joystickKey].stick] = isPressed
            if (!isPressed) {
                joystickKeyPressTime[joystickKey] = 0
            }
        }

        if (modifierFlags.contains(.shift)) {
            if let locs = keyShiftMap[keyCode] {
                if (isPressed) {
                    // remember so we can un-press this combo
                    lastShiftedKey = keyCode
                }
                for loc in locs {
                    setCell(loc, isPressed)
                }
                return true
            }
        }
        
        if (!isPressed && keyCode == .kVK_Shift) {
            if let lsk = lastShiftedKey {
                // undo the shifted combo
                lastShiftedKey = nil
                if let locs = keyShiftMap[lsk] {
                    for loc in locs {
                        setCell(loc, isPressed)
                    }
                }
            }
        }
        
        if let joystickKey {
            isJoystickKeyPasted[joystickKey] = true
            joystickKeyPressTime[joystickKey] = isPressed ? max(DispatchTime.now().uptimeNanoseconds, 1) : 0
            return true
        }

        if let locs = keyMap[keyCode] {
            if (Console.current.hasFortyKeyKeyboard) && (locs.count > 1) {
                setFortyKeyCombo(keyCode: keyCode, locs: locs, isPressed: isPressed)
                return true
            }
            for loc in locs {
                setCell(loc, isPressed)
            }
            return true
        }
        
        return false
    }

    /// Whether the Mac key, with Mac Shift held, has its own TI combo (so TI SHIFT isn't added)
    func hasShiftedMapping(_ keyCode: CGKeyCode) -> Bool {
        keyShiftMap[keyCode] != nil
    }

    /// Whether the Mac key reaches the emulated keyboard on its own
    func hasMapping(_ keyCode: CGKeyCode) -> Bool {
        keyMap[keyCode] != nil
    }

    // MARK: - Key event pacing

    // A key must be held this long for KSCAN to see it, and stay up this long before the next
    // paced press. Programs scan the keyboard as rarely as once a frame.
    static let minimumHoldNanoseconds: UInt64 = 60_000_000
    static let minimumGapNanoseconds: UInt64 = 30_000_000
    // A modifier goes up this long after the last key it was held for
    private static let modifierReleaseLagNanoseconds: UInt64 = 10_000_000

    private var pacingEpoch = 0
    private var keyPressStart: [CGKeyCode: UInt64] = [:]   // when each key's press took effect
    private var keyAvailable: [CGKeyCode: UInt64] = [:]    // when each key may be pressed again
    private var nextPressTime: UInt64 = 0                  // presses wait for paced releases
    private var latestReleaseTime: UInt64 = 0              // latest release, applied or scheduled

    /// Applies a key event from the Mac keyboard (main thread). Taps shorter than the minimum hold,
    /// such as synthetic events whose key-up arrives with the key-down, are stretched: the release
    /// waits until the key has been held long enough, and later presses wait until it's up, so
    /// a burst of events is typed one key at a time and in order. Ordinary typing isn't delayed.
    /// Returns false if the key isn't part of the emulated keyboard.
    func applyKeyEvent(keyCode: CGKeyCode, isPressed: Bool, modifierFlags: NSEvent.ModifierFlags, isModifier: Bool = false) -> Bool {
        if (geneveKeyboard != nil && isPressed) { setCapsLock(modifierFlags.contains(.capsLock)) }
        // A release goes with its press, which may have been found with modifiers that are up now
        let isMapped = (!isPressed && (keyPressStart[keyCode] != nil)) || joystickKeys.contains { $0.code == keyCode }
            || IRHandsets.shared.hasKey(keyCode) || (macKeyMap(Console.current.keyboard).lookup(keyCode, modifiers: Self.modifierBits(modifierFlags)) != nil)
        guard isMapped else {
            return setMacKeyPressed(keyCode: keyCode, isPressed: isPressed, modifierFlags: modifierFlags)
        }
        let now = DispatchTime.now().uptimeNanoseconds
        var time: UInt64
        if (isPressed) {
            time = max(now, nextPressTime, keyAvailable[keyCode] ?? 0)
            keyPressStart[keyCode] = time
        } else {
            time = max(now, (keyPressStart.removeValue(forKey: keyCode) ?? 0) + Self.minimumHoldNanoseconds)
            if (isModifier) && (latestReleaseTime > now) {
                time = max(time, latestReleaseTime + Self.modifierReleaseLagNanoseconds)
            }
            latestReleaseTime = max(latestReleaseTime, time)
            if (time > now) {
                // A paced release: nothing is pressed until it's up
                nextPressTime = max(nextPressTime, time + Self.minimumGapNanoseconds)
            }
            keyAvailable[keyCode] = time + Self.minimumGapNanoseconds
        }
        if (time <= now) {
            return setMacKeyPressed(keyCode: keyCode, isPressed: isPressed, modifierFlags: modifierFlags)
        }
        let epoch = pacingEpoch
        DispatchQueue.main.asyncAfter(deadline: DispatchTime(uptimeNanoseconds: time)) { [self] in
            guard epoch == pacingEpoch else { return }
            _ = setMacKeyPressed(keyCode: keyCode, isPressed: isPressed, modifierFlags: modifierFlags)
        }
        return true
    }

    // The TI-99/4's SHIFT, as a key in combos
    private static let shift994 = KeyboardMatrixLocation(row: 4, col: 0)
    // Combos waiting for, or holding, their key after SHIFT
    private var fortyKeyCombosHeld: Set<CGKeyCode> = []

    /// A TI-99/4 combo (SHIFT plus a key) is pressed as a person would: SHIFT first, then the key
    /// a little later. Its KSCAN reads SHIFT (column 0) before the key's column, so pressing both
    /// at once sometimes gave the plain key.
    private func setFortyKeyCombo(keyCode: CGKeyCode, locs: [KeyboardMatrixLocation], isPressed: Bool) {
        let isShift = { (loc: KeyboardMatrixLocation) in (loc.row == Self.shift994.row) && (loc.col == Self.shift994.col) }
        if (isPressed) {
            fortyKeyCombosHeld.insert(keyCode)
            for loc in locs where isShift(loc) {
                matrix[loc.row][loc.col] = true
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(40)) { [self] in
                guard fortyKeyCombosHeld.contains(keyCode) else { return }
                for loc in locs where !isShift(loc) {
                    matrix[loc.row][loc.col] = true
                }
            }
        } else {
            fortyKeyCombosHeld.remove(keyCode)
            for loc in locs where !isShift(loc) {
                matrix[loc.row][loc.col] = false
            }
            for loc in locs where isShift(loc) {
                matrix[loc.row][loc.col] = false
            }
        }
    }
    
    // Alpha Lock latches mechanically, like Caps Lock, so it follows Caps Lock's on/off state, or its opposite
    static let alphaLockOppositeKey = "AlphaLockOppositeCapsLock"
    private static let alphaLock = KeyboardMatrixLocation(row: 4, col: 8)

    // Releases every held key, e.g. when the window loses focus and the key-up events would go
    // elsewhere. Alpha Lock is a latch rather than a held key, so it's left alone. Writes each
    // element in place, so the CPU thread reading the matrix never sees it reallocated.
    func releaseAllKeys() {
        geneveKeyboard?.releaseAll()
        IRHandsets.shared.releaseKeys()
        lastShiftedKey = nil
        pacingEpoch += 1
        if heldKeys.values.contains(where: { $0.ti == .paperFeed }) { MemoryBus.shared.thermalPrinter.pressFeed(false) }
        heldKeys.removeAll()
        heldCells.removeAll()
        keyPressStart.removeAll()
        keyAvailable.removeAll()
        nextPressTime = 0
        latestReleaseTime = 0
        fortyKeyCombosHeld.removeAll()
        for i in joystickKeyPressTime.indices {
            joystickKeyPressTime[i] = 0
        }
        for row in 0..<matrix.count {
            for col in 0..<matrix[row].count
            where !((row == Self.alphaLock.row) && (col == Self.alphaLock.col)) {
                matrix[row][col] = false
            }
        }
    }

    /// Caps Lock's state, from the Mac (or the setting changed)
    func setCapsLock(_ isOn: Bool) {
        let isLocked = isOn != UserDefaults.standard.bool(forKey: Self.alphaLockOppositeKey)
        geneveKeyboard?.setCapsLock(isLocked)
        setAlphaLock(isLocked)
    }

    /// TextPaster's {ALPHA ON}, which is the Geneve's Caps Lock
    func setPastedAlphaLock(_ isLocked: Bool) {
        geneveKeyboard?.setCapsLock(isLocked)
        setAlphaLock(isLocked)
    }

    /// TextPaster is about to type: the Geneve's Caps Lock would swap the letters' case, so it goes off
    /// until the next key on the Mac's keyboard
    func prepareForPaste() {
        geneveKeyboard?.setCapsLock(false)
    }

    private func setAlphaLock(_ isLocked: Bool) {
        matrix[Self.alphaLock.row][Self.alphaLock.col] = isLocked
    }

    // MARK: - Joystick keys

    // The Mac keys that are joystick lines, chosen in Settings > Joysticks. By default the arrows and
    // E/S/D/X are joystick 1 and Q its fire, and I/J/K/M are joystick 2 and Y its fire, as in the
    // split keyboard. They're also keys (the arrows are FCTN-E/S/D/X, SHIFT on the 99/4).
    // A program that reads both, like Hunt the Wumpus, moved twice per press, so while software
    // scans a key's joystick (in the last joystickScanWindow) the key is that joystick alone.
    static let joystickKeysKey = "JoystickKeys"
    static let joystickKeysPerLine = 2
    static let noKey = -1
    static let defaultJoystickKeyCodes: [Int] = [
        .kVK_ANSI_Q, nil,  .kVK_ANSI_S, .kVK_LeftArrow,  .kVK_ANSI_D, .kVK_RightArrow,  .kVK_ANSI_X, .kVK_DownArrow,  .kVK_ANSI_E, .kVK_UpArrow,
        .kVK_ANSI_Y, nil,  .kVK_ANSI_J, nil,             .kVK_ANSI_K, nil,              .kVK_ANSI_M, nil,             .kVK_ANSI_I, nil,
    ].map { (key: CGKeyCode?) in key.map(Int.init) ?? noKey }

    /// Two key codes (or noKey) per joystick line, at `joystickKeySlot`. A key is in at most one. Main thread.
    private(set) var joystickKeyCodes: [Int]

    static func joystickKeySlot(stick: Int, row: Int, index: Int) -> Int {
        (stick * GameControllerJoysticks.rowNames.count + row) * joystickKeysPerLine + index
    }

    private struct JoystickKey {
        let code: CGKeyCode
        let stick: Int      // 0 or 1
        let row: Int
        // The key's own cells on the 4A's keyboard, the 99/4's and the 99/8's, none for a key the TI doesn't have
        let cells: [[KeyboardMatrixLocation]]
        let pasteCells: [[KeyboardMatrixLocation]]  // the same on the built-in map
    }
    // One per slot in use. Replaced only between CPU instructions, since the CPU thread reads it
    private var joystickKeys: [JoystickKey]

    private static func joystickKeys(from codes: [Int], keyMaps: [KeyMap]) -> [JoystickKey] {
        codes.enumerated().compactMap { slot, code in
            guard code != noKey else { return nil }
            let (stick, row) = (slot / joystickKeysPerLine).quotientAndRemainder(dividingBy: GameControllerJoysticks.rowNames.count)
            let key = CGKeyCode(code)
            return JoystickKey(code: key, stick: stick, row: row,
                               cells: [.ti99_4a, .ti99_4, .ti99_8].map { (keyboard: KeyboardKind) in keyMaps[keyboard.rawValue].keys[MacKey(key)]?.cells(keyboard) ?? [] },
                               pasteCells: [keyMatrixMap[key] ?? [], keyMatrixMap994[key] ?? [], keyMatrixMap998[key] ?? []])
        }
    }

    private static func savedJoystickKeyCodes() -> [Int] {
        guard let codes = UserDefaults.standard.array(forKey: joystickKeysKey) as? [Int], codes.count == defaultJoystickKeyCodes.count,
              codes.allSatisfy({ (noKey...0x7F).contains($0) }) else {
            return defaultJoystickKeyCodes
        }
        return codes
    }

    /// Gives a joystick line this key, taking it from any other line (main thread)
    func setJoystickKey(_ code: Int, slot: Int) {
        var codes = joystickKeyCodes.map { $0 == code ? Self.noKey : $0 }
        codes[slot] = code
        setJoystickKeyCodes(codes)
    }

    func setJoystickKeyCodes(_ codes: [Int]) {
        // A held key's release would otherwise go to its new line
        releaseAllKeys()
        joystickKeyCodes = codes
        let keys = Self.joystickKeys(from: codes, keyMaps: keyMaps)
        TMS9900CPU.shared.synchronized { joystickKeys = keys }
        UserDefaults.standard.set(codes, forKey: Self.joystickKeysKey)
    }

    private static let joystickScanWindowNanoseconds: UInt64 = 500_000_000
    // The 99/4's KSCAN reads SHIFT before the key's column, so the key follows SHIFT (as setFortyKeyCombo)
    private static let fortyKeyComboDelayNanoseconds: UInt64 = 40_000_000

    // When each joystick key went down (main thread), 0 while up; fixed storage read by the CPU thread
    private var joystickKeyPressTime: [UInt64] = Array(repeating: 0, count: defaultJoystickKeyCodes.count)
    private var isJoystickKeyPasted: [Bool] = Array(repeating: false, count: defaultJoystickKeyCodes.count)
    // When software last read each joystick's column (CPU thread)
    private var lastJoystickScanTime: [UInt64] = [0, 0]

    private func isJoystickKeyCellPressed(row: Int, col: Int) -> Bool {
        guard joystickKeyPressTime.contains(where: { $0 != 0 }) else {
            return false
        }
        let now = DispatchTime.now().uptimeNanoseconds
        let fortyKey = Console.current.hasFortyKeyKeyboard
        for (index, key) in joystickKeys.enumerated() where joystickKeyPressTime[index] != 0 {
            let pressTime = joystickKeyPressTime[index]
            let cells = (isJoystickKeyPasted[index] ? key.pasteCells : key.cells)[fortyKey ? 1 : Console.current.isTI998 ? 2 : 0]
            // A pasted key is typing, not the joystick: the 99/4 reads the joystick columns while it waits for keys
            let isPasted = cells.contains { $0.row * 16 + $0.col == pasteWatchCell } || ((pasteWatchCell >= 0) && key.code.isModifier)
            if !isPasted && (now &- lastJoystickScanTime[key.stick] < Self.joystickScanWindowNanoseconds) {
                continue
            }
            let isShiftCombo = fortyKey && cells.contains(Self.shift994)
            for loc in cells where (loc.row == row) && (loc.col == col) {
                if !isShiftCombo || (loc == Self.shift994) || (now >= pressTime + Self.fortyKeyComboDelayNanoseconds) {
                    return true
                }
            }
        }
        return false
    }

    // Columns 6 and 7 are joysticks 1 and 2; game controllers add to the keyboard's joystick keys
    /// `peek` (the CRU Explorer) reads without counting as a scan: no paste pacing, no joystick scan time.
    func isKeyPressed(row: Int, col: Int, peek: Bool = false) -> Bool {
        let isPressed = isCellPressed(row: row, col: col, peek: peek)
        if (Console.current.isTI998 && !peek) { startSplitScan998(joystick: col - 6) }
        guard (col < keyColumnCount), !peek, !Console.current.isTI998 else {
            return isPressed
        }
        return trackScan(row: row, col: col, isPressed: isPressed)
    }

    /// The TI-99/8's keyboard, whose joysticks `isKeyPressed` reads
    func is998KeyPressed(row: Int, col: Int, peek: Bool) -> Bool {
        let isPressed = matrix[row][col + Self.firstColumn998] || isJoystickKeyCellPressed(row: row, col: col)
        guard !peek else { return isPressed }
        let isSeen = trackScan(row: row, col: col, isPressed: isPressed)
        return row == 4 && col == 0 ? needsAlphaLockPress998 : isSeen
    }

    /// The TI-99/8's ALPHA LOCK doesn't latch: KSCAN changes the case each time it goes down, and keeps it at >83C3 (bit 0:
    /// capitals, bit 7: the key is down). So it's pressed by itself until that agrees with Caps Lock.
    private var needsAlphaLockPress998: Bool {
        let state = MemoryBus.shared.ti998?.peek(0x83c3) ?? 0
        return (state & 0x80) == 0 && ((state & 1) != 0) != matrix[Self.alphaLock.row][Self.alphaLock.col]
    }

    private func isCellPressed(row: Int, col: Int, peek: Bool = false) -> Bool {
        if (col >= 6) && (col <= 7) && !peek {
            lastJoystickScanTime[col - 6] = DispatchTime.now().uptimeNanoseconds
        }
        if (matrix[row][col]) || ((col < 6) && isJoystickKeyCellPressed(row: row, col: col)) {
            return true
        }
        let joystick = col - 6
        return ((joystick >= 0) && (joystick < GameControllerJoysticks.joystickCount) &&
                GameControllerJoysticks.shared.isPressed(joystick: joystick, row: row))
    }

    // MARK: - Paste pacing

    /// TextPaster's key is paced by the TI's own scans, so a paste runs at any CPU speed (turbo
    /// included) without KSCAN seeing a key held long enough to repeat. The console's KSCAN reads
    /// columns 5 down to 0, all rows at once, but jumps to column 0 (the modifiers) as soon as it finds
    /// a key; so a pass ends with a read of column 0 straight after another column's. The ISR's QUIT check
    /// reads column 0 alone, between KSCAN calls, so it never ends one. KSCAN reports a new key the
    /// first pass it sees one (its "debounce" only remembers the key and waits ~10 ms) and forgets it
    /// after one pass without it, so one pass each way is enough.
    enum PasteScanEvent {
        case seen       // a pass saw the key down
        case released   // enough passes saw it down, then up
    }

    static let pasteHoldPasses = 1
    static let pasteReleasePasses = 1
    // The 99/4's KSCAN (>0378) keeps the last key of each half of the keyboard (>83C2, >83C4) and
    // clears one only on an empty scan run for that half, so one pass each way lost keys there
    private var holdPasses: Int { Console.current.hasFortyKeyKeyboard ? 2 : Self.pasteHoldPasses }
    private var releasePasses: Int { Console.current.hasFortyKeyKeyboard ? 2 : Self.pasteReleasePasses }
    // The 99/4's GPL SCAN calls KSCAN up to three times, so its passes alone held a key well under
    // a millisecond; the title screen and menu then never saw it down. Hold it, and keep it up, for
    // emulated time as well: 20 ms of CPU cycles, so turbo still speeds the paste (5 ms was enough)
    private var minPasteCycles: UInt64 { Console.current.hasFortyKeyKeyboard ? 20 * 3003 : 0 }
    /// CPU cycles run since launch (CPU thread)
    var cpuCycles: UInt64 = 0
    private var pastePhaseStart: UInt64 = 0

    /// Called on the main queue as passes see the watched key, with watchPastedKey's id
    var onPasteScan: ((PasteScanEvent, Int) -> Void)?
    // Main queue; read by the CPU thread to tag its events, so a late one for an earlier key is ignored
    private var pasteWatchID = 0

    // Written on the main queue, read on the CPU thread (single words, like the matrix cells):
    // the watched cell as row * 16 + col, or -1
    private var pasteWatchCell = -1
    // CPU thread: 1 waiting for passes with the key down, 2 the key hidden, waiting for passes with it up
    private var pastePhase = 0
    private var pastePasses = 0
    private var lastScanColumn = 0
    /// The TI-99/8's scan has read a column other than 0 and 11 since it last came to 0
    private var hasScannedKeys998 = false
    /// Keyboard scan passes since launch (CPU thread writes, others read)
    private(set) var scanPassCount = 0
    /// Uptime of the last system reset (power-up included), in nanoseconds (CPU thread writes, TextPaster reads)
    var lastSystemReset: UInt64 = 0
    private var isScanningColumn0 = false
    private var scanSawKey = false
    // Hides every key once the TI has seen the pasted one, so the release is exact (main-thread
    // timing would hold it for a variable number of passes)
    private var isPasteGateClosed = false
    private var isPasteHold = false

    private var keyColumnCount: Int {
        Console.current.hasFortyKeyKeyboard ? 5 : 6
    }

    /// The matrix cell that identifies the key when TextPaster presses it, with or without Mac Shift:
    /// the last of its key cells, after any modifier
    func pasteCell(for keyCode: CGKeyCode, shift: Bool) -> KeyboardMatrixLocation? {
        let locs = (shift ? keyShiftMap[keyCode] : nil) ?? keyMap[keyCode]
        return locs?.last { $0.col < 6 || geneveKeyboard != nil || Console.current.isTI998 }
    }

    /// TextPaster has pressed the key at `cell`; reports passes through onPasteScan with the returned id.
    /// A held key ({HOLD}) reports only .seen and never closes the gate, so it stays down for the TI.
    func watchPastedKey(_ cell: KeyboardMatrixLocation, hold: Bool = false, isModifier: Bool = false) -> Int {
        pasteWatchID += 1
        if let geneveKeyboard {
            // Its software takes scan codes, so the key is seen once its code is taken, and its release
            // needs no wait: the next key's code follows it
            let id = pasteWatchID
            func report(_ events: PasteScanEvent...) {
                DispatchQueue.main.async { [self] in events.forEach { onPasteScan?($0, id) } }
            }
            geneveKeyboard.whenAccepted(repeats: hold) { [self] in
                guard !isModifier, MemoryBus.shared.geneve?.runsTISoftware == true else {
                    if (hold) { report(.seen) } else { report(.seen, .released) }
                    return
                }
                // GPL mode's KSCAN tells which key is down when it's called, as the TI's does, so it has to see
                // the key both down and up
                afterGeneveKSCAN { [self] in
                    report(.seen)
                    guard !hold else { return }
                    geneveKeyboard.setKey(UInt8(cell.row << 4 | cell.col), false)
                    geneveKeyboard.whenAccepted(repeats: false) { [self] in afterGeneveKSCAN { report(.released) } }
                }
            }
            return id
        }
        isPasteHold = hold
        pastePasses = 0
        scanSawKey = false
        isScanningColumn0 = false
        // The TI-99/8's scan reads SHIFT first, so the key waits for the next pass, or it'd be seen without it
        isPasteGateClosed = Console.current.isTI998
        pastePhase = isPasteGateClosed ? 3 : 1
        pasteWatchCell = cell.row * 16 + cell.col
        return pasteWatchID
    }

    func endPasteWatch() {
        geneveKeyboard?.endWatch()
        pasteWatchCell = -1
        pastePhase = 0
        isPasteGateClosed = false
    }

    /// The Geneve's software looked whether a scan code is there (CPU thread)
    func countGeneveScan() {
        scanPassCount &+= 1
    }

    // CPU thread: what to do once a whole KSCAN has run, and the calls until then
    private var geneveKSCANHandler: (() -> Void)?
    private var geneveKSCANsLeft = 0

    /// Two calls: the first may already be running, so the second starting means one saw the keys as they are
    private func afterGeneveKSCAN(_ handler: @escaping () -> Void) {
        geneveKSCANsLeft = 2
        geneveKSCANHandler = handler
    }

    /// TI software on the Geneve called KSCAN (CPU thread) for `half` of the keyboard (>8374): 1 and 2 read a joystick
    func geneveKSCANStarted(half: Int) {
        scanPassCount &+= 1
        if (half == 1 || half == 2) { lastJoystickScanTime[half - 1] = DispatchTime.now().uptimeNanoseconds }
        guard let handler = geneveKSCANHandler else { return }
        geneveKSCANsLeft -= 1
        guard geneveKSCANsLeft == 0 else { return }
        geneveKSCANHandler = nil
        handler()
    }

    // CPU thread: counts KSCAN-style passes (TextPaster's {READY}), and paces a pasted key
    private func trackScan(row: Int, col: Int, isPressed: Bool) -> Bool {
        if (Console.current.isTI998) {
            // Its scan reads columns 0, 11 (SHIFT and FCTN), then 1 up to the first key it finds, then looks at 0 and 11
            // again. So the next pass has begun when column 0 comes up twice with only 11 between.
            if (col == 0) && (lastScanColumn != 0) {
                if (!hasScannedKeys998) { endScanPass() }
                hasScannedKeys998 = false
            } else if (col != 0 && col != 11) {
                hasScannedKeys998 = true
            }
        }
        let isSeen = isPressed && !isPasteGateClosed
        if (row * 16 + col == pasteWatchCell) && isSeen {
            scanSawKey = true
        }
        if (col == 0) && (lastScanColumn != 0) {
            isScanningColumn0 = true
        }
        lastScanColumn = col
        // The pass ends once KSCAN has read all of column 0 (STCR of 8 rows), so the gate never
        // hides a modifier, space or Enter from the pass that's seeing the key.
        if (col == 0) && (row == 7) && isScanningColumn0 {
            isScanningColumn0 = false
            endScanPass()
        }
        return isSeen
    }

    /// The TI-99/8's scan of half the keyboard (>8374 1 or 2, as games use) starts with that side's joystick, column 14 or 15.
    private func startSplitScan998(joystick: Int) {
        guard lastScanColumn != 14 + joystick else { return }
        endScanPass()
        lastScanColumn = 14 + joystick
        hasScannedKeys998 = true
    }

    private func endScanPass() {
        scanPassCount &+= 1
        if (pastePhase == 3) {
            isPasteGateClosed = false
            pastePhase = 1
        } else if (pastePhase == 1) && scanSawKey {
            pastePasses += 1
            if (pastePasses == 1) {
                pastePhaseStart = cpuCycles
                postPasteScan(.seen)
            }
            if (isPasteHold) {
                pastePhase = 0
            } else if (pastePasses >= holdPasses) && (cpuCycles &- pastePhaseStart >= minPasteCycles) {
                isPasteGateClosed = true
                pastePhase = 2
                pastePasses = 0
                pastePhaseStart = cpuCycles
            }
        } else if (pastePhase == 2) {
            pastePasses += 1
            if (pastePasses >= releasePasses) && (cpuCycles &- pastePhaseStart >= minPasteCycles) {
                pastePhase = 0
                postPasteScan(.released)
            }
        }
        scanSawKey = false
    }

    private func postPasteScan(_ event: PasteScanEvent) {
        let id = pasteWatchID
        DispatchQueue.main.async { [self] in
            onPasteScan?(event, id)
        }
    }
}


//  From: https://imgracehuang.medium.com/detecting-key-presses-in-macos-apps-using-swiftui-74c728631479

extension CGKeyCode
{
  /*
   * From Events.h in Carbon.framework
   *  Summary:
   *    Virtual keycodes
   *
   *  Discussion:
   *    These constants are the virtual keycodes defined originally in
   *    Inside Mac Volume V, pg. V-191. They identify physical keys on a
   *    keyboard. Those constants with "ANSI" in the name are labeled
   *    according to the key position on an ANSI-standard US keyboard.
   *    For example, kVK_ANSI_A indicates the virtual keycode for the key
   *    with the letter 'A' in the US keyboard layout. Other keyboard
   *    layouts may have the 'A' key label on a different physical key;
   *    in this case, pressing 'A' will generate a different virtual
   *    keycode.
   */
  static let kVK_ANSI_A                    : CGKeyCode = 0x00
  static let kVK_ANSI_S                    : CGKeyCode = 0x01
  static let kVK_ANSI_D                    : CGKeyCode = 0x02
  static let kVK_ANSI_F                    : CGKeyCode = 0x03
  static let kVK_ANSI_H                    : CGKeyCode = 0x04
  static let kVK_ANSI_G                    : CGKeyCode = 0x05
  static let kVK_ANSI_Z                    : CGKeyCode = 0x06
  static let kVK_ANSI_X                    : CGKeyCode = 0x07
  static let kVK_ANSI_C                    : CGKeyCode = 0x08
  static let kVK_ANSI_V                    : CGKeyCode = 0x09
  static let kVK_ANSI_B                    : CGKeyCode = 0x0B
  static let kVK_ANSI_Q                    : CGKeyCode = 0x0C
  static let kVK_ANSI_W                    : CGKeyCode = 0x0D
  static let kVK_ANSI_E                    : CGKeyCode = 0x0E
  static let kVK_ANSI_R                    : CGKeyCode = 0x0F
  static let kVK_ANSI_Y                    : CGKeyCode = 0x10
  static let kVK_ANSI_T                    : CGKeyCode = 0x11
  static let kVK_ANSI_1                    : CGKeyCode = 0x12
  static let kVK_ANSI_2                    : CGKeyCode = 0x13
  static let kVK_ANSI_3                    : CGKeyCode = 0x14
  static let kVK_ANSI_4                    : CGKeyCode = 0x15
  static let kVK_ANSI_6                    : CGKeyCode = 0x16
  static let kVK_ANSI_5                    : CGKeyCode = 0x17
  static let kVK_ANSI_Equal                : CGKeyCode = 0x18
  static let kVK_ANSI_9                    : CGKeyCode = 0x19
  static let kVK_ANSI_7                    : CGKeyCode = 0x1A
  static let kVK_ANSI_Minus                : CGKeyCode = 0x1B
  static let kVK_ANSI_8                    : CGKeyCode = 0x1C
  static let kVK_ANSI_0                    : CGKeyCode = 0x1D
  static let kVK_ANSI_RightBracket         : CGKeyCode = 0x1E
  static let kVK_ANSI_O                    : CGKeyCode = 0x1F
  static let kVK_ANSI_U                    : CGKeyCode = 0x20
  static let kVK_ANSI_LeftBracket          : CGKeyCode = 0x21
  static let kVK_ANSI_I                    : CGKeyCode = 0x22
  static let kVK_ANSI_P                    : CGKeyCode = 0x23
  static let kVK_ANSI_L                    : CGKeyCode = 0x25
  static let kVK_ANSI_J                    : CGKeyCode = 0x26
  static let kVK_ANSI_Quote                : CGKeyCode = 0x27
  static let kVK_ANSI_K                    : CGKeyCode = 0x28
  static let kVK_ANSI_Semicolon            : CGKeyCode = 0x29
  static let kVK_ANSI_Backslash            : CGKeyCode = 0x2A
  static let kVK_ANSI_Comma                : CGKeyCode = 0x2B
  static let kVK_ANSI_Slash                : CGKeyCode = 0x2C
  static let kVK_ANSI_N                    : CGKeyCode = 0x2D
  static let kVK_ANSI_M                    : CGKeyCode = 0x2E
  static let kVK_ANSI_Period               : CGKeyCode = 0x2F
  static let kVK_ANSI_Grave                : CGKeyCode = 0x32
  static let kVK_ANSI_KeypadDecimal        : CGKeyCode = 0x41
  static let kVK_ANSI_KeypadMultiply       : CGKeyCode = 0x43
  static let kVK_ANSI_KeypadPlus           : CGKeyCode = 0x45
  static let kVK_ANSI_KeypadClear          : CGKeyCode = 0x47
  static let kVK_ANSI_KeypadDivide         : CGKeyCode = 0x4B
  static let kVK_ANSI_KeypadEnter          : CGKeyCode = 0x4C
  static let kVK_ANSI_KeypadMinus          : CGKeyCode = 0x4E
  static let kVK_ANSI_KeypadEquals         : CGKeyCode = 0x51
  static let kVK_ANSI_Keypad0              : CGKeyCode = 0x52
  static let kVK_ANSI_Keypad1              : CGKeyCode = 0x53
  static let kVK_ANSI_Keypad2              : CGKeyCode = 0x54
  static let kVK_ANSI_Keypad3              : CGKeyCode = 0x55
  static let kVK_ANSI_Keypad4              : CGKeyCode = 0x56
  static let kVK_ANSI_Keypad5              : CGKeyCode = 0x57
  static let kVK_ANSI_Keypad6              : CGKeyCode = 0x58
  static let kVK_ANSI_Keypad7              : CGKeyCode = 0x59
  static let kVK_ANSI_Keypad8              : CGKeyCode = 0x5B
  static let kVK_ANSI_Keypad9              : CGKeyCode = 0x5C
  
  // keycodes for keys that are independent of keyboard layout
  static let kVK_Return                    : CGKeyCode = 0x24
  static let kVK_Tab                       : CGKeyCode = 0x30
  static let kVK_Space                     : CGKeyCode = 0x31
  static let kVK_Delete                    : CGKeyCode = 0x33
  static let kVK_Escape                    : CGKeyCode = 0x35
  static let kVK_Command                   : CGKeyCode = 0x37
  static let kVK_Shift                     : CGKeyCode = 0x38
  static let kVK_CapsLock                  : CGKeyCode = 0x39
  static let kVK_Option                    : CGKeyCode = 0x3A
  static let kVK_Control                   : CGKeyCode = 0x3B
  static let kVK_RightCommand              : CGKeyCode = 0x36 // Out of order
  static let kVK_RightShift                : CGKeyCode = 0x3C
  static let kVK_RightOption               : CGKeyCode = 0x3D
  static let kVK_RightControl              : CGKeyCode = 0x3E
  static let kVK_Function                  : CGKeyCode = 0x3F
  static let kVK_F17                       : CGKeyCode = 0x40
  static let kVK_VolumeUp                  : CGKeyCode = 0x48
  static let kVK_VolumeDown                : CGKeyCode = 0x49
  static let kVK_Mute                      : CGKeyCode = 0x4A
  static let kVK_F18                       : CGKeyCode = 0x4F
  static let kVK_F19                       : CGKeyCode = 0x50
  static let kVK_F20                       : CGKeyCode = 0x5A
  static let kVK_F5                        : CGKeyCode = 0x60
  static let kVK_F6                        : CGKeyCode = 0x61
  static let kVK_F7                        : CGKeyCode = 0x62
  static let kVK_F3                        : CGKeyCode = 0x63
  static let kVK_F8                        : CGKeyCode = 0x64
  static let kVK_F9                        : CGKeyCode = 0x65
  static let kVK_F11                       : CGKeyCode = 0x67
  static let kVK_F13                       : CGKeyCode = 0x69
  static let kVK_F16                       : CGKeyCode = 0x6A
  static let kVK_F14                       : CGKeyCode = 0x6B
  static let kVK_F10                       : CGKeyCode = 0x6D
  static let kVK_F12                       : CGKeyCode = 0x6F
  static let kVK_F15                       : CGKeyCode = 0x71
  static let kVK_Help                      : CGKeyCode = 0x72
  static let kVK_Home                      : CGKeyCode = 0x73
  static let kVK_PageUp                    : CGKeyCode = 0x74
  static let kVK_ForwardDelete             : CGKeyCode = 0x75
  static let kVK_F4                        : CGKeyCode = 0x76
  static let kVK_End                       : CGKeyCode = 0x77
  static let kVK_F2                        : CGKeyCode = 0x78
  static let kVK_PageDown                  : CGKeyCode = 0x79
  static let kVK_F1                        : CGKeyCode = 0x7A
  static let kVK_LeftArrow                 : CGKeyCode = 0x7B
  static let kVK_RightArrow                : CGKeyCode = 0x7C
  static let kVK_DownArrow                 : CGKeyCode = 0x7D
  static let kVK_UpArrow                   : CGKeyCode = 0x7E
  
  // ISO keyboards only
  static let kVK_ISO_Section               : CGKeyCode = 0x0A
  
  // JIS keyboards only
  static let kVK_JIS_Yen                   : CGKeyCode = 0x5D
  static let kVK_JIS_Underscore            : CGKeyCode = 0x5E
  static let kVK_JIS_KeypadComma           : CGKeyCode = 0x5F
  static let kVK_JIS_Eisu                  : CGKeyCode = 0x66
  static let kVK_JIS_Kana                  : CGKeyCode = 0x68
  
  var isModifier: Bool {
      return (.kVK_RightCommand...(.kVK_Function)).contains(self)
  }
  
  var baseModifier: CGKeyCode?
  {
      if (.kVK_Command...(.kVK_Control)).contains(self) || self == .kVK_Function {
          return self
      }
    
      switch self {
      case .kVK_RightShift: 
          return .kVK_Shift
      case .kVK_RightCommand: 
          return .kVK_Command
      case .kVK_RightOption: 
          return .kVK_Option
      case .kVK_RightControl: 
          return .kVK_Control
      default: 
          return nil
      }
  }

}
