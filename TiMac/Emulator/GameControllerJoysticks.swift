//
//  GameControllerJoysticks.swift
//  TiMac
//

import Foundation
import GameController

// Maps up to two game controllers onto the TI's two joysticks. The joysticks are wired into
// the keyboard matrix: joystick 1 is column 6 and joystick 2 is column 7, with rows
// 0=fire, 1=left, 2=right, 3=down, 4=up. KeyboardMatrix ORs this state into those columns,
// so the keyboard joystick keys keep working alongside the controllers.
final class GameControllerJoysticks {
    static let shared = GameControllerJoysticks()
    static let joystickCount = 2

    // Row bits per joystick, matching the keyboard matrix rows
    private static let fireBit: UInt8 = 1 << 0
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

        for (index, controller) in controllers.enumerated() {
            let joystick: Int? = (index < Self.joystickCount) ? index : nil
            controller.playerIndex = (joystick == 0) ? .index1 : ((joystick == 1) ? .index2 : .indexUnset)

            if let gamepad = controller.extendedGamepad {
                gamepad.valueChangedHandler = { [weak self] gamepad, _ in
                    guard let self = self, let joystick = joystick else { return }
                    if (MBX.shared.isAttached) {
                        self.joystickRows[joystick] = Self.rows(dpad: gamepad.dpad, fire: false)
                        Self.moveMBXStick(joystick, gamepad)
                    }
                    else {
                        self.joystickRows[joystick] = Self.rows(for: gamepad)
                    }
                }
            }
            else if let gamepad = controller.microGamepad {
                gamepad.valueChangedHandler = { [weak self] gamepad, _ in
                    guard let self = self, let joystick = joystick else { return }
                    self.joystickRows[joystick] = Self.rows(dpad: gamepad.dpad,
                                                            fire: gamepad.buttonA.isPressed || gamepad.buttonX.isPressed)
                }
            }
        }
    }


    // MARK: Input mapping

    // The TI joystick has one fire button, so every face button, shoulder, and trigger fires.
    // The d-pad and the left thumbstick both steer.
    private static func rows(for gamepad: GCExtendedGamepad) -> UInt8 {
        let fire = gamepad.buttonA.isPressed || gamepad.buttonB.isPressed ||
                   gamepad.buttonX.isPressed || gamepad.buttonY.isPressed ||
                   gamepad.leftShoulder.isPressed || gamepad.rightShoulder.isPressed ||
                   gamepad.leftTrigger.isPressed || gamepad.rightTrigger.isPressed
        return rows(dpad: gamepad.dpad, fire: fire) | rows(dpad: gamepad.leftThumbstick, fire: false)
    }

    /// The MBX's sticks are analog, with a knob (here the right thumbstick) and four buttons.
    private static func moveMBXStick(_ joystick: Int, _ gamepad: GCExtendedGamepad) {
        let auxiliary = [gamepad.buttonX, gamepad.buttonY, gamepad.buttonB]
        let trigger = gamepad.buttonA.isPressed || gamepad.leftShoulder.isPressed || gamepad.rightShoulder.isPressed ||
                      gamepad.leftTrigger.isPressed || gamepad.rightTrigger.isPressed
        MBX.shared.setStick(joystick) { stick in
            stick.x = gamepad.leftThumbstick.xAxis.value
            stick.y = -gamepad.leftThumbstick.yAxis.value
            if let knob = knob(x: gamepad.rightThumbstick.xAxis.value, y: gamepad.rightThumbstick.yAxis.value) {
                stick.knob = knob
            }
            stick.buttons = trigger ? 1 : 0
            for (index, button) in auxiliary.enumerated() where button.isPressed {
                stick.buttons |= 1 << (index + 1)
            }
        }
    }

    /// The knob's range is one full turn, with up in the middle, so it points where the thumbstick does.
    /// Nil near the center: a real knob stays where it was turned.
    private static func knob(x: Float, y: Float) -> Float? {
        guard hypot(x, y) >= thumbstickThreshold else { return nil }
        return 0.5 + atan2(x, y) / (2 * .pi)
    }

    private static func rows(dpad: GCControllerDirectionPad, fire: Bool) -> UInt8 {
        var rows: UInt8 = fire ? fireBit : 0
        let x = dpad.xAxis.value
        let y = dpad.yAxis.value
        if (x <= -thumbstickThreshold) { rows |= leftBit }
        if (x >= thumbstickThreshold) { rows |= rightBit }
        if (y <= -thumbstickThreshold) { rows |= downBit }
        if (y >= thumbstickThreshold) { rows |= upBit }
        return rows
    }
}
