//
//  RefreshableViewModel.swift
//  TI994A
//
//  Created by Mike Riccio on 2/3/24.
//

import Foundation


class RefreshableViewModel: ObservableObject, Equatable {
    let uuid = UUID()
    
    static func == (lhs: RefreshableViewModel, rhs: RefreshableViewModel) -> Bool {
        return (lhs.uuid == rhs.uuid)
    }
    
    init(windowId: AppWindowId) {
        AppModel.shared.addRefreshableViewModel(windowId: windowId, model: self)
    }
    
    func refresh() {
    }
}
