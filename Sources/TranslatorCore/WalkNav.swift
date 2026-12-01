// 没有地图资料（公开版）的带路：只用自己走过的门、路过时看到的 NPC，和朋友互传的 .mogu。
import CoreGraphics
import Foundation

/// 路过时看到的 NPC：黄字名牌
public enum NpcTags {
    static func yellow(_ c: (Int, Int, Int)) -> Bool { c.0 >= 225 && c.1 >= 225 && c.2 <= 110 }
    /// 只留黄字（白底黑字）；黄点太少返回 nil，不用识别
    public static func isolate(_ im: CGImage) -> CGImage? {
        guard let p = MiniMap.Pix(im) else { return nil }
        var out = [UInt8](repeating: 255, count: p.w * p.h), n = 0
        for y in 0..<p.h { for x in 0..<p.w where yellow(p.rgb(x, y)) { out[y * p.w + x] = 0; n += 1 } }
        guard n >= 150, n < p.w * p.h / 20, let d = CGDataProvider(data: Data(out) as CFData) else { return nil }
        return CGImage(width: p.w, height: p.h, bitsPerComponent: 8, bitsPerPixel: 8, bytesPerRow: p.w, space: CGColorSpaceCreateDeviceGray(),
                       bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.none.rawValue), provider: d, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
    }
    /// 像 NPC 名字的：大写开头、没有句子的样子
    public static func name(_ s: String) -> String? {
        let t = s.trimmingCharacters(in: .whitespaces)
        guard t.range(of: "^[A-Z][A-Za-z.'’&-]+( (the|of|and|[A-Z][A-Za-z.'’&-]*)){0,4}$", options: .regularExpression) != nil, t.filter(\.isLetter).count >= 3, t.count <= 28 else { return nil }
        // 伤害、提示之类的大写词
        return t.uppercased() == t && t.count <= 5 ? nil : t
    }
}

/// 看到的 NPC：图 → 名字 → 在小地图画面里的左右位置、看到几次
public struct NpcBook: Codable, Sendable, Equatable {
    public struct Spot: Codable, Sendable, Equatable { public var fx: Double, n: Int, ax: Double? = nil, ay: Double? = nil; public var list: [Double] { if let ax, let ay { return [fx, ax, ay] }; return [fx] } }
    public var maps: [String: [String: Spot]] = [:]
    private var pending: [String: (fx: Double, at: Date)] = [:]
    private enum CodingKeys: String, CodingKey { case maps }
    public init() {}
    public static func == (a: NpcBook, b: NpcBook) -> Bool { a.maps == b.maps }
    /// 两次（隔 2 秒以上）在差不多的位置看到才算；talk：和他说过话，一次就算。有变化返回 true
    public mutating func see(_ name: String, map: String, fx: Double, ax: Double? = nil, ay: Double? = nil, at t: Date, talk: Bool = false) -> Bool {
        guard fx > -0.02, fx < 1.02 else { return false }
        let x = min(1, max(0, fx))
        // 认错一个字母的并到见过的
        let k = Array(QuestDB.norm(name))
        let known = maps[map]?.keys.first { $0 == name || k.count >= 5 && Fuzzy.distance(k, Array(QuestDB.norm($0)), limit: 1) <= 1 }
        if let o = known, var s = maps[map]?[o] {
            // 整张图的位置以前没有、现在有了：补上（大图滚动时画面里的位置会变，不比）
            if s.ax == nil, let ax, let ay { s.ax = ax; s.ay = ay; s.fx = x; maps[map]![o] = s; return true }
            if s.ax != nil { return false }
            guard abs(s.fx - x) < 0.12, s.n < 50 else { return false }
            s.fx = (s.fx * Double(s.n) + x) / Double(s.n + 1); s.n += 1
            maps[map]![o] = s
            return s.n <= 3
        }
        let id = map + "#" + name
        guard talk || pending[id].map({ abs($0.fx - x) < 0.08 && t.timeIntervalSince($0.at) >= 2 }) == true else {
            if pending[id] == nil || abs(pending[id]!.fx - x) >= 0.08 { pending[id] = (x, t) }
            if pending.count > 300 { pending.removeAll() }
            return false
        }
        pending[id] = nil
        maps[map, default: [:]][name] = Spot(fx: x, n: 1, ax: ax, ay: ay)
        return true
    }
    public func find(_ name: String) -> [(map: String, fx: Double)] {
        maps.compactMap { k, d in d[name].map { (k, $0.fx) } }.sorted { $0.0 < $1.0 }
    }
}

public enum WalkNav {
    public struct Goal: Codable, Sendable, Equatable, Hashable {
        public var label: String, map: String, fx: Double?, ax: Double?, ay: Double?
        /// 到了这张图再找去哪张图的门
        public var next: String? = nil
        public init(label: String, map: String, fx: Double? = nil, ax: Double? = nil, ay: Double? = nil) { self.label = label; self.map = map; self.fx = fx; self.ax = ax; self.ay = ay }
        public var isNpc: Bool { label.hasPrefix("找 ") }
        /// 去捡东西、去打怪（都是“还差东西”的那一步）
        public var isItem: Bool { label.hasPrefix("捡 ") || label.hasPrefix("打 ") }
        func same(_ o: Goal) -> Bool { label == o.label && map == o.map }
    }
    /// 任务文字里提到的、自己见过的 NPC 和地图；再加上捡到过的要交的东西
    /// from：现在在哪张图（去打怪时挑近的）
    public static func goals(text: String, items: [String], pack: MoguPack, from: String? = nil) -> [Goal] {
        var out: [Goal] = []
        func has(_ w: String) -> Bool {
            text.range(of: "(?<![A-Za-z])" + NSRegularExpression.escapedPattern(for: w) + "(?![A-Za-z])", options: .regularExpression) != nil
        }
        let names = Set((pack.npcs ?? [:]).values.flatMap(\.keys))
        // “Nella” 已经算在 “Nella the Elder” 里的不重复
        for n in names.sorted(by: { ($0.count, $1) > ($1.count, $0) }) where has(n) && !out.contains(where: { $0.label.hasPrefix("找 ") && $0.label.contains(n) }) {
            for k in npcMaps(n, pack: pack, from: from) { if let x = pack.npcs?[k]?[n], let m = pack.maps[k] { out.append(Goal(label: "找 \(n)（\(m.name)）", map: k, fx: x.first, ax: x.count == 3 ? x[1] : nil, ay: x.count == 3 ? x[2] : nil)) } }
        }
        // 任务要的东西、要打的怪一定要告诉玩家（用户定）。顺序：
        // 1. 自己所在的图就有这种怪：就在这里打（资料里的只数不准，玩家看到满图都是）
        // 2. 离现在最近的、有这种怪的图（攻略资料 + 自己见过的；用户定：按远近，不按只数）
        // 3. 自己捡到过的图；4. 经验里写的图
        for i in items {
            let m = mobFor(i, pack: pack)
            if out.contains(where: { $0.label.hasPrefix("打 \(m)（") }) { continue }
            if let f = from, pack.haunts(m).contains(where: { $0.key == f }), let mp = pack.maps[f] { out.append(mobGoal(m, f, mp.name, pack)); continue }
            if let k = pack.nearestHaunt(m, from: from), let mp = pack.maps[k] { out.append(mobGoal(m, k, mp.name, pack)); continue }
            if let p = ([i] + QuestTips.drops(of: i)).flatMap({ pack.places($0) }).sorted(by: { ($0.n, $1.key) > ($1.n, $0.key) }).first, let mp = pack.maps[p.key] { out.append(Goal(label: "捡 \(i)（\(mp.name)）", map: p.key)); continue }
            if let mp = QuestTips.spots(i).lazy.compactMap({ s in pack.maps.first { $0.value.name == s } }).first { out.append(Goal(label: "捡 \(i)（\(mp.value.name)）", map: mp.key)) }
        }
        // 只是提到的地名不算要去（用户不要）
        return Array(out.prefix(6))
    }
    // MARK: 带路目标只由任务模型给（重构第 3 步）

    /// 一步要打的怪：打怪就是它；收集的东西看卡上写的谁掉，再看经验、名字前缀
    public static func stepMob(_ s: QuestStep, pack: MoguPack) -> String { s.kind == .kill ? s.what : s.from.first ?? mobFor(s.what, pack: pack) }

    /// 去找一个 NPC：知识包、自己见过的里有他在哪张图（近的在前）；都没有但知道在哪个城（卡上写的）就先带去那个城
    public static func npcGoal(_ f: NpcFact, pack: MoguPack, from: String?) -> Goal? {
        if let k = npcMaps(f.npc, pack: pack, from: from).first, let x = pack.npcs?[k]?[f.npc], let m = pack.maps[k] {
            return Goal(label: "找 \(f.npc)（\(m.name)）", map: k, fx: x.first, ax: x.count == 3 ? x[1] : nil, ay: x.count == 3 ? x[2] : nil)
        }
        guard let p = f.place, let k = pack.maps.first(where: { $0.value.name == p })?.key else { return nil }
        return Goal(label: "找 \(f.npc)（\(p)）", map: k)
    }

    /// 一步去哪：打怪/打谁掉 → 所在的图就有 → 最近的有这种怪的图 → 卡上写的图 → 自己捡到过的图。
    /// 好几种怪都掉（或推测是任务要打的那几种）：挑走得最近的那种
    public static func stepGoal(_ s: QuestStep, pack: MoguPack, from: String?, also: [String] = []) -> Goal? {
        if s.kind == .collect, s.from.count > 1 {
            func hops(_ g: Goal) -> Int { guard let f = from else { return 0 }; return g.map == f ? 0 : pack.route(from: f, to: g.map)?.count ?? 99 }
            let gs = s.from.compactMap { m -> Goal? in var t = s; t.from = [m]; return stepGoal(t, pack: pack, from: from, also: also + s.from) }
            if let g = gs.min(by: { (hops($0), $0.label) < (hops($1), $1.label) }) { return g }
        }
        let m = stepMob(s, pack: pack)
        if let k = huntMap(m, also: also, pack: pack, from: from), let mp = pack.maps[k] { return mobGoal(m, k, mp.name, pack) }
        if let k = s.maps.lazy.compactMap({ n in pack.maps.first { $0.value.name == n }?.key }).first, let mp = pack.maps[k] { return mobGoal(m, k, mp.name, pack) }
        if let p = pack.places(s.what).sorted(by: { ($0.n, $1.key) > ($1.n, $0.key) }).first, let mp = pack.maps[p.key] { return Goal(label: "捡 \(s.what)（\(mp.name)）", map: p.key) }
        return tipGoal(s.what, pack: pack, from: from)
    }

    /// 不是打怪掉的：按经验带路（2026-11-30 穷举：经验里写了找 Shane，带路却从没用上）。
    /// 找 NPC（做、换、送进跳跳图）→ 最近的一家卖的店 → 地上捡、打箱子的图
    public static func tipGoal(_ item: String, pack: MoguPack, from: String?) -> Goal? {
        guard let t = QuestTips.tip(item) else { return nil }
        func hops(_ g: Goal) -> Int { guard let f = from else { return 0 }; return g.map == f ? 0 : pack.route(from: f, to: g.map)?.count ?? 99 }
        func via(_ n: String, _ g: Goal) -> Goal { var x = g; x.label = "捡 \(item)（\(n) · \(pack.maps[g.map]?.name ?? "")）"; return x }
        if let n = t.npc, let g = npcGoal(NpcFact(npc: n, src: .own), pack: pack, from: from) { return via(n, g) }
        let shops = (t.shops ?? []).compactMap { n in npcGoal(NpcFact(npc: n, src: .own), pack: pack, from: from).map { (n, $0) } }
        if let (n, g) = shops.min(by: { (hops($0.1), $0.0) < (hops($1.1), $1.0) }) { return via(n, g) }
        if let mp = (t.maps ?? []).lazy.compactMap({ s in pack.maps.first { $0.value.name == s } }).first { return Goal(label: "捡 \(item)（\(mp.value.name)）", map: mp.key) }
        return nil
    }

    /// 去哪张图打这种怪（用户定 2026-11-27：近、顺路、怪多一起看，别跑很远再回来）：
    /// 离自己最近的那张算起，再远 2 张图以内的都是候选；候选里先挑能顺便打任务里别的怪的，再挑这种怪刷得多的，最后挑近的。
    /// also：这个任务还要打的别的怪（顺路用）
    public static func huntMap(_ m: String, also: [String] = [], pack: MoguPack, from: String?) -> String? {
        let hs = pack.haunts(m).map(\.key)
        guard !hs.isEmpty else { return nil }
        func hops(_ k: String) -> Int { guard let f = from else { return 0 }; return f == k ? 0 : pack.route(from: f, to: k)?.count ?? 99 }
        let near = hs.map(hops).min() ?? 99
        let cands = hs.filter { hops($0) <= near + 2 }
        func extra(_ k: String) -> Int { Set(also.filter { $0 != m && pack.haunts($0).contains { $0.key == k } }).count }
        func many(_ k: String) -> Int { pack.spawns?[k]?[m]?.count ?? pack.haunts(m).first { $0.key == k }?.seen ?? 0 }
        // 同样多、同样近：整张图最多同时刷的怪多的（OSMS mob_capacity）
        func cap(_ k: String) -> Int { pack.maps[k]?.cap ?? 0 }
        return cands.min { (-extra($0), -min(many($0), 20) / 5, hops($0), -cap($0), $0) < (-extra($1), -min(many($1), 20) / 5, hops($1), -cap($1), $1) }
    }

    /// 这个任务所有能去的地方：找谁接（没接时）、每一步、交给谁。按钮点哪一步就从这里取
    public static func goals(quest q: QuestState, pack: MoguPack, from: String?) -> [Goal] {
        var out: [Goal] = []
        func add(_ g: Goal?) { if let g, !out.contains(where: { $0.same(g) }) { out.append(g) } }
        if q.accepted != .yes, let f = q.giver { add(npcGoal(f, pack: pack, from: from)) }
        let left = q.steps.filter { $0.done != .yes }.flatMap { $0.kind == .kill ? [$0.what] : $0.from }
        for s in q.steps where s.done != .yes { add(stepGoal(s, pack: pack, from: from, also: left)) }
        if let f = q.turnIn { add(npcGoal(f, pack: pack, from: from)) }
        return out
    }

    /// 这样东西打谁掉：经验 / 任务卡里写的；资料里本身就是怪；名字是“怪名 + 一个词”的（Blue Mushroom Cap → Blue Mushroom）
    public static func mobFor(_ i: String, pack: MoguPack) -> String {
        if let m = QuestTips.mob(i) { return m }
        if !pack.haunts(i).isEmpty { return i }
        let names = Set((pack.mobs ?? [:]).values.flatMap(\.keys))
        // “Blue Mushroom Cap” → Blue Mushroom；“Lupin's Banana”“Fire Boar's Tooth” → Lupin、Fire Boar（按名字推的）
        let all = names.union(MobIndex.names)
        return all.filter { i.count > $0.count + 1 && (i.lowercased().hasPrefix($0.lowercased() + " ") || i.lowercased().hasPrefix($0.lowercased() + "'s ")) }.max { $0.count < $1.count } ?? i
    }
    /// 打怪的目标：知识包有刷新点就指到刷得最密的地方（到了图里也有方向），没有就只到这张图
    public static func mobGoal(_ m: String, _ k: String, _ name: String, _ pack: MoguPack) -> Goal {
        var g = Goal(label: "打 \(m)（\(name)）", map: k)
        if let s = pack.spawnSpot(m, in: k), let w = pack.width(k), w > 0 { g.fx = min(1, max(0, s.x / w)); g.ax = s.x; g.ay = s.y }
        return g
    }
    /// 带路目标里的怪名：“打 Ribbon Pig（L Forest I）” → Ribbon Pig
    public static func mobOf(_ g: Goal) -> String? {
        guard g.label.hasPrefix("打 "), let r = g.label.range(of: "（") else { return nil }
        return String(g.label[g.label.index(g.label.startIndex, offsetBy: 2)..<r.lowerBound])
    }

    /// 去一张图（地图资料 + 自己走过的里有这张图才行）
    public static func place(_ n: String, pack: MoguPack) -> Goal? {
        pack.maps.first(where: { $0.value.name == n }).map { Goal(label: "去 \(n)", map: $0.key) }
    }
    /// 打开任务就自动带路去哪：没接、东西齐了 → 找人；还差东西 → 去捡到过的地方
    public static func auto(_ goals: [Goal], accepted: Bool, ready: Bool) -> Goal? {
        let npc = goals.first(where: \.isNpc), item = goals.first(where: \.isItem)
        // 接了、东西没齐：只带去收集；不知道去哪收集就不带（别一直指着交任务的人）
        return accepted && !ready ? item : npc ?? item
    }
    /// 正文写着“什么怪都会掉”（活动道具）：“dropped by monsters Lv. 10 and above”“dropped by all monsters”
    public static func anyMob(_ text: String) -> String? {
        if let r = text.range(of: "(?i)dropped by (?:all |any )?monsters?\\s*(?:of\\s*)?(?:Lv\\.?|level)\\s*(\\d{1,3})\\s*(?:and|or)\\s*(?:above|higher)", options: .regularExpression),
           let n = text[r].range(of: "\\d{1,3}", options: .regularExpression) { return "打 \(text[r][n]) 级以上的怪都会掉，就近打就行" }
        if text.range(of: "(?i)dropped by (?:all|any) monsters", options: .regularExpression) != nil { return "打什么怪都会掉，就近打就行" }
        return nil
    }
    /// 这个 NPC 在哪几张图（组队任务的隐藏图里也有同名的）：近的在前，隐藏街道放最后
    public static func npcMaps(_ n: String, pack: MoguPack, from: String?) -> [String] {
        func hops(_ k: String) -> Int { guard let f = from else { return 0 }; return f == k ? 0 : pack.route(from: f, to: k)?.count ?? 99 }
        func hidden(_ k: String) -> Int { pack.maps[k]?.street == "Hidden Street" ? 1 : 0 }
        return (pack.npcs ?? [:]).filter { $0.value[n] != nil && pack.maps[$0.key] != nil }.keys.sorted { (hidden($0), hops($0), $0) < (hidden($1), hops($1), $1) }
    }
    /// 任务正文里写的交任务的人：“Bring them to the Maple Administrator”“Take it to Shumi”。
    /// names：见过的、资料里有的 NPC 名字。先找 to/bring 后面的；没有就只提到一个的
    public static func endNpc(text: String, names: [String]) -> String? {
        let hit = names.filter { $0.count >= 3 && text.range(of: "\\b" + NSRegularExpression.escapedPattern(for: $0) + "\\b", options: .regularExpression) != nil }
        let to = hit.filter { n in text.range(of: "\\b(to|for|give|bring|tell|see|visit|meet)\\s+(the\\s+)?" + NSRegularExpression.escapedPattern(for: n) + "\\b", options: [.regularExpression, .caseInsensitive]) != nil }
        let pick = to.isEmpty ? hit : to
        // 名字包含在更长名字里的不算（Alex / Alex the Kid）
        let best = pick.filter { n in !pick.contains { $0 != n && $0.contains(n) } }
        return Set(best).count == 1 ? best[0] : nil
    }
    /// 任务文字里像人名、地名，但自己没见过的：告诉用户要找谁、去哪
    public static func unknown(text: String, pack: MoguPack) -> [String] {
        let seen = Set((pack.npcs ?? [:]).values.flatMap(\.keys)).union(pack.maps.values.map(\.name))
        guard let re = try? NSRegularExpression(pattern: "\\b(?:(talk to|speak to|speak with|meet|visit|find|see|return to|go to|travel to|in|at|near|from) )((?:the )?[A-Z][A-Za-z'’]+(?: (?:of |the )?[A-Z][A-Za-z'’]+){0,3})") else { return [] }
        var out: [String] = []
        for m in re.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
            guard let r = Range(m.range(at: 2), in: text) else { continue }
            let w = text[r].replacingOccurrences(of: "^the ", with: "", options: .regularExpression).replacingOccurrences(of: "['’]s$", with: "", options: .regularExpression)
            // 复数的怪名（Ghost Stumps）、一串图的统称（Excavation Sites → Excavation Site I/II/III）不算没见过
            let one = w.hasSuffix("s") ? String(w.dropLast()) : w
            if MobIndex.isMob(w) || MobIndex.isMob(one) || seen.contains(one) || seen.contains(where: { $0.hasPrefix(one + " ") }) { continue }
            if w.count >= 4, !seen.contains(w), !out.contains(w), !["Maple", "Level", "Quest"].contains(w) { out.append(w) }
        }
        return Array(out.prefix(3))
    }
    /// 坐出租车、用回城卷更快（省下两张图以上才提）。出租车位置来自资料里的 NPC（Regular Cab），回城回哪来自资料里的“最近的城”
    public static func shortcut(_ pack: MoguPack, from: String, to: String) -> String? {
        guard from != to, pack.maps[to] != nil else { return nil }
        let cabs = Set((pack.npcs ?? [:]).filter { $0.value.keys.contains { $0.hasSuffix("Cab") } }.keys.filter { pack.maps[$0] != nil })
        func hops(_ a: String) -> Int? { a == to ? 0 : pack.route(from: a, to: to)?.count }
        func name(_ k: String) -> String { pack.maps[k]?.name ?? k }
        func rest(_ n: Int) -> String { n == 0 ? "，就在城里" : "，再走 \(n) 张图" }
        var best: (cost: Int, text: String)?
        func consider(_ c: Int, _ t: String) { if c < (best?.cost ?? Int.max) { best = (c, t) } }
        if cabs.contains(from) {
            for t in cabs.sorted() where t != from { if let h = hops(t) { consider(1 + h, "坐出租车到「\(name(t))」" + rest(h)) } }
        }
        if let town = pack.maps[from]?.town, town != from {
            if let h = hops(town) { consider(1 + h, "用回城卷回「\(name(town))」" + rest(h)) }
            if cabs.contains(town) {
                for t in cabs.sorted() where t != town { if let h = hops(t) { consider(2 + h, "用回城卷回「\(name(town))」，坐出租车到「\(name(t))」" + rest(h)) } }
            }
        }
        guard let b = best else { return nil }
        if let walk = pack.route(from: from, to: to), walk.count - b.cost < 2 { return nil }
        return b.text + (b.text.contains("出租车") ? "（出租车要付车费）" : "")
    }
    /// 要找的 NPC 名牌就在画面里：按画面里的左右指（不用管小地图滚没滚）。dx、dy：名牌相对自己的点数
    public static func screenHint(_ n: String, dx: Double, dy: Double) -> NavHint {
        if abs(dx) < 70 { return NavHint(dir: .here, text: "\(n) 就在旁边") }
        let v = dy < -60 ? "上" : dy > 60 ? "下" : ""
        let dir: NavHint.Dir = v.isEmpty ? (dx < 0 ? .left : .right) : v == "上" ? (dx < 0 ? .upLeft : .upRight) : (dx < 0 ? .downLeft : .downRight)
        return NavHint(dir: dir, text: "往\(dx < 0 ? "左" : "右")\(v)，\(n) 就在画面里")
    }
    /// 这张图比小地图画面宽（整张宽 = 整图位置 ÷ 比例）。不知道就当不滚动
    static func scrolls(_ fx: Double, _ ax: Double?, _ viewW: Double?, full: Double? = nil) -> Bool {
        guard let w = viewW, w > 20 else { return false }
        if let f = full { return f > w + 8 }
        guard let a = ax, fx > 0.05 else { return false }
        return a / fx > w + 8
    }
    /// 迷宫（传送点带编号）：按顺序走下一个。走到第几个：这次进图用过的最大编号；不知道就看站在哪个落脚点（10 点内）。
    /// 全走完返回 nil（剩下的直接走过去）
    public static func mazeNext(_ pack: MoguPack, map k: String, at p: (x: Double, y: Double), done: Int?) -> Warp? {
        let seq = (pack.maps[k]?.warps ?? []).filter { $0.seq != nil }.sorted { $0.seq! < $1.seq! }
        guard seq.count >= 3 else { return nil }
        let atLanding = seq.filter { abs($0.tx - p.x) <= 10 && abs($0.ty - p.y) <= 10 }.compactMap(\.seq).max()
        // 不知道走到第几个（刚开程序、中途进来）：迷宫里每个落脚点都挨着下一个入口，离自己最近的入口就是下一个
        if done == nil, atLanding == nil {
            return seq.min { abs($0.ax - p.x) + 3 * abs($0.ay - p.y) < abs($1.ax - p.x) + 3 * abs($1.ay - p.y) }
        }
        // 知道走到第几个：只按真的用过的算，不看靠近哪个落脚点（落脚点和下一个入口挨着，走动时会来回跳，2026-11-28）
        let n = done ?? atLanding ?? 0
        // 站在更靠后的传送点上：就按它（跳过一个也是往前走；用户站在 t006 上箭头还指 t005）
        if let here = seq.first(where: { $0.seq! > n && abs($0.ax - p.x) <= 5 && abs($0.ay - p.y) <= 5 }) { return here }
        return seq.first { $0.seq! > n }
    }

    /// 图内传送怎么走（Dijkstra）：节点 = 自己、每个传送的落脚点；从一个点走到传送点入口按 ↑ 到它的落脚点，或者直接走到目标。
    /// 走的代价按“横着走 1、往上 6、往下 2”估（没有平台、梯子资料，往上最难）；自己走通过的那一步（warpPaths）只算 5。陷阱不走。
    /// 直接走比绕传送点便宜，或差不到两成，就不绕：返回 nil。返回的是第一步要去的传送点
    public static func warpPlan(_ pack: MoguPack, map k: String, at p: (x: Double, y: Double), to t: (x: Double, y: Double)) -> Warp? {
        let ws = (pack.maps[k]?.warps ?? []).filter { $0.trap != true }
        guard !ws.isEmpty else { return nil }
        let learned = Set(pack.maps[k]?.warpPaths ?? [])
        func walk(_ a: (x: Double, y: Double), _ b: (x: Double, y: Double)) -> Double { abs(a.x - b.x) + (b.y < a.y ? 6 : 2) * abs(a.y - b.y) }
        // 节点 0 = 自己，i+1 = 第 i 个传送的落脚点
        let n = ws.count + 1
        var dist = [Double](repeating: .infinity, count: n), first = [Int?](repeating: nil, count: n), done = [Bool](repeating: false, count: n)
        dist[0] = 0
        var best = walk(p, t), bestFirst: Int? = nil
        let direct = best
        for _ in 0..<n {
            guard let u = (0..<n).filter({ !done[$0] && dist[$0].isFinite }).min(by: { dist[$0] < dist[$1] }) else { break }
            done[u] = true
            let here = u == 0 ? p : (ws[u - 1].tx, ws[u - 1].ty), hereId = u == 0 ? "起点" : ws[u - 1].landing
            let toT = dist[u] + walk(here, t)
            if toT < best { best = toT; bestFirst = first[u] }
            for (i, w) in ws.enumerated() {
                let c = learned.contains(hereId + ">" + w.id) ? 5 : walk(here, (w.ax, w.ay)) + 3
                if dist[u] + c < dist[i + 1] { dist[i + 1] = dist[u] + c; first[i + 1] = u == 0 ? i : first[u] }
            }
        }
        guard let f = bestFirst, best < direct * 0.8 else { return nil }
        return ws[f]
    }

    /// 现在往哪走。me：自己在小地图画面里的左右位置
    /// viewW：小地图窗口里画面有多宽（点）。图比它宽时小地图会跟着人滚动，画面里的左右比例不是整张图的
    /// 门在这张图的哪一层：图高知道用图高，不知道用资料里这张图的门、NPC 最低的那个当底（矮图也说，隐藏门常在最上面）
    public static func vertical(_ pack: MoguPack, map k: String, ay: Double?) -> String? {
        guard let y = ay, let m = pack.maps[k] else { return nil }
        let pts = m.exits.compactMap(\.ay) + ((pack.npcs ?? [:])[k] ?? [:]).values.compactMap { $0.count == 3 ? $0[2] : nil }
        guard let h = m.h ?? pts.max(), h > 10 else { return nil }
        let r = y / h
        return r < 0.35 ? "最上面" : r > 0.75 ? "最下面" : nil
    }

    /// 这张图里下一个要去的点（整图位置）：目标就在这张图就是目标，否则是最快路线上的下一扇门。
    /// 在游戏小地图上标红圈用（2026-11-30 用户：标在自己在看的小地图上，看黄点和红圈就会走）
    public struct Point: Sendable, Equatable { public var x: Double, y: Double, label: String, hidden: Bool, isDoor: Bool; public var to: String? = nil }
    public static func nextPoint(_ pack: MoguPack, from k: String, goal g: Goal, at: (x: Double?, y: Double?)?) -> Point? {
        if g.map == k {
            guard let x = g.ax, let y = g.ay else { return nil }
            return Point(x: x, y: y, label: g.label.components(separatedBy: "（")[0], hidden: false, isDoor: false)
        }
        let me = at.flatMap { a in a.x.flatMap { x in a.y.map { (x: x, y: $0) } } }
        guard let r = pack.route(from: k, to: g.map, at: me), let st = r.first,
              let e = pack.maps[k]?.exits.first(where: { $0.to == st.to }), let x = e.ax, let y = e.ay else { return nil }
        let name = pack.maps[st.to]?.name ?? st.to
        return Point(x: x, y: y, label: (e.hid == true ? "隐藏门 → " : "门 → ") + (name.components(separatedBy: ", ").last ?? name), hidden: e.hid == true, isDoor: true, to: st.to)
    }

    /// 隐藏门旁边挨着别的门（隐藏的、看得见的都算）：自己的位置算偏一点就进错，按顺序说是第几个。
    /// 同一竖排（左右差 12 点以内）按从上往下数；同一层挨着（高低差 10、左右 30 以内）按从左往右数。
    /// 例：“这一竖排 3 个门，从上往下第 2 个，在去 Forest Up North VIII 的下面”（2026-11-30 The Forest North of Ellinia 进错洞；全部图 53 个这样的隐藏门）
    /// 第一行：方向 + 去哪（“往左上 · 隐藏门 → Forest Up North VII”）；到门口了、就在这这类原样
    static func twoLines(_ h: NavHint, what: String) -> (String, String?) {
        let head = h.text.components(separatedBy: "，")[0]
        if h.text.hasPrefix("到门口了") || h.text.hasPrefix("隐藏门就在这") || h.text.hasPrefix("按 ↑") { return ("到门口了 · \(what)", nil) }
        if head.hasPrefix("往") { return ("\(head) · \(what)", nil) }
        if h.text.hasPrefix("门在这一带") { return ("就在这一带 · \(what)", nil) }
        return (what, nil)
    }
    /// 图名太长只留最后一段（Tree Dungeon, Forest Up North VII → Forest Up North VII）
    static func shortName(_ n: String) -> String { n.components(separatedBy: ", ").last ?? n }
    /// 话里的高低（在上面、在下面、可能在上面一层）
    static func level(_ t: String) -> String? { t.contains("可能在上面一层") ? "高低看不出，可能在上面一层" : t.contains("在上面") ? "在上面" : t.contains("在下面") ? "在下面" : nil }
    public static func stackNote(_ pack: MoguPack, map k: String, door e: WalkedExit, short: Bool) -> String? {
        guard let n = stackNote(pack, map: k, door: e) else { return nil }
        guard short else { return n }
        // “这一竖排 4 个门，从上往下第 2 个，在去 Forest Up North VIII 的下面” → “竖排第 2 个（在 VIII 下面）”
        let p = n.components(separatedBy: "，")
        guard p.count == 3 else { return n }
        let kind = p[0].contains("竖排") ? "竖排" : "这排"
        let nth = p[1].replacingOccurrences(of: "从上往下", with: "").replacingOccurrences(of: "从左往右", with: "")
        // 邻居名字：编号结尾（VIII、2）只说编号，别的说全名
        guard let a = p[2].range(of: "在去 "), let b = p[2].range(of: " 的", options: .backwards) else { return n }
        let name = String(p[2][a.upperBound..<b.lowerBound]), side = String(p[2][b.upperBound...])
        let last = name.split(separator: " ").last.map(String.init) ?? name
        let tag = last.allSatisfy({ "IVX".contains($0) }) || Int(last) != nil ? last : shortName(name)
        return "\(kind)\(nth)（在 \(tag) \(side)）"
    }
    public static func stackNote(_ pack: MoguPack, map k: String, door e: WalkedExit) -> String? {
        guard let x = e.ax, let y = e.ay else { return nil }
        let all = (pack.maps[k]?.exits ?? []).filter { $0.ax != nil && $0.ay != nil }
        let col = all.filter { abs($0.ax! - x) <= 12 }
        let row = all.filter { abs($0.ay! - y) <= 10 && abs($0.ax! - x) <= 30 }
        let vertical = col.count >= row.count
        let group = (vertical ? col : row).sorted { vertical ? $0.ay! < $1.ay! : $0.ax! < $1.ax! }
        guard group.count >= 2, let i = group.firstIndex(where: { $0.to == e.to && $0.ax == x && $0.ay == y }) else { return nil }
        func short(_ t: String) -> String { let n = pack.maps[t]?.name ?? t; return n.components(separatedBy: ", ").last ?? n }
        let (before, after) = vertical ? ("下面", "上面") : ("右边", "左边")
        let near = i > 0 ? "在去 \(short(group[i - 1].to)) 的\(before)" : "在去 \(short(group[i + 1].to)) 的\(after)"
        return "这一\(vertical ? "竖排" : "排") \(group.count) 个门，\(vertical ? "从上往下" : "从左往右")第 \(i + 1) 个，\(near)"
    }

    public static func hint(_ pack: MoguPack, from: String, goal g: Goal, me: Double?, at: (x: Double?, y: Double?)? = nil, viewW: Double? = nil, mazeDone: Int? = nil) -> NavHint? {
        func arrow(_ fx: Double, _ ax: Double?, _ ay: Double?, _ what: String, _ here: String, door: Bool = false) -> NavHint {
            // 整张图里的位置都知道：1 点 = 游戏里 16 点，大图滚动也准
            var abs2 = ax.flatMap { a in at?.x.map { a - $0 } }
            // 会滚动的大图、还没对上整张图的位置：小地图跟着人走，人在画面正中；画面顶到图的两头时人才偏到一边，这时能算出在整张图哪里
            // 整张图多宽：量过的小地图尺寸优先，没有才用门的位置推
            let fullW = pack.maps[from]?.w
            if abs2 == nil, scrolls(fx, ax, viewW, full: fullW), let a = ax, let w = viewW, let m = me {
                let full = fullW ?? a / fx
                if m < 0.4 { abs2 = a - m * w } else if m > 0.6 { abs2 = a - (full - (1 - m) * w) }
                // 人在画面正中：只知道人离两头至少半个画面；目标在那之外，方向就是确定的
                else if a < w / 2 - 4 { return NavHint(dir: .left, text: "往左，\(what)") }
                else if a > full - w / 2 + 4 { return NavHint(dir: .right, text: "往右，\(what)") }
            }
            let dy = ay.flatMap { a in at?.y.map { a - $0 } } ?? 0
            let v0 = abs(dy) < 7 ? "" : dy < 0 ? "上" : "下"
            // 会滚动的大图、还没对上自己在整张图的哪里：不能按画面比例指方向，更不能说“就在这一带”（Henesys 指到 Jay 旁边说到了 Chief Stan）
            if abs2 == nil, scrolls(fx, ax, viewW, full: fullW) { return NavHint(dir: .none, text: "\(what)：在这张图\(MoguPack.side(fx))") }
            guard abs2 != nil || me != nil else { return NavHint(dir: .none, text: "\(what)在\(MoguPack.side(fx))") }
            let d = abs2 ?? (fx - me!) * 100
            // 离得还远时只指左右：平台、梯子不一定通过去，先往上爬常常是白爬（Henesys 一会叫上一会叫下）；高低只在旁边写一句
            let near = abs(d) < (abs2 != nil ? 30 : 12)
            let v = near ? v0 : ""
            let level = near || dy == 0 ? "" : dy < -7 ? "（在上面）" : dy > 7 ? "（在下面）" : ""
            if abs(d) < 3.5 {
                if !v.isEmpty { return NavHint(dir: v == "上" ? .up : .down, text: "往\(v)，\(what)") }
                // 门：不是终点，不打 ✓。自己的高度读不出时不能说“到门口了”（2026-11-27 Perion：去 Perion Street Corner 的门在上面一层，
                // 人站在地面另一扇门 To the Dungeon 旁边，被说成“到了 ✓”）
                if door { return NavHint(dir: .up, text: ay != nil && at?.y != nil ? "到门口了，" + here : "门在这一带（高低看不出，可能在上面一层），找到门" + here) }
                return NavHint(dir: .here, text: here)
            }
            let dir: NavHint.Dir = v.isEmpty ? (d < 0 ? .left : .right) : v == "上" ? (d < 0 ? .upLeft : .upRight) : (d < 0 ? .downLeft : .downRight)
            // 括号只留一对（箭头条按括号分两行）：“（在上面）”并进前面的括号里
            let full = level.isEmpty || !what.hasSuffix("）") ? what + level : what.dropLast() + "，" + level.dropFirst()
            return NavHint(dir: dir, text: "往\(d < 0 ? "左" : "右")\(v)，\(full)")
        }
        // 图内传送（迷宫、跳跳图）：走过去比按传送点难得多时，先带去该按 ↑ 的传送点
        func viaWarp(_ tx: Double, _ ty: Double) -> NavHint? {
            guard let x = at?.x, let y = at?.y, let w = mazeNext(pack, map: from, at: (x, y), done: mazeDone) ?? warpPlan(pack, map: from, at: (x, y), to: (tx, ty)) else { return nil }
            let W = pack.width(from) ?? max(w.ax + 10, 100)
            return arrow(min(1, max(0, w.ax / W)), w.ax, w.ay, "走到传送点按 ↑", "按 ↑ 传送", door: true)
        }
        // 站在陷阱传送点上：红叉（用户 2026-11-28 嫌一长串字傻）
        func trapNote(_ h: NavHint) -> NavHint {
            guard let x = at?.x, let y = at?.y, (pack.maps[from]?.warps ?? []).contains(where: { $0.trap == true && abs($0.ax - x) <= 5 && abs($0.ay - y) <= 5 }) else { return h }
            return NavHint(dir: .trap, text: "别按 ↑ 陷阱")
        }
        if from == g.map {
            if let tx = g.ax, let ty = g.ay, let h = viaWarp(tx, ty) { return trapNote(h) }
            guard let x = g.fx else {
                // 目的地没走过：带到它前面的图，再找门
                if let n = g.next { return NavHint(dir: .none, text: "在这张图找去 \(n) 的门") }
                return NavHint(dir: .here, text: "到了，就在这张图")
            }
            return trapNote(arrow(x, g.ax, g.ay, g.label.components(separatedBy: "（")[0], "就在这一带"))
        }
        // 从自己现在站的地方算最快的路（高图里挑近的门、能走隐藏门捷径就走）
        let me2 = at.flatMap { a in a.x.flatMap { x in a.y.map { (x: x, y: $0) } } }
        guard let r = pack.route(from: from, to: g.map, at: me2), let s = r.first, let m = pack.maps[s.to] else { return nil }
        let left = r.count > 1 ? "（还有 \(r.count) 张图）" : ""
        if let e = pack.maps[from]?.exits.first(where: { $0.to == s.to }), let ax = e.ax, let ay = e.ay, let h = viaWarp(ax, ay) { return trapNote(h) }
        if let e = pack.maps[from]?.exits.first(where: { $0.to == s.to }) {
            // 隐藏门：没有蓝圈，只说“进门”玩家找不到（2026-11-30 Magic Library 顶上去 The Circulation Desk 的门）。写明看不见、大概在哪一层
            if e.hid == true {
                let pos = MoguPack.side(e.fx) + (vertical(pack, map: from, ay: e.ay).map { "、\($0)" } ?? "")
                // 箭头条第一行放得下的只有十几个字：最要紧的“在哪”放前面（2026-11-30 “在左边、最上面”被省略号吃掉）
                // 一竖排叠着好几个隐藏门（The Forest North of Ellinia 左边 VIII、VII、II）：自己的高低算偏一点就进错洞，按顺序说是第几个
                let stack = stackNote(pack, map: from, door: e).map { "\($0)，" } ?? ""
                let h = arrow(e.fx, e.ax, e.ay, "隐藏门（\(stack)看不见，站上去按 ↑ 去 \(m.name)\(left)）", "隐藏门就在这\(stack.isEmpty ? "，" : "（\(stack.dropLast())）")按 ↑ 去 \(m.name)\(left)", door: true)
                // 自己位置不知道时 arrow 只会写左右：补上高低和“看不见”
                var out = h.dir == .none ? NavHint(dir: .none, text: "隐藏门在\(pos)（看不见，站上去按 ↑ 去 \(m.name)\(left)）") : h
                out.title = twoLines(out, what: "隐藏门 → \(shortName(m.name))").0
                out.detail = ([stackNote(pack, map: from, door: e, short: true), out.dir == .none ? "在\(pos)" : nil, "看不见，站上去按 ↑", level(out.text), r.count > 1 ? "还有 \(r.count) 张图" : nil] as [String?]).compactMap { $0 }.joined(separator: " · ")
                return out
            }
            // 看得见的门挨在一起（Free Market Entrance 一排门）：一样按顺序说
            let stack = stackNote(pack, map: from, door: e)
            var out = arrow(e.fx, e.ax, e.ay, "进门去 \(m.name)\(stack.map { "（\($0)）" } ?? left)", "按 ↑ 去 \(m.name)\(stack.map { "（\($0)）" } ?? left)", door: true)
            out.title = twoLines(out, what: "门 → \(shortName(m.name))").0
            out.detail = ([stackNote(pack, map: from, door: e, short: true), out.dir == .up || out.dir == .here ? "按 ↑" : nil, level(out.text), r.count > 1 ? "还有 \(r.count) 张图" : nil] as [String?]).compactMap { $0 }.joined(separator: " · ")
            if out.detail?.isEmpty == true { out.detail = nil }
            return out
        }
        if let x = m.exits.first(where: { $0.to == from })?.lx { return arrow(x, nil, nil, "回 \(m.name) 的门（推测）\(left)", "门应该在这一带，按 ↑ 试试") }
        return NavHint(dir: .none, text: "找去 \(m.name) 的门（位置没记下）")
    }
}

/// 导航条下面的示意小地图：没有小地图的室内图、或者要走隐藏门（游戏小地图上也不画）时，按资料画出这张图的门、NPC、要去的地方和自己。
/// 坐标都是资料里的整图位置（小地图点，左上原点，1 点 = 16 像素）。
public struct MapSketch: Equatable, Sendable {
    public struct Spot: Equatable, Sendable { public var x: Double, y: Double, name: String }
    public var w: Double, h: Double
    public var doors: [Spot] = [], npcs: [Spot] = []
    /// 要去的地方（门或 NPC）；hidden：是隐藏门
    public var goal: Spot?, hidden = false
    public var me: Spot?
    /// 底图（OSMS 渲染图文件名；渲染图像素 = 整图位置 × 16）
    public var img: String?
    /// 显示哪一块（整图位置）：小图整张，大图只截目标和自己附近
    public var vx = 0.0, vy = 0.0, vw = 0.0, vh = 0.0

    /// indoor：这张图没有小地图（室内，或小地图收起来了、又不知道自己在哪）。有小地图的图不画
    public static func make(_ pack: MoguPack, map k: String, goal g: WalkNav.Goal, me: (x: Double?, y: Double?)?, indoor: Bool) -> MapSketch? {
        guard let m = pack.maps[k] else { return nil }
        var s = MapSketch(w: 0, h: 0)
        for e in m.exits where e.hid != true { if let x = e.ax, let y = e.ay { s.doors.append(Spot(x: x, y: y, name: pack.maps[e.to]?.name ?? "")) } }
        for (n, v) in (pack.npcs?[k] ?? [:]).sorted(by: { $0.key < $1.key }) where v.count == 3 { s.npcs.append(Spot(x: v[1], y: v[2], name: n)) }
        if g.map == k {
            if let x = g.ax, let y = g.ay { s.goal = Spot(x: x, y: y, name: g.label) }
        } else if let r = pack.route(from: k, to: g.map, at: me.flatMap { a in a.x.flatMap { x in a.y.map { (x: x, y: $0) } } }), let st = r.first, let e = m.exits.first(where: { $0.to == st.to }), let x = e.ax, let y = e.ay {
            s.goal = Spot(x: x, y: y, name: pack.maps[st.to]?.name ?? st.to); s.hidden = e.hid == true
        }
        // 只在没有小地图的室内图画（2026-11-30 用户：有小地图的图里另画一张对不上、看不懂，箭头带过去就行；以前要走隐藏门时也画）
        guard indoor, s.goal != nil else { return nil }
        if let x = me?.x, let y = me?.y { s.me = Spot(x: x, y: y, name: "") }
        let all = s.doors + s.npcs + [s.goal!] + (s.me.map { [$0] } ?? [])
        s.w = max(pack.width(k) ?? 0, (all.map(\.x).max() ?? 0) + 4)
        s.h = max(m.h ?? 0, (all.map(\.y).max() ?? 0) + 4)
        s.img = m.img
        // 小图：门、NPC、目标、自己都在内、往外留一圈（渲染图四周有黑边，按图宽图高截会截歪、切掉地板）；
        // 超过 1280×960 像素的大图（Ellinia 高 5000 像素）只截目标和自己周围，缩下去才看得清
        let maxW = 80.0, maxH = 60.0
        let bx0 = max(0, all.map(\.x).min()! - 14), bx1 = all.map(\.x).max()! + 14
        let by0 = max(0, all.map(\.y).min()! - 10), by1 = all.map(\.y).max()! + 8
        if bx1 - bx0 <= maxW && by1 - by0 <= maxH { (s.vx, s.vy, s.vw, s.vh) = (bx0, by0, bx1 - bx0, by1 - by0) }
        else {
            let focus = [s.goal!] + (s.me.map { [$0] } ?? [])
            let x0 = focus.map(\.x).min()! - 12, x1 = focus.map(\.x).max()! + 12
            let y0 = focus.map(\.y).min()! - 10, y1 = focus.map(\.y).max()! + 10
            s.vw = min(s.w, max(x1 - x0, 50)); s.vh = min(s.h, max(y1 - y0, 34))
            // 太细长的拉回 3:1 以内
            s.vw = min(s.w, max(s.vw, s.vh / 1.5)); s.vh = min(s.h, max(s.vh, s.vw / 3))
            s.vx = min(max(0, (x0 + x1) / 2 - s.vw / 2), max(0, s.w - s.vw))
            s.vy = min(max(0, (y0 + y1) / 2 - s.vh / 2), max(0, s.h - s.vh))
        }
        return s
    }
}
