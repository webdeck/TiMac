//
//  ModulePickerView.swift
//  TI994A
//
//  Created by Mike Riccio on 2/17/24.
//

import SwiftUI
import Observation // Import Observation framework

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

                Text("Choose a new module to load:")
                    .font(.title)
                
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
    @State private var showingAlert = false
    
    var body: some View {
        HStack {
            Image(systemName: "folder")
            Text(item.displayName)
            Spacer()
        }
    }
}


struct ModuleRow: View {
    // Changed to @Bindable for an Observable object passed from a parent view
    @Bindable var model: ModulePickerModel
    var item: ModuleListItem
    @State private var showingAlert = false
    @Environment(\.dismissWindow) private var dismissWindow

    var body: some View {
        Button {
            showingAlert = true
        } label: {
            HStack {
                Image(systemName: "note.text")
                Text(item.displayName)
                Spacer()
            }
        }
        .alert(isPresented:$showingAlert) {
            Alert(
                title: Text("Load module \(item.displayName)?"),
                message: Text("This will reset the console"),
                primaryButton: .destructive(Text("OK")) {
                    DispatchQueue.main.async {
                        dismissWindow(id: AppWindowId.modulePicker.rawValue)
                        self.model.loadModule(module: self.item as? Module)
                    }
                },
                secondaryButton: .cancel(Text("Cancel"))
            )
        }
    }
}


#Preview {
    ModulePickerView()
}
