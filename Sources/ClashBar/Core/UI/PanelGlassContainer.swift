import AppKit

/// Hosts a floating panel's content inside AppKit's native Liquid Glass (`NSGlassEffectView`)
/// on macOS 26+, falling back transparently to the child controller on macOS 13–15.
///
/// The glass view renders its own soft shadow, so callers disable `panel.hasShadow` when
/// `effectiveShadowMargin > 0` and extend the window frame by `effectiveShadowMargin` on each
/// side so the shadow is never clipped into hard corners.
@MainActor
final class PanelGlassContainerController: NSViewController {
    static let shadowMargin: CGFloat = 20

    static var effectiveShadowMargin: CGFloat {
        if #available(macOS 26.0, *) {
            return self.shadowMargin
        }
        return 0
    }

    private let child: NSViewController
    private let cornerRadius: CGFloat

    private init(child: NSViewController, cornerRadius: CGFloat) {
        self.child = child
        self.cornerRadius = cornerRadius
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    static func wrapping(_ child: NSViewController, cornerRadius: CGFloat) -> NSViewController {
        if #available(macOS 26.0, *) {
            return PanelGlassContainerController(child: child, cornerRadius: cornerRadius)
        }
        return child
    }

    override func loadView() {
        guard #available(macOS 26.0, *) else {
            self.view = NSView()
            return
        }

        let glass = NSGlassEffectView()
        glass.cornerRadius = self.cornerRadius
        glass.style = .regular
        self.addChild(self.child)
        self.child.view.autoresizingMask = [.width, .height]
        glass.contentView = self.child.view

        let side = Self.shadowMargin * 2 + 100
        let container = NSView(frame: NSRect(x: 0, y: 0, width: side, height: side))
        glass.frame = container.bounds.insetBy(dx: Self.shadowMargin, dy: Self.shadowMargin)
        glass.autoresizingMask = [.width, .height]
        container.addSubview(glass)
        self.view = container
    }
}
