//
//  ModulePickerModel.swift
//  TI994A
//
//  Created by Mike Riccio on 2/17/24.
//

import Foundation


class ModulePickerModel: ObservableObject {
    static let shared = ModulePickerModel()

    @Published private(set) var modules: ModuleFolder
    @Published private(set) var loadedModuleName: String?


    private init() {
        let url = URL(string: "FinalGROM99.bundle", relativeTo: Bundle.main.resourceURL)!
        modules = ModuleFolder(displayName: "Modules", url: url)
    }
    
    func loadModule(module: Module?) {
        if let module = module {
            loadedModuleName = module.displayName
        } else {
            loadedModuleName = nil
        }
        
        MemoryBus.shared.loadModule(module: module)
    }
}


class ModuleListItem: Identifiable {
    let id = UUID()
    var displayName: String
    var isFolder: Bool
    var children: [ModuleListItem] = []
    
    init(displayName: String, isFolder: Bool) {
        self.displayName = displayName
        self.isFolder = isFolder
    }
}


class ModuleFolder: ModuleListItem {
    private(set) var url: URL
    private(set) var subfolders: [String:ModuleFolder] = [:]
    private(set) var modules: [String:Module] = [:]
    
    private let fm = FileManager.default

    init(displayName: String, url: URL) {
        self.url = url
        super.init(displayName: displayName, isFolder: true)
        
        let keys: [URLResourceKey] = [.isRegularFileKey, .fileSizeKey, .isDirectoryKey]
        let keySet = Set(keys)
        let options: FileManager.DirectoryEnumerationOptions = [.skipsHiddenFiles, .skipsPackageDescendants, .skipsSubdirectoryDescendants]
        
        do {
            let contents = try fm.contentsOfDirectory(at: url, includingPropertiesForKeys: keys, options: options)
            for itemURL in contents {
                do {
                    let itemAttributes = try itemURL.resourceValues(forKeys: keySet)
                    if (itemAttributes.isDirectory!) {
                        let dirName = itemURL.lastPathComponent
                        subfolders[dirName] = ModuleFolder(displayName: dirName, url: itemURL)
                    }
                    else if (itemAttributes.isRegularFile!) {
                        let fileExt = itemURL.pathExtension.lowercased()
                        if (fileExt == "bin") {
                            addModuleFile(fileName: itemURL.lastPathComponent, fileURL: itemURL, fileSize: itemAttributes.fileSize!)
                        }
                        else {
                            print("ModuleFolder: Ignoring unknown file: \(String(describing: itemURL))")
                        }
                    }
                }
                catch {
                    print("ModuleFolder: Unable to read module \(String(describing: itemURL)) attributes: \(error.localizedDescription)")
                }
            }
        }
        catch {
            print("ModuleFolder: Unable to load contents of module directory \(String(describing: url)): \(error.localizedDescription)")
        }
        
        children = buildChildren()
    }
    
    private func buildChildren() -> [ModuleListItem] {
        var children: [ModuleListItem] = []
        let sortedFolders = subfolders.sorted { $0.value.displayName < $1.value.displayName }
        let sortedModules = modules.sorted { $0.value.displayName < $1.value.displayName }
        for folder in sortedFolders {
            children.append(folder.value)
        }
        for module in sortedModules {
            children.append(module.value)
        }
        return children
    }
    
    
    // fileName must end in ".bin"
    private func addModuleFile(fileName: String, fileURL: URL, fileSize: Int) {
        var moduleName = fileName.lowercased()
        moduleName.removeLast(4) // Remove ".bin"
        guard let lastChar = moduleName.last else {
            print("ModuleFolder: Ignoring unknwon file: \(String(describing: fileURL))")
            return
        }

        if (lastChar == "c" || lastChar == "d" || lastChar == "g") {
            moduleName.removeLast(1)
        }
        
        var module = modules[moduleName]
        if (module == nil) {
            module = Module(baseFilename: moduleName)
            modules[moduleName] = module
        }
        
        if (lastChar == "g") {
            module!.loadGROM(url: fileURL, size: fileSize)
        }
        else if (lastChar == "d") {
            module!.loadROMD(url: fileURL, size: fileSize)
        }
        else {
            module!.loadROMC(url: fileURL, size: fileSize)
        }
    }
}


class Module: ModuleListItem {
    let bankSize = 8192
    let moduleAddressOffset: UInt16 = UInt16(0x6000)  // Note: both module GROMs and ROMs are based at >6000
    let maxNumGromBanks = 5
    
    private var baseFilename: String
    private var grom: MemoryPool? = nil
    private var romc: MemoryPool? = nil
    private var romd: MemoryPool? = nil
    
    private var currentRomBank = 0

    private let fm = FileManager.default

    
    init(baseFilename: String) {
        self.baseFilename = baseFilename
        super.init(displayName: baseFilename, isFolder: false)
        self.displayName = determineDisplayName()
    }

    
    func loadGROM(url: URL, size: Int) {
        guard (grom == nil) else {
            print("Module: Already loaded GROM for module \(baseFilename): extra file \(String(describing: url))")
            return
        }
        
        let numGROMs: Int = Int((Double(size) / Double(bankSize)).rounded(.up))
        guard (numGROMs <= maxNumGromBanks) else {
            print("Module: GROM file too large: \(String(describing: url))")
            return
        }
        
        grom = MemoryPool(capacity: maxNumGromBanks * bankSize, readOnly: true)
        guard (grom!.loadFile(url: url, count: size)) else {
            grom = nil
            return
        }
        
        displayName = determineDisplayName()
    }
    
    func loadROMC(url: URL, size: Int) {
        guard (romc == nil) else {
            print("Module: Already loaded ROM C for module \(baseFilename): extra file \(String(describing: url))")
            return
        }
        
        let numROMs: Int = Int((Double(size) / Double(bankSize)).rounded(.up))
        romc = MemoryPool(capacity: numROMs * bankSize, readOnly: true)
        guard (romc!.loadFile(url: url, count: size)) else {
            romc = nil
            return
        }
        
        displayName = determineDisplayName()
    }
    
    func loadROMD(url: URL, size: Int) {
        guard (romd == nil) else {
            print("Module: Already loaded ROM D for module \(baseFilename): extra file \(String(describing: url))")
            return
        }
        
        if (size != bankSize) {
            print("Module: Incorrect size for ROM D for file \(String(describing: url)): \(size) (\(bankSize) expected)")
        }
        
        romd = MemoryPool(capacity: size, readOnly: true)
        guard (romd!.loadFile(url: url, count: size)) else {
            romd = nil
            return
        }
        
        displayName = determineDisplayName()
    }
    
    
    private func determineDisplayName() -> String {
        if let grom = grom {
            let numGroms = grom.capacity / bankSize
            for bank in (0..<numGroms) {
                if let name = checkForModuleName(grom, atOffset: bank * bankSize) {
                    return name
                }
            }
        }
        
        if let name = checkForModuleName(romd) {
            return name
        }
        
        if let name = checkForModuleName(romc) {
            return name
        }
        
        return "\(baseFilename) (Auto Start)"
    }
    
    private func checkForModuleName(_ pool: MemoryPool?, atOffset: Int = 0) -> String? {
        guard let pool = pool else {
            return nil
        }
        
        if (pool.bytes[atOffset] != UInt8(0xaa)) {
            return nil
        }
        
        let nameAddr = (Int(pool.bytes[atOffset + 6]) << 8) | Int(pool.bytes[atOffset + 7])
        if (nameAddr > 0) {
            let offset = nameAddr + 4 - Int(moduleAddressOffset)
            let nameLen = Int(pool.bytes[offset])
            var name = ""
            for index in 1...nameLen {
                name.append(String(UnicodeScalar(pool.bytes[offset + index])))
            }
            return name
        }
        return nil
    }
    
    
    func getGromByte(_ address: UInt16) -> UInt8 {
        if let g = grom {
            return g.getByte(address - moduleAddressOffset)
        }
        return UInt8(0x00)
    }
    
    func getGromWord(_ address: UInt16) -> UInt16 {
        if let g = grom {
            return g.getWord(address - moduleAddressOffset)
        }
        return UInt16(0x0000)
    }
    
    
    func getRomByte(_ address: UInt16) -> UInt8 {
        if (currentRomBank == 0) {
            if let rd = romd {
                return rd.getByte(address - moduleAddressOffset)
            }
            else if let rc = romc {
                return rc.getByte(address - moduleAddressOffset)
            }
        }
        else {
            var bankOffset: UInt16 = UInt16(currentRomBank * bankSize)
            if (romd != nil) {
                bankOffset -= UInt16(bankSize)
            }
            if let rc = romc {
                return rc.getByte(address - moduleAddressOffset + bankOffset)
            }
        }
        return UInt8(0x00)
    }
    
    func getRomWord(_ address: UInt16) -> UInt16 {
        if (currentRomBank == 0) {
            if let rd = romd {
                return rd.getWord(address - moduleAddressOffset)
            }
            else if let rc = romc {
                return rc.getWord(address - moduleAddressOffset)
            }
        }
        else {
            var bankOffset: UInt16 = UInt16(currentRomBank * bankSize)
            if (romd != nil) {
                bankOffset -= UInt16(bankSize)
            }
            if let rc = romc {
                return rc.getWord(address - moduleAddressOffset + bankOffset)
            }
        }
        return UInt16(0x0000)
    }
}


