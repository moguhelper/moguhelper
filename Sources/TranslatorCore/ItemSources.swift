// 任务卡（QuestCards.json，OSMS 开源数据）和自己写的经验（QuestTips.json）。
import Foundation

/// 任务东西怎么弄到（QuestTips.json，自己写的，公开版也带）
/// 一样东西怎么弄到（自己的话写的事实）：npc 去找谁（做、换、送进跳跳图）；shops 哪几家店卖（带去最近的）；maps 在哪张图地上捡、打箱子
public struct QuestTip: Decodable, Sendable { public var tip: String, npc: String?, mobs: [String]?; public var shops: [String]? = nil, maps: [String]? = nil }
/// 组队任务一关的思路（自己的话）。pick：要试的组合（从 of 里挑 n 个）
public struct StageGuide: Decodable, Sendable, Equatable {
    public struct Pick: Decodable, Sendable, Equatable { public var of: [String], n: Int, note: String? }
    public var map: String, title: String, lines: [String], pick: Pick?
    /// 全部组合，从小到大
    public var combos: [String] {
        guard let p = pick, p.n > 0, p.n <= p.of.count else { return [] }
        func go(_ from: Int, _ k: Int) -> [[String]] {
            if k == 0 { return [[]] }
            guard from <= p.of.count - k else { return [] }
            return (from...(p.of.count - k)).flatMap { i in go(i + 1, k - 1).map { [p.of[i]] + $0 } }
        }
        return go(0, p.n).map { $0.joined() }
    }
}
/// 任务卡（知识包，docs/任务卡与知识包设计.md）：攻略整理出的事实。没有这个文件时就只用自己写的经验
public enum QuestCards {
    struct Step: Decodable { var `do`: String; var what: String?; var n: Int?; var from: [String]?; var `where`: [String]?; var huntAt: [String: [String]]?
        /// 不用去弄：start 接任务时给的，prev 上一个任务给的
        var got: String?
        /// from 从哪来：“物品名”（Orange Mushroom Cap → Orange Mushroom，确定）、“任务说明”（句子里读的，推测）
        var fromWhy: String? }
    /// why：交给谁的依据（读的是 OSMS 说明哪一句）；sure=false：完成段没明说，是推的（界面上打“？”）
    struct Place: Decodable { var npc: String?; var place: String?; var why: String?; var sure: Bool? }
    struct Card: Decodable {
        var id: String, title: String, arc: String?, start: Place?, end: Place?, steps: [Step]
        /// 对话用的事实（从 OSMS 说明里提取，不是原文）：提到的 NPC、物品、“她/他的孩子”
        struct Talk: Decodable { var who: [String]?; var items: [String]?; var kid: String? }
        var talk: Talk?
        /// 任务说明的指纹（QuestPrint，不是原文）
        var fp: [UInt32]?
        var prev: [String]?
        /// 任务线里的下一个任务
        var next: String?
        /// 几级才能接（OSMS level.min）；能反复做的任务
        struct Level: Decodable { var min: Int? }
        var level: Level?
        var `repeat`: Bool?
        var reward: QuestReward?
        /// 别的条件：城镇居民等级（citizenship，town + grade）、制作技能
        struct Also: Decodable { var type: String; var town: String?; var grade: Int? }
        var also: [Also]?
        /// 轮换任务（每周从一组里抽几个）
        struct Rotation: Decodable { var group: String?; var cadence: String?; var pool_size: Int?; var select_count: Int? }
        var rotation: Rotation?
        /// 换成经验的格式：说明是按事实拼的中文，标“攻略整理”
        var note: QuestTips.Note {
            let need = steps.filter { $0.do == "kill" || $0.do == "collect" }.compactMap(\.what)
            var parts: [String: String] = [:]
            for st in steps {
                guard let w = st.what else { continue }
                var t: [String] = []
                if let f = st.from, !f.isEmpty { t.append((f.count == 1 ? "只有 " : "") + f.joined(separator: "、") + " 掉") }
                let maps = st.where ?? st.huntAt?.values.first ?? []
                if !maps.isEmpty { t.append("多在 " + maps.prefix(3).joined(separator: "、")) }
                if !t.isEmpty { parts[w] = t.joined(separator: "；") + "（攻略整理，没核实）" }
            }
            let start = start?.npc.map { n in n + (start?.place.map { "（\($0)）" } ?? "") }
            // 卡上没写交给谁就是不知道：别拿接任务的人顶上（Alex's Request 因此判成“交给 Alex”）
            return QuestTips.Note(keys: [title], title: title, npc: end?.npc, town: end?.place, from: start, need: need,
                                  text: parts.isEmpty ? "" : parts.map { "\($0.key)：\($0.value)" }.sorted().joined(separator: "；"), parts: parts.isEmpty ? nil : parts, card: id, sure: end?.sure)
        }
    }
    struct Pack: Decodable { var cards: [Card] }
    static let cards: [Card] = {
        let u = ProcessInfo.processInfo.environment["CT_QUESTCARDS"].map { URL(fileURLWithPath: $0) } ?? Bundle.main.url(forResource: "QuestCards", withExtension: "json")
        // OSMS 的标题有的带多余的空格、句号（“Asking After Mr. Pickall, the Town Resident ” 和不带空格的是同一个任务的两个版本），
        // 不去掉的话截断的标题对上两个、谁都不认（2026-11-29 交给谁：不知道）
        var cs = u.flatMap { try? Data(contentsOf: $0) }.flatMap { try? JSONDecoder().decode(Pack.self, from: $0) }?.cards ?? []
        func norm(_ t: String) -> String { var x = t.trimmingCharacters(in: .whitespaces); while x.hasSuffix(".") && !x.hasSuffix("..") { x.removeLast(); x = x.trimmingCharacters(in: .whitespaces) }; return x }
        for i in cs.indices { cs[i].title = norm(cs[i].title); cs[i].prev = cs[i].prev?.map(norm); cs[i].next = cs[i].next.map(norm); cs[i].arc = cs[i].arc.map(norm) }
        return cs
    }()
    public static var count: Int { cards.count }
    /// 全部任务标题（检查用）
    public static var allTitles: [String] { cards.map(\.title) }
    /// 每张卡的交给谁（检查用）：标题、NPC、地方、是不是推的
    public static var turnIns: [(title: String, npc: String?, place: String?, sure: Bool)] { cards.map { ($0.title, $0.end?.npc, $0.end?.place, $0.end?.sure != false) } }
    /// 任务卡上所有发任务、交任务的 NPC（认任务正文里的人名用）
    public static let npcNames: Set<String> = Set(cards.flatMap { [$0.start?.npc, $0.end?.npc].compactMap { $0 } }.filter { !$0.localizedCaseInsensitiveContains("board") })
    /// 加上任务说明里提到的人（对话框名牌纠正用：Anne 只出现在 talk.who 和交任务人里）
    public static let talkNames: [String] = Array(npcNames.union(cards.flatMap { $0.talk?.who ?? [] })).sorted()
    /// 职业任务同名（Finding the Instructor 四个职业各一张）：按自己的职业挑那张。职业 → 这个职业的转职官、教官
    static let jobNpcs: [String: Set<String>] = [
        "Warrior": ["Dances with Balrog", "Warrior Job Instructor"], "Magician": ["Grendel the Really Old", "Magician Job Instructor"],
        "Bowman": ["Athena Pierce", "Bowman Job Instructor"], "Thief": ["Dark Lord", "Thief Job Instructor"]]
    /// 同名几张时只留自己职业的（不知道职业、或都不像职业任务就原样）
    static func forJob(_ cs: [Card], job: String? = JobName.current.flatMap(JobName.base)) -> [Card] {
        guard cs.count > 1, let j = job, let mine = jobNpcs[j] else { return cs }
        let all = jobNpcs.values.reduce(Set<String>()) { $0.union($1) }
        func who(_ c: Card) -> Set<String> { Set([c.start?.npc, c.end?.npc].compactMap { $0 }) }
        guard cs.contains(where: { !who($0).isDisjoint(with: all) }) else { return cs }
        let keep = cs.filter { !who($0).isDisjoint(with: mine) }
        return keep.isEmpty ? cs : keep
    }
    /// 经验 / 卡片的交给谁、谁发是不是自己职业的人（同名职业任务挑哪张）
    static func jobScore(_ npcs: [String?], job: String? = JobName.current.flatMap(JobName.base)) -> Int {
        guard let j = job, let mine = jobNpcs[j] else { return 0 }
        return npcs.contains { $0.map(mine.contains) ?? false } ? 1 : 0
    }
    static func card(_ id: String) -> Card? { cards.first { $0.id == id } }
    /// 同一条任务线里，以它为前置的下一张卡由谁发：只有一个人、不是告示板才算（推出来的，没核实）
    static func chainNext(_ c: Card) -> Place? {
        guard let arc = c.arc else { return nil }
        let next = cards.filter { $0.arc == arc && ($0.prev ?? []).contains(c.title) }
        let who = Set(next.map { $0.start?.npc ?? "" })
        guard who.count == 1, let w = who.first, !w.isEmpty, !w.localizedCaseInsensitiveContains("board") else { return nil }
        return next.first?.start
    }
    /// 任务卡上这样东西 / 这种怪要几个（各任务的都算）
    static func counts(_ name: String) -> [Int] {
        cards.flatMap(\.steps).filter { $0.what.map { Fuzzy.similar($0, name, tolerance: 0.15) } ?? false }.compactMap(\.n)
    }
    /// 要打的怪、掉东西的怪
    static let mobs: Set<String> = Set(cards.flatMap { c in c.steps.flatMap { ($0.do == "kill" ? [$0.what].compactMap { $0 } : []) + ($0.from ?? []) + Array(($0.huntAt ?? [:]).keys) } })
    static let items: Set<String> = Set(cards.flatMap { $0.steps.filter { $0.do == "collect" }.compactMap(\.what) })
    /// 东西 → 谁掉（只有一种怪掉的才算）
    static let from: [String: String] = {
        var out: [String: String] = [:]
        // 任务说明句子里读的（fromWhy 任务说明）只对那一个任务算，不当成“这样东西就是它掉的”（Leaf 好多怪都掉）
        for st in cards.flatMap(\.steps) where st.do == "collect" && st.fromWhy != "任务说明" { if let w = st.what, let f = st.from, f.count >= 1 { out[w] = out[w] ?? f[0] } }
        return out
    }()
    /// 怪、东西 → 去哪几张图
    static let spots: [String: [String]] = {
        var out: [String: [String]] = [:]
        for st in cards.flatMap(\.steps) {
            if st.do == "kill", let w = st.what, let m = st.where { out[w] = out[w] ?? m }
            for (mob, m) in st.huntAt ?? [:] { out[mob] = out[mob] ?? m; if let w = st.what { out[w] = out[w] ?? m } }
        }
        return out
    }()
}

public enum QuestTips {
    private struct File: Decodable { var items: [String: QuestTip], quests: [String: String]?, quiz: [Quiz]?, rides: [Ride]?, guides: [StageGuide]?; var drops: [String: [String]]?; var notes: [Note]?; var from: [String: String]? }
    struct Note: Decodable { var keys: [String], title: String?, npc: String?, town: String?, from: String?, need: [String], text: String, parts: [String: String]?
        /// 从任务卡来的：卡的 id；自己写的经验是 nil
        var card: String? = nil
        /// 卡上的交给谁是推的（完成段没明说）
        var sure: Bool? = nil }
    /// 自己玩的经验：这样东西在哪张图捡到过
    public static func places(_ item: String) -> [String] { file?.drops?[item] ?? [] }
    /// 自己玩的经验：这个任务怎么做。任务名里有这个词，或要的东西全对上
    public static func note(text: String, items: [String]) -> String? { match(text, items)?.text }
    /// 这样东西、这种怪去哪：任务卡上的（OSMS 刷得最多的图）在前，再是自己捡到过的
    public static func spots(_ item: String) -> [String] {
        let a = QuestCards.spots[item] ?? []
        return a + places(item).filter { !a.contains($0) }
    }
    /// 这样东西打谁掉；是怪就是它自己
    public static func mob(_ n: String) -> String? { QuestCards.mobs.contains(n) || MobIndex.isMob(n) ? n : fromAll[n] }
    /// 这一步的经验：start 接、end 交，其余是怪名、东西名
    public static func part(_ k: String, text: String, items: [String]) -> String? { match(text, items)?.parts?[k] }
    /// 这种怪掉的（经验里写过的）
    public static func drops(of m: String) -> [String] { fromAll.filter { $0.value == m }.keys.sorted() }
    /// 东西 → 谁掉：自己写的优先，再用任务卡的
    /// 经验里每样东西写的 mobs（Seedling → Ghost Stump）也算：以前只读顶上的 from，写了 mobs 的东西带不了路（2026-11-29 Planting Trees）
    static let fromAll: [String: String] = (file?.from ?? [:])
        .merging((file?.items ?? [:]).compactMapValues { $0.mobs?.first }) { a, _ in a }
        .merging(QuestCards.from) { a, _ in a }
    /// 东西 → 谁掉（全部）：经验里写的 mobs，没有就 fromAll 那一个
    public static func dropMobs(_ item: String) -> [String] {
        if let m = file?.items[item]?.mobs, !m.isEmpty { return m }
        return fromAll[item].map { [$0] } ?? []
    }
    /// 任务正文里写的谁掉：“Get Winston 50 Seedlings from Ghost Stumps at Excavation Sites” → Ghost Stump。
    /// 只认怪物名单里有的（复数去掉 s / es）
    public static func dropMobs(text: String) -> [String] {
        guard let re = try? NSRegularExpression(pattern: "\\b(?:from|by)\\s+(?:the\\s+)?((?:[A-Z][A-Za-z'’.]*\\s?){1,4})") else { return [] }
        var out: [String] = []
        for m in re.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
            guard let r = Range(m.range(at: 1), in: text) else { continue }
            var words = text[r].split(separator: " ").map(String.init)
            while !words.isEmpty {
                let w = words.joined(separator: " ")
                let cands = [w, w.hasSuffix("es") ? String(w.dropLast(2)) : w, w.hasSuffix("s") ? String(w.dropLast()) : w]
                if let hit = cands.first(where: { MobIndex.isMob($0) }), let name = MobIndex.info(hit)?.en {
                    if !out.contains(name) { out.append(name) }
                    break
                }
                words.removeLast()
            }
        }
        return out
    }
    /// 怪的中文名（QuestNames.json 里定好的译名）
    public static func mobZh(_ n: String) -> String? { MobIndex.zh(n) }
    /// 经验里写过的怪（英文名）
    public static var mobNames: [String] { QuestCards.mobs.union(MobIndex.names).sorted() }
    /// 认花一两个字母的怪名、东西名（Ribber Pig）→ 经验里写过的正确写法。没写过、差太多返回 nil
    public static func snap(_ n: String) -> String? { targetSnap.fix(n) }
    private static let targetSnap = NameSnap(Set(fromAll.keys).union(fromAll.values).union(QuestCards.mobs).union(QuestCards.items).union(MobIndex.names).sorted(), rule: .targets)
    public static func title(text: String, items: [String]) -> String? { match(text, items)?.title }
    /// 交任务的 NPC 在哪
    public static func town(text: String, items: [String]) -> String? { match(text, items)?.town }
    /// 找谁接、在哪：Nella（Kerning City）
    public static func from(text: String, items: [String]) -> String? {
        match(text, items).flatMap { n in n.from ?? n.npc.map { $0 + (n.town.map { "（\($0)）" } ?? "") } }
    }
    /// 日志用：对上的是哪条经验（自己写的 / 任务卡），没对上返回 nil
    public static func matched(text: String, items: [String]) -> String? {
        guard let n = match(text, items) else { return nil }
        return (n.keys.first ?? "?") + ((file?.notes ?? []).contains { $0.keys == n.keys } ? "（自己写的经验）" : "（任务卡）")
    }
    /// 这个任务交给谁
    public static func npc(text: String, items: [String]) -> String? { match(text, items)?.npc }
    /// 自己写的经验在前，任务卡补上没写过的任务
    static let notes: [Note] = {
        let own = file?.notes ?? []
        let have = Set(own.flatMap(\.keys))
        return own + QuestCards.cards.filter { !have.contains($0.title) }.map(\.note)
    }()
    static func match(_ text: String, _ items: [String]) -> Note? {
        let l = notes
        // 任务名出现在正文里（任务窗口、追踪框的小标题）：几张都对上时取名字最长的、再看要的东西
        let hit = l.filter { $0.keys.contains { text.localizedCaseInsensitiveContains($0) } }
        if hit.count > 1 {
            // 同名的职业任务：自己职业的那张优先
            let best = hit.max { a, b in
                (a.keys.map(\.count).max() ?? 0, QuestCards.jobScore([a.npc, a.from]), a.need.filter(items.contains).count) < (b.keys.map(\.count).max() ?? 0, QuestCards.jobScore([b.npc, b.from]), b.need.filter(items.contains).count)
            }
            return best
        }
        if let n = hit.first { return n }
        // 只认要的东西：两样以上全对上、而且只有一张
        let byNeed = l.filter { $0.need.count >= 2 && $0.need.allSatisfy(items.contains) }
        return byNeed.count == 1 ? byNeed[0] : byNeed.first { n in (file?.notes ?? []).contains { $0.keys == n.keys } }
    }
    /// 这张图（组队任务的一关）怎么过
    public static func guide(map: String) -> StageGuide? { file?.guides?.first { $0.map == map } }
    /// 找 NPC 坐船、传送（单向；回程另写一条）
    struct Ride: Decodable { var from: String, npc: String, to: String, how: String }
    static var rides: [Ride] { file?.rides ?? [] }
    struct Quiz: Decodable { var npc: String, ids: [Int], keys: [String: [String]], answers: [Answer]? }
    struct Answer: Decodable { var ask: [String], pick: String }
    /// 核实过的答案：题目里的词都有、选项里只有一项对得上才给（按文字认，选项打乱也对）
    public static func answer(body: String, options: [String]) -> Int? {
        // B、P、D 和 i、l、1 当同一个字母（蓝色带下划线的选项 “Betty” 常认成 “petty”，2026-11-29）
        func n(_ s: String) -> String { String(s.lowercased().filter { $0.isLetter || $0.isNumber }.map { "pdb".contains($0) ? "b" : "il1".contains($0) ? "l" : $0 }) }
        let b = n(body)
        for a in (file?.quiz ?? []).flatMap({ $0.answers ?? [] }) where a.ask.allSatisfy({ b.contains(n($0)) }) {
            let hit = options.indices.filter { n(options[$0]).contains(n(a.pick)) }
            if hit.count == 1 { return hit[0] }
            let near = options.indices.filter { Fuzzy.similar(options[$0], a.pick, tolerance: 0.2) }
            if hit.isEmpty, near.count == 1 { return near[0] }
        }
        return nil
    }
    /// 出题的 NPC（名字允许认错一个字母）。是就返回这一题的要点；对不上是哪题时给全部
    public static func quiz(npc: [String], body: String) -> [String]? {
        guard let q = file?.quiz?.first(where: { z in npc.contains { $0.trimmingCharacters(in: .whitespaces).caseInsensitiveCompare(z.npc) == .orderedSame || z.npc.count >= 6 && abs($0.count - z.npc.count) <= 2 && Fuzzy.similar($0, z.npc, tolerance: 0.2) } }) else { return nil }
        // 没写要点的 NPC：平时也有菜单，只有问到认得的题才算考题
        if q.ids.isEmpty {
            let k = body.lowercased().filter { $0.isLetter || $0.isNumber }
            return (q.answers ?? []).contains { $0.ask.allSatisfy { k.contains($0.lowercased().filter { $0.isLetter || $0.isNumber }) } } ? [] : nil
        }
        let b = body.lowercased()
        func hits(_ id: Int) -> Int { (q.keys[String(id)] ?? []).filter { k in b.range(of: "\\b" + NSRegularExpression.escapedPattern(for: k) + "\\b", options: .regularExpression) != nil }.count }
        let best = q.ids.map(hits).max() ?? 0
        // 题目里一个关键词都没对上：不是在出题（可能是认错了 NPC），不列要点
        guard best > 0 else { return nil }
        return q.ids.filter { hits($0) == best }.compactMap(quest)
    }
    private static let file: File? = {
        let u = Bundle.main.url(forResource: "QuestTips", withExtension: "json") ?? Bundle.module.url(forResource: "QuestTips", withExtension: "json")
        return u.flatMap { try? Data(contentsOf: $0) }.flatMap { try? JSONDecoder().decode(File.self, from: $0) }
    }()
    public static let all: [String: QuestTip] = file?.items ?? [:]
    /// 这样东西的经验（带路、“还不知道在哪”时说怎么弄）
    public static func tip(_ item: String) -> QuestTip? { file?.items[item] }
    /// 这个任务的要点（自己的话）
    public static func quest(_ id: Int) -> String? { file?.quests?[String(id)] }
    private static let keys = all.keys.sorted().map { ($0, Fuzzy.normalize($0)) }
    /// 名字允许认错一两个字母（短名字不许）
    public static func find(_ item: String) -> QuestTip? {
        if let t = all[item] { return t }
        let k = Fuzzy.normalize(item)
        guard k.count >= 5 else { return nil }
        if let h = keys.first(where: { $0.1 == k }) { return all[h.0] }
        let lim = k.count >= 10 ? 2 : 1
        let hits = keys.filter { $0.1.count >= 5 && Fuzzy.distance($0.1, k, limit: lim) <= lim }
        return hits.count == 1 ? all[hits[0].0] : nil
    }
}
