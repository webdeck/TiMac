//
//  ModulePickerModel.swift
//  TI994A
//
//  Created by Mike Riccio on 2/17/24.
//

import Foundation
import Logging
import Observation // Import Observation framework


@Observable // Apply the @Observable macro
class ModulePickerModel { // No longer needs ObservableObject conformance
    static let shared = ModulePickerModel()

    // Remove @Published
    private(set) var modules: ModuleFolder
    private(set) var loadedModuleName: String?
    
    private var loadedModule: Module? = nil


    private init() {
        let url = URL(string: "FinalGROM99.bundle", relativeTo: Bundle.main.resourceURL)!
        modules = ModuleFolder(displayName: "Modules", url: url)

        var loadedModuleURL: URL? = nil
        if let loadedModule = UserDefaults.standard.string(forKey: "loadedModule") {
            loadedModuleURL = URL(string: loadedModule)
        }
        loadModuleWithURL(fileURL: loadedModuleURL)
    }
    
    func loadModule(module: Module?) {
        var loadedModuleURL: URL? = nil
        if let module = module {
            loadedModuleName = module.displayName
            loadedModuleURL = module.getURL()
        } else {
            loadedModuleName = nil
        }
        
        var loadedModuleURLString: String? = nil
        if let url = loadedModuleURL {
            loadedModuleURLString = url.absoluteString
        }
        UserDefaults.standard.set(loadedModuleURLString, forKey: "loadedModule")
        
        self.loadedModule = module
        MemoryBus.shared.loadModule(module: module)
    }
    
    func getLoadedModuleURL() -> URL? {
        if let module = loadedModule {
            return module.getURL()
        } else {
            return nil
        }
    }
    
    func loadModuleWithURL(fileURL: URL?) {
        if let url = fileURL {
            loadModule(module: modules.findModuleWithFile(fileURL: url))
        } else {
            loadModule(module: nil)
        }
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
        
        findFiles()
        loadModules()
        buildChildren()
    }
    
    private func findFiles() {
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
                        if (getModuleForFile(fileURL: itemURL, fileSize: itemAttributes.fileSize!) == nil) {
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
    }
    
    private func loadModules() {
        for module in modules.values {
            module.loadFiles()
        }
    }
    
    private func buildChildren() {
        let sortedFolders = subfolders.sorted { $0.value.displayName < $1.value.displayName }
        let sortedModules = modules.sorted { $0.value.displayName < $1.value.displayName }
        for folder in sortedFolders {
            children.append(folder.value)
        }
        for module in sortedModules {
            children.append(module.value)
        }
    }
    
    
    func findModuleWithFile(fileURL: URL) -> Module? {
        guard let moduleFile = getModuleFileFromURL(fileURL: fileURL) else {
            return nil
        }
        
        if let module = modules[moduleFile.moduleName] {
            return module
        }
        
        for folder in subfolders {
            if let module = folder.value.findModuleWithFile(fileURL: fileURL) {
                return module
            }
        }
        
        return nil
    }
    
    
    private func getModuleFileFromURL(fileURL: URL, fileSize: Int = 0) -> ModuleFile? {
        let fileExt = fileURL.pathExtension.lowercased()
        if (fileExt != "bin") {
            return nil
        }
        
        var fileType: ModuleFileType = .romc
        var moduleName = fileURL.lastPathComponent.lowercased()
        moduleName.removeLast(4) // Remove ".bin"
        
        if (moduleName.count <= 8) {
            guard let lastChar = moduleName.last else {
                return nil
            }
            
            if (lastChar == "c") {
                moduleName.removeLast()
            }
            else if (lastChar == "d") {
                moduleName.removeLast()
                fileType = .romd
            }
            else if (lastChar == "g") {
                moduleName.removeLast()
                fileType = .grom
            }
        }

        return ModuleFile(type: fileType, moduleName: moduleName, url: fileURL, size: fileSize)
    }
    
    private func getModuleForFile(fileURL: URL, fileSize: Int) -> Module? {
        if let moduleFile = getModuleFileFromURL(fileURL: fileURL, fileSize: fileSize) {
            var module = modules[moduleFile.moduleName]
            if (module == nil) {
                module = Module(baseFilename: moduleFile.moduleName)
                modules[moduleFile.moduleName] = module
            }
            
            module!.addFile(moduleFile: moduleFile)
            return module
        }
        else {
            return nil
        }
    }
}


enum ModuleFileType {
    case grom, romc, romd
}

struct ModuleFile {
    var type: ModuleFileType
    var moduleName: String
    var url: URL
    var size: Int
}

class ModuleMemoryPool {
    var pool: MemoryPool
    var numBanks: Int
    var currentBank: Int
    
    init(pool: MemoryPool, numBanks: Int, currentBank: Int) {
        self.pool = pool
        self.numBanks = numBanks
        self.currentBank = currentBank
    }
}


class Module: ModuleListItem {
    static let bankSize = 8192
    static var debug: Bool = SettingsModel.getDebugModules()

    let moduleAddressOffset: UInt16 = UInt16(0x6000)  // Both module GROMs and ROMs are based at >6000
    let maxNumGromBanks = 5
    
    private var baseFilename: String
    private var files: [ModuleFileType:ModuleFile] = [:]
    
    private var grom: ModuleMemoryPool? = nil
    private var rom: ModuleMemoryPool? = nil
    
    private let fm = FileManager.default
    
    private static let logger = Logger(label: "ti-module")


    
    var description: String {
        var s = "Module: displayName=\(displayName) baseFilename=\(baseFilename) " +
                "grom=\(String(describing: grom)) rom=\(String(describing: rom)) fileURLs:"
        for (key, value) in files {
            s = s + " \(String(describing: key))=\(String(describing: value))"
        }
        return s
    }
    
    
    init(baseFilename: String) {
        self.baseFilename = baseFilename
        super.init(displayName: "\(baseFilename)*", isFolder: false)
    }
    
    func addFile(moduleFile: ModuleFile) {
        let type = moduleFile.type
        guard (files[type] == nil) else {
            print("Module: Already have assigned file of type \(String(describing: type)) for module \(baseFilename): old: \(String(describing: files[type])), new: \(String(describing: moduleFile.url))")
            return
        }
        
        files[type] = moduleFile
    }
    
    func loadFiles() {
        if let gromFile = files[.grom] {
            grom = loadFile(firstFile: gromFile, size: maxNumGromBanks * Module.bankSize)
        }
        
        if let romcFile = files[.romc] {
            rom = loadFile(firstFile: romcFile, secondFile: files[.romd])
        }
        
        displayName = determineDisplayName()
    }
    
    func loadFile(firstFile: ModuleFile, secondFile: ModuleFile? = nil, size: Int? = nil) -> ModuleMemoryPool? {
        var fileSize = firstFile.size
        if let sf = secondFile {
            // If second file is specified, second file must be exactly bankSize in length
            if (sf.size != Module.bankSize) {
                print("Module: Incorrect size for file: file=\(String(describing: sf)), expected size \(Module.bankSize)")
                return nil
            }
            fileSize += sf.size
        }
        
        var poolSize = fileSize
        if let size = size {
            if (fileSize > size) {
                print("Module: File(s) too large: files=[\(String(describing: firstFile)), \(String(describing: secondFile))], maxSize=\(poolSize)")
                return nil
            }
            poolSize = size
        }
        
        let pool = MemoryPool(capacity: poolSize, readOnly: true)
        guard (pool.loadFile(url: firstFile.url, count: firstFile.size)) else {
            return nil
        }
        
        if let sf = secondFile {
            guard (pool.loadFile(url: sf.url, start: firstFile.size, count: sf.size)) else {
                return nil
            }
        }
        
        let numBanks = Int((Double(fileSize) / Double(Module.bankSize)).rounded(.up))
        return ModuleMemoryPool(pool: pool, numBanks: numBanks, currentBank: 0)
    }
    
    func getURL() -> URL? {
        if let firstFile = files.first {
            return firstFile.value.url
        } else {
            return nil
        }
    }
    
    
    private func determineDisplayName() -> String {
        if let grom = grom {
            let numGroms = grom.numBanks
            for bank in (0..<numGroms) {
                if let name = checkForModuleName(grom.pool, atOffset: bank * Module.bankSize) {
                    return name
                }
            }
        }
        
        if let rom = rom {
            if let name = checkForModuleName(rom.pool) {
                return name
            }
        }
        
        return "\(baseFilename)*"
    }
    
    private func checkForModuleName(_ pool: MemoryPool?, atOffset: Int = 0) -> String? {
        guard let pool = pool else {
            return nil
        }
        
        if (pool.bytes[atOffset] != UInt8(0xaa)) {
            return nil
        }
        
        var nameAddr = 0
        var offset = 0
        var nextEntryAddr = (Int(pool.bytes[atOffset + 6]) << 8) | Int(pool.bytes[atOffset + 7])
        while (nextEntryAddr > 0) {
            nameAddr = nextEntryAddr
            offset = nextEntryAddr - Int(moduleAddressOffset)
            nextEntryAddr = (Int(pool.bytes[offset]) << 8) | Int(pool.bytes[offset + 1])
        }
        if (nameAddr > 0) {
            offset += 4
            let nameLen = Int(pool.bytes[offset])
            var name = ""
            for index in 1...nameLen {
                let s = String(UnicodeScalar(pool.bytes[offset + index]))
                if (s != "\"") {
                    name.append(s)
                }
            }
            return name.trimmingCharacters(in: .whitespaces)
        }
        return nil
    }
    
    
    private func getBankedByte(address: UInt16, pool: ModuleMemoryPool?) -> UInt8 {
        if let pool = pool {
            let offset = pool.currentBank * Module.bankSize
            return pool.pool.getByte(Int(address - moduleAddressOffset) + offset)
        }
        return UInt8(0x00)
    }
    
    private func getBankedWord(address: UInt16, pool: ModuleMemoryPool?) -> UInt16 {
        if let pool = pool {
            let offset = pool.currentBank * Module.bankSize
            return pool.pool.getWord(Int(address - moduleAddressOffset) + offset)
        }
        return UInt16(0x0000)
    }
    
    private func setCurrentBank(address: UInt16, pool: ModuleMemoryPool?) {
        guard let p = pool else {
            if (Self.debug) {
                Module.logger.warning("Module: setCurrentBank for non-existant pool")
            }
            return
        }
        
        guard (p.numBanks > 0) else {
            if (Self.debug) {
                Module.logger.warning("Module: setCurrentBank: no banks available to switch to: address=\(address.hex()), pool=\(String(describing: pool))")
            }
            return
        }
        
        p.currentBank = Int((address - moduleAddressOffset) >> 1) % p.numBanks
        if (Self.debug) {
            Module.logger.info("Module: setCurrentBank: address=\(address.hex()) -> bank=\(p.currentBank)")
        }
    }

    
    func getGromByte(_ address: UInt16) -> UInt8 {
        return getBankedByte(address: address, pool: grom)
    }
    
    func getGromWord(_ address: UInt16) -> UInt16 {
        return getBankedWord(address: address, pool: grom)
    }

    func setCurrentGromBank(address: UInt16) {
        setCurrentBank(address: address, pool: grom)
    }


    func getRomByte(_ address: UInt16) -> UInt8 {
        return getBankedByte(address: address, pool: rom)
    }
    
    func getRomWord(_ address: UInt16) -> UInt16 {
        return getBankedWord(address: address, pool: rom)
    }
    
    func setCurrentRomBank(address: UInt16) {
        setCurrentBank(address: address, pool: rom)
    }
    
    
    func getRomHeatmapEntry(_ address: UInt16) -> HeatmapEntry? {
        return getHeatmapEntry(address, pool: rom)
    }
    
    func getGromHeatmapEntry(_ address: UInt16) -> HeatmapEntry? {
        return getHeatmapEntry(address, pool: grom)
    }
    
    private func getHeatmapEntry(_ address: UInt16, pool: ModuleMemoryPool?) -> HeatmapEntry? {
        if let p = pool {
            return p.pool.getHeatmapEntry(address - 0x6000)
        }
        return nil
    }
    
    func logRomAnnotations(to: Logger) {
        if let pool = rom {
            pool.pool.heatmap.logAnnotations(to: to, withBanking: true)
        }
    }
}
