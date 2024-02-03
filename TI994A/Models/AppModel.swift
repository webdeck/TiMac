//
//  AppModel.swift
//  TI994A
//
//  Created by Mike Riccio on 2/2/24.
//

import SwiftUI

@Observable
class AppModel {
    let windowIdEmulatorr: String =         "emulator"
    let windowIdCPUExplorer: String =       "cpuExplorer"
    let windowIdVDPExplorer: String =       "vdpExplorer"
    let windowIdMemoryExplorer: String =    "memoryExplorer"
    let windowIdGROMExplorer: String =      "gromExplorer"

    var isShowingCPUExplorer: Bool = false
    var isShowingVDPExplorer: Bool = false
    var isShowingMemoryExplorer: Bool = false
    var isShowingGROMExplorer: Bool = false
}
