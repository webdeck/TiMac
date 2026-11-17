//
//  ModulePickerView.swift
//  TI994A
//
//  Created by Mike Riccio on 2/17/24.
//

import SwiftUI
import Observation // Import Observation framework
import UniformTypeIdentifiers

struct ModulePickerView: View {
    // Changed @ObservedObject to @State for @Observable ViewModel
    @State private var model = ModulePickerModel.shared
    
    var body: some View {
        ZStack {
            HostingWindowFinder { window in
                if let window = window {
                    AppModel.shared.registerWindow(.modulePicker, window.windowNumber)
                }
            }

            VStack(alignment: .leading) {
                HStack {
                    Text("Current loaded module: ").bold()
                    if (model.loadedModuleName == nil) {
                        Text("None").italic()
                    } else {
                        Text(model.loadedModuleName!)
                    }
                }
                .font(.title2)
                
                Spacer().frame(height: 20)

                HStack {
                    Text("Choose a new module to load:")
                        .font(.title)
                    Spacer()
                    ModuleFileButton(model: model)
                }
                
                // Pass with @Bindable for child views that need two-way binding or direct observation
                ModuleListView(model: model, moduleFolder: model.modules)
            }
            .padding(20.0)
        }
    }
}


struct ModuleListView: View {
    // Changed to @Bindable for an Observable object passed from a parent view
    @Bindable var model: ModulePickerModel
    var moduleFolder: ModuleListItem
    
    var body: some View {
        VStack(alignment: .leading) {            
            NavigationStack {
                List(moduleFolder.children) { child in
                    if (child.isFolder) {
                        NavigationLink {
                            // Pass @Bindable model to nested views
                            ModuleListView(model: model, moduleFolder: child)
                        } label: {
                            ModuleFolderRow(item: child)
                        }
                    }
                    else {
                        // Pass @Bindable model to nested views
                        ModuleRow(model: model, item: child)
                    }
                }
            }
        }
    }
}


struct ModuleFolderRow: View {
    var item: ModuleListItem
    
    var body: some View {
        HStack {
            Image(systemName: "folder")
            Text(item.displayName)
            Spacer()
        }
    }
}


struct ModuleRow: View {
    @Bindable var model: ModulePickerModel
    var item: ModuleListItem
    @State private var showingAlert = false

    var body: some View {
        Button {
            showingAlert = true
        } label: {
            HStack {
                Image(systemName: "note.text")
                Text(item.displayName)
                Spacer()
            }
            .contentShape(Rectangle()) // Makes the entire row (including Spacer) tappable
        }
        .buttonStyle(.plain) // Prevents List/container styles from blocking clicks
        .alert("Load module \(item.displayName)?", isPresented: $showingAlert) {
            Button("OK", role: .destructive) {
                AppModel.shared.closeWindow(.modulePicker)
                model.loadModule(module: item as? Module)
            }
            Button("Cancel", role: .cancel) { }
        } message: {
            Text("This will reset the console")
        }
    }
}


/// Loads an .rpk cartridge file with the standard file picker, as an alternative to the bundled modules.
struct ModuleFileButton: View {
    var model: ModulePickerModel
    @State private var showingImporter = false
    @State private var showingError = false
    @State private var errorMessage = ""
    @State private var showingConfirmation = false
    @State private var pendingModule: Module? = nil
    @State private var pendingURL: URL? = nil
    
    // Look up the extension without a conformance requirement. That returns the exact type macOS
    // assigns to .rpk files (a dynamic type conforming only to public.data, unless an app declares one).
    // Requiring .zip conformance builds a different dynamic type, which grays out every .rpk file.
    private static let rpkType = UTType(filenameExtension: "rpk") ?? .data

    var body: some View {
        Button("Open .rpk File…") {
            showingImporter = true
        }
        .help("Load a cartridge from an .rpk file. This will reset the console.")
        .fileImporter(isPresented: $showingImporter, allowedContentTypes: [Self.rpkType]) { result in
            switch result {
            case .success(let url):
                do {
                    // Read first, so the confirmation shows the cartridge's name and bad files fail here
                    pendingModule = try model.readModuleFile(url: url)
                    pendingURL = url
                    showingConfirmation = true
                } catch {
                    errorMessage = "\(url.lastPathComponent): \(error.localizedDescription)"
                    showingError = true
                }
            case .failure(let error):
                errorMessage = error.localizedDescription
                showingError = true
            }
        }
        .alert("Load module \(pendingModule?.displayName ?? "")?", isPresented: $showingConfirmation) {
            Button("OK", role: .destructive) {
                if let module = pendingModule, let url = pendingURL {
                    AppModel.shared.closeWindow(.modulePicker)
                    model.insertModuleFile(module, url: url)
                }
                pendingModule = nil
                pendingURL = nil
            }
            Button("Cancel", role: .cancel) {
                pendingModule = nil
                pendingURL = nil
            }
        } message: {
            Text("This will reset the console")
        }
        .alert("Unable to load module", isPresented: $showingError) {
            Button("OK", role: .cancel) { }
        } message: {
            Text(errorMessage)
        }
    }
}


#Preview {
    ModulePickerView()
}
