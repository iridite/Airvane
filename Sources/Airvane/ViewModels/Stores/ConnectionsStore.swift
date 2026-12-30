import Foundation

@MainActor
final class ConnectionsStore: ObservableObject {
    @Published var connections: [ConnectionSummary] = []
    @Published var connectionsCount: Int = 0
    @Published private(set) var revision: Int = 0

    func applySnapshot(totalCount: Int, connections next: [ConnectionSummary]) {
        var didChange = false
        if self.connectionsCount != totalCount {
            self.connectionsCount = totalCount
            didChange = true
        }
        if self.connections != next {
            self.connections = next
            didChange = true
        }
        if didChange {
            self.revision &+= 1
        }
    }

    func reset() {
        var didChange = false
        if self.connectionsCount != 0 {
            self.connectionsCount = 0
            didChange = true
        }
        if !self.connections.isEmpty {
            self.connections.removeAll(keepingCapacity: false)
            didChange = true
        }
        if didChange {
            self.revision &+= 1
        }
    }
}
