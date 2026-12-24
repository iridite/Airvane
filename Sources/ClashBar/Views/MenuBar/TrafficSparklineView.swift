import SwiftUI

// swiftlint:disable:next type_name
private typealias T = MenuBarLayoutTokens

struct TrafficSparklineView: View {
    let upValues: [Int64]
    let downValues: [Int64]

    var body: some View {
        let separatorColor = self.nativeSeparator.opacity(0.55)
        let accentColor = self.nativeAccent
        let positiveColor = self.nativePositive
        let up = self.upValues
        let down = self.downValues

        Canvas { context, size in
            guard size.width > 0, size.height > 0 else { return }

            let maxY = max(1.0, Double(max(down.max() ?? 0, up.max() ?? 0)))
            let axisY = floor(size.height * 0.5)
            let upperSpan = max(1, axisY - 2)
            let lowerSpan = max(1, size.height - axisY - 2)
            let maxPoints = 60

            let upContext = SparklinePathContext(
                width: size.width,
                axisY: axisY,
                span: upperSpan,
                maxY: maxY,
                direction: .up,
                maxPoints: maxPoints)
            let downContext = SparklinePathContext(
                width: size.width,
                axisY: axisY,
                span: lowerSpan,
                maxY: maxY,
                direction: .down,
                maxPoints: maxPoints)

            context.stroke(
                Self.axisPath(width: size.width, axisY: axisY),
                with: .color(separatorColor),
                style: StrokeStyle(lineWidth: T.stroke, lineCap: .round))

            if !up.isEmpty {
                let upArea = Self.lineAreaPath(for: up, context: upContext)
                context.fill(
                    upArea,
                    with: .linearGradient(
                        Gradient(colors: [accentColor.opacity(0.30), accentColor.opacity(0.02)]),
                        startPoint: CGPoint(x: 0, y: 0),
                        endPoint: CGPoint(x: 0, y: axisY)))

                context.stroke(
                    Self.linePath(for: up, context: upContext),
                    with: .color(accentColor.opacity(0.9)),
                    style: StrokeStyle(lineWidth: 1.2, lineCap: .round, lineJoin: .round))
            }

            if !down.isEmpty {
                let downArea = Self.lineAreaPath(for: down, context: downContext)
                context.fill(
                    downArea,
                    with: .linearGradient(
                        Gradient(colors: [positiveColor.opacity(0.32), positiveColor.opacity(0.0)]),
                        startPoint: CGPoint(x: 0, y: axisY),
                        endPoint: CGPoint(x: 0, y: size.height)))

                context.stroke(
                    Self.linePath(for: down, context: downContext),
                    with: .color(positiveColor.opacity(0.9)),
                    style: StrokeStyle(lineWidth: 1.2, lineCap: .round, lineJoin: .round))
            }
        }
    }

    private static func linePath(for values: [Int64], context: SparklinePathContext) -> Path {
        var path = Path()
        guard !values.isEmpty else { return path }

        for index in 0..<values.count {
            let p = Self.point(at: index, in: values, context: context)
            if index == 0 {
                path.move(to: p)
            } else {
                path.addLine(to: p)
            }
        }
        return path
    }

    private static func lineAreaPath(for values: [Int64], context: SparklinePathContext) -> Path {
        var path = Self.linePath(for: values, context: context)
        guard !values.isEmpty else { return path }

        let firstPointX = Self.point(at: 0, in: values, context: context).x
        let lastPointX = Self.point(at: values.count - 1, in: values, context: context).x

        path.addLine(to: CGPoint(x: lastPointX, y: context.axisY))
        path.addLine(to: CGPoint(x: firstPointX, y: context.axisY))
        path.closeSubpath()
        return path
    }

    private static func point(at index: Int, in values: [Int64], context: SparklinePathContext) -> CGPoint {
        let clampedIndex = min(max(index, 0), values.count - 1)
        let offsetFromRight = values.count - 1 - clampedIndex
        let x = context.width - (CGFloat(offsetFromRight) / CGFloat(max(context.maxPoints - 1, 1)) * context.width)
        let y = Self.yPosition(
            values[clampedIndex],
            axisY: context.axisY,
            span: context.span,
            maxY: context.maxY,
            direction: context.direction)
        return CGPoint(x: x, y: y)
    }

    private static func axisPath(width: CGFloat, axisY: CGFloat) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: 0, y: axisY))
        path.addLine(to: CGPoint(x: width, y: axisY))
        return path
    }

    private static func yPosition(
        _ value: Int64,
        axisY: CGFloat,
        span: CGFloat,
        maxY: Double,
        direction: LineDirection) -> CGFloat
    {
        let clamped = max(0.0, min(Double(value), maxY))
        let ratio = CGFloat(clamped / maxY)

        switch direction {
        case .up:
            return axisY - ratio * span
        case .down:
            return axisY + ratio * span
        }
    }

    private struct SparklinePathContext {
        let width: CGFloat
        let axisY: CGFloat
        let span: CGFloat
        let maxY: Double
        let direction: LineDirection
        let maxPoints: Int
    }

    private enum LineDirection {
        case up
        case down
    }
}
