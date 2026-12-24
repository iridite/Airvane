import Combine
import Foundation

@MainActor
final class LogsStore: ObservableObject {
    private(set) var revision: Int = 0

    var errorLogs: [AppErrorLogEntry] = [] {
        willSet {
            if self.errorLogs != newValue {
                self.revision &+= 1
            }
            self.publishChangeIfNeeded(current: self.errorLogs, next: newValue)
        }
    }

    var startupErrorMessage: String? {
        willSet { self.publishChangeIfNeeded(current: self.startupErrorMessage, next: newValue) }
    }

    private func publishChangeIfNeeded<Value: Equatable>(current: Value, next: Value) {
        guard current != next else { return }
        self.objectWillChange.send()
    }
}
