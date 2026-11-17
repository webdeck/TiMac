//
//  RefreshableViewModel.swift
//  TI994A
//
//  Created by Mike Riccio on 2/3/24.
//

import Foundation

/// A view model that pulls fresh state from the emulator each time AppModel's
/// display link ticks. Conforming types live on the main actor, and `refresh()`
/// must be cheap and synchronous: it is called directly from the display link
/// callback, so anything slow here delays the next frame.
@MainActor
protocol RefreshableViewModel: AnyObject {
    func refresh()
}

extension RefreshableViewModel {
    /// Assigns `newValue` only when it differs from the current value.
    ///
    /// `@Observable` reports a change on every assignment, even when the value is
    /// identical, and SwiftUI re-evaluates every view that read the property. Gating
    /// assignments on inequality is what keeps unchanged windows from re-rendering.
    func update<Value: Equatable>(_ keyPath: ReferenceWritableKeyPath<Self, Value>, to newValue: Value) {
        if self[keyPath: keyPath] != newValue {
            self[keyPath: keyPath] = newValue
        }
    }
}
