// 自己走图采集：只记“从哪张图的什么位置走到了哪张图”；和知识包（GuideMaps.mogu）合起来给带路用。
// 地名用屏幕上小地图标题的英文；位置只记在小地图里的比例。只看截图，不碰游戏。
import CoreGraphics
import Foundation

/// 一帧小地图
public struct MapSample: Sendable {
    public var titlePrint: Int                 // 标题文字的指纹
    public var me: CGPoint?                    // 黄点，画面里的点
    public var rings: [CGPoint]                // 蓝圈
    public var npcs: [CGPoint] = []            // 绿点（NPC）
    public var view: CGSize
    /// 小地图画面（不含边框、标题）在截图里的左上角（点）。在游戏小地图上画标记用
    public var origin: CGPoint = .zero
    public var pix: MiniPix? = nil
    /// 后台已经按形状对好的结果（哪张图、结果；nil = 对不上），不在主线程算
    public var hit: (k: String, h: MiniMatch.Hit?)? = nil
    public init(titlePrint: Int, me: CGPoint?, rings: [CGPoint], view: CGSize) { self.titlePrint = titlePrint; self.me = me; self.rings = rings; self.view = view }
}

public struct WalkedExit: Codable, Sendable, Equatable {
    public var to: String                      // 目标图的 key
    /// 是从蓝圈走过去的。false = 不在蓝圈上（暗门、自动传送点，也可能是坐车 / 回城 / 死亡）
    public var door: Bool
    public var fx: Double, fy: Double          // 离开时在小地图画面里的位置（0~1）
    public var n: Int
    /// 只有一头看到蓝圈（另一头滚动着没看全）；两个方向都走过就算门
    public var half: Bool? = nil
    /// 到了那边落在画面的哪里（左右比例）
    public var lx: Double? = nil
    /// 在整张小地图里的位置（点）；大图滚动时也准
    public var ax: Double? = nil, ay: Double? = nil
    /// 隐藏门（看不见蓝圈，要站上去按 ↑），知识包带的
    public var hid: Bool? = nil
    public init(to: String, door: Bool, fx: Double, fy: Double, n: Int, half: Bool? = nil, lx: Double? = nil) { self.to = to; self.door = door; self.fx = fx; self.fy = fy; self.n = n; self.half = half; self.lx = lx }
}
public struct Warp: Codable, Sendable, Equatable {
    public var ax: Double, ay: Double, tx: Double, ty: Double
    public var trap: Bool? = nil
    /// 迷宫里第几个（OSMS 传送点名字 t001、t002…）：按顺序走
    public var seq: Int? = nil
    public init(ax: Double, ay: Double, tx: Double, ty: Double, trap: Bool? = nil, seq: Int? = nil) { self.ax = ax; self.ay = ay; self.tx = tx; self.ty = ty; self.trap = trap; self.seq = seq }
    /// 传送点的名字（按入口坐标）；落脚点的名字按落点坐标
    public var id: String { "\(Int(ax.rounded())),\(Int(ay.rounded()))" }
    public var landing: String { "\(Int(tx.rounded())),\(Int(ty.rounded()))" }
}
public struct WalkedMap: Codable, Sendable, Equatable {
    public var street: String, name: String
    /// 同时看到过最多几个蓝圈（大图滚动时看不全，是“至少”）
    public var doors = 0
    public var exits: [WalkedExit] = []
    /// 整张小地图比画面宽多少、高多少（点）
    public var sx: Double? = nil, sy: Double? = nil
    /// 攻略资料里才有：整张图多高（小地图点，1:16）、回城卷回到哪个城（图 key）
    public var h: Double? = nil, town: String? = nil
    /// 整张小地图的宽、高（点，知识包量的小地图图片尺寸）。旧版没有
    public var w: Double? = nil, mh: Double? = nil
    /// 图内传送点（知识包带的，OSMS）：站在 (ax, ay) 按 ↑ 传到 (tx, ty)；trap = 迷宫里按错送回起点的
    public var warps: [Warp]? = nil
    /// 自己走通过的图内传送顺序：“起点>传送点”“落脚点>传送点”（Warp.id），带路优先走这些
    public var warpPaths: [String]? = nil
    /// 攻略资料里才有：是不是城镇、这张图最多同时刷几只怪、刷怪快慢（OSMS mob_capacity / mob_rate）
    public var isTown: Bool? = nil, cap: Int? = nil, rate: Double? = nil
    /// 知识包才有：OSMS 整图渲染的文件名（https://osmsdataexplorer.com/data/maps/<img>.webp），app 下到本机当导航小地图的底图
    public var img: String? = nil
    /// 知识包才有：OSMS 小地图原图的编号（https://osmsdataexplorer.com/data/current/images/maps/<mm>.png）。
    /// 游戏小地图窗口就是它 1:1 截的一块：拿窗口那块去原图上找 = 自己在整图的绝对位置（MiniMatch）
    public var mm: String? = nil
    /// 知识包才有：这张图没有小地图（OSMS 没有 minimap_url，游戏里小地图只剩一行“街道 : 图名”，按 + 也展不开；商店、图书馆这类室内图）
    public var noMini: Bool? = nil
    /// 走通的门：同一目标图算一个
    public var walked: Int { exits.filter(\.door).count }
    public init(street: String, name: String) { self.street = street; self.name = name }
}

extension MiniMap {
    /// 从含小地图的截图里取一帧；title：标题文字那块（像素）
    public static func sample(_ im: CGImage, scale s: Int, title: CGRect) -> MapSample? {
        guard let p = Pix(im), let c = canvas(p, s) else { return nil }
        let S = Double(s)
        let me = dots(p, c, s, minArea: 6, maxArea: 70, yellow).filter { $0.n >= 10 * s * s }.min { abs($0.n - 24 * s * s) < abs($1.n - 24 * s * s) }
        let rings = rings(p, c, s).map { CGPoint(x: ($0.0 - c.minX) / S, y: ($0.1 - c.minY) / S) }
        var h = 5381
        let t = title.intersection(CGRect(x: 0, y: 0, width: p.w, height: p.h))
        guard !t.isNull else { return nil }
        for y in Int(t.minY)..<Int(t.maxY) { for x in Int(t.minX)..<Int(t.maxX) {
            let k = p.rgb(x, y)
            h = (h &* 33) &+ (k.0 > 215 ? 1 : 0)
        } }
        let W = Int(c.width) / s, H = Int(c.height) / s
        var v = [UInt16](repeating: 0, count: max(0, W * H)), l = [UInt8](repeating: 0, count: max(0, W * H))
        if W > 0, H > 0 { for y in 0..<H { for x in 0..<W {
            let k = p.rgb(min(p.w - 1, Int(c.minX) + x * s), min(p.h - 1, Int(c.minY) + y * s))
            v[y * W + x] = UInt16((k.0 >> 4) << 8 | (k.1 >> 4) << 4 | k.2 >> 4)
            l[y * W + x] = MiniMatch.lum8(k.0, k.1, k.2)
        } } }
        var out = MapSample(titlePrint: h, me: me.map { CGPoint(x: ($0.x - c.minX) / S, y: ($0.y - c.minY) / S) }, rings: rings, view: CGSize(width: c.width / S, height: c.height / S))
        out.npcs = dots(p, c, s, minArea: 6, maxArea: 70, green).filter { $0.n >= 8 * s * s }.map { CGPoint(x: ($0.x - c.minX) / S, y: ($0.y - c.minY) / S) }
        out.pix = MiniPix(w: W, h: H, v: v, l: l)
        out.origin = CGPoint(x: c.minX / S, y: c.minY / S)
        return out
    }
}

extension MiniMap {
    /// 标题识别前：白字挑出来变成白底黑字，四周留白（字贴着右边时末尾的 I 会读丢）
    public static func titleImage(_ im: CGImage, rect: CGRect) -> CGImage? {
        guard let c = im.cropping(to: rect.integral), let p = Pix(c) else { return nil }
        let pad = 24, w = p.w + pad * 2, h = p.h + pad * 2
        var out = [UInt8](repeating: 255, count: w * h)
        for y in 0..<p.h { for x in 0..<p.w {
            // 底色 (156,187,205)、字是白的、字的阴影是灰蓝的：红色通道最分得开
            let r = p.rgb(x, y).0
            out[(y + pad) * w + x + pad] = UInt8(255 - min(255, max(0, (r - 170) * 255 / 70)))
        } }
        guard let d = CGDataProvider(data: Data(out) as CFData) else { return nil }
        return CGImage(width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 8, bytesPerRow: w, space: CGColorSpaceCreateDeviceGray(),
                       bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.none.rawValue), provider: d, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
    }
}

public final class MapCollector {
    public private(set) var maps: [String: WalkedMap]
    public private(set) var current: String?
    private var titles: [Int: String] = [:]                  // 指纹 → 图
    private var reading: (print: Int, key: String)?          // 新标题第一次读到的
    private var recent: [(t: Date, s: MapSample)] = []       // 这张图最近几帧
    private var entering: [(t: Date, s: MapSample)] = []     // 标题变了、还没认出名字时的帧
    private var edge: (from: String, to: String, me: CGPoint, view: CGSize, fromRing: Bool, entry: CGPoint?, t: Date)?
    /// 现在在整张图的哪里
    private var track: MapTrack?
    public private(set) var spot: (x: Double?, y: Double?)?
    private var hintSx: (k: String, v: Double)?
    /// 刚自己走出来的“多出多少”和资料推的（日志用，看资料准不准）
    public var learnedSx: (k: String, v: Double, hint: Double?)?
    private var edgeSpot: (x: Double?, y: Double?)?
    /// 资料里整张小地图有多宽（点）：图比画面宽时先用它算“比画面多出多少”，不用等走到两头（自己走出来的优先）
    public var widths: [String: Double] = [:]
    /// 资料里整张小地图有多高（点）：上下会滚的图先用它算“比画面多出多少”（2026-11-27 Perion 高度一直读不出，门在上一层被说成“到了”）
    public var heights: [String: Double] = [:]
    /// 资料里每张图看得见的门（蓝圈）在整张小地图上的位置：画面里的蓝圈和它对上，就直接知道画面在整张图的哪里
    public var doorSpots: [String: [CGPoint]] = [:]
    /// 资料里每张图 NPC 的整图位置（小地图上的绿点）
    public var npcSpots: [String: [CGPoint]] = [:]
    /// 图内传送点（知识包）：认出自己用了哪个（位置一下跳到落脚点），记进 warpPaths
    public var warpSpots: [String: [Warp]] = [:]
    private var lastSpot: (k: String, x: Double, y: Double, t: Date)?
    private var lastLanding: (k: String, id: String)?
    /// 刚用了哪个传送点（日志、存盘用），用过就清
    public var warpUsed: (k: String, id: String, path: String, trap: Bool)?
    /// 这次进图后迷宫走到第几个了（用过的最大编号；踩了陷阱回起点清掉）
    public private(set) var mazeDone: (k: String, seq: Int)?
    /// 不知道走到第几个时推一次就记住（别跟着脚步来回换目标，2026-11-28 用户走动时箭头左、下、右下来回跳），用了传送点再按真的改
    public func guessMaze(_ k: String, done n: Int) { if mazeDone?.k != k || mazeDone == nil { mazeDone = (k, n) } }
    private func noteWarp(_ k: String, _ r: (x: Double?, y: Double?)?) {
        guard let x = r?.x, let y = r?.y else { return }
        defer { lastSpot = (k, x, y, Date()) }
        guard let l = lastSpot, l.k == k, Date().timeIntervalSince(l.t) < 2.5, hypot(x - l.x, y - l.y) > 20,
              let w = (warpSpots[k] ?? []).first(where: { abs($0.ax - l.x) <= 8 && abs($0.ay - l.y) <= 8 && abs($0.tx - x) <= 10 && abs($0.ty - y) <= 10 }) else { return }
        let path = (lastLanding?.k == k ? lastLanding!.id : "起点") + ">" + w.id
        if w.trap != true {
            var p = maps[k]?.warpPaths ?? []
            if !p.contains(path) { p.append(path); maps[k]?.warpPaths = Array(p.suffix(60)) }
            lastLanding = (k, w.landing)
            if let n = w.seq { mazeDone = (k, n) }
        } else { lastLanding = nil; mazeDone = nil }
        warpUsed = (k, w.id, path, w.trap == true)
    }
    /// 最近一次用蓝圈对上的（日志用）
    public private(set) var anchored: (k: String, dx: Double, dy: Double, n: Int)?

    /// 画面里的蓝圈 → 资料里的门：找一个平移，让最多的蓝圈落在门上（4 点以内）。
    /// 至少对上 2 个才算；这张图只有 1 扇门、画面里也只有 1 个蓝圈时 1 个也算。两种平移一样好、差得远就不猜
    /// 绿点（NPC）也一样：蓝圈只能对门、绿点只能对 NPC，两种一起算对上几个
    public static func anchor(rings: [CGPoint], doors: [CGPoint], greens: [CGPoint] = [], npcs: [CGPoint] = []) -> CGPoint? {
        let pairs = [(rings, doors), (greens, npcs)].filter { !$0.0.isEmpty && !$0.1.isEmpty }
        guard !pairs.isEmpty else { return nil }
        var cands: [(o: CGPoint, n: Int, err: Double)] = []
        for (seen, ref) in pairs { for r in seen { for d in ref {
            let o = CGPoint(x: d.x - r.x, y: d.y - r.y)
            var n = 0, err = 0.0
            for (s2, r2) in pairs { for q in s2 {
                let e = r2.map { hypot(q.x + o.x - $0.x, q.y + o.y - $0.y) }.min() ?? 99
                if e <= 4 { n += 1; err += e }
            } }
            cands.append((o, n, err))
        } } }
        guard let best = cands.max(by: { ($0.n, -$0.err) < ($1.n, -$1.err) }) else { return nil }
        let seenAll = pairs.map(\.0.count).reduce(0, +), refAll = pairs.map(\.1.count).reduce(0, +)
        let need = seenAll == 1 && refAll == 1 ? 1 : 2
        guard best.n >= need else { return nil }
        if cands.contains(where: { $0.n == best.n && hypot($0.o.x - best.o.x, $0.o.y - best.o.y) > 6 }) { return nil }
        return best.o
    }
    private var hintSy: (k: String, v: Double)?
    /// 小地图原图（按图 key 给，app 从本机读）：有就每帧按形状对出绝对位置（MiniMatch）
    public var miniRef: ((String) -> MiniMatch.Ref?)?
    private var lastHit: (k: String, ox: Int, oy: Int)?
    /// 后台对形状用：上次对上的位置（只在附近找）
    public var nearHit: (k: String, ox: Int, oy: Int)? { lastHit }
    /// 最近一次对上的时间（标记只在刚对上时画，免得标错）
    public private(set) var hitAt = Date.distantPast
    /// 整图位置（资料坐标）→ 小地图画面里的点。只在这张图刚对上过（2 秒内）时给
    public func toMini(_ k: String, x: Double, y: Double) -> CGPoint? {
        let c = calibration(k)
        if let h = lastHit, h.k == k, Date().timeIntervalSince(hitAt) < 2 { return CGPoint(x: x - c.x - Double(h.ox), y: y - c.y - Double(h.oy)) }
        // 没按形状对上（暗图）：用别的办法知道的位置倒推窗口偏移（自己的整图位置 − 黄点在窗口里的位置）
        if let o = viewOff, o.k == k, Date().timeIntervalSince(o.t) < 2 { return CGPoint(x: x - o.x, y: y - o.y) }
        return nil
    }
    /// 不是按形状对出来的位置（蓝圈、绿点、进门、接着推）倒推的窗口偏移：整图位置 − 黄点在窗口里的位置
    private var viewOff: (k: String, x: Double, y: Double, t: Date)?
    /// 自己核对准不准（2026-11-30 用户：先证明能准确定位）：
    /// 对上位置时，小地图上看到的蓝圈 → 整图位置，和资料里最近的门差多少（累计平均、最大）
    public private(set) var ringCheck: (n: Int, sx: Double, sy: Double, max: Double) = (0, 0, 0, 0)
    /// 小地图原图坐标 → 资料坐标要加多少（每张图自己量：看得见的蓝圈、绿点对资料里的门、NPC）。
    /// 两套坐标原点不一样、图标又画在点的上方，The Forest North of Ellinia 量出来稳定差 (3.2, 10.4) 格（2026-11-30）。
    /// 量过的图用自己的；没量过的用量过的平均（一张都没有时先用 (3, 10)）
    public var calib: [String: (sx: Double, sy: Double, n: Int)] = [:]
    public func calibration(_ k: String) -> (x: Double, y: Double) {
        if let c = calib[k], c.n >= 3 { return (c.sx / Double(c.n), c.sy / Double(c.n)) }
        let all = calib.values.filter { $0.n >= 3 }
        guard !all.isEmpty else { return (3, 10) }
        return (all.map { $0.sx / Double($0.n) }.reduce(0, +) / Double(all.count), all.map { $0.sy / Double($0.n) }.reduce(0, +) / Double(all.count))
    }
    /// 进门换图时：离开前最后算的自己位置，和资料里那扇门差多少（日志用，用过就清）
    public var exitCheck: (from: String, to: String, dx: Double, dy: Double, age: Double)?
    private var lastSpotAt: (k: String, x: Double, y: Double, t: Date)?
    /// 按形状对的结果（日志用）：对上了几次、没对上几次、最近一次
    public private(set) var matchStats: (k: String, ok: Int, miss: Int, last: MiniMatch.Hit?) = ("", 0, 0, nil)
    /// 刚从哪张图进来（进图后第一次看到黄点时按门校准位置）
    private var arrival: (k: String, from: String, t: Date)?
    /// 最近一次按进来的门校准（日志用）
    public var pinned: (k: String, from: String, x: Double, y: Double, was: (x: Double?, y: Double?)?)?
    /// 新图里通回上一张图的门（只有一扇才算，几扇分不清就不校准）
    public func arrivalDoor(_ k: String, from: String) -> (x: Double, y: Double)? {
        let ds = (links[k] ?? []).filter { $0.to == from }.compactMap { e in e.ax.flatMap { x in e.ay.map { (x: x, y: $0) } } }
        return ds.count == 1 ? ds[0] : nil
    }
    private func follow(_ k: String, _ s: MapSample) {
        if track == nil {
            let hint = widths[k].map { max(0, $0 - Double(s.view.width)) }
            let hintY = heights[k].map { max(0, $0 - Double(s.view.height)) }
            track = MapTrack(sx: maps[k]?.sx ?? hint, sy: maps[k]?.sy ?? hintY, w: widths[k], h: heights[k])
            if maps[k]?.sx == nil, let h = hint { hintSx = (k, h) } else { hintSx = nil }
            if maps[k]?.sy == nil, let h = hintY { hintSy = (k, h) } else { hintSy = nil }
        }
        var r = track!.feed(s)
        // 按形状对：小地图窗口那块在原图上的位置 = 绝对位置，最准，有就用它，并把滚动推算对齐（对不上时接着推）
        if matchStats.k != k { matchStats = (k, 0, 0, nil) }
        if let got = s.hit, got.k == k, let m = s.me {
            if let h = got.h {
                lastHit = (k, h.ox, h.oy); hitAt = Date()
                // 先量这张图的偏差：看得见的蓝圈对资料里的门、绿点对 NPC（20 格以内最近的）
                func learn(_ seen: [CGPoint], _ refs: [CGPoint]) {
                    for g in seen {
                        let x = Double(g.x) + Double(h.ox), y = Double(g.y) + Double(h.oy)
                        guard let d = refs.min(by: { hypot(Double($0.x) - x, Double($0.y) - y) < hypot(Double($1.x) - x, Double($1.y) - y) }) else { continue }
                        let c = calibration(k)
                        // 和现在的修正差太多的（多半是别的东西）不要
                        guard hypot(Double(d.x) - x - c.x, Double(d.y) - y - c.y) < 8 || calib[k] == nil && hypot(Double(d.x) - x, Double(d.y) - y) < 20 else { continue }
                        var v = calib[k] ?? (0, 0, 0)
                        if v.n >= 200 { v = (v.sx / 2, v.sy / 2, v.n / 2) }
                        v.sx += Double(d.x) - x; v.sy += Double(d.y) - y; v.n += 1
                        calib[k] = v
                    }
                }
                learn(s.rings, doorSpots[k] ?? []); learn(s.npcs, npcSpots[k] ?? [])
                let c = calibration(k)
                r = (Double(m.x) + Double(h.ox) + c.x, Double(m.y) + Double(h.oy) + c.y)
                track!.pin(x: r!.x!, y: r!.y!, me: m)
                matchStats.ok += 1; matchStats.last = h
                spot = r; arrival = nil
                lastSpotAt = (k, r!.x!, r!.y!, Date())
                // 蓝圈落在资料里的门上吗（只看 8 格以内最近的那扇，远的多半是没认出的别的东西）
                for g in s.rings {
                    let x = Double(g.x) + Double(h.ox) + c.x, y = Double(g.y) + Double(h.oy) + c.y
                    if let d = (doorSpots[k] ?? []).min(by: { hypot(Double($0.x) - x, Double($0.y) - y) < hypot(Double($1.x) - x, Double($1.y) - y) }) {
                        let dx = x - Double(d.x), dy = y - Double(d.y), e = hypot(dx, dy)
                        if e < 20 { ringCheck.n += 1; ringCheck.sx += dx; ringCheck.sy += dy; ringCheck.max = max(ringCheck.max, e) }
                    }
                }
                noteWarp(k, r)
                return
            }
            matchStats.miss += 1
        }
        // 蓝圈对上资料里的门：画面在整张图的哪里是直接看出来的，比按滚动推的准（2026-11-27 Perion 推成最上层，实际在中间层）
        if let m = s.me, let o = Self.anchor(rings: s.rings, doors: doorSpots[k] ?? [], greens: s.npcs, npcs: npcSpots[k] ?? []) {
            r = (Double(m.x + o.x), Double(m.y + o.y))
            anchored = (k, Double(o.x), Double(o.y), s.rings.count + s.npcs.count)
            // 对上了就记住：之后接着按滚动推（以前下一帧又被滚动推的盖回去，2026-11-30 对出 361 下一秒变回 49）
            track!.pin(x: r!.x!, y: r!.y!, me: m)
        }
        // 刚从门进来：站在通回去的那扇门口，按它校准（蓝圈对上了就不用）
        if let a = arrival, a.k == k, Date().timeIntervalSince(a.t) < 6, anchored?.k != k || s.rings.isEmpty, let m = s.me, let d = arrivalDoor(k, from: a.from) {
            track!.pin(x: d.x, y: d.y, me: m)
            pinned = (k, a.from, d.x, d.y, r); arrival = nil
            r = (d.x, d.y)
        } else if let a = arrival, a.k != k || Date().timeIntervalSince(a.t) >= 6 { arrival = nil }
        // 黄点这一下没看到：滚动照样记着，位置用上一次的会错，先空着
        spot = r
        if let m = s.me, let x = r?.x, let y = r?.y { viewOff = (k, x - Double(m.x), y - Double(m.y), Date()) }
        noteWarp(k, r)
        // 只用资料推的、还没自己走出来：不存（存下的要是两头走过算出来的）
        if let v = track!.x.spare, hintSx?.k != k || abs(hintSx!.v - v) > 0.01, maps[k]?.sx.map({ abs($0 - v) > 3 }) ?? true { maps[k]?.sx = v; learnedSx = (k, v, hintSx?.k == k ? hintSx?.v : nil) }
        if let v = track!.y.spare, hintSy?.k != k || abs(hintSy!.v - v) > 0.01, maps[k]?.sy.map({ abs($0 - v) > 3 }) ?? true { maps[k]?.sy = v }
    }

    public init(maps: [String: WalkedMap] = [:]) { self.maps = maps; mergeGarbled() }
    /// 地名、街道都认花了几个字母（Kerning City / Cining City，Victoria Road / C toria Road）；编号必须一样
    static func garbled(_ a: WalkedMap, _ b: WalkedMap) -> Bool {
        let x = NavDB.norm(a.name), y = NavDB.norm(b.name), p = NavDB.norm(a.street), q = NavDB.norm(b.street)
        guard NavDB.roman(a.name) == NavDB.roman(b.name), min(x.count, y.count) >= 8, a.name != b.name || a.street != b.street else { return false }
        return Fuzzy.distance(x, y, limit: 3) <= 3 && Fuzzy.distance(p, q, limit: 3) <= 3
    }
    /// 以前存下的认残的：两张名字像、“门”两头位置一模一样（人没动，是标题认花了）
    private func mergeGarbled() {
        for k in maps.keys.sorted() {
            guard let m = maps[k] else { continue }
            for e in m.exits {
                guard let o = maps[e.to], e.to != k, let lx = e.lx, abs(lx - e.fx) < 0.005, Self.garbled(m, o) else { continue }
                let bad = (m.exits.count, m.name.count) >= (o.exits.count, o.name.count) ? e.to : k, good = bad == k ? e.to : k
                maps[bad] = nil
                for j in maps.keys {
                    for i in maps[j]!.exits.indices where maps[j]!.exits[i].to == bad { maps[j]!.exits[i].to = good }
                    maps[j]!.exits.removeAll { $0.to == j }
                }
                break
            }
        }
    }

    /// 标题识别出的两行 → (街道, 地名)。不像标题返回 nil
    public static func parseTitle(_ lines: [OCRLine]) -> (street: String, name: String)? {
        let l = lines.sorted { $0.minY < $1.minY }.map { $0.text.trimmingCharacters(in: .whitespaces) }.filter { $0.filter(\.isLetter).count >= 3 }
        guard l.count == 2, l[1].filter(\.isLetter).count >= 4 else { return nil }
        // 末尾编号的 I 常认成 ! l 1 |
        var name = l[1]
        if let r = name.range(of: "\\s[Il1!|]{1,3}$", options: .regularExpression) { name.replaceSubrange(r, with: " " + String(repeating: "I", count: name[r].count - 1)) }
        return (l[0], name)
    }
    public static func key(_ street: String, _ name: String) -> String { String(NavDB.norm(street)) + "|" + String(NavDB.norm(name)) + "|" + NavDB.roman(name) }

    /// 导入资料（攻略整理的地图连接、朋友的 .mogu）里的图：key → (街道, 地名)。认花的标题按它纠正
    public var reference: [String: (street: String, name: String)] = [:]
    /// 资料里每张图的门通到哪几张（标题认得太花时，只在上一张图的邻居里挑）
    public var links: [String: [WalkedExit]] = [:]
    /// 离开上一张图时站在哪个门上：资料里这个门通到哪张，新图就是哪张（不靠认字）
    public static func viaDoor(x: Double?, y: Double?, exits: [WalkedExit]) -> String? {
        guard let x else { return nil }
        let near = exits.compactMap { e -> (String, Double)? in
            guard let ax = e.ax else { return nil }
            return (e.to, abs(x - ax) + (y != nil && e.ay != nil ? abs(y! - e.ay!) : 0))
        }.sorted { $0.1 < $1.1 }
        guard let b = near.first, b.1 < 20 else { return nil }
        // 两个不同的门都差不多近：不猜
        if let s = near.dropFirst().first(where: { $0.0 != b.0 }), s.1 < b.1 + 15 { return nil }
        return b.0
    }
    /// 系统识别坏了退到快速识别时，小地图标题认成 “virtorirori|tiipforpstestofhpripsys”（2026-11-29）。
    /// 刚从认得的图出来：新图只能是它的邻居（资料里的门 + 自己走过的门），在邻居里挑最像的；要明显比第二像的好才算
    public static func nearest(street: String, name: String, among cands: [String], ref: [String: (street: String, name: String)]) -> String? {
        let n = NavDB.norm(name), st = NavDB.norm(street)
        guard n.count >= 6 else { return nil }
        let scored = cands.compactMap { k -> (String, Double)? in
            guard let m = ref[k] else { return nil }
            let mn = NavDB.norm(m.name), ms = NavDB.norm(m.street)
            let d = Double(Fuzzy.distance(n, mn, limit: 40)) / Double(max(n.count, mn.count))
            let ds = Double(Fuzzy.distance(st, ms, limit: 30)) / Double(max(1, max(st.count, ms.count)))
            return (k, d + ds * 0.3)
        }.sorted { $0.1 < $1.1 }
        guard let b = scored.first, b.1 < 0.55 else { return nil }
        if scored.count > 1, scored[1].1 - b.1 < 0.12 { return nil }
        return b.0
    }
    /// 认花的标题 → 资料里的图：地名差不多（长名字最多错 3 个字母）、末尾编号一模一样；街道也对得上的优先；两张不同名的一样像就不猜
    /// 最近一次按邻居猜的（给日志）：读到的 → 猜成的图
    public var guessed: (read: String, key: String)?
    public static func snap(street: String, name: String, in ref: [String: (street: String, name: String)]) -> String? {
        let n = NavDB.norm(name), r = NavDB.roman(name), st = NavDB.norm(street)
        guard n.count >= 4 else { return nil }
        var best: [String] = [], bestD = Int.max
        for (k, m) in ref where NavDB.roman(m.name) == r {
            let mn = NavDB.norm(m.name)
            let allowed = max(0, min(3, mn.count / 6))
            guard mn.count >= 4, abs(mn.count - n.count) <= allowed else { continue }
            var d = mn == n ? 0 : Fuzzy.distance(n, mn, limit: allowed)
            guard d <= allowed else { continue }
            d = d * 10 + (Fuzzy.distance(st, NavDB.norm(m.street), limit: 3) <= 3 ? 0 : 5)
            if d < bestD { bestD = d; best = [k] } else if d == bestD { best.append(k) }
        }
        guard !best.isEmpty, Set(best.map { ref[$0]!.name }).count == 1 else { return nil }
        return best.sorted().first
    }
    /// 自己没走过、但资料里有：换成资料里的写法
    private func fromReference(_ street: String, _ name: String) -> (String, String, String)? {
        if let k = Self.snap(street: street, name: name, in: reference), let m = reference[k] { return (k, m.street, m.name) }
        guard let k = Self.prefixSnap(street: street, name: name, in: reference), let m = reference[k] else { return nil }
        return (k, m.street, m.name)
    }
    /// 室内一行标题后面粘了几个字（右边 WORLD 按钮、鼠标）：“Magic LibraryworLo” → 资料里的 Magic Library（2026-11-30 被当成新图，带路说连不到）。
    /// 同一条街、资料里的图名是读到的开头、多出来的不超过 10 个字母；几张都对得上取最长的
    public static func prefixSnap(street: String, name: String, in ref: [String: (street: String, name: String)]) -> String? {
        let n = String(NavDB.norm(name)), st = String(NavDB.norm(street))
        let c = ref.filter { k, m in
            let mn = String(NavDB.norm(m.name))
            return mn.count >= 4 && n.hasPrefix(mn) && n.count - mn.count <= 10 && n.count > mn.count
                && Fuzzy.distance(NavDB.norm(m.street), Array(st), limit: 5) <= 2
        }
        return c.max { (NavDB.norm($0.value.name).count, $1.key) < (NavDB.norm($1.value.name).count, $0.key) }?.key
    }

    /// 新标题要不要识别
    public func needsTitle(_ s: MapSample) -> Bool { titles[s.titlePrint] == nil }

    /// 识别出一个标题。连续两次读到一样的才算（挡住一半的残句不会稳定）
    public func setTitle(_ print: Int, street: String, name: String) {
        guard titles[print] == nil else { return }
        var k = Self.key(street, name)
        // 地名一模一样、街道差得不多（街道认花了：Dungeon → uoabung）：同一张。街道完全是另一个的（同名不同图）不并
        if maps[k] == nil, let same = maps.first(where: { String(NavDB.norm($0.value.name)) == String(NavDB.norm(name)) && NavDB.roman($0.value.name) == NavDB.roman(name)
            && Fuzzy.distance(NavDB.norm($0.value.street), NavDB.norm(street), limit: 5) <= max(2, NavDB.norm(street).count * 3 / 5) }) { k = same.key }
        // 和见过的只差一个字母：同一张（编号必须一样）
        if maps[k] == nil, let same = maps.keys.filter({ o in o.split(separator: "|", omittingEmptySubsequences: false).last == k.split(separator: "|", omittingEmptySubsequences: false).last && k.count >= 12 && Fuzzy.distance(Array(o), Array(k), limit: 1) <= 1 }).first { k = same }
        var street = street, name = name
        if maps[k] == nil, let f = fromReference(street, name) { (k, street, name) = f }
        // 还是认不出：在上一张图的邻居里挑最像的（读一次就算，邻居就那几张）
        if maps[k] == nil, reference[k] == nil, let c = current {
            let exits = (links[c] ?? []) + (maps[c]?.exits ?? [])
            let byDoor = Self.viaDoor(x: spot?.x ?? nil, y: spot?.y ?? nil, exits: exits)
            let cands = Array(Set(exits.map(\.to)).subtracting([c]))
            if let g = byDoor ?? Self.nearest(street: street, name: name, among: cands, ref: reference.merging(maps.mapValues { ($0.street, $0.name) }) { a, _ in a }),
               let m = reference[g] ?? maps[g].map({ ($0.street, $0.name) }) {
                guessed = (name + (byDoor != nil ? "（从门的位置认出）" : "（按字最像）"), g); (k, street, name) = (g, m.0, m.1)
            }
        }
        // 认得的图（走过的、资料里有的）读一次就算，换图快；没见过的新名字要连着两次一样（挡住一半的残名不会稳定）
        let known = maps[k] != nil || reference[k] != nil
        guard known || reading?.print == print && reading?.key == k else { reading = (print, k); return }
        reading = nil
        titles[print] = k
        if titles.count > 400 { titles = [print: k] }
        if maps[k] == nil { maps[k] = WalkedMap(street: street, name: name) }
    }

    /// 每帧调用。有新东西返回 true
    @discardableResult
    public func feed(_ s: MapSample, at t: Date = Date()) -> Bool {
        guard let k = titles[s.titlePrint] else {
            // 名字还没认出来：留着，认出来再算进去。被挡住时的乱标题也走这里，最多留 20 帧
            entering.append((t, s)); if entering.count > 20 { entering.removeFirst() }
            return false
        }
        var changed = false
        if k != current {
            // 标题读短了（被挡住、还没画完：“The Forest North of I”）：前后脚变成更长的名字、人没动 = 同一张图
            if let c = current, let last = recent.last, t.timeIntervalSince(last.t) < 6, let a = last.s.me, let b = s.me, abs(a.x - b.x) < 12, abs(a.y - b.y) < 12,
               last.s.view == s.view, let m0 = maps[c], let m1 = maps[k], m0.street == m1.street && (Self.cut(m0.name, m1.name) || Self.cut(m1.name, m0.name)) || Self.garbled(m0, m1) {
                let short = Self.garbled(m0, m1) ? (m0.exits.count >= m1.exits.count && m0.name.count >= m1.name.count ? k : c) : Self.cut(m0.name, m1.name) ? c : k, long = short == c ? k : c
                for (p, v) in titles where v == short { titles[p] = long }
                if let sm = maps[short] {
                    maps[long]!.doors = max(maps[long]!.doors, sm.doors)
                    for x in sm.exits where x.to != long && !maps[long]!.exits.contains(where: { $0.to == x.to }) { maps[long]!.exits.append(x) }
                }
                maps[short] = nil
                for key in maps.keys { for i in maps[key]!.exits.indices where maps[key]!.exits[i].to == short { maps[key]!.exits[i].to = long } }
                if let e = edge { edge = (e.from == short ? long : e.from, e.to == short ? long : e.to, e.me, e.view, e.fromRing, e.entry, e.t) }
                current = long; entering = []; follow(long, s)
                recent.append((t, s))
                return true
            }
            let first = entering.first { titles[$0.s.titlePrint] == k } ?? (t, s)
            finishEdge()
            // 上一张图最后一帧 → 这张图第一帧，隔得太久（关过小地图、切出去过）就不算
            if let from = current, let last = recent.last, let me = last.s.me, first.t.timeIntervalSince(last.t) < 8 {
                edge = (from, k, me, last.s.view, Self.near(me, recent.suffix(30).flatMap(\.s.rings)), first.s.me, first.t)
            }
            // 进门换图：离开前最后的位置应该就在那扇门上
            if let c = current, let l = lastSpotAt, l.k == c, let d = (links[c] ?? []).first(where: { $0.to == k && $0.ax != nil && $0.ay != nil }) {
                exitCheck = (c, k, l.x - d.ax!, l.y - d.ay!, t.timeIntervalSince(l.t))
            }
            edgeSpot = spot; track = nil; spot = nil
            arrival = current.map { (k, $0, t) }
            current = k; recent = []; changed = true
        }
        entering = []
        recent.append((t, s)); if recent.count > 40 { recent.removeFirst() }
        follow(k, s)
        if s.rings.count > maps[k]!.doors, s.rings.count <= 12 { maps[k]!.doors = s.rings.count; changed = true }
        if let e = edge, t.timeIntervalSince(e.t) > 3 { changed = finishEdge() || changed }
        return changed
    }

    /// 室内图小地图收起时只有一行标题（“Victoria Road : Kerning City Pharmacy”）：认出来就算换了图（门不记，攻略资料里有）。换了返回 true
    @discardableResult
    /// 室内一行标题读到的是不是资料里（或自己走过）的图。资料有全部地图的名字（OSMS），对不上的多半是读花了（按钮、鼠标挡住）
    public func knows(street: String, name: String) -> Bool {
        reference.isEmpty || maps[Self.key(street, name)] != nil || reference[Self.key(street, name)] != nil
            || Self.snap(street: street, name: name, in: reference) != nil || Self.prefixSnap(street: street, name: name, in: reference) != nil
    }
    public func enterTitle(street: String, name: String) -> Bool {
        var k = Self.key(street, name), street = street, name = name
        if maps[k] == nil, let f = fromReference(street, name) { (k, street, name) = f }
        // 还是认不出：在上一张图的邻居里挑最像的（读一次就算，邻居就那几张）
        if maps[k] == nil, reference[k] == nil, let c = current {
            let exits = (links[c] ?? []) + (maps[c]?.exits ?? [])
            let byDoor = Self.viaDoor(x: spot?.x ?? nil, y: spot?.y ?? nil, exits: exits)
            let cands = Array(Set(exits.map(\.to)).subtracting([c]))
            if let g = byDoor ?? Self.nearest(street: street, name: name, among: cands, ref: reference.merging(maps.mapValues { ($0.street, $0.name) }) { a, _ in a }),
               let m = reference[g] ?? maps[g].map({ ($0.street, $0.name) }) {
                guessed = (name + (byDoor != nil ? "（从门的位置认出）" : "（按字最像）"), g); (k, street, name) = (g, m.0, m.1)
            }
        }
        if maps[k] == nil { maps[k] = WalkedMap(street: street, name: name) }
        guard k != current else { return false }
        finishEdge()
        arrival = current.map { (k, $0, Date()) }
        current = k; recent = []; entering = []; edge = nil; track = nil; spot = nil; mazeDone = nil; lastLanding = nil
        return true
    }
    /// 街道名比较用的写法（大小写、空格、认错的 l/1 不管）
    public static func streetKey(_ s: String) -> String { String(NavDB.norm(s)) }
    /// 一行标题 → (街道, 地名)。要有冒号；两边都要像名字
    /// 室内一行标题：右边是 −、+、WORLD 三个按钮。找到 WORLD（一段 ≥24 点的连续橙色），往左让出 30 点（−、+ 两个按钮），
    /// 返回文字到哪为止（像素）。只识别这左边的白框，按钮上的字就不会粘到图名后面（用户 2026-11-30 提的）
    public static func titleTextEnd(_ im: CGImage, scale: Int) -> Int? {
        let w = im.width, h = min(im.height, 40 * scale)
        guard w > 0, h > 0, let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        // 只看最上面 40 点（左上原点）
        c.draw(im, in: CGRect(x: 0, y: h - im.height, width: im.width, height: im.height))
        guard let d = c.data?.assumingMemoryBound(to: UInt8.self) else { return nil }
        var best: Int?
        for y in 0..<h {
            var run = 0
            for x in 0..<w {
                let i = (y * w + x) * 4
                let r = Int(d[i]), g = Int(d[i + 1]), b = Int(d[i + 2])
                if r > 200 && g > 120 && g < 200 && b < 90 { run += 1 } else { run = 0 }
                if run >= 24 * scale { let x0 = x - run + 1; best = min(best ?? x0, x0); break }
            }
        }
        guard let x0 = best else { return nil }
        let end = x0 - 30 * scale
        return end > 40 * scale ? end : nil
    }

    public static func oneLine(_ s: String) -> (street: String, name: String)? {
        // 标题右边的 WORLD 按钮常被读进来粘在图名后面（“Magic LibraryworLo”“The Circulation Desk BoworLo”）：去掉
        let s = s.replacingOccurrences(of: "(\\s+\\S{0,3})?[wW][oO0][rR][lLiI1|][dDoO0]\\S*\\s*$", with: "", options: .regularExpression)
            // 左边白框的边线常被读成“(”“|”“[”粘在最前面：“(Victoria Road : Magic Library”（2026-11-30 因此一直认不出图书馆）
            .replacingOccurrences(of: "^[^A-Za-z0-9]+", with: "", options: .regularExpression)
        let p = s.split(separator: ":", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
        guard p.count == 2, p.allSatisfy({ $0.filter(\.isLetter).count >= 4 && $0.first?.isUppercase == true && $0.count <= 40 && $0.contains(where: \.isLowercase) && $0.range(of: "^[A-Za-z0-9'’ .,()<>&-]+$", options: .regularExpression) != nil }) else { return nil }
        return (p[0], p[1])
    }

    /// 过了几秒再定：自己的黄点会盖住脚下的蓝圈，走开了才看得到
    @discardableResult
    private func finishEdge() -> Bool {
        guard let e = edge else { return false }
        edge = nil
        let at = edgeSpot
        let landed = e.entry.map { Self.near($0, recent.prefix(12).flatMap(\.s.rings)) } ?? false
        var door = e.fromRing && landed
        let half = !door && (e.fromRing || landed)
        let last = recent.first?.s
        let lx = e.entry.flatMap { p in last.flatMap { $0.view.width > 0 ? Double(p.x / $0.view.width) : nil } }
        let gx = e.view.width > 0 ? Double(e.me.x / e.view.width) : 0
        // 树洞、山洞的门在小地图上没有蓝圈：来回都走过，而且去的落脚点就是回来的出发点（两头都对得上），就是门。
        // 回城卷、坐车、死亡的落脚点不会正好这样
        if !door, let lx, let j = maps[e.to]?.exits.firstIndex(where: { $0.to == e.from }), let back = maps[e.to]?.exits[j], let bl = back.lx,
           abs(back.fx - lx) < 0.1, abs(bl - gx) < 0.1 {
            door = true
            maps[e.to]!.exits[j].door = true
        }
        // 回头路也走过，两趟都至少有一头看到蓝圈：是门（坐车、回城不会正好原路来回）
        if !door, let j = maps[e.to]?.exits.firstIndex(where: { $0.to == e.from }), let back = maps[e.to]?.exits[j], half, back.half == true || back.door {
            door = true
            maps[e.to]!.exits[j].door = true
        }
        let fx = e.view.width > 0 ? e.me.x / e.view.width : 0, fy = e.view.height > 0 ? e.me.y / e.view.height : 0
        var m = maps[e.from]!
        // 同一目标图已经有了：位置取平均；曾经从门走通过的就算门
        if let i = m.exits.firstIndex(where: { $0.to == e.to && ($0.door == door) }) {
            let n = Double(m.exits[i].n)
            m.exits[i].fx = (m.exits[i].fx * n + fx) / (n + 1); m.exits[i].fy = (m.exits[i].fy * n + fy) / (n + 1); m.exits[i].n += 1
            if let x = at?.x { m.exits[i].ax = x }; if let y = at?.y { m.exits[i].ay = y }
        } else { var x = WalkedExit(to: e.to, door: door, fx: fx, fy: fy, n: 1, half: half ? true : nil, lx: lx); x.ax = at?.x; x.ay = at?.y; m.exits.append(x) }
        if door { m.exits.removeAll { $0.to == e.to && !$0.door } }
        maps[e.from] = m
        return true
    }
    /// 只比左右：高的图会上下滚动，同一个门在画面里的上下位置会变；站在门上时黄点又盖住了蓝圈，只能和前后几秒看到的比
    /// a 是 b 的前半截（去掉 a 最后那个可能残缺的词）
    public static func cut(_ a: String, _ b: String) -> Bool {
        guard a != b else { return false }
        let x = String(NavDB.norm(a)), y = String(NavDB.norm(b))
        if NavDB.roman(a) != "", NavDB.roman(b) != "" { return false }
        // 只差末尾编号（Grew / Grew II）可能是两张图（Grew I 少读了 I），不并
        if y.hasPrefix(x), b.split(separator: " ").count == a.split(separator: " ").count + 1, NavDB.roman(b) != "" { return false }
        if y.count > x.count, y.hasPrefix(x) { return true }
        let w = a.split(separator: " ").dropLast()
        let stem = String(NavDB.norm(w.joined(separator: " ")))
        return stem.count >= 8 && y.count > x.count && y.hasPrefix(stem)
    }
    static func near(_ p: CGPoint, _ rings: [CGPoint]) -> Bool { rings.contains { abs($0.x - p.x) <= 9 } }
}
