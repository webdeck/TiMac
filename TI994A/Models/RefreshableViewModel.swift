//
//  RefreshableViewModel.swift
//  TI994A
//
//  Created by Mike Riccio on 2/3/24.
//

import Foundation
import Observation // Import Observation framework

class RefreshableViewModel: Equatable {
    let uuid = UUID()
    
    static func == (lhs: RefreshableViewModel, rhs: RefreshableViewModel) -> Bool {
        return (lhs.uuid == rhs.uuid)
    }
    
    init(windowId: AppWindowId) {
        AppModel.shared.addRefreshableViewModel(windowId: windowId, model: self)
    }
    
    // Make refresh async
    func refresh() async {
        // Default implementation does nothing, subclasses will override
    }
}
