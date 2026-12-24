import Foundation
import SwiftUI

@MainActor
final class LogsViewModel: ObservableObject {
    @Published var selectedSources: Set<AppLogSource> = []
    @Published var selectedLevels: Set<LogLevelFilter> = []
    @Published var searchText: String = ""
    @Published private(set) var isPaused: Bool = false
    @Published private(set) var visibleLogs: [AppErrorLogEntry] = []
    @Published private(set) var matchedCount: Int = 0

    private var pausedLogs: [AppErrorLogEntry]?
    private static let renderLimit = 120

    init() {}

    var pausedTotalCount: Int? {
        self.isPaused ? self.pausedLogs?.count : nil
    }

    func togglePause(currentLogs: [AppErrorLogEntry]) {
        if self.isPaused {
            self.isPaused = false
            self.pausedLogs = nil
        } else {
            self.isPaused = true
            self.pausedLogs = currentLogs
        }
    }

    func clearPausedSnapshot() {
        guard self.isPaused else { return }
        self.pausedLogs = []
    }

    func toggleSource(_ source: AppLogSource) {
        self.toggleSelection(source, selection: &self.selectedSources)
    }

    func toggleLevel(_ level: LogLevelFilter) {
        self.toggleSelection(level, selection: &self.selectedLevels)
    }

    func updateVisibleLogs(
        from logs: [AppErrorLogEntry],
        sourceLabel: @escaping (AppLogSource) -> String,
        normalizedLevel: @escaping (String) -> String,
        levelFilter: @escaping (String) -> LogLevelFilter)
    {
        let activeSource = self.isPaused ? (self.pausedLogs ?? []) : logs
        let trimmedKeyword = self.searchText.trimmed
        let isShowingAllSources = self.selectedSources.isEmpty
        let isShowingAllLevels = self.selectedLevels.isEmpty
        let isShowingAll = trimmedKeyword.isEmpty && isShowingAllSources && isShowingAllLevels

        let matched: [AppErrorLogEntry]
        if isShowingAll {
            matched = activeSource
        } else {
            let cachedSourceLabels = trimmedKeyword.isEmpty
                ? [:]
                : Dictionary(uniqueKeysWithValues: AppLogSource.allCases.map { ($0, sourceLabel($0)) })
            matched = activeSource.filter { log in
                guard isShowingAllSources || self.selectedSources.contains(log.source) else { return false }
                let level = (!isShowingAllLevels || !trimmedKeyword.isEmpty) ? normalizedLevel(log.level) : ""
                guard isShowingAllLevels || self.selectedLevels.contains(levelFilter(level)) else { return false }
                guard !trimmedKeyword.isEmpty else { return true }
                if log.message.localizedStandardContains(trimmedKeyword) {
                    return true
                }
                if level.localizedStandardContains(trimmedKeyword) {
                    return true
                }
                if let label = cachedSourceLabels[log.source], label.localizedStandardContains(trimmedKeyword) {
                    return true
                }
                return ValueFormatter.dateTime(log.timestamp).localizedStandardContains(trimmedKeyword)
            }
        }

        let nextLogs = Array(matched.prefix(Self.renderLimit))
        if self.matchedCount != matched.count {
            self.matchedCount = matched.count
        }
        guard nextLogs != self.visibleLogs else { return }
        self.visibleLogs = nextLogs
    }

    private func toggleSelection<Value: Hashable>(
        _ value: Value,
        selection: inout Set<Value>)
    {
        if selection.contains(value) {
            selection.remove(value)
        } else {
            selection.insert(value)
        }
    }
}
