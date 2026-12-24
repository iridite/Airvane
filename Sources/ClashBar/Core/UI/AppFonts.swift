import AppKit
import SwiftUI

private typealias FS = MenuBarLayoutTokens.FontSize

enum AppFont {
    static let caption = Font(NSFont.monospacedSystemFont(ofSize: FS.caption, weight: .regular))
    static let captionMedium = Font(NSFont.monospacedSystemFont(ofSize: FS.caption, weight: .medium))
    static let captionSemibold = Font(NSFont.monospacedSystemFont(ofSize: FS.caption, weight: .semibold))
    static let captionBold = Font(NSFont.monospacedSystemFont(ofSize: FS.caption, weight: .bold))
    static let subheadline = Font(NSFont.monospacedSystemFont(ofSize: FS.subheadline, weight: .regular))
    static let subheadlineSemibold = Font(NSFont.monospacedSystemFont(ofSize: FS.subheadline, weight: .semibold))
    static let calloutMedium = Font(NSFont.monospacedSystemFont(ofSize: FS.callout, weight: .medium))
    static let body = Font(NSFont.monospacedSystemFont(ofSize: FS.body, weight: .regular))
    static let bodyMedium = Font(NSFont.monospacedSystemFont(ofSize: FS.body, weight: .medium))
    static let bodySemibold = Font(NSFont.monospacedSystemFont(ofSize: FS.body, weight: .semibold))
    static let bodyBold = Font(NSFont.monospacedSystemFont(ofSize: FS.body, weight: .bold))
    static let title3Semibold = Font(NSFont.monospacedSystemFont(ofSize: FS.title3, weight: .semibold))
    static let delayMetric = Font.system(size: FS.caption, weight: .medium, design: .monospaced)
}

extension Font {
    static func app(size: CGFloat, weight: Font.Weight = .regular) -> Font {
        switch (size, weight) {
        case (FS.caption, .regular):
            return AppFont.caption
        case (FS.caption, .medium):
            return AppFont.captionMedium
        case (FS.caption, .semibold):
            return AppFont.captionSemibold
        case (FS.caption, .bold):
            return AppFont.captionBold
        case (FS.subheadline, .regular):
            return AppFont.subheadline
        case (FS.subheadline, .semibold):
            return AppFont.subheadlineSemibold
        case (FS.callout, .medium):
            return AppFont.calloutMedium
        case (FS.body, .regular):
            return AppFont.body
        case (FS.body, .medium):
            return AppFont.bodyMedium
        case (FS.body, .semibold):
            return AppFont.bodySemibold
        case (FS.body, .bold):
            return AppFont.bodyBold
        case (FS.title3, .semibold):
            return AppFont.title3Semibold
        default:
            return Font(NSFont.monospacedSystemFont(ofSize: size, weight: weight.nsFontWeight))
        }
    }
}

extension Font.Weight {
    fileprivate var nsFontWeight: NSFont.Weight {
        switch self {
        case .ultraLight:
            .ultraLight
        case .thin:
            .thin
        case .light:
            .light
        case .regular:
            .regular
        case .medium:
            .medium
        case .semibold:
            .semibold
        case .bold:
            .bold
        case .heavy:
            .heavy
        case .black:
            .black
        default:
            .regular
        }
    }
}
