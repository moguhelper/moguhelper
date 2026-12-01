// 导航小地图的底图：OSMS 整图渲染（https://osmsdataexplorer.com/data/maps/<名字>.webp）。
// 用户 2026-11-30 同意：和物品图标一样，装好后在后台全部下到本机（MoguHelper/地图图片/），缩到 1/3 存 JPEG；不进包、不上传。
import AppKit
import ImageIO
import UniformTypeIdentifiers
import TranslatorCore

@MainActor
final class MapImages: ObservableObject {
    static let shared = MapImages()
    @Published private(set) var version = 0
    /// 存下来的图是渲染图的几分之一（渲染图 1 像素 = 游戏 1 像素 = 整图位置 1/16 点）
    nonisolated static let shrink = 3.0
    private let dir = ExpMonitor.base.appendingPathComponent("地图图片")
    private var cache: [String: CGImage] = [:], order: [String] = []
    private var cropCache: (key: String, img: NSImage)?

    /// 名字只收 32 位十六进制（别人导入的 .mogu 里也可能带，别拼出别的地址）
    static func valid(_ n: String) -> Bool { n.count == 32 && n.allSatisfy { $0.isHexDigit && !$0.isUppercase } }
    private func file(_ n: String) -> URL { dir.appendingPathComponent(n + ".jpg") }

    /// 整张（缩过的）底图；内存里只留最近 3 张
    func image(_ n: String) -> CGImage? {
        if let c = cache[n] { return c }
        guard Self.valid(n), let src = CGImageSourceCreateWithURL(file(n) as CFURL, nil), let im = CGImageSourceCreateImageAtIndex(src, 0, nil) else { return nil }
        cache[n] = im; order.append(n)
        if order.count > 3 { cache[order.removeFirst()] = nil }
        return im
    }
    /// 截出要显示的一块（整图位置，点）
    func crop(_ n: String, x: Double, y: Double, w: Double, h: Double) -> NSImage? {
        let key = "\(n) \(Int(x)) \(Int(y)) \(Int(w)) \(Int(h))"
        if let c = cropCache, c.key == key { return c.img }
        guard let im = image(n) else { return nil }
        let k = 16 / Self.shrink
        // 画到要的大小上：超出渲染图的部分补黑（直接 cropping 会被裁小、拉伸后标记对不上）
        let W = max(1, Int(w * k)), H = max(1, Int(h * k))
        guard let c = CGContext(data: nil, width: W, height: H, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        c.setFillColor(CGColor(gray: 0, alpha: 1)); c.fill(CGRect(x: 0, y: 0, width: W, height: H))
        // CGContext 左下原点：图的左上 (x, y) 对到画布左上
        c.draw(im, in: CGRect(x: -x * k, y: Double(H) - (Double(im.height) - y * k), width: Double(im.width), height: Double(im.height)))
        guard let made = c.makeImage() else { return nil }
        let out = NSImage(cgImage: made, size: NSSize(width: W, height: H))
        cropCache = (key, out)
        return out
    }

    /// 启动后在后台把全部底图下到本机（已有的跳过）。每秒 2 张；连着失败 5 次停下，下次启动接着下
    private var prefetching = false
    func prefetchAll(_ names: [String]) {
        guard !prefetching else { return }
        let all = Array(Set(names.filter(Self.valid))).sorted()
        let todo = all.filter { !FileManager.default.fileExists(atPath: file($0).path) }
        guard !todo.isEmpty else { trace("mapimg: 地图图片都在本机了（\(all.count) 张）"); return }
        prefetching = true
        trace("mapimg: 开始下载地图图片 \(todo.count) 张（本机已有 \(all.count - todo.count) 张）")
        let dir = self.dir
        Task.detached(priority: .background) {
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            var got = 0, fails = 0
            for (i, n) in todo.enumerated() {
                var req = URLRequest(url: URL(string: "https://osmsdataexplorer.com/data/maps/\(n).webp")!, timeoutInterval: 30)
                req.setValue("MoguHelper", forHTTPHeaderField: "User-Agent")
                guard let (d, r) = try? await URLSession.shared.data(for: req) else {
                    fails += 1
                    if fails >= 5 { let g = got; await MainActor.run { trace("mapimg: 连着失败 5 次，先停（下了 \(g) 张），下次启动接着下") }; break }
                    continue
                }
                fails = 0
                // 只收 WebP（RIFF....WEBP）、20 MB 以内；缩小后存 JPEG
                if (r as? HTTPURLResponse)?.statusCode == 200, d.count < 20_000_000, d.count > 12, d.prefix(4) == Data("RIFF".utf8), d[8..<12] == Data("WEBP".utf8),
                   let jpg = Self.shrunk(d) {
                    try? jpg.write(to: dir.appendingPathComponent(n + ".jpg"), options: .atomic)
                    got += 1
                }
                if (i + 1) % 50 == 0 { let g = got; await MainActor.run { trace("mapimg: 地图图片 \(i + 1)/\(todo.count)（成功 \(g)）") } }
                try? await Task.sleep(nanoseconds: 500_000_000)
            }
            let g = got
            await MainActor.run { MapImages.shared.prefetching = false; MapImages.shared.version += 1; trace("mapimg: 地图图片下载完 \(g)/\(todo.count)") }
        }
    }
    /// WebP → 缩到 1/3 的 JPEG
    nonisolated static func shrunk(_ d: Data) -> Data? {
        guard let src = CGImageSourceCreateWithData(d as CFData, nil), let im = CGImageSourceCreateImageAtIndex(src, 0, nil) else { return nil }
        let w = max(1, Int(Double(im.width) / shrink)), h = max(1, Int(Double(im.height) / shrink))
        guard let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        c.setFillColor(CGColor(gray: 0, alpha: 1)); c.fill(CGRect(x: 0, y: 0, width: w, height: h))
        c.interpolationQuality = .high
        c.draw(im, in: CGRect(x: 0, y: 0, width: w, height: h))
        guard let small = c.makeImage() else { return nil }
        let out = NSMutableData()
        guard let dst = CGImageDestinationCreateWithData(out, UTType.jpeg.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(dst, small, [kCGImageDestinationLossyCompressionQuality: 0.8] as CFDictionary)
        return CGImageDestinationFinalize(dst) ? out as Data : nil
    }
}

// 小地图原图（OSMS，CC BY）：游戏小地图窗口就是它 1:1 截的一块，按形状对出自己在整图的绝对位置（MiniMatch）。
// 2026-11-30 用户提的“按形状对”；装好后在后台下到本机（MoguHelper/小地图原图/，共约 6 MB），不进包、不上传。
@MainActor
final class MiniMapOriginals {
    static let shared = MiniMapOriginals()
    private let dir = ExpMonitor.base.appendingPathComponent("小地图原图")
    private var cache: [String: MiniMatch.Ref] = [:], order: [String] = [], missing: Set<String> = []
    /// 编号只收 9 位数字（拼地址用，别拼出别的）
    static func valid(_ n: String) -> Bool { n.count == 9 && n.allSatisfy(\.isASCII) && n.allSatisfy(\.isNumber) }
    private func file(_ n: String) -> URL { dir.appendingPathComponent(n + ".png") }

    /// 读出来比对用；内存里只留最近 4 张。本机还没有的返回 nil（定位照旧用滚动推算）
    func ref(_ n: String) -> MiniMatch.Ref? {
        if let c = cache[n] { return c }
        guard Self.valid(n), !missing.contains(n), let src = CGImageSourceCreateWithURL(file(n) as CFURL, nil), let im = CGImageSourceCreateImageAtIndex(src, 0, nil),
              let r = MiniMatch.Ref(im) else { missing.insert(n); return nil }
        cache[n] = r; order.append(n)
        if order.count > 4 { cache[order.removeFirst()] = nil }
        trace("minimap: 读入小地图原图 \(n)（\(r.w)×\(r.h)）")
        return r
    }

    private var prefetching = false
    /// 启动后在后台全下（已有的跳过）。每秒 2 张；连着失败 5 次停下，下次启动接着下
    func prefetchAll(_ names: [String]) {
        guard !prefetching else { return }
        let all = Array(Set(names.filter(Self.valid))).sorted()
        let todo = all.filter { !FileManager.default.fileExists(atPath: file($0).path) }
        guard !todo.isEmpty else { trace("minimap: 小地图原图都在本机了（\(all.count) 张）"); return }
        prefetching = true
        trace("minimap: 开始下载小地图原图 \(todo.count) 张（本机已有 \(all.count - todo.count) 张）")
        let dir = self.dir
        Task.detached(priority: .background) {
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            var got = 0, fails = 0
            for (i, n) in todo.enumerated() {
                var req = URLRequest(url: URL(string: "https://osmsdataexplorer.com/data/current/images/maps/\(n).png")!, timeoutInterval: 30)
                req.setValue("MoguHelper", forHTTPHeaderField: "User-Agent")
                guard let (d, r) = try? await URLSession.shared.data(for: req) else {
                    fails += 1
                    if fails >= 5 { let g = got; await MainActor.run { trace("minimap: 连着失败 5 次，先停（下了 \(g) 张），下次启动接着下") }; break }
                    continue
                }
                fails = 0
                // 只收 PNG、2 MB 以内
                if (r as? HTTPURLResponse)?.statusCode == 200, d.count < 2_000_000, d.prefix(8) == Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]) {
                    try? d.write(to: dir.appendingPathComponent(n + ".png"), options: .atomic)
                    got += 1
                }
                if (i + 1) % 50 == 0 { let g = got; await MainActor.run { trace("minimap: 小地图原图 \(i + 1)/\(todo.count)（成功 \(g)）") } }
                try? await Task.sleep(nanoseconds: 500_000_000)
            }
            let g = got
            await MainActor.run { MiniMapOriginals.shared.prefetching = false; MiniMapOriginals.shared.missing = []; trace("minimap: 小地图原图下载完 \(g)/\(todo.count)") }
        }
    }
}
