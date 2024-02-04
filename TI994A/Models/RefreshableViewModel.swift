//
//  RefreshableViewModel.swift
//  TI994A
//
//  Created by Mike Riccio on 2/3/24.
//

import Foundation


class RefreshableViewModel: ObservableObject {
    init(windowId: AppWindowId) {
        AppModel.shared.addRefreshableViewModel(windowId: windowId, model: self)
    }
    
    func refresh() {
    }
}
