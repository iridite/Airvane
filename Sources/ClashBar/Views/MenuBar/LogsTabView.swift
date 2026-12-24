import SwiftUI

// swiftlint:disable:next type_name
private typealias T = MenuBarLayoutTokens

private struct LogFilterGroupConfiguration<Item: Hashable> {
    let symbol: String
    let allTitle: String
    let allSelected: Bool
    let selectAll: () -> Void
    let items: [Item]
    let itemTitle: (Item) -> String
    let itemSelected: (Item) -> Bool
    let toggleItem: (Item) -> Void
}

struct LogsTabView: TranslatingView {
    @EnvironmentObject var appViewModel: AppViewModel
    @EnvironmentObject var logsStore: LogsStore
    @StateObject private var viewModel = LogsViewModel()
    @FocusState private var isSearchFocused: Bool

    var body: some View {
        let logs = self.viewModel.visibleLogs
        let totalCount = self.viewModel.pausedTotalCount ?? self.logsStore.errorLogs.count

        return VStack(alignment: .leading, spacing: T.space6) {
            self.logsControlCard(filteredCount: self.viewModel.matchedCount, totalCount: totalCount)

            if logs.isEmpty {
                emptyCard(self.tr("ui.empty.logs"))
            } else {
                LazyVStack(alignment: .leading, spacing: 0) {
                    SeparatedForEach(data: logs, id: \.id, separator: nativeSeparator) { log in
                        self.logEntryRow(log)
                            .padding(.horizontal, T.space4)
                            .padding(.vertical, T.space4)
                    }
                }
            }
        }
        .onAppear { self.refreshData() }
        .onChange(of: self.logsStore.errorLogs) { _ in self.refreshData() }
        .onChange(of: self.viewModel.selectedSources) { _ in self.refreshData() }
        .onChange(of: self.viewModel.selectedLevels) { _ in self.refreshData() }
        .onChange(of: self.viewModel.searchText) { _ in self.refreshData() }
        .onChange(of: self.viewModel.isPaused) { _ in self.refreshData() }
        .onChange(of: self.appViewModel.searchFocusRequestID) { _ in
            self.isSearchFocused = true
        }
    }

    private func refreshData() {
        self.viewModel.updateVisibleLogs(
            from: self.logsStore.errorLogs,
            searchTextContent: { log in self.logSearchTextContent(for: log) },
            normalizedLevel: { level in self.normalizedLogLevel(level) },
            levelFilter: { level in self.logLevelFilter(level) })
    }

    func logsControlCard(filteredCount: Int, totalCount: Int) -> some View {
        self.tabControlCard {
            HStack(spacing: T.space6) {
                self.logsSourceFilterButtons

                Spacer(minLength: 0)

                if self.viewModel.isPaused {
                    Text(self.tr("ui.action.paused"))
                        .font(AppFont.captionSemibold)
                        .foregroundStyle(nativeWarning.opacity(T.Opacity.solid))
                        .padding(.horizontal, T.space4)
                        .padding(.vertical, T.space1)
                        .background(Capsule(style: .continuous).fill(nativeWarning.opacity(T.Opacity.tint)))
                }

                self.coreLogLevelMenu

                self.fractionSummaryBadge(current: filteredCount, total: totalCount)
            }
            self.logsSecondaryControlRow
            self.filterTextField(
                self.tr("ui.placeholder.search_logs"),
                text: self.$viewModel.searchText,
                focus: self.$isSearchFocused)
        }
    }

    var logsSecondaryControlRow: some View {
        HStack(spacing: T.space6) {
            self.logsLevelFilterButtons

            Spacer(minLength: 0)

            self.compactTopIcon(
                self.viewModel.isPaused ? "play.fill" : "pause.fill",
                label: self.tr(self.viewModel.isPaused ? "ui.action.resume_refresh" : "ui.action.pause_refresh"),
                toneOverride: self.viewModel.isPaused ? nativeWarning : nativeInfo)
            {
                self.viewModel.togglePause(currentLogs: self.logsStore.errorLogs)
            }
            .help(self.tr(self.viewModel.isPaused ? "ui.action.resume_refresh" : "ui.action.pause_refresh"))

            self.compactTopIcon(
                "doc.on.doc",
                label: self.tr("ui.action.copy_all_logs"),
                toneOverride: nativeSecondaryLabel)
            {
                self.appViewModel.copyAllLogs()
            }
            .help(self.tr("ui.action.copy_all_logs"))
            .disabled(self.logsStore.errorLogs.isEmpty)

            self.compactTopIcon(
                "trash",
                label: self.tr("ui.action.clear_all_logs"),
                role: .destructive,
                warning: true)
            {
                self.viewModel.clearPausedSnapshot()
                self.appViewModel.clearAllLogs()
                self.refreshData()
            }
            .help(self.tr("ui.action.clear_all_logs"))
            .disabled(self.logsStore.errorLogs.isEmpty)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    var logsSourceFilterButtons: some View {
        self.logFilterGroup(.init(
            symbol: "line.3.horizontal.decrease.circle",
            allTitle: self.tr("ui.log_source.all"),
            allSelected: false,
            selectAll: { self.viewModel.selectedSources = [] },
            items: AppLogSource.allCases,
            itemTitle: { self.logSourcePresentation($0).label },
            itemSelected: { self.viewModel.selectedSources.contains($0) },
            toggleItem: { self.viewModel.toggleSource($0) }))
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    var coreLogLevelMenu: some View {
        let current = ConfigLogLevel(rawValue: self.appViewModel.stringValue(for: .logLevel)) ?? .info
        return Menu {
            ForEach(ConfigLogLevel.allCases, id: \.rawValue) { level in
                Button {
                    Task { await self.appViewModel.applyEditableCoreSetting(.logLevel, to: level.rawValue) }
                } label: {
                    if current == level {
                        Label(level.rawValue, systemImage: "checkmark")
                    } else {
                        Text(level.rawValue)
                    }
                }
            }
        } label: {
            HStack(spacing: T.space2) {
                Image(systemName: "text.alignleft")
                Text(current.rawValue)
                Image(systemName: "chevron.down")
                    .font(.app(size: T.FontSize.statusBar - 2, weight: .semibold))
                    .foregroundStyle(nativeTertiaryLabel)
            }
            .font(.app(size: T.FontSize.caption, weight: .medium))
            .foregroundStyle(nativeSecondaryLabel)
            .lineLimit(1)
            .fixedSize()
            .padding(.horizontal, T.space6)
            .padding(.vertical, T.space2)
            .background(self.nativeBadgeCapsule())
            .contentShape(Capsule(style: .continuous))
        }
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .help(self.tr("ui.settings.log_level"))
    }

    var logsLevelFilterButtons: some View {
        self.logFilterGroup(.init(
            symbol: "slider.horizontal.3",
            allTitle: self.tr("ui.log_filter.all"),
            allSelected: false,
            selectAll: { self.viewModel.selectedLevels = [] },
            items: LogLevelFilter.allCases,
            itemTitle: { self.tr($0.titleKey) },
            itemSelected: { self.viewModel.selectedLevels.contains($0) },
            toggleItem: { self.viewModel.toggleLevel($0) }))
    }

    private func logFilterGroup(
        _ configuration: LogFilterGroupConfiguration<some Hashable>) -> some View
    {
        HStack(spacing: T.space2) {
            Image(systemName: configuration.symbol)
                .font(.app(size: T.FontSize.caption, weight: .semibold))
                .foregroundStyle(nativeTertiaryLabel)

            self.filterChip(
                title: configuration.allTitle,
                selected: configuration.allSelected,
                action: configuration.selectAll)

            ForEach(configuration.items, id: \.self) { item in
                self.filterChip(
                    title: configuration.itemTitle(item),
                    selected: configuration.itemSelected(item),
                    action: { configuration.toggleItem(item) })
            }
        }
    }

    func logEntryRow(_ log: AppErrorLogEntry) -> some View {
        let level = self.normalizedLogLevel(log.level)
        let sourceInfo = self.logSourcePresentation(log.source)
        let levelInfo = self.logLevelPresentation(level)
        let parsed = self.cachedParsedLogMessage(for: log)
        let tone = levelInfo.color
        let symbol = levelInfo.symbol

        return HStack(alignment: .center, spacing: T.space6) {
            Image(systemName: symbol)
                .font(.app(size: T.FontSize.caption, weight: .semibold))
                .foregroundStyle(tone)
                .frame(width: T.rowLeadingIcon, height: T.rowLeadingIcon)

            VStack(alignment: .leading, spacing: T.space2) {
                HStack(spacing: T.space2) {
                    Text(sourceInfo.label)
                        .font(.app(size: T.FontSize.caption, weight: .semibold))
                        .foregroundStyle(sourceInfo.color)

                    if let protocolTag = parsed.protocolTag {
                        self.logMetadataSeparator
                        Text(protocolTag)
                            .font(.app(size: T.FontSize.caption, weight: .semibold))
                            .foregroundStyle(parsed.protocolColor)
                    }

                    self.logMetadataSeparator
                    Text(ValueFormatter.dateTime(log.timestamp))
                        .font(.app(size: T.FontSize.caption, weight: .regular))
                        .foregroundStyle(nativeTertiaryLabel)
                        .lineLimit(1)
                }

                Text(parsed.mainText)
                    .font(.app(size: T.FontSize.caption, weight: .regular))
                    .foregroundStyle(nativePrimaryLabel)
                    .fixedSize(horizontal: false, vertical: true)

                if let detailText = parsed.detailText {
                    Text(detailText)
                        .font(.app(size: T.FontSize.caption, weight: .regular))
                        .foregroundStyle(nativeSecondaryLabel)
                        .lineLimit(2)
                        .padding(.leading, T.space6)
                        .overlay(alignment: .leading) {
                            Rectangle()
                                .fill(tone.opacity(T.Opacity.tint))
                                .frame(width: T.space1)
                        }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .contextMenu {
            Button {
                self.appViewModel.copyLogMessage(log)
            } label: {
                Label(self.tr("ui.action.copy_log_message"), systemImage: "doc.on.doc")
            }

            Button {
                self.appViewModel.copyLogEntry(log)
            } label: {
                Label(self.tr("ui.action.copy_log_entry"), systemImage: "doc.plaintext")
            }
        }
    }

    var logMetadataSeparator: some View {
        Text("•")
            .font(.app(size: T.FontSize.caption, weight: .regular))
            .foregroundStyle(nativeTertiaryLabel)
    }

    func normalizedLogLevel(_ raw: String) -> String {
        let lower = raw.trimmed.lowercased()
        if lower.contains("error") || lower.contains("err") {
            return "ERROR"
        }
        if lower.contains("warn") {
            return "WARNING"
        }
        return "INFO"
    }

    func logSourcePresentation(_ source: AppLogSource) -> (label: String, color: Color) {
        switch source {
        case .clashbar:
            (self.tr("ui.log_source.clashbar"), nativeSecondaryLabel)
        case .mihomo:
            (self.tr("ui.log_source.mihomo"), nativeAccent.opacity(T.Opacity.solid))
        }
    }

    func logLevelPresentation(_ normalizedLevel: String)
        -> (filter: LogLevelFilter, label: String, color: Color, symbol: String)
    {
        let filter = self.logLevelFilter(normalizedLevel)
        switch filter {
        case .error:
            return (
                LogLevelFilter.error,
                self.tr("ui.log_filter.error"),
                nativeCritical.opacity(T.Opacity.solid),
                "exclamationmark.octagon.fill")
        case .warning:
            return (
                LogLevelFilter.warning,
                self.tr("ui.log_filter.warning"),
                nativeWarning.opacity(T.Opacity.solid),
                "exclamationmark.triangle.fill")
        case .info:
            return (
                LogLevelFilter.info,
                self.tr("ui.log_filter.info"),
                nativeAccent.opacity(T.Opacity.solid),
                "info.circle.fill")
        }
    }

    func logLevelFilter(_ normalizedLevel: String) -> LogLevelFilter {
        switch normalizedLevel {
        case "ERROR":
            .error
        case "WARNING":
            .warning
        default:
            .info
        }
    }

    func cachedParsedLogMessage(for log: AppErrorLogEntry)
    -> (protocolTag: String?, protocolColor: Color, mainText: String, detailText: String?) {
        let cached = CachedLogMessageParser.parse(id: log.id, raw: log.message)
        let mainText = cached.mainText.isEmpty ? self.tr("ui.common.na") : cached.mainText
        let protocolColor: Color = switch cached.protocolKind {
        case .udp:
            self.nativeWarning.opacity(T.Opacity.solid)
        case .dns:
            self.nativePositive.opacity(T.Opacity.solid)
        case .http, .defaultAccent:
            self.nativeAccent.opacity(T.Opacity.solid)
        case .none:
            self.nativeSecondaryLabel
        }
        return (cached.protocolTag, protocolColor, mainText, cached.detailText)
    }

    func logSearchTextContent(for log: AppErrorLogEntry) -> String {
        let source = self.logSourcePresentation(log.source).label
        let level = self.normalizedLogLevel(log.level)
        let time = ValueFormatter.dateTime(log.timestamp)
        let message = log.message
        return "\(source) \(level) \(time) \(message)"
    }
}

private enum CachedLogRegex {
    static let msgField = try? NSRegularExpression(pattern: #"msg="([^"]+)""#, options: [])
    static let trailingBracket = try? NSRegularExpression(pattern: #"(?:\s|^)(\[[^\[\]]+\])\s*$"#, options: [])
    static let protocolTag = try? NSRegularExpression(pattern: #"(\[(?:TCP|UDP|DNS|HTTP|HTTPS)\])"#, options: [])
}

@MainActor
private enum CachedLogMessageParser {
    enum ProtocolKind {
        case none
        case udp
        case dns
        case http
        case defaultAccent
    }

    struct Entry {
        let protocolTag: String?
        let protocolKind: ProtocolKind
        let mainText: String
        let detailText: String?
    }

    private static var cache: [UUID: Entry] = [:]
    private static let cacheLimit = 512

    static func parse(id: UUID, raw: String) -> Entry {
        if let cached = self.cache[id] {
            return cached
        }

        let entry = self.compute(raw)
        if self.cache.count >= self.cacheLimit {
            self.cache.removeAll(keepingCapacity: true)
        }
        self.cache[id] = entry
        return entry
    }

    private static func compute(_ raw: String) -> Entry {
        var message = raw.trimmed
        if message.isEmpty {
            return Entry(protocolTag: nil, protocolKind: .none, mainText: "", detailText: nil)
        }

        if let extracted = self.firstRegexCapture(in: message, regex: CachedLogRegex.msgField), !extracted.isEmpty {
            message = extracted
        }

        var detailText: String?
        if let trailingBracket = self.firstRegexCapture(in: message, regex: CachedLogRegex.trailingBracket) {
            detailText = trailingBracket
            message = message.replacingOccurrences(of: trailingBracket, with: "").trimmed
        }

        var protocolTag: String?
        var protocolKind: ProtocolKind = .defaultAccent
        if let tag = self.firstRegexCapture(in: message, regex: CachedLogRegex.protocolTag) {
            protocolTag = tag
            message = message.replacingOccurrences(of: tag, with: "").trimmed

            let upper = tag.uppercased()
            if upper.contains("UDP") {
                protocolKind = .udp
            } else if upper.contains("DNS") {
                protocolKind = .dns
            } else if upper.contains("HTTP") {
                protocolKind = .http
            }
        }

        if message.isEmpty {
            message = raw.trimmed
        }
        return Entry(protocolTag: protocolTag, protocolKind: protocolKind, mainText: message, detailText: detailText)
    }

    private static func firstRegexCapture(in text: String, regex: NSRegularExpression?) -> String? {
        guard let regex else { return nil }
        let nsText = text as NSString
        let range = NSRange(location: 0, length: nsText.length)
        guard let match = regex.firstMatch(in: text, options: [], range: range), match.numberOfRanges > 1 else {
            return nil
        }
        let captureRange = match.range(at: 1)
        guard captureRange.location != NSNotFound else { return nil }
        return nsText.substring(with: captureRange)
    }
}
