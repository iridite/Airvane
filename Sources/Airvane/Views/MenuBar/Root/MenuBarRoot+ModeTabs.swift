import SwiftUI

// swiftlint:disable:next type_name
private typealias T = MenuBarLayoutTokens

private struct SegmentedControlStyle {
    let isMode: Bool

    static let mode = SegmentedControlStyle(isMode: true)
    static let tab = SegmentedControlStyle(isMode: false)

    var selectionBackgroundID: String {
        self.isMode ? "mode-segmented-selection-background" : "tab-segmented-selection-background"
    }

    var indicatorWidth: CGFloat {
        self.isMode ? 0 : 16
    }

    var indicatorBottomPadding: CGFloat {
        self.isMode ? 0 : 2
    }

    var cornerRadius: CGFloat {
        self.isMode ? 10 : 0
    }

    var rowHeight: CGFloat {
        self.isMode ? 38 : 26
    }

    var stackSpacing: CGFloat {
        self.isMode ? T.space1 : 0
    }

    var contentVerticalPadding: CGFloat {
        self.isMode ? 3 : 2
    }

    func selectedFillOpacity(isDark: Bool) -> CGFloat {
        self.isMode ? (isDark ? 0.10 : 0.045) : (isDark ? 0.22 : 0.12)
    }

    func selectedBorderOpacity(isDark: Bool) -> CGFloat {
        self.isMode ? (isDark ? 0.14 : 0.08) : (isDark ? 0.20 : 0.14)
    }

    func hoverFillOpacity(isDark: Bool) -> CGFloat {
        self.isMode ? (isDark ? 0.06 : 0.035) : 0
    }

    func selectedForegroundOpacity(isDark: Bool) -> CGFloat {
        self.isMode ? (isDark ? 0.96 : 0.88) : (isDark ? 0.96 : 0.92)
    }

    func selectedIconOpacity(isDark: Bool) -> CGFloat {
        self.isMode ? (isDark ? 0.88 : 0.80) : (isDark ? 0.98 : 0.94)
    }
}

private struct ModeSegmentButton: View {
    let title: String
    let symbol: String
    let selected: Bool
    let isSwitching: Bool
    let isDark: Bool
    let selectionNamespace: Namespace.ID
    let action: () -> Void

    @State private var isHovered = false

    private let style = SegmentedControlStyle.mode

    var body: some View {
        Button(action: self.action) {
            ZStack(alignment: .bottom) {
                VStack(spacing: self.style.stackSpacing) {
                    if self.isSwitching {
                        ProgressView()
                            .controlSize(.small)
                            .tint(self.accentColor)
                    } else {
                        Image(systemName: self.symbol)
                            .font(.app(size: T.FontSize.caption, weight: .bold))
                            .foregroundStyle(self.iconColor)
                    }

                    Text(self.title)
                        .font(.app(size: T.FontSize.caption, weight: .semibold))
                        .lineLimit(1)
                        .foregroundStyle(self.labelColor)
                }
                .padding(.vertical, self.style.contentVerticalPadding)
                .frame(maxWidth: .infinity)
                .frame(height: self.style.rowHeight)
                .background(self.buttonBackground)
                .contentShape(RoundedRectangle(cornerRadius: self.style.cornerRadius, style: .continuous))
            }
        }
        .buttonStyle(.plain)
        .onHover { self.isHovered = $0 }
        .animation(.easeOut(duration: 0.12), value: self.isHovered)
    }

    @ViewBuilder
    private var buttonBackground: some View {
        let shape = RoundedRectangle(cornerRadius: self.style.cornerRadius, style: .continuous)
        if self.selected {
            shape
                .fill(self.accentColor.opacity(self.style.selectedFillOpacity(isDark: self.isDark)))
                .overlay {
                    shape.stroke(
                        self.accentColor.opacity(self.style.selectedBorderOpacity(isDark: self.isDark)),
                        lineWidth: T.stroke)
                }
                .matchedGeometryEffect(id: self.style.selectionBackgroundID, in: self.selectionNamespace)
        } else if self.isHovered {
            shape.fill(self.nativeHoverFill.opacity(self.style.hoverFillOpacity(isDark: self.isDark)))
        } else {
            Color.clear
        }
    }

    private var accentColor: Color {
        self.isDark
            ? Color(red: 0.56, green: 0.77, blue: 0.98)
            : Color(red: 0.16, green: 0.36, blue: 0.67)
    }

    private var labelColor: Color {
        if self.selected {
            return self.nativePrimaryLabel.opacity(self.style.selectedForegroundOpacity(isDark: self.isDark))
        }
        if self.isHovered {
            return self.nativePrimaryLabel.opacity(self.isDark ? 0.82 : 0.72)
        }
        return self.nativeSecondaryLabel
    }

    private var iconColor: Color {
        if self.selected {
            return self.accentColor.opacity(self.style.selectedIconOpacity(isDark: self.isDark))
        }
        if self.isHovered {
            return self.nativeSecondaryLabel.opacity(self.isDark ? 0.96 : 0.84)
        }
        return self.nativeTertiaryLabel
    }
}

private struct TabSegmentButton: View {
    let title: String
    let selected: Bool
    let isDark: Bool
    let action: () -> Void

    @State private var isHovered = false

    private let style = SegmentedControlStyle.tab

    var body: some View {
        Button(action: self.action) {
            Text(self.title)
                .font(.app(size: T.FontSize.body, weight: self.selected ? .semibold : .medium))
                .lineLimit(1)
                .minimumScaleFactor(T.minimumScale)
                .foregroundStyle(self.labelColor)
                .frame(maxWidth: .infinity)
                .frame(height: self.style.rowHeight)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { self.isHovered = $0 }
    }

    private var labelColor: Color {
        if self.selected {
            return self.nativePrimaryLabel
        }
        if self.isHovered {
            return self.nativePrimaryLabel.opacity(self.isDark ? 0.82 : 0.74)
        }
        return self.nativeSecondaryLabel
    }
}

extension MenuBarRootView {
    var modeAndTabSection: some View {
        VStack(spacing: T.space2) {
            self.modeSwitcher
            self.topTabs
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    var modeSwitcher: some View {
        HStack(spacing: T.space2) {
            self.modeSegmentButton(
                title: tr("ui.mode.rule"),
                mode: .rule,
                symbol: "shield.lefthalf.filled")
            self.modeSegmentButton(
                title: tr("ui.mode.global"),
                mode: .global,
                symbol: "globe")
            self.modeSegmentButton(
                title: tr("ui.mode.direct"),
                mode: .direct,
                symbol: "bolt.fill")
        }
        .padding(T.space1)
        .frame(width: contentWidth)
        .background(self.nativeControlSurface(cornerRadius: SegmentedControlStyle.mode.cornerRadius))
        .animation(self.reduceMotion ? nil : .snappy(duration: 0.16), value: self.appViewModel.currentMode)
    }

    func modeSegmentButton(title: String, mode: CoreMode, symbol: String) -> some View {
        ModeSegmentButton(
            title: title,
            symbol: symbol,
            selected: self.appViewModel.currentMode == mode,
            isSwitching: self.switchingMode == mode,
            isDark: self.isDarkAppearance,
            selectionNamespace: self.segmentedSelectionNamespace)
        {
            guard self.appViewModel.isModeSwitchEnabled, self.switchingMode == nil,
                  mode != self.appViewModel.currentMode else { return }

            self.switchingMode = mode
            Task { @MainActor in
                await self.appViewModel.switchMode(to: mode)
                self.switchingMode = nil
            }
        }
    }

    var topTabs: some View {
        let tabs = RootTab.allCases
        let style = SegmentedControlStyle.tab
        let segmentWidth = (self.contentWidth - T.space2 * CGFloat(tabs.count - 1)) / CGFloat(tabs.count)
        let selectedIndex = tabs.firstIndex(of: self.rootViewModel.currentTab) ?? 0
        let indicatorAccent: Color = self.isDarkAppearance
            ? Color(red: 0.50, green: 0.72, blue: 0.95)
            : Color(red: 0.20, green: 0.40, blue: 0.71)

        return HStack(spacing: T.space2) {
            ForEach(tabs, id: \.self) { tab in
                TabSegmentButton(
                    title: self.tr(tab.titleKey),
                    selected: self.rootViewModel.currentTab == tab,
                    isDark: self.isDarkAppearance)
                {
                    // Swap tab content immediately without wrapping the entire view subtree in an
                    // animated transition; only the lightweight bottom indicator pill animates.
                    self.setCurrentTabWithoutAnimation(tab)
                }
                .frame(width: segmentWidth)
            }
        }
        .frame(width: self.contentWidth)
        .overlay(alignment: .bottomLeading) {
            Capsule(style: .continuous)
                .fill(indicatorAccent)
                .frame(width: style.indicatorWidth, height: 2)
                .padding(.bottom, style.indicatorBottomPadding)
                .offset(x: (segmentWidth - style.indicatorWidth) / 2 + CGFloat(selectedIndex) * (segmentWidth + T.space2))
                .animation(self.reduceMotion ? nil : .snappy(duration: 0.16), value: selectedIndex)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }
}
