//
//  BIOSStore.swift
//  TiMac
//
//  The system ROMs, read from MAME's ROM set zips in a folder the user chooses.
//

import AppKit
import CryptoKit


/// The system ROMs, from MAME's ROM set zips (`ti99_4a.zip`, `ti99_4qi.zip`, `ti99_4.zip`,
/// `ti99_speech.zip`, `ti99_fdc.zip`, `ti99_hfdc.zip`, `ti99_tipi.zip`, `ti99_gkracker.zip`, `ti99_pcode.zip`) in a folder the user chooses. The app doesn't bundle them.
///
/// Each ROM is identified by the SHA1 of its contents, as MAME does, so a file is found whatever
/// its name in the zip. The TI-99/4A console ROMs are required (the 4QI and 99/4 sets only add
/// those consoles to Settings); without speech, HFDC or TIPI ROMs that
/// device is left without its ROM. The folder is kept as a read-only security-scoped bookmark,
/// and the ROMs are read into memory when it's chosen or resolved at launch.
final class BIOSStore {
    static let shared = BIOSStore()
    static let folderBookmarkKey = "BIOSFolderBookmark"

    /// A MAME ROM set: one zip.
    enum ROMSet: CaseIterable {
        case console, console4QI, console4EV, console4P, console4, console8, evpc, geneve, genmod, speech, tiFDC, corcomp, corcompRevA, corcompRevAOther, corcomp1984, corcomp1984Title, myarcDDCC, bwg, hfdc, hx5102, tipi, gkracker, myarcMem, corcompMem, foundationMem, pcode, mbx, rs232, corcompRS232, myarcRS232, thermal, cf7, nanoPEB, scsi, scsi16, hexbus

        var zipName: String {
            switch self {
            case .console: return "ti99_4a.zip"
            case .console4QI: return "ti99_4qi.zip"
            case .console4EV: return "ti99_4ev.zip"
            case .evpc:    return "ti99_evpc.zip"
            case .console4P: return "ti99_4p.zip"
            case .console4: return "ti99_4.zip"
            case .console8: return "ti99_8.zip"
            case .geneve:  return "geneve.zip"
            case .genmod:  return "genmod.zip"
            case .speech:  return "ti99_speech.zip"
            case .tiFDC:   return "ti99_fdc.zip"
            case .corcomp: return "ti99_ccdcc.zip"
            case .corcompRevA: return "ti99_ccfdc.zip"
            case .corcompRevAOther: return "CorComp Rev A DSR .bin"
            case .corcomp1984: return "CorComp 1984 DSR .bin"
            case .corcomp1984Title: return "CorComp 1984 TI title DSR .bin"
            case .myarcDDCC: return "ti99_ddcc1.zip"
            case .bwg: return "ti99_bwg.zip"
            case .hx5102: return "ti_hx5102.zip"
            case .hfdc:    return "ti99_hfdc.zip"
            case .tipi:    return "ti99_tipi.zip"
            case .gkracker: return "ti99_gkracker.zip"
            case .myarcMem: return "ti99_myarcmem.zip"
            case .corcompMem: return "CorComp Memory Plus .bin"
            case .foundationMem: return "Foundation 128K DSR .bin or .rom"
            case .pcode:   return "ti99_pcode.zip"
            case .mbx:     return "MBX .bin"
            case .rs232:   return "ti99_rs232.zip"
            case .corcompRS232: return "CorComp RS232 DSR .bin"
            case .myarcRS232: return "Myarc RS232 DSR .epr"
            case .thermal: return "ti99_thermal.zip"
            case .cf7:     return "CF7+ DSR .bin"
            case .nanoPEB: return "nanoPEB EEPROM .bin"
            case .scsi:    return "ti99_whtscsi.zip"
            case .scsi16:  return "SCSI DSR v1.6b .bin"
            case .hexbus:  return "Hexbus Interface DSR .bin"
            }
        }

        var title: String {
            switch self {
            case .console: return "Console ROM and GROMs"
            case .console4QI: return "TI-99/4QI GROM 0"
            case .console4EV: return "TI-99/4A with EVPC GROM 1"
            case .evpc:    return "EVPC"
            case .console4P: return "SGCPU (TI-99/4P)"
            case .console4: return "TI-99/4 ROM and GROMs"
            case .console8: return "TI-99/8 ROMs and GROMs"
            case .geneve:  return "Geneve 9640 boot ROMs"
            case .genmod:  return "Geneve GenMod boot ROMs"
            case .speech:  return "Speech Synthesizer"
            case .tiFDC:   return "TI Disk Controller"
            case .corcomp: return "CorComp Disk Controller"
            case .corcompRevA: return "CorComp Disk Controller Rev A"
            case .corcompRevAOther: return "CorComp Rev A, other DSRs"
            case .corcomp1984: return "CorComp 9900, 1984 DSR"
            case .corcomp1984Title: return "CorComp 9900, 1984 DSR without its menu"
            case .myarcDDCC: return "Myarc Disk Controller"
            case .bwg: return "BwG Disk Controller"
            case .hx5102: return "HX5102 Hexbus Drive"
            case .hfdc:    return "Myarc HFDC"
            case .tipi:    return "TIPI"
            case .gkracker: return "GRAM Kracker loader"
            case .myarcMem: return "Myarc memory card"
            case .corcompMem: return "CorComp memory card"
            case .foundationMem: return "Foundation 128K memory card"
            case .pcode:   return "P-Code card"
            case .mbx:     return "Milton Bradley MBX"
            case .rs232:   return "RS232/PIO card"
            case .corcompRS232: return "CorComp RS232 card"
            case .myarcRS232: return "Myarc RS232 card"
            case .thermal: return "Thermal Printer"
            case .cf7:     return "CF7+"
            case .nanoPEB: return "nanoPEB"
            case .scsi:    return "WHT SCSI card"
            case .scsi16:  return "WHT SCSI card, DSR 1.6b"
            case .hexbus:  return "TI-99/4A Hexbus Interface"
            }
        }

        var isRequired: Bool { self == .console }

        /// Not a MAME set: loose files in the folder, any name, matched by SHA1; found when any of its ROMs is (both, for the 1984 CorComp DSR).
        var isLoose: Bool { [.corcompRevAOther, .corcomp1984, .corcomp1984Title, .corcompMem, .foundationMem, .mbx, .corcompRS232, .myarcRS232, .cf7, .nanoPEB, .scsi16, .hexbus].contains(self) }

        var roms: [ROM] { ROM.allCases.filter { $0.set == self } }
    }

    /// One ROM image, with the SHA1s it's accepted with, most preferred first.
    enum ROM: CaseIterable {
        case consoleHigh, consoleLow, grom0, grom1, grom2
        case grom0QI
        case console4High, console4Low, grom0_4, grom1_4, grom2_4
        case geneveBoot098, geneveBoot100, geneveBoot200
        case genmodBoot100, genmodBoot200
        case speechLow, speechHigh
        case tiFDCDSRLow, tiFDCDSRHigh
        case corcompDSRLow, corcompDSRHigh
        case corcompRevADSRLow, corcompRevADSRHigh
        case corcompRevATitleDSRLow, corcompRevAOct11DSRLow, corcompRevAOct11TitleDSRLow
        case corcomp1984DSRLow, corcomp1984DSRHigh
        case corcomp1984TitleDSR
        case myarcDDCCDSR
        case bwgDSR
        case hx5102ROM1, hx5102ROM2
        case grom1EV, evpcDSR
        case console4PHigh, console4PLow
        case console8ROM0, console8ROM1, console8Pascal
        // By the port each library is at
        case grom0F830, grom1F830, grom2F830, grom0F860, grom1F860, grom2F860
        case grom0F840, grom1F840, grom2F840, grom3F840, grom4F840, grom5F840, grom6F840, grom7F840
        case grom0F850, grom1F850, grom2F850, grom3F850, grom4F850, grom5F850, grom6F850, grom7F850

        /// The TI-99/8's libraries of GROMs, beside the system's
        static let speechGROMs8: [ROM] = [.grom0F840, .grom1F840, .grom2F840, .grom3F840, .grom4F840, .grom5F840, .grom6F840, .grom7F840]
        static let pascalGROMs8: [ROM] = [.grom0F850, .grom1F850, .grom2F850, .grom3F850, .grom4F850, .grom5F850, .grom6F850, .grom7F850]
        static let pascalGROMs8b: [ROM] = [.grom0F860, .grom1F860, .grom2F860]
        case hfdcDSR
        case tipiDSR
        case gkrackerLoader
        case myarcMemDSR
        case corcompMemDSR31, corcompMemDSR242
        case foundationMemDiskDSR, foundationMemDSR, foundationMemMyarcDSR
        case pcodeROM0, pcodeROM1
        case pcodeGROM0, pcodeGROM1, pcodeGROM2, pcodeGROM3, pcodeGROM4, pcodeGROM5, pcodeGROM6, pcodeGROM7
        case mbxROM
        case rs232DSR
        case corcompRS232DSR
        case myarcRS232DijitDSR, myarcRS232DSR
        case thermalDSR
        case cf7DSR
        case nanoPEBROM
        case scsiDSR15
        case scsiDSR16b
        case hexbusDSR

        var set: ROMSet {
            switch self {
            case .consoleHigh, .consoleLow, .grom0, .grom1, .grom2: return .console
            case .grom0QI: return .console4QI
            case .grom1EV: return .console4EV
            case .evpcDSR: return .evpc
            case .console4PHigh, .console4PLow: return .console4P
            case .console8ROM0, .console8ROM1, .console8Pascal, .grom0F830, .grom1F830, .grom2F830, .grom0F860, .grom1F860, .grom2F860,
                 .grom0F840, .grom1F840, .grom2F840, .grom3F840, .grom4F840, .grom5F840, .grom6F840, .grom7F840,
                 .grom0F850, .grom1F850, .grom2F850, .grom3F850, .grom4F850, .grom5F850, .grom6F850, .grom7F850: return .console8
            case .console4High, .console4Low, .grom0_4, .grom1_4, .grom2_4: return .console4
            case .geneveBoot098, .geneveBoot100, .geneveBoot200: return .geneve
            case .genmodBoot100, .genmodBoot200: return .genmod
            case .speechLow, .speechHigh: return .speech
            case .tiFDCDSRLow, .tiFDCDSRHigh: return .tiFDC
            case .corcompDSRLow, .corcompDSRHigh: return .corcomp
            case .corcompRevADSRLow, .corcompRevADSRHigh: return .corcompRevA
            case .corcompRevATitleDSRLow, .corcompRevAOct11DSRLow, .corcompRevAOct11TitleDSRLow: return .corcompRevAOther
            case .corcomp1984DSRLow, .corcomp1984DSRHigh: return .corcomp1984
            case .corcomp1984TitleDSR: return .corcomp1984Title
            case .myarcDDCCDSR: return .myarcDDCC
            case .bwgDSR: return .bwg
            case .hx5102ROM1, .hx5102ROM2: return .hx5102
            case .hfdcDSR: return .hfdc
            case .tipiDSR: return .tipi
            case .gkrackerLoader: return .gkracker
            case .myarcMemDSR: return .myarcMem
            case .corcompMemDSR31, .corcompMemDSR242: return .corcompMem
            case .foundationMemDiskDSR, .foundationMemDSR, .foundationMemMyarcDSR: return .foundationMem
            case .pcodeROM0, .pcodeROM1: return .pcode
            case .pcodeGROM0, .pcodeGROM1, .pcodeGROM2, .pcodeGROM3, .pcodeGROM4, .pcodeGROM5, .pcodeGROM6, .pcodeGROM7: return .pcode
            case .mbxROM: return .mbx
            case .rs232DSR: return .rs232
            case .corcompRS232DSR: return .corcompRS232
            case .myarcRS232DijitDSR, .myarcRS232DSR: return .myarcRS232
            case .thermalDSR: return .thermal
            case .cf7DSR: return .cf7
            case .nanoPEBROM: return .nanoPEB
            case .scsiDSR15: return .scsi
            case .scsiDSR16b: return .scsi16
            case .hexbusDSR: return .hexbus
            }
        }

        /// MAME's file name, for messages.
        var fileName: String {
            switch self {
            case .consoleHigh: return "994a_rom_hb.u610"
            case .consoleLow:  return "994a_rom_lb.u611"
            case .grom0:       return "994a_grom0.u500"
            case .grom1:       return "994a_grom1.u501"
            case .grom2:       return "994a_grom2.u502"
            case .grom0QI:     return "994qi_grom0.u29"
            case .console4High: return "994_rom_hb.u610"
            case .console4Low: return "994_rom_lb.u611"
            case .grom0_4:     return "994_grom0.u500"
            case .grom1_4:     return "994_grom1.u501"
            case .grom2_4:     return "994_grom2.u502"
            case .geneveBoot098: return "genbt098.bin"
            case .geneveBoot100: return "genbt100.bin"
            case .geneveBoot200: return "genbt200.bin"
            case .genmodBoot100: return "gnmbt100.bin"
            case .genmodBoot200: return "gnmbt200.bin"
            case .speechLow:   return "cd2325a.vsm"
            case .speechHigh:  return "cd2326a.vsm"
            case .tiFDCDSRLow:  return "fdc_dsr.u26"
            case .tiFDCDSRHigh: return "fdc_dsr.u27"
            case .corcompDSRLow:  return "ccdcc_v89.u3"
            case .corcompDSRHigh: return "ccdcc_v89.u4"
            case .corcompRevADSRLow:  return "ccfdc_v89mg.u1"
            case .corcompRevADSRHigh: return "ccfdc_v89mg.u2"
            case .corcompRevATitleDSRLow: return "ccfdc_v89mg_title.bin"
            case .corcompRevAOct11DSRLow: return "cc_mgbank1.bin"
            case .corcompRevAOct11TitleDSRLow: return "cc_mgbank1_title.bin"
            case .corcomp1984DSRLow: return "cc_1984_bank1.bin"
            case .corcomp1984DSRHigh: return "cc_1984_bank2.bin"
            case .corcomp1984TitleDSR: return "9900cesFIXED.bin"
            case .myarcDDCCDSR: return "ddcc1.u3"
            case .bwgDSR: return "bwg_dsr.u15"
            case .hx5102ROM1: return "hx5102_rom1.u25"
            case .hx5102ROM2: return "hx5102_rom2.u29"
            case .grom1EV: return "994ev_grom1.u501"
            case .evpcDSR: return "evpc_dsr.u21"
            case .console4PHigh: return "sgcpu_hb.bin"
            case .console4PLow: return "sgcpu_lb.bin"
            case .console8ROM0: return "rom0.u4"
            case .console8ROM1: return "rom1.u25"
            case .console8Pascal: return "pascal.u25a"
            case .grom0F830: return "g0_f830.bin"
            case .grom1F830: return "g1_f830.bin"
            case .grom2F830: return "g2_f830.bin"
            case .grom0F840: return "g0_f840.bin"
            case .grom1F840: return "g1_f840.bin"
            case .grom2F840: return "g2_f840.bin"
            case .grom3F840: return "g3_f840.bin"
            case .grom4F840: return "g4_f840.bin"
            case .grom5F840: return "g5_f840.bin"
            case .grom6F840: return "g6_f840.bin"
            case .grom7F840: return "g7_f840.bin"
            case .grom0F850: return "g0_f850.bin"
            case .grom1F850: return "g1_f850.bin"
            case .grom2F850: return "g2_f850.bin"
            case .grom3F850: return "g3_f850.bin"
            case .grom4F850: return "g4_f850.bin"
            case .grom5F850: return "g5_f850.bin"
            case .grom6F850: return "g6_f850.bin"
            case .grom7F850: return "g7_f850.bin"
            case .grom0F860: return "g0_f860.bin"
            case .grom1F860: return "g1_f860.bin"
            case .grom2F860: return "g2_f860.bin"
            case .hfdcDSR:     return "hfdc_dsr.u34"
            case .tipiDSR:     return "tipidsr.u2"
            case .gkrackerLoader: return "gkracker.bin"
            case .myarcMemDSR: return "myarc512k_xb2_dsr.bin"
            case .corcompMemDSR31: return "CorComp 256-512K v3.1 PEB firmware.bin"
            case .corcompMemDSR242: return "CorComp 256-512K v2.42 PEB firmware.bin"
            case .foundationMemDiskDSR: return "foundation_dskx.bin"
            case .foundationMemDSR: return "foundation.bin"
            case .foundationMemMyarcDSR: return "F-XB212.ROM"
            case .pcodeROM0: return "pcode_rom0.u1"
            case .pcodeROM1: return "pcode_rom1.u18"
            case .pcodeGROM0: return "pcode_grom0.u11"
            case .pcodeGROM1: return "pcode_grom1.u13"
            case .pcodeGROM2: return "pcode_grom2.u14"
            case .pcodeGROM3: return "pcode_grom3.u16"
            case .pcodeGROM4: return "pcode_grom4.u19"
            case .pcodeGROM5: return "pcode_grom5.u20"
            case .pcodeGROM6: return "pcode_grom6.u21"
            case .pcodeGROM7: return "pcode_grom7.u22"
            case .mbxROM: return "mbx_MM52664MBX-N_ROM.bin"
            case .rs232DSR: return "rs232pio_dsr.u1"
            case .corcompRS232DSR: return "1985CCRS2322732Epromdiff.BIN"
            case .myarcRS232DijitDSR: return "MYRS232D.EPR"
            case .myarcRS232DSR: return "myrs232orig.epr"
            case .thermalDSR: return "thermal.u12"
            case .cf7DSR: return "CF7A+ DSR.bin"
            case .nanoPEBROM: return "NanoPEB EEPROM Dump.bin"
            case .scsiDSR15: return "scsidsr150.u6"
            case .scsiDSR16b: return "SCSI DSR v1.6b.bin"
            case .hexbusDSR: return "hexbus-4a-dsr.bin"
            }
        }

        var sha1s: [String] {
            switch self {
            case .consoleHigh: return ["a45245707c3dccea902b718554a882d214a82504"]
            case .consoleLow:  return ["f4e774fd5913b387a763f1b8de5524c54b255434"]
            case .grom0:       return ["ea15d8b0ac52112dc0d5f4ab9a79ac8ca1cc1bbc"]
            case .grom1:       return ["3ecead4b83ec525084c70b6123d4053f8a80e1f7"]
            case .grom2:       return ["e255f0d65d69b927cecb8fcfac7a4c17d585ea96"]
            case .grom0QI:     return ["95dcf5b7350ade65297eadd2d680c27561cc975c"]
            case .console4High: return ["d085213c64701d429ae535f9a4ac8a50427a8343"]
            case .console4Low: return ["7741ae9294c51a44a78033d1b77c01568a6bbfb9"]
            case .grom0_4:     return ["4658d3d01c0131c283a30cebd12e76754d41a84a"]
            case .grom1_4:     return ["6d849a76011273a069a98ed0c3feaf13831c942f"]
            case .grom2_4:     return ["725e3f26f8c819f356e4bb405b4102b5ae1e0e70"]
            case .geneveBoot098: return ["2d5d09177afe97d63ceb3ad59b498b1c9e2153f7"]
            case .geneveBoot100: return ["b44618b54dabac3882543e18555d482b299e0109"]
            case .geneveBoot200: return ["15d3bb48edb301364ecbd42025c4a2539cc3070d"]
            case .genmodBoot100: return ["6ef297eda78dc705946f6494e9d7e95e5216ec47"]
            case .genmodBoot200: return ["139ed03d365b21123295cd99c73736ee424dbb74"]
            case .speechLow:   return ["0ef4f178716b575a1c0c970c56af8a8d97561ffe"]
            case .speechHigh:  return ["a367242c2c96cebf0e2bf21862f3f6734b2b3020"]
            case .tiFDCDSRLow:  return ["0c24fb4944843ad3f08b0b139244a6bb05e1c6c2"]
            case .tiFDCDSRHigh: return ["3646c3bcd2dce16b918ee01ea65312f36ae811d2"]
            case .corcompDSRLow:  return ["b88aea1141769dad4e4bea5f93ac4f63a627cc82"]
            case .corcompDSRHigh: return ["26f8096ae60f3839902b4e8764c5fde283ad4ba2"]
            case .corcompRevADSRLow:  return ["bd30103d80c43d4b35e0669145cef7b5c6b9813b"]
            case .corcompRevADSRHigh: return ["7744f777b51eedf614f766576bbc3f8c2c2e0042"]
            case .corcompRevATitleDSRLow: return ["d83d8ae8e8b3d6afa2221b292a4a5131da28cca5"]   // tools/make-corcomp-title-rom.py, not in MAME
            case .corcompRevAOct11DSRLow: return ["c302bca4c3a39ab41928c7b6f2e0d9aaee1283cb"]   // not in MAME
            case .corcompRevAOct11TitleDSRLow: return ["c9b1414253421f37a86a83c839d194c591684ad1"]   // the same patch
            case .corcomp1984DSRLow: return ["b7c79aa4f56ee8acd476916cbed270827ffb5f58"]   // not in MAME
            case .corcomp1984DSRHigh: return ["cab83a6ca5e128c74692759600a83fefc0ef1d25"]
            case .corcomp1984TitleDSR: return ["d69b4cfb59d274a28e4e34e94b236a6dac7e3cab"]   // both EPROMs in one file, not in MAME
            case .myarcDDCCDSR: return ["17af3130d3631b1bc1aa4d7e32a1b1feb66bbfb6"]
            case .bwgDSR: return ["6ad77033ed268f986d9a5439e65f7d391c4b7651"]
            case .hx5102ROM1: return ["1532f6f23e0104326c21909cb0ec46936242a12a"]
            case .hx5102ROM2: return ["2f1d01378943436f0abd5b20710f6c8c175fde13"]
            case .grom1EV: return ["1a98de5ee886dce705de5cce11034a7be31aceac"]
            case .evpcDSR: return ["6e8060f86e3bb9c36f244d88825e3fe237bfe9a9"]
            case .console4PHigh: return ["35e585b2dcd3f2a0005bebb15ede6c5b8c787366"]
            case .console4PLow: return ["dec141fe2eea0b930859cbe1ebd715ac29fa8ecb"]
            case .console8ROM0: return ["13190c5e834baa9c0a70066b566cfcef438ed88a"]
            case .console8ROM1: return ["42c6aed44802cfabdd26b565d6e5ddfcd689f11e"]
            case .console8Pascal: return ["32212ce6426ceccbff73d342d4a3ef699c0ae1e4"]
            case .grom0F830: return ["7327095bf4f390476e69d9fd8424e98ea1f2325a"]
            case .grom1F830: return ["19be8a07d674bc7554c2bc9c7a5725d81e888e6e"]
            case .grom2F830: return ["f65e0fcb2c63e230b4a9563c72f91259b94ce955"]
            case .grom0F840: return ["4b5ef7f1aa43a87e7ae4f02090944be5c39b1f26"]
            case .grom1F840: return ["bb95befa2ffba2cc17ac437386e069e8ff621248"]
            case .grom2F840: return ["17063e33ee8709d0df8030f38bb92c4322d55e1e"]
            case .grom3F840: return ["119b6df9211b5399245e017721fc51b88b60879f"]
            case .grom4F840: return ["dcb044f71d7f8a165b41f39e35a368d8f2d63b67"]
            case .grom5F840: return ["dff714da68de352db93fba309db8e5a8ae7cab1a"]
            case .grom6F840: return ["e927d8b3f8b32aa4fb9f7d080d5262c566a77fc7"]
            case .grom7F840: return ["1e6f9f8ec7df4b997a7579be742d0a7d54bc8763"]
            case .grom0F850: return ["cf15912d6dae5a450e0cfd796aa36ea5e521dc56"]
            case .grom1F850: return ["d5884bb2af21c8027311478ee506beac6f46203d"]
            case .grom2F850: return ["03826882ce10fb5a6b3a9ccc85d3d1fe51979d0b"]
            case .grom3F850: return ["fdbe163773b8a30fa6b9508e679be6fa4f99bf7a"]
            case .grom4F850: return ["5ab06aa75ca694b1035ce5ac0bebacc928721388"]
            case .grom5F850: return ["44b2cef29c2d5304a0dcfedbdcdf9f21f2201bf9"]
            case .grom6F850: return ["e29049f0597d5de0bfd5c9c7bfea902abe858010"]
            case .grom7F850: return ["75e87123efde885e27dd749e07cb189eb2cc45a8"]
            case .grom0F860: return ["b89957fbff094b758746391a69dea6907c66b950"]
            case .grom1F860: return ["4695b7f979f59a01ec16c55e4587c3379482b658"]
            case .grom2F860: return ["6ffe501981a1112be1af596a489d96e287fc6be5"]
            case .hfdcDSR:     return ["11df2ecef51de6f543e4eaf8b2529d3e65d0bd59"]
            case .gkrackerLoader: return ["a3bd5257c63e190800921b52dbe3ffa91ad91113"]
            case .myarcMemDSR: return ["4dc7fdfa46842957bcbb0cf2c37764e4bb6d877a"]
            case .corcompMemDSR31: return ["6f42c6bdce126bef82607f9f5533573fa322a1b1"]
            case .corcompMemDSR242: return ["19d84f8fa1c62c3da490726a46dced0593b77ed8"]
            case .foundationMemDiskDSR: return ["8dc555c17a51dafd6ad7d74d1ca3319453c845a0"]   // a 4K EPROM twice, not in MAME
            case .foundationMemDSR: return ["97625ba3b1993c654245e2e7bdcca545c5ad80be"]   // not in MAME
            case .foundationMemMyarcDSR: return ["c5c82acdff72f6f973870a7d73f3fa33dc759793"]   // not in MAME
            case .pcodeROM0: return ["a60e0468bb15ff72f97cf6e80979ca8c11ed0426"]
            case .pcodeROM1: return ["24e2608179921aef312cdee6f455e3f46deb30d0"]
            case .pcodeGROM0: return ["66911fba7599c64981180f8a673581f4b05941ff"]
            case .pcodeGROM1: return ["3d830c8bdac102275ec0702eff1ebf4b67484f52"]
            case .pcodeGROM2: return ["c147bd5d8d624caa690284bfc253c6699e3518d4"]
            case .pcodeGROM3: return ["f7a0ba8050f00ccc1ee328c66df5cc4269748ced"]
            case .pcodeGROM4: return ["1f223f3febcb93e648cefe49c83bfeac802be9d6"]
            case .pcodeGROM5: return ["f5b56c7de1cb1e7345a0716d35f00a3a9722febe"]
            case .pcodeGROM6: return ["56172c56afa3868f2098328f81881022230d949d"]
            case .pcodeGROM7: return ["2ea33d875f9c8e7c00df023a0d8d4461d50f0a87"]
            case .mbxROM: return ["c8f21678a77466c5988783df5ae89927f996611c"]   // not in MAME
            case .rs232DSR: return ["ee609a18a21f1a3ddab334e8798d5f2a0fcefa91"]
            case .corcompRS232DSR: return ["ce9e7bbd239e2fc7945215b2f2523c46195da074"]   // 1985, not in MAME
            case .myarcRS232DijitDSR: return ["f11ab22cdd813e0e44f30e002d8e04e95a9bb5ed"]   // neither in MAME
            case .myarcRS232DSR: return ["886909617d70de60607c3d1e3509a70ad92dd524"]
            case .thermalDSR: return ["2f923e59a3a52b3645e8d26e11a697f320c6d4cb"]
            case .cf7DSR: return ["4d26e5ef0997ed2f3a56eb8104778bfe719b38f2"]       // ti99sim's cf7a+.bin, not in MAME
            case .nanoPEBROM: return ["e908807af8bf10edcaad70ade6eab0e90ce58b25"]   // version 1 (TMS9902), not in MAME
            case .scsiDSR15: return ["f8d8861863e6a17042428e94967fd4ffc4b9d1de"]
            case .scsiDSR16b: return ["37a180a699c54100e5750b0252f70c4d695fd635"]   // not in MAME
            case .hexbusDSR: return ["a50f14650c8b36d32389c4ca55678ec656d75149"]    // tools/make-hexbus-rom.py, not in MAME
            case .tipiDSR:
                return ["4863d07e112fc8f70582bf3167496c74239743be",     // 2024 build (not in MAME)
                        "70950e647d5a5102695580064b0bf8d2703586d3",     // MAME tipidsr_2023.u2
                        "f930e4b079a5b6b24dc20f262e9c599d2051b6be"]     // MAME tipidsr.u2 (2021)
            }
        }

        /// The version an accepted SHA1 is, for ROMs that come in more than one.
        func versionName(sha1: String) -> String? {
            switch self {
            case .tipiDSR: return ["2024", "2023", "2021"][sha1s.firstIndex(of: sha1) ?? 0]
            case .corcompRevATitleDSRLow: return "Oct 23, TI title"
            case .corcompRevAOct11DSRLow: return "Oct 11"
            case .corcompRevAOct11TitleDSRLow: return "Oct 11, TI title"
            case .corcompMemDSR31: return "v3.1"
            case .corcompMemDSR242: return "v2.42"
            case .foundationMemDiskDSR: return "with DSKX"
            case .foundationMemDSR: return "MEM96 only"
            case .foundationMemMyarcDSR: return "Myarc RAM disk"
            case .myarcRS232DijitDSR: return "DIJIT's"
            case .myarcRS232DSR: return "Myarc's"
            case .scsiDSR15: return "v1.5"
            case .scsiDSR16b: return "v1.6b"
            case .nanoPEBROM: return "v1"
            case .geneveBoot098: return "v0.98"
            case .geneveBoot100, .genmodBoot100: return "v1.00"
            case .geneveBoot200, .genmodBoot200: return "v2.00"
            default: return nil
            }
        }
    }

    /// What was found for one ROM set.
    enum SetStatus: Equatable {
        case found
        /// Found in a zip inside `ti99_complete.zip`, which holds MAME's TI-99 sets as zips.
        case foundInComplete
        case missingZip
        case unreadableZip(String)
        /// No file matches these ROMs' SHA1s. `wrong` has the files that look like theirs, with the SHA1s found.
        case missingROMs([String], wrong: [String])

        var description: String {
            switch self {
            case .found: return "Found"
            case .foundInComplete: return "Found in \(BIOSStore.completeZipName)"
            case .missingZip: return "Not found"
            case .unreadableZip(let error): return "Unreadable: \(error)"
            case .missingROMs(let names, let wrong):
                var parts: [String] = []
                if (!wrong.isEmpty) {
                    parts.append("SHA1 not accepted: \(wrong.joined(separator: ", "))")
                }
                if (!names.isEmpty) {
                    parts.append("Missing: \(names.joined(separator: ", "))")
                }
                return parts.joined(separator: ". ")
            }
        }

        /// Files are there but can't be used, unlike a set that just isn't there.
        var isError: Bool { !isFound && self != .missingZip }

        var isFound: Bool { self == .found || self == .foundInComplete }
    }

    /// The result of reading a folder.
    struct FolderReport {
        let folderURL: URL
        var statuses: [ROMSet: SetStatus] = [:]
        var roms: [ROM: Data] = [:]
        /// The SHA1 each found ROM matched
        var romSHA1s: [ROM: String] = [:]
        /// Loose `.bin` files matching no accepted SHA1, as name and SHA1 for display
        var unrecognizedFiles: [String] = []
        /// Why the StrangeCart firmware is wrong, if it is
        var strangeCartFirmwareError: String? = nil
        /// The newest StrangeCart `firmware-*.bin` in the folder (its built-in images)
        var strangeCartFirmware: (name: String, data: Data, sha1: String, version: String?)? = nil

        var hasRequiredROMs: Bool {
            ROMSet.allCases.filter(\.isRequired).allSatisfy { statuses[$0]?.isFound == true }
        }

    }

    /// Why a folder can't be used, for an alert: a sentence, and the folder's report when it
    /// was read (shown as a table of the ROM sets).
    struct FolderProblem {
        let message: String
        var report: FolderReport? = nil

        static func missingConsoleROMs(_ report: FolderReport) -> FolderProblem {
            FolderProblem(message: "\(report.folderURL.path) doesn't have MAME's TI-99/4A console ROMs (ti99_4a.zip).",
                          report: report)
        }
    }

    private(set) var folderURL: URL? = nil
    private(set) var statuses: [ROMSet: SetStatus] = [:]
    private var roms: [ROM: Data] = [:]
    /// The StrangeCart firmware found in the folder, for its built-in cartridge images
    private(set) var strangeCartFirmware: (name: String, data: Data, sha1: String, version: String?)? = nil
    private(set) var romSHA1s: [ROM: String] = [:]
    private(set) var unrecognizedFiles: [String] = []
    private(set) var strangeCartFirmwareError: String? = nil

    /// StrangeCart-Doc's firmware releases, by git blob ID (as GitHub lists them): the SHA1 of
    /// `blob <size>`, a zero byte and the file. Others are used too, but Settings says so.
    private static let strangeCartFirmwareVersions = [
        "3c008165dd6297db343c3829f21bbd58d5247538": "2022-05-01A",
        "8fe5ec409bd8b4955bddb93ab929af01238cf8b5": "2022-05-01B",
        "e76fc18ddec6182d2a52b3c3095a29322bed3729": "2022-05-01C",
        "7a3961cc993d3f3b7f3e1104017ca244356cf272": "2022-05-18",
        "9532c63d193905d909d6eddd1ebb899381ebdb79": "2022-06-16",
        "54b4aa86d606324551d880579e948d33ca83a07d": "2022-08-13",
        "9f8f6fa7fe67b185973f5a8f1eab8b9a65c9a3e7": "2023-04-09",
        "13f9375074821d491df539df7b7714fd563f5fb5": "2024-12-31"]

    /// The SHA1s a set's ROMs matched, shortened, with their versions.
    func hashSummary(_ set: ROMSet) -> String {
        return set.roms.compactMap { rom in
            romSHA1s[rom].map { sha in Self.short(sha) + (rom.versionName(sha1: sha).map { " (\($0))" } ?? "") }
        }.joined(separator: ", ")
    }

    /// The same in full, a ROM a line.
    func hashDetails(_ set: ROMSet) -> String {
        return set.roms.compactMap { rom in romSHA1s[rom].map { "\(rom.fileName): \($0)" } }.joined(separator: "\n")
    }

    static func short(_ sha1: String) -> String { String(sha1.prefix(8)) }

    private init() {
        loadSavedFolder()
    }

    /// The console ROM and GROMs are loaded; the console can run.
    var hasRequiredROMs: Bool {
        ROMSet.allCases.filter(\.isRequired).allSatisfy { statuses[$0]?.isFound == true }
    }

    func isAvailable(_ set: ROMSet) -> Bool { statuses[set]?.isFound == true }

    func data(_ rom: ROM) -> Data? { roms[rom] }

    /// The saved folder couldn't be used (it was never chosen, moved, or its zips changed).
    private(set) var savedFolderProblem: FolderProblem? = nil

    private func loadSavedFolder() {
        guard let bookmark = UserDefaults.standard.data(forKey: Self.folderBookmarkKey) else { return }
        do {
            var isStale = false
            let url = try URL(resolvingBookmarkData: bookmark, options: [.withSecurityScope],
                              relativeTo: nil, bookmarkDataIsStale: &isStale)
            let report = Self.readFolder(url)
            if (isStale), let fresh = try? Self.bookmark(for: url) {
                UserDefaults.standard.set(fresh, forKey: Self.folderBookmarkKey)
            }
            apply(report)
            if (!report.hasRequiredROMs) {
                savedFolderProblem = FolderProblem(message: "The ROMs in \(url.path) can't be used.", report: report)
            }
        } catch {
            savedFolderProblem = FolderProblem(message: "The BIOS folder can't be found: \(error.localizedDescription)")
        }
    }

    /// Reads a folder's ROM sets. Nothing is kept until `use(_:)`.
    static func readFolder(_ url: URL) -> FolderReport {
        let isScoped = url.startAccessingSecurityScopedResource()
        defer {
            if (isScoped) {
                url.stopAccessingSecurityScopedResource()
            }
        }
        var report = FolderReport(folderURL: url)
        // ti99_complete.zip holds the sets as zips. A set's own zip in the folder comes first
        // (it may be newer, like a later TIPI DSR); the complete zip is used when it's missing
        // or doesn't have the ROMs.
        var complete: ZipArchive? = nil
        var completeError: String? = nil
        if let data = try? Data(contentsOf: url.appendingPathComponent(completeZipName)) {
            do {
                complete = try ZipArchive(data: data)
            } catch {
                completeError = error.localizedDescription
            }
        }
        let names = (try? FileManager.default.contentsOfDirectory(atPath: url.path)) ?? []
        for set in ROMSet.allCases where set.isLoose {
            report.statuses[set] = readLooseFiles(set, names: names, in: url, into: &report)
        }
        for set in ROMSet.allCases where !set.isLoose {
            var status = SetStatus.missingZip
            if let zipData = try? Data(contentsOf: url.appendingPathComponent(set.zipName)) {
                status = readSet(set, zipData: zipData, into: &report)
            }
            if (!status.isFound), let complete = complete, let entry = complete.entry(named: set.zipName) {
                let inner: SetStatus
                do {
                    inner = readSet(set, zipData: try complete.contents(of: entry), into: &report)
                } catch {
                    inner = .unreadableZip("\(completeZipName): \(error.localizedDescription)")
                }
                // Report the folder's own zip's problem unless the complete zip has the ROMs
                // or the folder has no zip of its own
                if (inner == .found) {
                    status = .foundInComplete
                } else if (status == .missingZip) {
                    status = inner
                }
            } else if (!status.isFound), (status == .missingZip), let error = completeError {
                status = .unreadableZip("\(completeZipName): \(error)")
            }
            report.statuses[set] = status
        }
        // Dated names (firmware-2024-12-31.bin) sort oldest first
        for name in names.filter(isStrangeCartFirmware).sorted().reversed() {
            guard let data = try? Data(contentsOf: url.appendingPathComponent(name)) else {
                report.strangeCartFirmwareError = report.strangeCartFirmwareError ?? "Unreadable: \(name)"
                continue
            }
            let sha = sha1(data)
            if (StrangeCartImage.parse(data, isBuiltIn: true).isEmpty) {
                report.strangeCartFirmwareError = report.strangeCartFirmwareError ?? "SHA1 not accepted: \(name) (\(short(sha))), and it has no StrangeCart images"
                continue
            }
            let version = strangeCartFirmwareVersions[sha1(Data("blob \(data.count)\0".utf8) + data)]
            report.strangeCartFirmware = (name, data, sha, version)
            report.strangeCartFirmwareError = version != nil ? nil
                : "SHA1 not accepted: \(short(sha)). Its images are used anyway"
            break
        }
        let accepted = Set(ROM.allCases.flatMap(\.sha1s))
        report.unrecognizedFiles = names.sorted().compactMap { name in
            guard !isStrangeCartFirmware(name), let data = looseFile(name, in: url), case let sha = sha1(data),
                  !accepted.contains(sha) else { return nil }
            return "\(name) (\(short(sha)))"
        }
        return report
    }

    private static func isStrangeCartFirmware(_ name: String) -> Bool {
        return name.lowercased().hasPrefix("firmware-") && name.lowercased().hasSuffix(".bin")
    }

    /// A `.bin`, `.epr` or `.rom` in the folder, unless it's bigger than any loose ROM (128K).
    private static func looseFile(_ name: String, in url: URL) -> Data? {
        guard [".bin", ".epr", ".rom"].contains(where: name.lowercased().hasSuffix) else { return nil }
        let fileURL = url.appendingPathComponent(name)
        guard let size = (try? fileURL.resourceValues(forKeys: [.fileSizeKey]))?.fileSize, size <= 0x20000 else { return nil }
        return try? Data(contentsOf: fileURL)
    }

    /// Reads one set's ROMs from its zip into the report. Every entry is hashed, so files are
    /// matched by contents whatever their names. Returns `.found` when all the set's ROMs are there.
    private static func readSet(_ set: ROMSet, zipData: Data, into report: inout FolderReport) -> SetStatus {
        var bySHA1: [String: Data] = [:]
        var entrySHA1s: [(name: String, sha1: String)] = []
        do {
            let archive = try ZipArchive(data: zipData)
            for entry in archive.entries where entry.uncompressedSize > 0 {
                let contents = try archive.contents(of: entry)
                let sha = sha1(contents)
                bySHA1[sha] = contents
                entrySHA1s.append(((entry.name as NSString).lastPathComponent, sha))
            }
        } catch {
            return .unreadableZip(error.localizedDescription)
        }
        var found: [ROM: Data] = [:]
        var sha1s: [ROM: String] = [:]
        var missing: [String] = []
        for rom in set.roms {
            if let sha = rom.sha1s.first(where: { bySHA1[$0] != nil }) {
                found[rom] = bySHA1[sha]
                sha1s[rom] = sha
            } else {
                missing.append(rom.fileName)
            }
        }
        guard missing.isEmpty else {
            let accepted = Set(set.roms.flatMap(\.sha1s))
            let wrong = entrySHA1s.filter { entry in
                !accepted.contains(entry.sha1) && missing.contains { $0.lowercased() == entry.name.lowercased() }
            }
            let absent = missing.filter { name in !wrong.contains { $0.name.lowercased() == name.lowercased() } }
            return .missingROMs(absent, wrong: wrong.map { "\($0.name) (\(short($0.sha1)))" })
        }
        report.roms.merge(found) { _, new in new }
        report.romSHA1s.merge(sha1s) { _, new in new }
        return .found
    }

    /// A loose set's ROMs from the folder's `.bin` files of the right size, whatever their names.
    private static func readLooseFiles(_ set: ROMSet, names: [String], in url: URL, into report: inout FolderReport) -> SetStatus {
        var found: [ROM: Data] = [:]
        var wrong: [String] = []
        for name in names {
            guard let data = looseFile(name, in: url) else { continue }
            let sha = sha1(data)
            if let rom = set.roms.first(where: { $0.sha1s.contains(sha) }) {
                found[rom] = data
                report.romSHA1s[rom] = sha
            } else if (set.roms.contains { $0.fileName.lowercased() == name.lowercased() }) {
                wrong.append("\(name) (\(short(sha)))")
            }
        }
        guard !found.isEmpty else { return wrong.isEmpty ? .missingZip : .missingROMs([], wrong: wrong) }
        report.roms.merge(found) { _, new in new }
        // The other loose sets hold alternatives, but this DSR is two EPROMs
        let missing = (set == .corcomp1984) ? set.roms.filter { found[$0] == nil }.map(\.fileName) : []
        return missing.isEmpty ? .found : .missingROMs(missing, wrong: wrong)
    }

    /// MAME's archive of all its TI-99 ROM sets, each as a zip inside it.
    static let completeZipName = "ti99_complete.zip"

    /// Keeps a folder whose console ROMs were found: remembers it and replaces the loaded ROMs.
    /// The caller loads them into the emulator (`MemoryBus.loadBIOS()`).
    func use(_ report: FolderReport) throws {
        precondition(report.hasRequiredROMs)
        UserDefaults.standard.set(try Self.bookmark(for: report.folderURL), forKey: Self.folderBookmarkKey)
        apply(report)
        savedFolderProblem = nil
    }

    private func apply(_ report: FolderReport) {
        folderURL = report.folderURL
        statuses = report.statuses
        roms = report.hasRequiredROMs ? report.roms : [:]
        strangeCartFirmware = report.strangeCartFirmware
        romSHA1s = report.romSHA1s
        unrecognizedFiles = report.unrecognizedFiles
        strangeCartFirmwareError = report.strangeCartFirmwareError
    }

    private static func bookmark(for url: URL) throws -> Data {
        return try url.bookmarkData(options: [.withSecurityScope, .securityScopeAllowOnlyReadAccess],
                                    includingResourceValuesForKeys: nil, relativeTo: nil)
    }

    private static func sha1(_ data: Data) -> String {
        return Insecure.SHA1.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }


    // MARK: Choosing the folder

    /// Asks for the BIOS folder until one with the console ROMs is chosen, then loads the ROMs
    /// into the emulator. Quits if the user gives up. `reason` explains why it's asking.
    @MainActor
    static func chooseFolderAtLaunch(reason: FolderProblem?) {
        var problem = reason
        while (true) {
            if let problem = problem {
                let alert = makeAlert(title: "TI-99/4A ROMs Needed", problem: problem)
                alert.addButton(withTitle: "Choose Folder…")
                alert.addButton(withTitle: "Quit")
                if (alert.runModal() != .alertFirstButtonReturn) {
                    NSApp.terminate(nil)
                    return
                }
            }
            guard let url = runFolderPanel() else {
                problem = FolderProblem(message: "The emulator needs MAME's TI-99/4A ROM set (ti99_4a.zip) to run.")
                continue
            }
            let report = readFolder(url)
            guard report.hasRequiredROMs else {
                problem = .missingConsoleROMs(report)
                continue
            }
            do {
                try shared.use(report)
            } catch {
                problem = FolderProblem(message: "The folder can't be remembered: \(error.localizedDescription)")
                continue
            }
            MemoryBus.shared.loadBIOS()
            TMS9900CPU.shared.resetSystem()
            return
        }
    }

    /// An alert for a folder that can't be used. The report's ROM sets go in a table in the
    /// accessory view, which also makes the alert wide enough for the path to read well.
    /// The caller adds the buttons (none gives an OK button).
    @MainActor
    static func makeAlert(title: String, problem: FolderProblem) -> NSAlert {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = problem.message
        if let report = problem.report {
            alert.accessoryView = statusTable(report)
        }
        return alert
    }

    /// One row per ROM set: a found/missing symbol, the zip's name, what it's for, and its status.
    @MainActor
    private static func statusTable(_ report: FolderReport) -> NSView {
        let font = NSFont.systemFont(ofSize: NSFont.smallSystemFontSize)
        let rows: [[NSView]] = ROMSet.allCases.map { set in
            let status = report.statuses[set]
            let found = (status?.isFound == true)
            let symbol = NSImageView(image: NSImage(systemSymbolName: found ? "checkmark.circle.fill" : "xmark.circle",
                                                    accessibilityDescription: found ? "Found" : "Not found") ?? NSImage())
            symbol.contentTintColor = found ? .systemGreen : (set.isRequired ? .systemRed : .secondaryLabelColor)
            let zip = NSTextField(labelWithString: set.zipName)
            zip.font = NSFont.boldSystemFont(ofSize: NSFont.smallSystemFontSize)
            let title = NSTextField(labelWithString: set.title)
            title.font = font
            title.textColor = .secondaryLabelColor
            let detail = NSTextField(wrappingLabelWithString: status?.description ?? "Not checked")
            detail.font = font
            detail.preferredMaxLayoutWidth = 170
            return [symbol, zip, title, detail]
        }
        let grid = NSGridView(views: rows)
        grid.columnSpacing = 8
        grid.rowSpacing = 6
        grid.rowAlignment = .firstBaseline
        grid.column(at: 0).xPlacement = .center
        grid.layoutSubtreeIfNeeded()
        grid.frame = NSRect(origin: .zero, size: grid.fittingSize)
        return grid
    }

    /// The folder panel, opened at MAME's usual ROM folder (~/.mame/roms) when there is one.
    @MainActor
    static func runFolderPanel() -> URL? {
        let panel = NSOpenPanel()
        panel.title = "Choose the TI-99/4A ROM Folder"
        // The panel is as wide as this line: keep it short. Settings > ROMs lists the files.
        panel.message = "Choose the folder with MAME's TI-99/4A ROM sets (ti99_4a.zip or ti99_complete.zip)."
        panel.prompt = "Choose"
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        if let folder = shared.folderURL {
            panel.directoryURL = folder
        } else if let home = realHomeDirectory() {
            let mameROMs = home.appendingPathComponent(".mame/roms", isDirectory: true)
            panel.directoryURL = mameROMs    // the panel falls back if it doesn't exist
        }
        return Automation.run(panel).first
    }

    /// The user's home folder, not the sandbox container's.
    private static func realHomeDirectory() -> URL? {
        guard let pw = getpwuid(getuid()), let dir = pw.pointee.pw_dir else { return nil }
        return URL(fileURLWithPath: String(cString: dir), isDirectory: true)
    }
}
