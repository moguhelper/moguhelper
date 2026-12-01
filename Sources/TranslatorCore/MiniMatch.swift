// 按形状对：游戏小地图窗口里看到的，是这张图小地图原图（OSMS）1:1 截的一块。
// 拿窗口那块去原图上找它在哪 = 自己在整图的绝对位置。不读游戏内存，只看截到的画面；每帧都是绝对位置，不像滚动推算那样越推越偏。
// 2026-11-30 用户提的；The Forest North of Ellinia 实拍核对：只有一个位置对得上（差 0.7，第二名 1.8），算出 (21,341)，旁边蓝圈落在资料里的门 (10,361)。
// 原来的滚动推算给的是 (51~69, 49)。横向图、竖向图、大图、一屏放得下的图都一样（一屏放得下的就是原图画在窗口正中）。
import CoreGraphics
import Foundation

public enum MiniMatch {
    /// 小地图原图：每点一格，颜色和 MiniPix 一样取每色 4 位；透明的格子不比
    public struct Ref: Sendable {
        public var w: Int, h: Int, v: [UInt16], solid: [Bool]
        /// 亮度 256 级
        public var l: [UInt8]
        public init(w: Int, h: Int, v: [UInt16], solid: [Bool], l: [UInt8] = []) {
            self.w = w; self.h = h; self.v = v; self.solid = solid
            self.l = l.count == w * h ? l : v.map { a in UInt8(min(255, (3 * Int(a >> 8) + 6 * Int(a >> 4 & 15) + Int(a & 15)) * 17 / 10)) }
        }
        public init?(_ im: CGImage) {
            let w = im.width, h = im.height
            guard w > 4, h > 4, w < 4000, h < 4000,
                  let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
            c.draw(im, in: CGRect(x: 0, y: 0, width: w, height: h))
            guard let d = c.data else { return nil }
            let p = d.bindMemory(to: UInt8.self, capacity: w * h * 4)
            var v = [UInt16](repeating: 0, count: w * h), s = [Bool](repeating: false, count: w * h), l = [UInt8](repeating: 0, count: w * h)
            for i in 0..<(w * h) {
                let a = Int(p[i * 4 + 3])
                guard a > 250 else { continue }      // 半透明的边不比（和背后的窗口底色混了）
                v[i] = UInt16(((Int(p[i * 4]) >> 4) << 8) | ((Int(p[i * 4 + 1]) >> 4) << 4) | (Int(p[i * 4 + 2]) >> 4))
                l[i] = MiniMatch.lum8(Int(p[i * 4]), Int(p[i * 4 + 1]), Int(p[i * 4 + 2]))
                s[i] = true
            }
            self.init(w: w, h: h, v: v, solid: s, l: l)
        }
    }

    public struct Hit: Sendable, Equatable {
        /// 画面里的 (x, y) + (ox, oy) = 整图位置
        public var ox: Int, oy: Int
        /// 平均每格差多少（每色 0~15 加起来），第二像的位置差多少
        public var score: Double, second: Double
        public init(ox: Int, oy: Int, score: Double, second: Double) { self.ox = ox; self.oy = oy; self.score = score; self.second = second }
    }

    /// 亮度 0~255
    @inline(__always) public static func lum8(_ r: Int, _ g: Int, _ b: Int) -> UInt8 { UInt8(min(255, (r * 30 + g * 59 + b * 11) / 100)) }

    /// 画面（MiniPix）在原图上的位置。near：上一次的位置（只在附近找，快）；没有就整张找。
    /// 对不准（最像的不够像、或者有两个地方差不多像）返回 nil
    public static func locate(_ view: MiniPix, in ref: Ref, near: (ox: Int, oy: Int)? = nil) -> Hit? {
        guard let h = best(view, in: ref, near: near) else { return nil }
        // 够像、又明显比别处像（不到第二名的 6 成）才算；附近找时第二名可能没找到，只看够不够像
        // 跳跳图一段段长得一样（2026-11-30 穷举 The Forest of Patience <Step 5> 认错 2 次）：比第二像要好得多才算；
        // 附近没有别的能比的位置时，要非常像（< 0.15）才算
        guard h.score < maxScore, h.second.isInfinite ? h.score < 0.15 : h.score < h.second * 0.5 else { return nil }
        return h
    }
    /// 分数 = 1 − 相关系数（0 = 形状一模一样，1 = 毫无关系）。多少以内算“够像”
    public static var maxScore = 0.45
    /// 检查用：打印候选
    nonisolated(unsafe) public static var debug = false
    /// 最像的位置和分数（不判断够不够像，检查用）。
    /// 比的是形状：去掉整体亮暗后，亮暗起伏像不像（相关系数）。小地图窗口是半透明的，后面是深色树干、有怪飘过时整块变暗、多出色块，
    /// 比颜色就对不上（2026-11-30 实测差 5.85）；比形状不受整体亮暗影响，怪那几格只是杂讯
    public static func best(_ view: MiniPix, in ref: Ref, near: (ox: Int, oy: Int)? = nil) -> Hit? {
        let W = view.w, H = view.h
        guard W > 20, H > 20 else { return nil }
        // 画面能在原图上的范围：图比画面大就在 0…多出来的 之间；图比画面小就画在正中（负的）
        // 图比画面小的方向：就是画在正中，只在正中 ±2 找（2026-11-30 窄图左右固定 -31）
        func range(_ r: Int, _ v: Int) -> ClosedRange<Int> { r >= v ? 0...(r - v) : (-(v - r) / 2 - 2)...(-(v - r) / 2 + 2) }
        let xr = range(ref.w, W), yr = range(ref.h, H)
        // 画面里隔一格取一格
        var pts: [(Int, Int, Double)] = []
        let vl = view.l.count == W * H ? view.l : view.v.map { a in UInt8(min(255, (3 * Int(a >> 8) + 6 * Int(a >> 4 & 15) + Int(a & 15)) * 17 / 10)) }
        for y in stride(from: 1, to: H, by: 2) { for x in stride(from: 1, to: W, by: 2) { pts.append((x, y, Double(vl[y * W + x]))) } }
        func corr(_ ox: Int, _ oy: Int) -> Double {
            var n = 0.0, sv = 0.0, sr = 0.0, svv = 0.0, srr = 0.0, svr = 0.0
            for p in pts {
                let x = p.0 + ox, y = p.1 + oy
                guard x >= 0, y >= 0, x < ref.w, y < ref.h else { continue }
                let i = y * ref.w + x
                guard ref.solid[i] else { continue }
                let r = Double(ref.l[i]), v = p.2
                n += 1; sv += v; sr += r; svv += v * v; srr += r * r; svr += v * r
            }
            // 只比原图上不透明的格子（平台、树，只占一成多）：要够 25 个、占五十分之一以上
            guard n >= 25, n * 50 >= Double(pts.count) else { return .infinity }
            let cv = svv - sv * sv / n, cr = srr - sr * sr / n
            // 原图那块几乎一个颜色（没有起伏）：比不出来
            guard cv > 1e-6, cr > n else { return .infinity }
            return 1 - (svr - sv * sr / n) / (cv * cr).squareRoot()
        }
        // 每个位置都比（形状对得很“尖”：正好对齐才像，偏 1 格就从 0.001 变成 0.5，2026-11-30）。
        // 小地图很小：一半的图只有 61 个位置，最多的 7303 个（B1 <Area 1>），逐格比也快。附近找只看上次 ±14
        let xs: ClosedRange<Int>, ys: ClosedRange<Int>
        if let n = near {
            let x0 = max(xr.lowerBound, n.ox - 14), x1 = min(xr.upperBound, n.ox + 14), y0 = max(yr.lowerBound, n.oy - 14), y1 = min(yr.upperBound, n.oy + 14)
            guard x0 <= x1, y0 <= y1 else { return nil }
            xs = x0...x1; ys = y0...y1
        } else { xs = xr; ys = yr }
        var all: [(s: Double, x: Int, y: Int)] = []
        for y in ys { for x in xs { let s = corr(x, y); if s.isFinite { all.append((s, x, y)) } } }
        guard let best = all.min(by: { ($0.s, $0.y, $0.x) < ($1.s, $1.y, $1.x) }) else { return nil }
        // 第二像：离最像的 3 格以外的
        let second = all.filter { abs($0.x - best.x) > 3 || abs($0.y - best.y) > 3 }.map(\.s).min() ?? .infinity
        if debug { print("  最像前 5：\(all.sorted { $0.s < $1.s }.prefix(5).map { "\($0.x),\($0.y) \(String(format: "%.3f", $0.s))" })；比了 \(all.count) 个位置") }
        return Hit(ox: best.x, oy: best.y, score: best.s, second: second)
    }
}
