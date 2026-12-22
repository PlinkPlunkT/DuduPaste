import AppKit
import ImageIO
import SwiftUI

enum Palette {
    static let names = ["红色", "橙色", "黄色", "绿色", "蓝色", "紫色", "粉色", "灰色"]
    // 固定色值：系统色放在玻璃上会被调亮，橙和黄就分不清了
    static let colors: [Color] = [(255, 66, 69), (255, 133, 20), (255, 209, 0), (48, 200, 90), (0, 136, 255), (175, 82, 222), (255, 70, 140), (142, 142, 147)]
        .map { Color(.sRGB, red: $0.0 / 255, green: $0.1 / 255, blue: $0.2 / 255) }
    static func color(_ i: Int) -> Color { colors[((i % colors.count) + colors.count) % colors.count] }
}

extension Color {
    /// 说明文字、时间、数量。系统的次要文字色在花背景的玻璃上对比度不到 4.5:1，所以自己定，“增强对比度”时再深一档
    static let note = Color(nsColor: NSColor(name: nil) { look in
        let strong = NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast
        let dark = look.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        return NSColor(white: dark ? 1 : 0, alpha: strong ? 0.88 : dark ? 0.75 : 0.68)
    })
}

/// 来源 app 的图标和主色，按 bundle id 缓存
@MainActor enum Apps {
    typealias Look = (icon: NSImage, color: Color, text: Color)
    private static var cache: [String: Look] = [:]

    static func look(_ id: String) -> Look {
        if let hit = cache[id] { return hit }
        let icon = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id).map { NSWorkspace.shared.icon(forFile: $0.path) }
            ?? NSImage(systemSymbolName: "doc.on.clipboard.fill", accessibilityDescription: nil)!
        let (color, text) = id.isEmpty ? (Color(white: 0.4), .white) : dominant(icon)
        let made: Look = (icon, color, text)
        cache[id] = made
        return made
    }

    static func installed(_ id: String) -> Bool { NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) != nil }

    static func name(_ id: String) -> String {
        NSWorkspace.shared.urlForApplication(withBundleIdentifier: id).map { FileManager.default.displayName(atPath: $0.path).replacingOccurrences(of: ".app", with: "") } ?? id
    }

    /// 图标里占比最大的鲜艳颜色，和上面文字的颜色。黄色这类亮色配黑字，其余压暗到白色小字的对比度有 4.5:1
    private static func dominant(_ icon: NSImage) -> (Color, Color) {
        let n = 32
        var px = [UInt8](repeating: 0, count: n * n * 4)
        guard let image = icon.cgImage(forProposedRect: nil, context: nil, hints: nil),
              let ctx = CGContext(data: &px, width: n, height: n, bitsPerComponent: 8, bytesPerRow: n * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return (Color(white: 0.4), .white) }
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: n, height: n))
        var bins = [(w: Double, r: Double, g: Double, b: Double)](repeating: (0, 0, 0, 0), count: 24)
        for i in stride(from: 0, to: px.count, by: 4) where px[i + 3] > 200 {
            let (r, g, b) = (Double(px[i]) / 255, Double(px[i + 1]) / 255, Double(px[i + 2]) / 255)
            let hi = max(r, g, b), lo = min(r, g, b), d = hi - lo
            guard d > 0.12 else { continue }
            let h = hi == r ? ((g - b) / d + 6).truncatingRemainder(dividingBy: 6) : hi == g ? (b - r) / d + 2 : (r - g) / d + 4
            let w = d * d, k = min(23, Int(h * 4))
            bins[k].w += w; bins[k].r += r * w; bins[k].g += g * w; bins[k].b += b * w
        }
        let best = bins.max { $0.w < $1.w }!
        guard best.w > 8 else { return (Color(white: 0.36), .white) }        // 黑白灰图标
        var c = [best.r, best.g, best.b].map { $0 / best.w }
        func luminance() -> Double {
            let l = c.map { $0 <= 0.04045 ? $0 / 12.92 : pow(($0 + 0.055) / 1.055, 2.4) }
            return 0.2126 * l[0] + 0.7152 * l[1] + 0.0722 * l[2]
        }
        let dark = luminance() > 0.5
        if !dark { while luminance() > 0.18 { c = c.map { $0 * 0.97 } } }
        return (Color(.sRGB, red: c[0], green: c[1], blue: c[2]), dark ? .black.opacity(0.85) : .white)
    }
}

/// 图片缩略图，后台解码
enum Thumbs {
    private static let cache: NSCache<NSString, NSImage> = { let c = NSCache<NSString, NSImage>(); c.countLimit = 150; return c }()

    static func cached(_ key: String) -> NSImage? { cache.object(forKey: key as NSString) }

    static func load(_ key: String, pixels: Int, data: @escaping @Sendable () -> Data?) async -> NSImage? {
        if let hit = cached(key) { return hit }
        let image = await Task.detached(priority: .userInitiated) { () -> CGImage? in
            guard let d = data(), let s = CGImageSourceCreateWithData(d as CFData, nil) else { return nil }
            return CGImageSourceCreateThumbnailAtIndex(s, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
                                                             kCGImageSourceThumbnailMaxPixelSize: pixels] as CFDictionary)
        }.value
        guard let image else { return nil }
        let out = NSImage(cgImage: image, size: .zero)
        cache.setObject(out, forKey: key as NSString)
        return out
    }
}

func fileSize(_ bytes: Int64) -> String {
    let f = ByteCountFormatter()
    f.countStyle = .file; f.allowsNonnumericFormatting = false        // 不然 0 会写成英文 Zero
    f.allowedUnits = [.useKB, .useMB, .useGB, .useTB]                 // 不出现英文 bytes
    return f.string(fromByteCount: bytes)
}

func ago(_ date: Date, from now: Date) -> String {
    let s = now.timeIntervalSince(date)
    switch s {
    case ..<60: return "刚刚"
    case ..<3600: return "\(Int(s / 60)) 分钟前"
    case ..<86400: return "\(Int(s / 3600)) 小时前"
    case ..<(7 * 86400): return "\(Int(s / 86400)) 天前"
    default:
        let d = Calendar.current.dateComponents([.year, .month, .day], from: date)
        let year = Calendar.current.component(.year, from: now)
        return (d.year == year ? "" : "\(d.year!)年") + "\(d.month!)月\(d.day!)日"
    }
}
