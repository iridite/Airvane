import SwiftUI

extension MenuBarRootView {
    private var effectiveHeaderHeight: CGFloat {
        self.topHeaderHeight > 0 ? self.topHeaderHeight : self.popoverLayoutModel.memory.header
    }

    private var effectiveModeAndTabHeight: CGFloat {
        self.modeAndTabSectionHeight > 0 ? self.modeAndTabSectionHeight : self.popoverLayoutModel.memory.modeAndTab
    }

    private var effectiveFooterHeight: CGFloat {
        self.footerBarHeight > 0 ? self.footerBarHeight : self.popoverLayoutModel.memory.footer
    }

    private var effectiveTabContentHeight: CGFloat {
        if self.currentTabContentHeight > 0 {
            return self.currentTabContentHeight
        }
        return self.popoverLayoutModel.rememberedContentHeight(for: self.rootViewModel.currentTab)
    }

    private var hasMeasuredFixedSections: Bool {
        self.effectiveHeaderHeight > 0 && self.effectiveModeAndTabHeight > 0 && self.effectiveFooterHeight > 0
    }

    private var hasResolvedCurrentTabLayout: Bool {
        self.hasMeasuredFixedSections && self.effectiveTabContentHeight > 0
    }

    private var fixedSectionHeight: CGFloat {
        self.effectiveHeaderHeight + self.effectiveModeAndTabHeight + self.effectiveFooterHeight
    }

    private var availableTabScrollAreaHeight: CGFloat {
        max(0, self.popoverLayoutModel.maxPanelHeight - self.fixedSectionHeight)
    }

    var tabScrollAreaHeight: CGFloat {
        max(0, self.resolvedPanelHeight - self.fixedSectionHeight)
    }

    var resolvedPanelHeight: CGFloat {
        let minimum = min(self.popoverLayoutModel.minPanelHeight, self.popoverLayoutModel.maxPanelHeight)
        guard self.hasResolvedCurrentTabLayout else {
            return min(
                self.popoverLayoutModel.maxPanelHeight,
                max(minimum, self.popoverLayoutModel.resolvedPanelHeight.rounded(.up)))
        }
        let contentHeight = min(max(1, self.effectiveTabContentHeight), self.availableTabScrollAreaHeight)
        let rawTotal = self.fixedSectionHeight + contentHeight
        return min(self.popoverLayoutModel.maxPanelHeight, max(minimum, rawTotal.rounded(.up)))
    }

    enum SectionHeightTarget {
        case header
        case modeAndTab
        case footer
    }

    func updateSectionHeight(_ measured: CGFloat, target: SectionHeightTarget) {
        let normalized = max(0, measured)

        switch target {
        case .header:
            if abs(self.topHeaderHeight - normalized) > 0.5 {
                self.topHeaderHeight = normalized
            }
            self.popoverLayoutModel.recordFixedSection(.header, height: normalized)
        case .modeAndTab:
            if abs(self.modeAndTabSectionHeight - normalized) > 0.5 {
                self.modeAndTabSectionHeight = normalized
            }
            self.popoverLayoutModel.recordFixedSection(.modeAndTab, height: normalized)
        case .footer:
            if abs(self.footerBarHeight - normalized) > 0.5 {
                self.footerBarHeight = normalized
            }
            self.popoverLayoutModel.recordFixedSection(.footer, height: normalized)
        }
    }

    func updateCurrentTabContentHeight(_ measured: CGFloat, for tab: RootTab) {
        guard tab == self.rootViewModel.currentTab else { return }

        let normalized = max(1, measured)
        self.popoverLayoutModel.recordTabContentHeight(normalized, for: tab)
        guard abs(self.currentTabContentHeight - normalized) > 0.5 else { return }

        self.currentTabContentHeight = normalized
    }

    func publishPreferredPanelHeight() {
        guard self.hasResolvedCurrentTabLayout else { return }
        self.popoverLayoutModel.requestPanelHeight(max(1, self.resolvedPanelHeight.rounded(.up)))
        self.popoverLayoutModel.recordResolvedPanelHeight(for: self.rootViewModel.currentTab)
    }
}
