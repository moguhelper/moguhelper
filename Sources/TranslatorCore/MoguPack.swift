// 资料互传：走过的地图、捡到过什么（.mogu，就是一个 JSON 文件）。不含角色名、等级、经验、金币、聊天、图片。
// 导入的内容当作不可信：只认固定的几项，超范围的丢掉，不执行、不联网。
import Foundation

public struct MoguPack: Codable, Sendable, Equatable {
    public var format = "mogu", version = 1
    /// 生成日期（只到天）
    public var day: String
    public var maps: [String: WalkedMap]
    /// 地图 key → 物品英文名 → 捡到过几个
    public var drops: [String: [String: Int]]

    /// 地图 key → NPC 名字 → [画面里左右位置 0~1] 或再加 [整张小地图里的 x, y]。旧版没有
    public var npcs: [String: [String: [Double]]]? = nil
    /// 地图 key → 怪物英文名 → [等级（0 = 不知道）, 名牌看到几次, 打了几只]。旧版没有
    public var mobs: [String: [String: [Int]]]? = nil
    /// 地图 key → 怪物英文名 → 刷新点 [整张小地图里的 x, y]（知识包带的，OSMS Data Explorer）。旧版没有
    public var spawns: [String: [String: [[Double]]]]? = nil

    public enum Failure: Error, Equatable { case tooBig, notPack, newer, empty
        public var text: String {
            switch self {
            case .tooBig: return "文件太大，不像是 MoguHelper 的资料。"
            case .notPack: return "打不开：不是 MoguHelper 的资料文件，或者文件坏了。"
            case .newer: return "这份资料是新版 MoguHelper 做的，请先更新软件。"
            case .empty: return "里面没有能用的地图或掉落记录。"
            }
        }
    }
    public static let maxBytes = 3_000_000

    /// 从自己的记录导出：认残的图（没有一个走通的门，也没有别的图通到它、没捡到过东西）不放
    public init(maps all: [String: WalkedMap], drops: [String: [String: Int]], npcs met: [String: [String: [Double]]] = [:], mobs seen: [String: [String: [Int]]] = [:], day: String) {
        self.day = day
        self.drops = drops.filter { !$0.value.isEmpty }
        npcs = met.isEmpty ? nil : met
        mobs = seen.isEmpty ? nil : seen
        var keep = Set(self.drops.keys).union(met.filter { !$0.value.isEmpty }.keys).union(seen.filter { !$0.value.isEmpty }.keys)
        for (k, m) in all { for e in m.exits where e.door { keep.insert(k); keep.insert(e.to) } }
        var out: [String: WalkedMap] = [:]
        for (k, m) in all where keep.contains(k) { var x = m; x.exits = m.exits.filter { $0.door && all[$0.to] != nil }; out[k] = x }
        maps = out
        self = cleaned()
    }
    public func data() throws -> Data { let e = JSONEncoder(); e.outputFormatting = [.sortedKeys]; return try e.encode(self) }
    public static func read(_ d: Data) throws -> MoguPack {
        guard d.count <= maxBytes else { throw Failure.tooBig }
        struct Head: Decodable { var format: String, version: Int }
        guard let h = try? JSONDecoder().decode(Head.self, from: d), h.format == "mogu" else { throw Failure.notPack }
        guard h.version == 1 else { throw Failure.newer }
        guard let p = try? JSONDecoder().decode(MoguPack.self, from: d) else { throw Failure.notPack }
        let c = p.cleaned()
        guard !c.maps.isEmpty || !c.drops.isEmpty else { throw Failure.empty }
        return c
    }
    private static func ok(_ s: String, _ n: Int) -> Bool { !s.isEmpty && s.count <= n && s.unicodeScalars.allSatisfy { $0.value >= 32 && $0.value < 127 } }
    private func cleaned() -> MoguPack {
        func unit(_ v: Double) -> Bool { v.isFinite && v >= 0 && v <= 1 }
        func far(_ v: Double) -> Bool { v.isFinite && abs(v) < 5000 }
        var p = self
        p.day = Self.ok(day, 10) ? day : ""
        p.maps = [:]; p.drops = [:]; p.npcs = nil; p.mobs = nil; p.spawns = nil
        for (k, m) in maps.prefix(3000) where Self.ok(k, 130) && Self.ok(m.street, 60) && Self.ok(m.name, 60) && k.split(separator: "|", omittingEmptySubsequences: false).count == 3 {
            var x = m
            x.doors = min(12, max(0, m.doors))
            if let v = x.sx, !far(v) { x.sx = nil }; if let v = x.sy, !far(v) { x.sy = nil }
            if let v = x.h, !far(v) || v <= 0 { x.h = nil }
            if let v = x.w, !far(v) || v <= 20 { x.w = nil }; if let v = x.mh, !far(v) || v <= 10 { x.mh = nil }
            if let t = x.town, maps[t] == nil || t == k { x.town = nil }
            x.exits = Array(m.exits.filter { $0.door && $0.to != k && maps[$0.to] != nil && unit($0.fx) && unit($0.fy) && ($0.lx.map(unit) ?? true) }.prefix(40))
            for i in x.exits.indices { x.exits[i].n = min(999, max(1, x.exits[i].n)); if let v = x.exits[i].ax, !far(v) { x.exits[i].ax = nil }; if let v = x.exits[i].ay, !far(v) { x.exits[i].ay = nil } }
            x.warps = m.warps.map { Array($0.filter { [$0.ax, $0.ay, $0.tx, $0.ty].allSatisfy(far) }.prefix(60)) }.flatMap { $0.isEmpty ? nil : $0 }
            x.warpPaths = m.warpPaths.map { Array($0.filter { Self.ok($0, 40) }.prefix(60)) }
            p.maps[k] = x
        }
        let have = Set(p.maps.keys)
        for k in have { p.maps[k]!.exits.removeAll { !have.contains($0.to) } }
        for (k, d) in drops where p.maps[k] != nil {
            let g = d.filter { Self.ok($0.key, 60) && $0.value > 0 }.mapValues { min($0, 99_999) }
            if !g.isEmpty { p.drops[k] = Dictionary(uniqueKeysWithValues: g.sorted { $0.key < $1.key }.prefix(300).map { ($0.key, $0.value) }) }
        }
        var met: [String: [String: [Double]]] = [:]
        for (k, d) in npcs ?? [:] where p.maps[k] != nil {
            let g = d.filter { Self.ok($0.key, 30) && ($0.value.count == 1 || $0.value.count == 3) && unit($0.value[0]) && $0.value.allSatisfy(far) }
            if !g.isEmpty { met[k] = Dictionary(uniqueKeysWithValues: g.sorted { $0.key < $1.key }.prefix(80).map { ($0.key, $0.value) }) }
        }
        if !met.isEmpty { p.npcs = met }
        var seen: [String: [String: [Int]]] = [:]
        for (k, d) in mobs ?? [:] where p.maps[k] != nil {
            let g = d.filter { Self.ok($0.key, 30) && $0.value.count == 3 && (0...250).contains($0.value[0]) && $0.value[1] >= 0 && $0.value[2] >= 0 && $0.value[1] + $0.value[2] > 0 }
                .mapValues { [$0[0], min($0[1], 99_999), min($0[2], 99_999)] }
            if !g.isEmpty { seen[k] = Dictionary(uniqueKeysWithValues: g.sorted { $0.key < $1.key }.prefix(40).map { ($0.key, $0.value) }) }
        }
        if !seen.isEmpty { p.mobs = seen }
        var sp: [String: [String: [[Double]]]] = [:]
        for (k, d) in spawns ?? [:] where p.maps[k] != nil {
            let g = d.filter { Self.ok($0.key, 30) && !$0.value.isEmpty }.mapValues { Array($0.filter { $0.count == 2 && $0.allSatisfy(far) }.prefix(60)) }.filter { !$0.value.isEmpty }
            if !g.isEmpty { sp[k] = Dictionary(uniqueKeysWithValues: g.sorted { $0.key < $1.key }.prefix(40).map { ($0.key, $0.value) }) }
        }
        if !sp.isEmpty { p.spawns = sp }
        return p
    }
    /// 几份合在一起看：自己的优先，别人的补上没有的门；捡到的数取最多的一份（同一份导两次不会翻倍）
    public static func merged(own: MoguPack, _ packs: [MoguPack]) -> MoguPack {
        var o = own
        for p in packs {
            for (k, m) in p.maps {
                guard o.maps[k] != nil else { o.maps[k] = m; continue }
                if o.maps[k]!.h == nil { o.maps[k]!.h = m.h }
                if o.maps[k]!.w == nil { o.maps[k]!.w = m.w; o.maps[k]!.mh = m.mh }
                if o.maps[k]!.town == nil { o.maps[k]!.town = m.town }
                if o.maps[k]!.img == nil { o.maps[k]!.img = m.img }
                if o.maps[k]!.noMini == nil { o.maps[k]!.noMini = m.noMini }
                if o.maps[k]!.warps == nil { o.maps[k]!.warps = m.warps }
                if let p = m.warpPaths { o.maps[k]!.warpPaths = Array(Set((o.maps[k]!.warpPaths ?? []) + p)).sorted() }
                if o.maps[k]!.isTown == nil { o.maps[k]!.isTown = m.isTown; o.maps[k]!.cap = m.cap; o.maps[k]!.rate = m.rate }
                // 门在整张图里的位置以资料为准（资料是客户端数据，准；自己记的是按滚动推的，2026-11-27 Perion 高度推错过）
                for i in o.maps[k]!.exits.indices {
                    if let e = m.exits.first(where: { $0.to == o.maps[k]!.exits[i].to }), e.ax != nil { o.maps[k]!.exits[i].ax = e.ax; o.maps[k]!.exits[i].ay = e.ay }
                }
                for e in m.exits where !o.maps[k]!.exits.contains(where: { $0.to == e.to }) { o.maps[k]!.exits.append(e) }
            }
            // NPC 位置也以资料为准（资料里有整图位置的）；资料没有的 NPC 用自己见过的
            for (k, d) in p.npcs ?? [:] { var n = o.npcs ?? [:]; n[k, default: [:]].merge(d) { a, b in b.count == 3 ? b : a }; o.npcs = n }
            for (k, d) in p.drops { o.drops[k, default: [:]].merge(d) { max($0, $1) } }
            for (k, d) in p.spawns ?? [:] { var n = o.spawns ?? [:]; n[k, default: [:]].merge(d) { a, _ in a }; o.spawns = n }
            // 怪：等级用自己的，次数取多的那份
            for (k, d) in p.mobs ?? [:] { var n = o.mobs ?? [:]; n[k, default: [:]].merge(d) { a, b in [a[0] > 0 ? a[0] : b[0], max(a[1], b[1]), max(a[2], b[2])] }; o.mobs = n }
        }
        return o
    }

    /// 整张小地图有多宽（点）：门、NPC 的整图位置 ÷ 左右比例，取中间值
    public func width(_ k: String) -> Double? {
        // 量过小地图图片的最准（Henesys 实测 431，门的位置推出来是 445）
        if let w = maps[k]?.w { return w }
        let r = (maps[k]?.exits ?? []).compactMap { e in e.ax.flatMap { e.fx > 0.08 ? $0 / e.fx : nil } } + (npcs?[k] ?? [:]).values.compactMap { $0.count == 3 && $0[0] > 0.08 ? $0[1] / $0[0] : nil }
        return r.isEmpty ? nil : r.sorted()[r.count / 2]
    }
    /// 这种怪在这张图刷得最密的地方（整图位置）：周围 25 点内刷新点最多的那个
    public func spawnSpot(_ mob: String, in k: String, near me: (x: Double, y: Double)? = nil) -> (x: Double, y: Double)? {
        guard let pts = spawns?[k]?[mob], !pts.isEmpty else { return nil }
        // 已经在这张图、知道自己在哪：去离自己最近的刷新点（用户定：按远近，2026-11-27 斧头树桩就在头上却指去左下最密的那块）
        if let me, let p = pts.min(by: { hypot($0[0] - me.x, $0[1] - me.y) < hypot($1[0] - me.x, $1[1] - me.y) }) { return (p[0], p[1]) }
        let best = pts.max { a, b in
            pts.filter { hypot($0[0] - a[0], $0[1] - a[1]) < 25 }.count < pts.filter { hypot($0[0] - b[0], $0[1] - b[1]) < 25 }.count
        }!
        return (best[0], best[1])
    }

    // MARK: 资料和自己走出来的对一对（用户定：用开源资料，用的时候发现差异就修正）
    /// 自己走过的门在小地图上的位置 - 资料里同一个门的位置。上下：所有图一起取中间值（人物图标画在脚上方，各图都差约 10 点）；
    /// 左右：这张图有两次以上、彼此差不到 3 点的才算（同一张目标图几个门时会对错门）
    public static func offsets(own: MoguPack, data: MoguPack) -> (dy: Double?, perMap: [String: (dx: Double?, dy: Double?)]) {
        var ys: [Double] = [], per: [String: (xs: [Double], ys: [Double])] = [:]
        for (k, m) in own.maps {
            guard let d = data.maps[k] else { continue }
            for e in m.exits {
                guard let o = e.ax, let p = d.exits.first(where: { $0.to == e.to }), let q = p.ax else { continue }
                per[k, default: ([], [])].xs.append(o - q)
                if let oy = e.ay, let py = p.ay { ys.append(oy - py); per[k, default: ([], [])].ys.append(oy - py) }
            }
        }
        func mid(_ v: [Double]) -> Double { v.sorted()[v.count / 2] }
        func agree(_ v: [Double]) -> Double? { v.count >= 2 && (v.max()! - v.min()!) < 3 ? mid(v) : nil }
        var out: [String: (dx: Double?, dy: Double?)] = [:]
        for (k, v) in per { let x = agree(v.xs), y = agree(v.ys); if x != nil || y != nil { out[k] = (x, y) } }
        return (ys.count >= 3 ? mid(ys) : nil, out)
    }
    /// 资料的位置按修正挪过去（门、NPC、刷新点）
    public func shifted(dy: Double?, perMap: [String: (dx: Double?, dy: Double?)]) -> MoguPack {
        guard dy != nil || !perMap.isEmpty else { return self }
        var p = self
        for k in maps.keys {
            let ox = perMap[k]?.dx ?? 0, oy = perMap[k]?.dy ?? dy ?? 0
            guard ox != 0 || oy != 0 else { continue }
            for i in p.maps[k]!.exits.indices {
                if let x = p.maps[k]!.exits[i].ax { p.maps[k]!.exits[i].ax = x + ox }
                if let y = p.maps[k]!.exits[i].ay { p.maps[k]!.exits[i].ay = y + oy }
            }
            if let n = p.npcs?[k] { p.npcs![k] = n.mapValues { $0.count == 3 ? [$0[0], $0[1] + ox, $0[2] + oy] : $0 } }
            if let s = p.spawns?[k] { p.spawns![k] = s.mapValues { $0.map { [$0[0] + ox, $0[1] + oy] } } }
        }
        return p
    }

    // MARK: 找路
    public struct Step: Equatable, Sendable { public var text: String, to: String }
    /// 走过的门连起来的最短路；没走过的反方向当作推测。走不到返回 nil
    public func route(from: String, to: String) -> [Step]? {
        guard maps[from] != nil, maps[to] != nil else { return nil }
        if from == to { return [] }
        var back: [String: [String]] = [:]
        for (k, m) in maps { for e in m.exits { back[e.to, default: []].append(k) } }
        var prev: [String: (from: String, text: String)] = [:], queue = [from], seen: Set<String> = [from], i = 0
        while i < queue.count {
            let k = queue[i]; i += 1
            if k == to { break }
            let hk = maps[k]!.h
            var next: [(String, String)] = maps[k]!.exits.sorted { $0.to < $1.to }.map { ($0.to, "走\(Self.side($0.fx, ay: $0.ay, h: hk))的\($0.hid == true ? "隐藏门（站上去按 ↑）" : "门")") }
            next += (back[k] ?? []).sorted().map { b in (b, maps[b]!.exits.first { $0.to == k }?.lx.map { "走\(Self.side($0))的门（推测，来的时候走过）" } ?? "原路返回的门（推测）") }
            // 自由市场不是近路：出口只会把人送回进来时的那个村子，自己记的门却会连到好几个村子（2026-11-28 用户在射手村被带进带出）。
            // 目的地不在自由市场里，就不往里走
            for (n, t) in next where !(Self.isMarket(n) && !Self.isMarket(k) && !Self.isMarket(to)) && seen.insert(n).inserted { prev[n] = (k, t); queue.append(n) }
        }
        guard prev[to] != nil else { return nil }
        var out: [Step] = [], k = to
        while k != from { let p = prev[k]!; out.append(Step(text: "\(p.text) → \(maps[k]!.name)", to: k)); k = p.from }
        return out.reversed()
    }
    /// 自由市场（入口和 1~20 号房间）：图 key 是 “hiddenstreet|freemarket…”
    public static func isMarket(_ k: String) -> Bool { k.hasPrefix("hiddenstreet|freemarket") }
    public static func side(_ f: Double) -> String { f < 0.15 ? "最左边" : f < 0.4 ? "左边" : f < 0.6 ? "中间" : f < 0.85 ? "右边" : "最右边" }
    /// 高的图（超过一屏半）再说上层、中层、下层
    public static func side(_ f: Double, ay: Double?, h: Double?) -> String {
        guard let y = ay, let h, h > 900 / 16 else { return side(f) }
        let r = y / h
        return side(f) + (r < 0.35 ? "上层" : r > 0.7 ? "下层" : "中层")
    }
    /// 在哪捡到过，多的在前
    public func places(_ item: String) -> [(key: String, n: Int)] {
        drops.compactMap { k, d in d[item].map { (key: k, n: $0) } }.sorted { ($0.n, $1.key) > ($1.n, $0.key) }
    }
}
