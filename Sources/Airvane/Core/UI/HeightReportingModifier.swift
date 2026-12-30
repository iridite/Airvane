import SwiftUI

struct HeightReportingModifier: ViewModifier {
    let onChange: (CGFloat) -> Void

    func body(content: Content) -> some View {
        if #available(macOS 15.0, *) {
            content.onGeometryChange(for: CGFloat.self, of: { $0.size.height }, action: self.onChange)
        } else {
            content.background {
                GeometryReader { geometry in
                    Color.clear
                        .task(id: geometry.size.height) {
                            self.onChange(geometry.size.height)
                        }
                }
            }
        }
    }
}

extension View {
    func reportHeight(_ onChange: @escaping (CGFloat) -> Void) -> some View {
        modifier(HeightReportingModifier(onChange: onChange))
    }
}
