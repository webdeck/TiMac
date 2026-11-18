//
//  DiskCommands.swift
//  TI994A
//
//  The Disks menu: the HFDC's floppy and hard disk drives.
//

import SwiftUI

struct DiskCommands: Commands {
    private let disks = DiskDrivesModel.shared
    @AppStorage(SettingsModel.hfdcEnabled) private var hfdcEnabled = true

    var body: some Commands {
        CommandMenu("Disks") {
            Group {
                ForEach(0..<MyarcHFDC.floppyCount, id: \.self) { index in
                    Menu("DSK\(index + 1)") {
                        Text(disks.floppyNames[index] ?? "No disk")
                        Divider()
                        Button("Insert Disk…") {
                            disks.chooseFloppy(index)
                        }
                        Button("Eject") {
                            disks.ejectFloppy(index)
                        }
                        .disabled(disks.floppyNames[index] == nil)
                    }
                }

                Divider()

                ForEach(0..<MyarcHFDC.hardDiskCount, id: \.self) { index in
                    Menu("WDS\(index + 1)") {
                        Text(disks.hardDiskNames[index] ?? "No hard disk")
                        Divider()
                        Button("Insert Hard Disk…") {
                            disks.chooseHardDisk(index)
                        }
                        Button("Eject") {
                            disks.ejectHardDisk(index)
                        }
                        .disabled(disks.hardDiskNames[index] == nil)
                    }
                }

                Divider()

                Button("New Floppy Image…") {
                    disks.newFloppyImage()
                }

                Button("New Hard Disk Image…") {
                    disks.newHardDiskImage()
                }
            }
            .disabled(!hfdcEnabled)
        }
    }
}
