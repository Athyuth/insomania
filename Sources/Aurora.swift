import AppKit
import ImageIO
import SwiftUI

/// A small palette derived from the wallpaper, never the contents of other windows.
struct Aurora: Sendable, Equatable {
    let hue: Double?
    static let standard = Aurora(hue: nil)

    private func shifted(_ offset: Double) -> Double {
        ((hue ?? 0) + offset + 1).truncatingRemainder(dividingBy: 1)
    }

    var toggle: Color {
        guard hue != nil else { return Color(red: 0.10, green: 0.92, blue: 0.73) }
        return Color(hue: shifted(-0.10), saturation: 0.72, brightness: 0.96)
    }
    var start: Color {
        guard hue != nil else { return Color(red: 0.58, green: 0.33, blue: 1) }
        return Color(hue: shifted(0.10), saturation: 0.64, brightness: 0.98)
    }
    var startEdge: Color {
        guard let hue else { return .indigo }
        return Color(hue: hue, saturation: 0.70, brightness: 0.83)
    }
    var midnight: Color {
        guard let hue else { return Color(red: 0.04, green: 0.05, blue: 0.19) }
        return Color(hue: hue, saturation: 0.68, brightness: 0.18)
    }
    var coral: Color { Color(red: 1, green: 0.29, blue: 0.38) }

    func accent(_ scheme: ColorScheme) -> Color {
        guard hue != nil else {
            return scheme == .dark ? Color(red: 0.55, green: 1, blue: 0.88) : Color(red: 0, green: 0.29, blue: 0.26)
        }
        return Color(hue: shifted(-0.10), saturation: scheme == .dark ? 0.30 : 0.86,
                     brightness: scheme == .dark ? 1 : 0.28)
    }

    static func sample(_ url: URL?) -> Aurora {
        guard let url, url.isFileURL, FileManager.default.isReadableFile(atPath: url.path),
              let values = try? url.resourceValues(forKeys: [.volumeIsLocalKey, .isRegularFileKey, .isUbiquitousItemKey]),
              values.volumeIsLocal == true, values.isRegularFile == true, values.isUbiquitousItem != true,
              let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return .standard }
        let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                       kCGImageSourceCreateThumbnailWithTransform: true,
                                       kCGImageSourceThumbnailMaxPixelSize: 48]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
        else { return .standard }
        return sample(image)
    }

    static func sample(_ image: CGImage) -> Aurora {
        let side = 32
        guard let ctx = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8,
                                  bytesPerRow: side * 4, space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue),
              let pixels = ctx.data?.assumingMemoryBound(to: UInt8.self) else { return .standard }
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: side, height: side))
        // Vote by hue, favouring saturated pixels near the menu bar. Avoid
        // averaging complementary colours into a muddy neutral.
        var votes = [Double](repeating: 0, count: 36)
        for i in 0..<(side * side) {
            let pixel = pixels.advanced(by: i * 4)
            let r = Double(pixel[0]), g = Double(pixel[1]), b = Double(pixel[2])
            let peak = max(r, g, b)
            let range = peak - min(r, g, b)
            guard range > 18, peak > 40 else { continue }
            let sector = peak == r ? (g - b) / range : (peak == g ? 2 + (b - r) / range : 4 + (r - g) / range)
            let bin = Int((sector * 6).rounded() + 36) % 36
            let weight = i / side < side / 2 && i % side >= side / 2 ? 3.0 : 1.0
            votes[bin] += range * weight
        }
        guard let best = votes.indices.max(by: { votes[$0] < votes[$1] }), votes[best] > 1000 else { return .standard }
        return Aurora(hue: Double(best) / 36)
    }
}

private struct AuroraKey: EnvironmentKey {
    static let defaultValue = Aurora.standard
}

extension EnvironmentValues {
    var aurora: Aurora {
        get { self[AuroraKey.self] }
        set { self[AuroraKey.self] = newValue }
    }
}

/// Refresh on each opening, off the main thread. No desktop capture or stored image.
struct WallpaperPanel: View {
    let panel: Panel
    let wallpaper: URL?
    @MainActor @Observable fileprivate final class Theme { var palette = Aurora.standard }
    private let theme = Theme()

    var body: some View {
        panel.environment(\.aurora, theme.palette)
            .task(id: wallpaper) {
                let url = wallpaper
                let result = await Task.detached(priority: .utility) { Aurora.sample(url) }.value
                if !Task.isCancelled { theme.palette = result }
            }
    }
}
