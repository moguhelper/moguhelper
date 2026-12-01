// 小地图：找到小地图窗口和地图画面的范围，找自己的黄点、传送门蓝圈（换算在 MapTrack / MapCollector）；游戏画面上的箭头 NavHint。只看截图，不碰游戏。
import CoreGraphics
import Foundation

public enum MiniMap {
    struct Pix {
        let w: Int, h: Int, d: [UInt8]
        init?(_ im: CGImage) {
            w = im.width; h = im.height
            var buf = [UInt8](repeating: 0, count: im.width * im.height * 4)
            let (w, h) = (im.width, im.height)
            let ok = buf.withUnsafeMutableBytes { p -> Bool in
                guard let c = CGContext(data: p.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                        space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return false }
                c.interpolationQuality = .none
                c.draw(im, in: CGRect(x: 0, y: 0, width: w, height: h)); return true
            }
            guard ok else { return nil }
            d = buf
        }
        @inline(__always) func rgb(_ x: Int, _ y: Int) -> (Int, Int, Int) { let i = (y * w + x) * 4; return (Int(d[i]), Int(d[i + 1]), Int(d[i + 2])) }
    }
    /// 标题那块的浅蓝灰 (155,187,205)
    static func strip(_ c: (Int, Int, Int)) -> Bool { abs(c.0 - 156) < 14 && abs(c.1 - 187) < 14 && abs(c.2 - 205) < 14 }
    static func white(_ c: (Int, Int, Int)) -> Bool { c.0 > 240 && c.1 > 240 && c.2 > 240 }
    static func light(_ c: (Int, Int, Int)) -> Bool { min(c.0, c.1, c.2) > 203 && max(c.0, c.1, c.2) - min(c.0, c.1, c.2) < 16 }

    /// 小地图窗口在整个游戏截图里的位置（像素；可能被拖到任何地方）：浅蓝灰标题块 + 右上角橙色 WORLD 按钮。
    /// 高度只到地图画面下沿（找不到画面就只给标题部分）
    public static func find(in im: CGImage, scale s: Int) -> CGRect? {
        guard let p = Pix(im) else { return nil }
        var y = 14 * s
        while y < p.h - 30 * s {
            var run0 = -1, x = 0
            while x <= p.w {
                if x < p.w, strip(p.rgb(x, y)) { if run0 < 0 { run0 = x } }
                else if run0 >= 0 {
                    let a = run0, b = x; run0 = -1
                    if b - a >= 100 * s, b - a < 420 * s {
                        // 上面 16 点以内、右边 46 点：橙色 WORLD
                        var n = 0
                        for yy in max(0, y - 16 * s)..<y { for xx in max(0, b - 46 * s)..<min(p.w, b + 4 * s) {
                            let c = p.rgb(xx, yy)
                            if c.0 > 200, c.0 < 248, c.1 > 120, c.1 < 190, c.2 < 75 { n += 1 }
                        } }
                        if n >= 110 * s * s {
                            let top = CGRect(x: a - 3 * s, y: y - 20 * s, width: b - a + 6 * s, height: 70 * s)
                            let full = CGRect(x: 0, y: 0, width: p.w, height: p.h)
                            let area = CGRect(x: top.minX, y: top.minY, width: top.width, height: CGFloat(330 * s)).intersection(full)
                            var r = top
                            if let cut = im.cropping(to: area), let c = canvas(in: cut, scale: s) { r.size.height = c.maxY + CGFloat(8 * s) }
                            return r.intersection(full)
                        }
                    }
                }
                x += 1
            }
            y += max(1, s)
        }
        return nil
    }

    /// 地图画面（不含白边）在截图里的范围，像素
    public static func canvas(in im: CGImage, scale s: Int) -> CGRect? { Pix(im).flatMap { canvas($0, s) } }
    static func canvas(_ p: Pix, _ s: Int) -> CGRect? { framed(p, s) ?? canvasByColor(p, s) }

    /// 小地图窗口的线框色 (85,119,153)
    static func line(_ c: (Int, Int, Int)) -> Bool { abs(c.0 - 85) < 34 && abs(c.1 - 119) < 34 && abs(c.2 - 153) < 34 }
    /// 按窗口线框量出“放地图的那块”（白边以内）。地图比这块小时居中，两边是半透明的、会透出游戏背景，不能按颜色找
    static func framed(_ p: Pix, _ s: Int) -> CGRect? {
        for y in stride(from: 20 * s, to: min(p.h - 40 * s, 110 * s), by: 1) {
            // 标题块和地图之间的横线：上面不远是标题块的浅蓝灰
            var run0 = -1, a = 0, b = 0
            for x in 0...p.w {
                if x < p.w, line(p.rgb(x, y)) { if run0 < 0 { run0 = x } } else if run0 >= 0 { if x - run0 > b - a { a = run0; b = x }; run0 = -1 }
            }
            guard b - a >= 100 * s, strip(p.rgb(a + 20 * s, y - 6 * s)), strip(p.rgb(b - 10 * s, y - 6 * s)) else { continue }
            // 往下：左右竖线内侧各 3 点白边
            let L = a, R = b
            // 线框到地图的距离是固定的：左右各 4 点，上下各 6 点（量出来的）。亮背景透进来时按白边量会错
            for yb in stride(from: y + 40 * s, to: p.h, by: 1) {
                var n = 0, k = 0
                for x in stride(from: a + 4 * s, to: b - 4 * s, by: s) { n += 1; if line(p.rgb(x, yb)) { k += 1 } }
                guard k * 100 >= n * 92 else { continue }
                let l = a + 4 * s, r = b - 4 * s, top = y + 6 * s, bottom = yb - 6 * s
                guard bottom - top > 20 * s else { break }
                var w = 0, m = 0
                for yy in stride(from: top + s, to: bottom - s, by: 2 * s) { m += 1; if white(p.rgb(l - 1, yy)), white(p.rgb(r, yy)) { w += 1 } }
                if m > 0, w * 10 >= m * 7 { return CGRect(x: l, y: top, width: r - l, height: bottom - top) }
                break
            }
            // 几行里取：地图边上碰巧是白的那行会量错
            func vote(_ from: Int, _ step: Int) -> Int? {
                var n: [Int: Int] = [:]
                for k in 0..<8 {
                    let yk = y + (12 + k * 5) * s
                    guard yk < p.h else { break }
                    var x = from, seen = 0
                    for _ in 0..<(12 * s) { guard x >= 0, x < p.w else { break }; if white(p.rgb(x, yk)) { seen += 1 } else if seen >= max(1, 2 * s - 1) { n[x, default: 0] += 1; break }; x += step }
                }
                return n.max { ($0.value, -$0.key * step) < ($1.value, -$1.key * step) }.flatMap { $0.value >= 4 ? $0.key : nil }
            }
            guard let l = vote(max(0, L - 2 * s), 1), let r = vote(min(p.w - 1, R + 2 * s), -1), r - l > 80 * s else { return nil }
            // 上沿：横线下面的白边结束；下沿：整行都是白的
            func whiteRow(_ yk: Int) -> Bool {
                var n = 0, w = 0
                for x in stride(from: l, through: r, by: 2 * s) { n += 1; if white(p.rgb(x, yk)) { w += 1 } }
                return w * 100 >= n * 95
            }
            var top = y + 1
            while top < min(p.h, y + 14 * s), !whiteRow(top) { top += 1 }
            guard top < min(p.h, y + 14 * s) else { return nil }
            while top < p.h, whiteRow(top) { top += 1 }
            var bottom = top + 20 * s
            while bottom < p.h, !whiteRow(bottom) { bottom += 1 }
            guard bottom < p.h else { return nil }
            return CGRect(x: l, y: top, width: r - l + 1, height: bottom - top)
        }
        return nil
    }

    static func canvasByColor(_ p: Pix, _ s: Int) -> CGRect? {
        // ① 标题块：浅蓝灰最宽的一段（一行里至少 60 点）
        var best: (x0: Int, x1: Int, y0: Int, y1: Int)?
        var cur: (x0: Int, x1: Int, y0: Int, y1: Int)?
        for y in stride(from: 0, to: p.h, by: 1) {
            var run0 = -1, a = 0, b = 0, x = 0
            while x < p.w { if strip(p.rgb(x, y)) { if run0 < 0 { run0 = x }; if x - run0 > b - a { a = run0; b = x } } else { run0 = -1 }; x += 1 }
            if b - a >= 60 * s {
                if let c = cur, abs(c.x1 - b) <= 2 * s { cur = (min(c.x0, a), max(c.x1, b), c.y0, y) } else if cur == nil || y - cur!.y1 > 2 * s { cur = (a, b, y, y) }
                if let c = cur, c.y1 - c.y0 >= (best.map { $0.y1 - $0.y0 } ?? -1), c.y0 < 110 * s { best = c }
            }
        }
        guard let t = best, t.y1 - t.y0 >= 8 * s else { return nil }
        // ② 标题块下面：白边的第一行
        let xs = stride(from: t.x1 - 50 * s, to: t.x1 - 8 * s, by: s)
        func whiteRow(_ y: Int) -> Bool { let n = Array(xs); return n.filter { $0 >= 0 && white(p.rgb($0, y)) }.count * 10 >= n.count * 9 }
        var y = t.y1
        while y < min(p.h, t.y1 + 14 * s), !whiteRow(y) { y += 1 }
        guard y < min(p.h, t.y1 + 14 * s) else { return nil }
        while y < p.h, whiteRow(y) { y += 1 }
        // 小地图比窗口窄时右边是白的：上面那段白行会一直延续，所以再按“中间一列”找顶边
        let midX = (t.x0 + t.x1) / 2
        var top = t.y1
        while top < p.h, !white(p.rgb(midX, top)) { top += 1 }
        while top < p.h, light(p.rgb(midX, top)) { top += 1 }
        guard top < p.h - 20 * s, top - t.y1 < 40 * s else { return nil }
        // ③ 左右：往两边走到白边 / 外框为止。取几行里最宽的（地图边上可能有浅色）
        var l = midX, r = midX, bottom = top
        for k in 1...6 {
            let yy = top + k * 4 * s
            guard yy < p.h else { break }
            var a = midX, b = midX
            while a > max(0, t.x0 - 4 * s), !light(p.rgb(a - 1, yy)) { a -= 1 }
            while b < min(p.w - 1, t.x1 + 8 * s), !light(p.rgb(b + 1, yy)) { b += 1 }
            l = min(l, a); r = max(r, b)
        }
        guard r - l > 30 * s else { return nil }
        // ④ 下边：整行大半是白的
        bottom = top + 12 * s
        while bottom < p.h {
            var n = 0, w = 0
            for x in stride(from: l, through: r, by: s) { n += 1; if light(p.rgb(x, bottom)) { w += 1 } }
            if w * 10 >= n * 8 { break }
            bottom += 1
        }
        return CGRect(x: l, y: top, width: r - l + 1, height: bottom - top)
    }

    /// 某种颜色的圆点中心（连在一起的像素块），按块大小筛
    static func dots(_ p: Pix, _ r: CGRect, _ s: Int, minArea: Int, maxArea: Int, _ ok: ((Int, Int, Int)) -> Bool) -> [(x: Double, y: Double, n: Int)] {
        let x0 = Int(r.minX), y0 = Int(r.minY), w = Int(r.width), h = min(Int(r.height), p.h - Int(r.minY))
        guard w > 0, h > 0 else { return [] }
        var m = [Bool](repeating: false, count: w * h)
        for y in 0..<h { for x in 0..<w { m[y * w + x] = ok(p.rgb(x0 + x, y0 + y)) } }
        var out: [(Double, Double, Int)] = []
        for i in m.indices where m[i] {
            var st = [i], n = 0, sx = 0, sy = 0, ax = w, bx = 0, ay = h, by = 0
            m[i] = false
            while let k = st.popLast() {
                let x = k % w, y = k / w
                n += 1; sx += x; sy += y; ax = min(ax, x); bx = max(bx, x); ay = min(ay, y); by = max(by, y)
                for (dx, dy) in [(1, 0), (-1, 0), (0, 1), (0, -1)] {
                    let X = x + dx, Y = y + dy
                    if X >= 0, Y >= 0, X < w, Y < h, m[Y * w + X] { m[Y * w + X] = false; st.append(Y * w + X) }
                }
            }
            if n >= minArea * s * s, n <= maxArea * s * s, bx - ax <= 9 * s, by - ay <= 12 * s {
                out.append((Double(sx) / Double(n) + r.minX, Double(sy) / Double(n) + r.minY, n))
            }
        }
        return out.map { (x: $0.0, y: $0.1, n: $0.2) }
    }
    static func yellow(_ c: (Int, Int, Int)) -> Bool { c.0 > 215 && c.1 > 195 && c.2 < 130 && c.0 - c.1 < 45 }
    /// NPC 的绿点（和蓝圈一起当参照物定位）
    static func green(_ c: (Int, Int, Int)) -> Bool { c.1 > 190 && c.0 < 110 && c.2 < 110 }

    static func blue(_ c: (Int, Int, Int)) -> Bool { c.2 > 150 && c.0 < 90 && c.1 > 90 && c.2 - c.0 > 90 && c.2 - c.1 > 15 && c.2 - c.1 < 90 }




    /// 蓝圈（传送门）的中心：同一个圈会断成几块，挨着的并起来
    static func rings(_ p: Pix, _ c: CGRect, _ s: Int) -> [(Double, Double)] {
        var groups: [[(x: Double, y: Double, n: Int)]] = []
        for d in dots(p, c, s, minArea: 2, maxArea: 90, blue) {
            if let i = groups.firstIndex(where: { $0.contains { abs($0.x - d.x) <= 8 * Double(s) && abs($0.y - d.y) <= 8 * Double(s) } }) { groups[i].append(d) } else { groups.append([d]) }
        }
        return groups.compactMap { g in
            let n = g.reduce(0) { $0 + $1.n }
            guard n >= 14 * s * s else { return nil }      // 背景里零星的蓝色不算
            let x0 = g.map(\.x).min()!, x1 = g.map(\.x).max()!, y0 = g.map(\.y).min()!, y1 = g.map(\.y).max()!
            return ((x0 + x1) / 2, (y0 + y1) / 2)
        }
    }

}

/// 箭头该指哪、写什么
public struct NavHint: Sendable, Equatable {
    public enum Dir: Sendable { case left, right, up, down, upLeft, upRight, downLeft, downRight, here, none
        /// 陷阱：红叉
        case trap }
    public var dir: Dir
    public var text: String
    /// 导航直接给的两行（2026-11-30 用户：第一行动作和方向，第二行细节）。没有就按 text 拆
    public var title: String? = nil, detail: String? = nil
    public init(dir: Dir, text: String, title: String? = nil, detail: String? = nil) { self.dir = dir; self.text = text; self.title = title; self.detail = detail }

    /// 箭头条分两行：第一行往哪走，第二行做什么和距离
    public var lines: (String, String?) {
        if let t = title { return (t, detail) }
        var head = text, tail: String?
        if text.hasSuffix("）"), let i = text.firstIndex(of: "（") {
            head = String(text[..<i]); tail = String(text[text.index(after: i)...].dropLast())
        }
        if let c = head.lastIndex(of: "，") {
            let rest = String(head[head.index(after: c)...])
            return (String(head[..<c]), rest + (tail.map { " · " + $0 } ?? ""))
        }
        return (head, tail)
    }


}


/// 名牌的笔画图案（点阵）：认准一次后照着找，不再认字
public struct TagShape: Codable, Sendable, Equatable {
    public var w: Int, h: Int, on: [Int]           // on：白点的 y*w+x
    static func white(_ c: (Int, Int, Int)) -> Bool { min(c.0, c.1, c.2) >= 245 }
    /// 从认准的那一行里取（box：截图里的 0~1 范围，s：每点几像素）
    public static func learn(_ im: CGImage, box: CGRect, scale s: Int) -> TagShape? {
        guard let p = MiniMap.Pix(im) else { return nil }
        let x0 = max(0, Int(box.minX * Double(p.w)) / s - 3), x1 = min(p.w / s, Int(box.maxX * Double(p.w)) / s + 4)
        let y0 = max(0, Int(box.minY * Double(p.h)) / s - 3), y1 = min(p.h / s, Int(box.maxY * Double(p.h)) / s + 4)
        var pts: [(Int, Int)] = []
        for y in y0..<max(y0, y1) { for x in x0..<max(x0, x1) where white(p.rgb(x * s, y * s)) { pts.append((x, y)) } }
        guard pts.count >= 40, let a = pts.map(\.0).min(), let b = pts.map(\.0).max(), let c = pts.map(\.1).min(), let d = pts.map(\.1).max(), d - c >= 5, d - c <= 18, b - a >= 14 else { return nil }
        let w = b - a + 1
        return TagShape(w: w, h: d - c + 1, on: pts.map { ($0.1 - c) * w + $0.0 - a })
    }
    /// 名牌是 Arial 12 号：直接按字形表拼，不用先认准一次
    public static func make(_ name: String) -> TagShape? {
        guard name.count >= 3, let g = Glyphs.shared.shape(name, size: 12) else { return nil }
        return TagShape(w: g.w, h: g.h, on: g.on.map { $0.y * g.w + $0.x }.sorted())
    }
    /// 压在聊天框后面的名牌：白字变成固定的灰 (127,127,127)
    static func dimmed(_ c: (Int, Int, Int)) -> Bool { c.0 == c.1 && c.1 == c.2 && (124...130).contains(c.0) }
    /// 先找白的，没有再找聊天框后面变灰的
    public func find(_ im: CGImage, scale s: Int) -> Double? { find(im, scale: s, lit: Self.white) ?? find(im, scale: s, lit: Self.dimmed) }
    /// 在截图里找：九成笔画对上、笔画之间没有多余的亮点。返回中心的横向位置（0~1）
    func find(_ im: CGImage, scale s: Int, lit: ((Int, Int, Int)) -> Bool) -> Double? { spot(im, scale: s, lit: lit).map { Double($0.x) } }
    /// 中心的左右、上下位置（0~1）
    public func spot(_ im: CGImage, scale s: Int) -> CGPoint? { spot(im, scale: s, lit: Self.white) ?? spot(im, scale: s, lit: Self.dimmed) }
    func spot(_ im: CGImage, scale s: Int, lit: ((Int, Int, Int)) -> Bool) -> CGPoint? {
        guard let p = MiniMap.Pix(im), let first = on.first else { return nil }
        let W = p.w / s, H = p.h / s
        guard W > w, H > h else { return nil }
        var m = [Bool](repeating: false, count: W * H)
        for y in 0..<H { for x in 0..<W { m[y * W + x] = lit(p.rgb(x * s, y * s)) } }
        // 第一个点可能被挡住：拿三个分散的点当起点
        let seeds = [first, on[on.count / 2], on[on.count - 1]]
        var best: (n: Int, x: Int, y: Int)?
        var tried = Set<Int>()
        for y in 0..<H { for x in 0..<W where m[y * W + x] {
            for sd in seeds {
                let ox = x - sd % w, oy = y - sd / w
                guard ox >= 0, oy >= 0, ox + w <= W, oy + h <= H, tried.insert(oy * W + ox).inserted else { continue }
                var miss = 0, hit = 0
                for o in on { if m[(oy + o / w) * W + ox + o % w] { hit += 1 } else { miss += 1; if miss * 10 > on.count { break } } }
                guard miss * 10 <= on.count else { continue }
                var total = 0
                for yy in 0..<h { for xx in 0..<w where m[(oy + yy) * W + ox + xx] { total += 1 } }
                guard total - hit <= on.count / 5 else { continue }
                if best == nil || hit > best!.n { best = (hit, ox, oy) }
            }
        } }
        return best.map { CGPoint(x: (Double($0.x) + Double(w) / 2) / Double(W), y: (Double($0.y) + Double(h) / 2) / Double(H)) }
    }
}
