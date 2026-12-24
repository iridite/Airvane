import AppKit

@MainActor
enum BrandIcon {
    static let image: NSImage? = autoreleasepool {
        loadIcon(named: "BrandLogo", fallbackFileName: "logo.png")
            .flatMap { downsample($0, pixelSize: 96, pointSize: 48) }
    }

    static var applicationIconImage: NSImage? {
        autoreleasepool {
            loadIcon(named: "BrandLogo", fallbackFileName: "logo.png")
                .flatMap { downsample($0, pixelSize: 256, pointSize: 128) }
        }
    }

    static let runImage: NSImage? = loadIcon(named: "BrandRun", fallbackFileName: "icon-run.png")
    static let sleepImage: NSImage? = loadIcon(named: "BrandSleep", fallbackFileName: "icon-sleep.png")
    static let tunImage: NSImage? = loadIcon(named: "BrandTun", fallbackFileName: "icon-tun.png")

    private static func downsample(_ image: NSImage, pixelSize: Int, pointSize: CGFloat) -> NSImage? {
        let sourceSize = image.size
        guard pixelSize > 0, pointSize > 0, sourceSize.width > 0, sourceSize.height > 0,
              let rep = NSBitmapImageRep(
                  bitmapDataPlanes: nil,
                  pixelsWide: pixelSize,
                  pixelsHigh: pixelSize,
                  bitsPerSample: 8,
                  samplesPerPixel: 4,
                  hasAlpha: true,
                  isPlanar: false,
                  colorSpaceName: .deviceRGB,
                  bytesPerRow: 0,
                  bitsPerPixel: 0)
        else { return nil }

        rep.size = NSSize(width: pointSize, height: pointSize)
        guard let context = NSGraphicsContext(bitmapImageRep: rep) else { return nil }
        let scale = pointSize / max(sourceSize.width, sourceSize.height)
        let width = sourceSize.width * scale
        let height = sourceSize.height * scale
        let rect = NSRect(x: (pointSize - width) / 2, y: (pointSize - height) / 2, width: width, height: height)

        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        NSGraphicsContext.current = context
        context.imageInterpolation = .high
        context.cgContext.clear(NSRect(origin: .zero, size: rep.size))
        image.draw(in: rect, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: false, hints: nil)

        let thumbnail = NSImage(size: rep.size)
        thumbnail.cacheMode = .never
        thumbnail.addRepresentation(rep)
        return thumbnail
    }

    private static func loadIcon(named name: String, fallbackFileName: String) -> NSImage? {
        for bundle in AppResourceBundleLocator.candidateBundles() {
            if let image = bundle.image(forResource: NSImage.Name(name)) {
                return image
            }
        }

        if let image = NSImage(named: NSImage.Name(name)) {
            return image
        }

        let candidateRelativePaths = [
            "Assets.xcassets/\(name).imageset/\(fallbackFileName)",
            "Resources/Assets.xcassets/\(name).imageset/\(fallbackFileName)",
            fallbackFileName,
        ]

        for root in AppResourceBundleLocator.candidateResourceRoots() {
            for relativePath in candidateRelativePaths {
                let url = root.appendingPathComponent(relativePath, isDirectory: false)
                if let image = NSImage(contentsOf: url) {
                    return image
                }
            }
        }

        for bundle in AppResourceBundleLocator.candidateBundles() {
            for relativePath in candidateRelativePaths {
                let url = bundle.bundleURL.appendingPathComponent(relativePath, isDirectory: false)
                if let image = NSImage(contentsOf: url) {
                    return image
                }
            }
        }

        return nil
    }
}
