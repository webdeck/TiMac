//
//  BreakpointsViewModel.swift
//  TI994A
//

import Foundation


@MainActor
@Observable
final class BreakpointsViewModel: RefreshableViewModel {
    var breakpoints: [Breakpoint] {
        didSet { push() }
    }
    var checks: Set<BreakpointCheck> {
        didSet { push() }
    }
    private(set) var hitCounts: [BreakpointTarget: Int] = [:]
    private(set) var lastHit: BreakpointHit?

    init() {
        let model = Breakpoints.shared
        breakpoints = TMS9900CPU.shared.synchronized { model.breakpoints }
        checks = TMS9900CPU.shared.synchronized { model.checks }
    }

    func refresh() {
        let (counts, hit) = TMS9900CPU.shared.synchronized {
            (Breakpoints.shared.hitCounts, Breakpoints.shared.lastHit)
        }
        update(\.hitCounts, to: counts)
        update(\.lastHit, to: hit)
    }

    func hits(_ target: BreakpointTarget) -> Int {
        return hitCounts[target] ?? 0
    }

    func add() {
        // A new one starts at the stopped PC, the likeliest address wanted,
        // and off so it can't trip before it is fully defined
        let pc = TMS9900CPU.shared.synchronized { TMS9900CPU.shared.instrPC }
        breakpoints.append(Breakpoint(kind: .pc, address: pc, isEnabled: false))
    }

    func remove(_ ids: Set<UUID>) {
        breakpoints.removeAll { ids.contains($0.id) }
    }

    private func push() {
        let breakpoints = breakpoints
        let checks = checks
        TMS9900CPU.shared.synchronized {
            Breakpoints.shared.set(breakpoints: breakpoints, checks: checks)
        }
        SettingsModel.setBreakpoints(BreakpointSettings(breakpoints: breakpoints,
                                                        checks: checks.sorted { $0.rawValue < $1.rawValue }))
    }
}
