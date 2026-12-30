import Combine
import Foundation

@MainActor
final class TrafficStore: ObservableObject {
    let trafficDidChange = PassthroughSubject<TrafficSnapshot, Never>()

    private var suppressIndividualNotifications = false

    var traffic: TrafficSnapshot = .init(up: 0, down: 0) {
        willSet {
            guard self.traffic != newValue else { return }
            if !self.suppressIndividualNotifications {
                self.objectWillChange.send()
            }
            self.trafficDidChange.send(newValue)
        }
    }

    var memory: MemorySnapshot = .init(inuse: 0) {
        willSet { self.publishChangeIfNeeded(current: self.memory, next: newValue) }
    }

    var displayUpTotal: Int64 = 0 {
        willSet { self.publishChangeIfNeeded(current: self.displayUpTotal, next: newValue) }
    }

    var displayDownTotal: Int64 = 0 {
        willSet { self.publishChangeIfNeeded(current: self.displayDownTotal, next: newValue) }
    }

    var trafficHistoryUp: [Int64] = [] {
        willSet { self.publishChangeIfNeeded(current: self.trafficHistoryUp, next: newValue) }
    }

    var trafficHistoryDown: [Int64] = [] {
        willSet { self.publishChangeIfNeeded(current: self.trafficHistoryDown, next: newValue) }
    }

    /// Coalesces a full 500ms traffic tick (rate + history + totals) into a single objectWillChange
    /// notification instead of firing up to 5 separate SwiftUI invalidations per tick.
    func applyBatch(_ updates: () -> Void) {
        self.objectWillChange.send()
        self.suppressIndividualNotifications = true
        defer { self.suppressIndividualNotifications = false }
        updates()
    }

    private func publishChangeIfNeeded<Value: Equatable>(current: Value, next: Value) {
        guard current != next else { return }
        guard !self.suppressIndividualNotifications else { return }
        self.objectWillChange.send()
    }
}
