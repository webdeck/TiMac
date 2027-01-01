//
//  SettingsModel.swift
//  TiMac
//
//  Created by Mike Riccio on 7/24/24.
//

import Foundation
import AppKit


class SettingsModel {
    static let memory32kEnabled = "Memory32kEnabled"
    static let samsEnabled = "SAMSEnabled"
    static let samsSize = "SAMSSize"
    static let myarcMemSize = "MyarcMemSize"
    static let myarcMemCRUBase = "MyarcMemCRUBase"
    static let myarcMemKeepRAM = "MyarcMemKeepRAM"
    static let corcompMemSize = "CorCompMemSize"
    static let corcompMemCRUBase = "CorCompMemCRUBase"
    static let corcompMemVersion = "CorCompMemVersion"
    static let corcompMemKeepRAM = "CorCompMemKeepRAM"
    static let foundationMemEnabled = "FoundationMemEnabled"
    static let foundationMemVersion = "FoundationMemVersion"
    static let cpuSpeed = "CPUSpeed"
    static let pauseWhenInactive = "PauseWhenInactive"
    static let speechEnabled = "SpeechEnabled"
    static let cassetteAudioEnabled = "CassetteAudioEnabled"
    static let masterVolume = "MasterVolume"
    static let appearance = "Appearance"

    static let finalGROM99FolderBookmark = "FinalGROM99FolderBookmark"
    static let strangeCartFlashBookmark = "StrangeCartFlashImageBookmark"
    static let strangeCartSCD1Bookmark = "StrangeCartSCD1FolderBookmark"
    
    static let tipiEnabled = "TIPIEnabled"
    static let tipiAddress = "TIPIAddress"
    static let tipiBuiltIn = "TIPIBuiltIn"
    static let tipiCRUAddress = "TIPICRUAddress"
    static let tipiFolderBookmark = "TIPIFolderBookmark"
    
    static let hfdcEnabled = "HFDCEnabled"
    
    static let breakpoints = "Breakpoints"

    /// Launched with `--args -Debug YES`: shows the Debugging settings tab, the CPU and VDP
    /// Explorers' Debug Output checkboxes and the Timing Stats and Slow Opcode Stats windows. Without it,
    /// saved debug output settings are ignored, since there's no UI to turn them off.
    static let isDebugEnabled = UserDefaults.standard.bool(forKey: "Debug")

    static let debugInstructions = "DebugInstructions"
    static let debugVDP = "DebugVDP"
    static let debugMemoryBus = "DebugMemoryBus"
    static let debugCRU = "DebugCRU"
    static let debugSound = "DebugSound"
    static let debugSpeech = "DebugSpeech"
    static let debugModules = "DebugModules"
    static let debugTIPI = "DebugTIPI"
    static let debugHFDC = "DebugHFDC"
    
    
    /// Defaults to enabled when the setting has never been changed, matching the Settings toggle.
    static func getMemory32kEnabled() -> Bool {
        return UserDefaults.standard.savedBool(Self.memory32kEnabled) ?? true
    }
    static func setMemory32kEnabled(_ newValue: Bool) {
        MemoryBus.shared.has32kExpansion = newValue
    }
    
    static func getSAMSEnabled() -> Bool {
        return UserDefaults.standard.bool(forKey: Self.samsEnabled)
    }
    static func setSAMSEnabled(_ newValue: Bool) {
        if (!Console.current.isSGCPU && !Console.current.isTI998) { MemoryBus.shared.sams.isEnabled = newValue }
    }

    /// The SuperAMS size in megabytes (1, 2, 4 or 8); 1 when never set.
    static func getSAMSSize() -> Int {
        let size = UserDefaults.standard.integer(forKey: Self.samsSize)
        return SAMSMemory.sizesInMB.contains(size) ? size : 1
    }
    /// The Myarc memory card's size in K, or nil when it isn't the memory expansion.
    static func getMyarcMemSize() -> Int? {
        let size = UserDefaults.standard.integer(forKey: Self.myarcMemSize)
        return MyarcMemory.sizesInKB.contains(size) ? size : nil
    }
    static func setMyarcMemSize(_ newValue: Int?) {
        UserDefaults.standard.set(newValue ?? 0, forKey: Self.myarcMemSize)
    }

    static func getMyarcMemCRUBase() -> UInt16 {
        let value = UInt16(truncatingIfNeeded: UserDefaults.standard.integer(forKey: Self.myarcMemCRUBase))
        return MyarcMemory.cruChoices.contains(value) ? value : MyarcMemory.defaultCRUBase
    }
    static func getMyarcMemKeepRAM() -> Bool { UserDefaults.standard.bool(forKey: Self.myarcMemKeepRAM) }
    static func setMyarcMemCRUBase(_ newValue: UInt16) {
        UserDefaults.standard.set(Int(newValue), forKey: Self.myarcMemCRUBase)
    }

    /// The CorComp Memory Plus's size in K, or nil when it isn't the memory expansion.
    static func getCorCompMemSize() -> Int? {
        let size = UserDefaults.standard.integer(forKey: Self.corcompMemSize)
        return CorCompMemory.sizesInKB.contains(size) ? size : nil
    }
    static func getCorCompMemCRUBase() -> UInt16 {
        let value = UInt16(truncatingIfNeeded: UserDefaults.standard.integer(forKey: Self.corcompMemCRUBase))
        return CorCompMemory.cruChoices.contains(value) ? value : CorCompMemory.defaultCRUBase
    }
    /// The DSR version to load ("3.1" or "2.42"); the other is used when it's missing.
    static func getCorCompMemVersion() -> String {
        let value = UserDefaults.standard.string(forKey: Self.corcompMemVersion) ?? ""
        return CorCompMemory.versions.contains { $0.name == value } ? value : CorCompMemory.versions[0].name
    }
    static func getCorCompMemKeepRAM() -> Bool { UserDefaults.standard.bool(forKey: Self.corcompMemKeepRAM) }

    /// Whether the Foundation 128K card is the memory expansion.
    static func getFoundationMemEnabled() -> Bool { UserDefaults.standard.bool(forKey: Self.foundationMemEnabled) }
    /// The DSR to load, one of `FoundationMemory.versions`; another is used when it's missing.
    static func getFoundationMemVersion() -> String {
        UserDefaults.standard.string(forKey: Self.foundationMemVersion) ?? FoundationMemory.versions[0].name
    }

    static func setSAMSSize(_ newValue: Int) {
        if (!Console.current.isSGCPU) { MemoryBus.shared.sams.sizeInMB = newValue }
    }
    
    static func getCPUSpeed() -> CPUSpeed {
        if let saved = UserDefaults.standard.savedInt(Self.cpuSpeed) {
            return CPUSpeed(rawValue: saved) ?? .normal
        }
        // Saved before there were speeds, when it was Turbo Mode on or off
        return UserDefaults.standard.bool(forKey: "CPUTurboMode") ? .maximum : .normal
    }
    /// Applies a speed, or the saved one again. A tape playing or recording holds it at normal.
    static func setCPUSpeed(_ newValue: CPUSpeed = getCPUSpeed()) {
        let isTapeRunning = CassettePort.shared.isTapeRunning
        TMS9900CPU.shared.setClockRate(isTapeRunning ? .normal : newValue)
        TMS9900CPU.shared.turboMode = !isTapeRunning && (newValue == .maximum || TextPaster.isTurboNeeded)
    }
    
    /// 0.0 (muted) to 1.0 (full); defaults to full volume when never changed.
    static func getMasterVolume() -> Double {
        return UserDefaults.standard.savedDouble(Self.masterVolume) ?? 1.0
    }
    static func setMasterVolume(_ newValue: Double) {
        TMS9919Sound.shared.setMasterVolume(volume: Float(newValue))
    }
    static func playVolumePreview() {
        TMS9919Sound.shared.playVolumePreview()
    }
    
    /// Defaults to enabled when the setting has never been changed.
    static func getSpeechEnabled() -> Bool {
        return UserDefaults.standard.savedBool(Self.speechEnabled) ?? true
    }
    static func setSpeechEnabled(_ newValue: Bool) {
        TMS5220Speech.shared.isEnabled = newValue
    }

    /// The tape's sound while it plays or records; on unless turned off.
    static func getCassetteAudioEnabled() -> Bool {
        return UserDefaults.standard.savedBool(Self.cassetteAudioEnabled) ?? true
    }
    static func setCassetteAudioEnabled(_ newValue: Bool) {
        CassettePort.shared.isAudioEnabled = newValue
    }
    
    /// Light, dark, or following the system (the default, also for an unknown saved value).
    enum Appearance: String, CaseIterable, Identifiable {
        // In the order Settings shows them, as the system's Appearance setting does
        case light = "Light"
        case dark = "Dark"
        case auto = "Auto"

        var id: Self { self }
    }

    static func getAppearance() -> Appearance {
        return Appearance(rawValue: UserDefaults.standard.string(forKey: Self.appearance) ?? "") ?? .auto
    }
    /// Applies to every window, menu and alert; nil follows the system setting.
    @MainActor
    static func setAppearance(_ newValue: Appearance) {
        switch newValue {
        case .auto: NSApp.appearance = nil
        case .light: NSApp.appearance = NSAppearance(named: .aqua)
        case .dark: NSApp.appearance = NSAppearance(named: .darkAqua)
        }
    }

    // Resolved once, with security-scoped access kept open for the rest of the session
    private static var finalGROM99FolderURL: URL? = nil
    private static var isFinalGROM99FolderResolved = false
    
    /// Resolves a folder bookmark saved under `key` and starts security-scoped access to it.
    private static func resolveFolderBookmark(_ key: String) -> URL? {
        guard let bookmark = UserDefaults.standard.data(forKey: key) else { return nil }
        do {
            var isStale = false
            let url = try URL(resolvingBookmarkData: bookmark, options: [.withSecurityScope],
                              relativeTo: nil, bookmarkDataIsStale: &isStale)
            _ = url.startAccessingSecurityScopedResource()
            if (isStale), let fresh = try? url.bookmarkData(options: [.withSecurityScope],
                                                            includingResourceValuesForKeys: nil, relativeTo: nil) {
                UserDefaults.standard.set(fresh, forKey: key)
            }
            return url
        } catch {
            print("SettingsModel: Unable to resolve \(key): \(error.localizedDescription)")
            return nil
        }
    }

    /// The folder the FinalGROM 99 reads images from (its SD card), or nil if none has been chosen.
    static func getFinalGROM99FolderURL() -> URL? {
        if (!isFinalGROM99FolderResolved) {
            isFinalGROM99FolderResolved = true
            finalGROM99FolderURL = resolveFolderBookmark(Self.finalGROM99FolderBookmark)
        }
        return finalGROM99FolderURL
    }
    
    /// Remembers the folder (read-write, so images can dump back to it) and resets the FinalGROM 99, as
    /// swapping its SD card and pressing its reset button would.
    @MainActor
    static func setFinalGROM99Folder(_ url: URL) throws {
        _ = url.startAccessingSecurityScopedResource()
        let bookmark = try url.bookmarkData(options: [.withSecurityScope], includingResourceValuesForKeys: nil, relativeTo: nil)
        UserDefaults.standard.set(bookmark, forKey: Self.finalGROM99FolderBookmark)
        finalGROM99FolderURL?.stopAccessingSecurityScopedResource()
        finalGROM99FolderURL = url
        isFinalGROM99FolderResolved = true
        CartridgeModel.shared.resetFinalGROM99(folderURL: url)
    }
    
    private static var strangeCartFlashURL: URL? = nil
    private static var isStrangeCartFlashResolved = false
    private static var strangeCartSCD1URL: URL? = nil
    private static var isStrangeCartSCD1Resolved = false

    /// The StrangeCart's serial flash image (an SC21 file), or nil for the firmware's images only.
    static func getStrangeCartFlashURL() -> URL? {
        if (!isStrangeCartFlashResolved) {
            isStrangeCartFlashResolved = true
            strangeCartFlashURL = resolveFolderBookmark(Self.strangeCartFlashBookmark)
        }
        return strangeCartFlashURL
    }

    /// Remembers the flash image (nil: none), read-only.
    static func setStrangeCartFlash(_ url: URL?) throws {
        if let url = url {
            _ = url.startAccessingSecurityScopedResource()
            let bookmark = try url.bookmarkData(options: [.withSecurityScope, .securityScopeAllowOnlyReadAccess],
                                                includingResourceValuesForKeys: nil, relativeTo: nil)
            UserDefaults.standard.set(bookmark, forKey: Self.strangeCartFlashBookmark)
        } else {
            UserDefaults.standard.removeObject(forKey: Self.strangeCartFlashBookmark)
        }
        strangeCartFlashURL?.stopAccessingSecurityScopedResource()
        strangeCartFlashURL = url
        isStrangeCartFlashResolved = true
    }

    /// The folder that plays the StrangeCart's SCD1 drive: the one chosen, or one in Application Support.
    static func getStrangeCartSCD1FolderURL() -> URL {
        if (!isStrangeCartSCD1Resolved) {
            isStrangeCartSCD1Resolved = true
            strangeCartSCD1URL = resolveFolderBookmark(Self.strangeCartSCD1Bookmark)
        }
        return strangeCartSCD1URL ?? URL.applicationSupportDirectory.appendingPathComponent("StrangeCart/SCD1")
    }

    static let openPanelSizeForgottenKey = "OpenPanelSizeForgotten"

    /// Once: the ROMs folder panel's message used to stretch it to 2,500 points, and AppKit remembers one
    /// size for all the app's Open panels.
    static func forgetWideOpenPanel() {
        guard !UserDefaults.standard.bool(forKey: openPanelSizeForgottenKey) else { return }
        UserDefaults.standard.removeObject(forKey: "NSNavPanelExpandedSizeForOpenMode")
        UserDefaults.standard.set(true, forKey: openPanelSizeForgottenKey)
    }

    /// Whether the SCD1 folder was chosen, not the one in Application Support
    static var isStrangeCartSCD1FolderChosen: Bool {
        _ = getStrangeCartSCD1FolderURL()    // resolves it
        return strangeCartSCD1URL != nil
    }

    /// Remembers the SCD1 folder (read-write, for SAVE and DELETE).
    static func setStrangeCartSCD1Folder(_ url: URL) throws {
        _ = url.startAccessingSecurityScopedResource()
        let bookmark = try url.bookmarkData(options: [.withSecurityScope], includingResourceValuesForKeys: nil, relativeTo: nil)
        UserDefaults.standard.set(bookmark, forKey: Self.strangeCartSCD1Bookmark)
        strangeCartSCD1URL?.stopAccessingSecurityScopedResource()
        strangeCartSCD1URL = url
        isStrangeCartSCD1Resolved = true
    }

    static func getTIPIEnabled() -> Bool {
        return UserDefaults.standard.bool(forKey: Self.tipiEnabled)
    }
    static func setTIPIEnabled(_ newValue: Bool) {
        MemoryBus.shared.setDSREnabled(cruAddress: TIPIDSR.cruAddress, isEnabled: newValue)
        TIPILocalServer.shared.update()
    }

    /// The CRU bases a card can be set to, as R12 holds them (the TIPI, the Myarc memory card, the
    /// Horizon). >1100 and >1E00 are the disk controller's and the SuperAMS's, so `cruConflict`
    /// refuses them while that card is fitted.
    static let tipiCRUChoices: [UInt16] = (0x10...0x1f).map { UInt16($0) << 8 }

    /// The Myarc memory card's base, or nil when it isn't fitted.
    /// The Myarc base to fit at: `preferred`, or the other choice when only that one is free (so a
    /// TIPI at >1000 doesn't block choosing the card before its address can be set).
    static func freeMyarcCRU(preferred: UInt16) -> UInt16 {
        let free = { (base: UInt16) in cruConflict(samsEnabled: false, myarcCRU: base, corcompCRU: nil, foundation: false) == nil }
        return free(preferred) ? preferred : (MyarcMemory.cruChoices.first(where: free) ?? preferred)
    }
    /// The CorComp base to fit at, as `freeMyarcCRU` does (>1400 when >1000 is taken).
    static func freeCorCompCRU(preferred: UInt16) -> UInt16 {
        let free = { (base: UInt16) in cruConflict(samsEnabled: false, myarcCRU: nil, corcompCRU: base, foundation: false) == nil }
        return free(preferred) ? preferred : (CorCompMemory.cruChoices.first(where: free) ?? preferred)
    }
    static func savedCorCompCRU() -> UInt16? { getCorCompMemSize() != nil ? getCorCompMemCRUBase() : nil }
    static func savedMyarcCRU() -> UInt16? { getMyarcMemSize() != nil ? getMyarcMemCRUBase() : nil }

    /// The IDE card's base, or nil when it isn't fitted.
    static func savedIDECRU() -> UInt16? {
        let config = NouspikelIDE.Configuration.saved
        return config.isEnabled ? config.cruBase : nil
    }
    /// The IDE base to fit at: `preferred`, or the first free base (a TIPI at >1000 doesn't block
    /// turning the card on).
    static func freeIDECRU(preferred: UInt16) -> UInt16 {
        let free = { (base: UInt16) in cruConflict(ideCRU: base) == nil }
        return free(preferred) ? preferred : (tipiCRUChoices.first(where: free) ?? preferred)
    }

    /// The SCSI card's base, or nil when it isn't fitted.
    static func savedSCSICRU() -> UInt16? {
        let config = WHTSCSI.Configuration.saved
        return config.isEnabled ? config.cruBase : nil
    }
    /// The SCSI base to fit at, as `freeIDECRU` does.
    static func freeSCSICRU(preferred: UInt16) -> UInt16 {
        let free = { (base: UInt16) in cruConflict(scsiCRU: base) == nil }
        return free(preferred) ? preferred : (tipiCRUChoices.first(where: free) ?? preferred)
    }

    /// The CF7+ or nanoPEB's base to fit at: `preferred`, or the first free one (the disk controller
    /// is usually at >1100).
    static func freeCF7CRU(_ config: CF7Card.Configuration) -> UInt16 {
        // The nanoPEB's >1300 half never moves, so its conflict there is left to be reported
        let free = { (base: UInt16) in
            !(config.adapter == .nanoPEB && base == RS232Card.cruBases[0])
                && cruConflict(cf7: CF7Card.Configuration(adapter: .cf7, cruBase: base)) == nil
        }
        return free(config.cruBase) ? config.cruBase : (tipiCRUChoices.first(where: free) ?? config.cruBase)
    }

    /// Why the cards can't all be fitted at their CRU bases, or nil. Two cards at one base would
    /// both answer it. The TIPI counts wherever it is set, enabled or not: it holds that slot.
    static func cruConflict(tipiCRU: UInt16 = getTIPICRUAddress(), diskController: DiskController = .saved,
                            samsEnabled: Bool = getSAMSEnabled(), myarcCRU: UInt16? = savedMyarcCRU(),
                            corcompCRU: UInt16? = savedCorCompCRU(), foundation: Bool = getFoundationMemEnabled(),
                            horizon: HorizonRAMDisk.Configuration = .saved,
                            pcodeCard: Bool = getPCodeCardEnabled(),
                            rs232Cards: [Bool] = [getRS232CardEnabled(0), getRS232CardEnabled(1)],
                            thermalPrinter: Bool = getThermalPrinterEnabled(),
                            ideCRU: UInt16? = savedIDECRU(), scsiCRU: UInt16? = savedSCSICRU(),
                            cf7: CF7Card.Configuration = .saved,
                            pgramCRU: UInt16? = PGRAMCard.savedSize != nil ? PGRAMCard.savedCRUBase : nil,
                            hsgpl: Bool = UserDefaults.standard.bool(forKey: HSGPLCard.enabledKey),
                            console: ConsoleModel = Console.effectiveSaved) -> String? {
        var cards: [(name: String, base: UInt16, place: String)] = [("TIPI", tipiCRU, "Settings > TIPI")]
        if (diskController == .hx5102) {
            // On the TI-99/8's own Hexbus, or a TI-99/4A's interface
            if (!console.hasTMS9995 && !console.isSGCPU) { cards.append(("Hexbus Interface", HexbusInterface.cruBase, "Settings > Disks")) }
        } else if (diskController != .none) {
            cards.append((diskController.title, 0x1100, "Settings > Disks"))
        }
        if (console.hasEVPC) { cards.append(("EVPC", EVPCCard.cruBase, "Settings > Emulator")) }
        if (samsEnabled || console.isSGCPU) { cards.append(("SuperAMS", 0x1e00, "Settings > Memory")) }
        if let base = myarcCRU { cards.append(("Myarc memory card", base, "Settings > Memory")) }
        if let base = corcompCRU { cards.append(("CorComp memory card", base, "Settings > Memory")) }
        if (foundation) { cards.append(("Foundation memory card", FoundationMemory.cruBase, "Settings > Memory")) }
        if (horizon.isEnabled) {
            cards.append(("Horizon RAMdisk", horizon.cardCRUBase, "Settings > Memory"))
            if let base = horizon.secondCRUBase { cards.append(("Horizon's Phoenix half", base, "Settings > Memory")) }
        }
        if let base = pgramCRU { cards.append(("PGRAM card", base, "Settings > Cartridges")) }
        if (hsgpl || console.isSGCPU) { cards.append(("HSGPL card", HSGPLCard.cruBase, "Settings > Cartridges")) }
        if (pcodeCard) { cards.append(("P-Code card", PCodeCard.cruBase, "Settings > Emulator")) }
        for (i, on) in rs232Cards.enumerated() where on {
            cards.append(("RS232/PIO card \(i + 1)", RS232Card.cruBases[i], "Settings > Emulator"))
        }
        if (thermalPrinter) { cards.append(("Thermal Printer", ThermalPrinter.cruBase, "Settings > Emulator")) }
        if let base = ideCRU { cards.append(("IDE card", base, "Settings > Disks")) }
        if let base = scsiCRU { cards.append(("SCSI card", base, "Settings > Disks")) }
        if let adapter = cf7.adapter {
            cards.append((adapter.name, cf7.cruBase, "Settings > Disks"))
            if (adapter == .nanoPEB) { cards.append(("nanoPEB's serial port", RS232Card.cruBases[0], "Settings > Disks")) }
        }
        // The others stay off the Geneve's and TI-99/8's bus (`MemoryBus.fit`)
        if (console.isTI998) { cards.append(("TI-99/8's Hexbus port", 0x1700, "Settings > Emulator")) }
        let hasBoard = console.hasTMS9995
        if (hasBoard) {
            let unfitted = ["SuperAMS", "Myarc memory card", "CorComp memory card", "Foundation memory card", "P-Code card", "Thermal Printer",
                            cf7.adapter?.name, "nanoPEB's serial port"]
            cards.removeAll { unfitted.contains($0.name) }
        } else if (console.isSGCPU) {
            let unfitted = ["Myarc memory card", "CorComp memory card", "Foundation memory card", "PGRAM card", "Thermal Printer", cf7.adapter?.name, "nanoPEB's serial port"]
            cards.removeAll { unfitted.contains($0.name) }
        }
        for (i, a) in cards.enumerated() {
            for b in cards[(i + 1)...] where b.base == a.base {
                let fix = (a.place == b.place) ? "Change one of them in \(a.place)."
                                               : "Change the \(a.name) in \(a.place), or the \(b.name) in \(b.place)."
                return "The \(a.name) and the \(b.name) would both be at CRU >\(String(format: "%04X", a.base)). \(fix)"
            }
        }
        // Their power-up sets the top of VDP memory without looking at the cards before them, so the
        // adapter's DSR then searches forever for its buffer (docs/cf7.md)
        if !hasBoard, !console.isSGCPU, let adapter = cf7.adapter, cf7.cruBase < 0x1100, diskController == .hfdc || diskController == .myarcDDCC {
            return "The \(adapter.name) doesn't work at a lower CRU address than the \(diskController.title), which takes its video memory. Put it above >1100, or choose another disk controller, in Settings > Disks."
        }
        return nil
    }

    /// Shows `cruConflict`'s error, if any, and returns true when there is one.
    @MainActor static func reportCRUConflict(tipiCRU: UInt16 = getTIPICRUAddress(), diskController: DiskController = .saved,
                                             samsEnabled: Bool = getSAMSEnabled(), myarcCRU: UInt16? = savedMyarcCRU(),
                                             corcompCRU: UInt16? = savedCorCompCRU(), foundation: Bool = getFoundationMemEnabled(),
                            horizon: HorizonRAMDisk.Configuration = .saved,
                            pcodeCard: Bool = getPCodeCardEnabled(),
                            rs232Cards: [Bool] = [getRS232CardEnabled(0), getRS232CardEnabled(1)],
                            thermalPrinter: Bool = getThermalPrinterEnabled(),
                            ideCRU: UInt16? = savedIDECRU(), scsiCRU: UInt16? = savedSCSICRU(),
                            cf7: CF7Card.Configuration = .saved) -> Bool {
        guard let conflict = cruConflict(tipiCRU: tipiCRU, diskController: diskController, samsEnabled: samsEnabled,
                                         myarcCRU: myarcCRU, corcompCRU: corcompCRU, foundation: foundation, horizon: horizon,
                                         pcodeCard: pcodeCard, rs232Cards: rs232Cards, thermalPrinter: thermalPrinter,
                                         ideCRU: ideCRU, scsiCRU: scsiCRU, cf7: cf7) else { return false }
        let alert = NSAlert()
        alert.alertStyle = .critical
        alert.messageText = "CRU address conflict"
        alert.informativeText = conflict
        Automation.show(alert)
        return true
    }

    /// On only with its ROMs: without them the card would answer with an empty DSR space.
    static func getPCodeCardEnabled() -> Bool {
        UserDefaults.standard.bool(forKey: PCodeCard.enabledKey) && PCodeCard.hasROMs
    }

    /// Turns the P-Code card on or off, which resets the console (its power-up routine starts the
    /// p-System). Run it inside the CPU's usual main-thread context, after any confirmation.
    static func setPCodeCardEnabled(_ newValue: Bool) {
        UserDefaults.standard.set(newValue, forKey: PCodeCard.enabledKey)
        TMS9900CPU.shared.resetSystem { MemoryBus.shared.fitMemoryCards() }
    }

    /// The switch in Settings: refuses a CRU conflict, then asks.
    @MainActor static func switchPCodeCard(_ newValue: Bool) {
        // After the click, not in the control's setter: the alert is modal
        DispatchQueue.main.async {
            if newValue && reportCRUConflict(pcodeCard: true) { return }
            guard confirmResettingChange(newValue ? "Turn on the P-Code card? It starts the p-System."
                                                  : "Turn off the P-Code card?") else { return }
            setPCodeCardEnabled(newValue)
        }
    }

    /// Fits, moves or removes the CF adapter in Settings: refuses a missing ROM or a CRU conflict, then asks.
    @MainActor static func switchCF7(_ newValue: CF7Card.Configuration) {
        DispatchQueue.main.async {
            let old = CF7Card.Configuration.saved
            var config = newValue
            let question: String
            if let adapter = config.adapter {
                guard adapter.hasROM else {
                    let alert = NSAlert()
                    alert.messageText = "The \(adapter.name) needs its ROM"
                    alert.informativeText = "Put \(adapter.rom.fileName) in the ROMs folder (Settings > ROMs)."
                    Automation.show(alert)
                    return
                }
                if (old.adapter != adapter) { config.cruBase = freeCF7CRU(config) }
                if reportCRUConflict(cf7: config) { return }
                question = String(format: old.adapter == adapter ? "Move the %@ to CRU >%04X?" : "Fit the %@ at CRU >%04X?",
                                  adapter.name, Int(config.cruBase))
            } else {
                question = "Remove the \(old.adapter?.name ?? "CF adapter")?"
            }
            guard config != old, confirmResettingChange(question) else { return }
            config.save()
            TMS9900CPU.shared.resetSystem { MemoryBus.shared.fitMemoryCards() }
        }
    }

    /// On only with the DSR ROM. `card` 0 is at >1300, 1 at >1500.
    static func getRS232CardEnabled(_ card: Int) -> Bool {
        UserDefaults.standard.bool(forKey: RS232Card.enabledKeys[card]) && RS232Card.hasROM
    }

    /// Fits or removes an RS232/PIO card, which resets the console (the DSR is found at power-up).
    static func setRS232CardEnabled(_ card: Int, _ newValue: Bool) {
        UserDefaults.standard.set(newValue, forKey: RS232Card.enabledKeys[card])
        TMS9900CPU.shared.resetSystem { MemoryBus.shared.fitMemoryCards() }
    }

    /// Whose RS232 cards they are, both of them. TI's unless the other's DSR ROM is there.
    static func getRS232Make() -> RS232Card.Make {
        let make = UserDefaults.standard.string(forKey: RS232Card.makeKey).flatMap(RS232Card.Make.init) ?? .ti
        return make.dsr == nil ? .ti : make
    }

    /// Changes the cards' make, which resets the console (its DSR is found at power-up).
    static func setRS232Make(_ newValue: RS232Card.Make) {
        UserDefaults.standard.set(newValue.rawValue, forKey: RS232Card.makeKey)
        TMS9900CPU.shared.resetSystem { MemoryBus.shared.fitMemoryCards() }
    }

    /// The picker in Settings: asks first when a card is fitted.
    @MainActor static func switchRS232Make(_ newValue: RS232Card.Make) {
        guard newValue != getRS232Make() else { return }
        guard getRS232CardEnabled(0) || getRS232CardEnabled(1) else {
            UserDefaults.standard.set(newValue.rawValue, forKey: RS232Card.makeKey)
            return
        }
        DispatchQueue.main.async {
            guard confirmResettingChange("Change the RS232/PIO cards to \(newValue.name)'s?") else { return }
            setRS232Make(newValue)
        }
    }

    /// The switch in Settings: refuses a CRU conflict, then asks.
    @MainActor static func switchRS232Card(_ card: Int, _ newValue: Bool) {
        DispatchQueue.main.async {
            var cards = [getRS232CardEnabled(0), getRS232CardEnabled(1)]
            cards[card] = newValue
            if newValue && reportCRUConflict(rs232Cards: cards) { return }
            let base = String(format: "%04X", RS232Card.cruBases[card])
            guard confirmResettingChange(newValue ? "Fit the RS232/PIO card at CRU >\(base)?"
                                                  : "Remove the RS232/PIO card at CRU >\(base)?") else { return }
            setRS232CardEnabled(card, newValue)
        }
    }

    /// On only with the DSR ROM.
    static func getThermalPrinterEnabled() -> Bool {
        UserDefaults.standard.bool(forKey: ThermalPrinter.enabledKey) && ThermalPrinter.hasROM
    }

    /// Fits or removes the Thermal Printer, which resets the console (the DSR is found at power-up).
    static func setThermalPrinterEnabled(_ newValue: Bool) {
        UserDefaults.standard.set(newValue, forKey: ThermalPrinter.enabledKey)
        TMS9900CPU.shared.resetSystem { MemoryBus.shared.fitMemoryCards() }
    }

    /// The switch in Settings: refuses a CRU conflict, then asks.
    @MainActor static func switchThermalPrinter(_ newValue: Bool) {
        DispatchQueue.main.async {
            if newValue && reportCRUConflict(thermalPrinter: true) { return }
            guard confirmResettingChange(newValue ? "Attach the Thermal Printer at CRU >1800?"
                                                  : "Remove the Thermal Printer?") else { return }
            setThermalPrinterEnabled(newValue)
        }
    }

    /// Fits or removes the PGRAM and the HSGPL as given (nil keeps a setting), which resets the
    /// console. Returns why not, or nil. An address that's taken moves to a free one.
    @MainActor static func setGROMCards(pgramSize: Int? = nil, pgramCRU: UInt16? = nil, pgramActive: Bool? = nil,
                                        hsgpl: Bool? = nil, flashMode: Bool? = nil) -> String? {
        let defaults = UserDefaults.standard
        let size = pgramSize ?? PGRAMCard.savedSize ?? 0
        let wantsHSGPL = hsgpl ?? defaults.bool(forKey: HSGPLCard.enabledKey)
        let conflict = { (base: UInt16) in cruConflict(pgramCRU: size == 0 ? nil : base, hsgpl: wantsHSGPL) }
        var base = pgramCRU ?? PGRAMCard.savedCRUBase
        if pgramCRU == nil, conflict(base) != nil { base = PGRAMCard.cruChoices.first { conflict($0) == nil } ?? base }
        if let conflict = conflict(base) { return conflict }
        defaults.set(size, forKey: PGRAMCard.sizeKey)
        defaults.set(Int(base), forKey: PGRAMCard.cruBaseKey)
        if let active = pgramActive { defaults.set(active, forKey: PGRAMCard.activeKey) }
        defaults.set(wantsHSGPL, forKey: HSGPLCard.enabledKey)
        if let flashMode = flashMode { defaults.set(flashMode, forKey: HSGPLCard.flashModeKey) }
        TMS9900CPU.shared.resetSystem { MemoryBus.shared.fitMemoryCards() }
        return nil
    }

    /// The switch in Settings for CLIP and CLOCK, which resets the console.
    @MainActor static func switchHostDevices(_ newValue: Bool) {
        DispatchQueue.main.async {
            guard confirmResettingChange(newValue ? "Add the CLIP and CLOCK devices?" : "Remove the CLIP and CLOCK devices?") else { return }
            UserDefaults.standard.set(newValue, forKey: HostDevicesCard.enabledKey)
            TMS9900CPU.shared.resetSystem { MemoryBus.shared.fitMemoryCards() }
        }
    }

    static func getTIPICRUAddress() -> UInt16 {
        let value = UInt16(truncatingIfNeeded: UserDefaults.standard.integer(forKey: Self.tipiCRUAddress))
        return tipiCRUChoices.contains(value) ? value : 0x1000
    }

    /// Asks before moving the TIPI, which resets the console.
    @MainActor static func confirmTIPICRUChange(_ newValue: UInt16) -> Bool {
        guard !Automation.isEnabled else { return true }  // automation launch: no confirmation
        guard !NSApp.isShowingModal else { return false }
        let alert = NSAlert()
        alert.messageText = "Move the TIPI to CRU >\(String(format: "%04X", newValue))?"
        alert.informativeText = "This will reset the console, and the running program will be lost."
        alert.addButton(withTitle: "Reset")
        alert.addButton(withTitle: "Cancel")
        return alert.runModal() == .alertFirstButtonReturn
    }

    /// The console looks for cards' DSRs at power-up, so moving the TIPI resets it.
    /// At >1100 it stands in for the disk controller, which must be None (`cruConflict`).
    static func setTIPICRUAddress(_ newValue: UInt16) {
        UserDefaults.standard.set(Int(newValue), forKey: Self.tipiCRUAddress)
        TMS9900CPU.shared.resetSystem {
            MemoryBus.shared.moveTIPI(to: newValue / 2)
        }
    }

    /// Whether the TIPI is the app's built-in one (TIPILocalServer) instead of one at an address.
    /// Built-in unless the user chose a remote TIPI.
    static func getTIPIBuiltIn() -> Bool {
        return TIPILocalServer.isAvailable && (UserDefaults.standard.savedBool(Self.tipiBuiltIn) ?? true)
    }
    static func setTIPIBuiltIn(_ newValue: Bool) {
        TIPILocalServer.shared.update()
        TIPIDSR.setTIPIAddress(getTIPIAddress(), force: true)
    }

    private static let tipiFolderLock = NSLock()
    private static var tipiFolderURL: URL? = nil

    /// The built-in TIPI's folder (TIPI_HOME: tipi_disk, tipi.config, logs). Until one is chosen,
    /// TIPI in the app's container.
    static func getTIPIFolderURL() -> URL? {
        tipiFolderLock.lock()
        defer { tipiFolderLock.unlock() }
        if tipiFolderURL == nil {
            tipiFolderURL = resolveFolderBookmark(Self.tipiFolderBookmark)
                ?? defaultTIPIFolderURL
        }
        return tipiFolderURL
    }
    private static let defaultTIPIFolderURL = URL.applicationSupportDirectory.appendingPathComponent("TIPI")

    /// Whether the TIPI folder was chosen, not the one in Application Support
    static var isTIPIFolderChosen: Bool { getTIPIFolderURL()?.path != defaultTIPIFolderURL.path }

    /// Remembers the folder and restarts the built-in TIPI on it.
    static func setTIPIFolder(_ url: URL) throws {
        _ = url.startAccessingSecurityScopedResource()
        let bookmark = try url.bookmarkData(options: [.withSecurityScope], includingResourceValuesForKeys: nil, relativeTo: nil)
        UserDefaults.standard.set(bookmark, forKey: Self.tipiFolderBookmark)
        tipiFolderLock.lock()
        if tipiFolderURL != url {
            tipiFolderURL?.stopAccessingSecurityScopedResource()
        }
        tipiFolderURL = url
        tipiFolderLock.unlock()
        TIPILocalServer.shared.update(restart: true)
    }
    
    /// The HFDC's on/off setting from before the disk controller choice; read only to migrate it.
    /// Defaults to enabled when the setting has never been changed.
    static func getHFDCEnabled() -> Bool {
        return UserDefaults.standard.savedBool(Self.hfdcEnabled) ?? true
    }

    /// Asks before changing the disk controller, which resets the console. Returns true to go ahead.
    @MainActor static func confirmDiskControllerChange(_ newValue: DiskController) -> Bool {
        guard !Automation.isEnabled else { return true }  // automation launch: no confirmation
        guard !NSApp.isShowingModal else { return false }
        let alert = NSAlert()
        alert.messageText = (newValue == .none) ? "Remove the disk controller?" : "Change the disk controller to the \(newValue.title)?"
        alert.informativeText = "This will reset the console, and the running program will be lost."
        if (newValue.checksFloppies) {
            let disks = DiskDrivesModel.shared
            let unreadable = (0..<newValue.floppyDriveCount).compactMap { index -> String? in
                let problems = disks.floppyProblems(index, controller: newValue)
                guard !problems.isEmpty, let name = disks.floppyNames[index] else { return nil }
                return "DSK\(index + 1) \(name): \(FloppyCompatibility.describe(problems))"
            }
            if (!unreadable.isEmpty) {
                alert.alertStyle = .warning
                alert.accessoryView = DiskDrivesModel.warningAccessory("\(newValue.floppyLimits) It won't be able to read:\n"
                                                                       + unreadable.joined(separator: "\n"))
            }
        }
        alert.addButton(withTitle: "Reset")
        alert.addButton(withTitle: "Cancel")
        return alert.runModal() == .alertFirstButtonReturn
    }

    /// Asks before a setting change that resets the console. Returns true to go ahead.
    @MainActor static func confirmReset(_ message: String) -> Bool {
        guard !Automation.isEnabled else { return true }  // automation launch: no confirmation
        guard !NSApp.isShowingModal else { return false }
        let alert = NSAlert()
        alert.messageText = message
        alert.informativeText = "This will reset the console, and the running program will be lost."
        alert.addButton(withTitle: "Reset")
        alert.addButton(withTitle: "Cancel")
        return alert.runModal() == .alertFirstButtonReturn
    }

    /// The console looks for cards' DSRs at power-up, so changing the card resets it.
    static func setDiskController(_ newValue: DiskController) {
        TMS9900CPU.shared.resetSystem {
            MemoryBus.shared.selectDiskController(newValue)
        }
        MainActor.assumeIsolated { DiskDrivesModel.shared.rebuildFolderFloppies() }
    }
    
    /// The TIPI's own web page, at the address set in Settings
    static func tipiWebPageURL(address: String? = nil) -> URL? {
        if getTIPIBuiltIn() {
            return URL(string: "http://127.0.0.1:9900/")
        }
        let addr = address ?? UserDefaults.standard.string(forKey: Self.tipiAddress) ?? "tipi"
        guard let host = validTIPIHost(addr) else { return nil }
        return URL(string: "http://\(host):9900/")
    }

    /// The TIPI address as a URL host (surrounding spaces and newlines removed), or nil when it
    /// isn't a host name or IP address: empty, or with spaces, a port, a path or a scheme in it.
    /// An IPv6 address may be given with or without brackets.
    static func validTIPIHost(_ address: String) -> String? {
        let trimmed = address.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let bare = trimmed.hasPrefix("[") && trimmed.hasSuffix("]")
            ? String(trimmed.dropFirst().dropLast()) : trimmed
        // Only an IPv6 address (with an optional %zone) may contain colons: "host:port" is rejected.
        var ipv6 = in6_addr()
        let isIPv6 = bare.contains(":")
            && inet_pton(AF_INET6, String(bare.prefix { $0 != "%" }), &ipv6) == 1
        if bare.contains(":") && !isIPv6 { return nil }
        let host = isIPv6 ? "[\(bare)]" : bare
        guard let url = URL(string: "ws://\(host):9901/tipi"),
              url.scheme == "ws", url.port == 9901, url.path == "/tipi",
              url.user == nil, url.query == nil, url.fragment == nil,
              let urlHost = url.host, urlHost.caseInsensitiveCompare(bare) == .orderedSame else {
            return nil
        }
        return host
    }

    static func getTIPIAddress() -> String {
        if getTIPIBuiltIn() {
            return "ws://127.0.0.1:9901/tipi"
        }
        let addr = UserDefaults.standard.string(forKey: Self.tipiAddress) ?? "tipi"
        let host = validTIPIHost(addr) ?? addr.trimmingCharacters(in: .whitespacesAndNewlines)
        return "ws://\(host):9901/tipi"
    }
    /// Connects the TIPI to a new address, or (with `force`) reconnects to the same one.
    /// Returns false, changing nothing, when it isn't valid.
    @discardableResult
    static func setTIPIAddress(_ newValue: String, force: Bool = false) -> Bool {
        guard let host = validTIPIHost(newValue) else { return false }
        guard !getTIPIBuiltIn() else { return true }
        TIPIDSR.setTIPIAddress("ws://\(host):9901/tipi", force: force)
        return true
    }
    
    
    static func getBreakpoints() -> BreakpointSettings {
        guard let data = UserDefaults.standard.data(forKey: Self.breakpoints),
              let settings = try? JSONDecoder().decode(BreakpointSettings.self, from: data) else {
            return BreakpointSettings()
        }
        return settings
    }
    static func setBreakpoints(_ newValue: BreakpointSettings) {
        UserDefaults.standard.set(try? JSONEncoder().encode(newValue), forKey: Self.breakpoints)
    }

    /// Fits what replaces parts of a console: none of these on the SGCPU, which has its own mapper and 1 MB
    static func applyConsoleAddOns() {
        let bus = MemoryBus.shared, isSGCPU = Console.current.isSGCPU
        bus.sams.isEnabled = isSGCPU || (getSAMSEnabled() && !Console.current.isTI998)
        bus.sams.sizeInMB = SAMSMemory.fittedSize
        let grommy2Enabled = !isSGCPU && !Console.current.isTI998 && UserDefaults.standard.bool(forKey: Grommy2.enabledKey)
        if Grommy2.shared.isEnabled != grommy2Enabled {
            Grommy2.shared.setEnabled(grommy2Enabled)
        }
        let gramKrackerEnabled = !isSGCPU && !Console.current.isTI998 && UserDefaults.standard.bool(forKey: GRAMKracker.enabledKey)
        if GRAMKracker.shared.isEnabled != gramKrackerEnabled {
            GRAMKracker.shared.setEnabled(gramKrackerEnabled)
        }
    }

    /// Applies every setting to the running machine after a saved state wrote them (`EmulatorStateModel`).
    /// Run it as a `resetSystem` preparation, as the changes that reset the console are.
    static func applySavedSettings() {
        let bus = MemoryBus.shared
        bus.has32kExpansion = getMemory32kEnabled()
        Grommy2.shared.hasAddressWires = UserDefaults.standard.bool(forKey: Grommy2.addressWiresKey)
        GRAMKracker.shared.reloadSwitches()
        applyConsoleAddOns()
        setCPUSpeed(getCPUSpeed())
        TMS9900CPU.shared.singleStepBoard = UserDefaults.standard.bool(forKey: TMS9900CPU.singleStepBoardKey)
        DebugOpcodes.shared.isOn = UserDefaults.standard.bool(forKey: DebugOpcodes.enabledKey)
        VDP.hasNoSpriteLimit = UserDefaults.standard.bool(forKey: VDP.noSpriteLimitKey)
        TMS9919Sound.shared.setMasterVolume(volume: Float(getMasterVolume()))
        TMS5220Speech.shared.isEnabled = getSpeechEnabled()
        CassettePort.shared.isAudioEnabled = getCassetteAudioEnabled()
        TMS9901CRU.shared.alphaLockBlocksJoystickUp = UserDefaults.standard.bool(forKey: TMS9901CRU.alphaLockBlocksJoystickUpKey)
        JoystickPortDevice.plugIn()
        SIDMaster99.shared.reloadSettings()
        FORTi.shared.reloadSettings()
        VDPRenderClock.refreshRate = UserDefaults.standard.integer(forKey: VDPRenderClock.refreshRateKey) == 50 ? 50 : 60
        MainActor.assumeIsolated {
            setAppearance(getAppearance())
            let rate = UserDefaults.standard.integer(forKey: AppModel.explorerUpdatesPerSecondKey)
            AppModel.explorerUpdatesPerSecond = AppModel.explorerUpdateRates.contains(rate) ? rate : 20
        }

        // Cards: the TIPI moves first, as it may take the disk controller's address
        let tipiAddress = getTIPICRUAddress() / 2
        if (TIPIDSR.cruAddress != tipiAddress) {
            bus.moveTIPI(to: tipiAddress)
        }
        bus.setDSREnabled(cruAddress: TIPIDSR.cruAddress, isEnabled: getTIPIEnabled())
        bus.selectDiskController(DiskController.saved)

        // Folders are resolved again from their bookmarks
        finalGROM99FolderURL?.stopAccessingSecurityScopedResource()
        finalGROM99FolderURL = nil
        isFinalGROM99FolderResolved = false
        strangeCartFlashURL?.stopAccessingSecurityScopedResource()
        strangeCartFlashURL = nil
        isStrangeCartFlashResolved = false
        strangeCartSCD1URL?.stopAccessingSecurityScopedResource()
        strangeCartSCD1URL = nil
        isStrangeCartSCD1Resolved = false
        tipiFolderLock.withLock {
            tipiFolderURL?.stopAccessingSecurityScopedResource()
            tipiFolderURL = nil
        }
        TIPILocalServer.shared.update(restart: true)
        TIPIDSR.setTIPIAddress(getTIPIAddress(), force: true)

        // The console's ROMs and its VDP
        Console.select(Console.effectiveSaved)

        setDebugInstructions(getDebugInstructions())
        setDebugVDP(getDebugVDP())
        setDebugMemoryBus(getDebugMemoryBus())
        setDebugCRU(getDebugCRU())
        setDebugSound(getDebugSound())
        setDebugSpeech(getDebugSpeech())
        setDebugModules(getDebugModules())
        setDebugTIPI(getDebugTIPI())
        setDebugHFDC(getDebugHFDC())
    }

    static func getDebugInstructions() -> Bool {
        return isDebugEnabled && UserDefaults.standard.bool(forKey: Self.debugInstructions)
    }
    static func setDebugInstructions(_ newValue: Bool) {
        TMS9900CPU.shared.debugInstructions = newValue
    }
    
    static func getDebugVDP() -> Bool {
        return isDebugEnabled && UserDefaults.standard.bool(forKey: Self.debugVDP)
    }
    static func setDebugVDP(_ newValue: Bool) {
        TMS9918AVDP.shared.debug = newValue
        PICO9918VDP.shared.debug = newValue
    }

    /// The VDP fitted (`VDPType.defaultsKey`). Changing it resets the console, as a new chip
    /// starts from power-on. A console that requires its own VDP (the TI-99/4) keeps it; the
    /// choice applies when the console changes.
    static func setVDPType(_ newValue: VDPType) {
        TMS9900CPU.shared.resetSystem {
            let type = Console.current.requiredVDP ?? newValue
            if (VDP.currentType != type) {
                VDP.select(type)
            }
        }
    }

    /// The console emulated (`ConsoleModel.defaultsKey`). Changing it resets the console with
    /// that model's ROMs and VDP.
    /// Asks before a settings change that resets the console. Returns true to go ahead.
    @MainActor static func confirmResettingChange(_ message: String) -> Bool {
        guard !Automation.isEnabled else { return true }  // automation launch: no confirmation
        guard !NSApp.isShowingModal else { return false }
        let alert = NSAlert()
        alert.messageText = message
        alert.informativeText = "This will reset the console, and the running program will be lost."
        alert.addButton(withTitle: "Reset")
        alert.addButton(withTitle: "Cancel")
        return alert.runModal() == .alertFirstButtonReturn
    }

    static func setConsoleModel(_ newValue: ConsoleModel) {
        let model = newValue.isAvailable ? newValue : .ti99_4a
        TMS9900CPU.shared.resetSystem {
            Console.select(model)
        }
    }
    
    static func getDebugMemoryBus() -> Bool {
        return isDebugEnabled && UserDefaults.standard.bool(forKey: Self.debugMemoryBus)
    }
    static func setDebugMemoryBus(_ newValue: Bool) {
        MemoryBus.shared.isDebug = newValue
    }
    
    static func getDebugCRU() -> Bool {
        return isDebugEnabled && UserDefaults.standard.bool(forKey: Self.debugCRU)
    }
    static func setDebugCRU(_ newValue: Bool) {
        TMS9901CRU.shared.isDebug = newValue
    }
    
    static func getDebugSound() -> Bool {
        return isDebugEnabled && UserDefaults.standard.bool(forKey: Self.debugSound)
    }
    static func setDebugSound(_ newValue: Bool) {
        TMS9919Sound.shared.debug = newValue
    }
    
    static func getDebugSpeech() -> Bool {
        return isDebugEnabled && UserDefaults.standard.bool(forKey: Self.debugSpeech)
    }
    static func setDebugSpeech(_ newValue: Bool) {
        TMS5220Speech.shared.debug = newValue
    }
    
    static func getDebugModules() -> Bool {
        return isDebugEnabled && UserDefaults.standard.bool(forKey: Self.debugModules)
    }
    static func setDebugModules(_ newValue: Bool) {
        Module.debug = newValue
    }
    
    static func getDebugTIPI() -> Bool {
        return isDebugEnabled && UserDefaults.standard.bool(forKey: Self.debugTIPI)
    }
    static func setDebugTIPI(_ newValue: Bool) {
        TIPIDSR.debug = newValue
    }
    
    static func getDebugHFDC() -> Bool {
        return isDebugEnabled && UserDefaults.standard.bool(forKey: Self.debugHFDC)
    }
    static func setDebugHFDC(_ newValue: Bool) {
        MyarcHFDC.debug = newValue
    }
}


/// The disk controller card at CRU >1100 (Settings > Disks). The TI Disk Controller and the Myarc
/// HFDC answer the same CRU address, so only one is fitted.
enum DiskController: String, CaseIterable, Identifiable {
    case none
    case tiFDC
    case corcomp
    case corcompRevA
    case myarcDDCC
    case bwg
    case hfdc
    case hx5102

    static let defaultsKey = "DiskController"

    var id: Self { self }

    var title: String {
        switch self {
        case .none: return "None"
        case .tiFDC: return "TI Disk Controller"
        case .corcomp: return "CorComp Disk Controller"
        case .corcompRevA: return "CorComp Disk Controller Rev A"
        case .myarcDDCC: return "Myarc Disk Controller"
        case .bwg: return "BwG Disk Controller"
        case .hfdc: return "Myarc HFDC"
        case .hx5102: return "HX5102 Hexbus Drive"
        }
    }

    /// Floppy drives the card has: DSK1-DSK3 on the TI card, DSK1-DSK4 on the others
    var floppyDriveCount: Int {
        switch self {
        case .none: return 0
        case .tiFDC: return TIDiskController.driveCount
        case .corcomp, .corcompRevA: return CorCompDiskController.driveCount
        case .myarcDDCC: return MyarcDiskController.driveCount
        case .bwg: return BwGDiskController.driveCount
        case .hfdc: return MyarcHFDC.floppyCount
        case .hx5102: return HX5102.driveCount
        }
    }

    var hasHardDisks: Bool { return self == .hfdc }

    /// Whether inserted floppies are checked for disks the card's DSR can't read: all but the
    /// HFDC, which reads them all
    var checksFloppies: Bool { return self != .hfdc && self != .none }

    /// Whether the card reads only single density up to 40 tracks (the TI card's FD1771), rather
    /// than anything but high density
    var readsSingleDensityOnly: Bool { return self == .tiFDC }

    /// The tracks its ROM steps to
    var maxFloppyTracks: Int { return (self == .tiFDC || self == .hx5102) ? 40 : 80 }

    /// What the card reads, for the warnings
    var floppyLimits: String {
        return FloppyCompatibility.limits(card: title, singleDensityOnly: readsSingleDensityOnly, maxTracks: maxFloppyTracks)
    }

    /// Floppy drives the Disks menu, the Disk Explorer and the menu bar lights show: the TI card's
    /// three, otherwise the HFDC's four (disabled with no card)
    var shownFloppyCount: Int { return (self == .tiFDC) ? TIDiskController.driveCount : MyarcHFDC.floppyCount }

    /// Whether WDS1-WDS3 are shown: only with the HFDC, or with no card (disabled)
    var showsHardDisks: Bool { return self == .hfdc || self == .none }

    /// The saved choice. Before it existed, the HFDC's on/off setting chose between the HFDC and
    /// no card; that becomes the saved choice the first time it's read.
    static var saved: DiskController {
        if let raw = UserDefaults.standard.string(forKey: defaultsKey), let controller = DiskController(rawValue: raw) {
            return controller
        }
        let migrated: DiskController = SettingsModel.getHFDCEnabled() ? .hfdc : .none
        UserDefaults.standard.set(migrated.rawValue, forKey: defaultsKey)
        return migrated
    }
}

/// Shadows `Swift.print` for the whole app: stdout only with `-Debug YES`
func print(_ items: Any..., separator: String = " ", terminator: String = "\n") {
    guard SettingsModel.isDebugEnabled else { return }
    Swift.print(items.map { String(describing: $0) }.joined(separator: separator), terminator: terminator)
}

extension UserDefaults {
    // nil if never set. Unlike `object(forKey:) as? Int`, these read launch arguments too
    // (`-CPUSpeed 4`, `-SpeechEnabled NO`), which arrive as strings.
    func savedBool(_ key: String) -> Bool? { object(forKey: key) == nil ? nil : bool(forKey: key) }
    func savedInt(_ key: String) -> Int? { object(forKey: key) == nil ? nil : integer(forKey: key) }
    func savedDouble(_ key: String) -> Double? { object(forKey: key) == nil ? nil : double(forKey: key) }
}
