import AppKit
import SwiftUI

/// Draws the app icon (the Statsly logo on a macOS-style rounded square).
/// `Statsly --render-icon <AppIcon.appiconset>` writes every size plus Contents.json.
@MainActor
enum AppIconRenderer {
    struct IconView: View {
        var body: some View {
            // macOS icon grid: 1024 canvas, 824 rounded square, ~185 corner radius.
            ZStack {
                RoundedRectangle(cornerRadius: 185, style: .continuous)
                    .fill(LinearGradient(colors: [Color(red: 0.09, green: 0.13, blue: 0.16), Color(red: 0.03, green: 0.05, blue: 0.07)],
                                         startPoint: .top, endPoint: .bottom))
                    .overlay(
                        RadialGradient(colors: [Theme.brand.opacity(0.32), .clear], center: .center, startRadius: 0, endRadius: 420)
                            .clipShape(RoundedRectangle(cornerRadius: 185, style: .continuous)))
                    .overlay(RoundedRectangle(cornerRadius: 185, style: .continuous)
                        .strokeBorder(LinearGradient(colors: [.white.opacity(0.22), .white.opacity(0.04)],
                                                     startPoint: .top, endPoint: .bottom), lineWidth: 4))
                    .frame(width: 824, height: 824)
                    .shadow(color: .black.opacity(0.45), radius: 24, y: 14)
                StatslyLogo(lineWidth: 34)
                    .frame(width: 470, height: 470)
            }
            .frame(width: 1024, height: 1024)
        }
    }

    static func render(to dir: URL) {
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        // Draw once at 1024 in an offscreen window (same path as the README screenshots),
        // then scale down to each size.
        let host = NSHostingView(rootView: IconView())
        host.frame.size = CGSize(width: 1024, height: 1024)
        let window = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: .now.addingTimeInterval(0.3))
        guard let master = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { return }
        host.cacheDisplay(in: host.bounds, to: master)
        let source = NSImage(size: NSSize(width: 1024, height: 1024))
        source.addRepresentation(master)

        var images: [[String: String]] = []
        for points in [16, 32, 128, 256, 512] {
            for scale in [1, 2] {
                let pixels = points * scale
                let name = "icon_\(points)x\(points)\(scale == 2 ? "@2x" : "").png"
                guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels,
                                                 bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                                 colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { continue }
                NSGraphicsContext.saveGraphicsState()
                NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
                NSGraphicsContext.current?.imageInterpolation = .high
                source.draw(in: NSRect(x: 0, y: 0, width: pixels, height: pixels))
                NSGraphicsContext.restoreGraphicsState()
                if let png = rep.representation(using: .png, properties: [:]) {
                    try? png.write(to: dir.appending(path: name))
                }
                images.append(["idiom": "mac", "size": "\(points)x\(points)", "scale": "\(scale)x", "filename": name])
            }
        }
        let contents: [String: Any] = ["images": images, "info": ["author": "xcode", "version": 1]]
        if let data = try? JSONSerialization.data(withJSONObject: contents, options: [.prettyPrinted, .sortedKeys]) {
            try? data.write(to: dir.appending(path: "Contents.json"))
        }
    }
}
