//
//  GameControllerJoysticks.swift
//  TiMac
//

import Foundation
import GameController

// Maps up to two game controllers onto the TI's two joysticks. The joysticks are wired into
// the keyboard matrix: joystick 1 is column 6 and joystick 2 is column 7, with rows
// 0=fire, 1=left, 2=right, 3=down, 4=up. KeyboardMatrix ORs this state into those columns,
// so the keyboard joystick keys keep working alongside the controllers. What each button does is
// chosen in Settings > Joysticks, the same for both controllers.
final class GameControllerJoysticks {
    static let shared = GameControllerJoysticks()
    static let joystickCount = 2

    /// What a controller button does
    enum ButtonAction: Equatable {
        case none
        case line(Int)          // a joystick row: fire or a direction; on the MBX, a button of its stick
        case key(CGKeyCode)     // presses that Mac key

        // As saved: -1, the row or MBX button, or 1000 plus the key code
        init(saved: Int) {
            switch saved {
            case GameControllerJoysticks.rowNames.indices: self = .line(saved)
            case 1000...1127:                              self = .key(CGKeyCode(saved - 1000))
            default:                                       self = .none
            }
        }

        var saved: Int {
            switch self {
            case .none:          return -1
            case .line(let row): return row
            case .key(let code): return 1000 + Int(code)
            }
        }
    }

    static let buttonActionsKey = "ControllerButtons"
    /// In the order of `buttons(of:)`
    static let buttonNames = ["A / Cross", "B / Circle", "X / Square", "Y / Triangle",
                              "Left Shoulder / L1", "Right Shoulder / R1", "Left Trigger / L2", "Right Trigger / R2"]
    /// The TI joystick has one fire button, so every button fires
    static let defaultButtonActions = buttonNames.map { _ in ButtonAction.line(0) }

    /// The MBX's sticks have four buttons, so it has choices of its own
    static let mbxButtonActionsKey = "MBXControllerButtons"
    static let mbxButtonNames = ["Trigger", "Button 1", "Button 2", "Button 3"]
    static let defaultMBXButtonActions = [0, 3, 1, 2, 0, 0, 0, 0].map(ButtonAction.line)

    /// One per button (main thread)
    var buttonActions: [ButtonAction] {
        didSet { save(buttonActions, Self.buttonActionsKey) }
    }
    /// The same while the MBX is on the joystick port
    var mbxButtonActions: [ButtonAction] {
        didSet { save(mbxButtonActions, Self.mbxButtonActionsKey) }
    }

    private func save(_ actions: [ButtonAction], _ key: String) {
        UserDefaults.standard.set(actions.map(\.saved), forKey: key)
        assignJoysticks()
    }

    private static func savedActions(_ key: String) -> [ButtonAction]? {
        guard let saved = UserDefaults.standard.array(forKey: key) as? [Int], saved.count == buttonNames.count else { return nil }
        return saved.map(ButtonAction.init(saved:))
    }
    // The keys each joystick's controller is holding down (main thread)
    private var pressedKeys: [Set<CGKeyCode>] = Array(repeating: [], count: joystickCount)

    // Row bits per joystick, matching the keyboard matrix rows
    private static let leftBit: UInt8 = 1 << 1
    private static let rightBit: UInt8 = 1 << 2
    private static let downBit: UInt8 = 1 << 3
    private static let upBit: UInt8 = 1 << 4

    // Thumbstick deflection needed to register a direction
    private static let thumbstickThreshold: Float = 0.5

    // Written on the main queue by the controller handlers, read on the CPU thread. Fixed
    // storage that's never reallocated, so the CPU thread only ever sees single-byte writes.
    private let joystickRows = UnsafeMutablePointer<UInt8>.allocate(capacity: joystickCount)

    // Connected controllers in connection order; the first two drive joysticks 1 and 2
    private var controllers: [GCController] = []
    private var isStarted = false

    private init() {
        buttonActions = Self.savedActions(Self.buttonActionsKey) ?? Self.defaultButtonActions
        mbxButtonActions = Self.savedActions(Self.mbxButtonActionsKey) ?? Self.defaultMBXButtonActions
        joystickRows.initialize(repeating: 0, count: Self.joystickCount)
        heldRows.initialize(repeating: 0, count: Self.joystickCount)
    }

    // Must be called on the main thread
    func start() {
        guard (!isStarted) else {
            return
        }
        isStarted = true

        NotificationCenter.default.addObserver(forName: .GCControllerDidConnect, object: nil, queue: .main) { [weak self] notification in
            if let controller = notification.object as? GCController {
                self?.controllerDidConnect(controller)
            }
        }
        NotificationCenter.default.addObserver(forName: .GCControllerDidDisconnect, object: nil, queue: .main) { [weak self] notification in
            if let controller = notification.object as? GCController {
                self?.controllerDidDisconnect(controller)
            }
        }

        for controller in GCController.controllers() {
            controllerDidConnect(controller)
        }
    }

    func isPressed(joystick: Int, row: Int) -> Bool {
        return ((joystickRows[joystick] | heldRows[joystick]) & (UInt8(1) << row)) != 0
    }

    // Held from the Automation menu, ORed in like a controller (same storage rules as joystickRows)
    static let rowNames = ["Fire", "Left", "Right", "Down", "Up"]
    private let heldRows = UnsafeMutablePointer<UInt8>.allocate(capacity: joystickCount)

    func setHeld(joystick: Int, row: Int, _ isHeld: Bool) {
        heldRows[joystick] = isHeld ? heldRows[joystick] | (1 << row) : heldRows[joystick] & ~(1 << row)
    }

    func isHeld(joystick: Int, row: Int) -> Bool {
        return (heldRows[joystick] & (UInt8(1) << row)) != 0
    }

    func releaseHeld() {
        heldRows.update(repeating: 0, count: Self.joystickCount)
    }


    // MARK: Connection

    private func controllerDidConnect(_ controller: GCController) {
        guard (!controllers.contains(controller)) else {
            return
        }
        controllers.append(controller)
        assignJoysticks()
    }

    private func controllerDidDisconnect(_ controller: GCController) {
        controllers.removeAll { $0 == controller }
        assignJoysticks()
    }

    // Rebinds every controller's handlers so each one reports to its current joystick
    private func assignJoysticks() {
        joystickRows.update(repeating: 0, count: Self.joystickCount)
        for joystick in 0..<Self.joystickCount {
            setKeys([], joystick)
        }

        for (index, controller) in controllers.enumerated() {
            let joystick: Int? = (index < Self.joystickCount) ? index : nil
            controller.playerIndex = (joystick == 0) ? .index1 : ((joystick == 1) ? .index2 : .indexUnset)

            if let gamepad = controller.extendedGamepad {
                gamepad.valueChangedHandler = { [weak self] gamepad, _ in
                    guard let self = self, let joystick = joystick else { return }
                    if (MBX.shared.isAttached) {
                        self.joystickRows[joystick] = Self.rows(dpad: gamepad.dpad)
                        Self.moveMBXStick(joystick, gamepad, buttons: self.press(Self.buttons(of: gamepad), joystick, self.mbxButtonActions))
                    }
                    else {
                        if (IRHandsets.shared.isAttached) {
                            // Their joysticks have 15 positions an axis; at rest the d-pad and keys steer
                            let x = Int((gamepad.leftThumbstick.xAxis.value * 7).rounded()), y = Int((gamepad.leftThumbstick.yAxis.value * 7).rounded())
                            IRHandsets.shared.setStick(handset: joystick, x == 0 && y == 0 ? nil : (IRHandsets.center + x, IRHandsets.center + y))
                        }
                        self.joystickRows[joystick] = Self.rows(dpad: gamepad.dpad) | Self.rows(dpad: gamepad.leftThumbstick) |
                            self.press(Self.buttons(of: gamepad), joystick, self.buttonActions)
                    }
                }
            }
            else if let gamepad = controller.microGamepad {
                gamepad.valueChangedHandler = { [weak self] gamepad, _ in
                    guard let self = self, let joystick = joystick else { return }
                    let buttons = [gamepad.buttonA.isPressed, false, gamepad.buttonX.isPressed]
                    if (MBX.shared.isAttached) {
                        self.joystickRows[joystick] = Self.rows(dpad: gamepad.dpad)
                        let pressed = self.press(buttons, joystick, self.mbxButtonActions)
                        MBX.shared.setStick(joystick) { $0.buttons = pressed }
                    }
                    else {
                        self.joystickRows[joystick] = Self.rows(dpad: gamepad.dpad) | self.press(buttons, joystick, self.buttonActions)
                    }
                }
            }
        }
    }


    // MARK: Input mapping

    private static func buttons(of gamepad: GCExtendedGamepad) -> [Bool] {
        [gamepad.buttonA, gamepad.buttonB, gamepad.buttonX, gamepad.buttonY,
         gamepad.leftShoulder, gamepad.rightShoulder, gamepad.leftTrigger, gamepad.rightTrigger].map(\.isPressed)
    }

    /// Presses and releases the keys chosen for the buttons, and returns the joystick rows (or MBX
    /// buttons) chosen for them, a bit each
    private func press(_ buttons: [Bool], _ joystick: Int, _ actions: [ButtonAction]) -> UInt8 {
        var rows: UInt8 = 0
        var keys: Set<CGKeyCode> = []
        for (action, isPressed) in zip(actions, buttons) where isPressed {
            switch action {
            case .none:          break
            case .line(let row): rows |= 1 << row
            case .key(let code): keys.insert(code)
            }
        }
        setKeys(keys, joystick)
        return rows
    }

    private func setKeys(_ keys: Set<CGKeyCode>, _ joystick: Int) {
        let held = pressedKeys[joystick]
        pressedKeys[joystick] = keys
        for key in held.subtracting(keys) {
            _ = KeyboardMatrix.shared.applyKeyEvent(keyCode: key, isPressed: false, modifierFlags: [], isModifier: key.isModifier)
        }
        for key in keys.subtracting(held) {
            _ = KeyboardMatrix.shared.applyKeyEvent(keyCode: key, isPressed: true, modifierFlags: [], isModifier: key.isModifier)
        }
    }

    /// The MBX's sticks are analog, with a knob (here the right thumbstick) and four buttons.
    private static func moveMBXStick(_ joystick: Int, _ gamepad: GCExtendedGamepad, buttons: UInt8) {
        MBX.shared.setStick(joystick) { stick in
            stick.x = gamepad.leftThumbstick.xAxis.value
            stick.y = -gamepad.leftThumbstick.yAxis.value
            if let knob = knob(x: gamepad.rightThumbstick.xAxis.value, y: gamepad.rightThumbstick.yAxis.value) {
                stick.knob = knob
            }
            stick.buttons = buttons
        }
    }

    /// The knob's range is one full turn, with up in the middle, so it points where the thumbstick does.
    /// Nil near the center: a real knob stays where it was turned.
    private static func knob(x: Float, y: Float) -> Float? {
        guard hypot(x, y) >= thumbstickThreshold else { return nil }
        return 0.5 + atan2(x, y) / (2 * .pi)
    }

    private static func rows(dpad: GCControllerDirectionPad) -> UInt8 {
        var rows: UInt8 = 0
        let x = dpad.xAxis.value
        let y = dpad.yAxis.value
        if (x <= -thumbstickThreshold) { rows |= leftBit }
        if (x >= thumbstickThreshold) { rows |= rightBit }
        if (y <= -thumbstickThreshold) { rows |= downBit }
        if (y >= thumbstickThreshold) { rows |= upBit }
        return rows
    }
}
