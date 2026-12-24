import CoreGraphics
import Foundation
import SwiftUI

enum PanelFixedSection: String, Codable, Sendable {
    case header
    case modeAndTab
    case footer
}

struct PanelLayoutMemory: Codable, Equatable, Sendable {
    static let currentSchemaVersion = 1
    static let maximumSaneHeight: CGFloat = 4096

    var schemaVersion: Int = PanelLayoutMemory.currentSchemaVersion
    var header: CGFloat = 0
    var modeAndTab: CGFloat = 0
    var footer: CGFloat = 0
    var tabContentHeight: [String: CGFloat] = [:]
    var tabPanelHeight: [String: CGFloat] = [:]

    func contentHeight(for tab: RootTab) -> CGFloat {
        self.tabContentHeight[tab.rawValue] ?? 0
    }

    func panelHeight(for tab: RootTab) -> CGFloat {
        self.tabPanelHeight[tab.rawValue] ?? 0
    }

    func sanitized() -> PanelLayoutMemory {
        guard self.schemaVersion == Self.currentSchemaVersion else { return PanelLayoutMemory() }
        var copy = self
        copy.header = Self.saneHeight(self.header)
        copy.modeAndTab = Self.saneHeight(self.modeAndTab)
        copy.footer = Self.saneHeight(self.footer)
        copy.tabContentHeight = Self.saneTabHeights(self.tabContentHeight) { $0.usesDynamicHeight }
        copy.tabPanelHeight = Self.saneTabHeights(self.tabPanelHeight) { _ in true }
        return copy
    }

    static func isSaneHeight(_ value: CGFloat) -> Bool {
        value.isFinite && value >= 1 && value <= self.maximumSaneHeight
    }

    private static func saneHeight(_ value: CGFloat) -> CGFloat {
        self.isSaneHeight(value) ? value : 0
    }

    private static func saneTabHeights(
        _ heights: [String: CGFloat],
        accepts: (RootTab) -> Bool) -> [String: CGFloat]
    {
        var result: [String: CGFloat] = [:]
        for (key, value) in heights {
            guard let tab = RootTab(rawValue: key), accepts(tab), Self.isSaneHeight(value) else { continue }
            result[key] = value
        }
        return result
    }
}

@MainActor
final class PopoverLayoutModel: ObservableObject {
    @Published private(set) var maxPanelHeight: CGFloat
    @Published private(set) var resolvedPanelHeight: CGFloat

    let minPanelHeight: CGFloat
    private(set) var memory: PanelLayoutMemory
    private var requestedPanelHeight: CGFloat
    private static let layoutMemoryKey = "clashbar.panel.layout.v1"

    init(
        initialTab: RootTab = .proxy,
        maxPanelHeight: CGFloat = 640,
        preferredPanelHeight: CGFloat? = nil,
        minPanelHeight: CGFloat = 280)
    {
        self.minPanelHeight = minPanelHeight
        self.maxPanelHeight = max(1, maxPanelHeight.rounded(.down))
        self.memory = Self.loadMemory()
        let remembered = self.memory.panelHeight(for: initialTab)
        self.requestedPanelHeight = max(1, preferredPanelHeight ?? (remembered > 0 ? remembered : 540))
        self.resolvedPanelHeight = 1
        self.recalculateResolvedPanelHeight()
    }

    func requestPanelHeight(_ height: CGFloat) {
        let normalized = max(1, height)
        guard abs(self.requestedPanelHeight - normalized) > 0.5 else { return }

        self.requestedPanelHeight = normalized
        self.recalculateResolvedPanelHeight()
    }

    func updateMaximumPanelHeight(_ height: CGFloat) {
        let normalized = max(1, height.rounded(.down))
        guard abs(self.maxPanelHeight - normalized) > 0.5 else { return }

        self.maxPanelHeight = normalized
        self.recalculateResolvedPanelHeight()
    }

    func rememberedContentHeight(for tab: RootTab) -> CGFloat {
        self.memory.contentHeight(for: tab)
    }

    func recordFixedSection(_ kind: PanelFixedSection, height: CGFloat) {
        guard height.isFinite, height >= 0, height <= PanelLayoutMemory.maximumSaneHeight else { return }
        switch kind {
        case .header: self.memory.header = height
        case .modeAndTab: self.memory.modeAndTab = height
        case .footer: self.memory.footer = height
        }
    }

    func recordTabContentHeight(_ height: CGFloat, for tab: RootTab) {
        guard tab.usesDynamicHeight, PanelLayoutMemory.isSaneHeight(height) else { return }
        self.memory.tabContentHeight[tab.rawValue] = height
    }

    func recordResolvedPanelHeight(for tab: RootTab) {
        self.memory.tabPanelHeight[tab.rawValue] = self.resolvedPanelHeight
    }

    func seedPanelHeight(for tab: RootTab) {
        let remembered = self.memory.panelHeight(for: tab)
        if remembered > 0 {
            self.requestPanelHeight(remembered)
        }
        self.recordResolvedPanelHeight(for: tab)
    }

    func flushMemory() {
        guard let data = try? JSONEncoder().encode(self.memory) else { return }
        UserDefaults.standard.set(data, forKey: Self.layoutMemoryKey)
    }

    private static func loadMemory() -> PanelLayoutMemory {
        guard let data = UserDefaults.standard.data(forKey: Self.layoutMemoryKey),
              let decoded = try? JSONDecoder().decode(PanelLayoutMemory.self, from: data)
        else { return PanelLayoutMemory() }
        return decoded.sanitized()
    }

    private func recalculateResolvedPanelHeight() {
        let minimum = min(self.minPanelHeight, self.maxPanelHeight)
        let resolved = min(self.maxPanelHeight, max(minimum, self.requestedPanelHeight.rounded(.up)))
        guard abs(self.resolvedPanelHeight - resolved) > 0.5 else { return }

        self.resolvedPanelHeight = resolved
    }
}
