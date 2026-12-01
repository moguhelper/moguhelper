// 升级助手和任务规划：全部用 OSMS 开源数据（怪的等级、经验、血、回避；每张图刷哪些怪几只、刷怪上限；任务卡）算，不看网上攻略。
// 估算都是“大概”：不知道玩家的攻击力，只按怪的经验、血量、数量比；命中按常见公式估。
import Foundation

public enum LevelPlan {
    /// 一张适合打的图
    public struct Spot: Sendable, Equatable {
        public var key: String, name: String
        /// 这张图上适合打的怪：名字、等级、几只
        public var mobs: [(name: String, lv: Int, n: Int)] { zip(names, zip(lvs, counts)).map { ($0, $1.0, $1.1) } }
        var names: [String], lvs: [Int], counts: [Int]
        /// 刷满一轮大概多少经验（按刷怪上限折算）
        public var round: Int
        /// 从现在这张图走几张图（不知道就 nil）
        public var hops: Int?
        public var score: Double
        /// 每小时大概多少经验：实测（自己在这张图打过 10 分钟以上）或按实测比例换算的估算；没有实测数据时 nil
        public var perHour: Int? = nil
        /// 自己在这张图打过几分钟（实测）
        public var measured: Int? = nil
        /// 面板一行：“Ant Tunnel I · 僵尸蘑菇 Lv.24 ×18 · 一轮约 2,300 经验 · 走 3 张图”
        public var line: String {
            let m = mobs.prefix(2).map { "\(MobIndex.zh($0.name) ?? $0.name) Lv.\($0.lv) ×\($0.n)" }.joined(separator: "、")
            let rate = perHour.map { " · 每小时约 \($0.formatted()) 经验" + (measured.map { "（你打过 \($0) 分钟）" } ?? "（估算）") } ?? " · 一轮约 \(round.formatted()) 经验"
            return "\(MapNames.short(name)) · \(m)" + rate + (hops.map { $0 == 0 ? " · 就在这张图" : " · 走 \($0) 张图" } ?? "")
        }
    }

    /// 打得动的等级范围：比自己低 8 级到高 2 级（高太多打不中、掉血快；低太多经验少）
    public static func band(_ level: Int) -> ClosedRange<Int> { max(1, level - 8)...(level + 2) }

    /// 按等级推荐打怪的图：每张图把等级合适的怪“经验 × 只数”加起来，按刷怪上限折算；
    /// 图上有比自己高 5 级以上的怪（会被打死）、BOSS 图、城镇不算。再按远近稍微扣一点。
    /// stats：自己的属性（读到了的话）——按平均伤害算打一只要几下、按命中算打得中的比例，排“打一下得多少经验”
    /// measured：自己打过的图（图 key → 每小时经验、打了几分钟），10 分钟以上才算（2026-11-30：推荐用上自己的真实效率）
    public static func spots(level: Int, pack: MoguPack, from: String?, stats: CharStats? = nil, limit: Int = 5, measured: [String: (perHour: Int, minutes: Int)] = [:]) -> [Spot] {
        let ok = band(level)
        var cands: [Spot] = []
        for (k, ms) in pack.mobs ?? [:] {
            guard let m = pack.maps[k], m.isTown != true else { continue }
            var names: [String] = [], lvs: [Int] = [], counts: [Int] = [], sum = 0, total = 0, danger = false, eff = 0.0, hitsAll = 0.0
            for (n, v) in ms {
                guard let info = MobIndex.info(n) else { continue }
                let c = max(1, v.count > 1 ? v[1] : 1)
                total += c
                if info.lv > level + 4 || info.boss == true { danger = true; break }
                guard ok.contains(info.lv), info.invincible != true, info.passive != true else { continue }
                names.append(info.en); lvs.append(info.lv); counts.append(c); sum += c * info.exp
                // 知道自己的攻击：打一只要几下（扣一点怪的防御）、打得中的比例 → 每打一下的经验
                if let dmg = stats?.avgDamage, dmg > 0 {
                    let per = max(1, dmg - Double(info.pdd ?? 0) * 0.5)
                    let hits = (Double(info.hp) / per).rounded(.up)
                    let hit = accNeeded(info, level: level).flatMap { need in stats?.accuracy.map { min(1, Double($0) / Double(need)) } } ?? 1
                    eff += Double(c * info.exp) * hit / hits; hitsAll += Double(c) * hits
                }
            }
            guard !danger, sum > 0 else { continue }
            // 刷怪上限：同时最多这么多只，刷新点再多也只算这么多
            let scale = m.cap.map { total > 0 ? min(1, Double($0) / Double(total)) : 1 } ?? 1
            let round = Int(Double(sum) * scale)
            let order = counts.indices.sorted { counts[$0] > counts[$1] }
            // 有属性：按“打一下得多少经验 × 一轮的量”排（同样多的经验，怪血少、打得中的图更快）
            let base = hitsAll > 0 ? eff / max(1, hitsAll / Double(max(1, counts.reduce(0, +)))) * scale : Double(round)
            cands.append(Spot(key: k, name: m.name, names: order.map { names[$0] }, lvs: order.map { lvs[$0] }, counts: order.map { counts[$0] }, round: round, hops: nil, score: base))
        }
        // 自己打过的图：实测每小时经验 ÷ 估算分 = 换算比例（取中位数），估算的图也换成每小时经验；
        // 打得越久越信实测（30 分钟以上全信），没打过的用换算的估算
        let real = cands.compactMap { c in measured[c.key].flatMap { $0.minutes >= 10 && c.score > 0 ? (c.key, Double($0.perHour) / c.score, $0) : nil } }
        if !real.isEmpty {
            // 偏低的中位数：宁可低估没打过的图，别让估算盖过自己的真实数据
            let ratio = real.map(\.1).sorted()[(real.count - 1) / 2]
            for i in cands.indices {
                let est = cands[i].score * ratio
                if let m = measured[cands[i].key], m.minutes >= 10 {
                    let w = min(1, Double(m.minutes) / 30)
                    cands[i].perHour = Int(Double(m.perHour) * w + est * (1 - w)); cands[i].measured = m.minutes
                } else { cands[i].perHour = Int(est) }
                cands[i].score = Double(cands[i].perHour ?? 0)
            }
        }
        // 先按经验挑前 40 张，再算远近（算路要时间）
        var top = Array(cands.sorted { ($0.score, $1.key) > ($1.score, $0.key) }.prefix(40))
        for i in top.indices {
            if let f = from { top[i].hops = f == top[i].key ? 0 : pack.route(from: f, to: top[i].key)?.count }
            // 近优先（用户定）：远一张图打个折，走 4 张图约剩一半；连不到的当 8 张
            top[i].score = top[i].score / (1 + 0.25 * Double(top[i].hops ?? 8))
        }
        return Array(top.sorted { ($0.score, $1.key) > ($1.score, $0.key) }.prefix(limit))
    }

    /// 同一等级段里最划算的怪：每点血给多少经验（经验 ÷ 血）高的在前；BOSS、打不动的不算
    public static func bestMobs(level: Int, limit: Int = 6) -> [MobIndex.Mob] {
        let ok = band(level)
        return Array(MobIndex.all.filter { ok.contains($0.lv) && $0.boss != true && $0.invincible != true && $0.hp > 0 && $0.maps?.isEmpty == false }
            .sorted { (Double($0.exp) / Double($0.hp), $1.en) > (Double($1.exp) / Double($1.hp), $0.en) }.prefix(limit))
    }

    /// 打这只怪大概要多少命中才每下都打得中（怀旧服常用的估算：(55 + 2 × 怪比自己高的级数) × 怪的回避 ÷ 15）。没有回避数据就 nil
    public static func accNeeded(_ m: MobIndex.Mob, level: Int) -> Int? {
        guard let e = m.eva, e > 0 else { return nil }
        return Int((Double(55 + 2 * max(0, m.lv - level)) * Double(e) / 15).rounded(.up))
    }
}

public enum QuestPlanner {
    /// 一个能接的任务
    public struct Pick: Sendable, Equatable {
        public var title: String, giver: String?, place: String?, minLevel: Int?, exp: Int, meso: Int
        /// 前置任务（推断做过的）
        public var after: String?
        public var hops: Int?
        public var line: String {
            "\(title) · " + (giver.map { "找 \($0)" + (place.map { "（\(MapNames.short($0))）" } ?? "") } ?? "不知道找谁") + (exp > 0 ? " · 经验 \(exp.formatted())" : "") + (hops.map { $0 == 0 ? " · 就在这张图" : " · 走 \($0) 张图" } ?? "")
        }
    }

    /// 现在能接的任务：等级够、前置任务做过（正在做的任务往前的整条线都算做过；done 是知道做完的）、没在做的。
    /// 活动任务、职业任务不是自己职业的不列。按经验高、近的排。active：正在做的任务标题
    public static func available(level: Int, active: Set<String>, done: Set<String> = [], pack: MoguPack?, from: String?, limit: Int = 6) -> [Pick] {
        let byTitle = Dictionary(QuestCards.cards.map { ($0.title, $0) }, uniquingKeysWith: { a, _ in a })
        // 正在做的任务的前置，一路往前都做过
        var finished = done
        var queue = Array(active)
        while let t = queue.popLast() {
            for p in byTitle[t]?.prev ?? [] where !finished.contains(p) { finished.insert(p); queue.append(p) }
        }
        let job = JobName.current.flatMap(JobName.base)
        var out: [Pick] = []
        for c in QuestCards.cards where c.id.hasPrefix("osms.") {
            guard !active.contains(c.title), !finished.contains(c.title), !c.title.hasPrefix("[Event]") else { continue }
            if let n = c.level?.min, n > level { continue }
            // 低太多的（比自己低 15 级以上）经验少，不推
            if let n = c.level?.min, n < level - 15 { continue }
            if let p = c.prev, !p.allSatisfy(finished.contains) { continue }
            // 要城镇居民等级的（捐献任务）：等级看不到——2 级以上不列；1 级要做过这个城的入籍任务（“To Henesys, the Prairie Town”）
            if let need = c.also?.first(where: { $0.type == "citizenship" }) {
                guard (need.grade ?? 1) <= 1, let town = need.town, finished.contains(where: { $0.hasPrefix("To ") && $0.contains(town) }) else { continue }
            }
            if c.also?.contains(where: { $0.type != "citizenship" }) == true { continue }   // 要制作技能的不推
            // 职业任务只列自己职业的
            if QuestCards.jobScore([c.start?.npc, c.end?.npc], job: job) == 0,
               QuestCards.jobNpcs.values.contains(where: { $0.contains(c.start?.npc ?? "") || $0.contains(c.end?.npc ?? "") }),
               c.title.contains("Instructor") || c.title.contains("Qualification") || c.title.contains("Journey") { continue }
            var pk = Pick(title: c.title, giver: c.start?.npc, place: c.start?.place, minLevel: c.level?.min, exp: c.reward?.exp ?? 0, meso: c.reward?.meso ?? 0, after: c.prev?.first)
            if let pack, let f = from, let g = pk.giver, let goal = WalkNav.npcGoal(NpcFact(npc: g, place: pk.place, src: .card), pack: pack, from: f) {
                pk.hops = goal.map == f ? 0 : pack.route(from: f, to: goal.map)?.count
            }
            out.append(pk)
        }
        // 经验高的在前，同样的近的在前；告示板发的（城镇居民任务）一样排
        // 远一张图掉得多（用户定的选图规则：近优先）；同名的（捐献任务换东西）只留一个
        func score(_ p: Pick) -> Double { Double(p.exp) / (1 + 0.25 * Double(p.hops ?? 8)) }
        var seenT = Set<String>()
        return Array(out.sorted { (score($0), $1.title) > (score($1), $0.title) }.filter { seenT.insert($0.title).inserted }.prefix(limit))
    }

    /// 任务线进度：这条线一共几个、这是第几个、最后一个给什么（顺着 prev / next 排）
    public struct Chain: Sendable, Equatable {
        public var arc: String, index: Int, total: Int
        /// 整条线剩下的任务加起来的经验
        public var expLeft: Int
        /// 最后一个任务给的东西
        public var finalItems: [String]
        public var line: String {
            "任务线「\(arc)」第 \(index)/\(total) 个" + (expLeft > 0 ? " · 做完还能拿约 \(expLeft.formatted()) 经验" : "")
                + (finalItems.isEmpty ? "" : " · 最后给 " + finalItems.prefix(3).map { ItemNames.zh($0) ?? $0 }.joined(separator: "、"))
        }
    }
    public static func chain(_ title: String) -> Chain? {
        guard let c = QuestCards.forJob(QuestCards.cards.filter { $0.title == title }).first, let arc = c.arc else { return nil }
        let byTitle = Dictionary(QuestCards.cards.filter { $0.arc == arc }.map { ($0.title, $0) }, uniquingKeysWith: { a, _ in a })
        // 往前找到线头
        var head = c, seen: Set<String> = [c.title]
        while let p = head.prev?.first(where: { byTitle[$0] != nil }), !seen.contains(p), let pc = byTitle[p] { head = pc; seen.insert(p) }
        var list = [head], cur = head
        seen = [head.title]
        while let n = cur.next, !seen.contains(n), let nc = byTitle[n] { list.append(nc); seen.insert(n); cur = nc }
        guard list.count >= 2, let i = list.firstIndex(where: { $0.title == title }) else { return nil }
        let left = list[i...].reduce(0) { $0 + ($1.reward?.exp ?? 0) }
        let last = list.last?.reward
        let items = (last?.items?.map(\.n) ?? []) + (last?.pick?.first?.items.prefix(1).map { $0 } ?? [])
        return Chain(arc: arc, index: i + 1, total: list.count, expLeft: left, finalItems: items)
    }

    /// 顺路一起做：这个任务要打的怪 / 要收集的东西，别的正在做的任务也要。返回“另一个任务：一起的东西”
    public static func together(_ title: String, with others: [String]) -> [(quest: String, shared: [String])] {
        func wants(_ t: String) -> Set<String> {
            let cs = QuestCards.forJob(QuestCards.cards.filter { $0.title == t })
            var s = Set<String>()
            for c in cs { for st in c.steps { if let w = st.what { s.insert(w); if st.do == "collect" { s.formUnion(st.from ?? []) } } } }
            // 收集的东西是怪掉的：怪名也算（Blue Mushroom Cap → Blue Mushroom）
            for w in s where !MobIndex.isMob(w) { if let m = MobIndex.names.filter({ w.hasPrefix($0 + " ") }).max(by: { $0.count < $1.count }) { s.insert(m) } }
            return s
        }
        let mine = wants(title)
        guard !mine.isEmpty else { return [] }
        var out: [(String, [String])] = []
        for o in others where o != title {
            let shared = mine.intersection(wants(o)).filter { MobIndex.isMob($0) }.sorted()
            if !shared.isEmpty { out.append((o, shared)) }
        }
        return out
    }
}
