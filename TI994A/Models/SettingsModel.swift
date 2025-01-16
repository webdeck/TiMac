//
//  SettingsModel.swift
//  TI994A
//
//  Created by Mike Riccio on 7/24/24.
//

import Foundation


class SettingsModel {
    static let memory32kEnabled = "Memory32kEnabled"
    static let cpuTurboMode = "CPUTurboMode"
    
    static let tipiEnabled = "TIPIEnabled"
    static let tipiAddress = "TIPIAddress"
    
    static let debugInstructions = "DebugInstructions"
    static let debugVDP = "DebugVDP"
    static let debugMemoryBus = "DebugMemoryBus"
    static let debugCRU = "DebugCRU"
    static let debugSound = "DebugSound"
    static let debugModules = "DebugModules"
    static let debugTIPI = "DebugTIPI"
    
    
    static func getMemory32kEnabled() -> Bool {
        return UserDefaults.standard.bool(forKey: Self.memory32kEnabled)
    }
    static func setMemory32kEnabled(_ newValue: Bool) {
        MemoryBus.shared.has32kExpansion = newValue
    }
    
    static func getCPUTurboMode() -> Bool {
        return UserDefaults.standard.bool(forKey: Self.cpuTurboMode)
    }
    static func setCPUTurboMode(_ newValue: Bool) {
        TMS9900CPU.shared.turboMode = newValue
    }
    
    static func getTIPIEnabled() -> Bool {
        return UserDefaults.standard.bool(forKey: Self.tipiEnabled)
    }
    static func setTIPIEnabled(_ newValue: Bool) {
        MemoryBus.shared.setDSREnabled(cruAddress: TIPIDSR.cruAddress, isEnabled: newValue)
    }
    
    static func getTIPIAddress() -> String {
        let addr = UserDefaults.standard.string(forKey: Self.tipiAddress) ?? "tipi"
        return "ws://\(addr):9901/tipi"
    }
    static func setTIPIAddress(_ newValue: String) {
        TIPIDSR.setTIPIAddress("ws://\(newValue):9901/tipi")
    }
    
    
    static func getDebugInstructions() -> Bool {
        return UserDefaults.standard.bool(forKey: Self.debugInstructions)
    }
    static func setDebugInstructions(_ newValue: Bool) {
        TMS9900CPU.shared.debugInstructions = newValue
    }
    
    static func getDebugVDP() -> Bool {
        return UserDefaults.standard.bool(forKey: Self.debugVDP)
    }
    static func setDebugVDP(_ newValue: Bool) {
        TMS9918AVDP.shared.debug = newValue
    }
    
    static func getDebugMemoryBus() -> Bool {
        return UserDefaults.standard.bool(forKey: Self.debugMemoryBus)
    }
    static func setDebugMemoryBus(_ newValue: Bool) {
        MemoryBus.shared.isDebug = newValue
    }
    
    static func getDebugCRU() -> Bool {
        return UserDefaults.standard.bool(forKey: Self.debugCRU)
    }
    static func setDebugCRU(_ newValue: Bool) {
        TMS9901CRU.shared.isDebug = newValue
    }
    
    static func getDebugSound() -> Bool {
        return UserDefaults.standard.bool(forKey: Self.debugSound)
    }
    static func setDebugSound(_ newValue: Bool) {
        TMS9919Sound.shared.debug = newValue
    }
    
    static func getDebugModules() -> Bool {
        return UserDefaults.standard.bool(forKey: Self.debugModules)
    }
    static func setDebugModules(_ newValue: Bool) {
        Module.debug = newValue
    }
    
    static func getDebugTIPI() -> Bool {
        return UserDefaults.standard.bool(forKey: Self.debugTIPI)
    }
    static func setDebugTIPI(_ newValue: Bool) {
        TIPIDSR.debug = newValue
    }
}
