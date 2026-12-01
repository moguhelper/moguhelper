// 任务模型（重构第 1 步，2026-11-27）：任务 = 任务卡（步骤、交给谁）+ 自己看到的（接没接、每步进度、谁那里显示可完成）
// → 步骤清单 + 能不能交 + 下一步。面板、带路以后都只照它画，不再各自判断。
// 只用事实，不认冒险岛的画面：读屏的结果当“看到的”交进来；换游戏只换任务卡和读屏。
// 规矩：
// - 任务身份是卡上的英文标题（翻译出来的中文每次可能不一样，不能当身份）。
// - 卡上写了的不加问号；卡上是“收集”的就是收集（盖子不会变成“打”）。
// - 看不到进度 = 不知道，不当成做完；卡上步骤是空的 = 资料里没有，不是“什么都不用做”。
// - 卡上有步骤时，读到的名字对不上任何一步就丢掉（认花的）；卡上没步骤时，看到什么记什么（来源标“看到的”）。
import Foundation

/// 读屏看到的一个任务（任务窗口、追踪框、NPC 对话）
public struct QuestSeen: Sendable, Equatable {
    /// 屏幕上的英文标题（可能认花）
    public var title: String
    /// 正文（英文，找“交给谁”用；没有就空）
    public var text = ""
    /// 接没接：true 进行中 / false 可接 / nil 看不出来
    public var accepted: Bool? = nil
    /// 读到的进度：名字 → [有几个, 要几个]
    public var progress: [String: [Int]] = [:]
    public init(title: String, text: String = "", accepted: Bool? = nil, progress: [String: [Int]] = [:]) {
        self.title = title; self.text = text; self.accepted = accepted; self.progress = progress
    }
}

public struct QuestStep: Sendable, Equatable {
    public enum Kind: String, Sendable { case kill = "打", collect = "收集" }
    public enum Source: String, Sendable { case card = "任务卡", note = "自己写的经验", seen = "看到的" }
    public var kind: Kind
    /// 英文名（卡上的写法）
    public var what: String
    /// 要几个：卡上写的，看到进度时以看到的为准；不知道是 nil
    public var need: Int?
    /// 有几个：没看到是 nil（= 不知道，不是 0）
    public var have: Int?
    /// 打哪种怪掉（收集的东西）
    public var from: [String] = []
    /// from 是推的：资料里没写谁掉，按这个任务要打的怪算（Searching for Fossils：化石被绿蘑菇、斧头树桩偷走了）
    public var fromGuess = false
    /// 去哪几张图（打怪的多在哪、东西掉的怪多在哪）
    public var maps: [String] = []
    public var src: Source
    /// 不用去弄的东西：“start” 接任务时 NPC 给的，“prev” 上一个任务给的（OSMS start_items / 前置任务的奖励）
    public var given: String? = nil
    /// 做完没有：看到进度才知道
    public var done: Tri {
        guard let have, let need else { return .unknown }
        return have >= need ? .yes : .no
    }
}

public struct QuestState: Sendable, Equatable {
    public enum Next: Sendable, Equatable {
        /// 还没接：去找谁接（不知道是 nil）
        case accept(NpcFact?)
        /// 做第几步（steps 里的下标）
        case step(Int)
        /// 去交（不知道交给谁是 nil）
        case turnIn(NpcFact?)
        /// 资料里没写要做什么、也没看到进度
        case unknown
    }
    /// 卡上的英文标题；没对上卡就是屏幕上读到的
    public var title: String
    /// 对上的任务卡（同名几个版本的取第一个）；nil = 卡上没有这个任务
    public var cardId: String?
    /// 正文里要带东西、打怪（卡没对上时用来判断能不能直接去交）
    public var asksForThings = false
    /// 怎么认出是这张卡的（日志用）：正文指纹命中几个
    public var matchNote: String?
    public var accepted: Tri
    public var steps: [QuestStep]
    /// 找谁接、交给谁
    public var giver: NpcFact?
    public var turnIn: NpcFact?
    /// 几级才能接（任务卡）；能反复做
    public var minLevel: Int?
    public var repeatable = false
    /// 奖励（任务卡）；轮换任务的说明（“每周轮换”）
    public var reward: QuestReward?
    public var rotation: String?
    /// 奖励一行中文，按自己的职业挑
    public var rewardText: String? { reward.map { $0.text(job: JobName.current.flatMap(JobName.base)) }.flatMap { $0.isEmpty ? nil : $0 } }
    /// 只要找人说话：OSMS 全量卡上没有要打、要带的（OSMS 的要求是完整的，空 = 真的不用，不是“资料里没有”）
    public var talkOnly = false
    /// 同一条任务线接下来的任务要什么（任务正文常把后面要带的东西一起写出来，Mrs. Ming Ming's Second Worry）
    public struct Need: Sendable, Equatable { public var what: String, n: Int?, kill: Bool }
    public struct Later: Sendable, Equatable { public var title: String, needs: [Need] }
    public var later: [Later] = []
    /// 读到了但对不上卡上任何一步的名字（日志用）
    public var dropped: [String] = []

    /// 能不能交：有没做完的 = 不能；每步都看到做完 = 能；其余不知道
    public var ready: Tri {
        if steps.contains(where: { $0.done == .no }) { return .no }
        if !steps.isEmpty, steps.allSatisfy({ $0.done == .yes }) { return .yes }
        if talkOnly, steps.isEmpty, accepted == .yes { return .yes }
        return .unknown
    }

    /// 下一步：没接 → 去接；有没做完（或不知道做没做）的步骤 → 按卡上的顺序做第一个；都做完 → 去交；
    /// 卡上没步骤、也没看到进度 → 知道交给谁就去找他（推出来的会带 sure = false），否则不知道
    public var next: Next {
        if accepted == .no { return .accept(giver) }
        if let i = steps.firstIndex(where: { $0.done == .no }) ?? steps.firstIndex(where: { $0.done == .unknown }) { return .step(i) }
        if !steps.isEmpty { return .turnIn(turnIn) }
        // 卡没对上、也没看到进度：正文说要带东西、打怪（“Bring the … to Pia”），不知道齐没齐就别叫去交（用户定：东西没齐不带去交）
        if cardId == nil, asksForThings { return .unknown }
        return turnIn.map { .turnIn($0) } ?? .unknown
    }

    /// 日志用一行
    public var summary: String {
        let s = steps.map { "\($0.kind.rawValue) \($0.what) \($0.have.map(String.init) ?? "?")/\($0.need.map(String.init) ?? "?")〔\($0.src.rawValue)〕" }.joined(separator: "，")
        let n: String
        switch next {
        case .accept(let f): n = "去接" + (f.map { " \($0.label)" } ?? "（不知道找谁）")
        case .step(let i): n = "\(steps[i].kind.rawValue) \(steps[i].what)"
        case .turnIn(let f): n = "去交" + (f.map { " \($0.label)〔\($0.src.rawValue)〕" } ?? "（不知道交给谁）")
        case .unknown: n = "不知道"
        }
        return "\(title)\(cardId == nil ? "（卡上没有）" : "")\(matchNote.map { "〔\($0)〕" } ?? "")：接了 \(accepted.rawValue)；\(s.isEmpty ? "步骤不知道" : s)；能交 \(ready.rawValue)；下一步 \(n)" + (dropped.isEmpty ? "" : "；丢掉认花的 \(dropped)") + (rewardText.map { "；奖励 " + $0 } ?? "") + (rotation.map { "；" + $0 } ?? "") + (talkOnly ? "；只要说话" : "") + (later.isEmpty ? "" : "；后面要 " + later.map { "\($0.title)：" + $0.needs.map { ($0.kill ? "打 " : "") + $0.what + ($0.n.map { " ×\($0)" } ?? "") }.joined(separator: "、") }.joined(separator: " | "))
    }

    // MARK: 算出来

    /// 同一条任务线的后一个任务，游戏里列表和标题还写前一个的名字（“Shawn the Excavator's Re…” 里其实是 Eliminate Monsters from the Site，
    /// 正文前面先是目标那几行，卡上的标题不在开头，2026-11-29）。同一任务线里：正文里写了它的标题 +2，看到的进度名字是它要的 +1 一个；
    /// 比现在认的那张高才换
    static func arcSibling(_ title: String, seen: QuestSeen) -> String {
        let mine = QuestCards.cards.first { $0.title == title }
        guard let arc = mine?.arc ?? QuestCards.cards.first(where: { $0.arc == title })?.arc else { return title }
        let text = seen.text.lowercased()
        let names = seen.progress.keys.map { $0.lowercased() }
        // 正文里出现的、这条线上各卡要的东西；被更长的名字包住的不算（Snail Shell ⊂ Rainbow-colored Snail Shell）
        let found = Set(QuestCards.cards.filter { $0.arc == arc }.flatMap { $0.steps.compactMap { $0.what?.lowercased() } }.filter { $0.count >= 6 && text.contains($0) })
        let inText = found.filter { w in !found.contains { $0 != w && $0.contains(w) } }
        func score(_ c: QuestCards.Card) -> Int {
            var n = text.contains(c.title.lowercased()) && c.title != arc ? 2 : 0
            let wants = c.steps.compactMap { $0.what?.lowercased() }
            n += names.filter { k in wants.contains { Fuzzy.similar($0, k, tolerance: 0.2) } }.count
            // 正文（任务摘要 “Bring the Rainbow-colored Snail Shell to Pia”）里写了它要的东西也算（2026-11-30 Legend of the Snail 正文没读到标题那行，就对不上卡、直接叫去交）
            if names.isEmpty, wants.contains(where: { inText.contains($0) }) { n += 1 }
            return n
        }
        let sibs = QuestCards.cards.filter { $0.arc == arc }
        guard sibs.count > 1 else { return title }
        let cur = mine.map(score) ?? 0
        let best = sibs.map { ($0.title, score($0)) }.max { $0.1 < $1.1 }
        if let b = best, b.1 > cur, b.0 != title, sibs.filter({ score($0) == b.1 }).count == 1 { return b.0 }
        return title
    }

    /// 任务卡 + 看到的 → 任务状态。names：见过的 NPC 名字（从正文读“交给谁”用）
    public static func make(_ seen: QuestSeen, names: [String] = []) -> QuestState {
        // 正文开头就是卡上的标题：以它为准。任务窗口左边列表里写的常是任务线的名字（截断的 “Mrs. Ming Ming's Secon…”），
        // 右边正文开头才是现在这个任务（“Estelle's Request …”，2026-11-28 用户截图）
        // 正文开头常是窗口标题本身（截断的任务线名 “Mrs. Ming Ming's Secon...”）：先去掉，再看正文开头是哪个任务
        var body = seen.text.trimmingCharacters(in: .whitespaces)
        let head = seen.title.trimmingCharacters(in: .whitespaces)
        if !head.isEmpty, body.lowercased().hasPrefix(head.lowercased()) { body = String(body.dropFirst(head.count)).trimmingCharacters(in: .whitespaces) }
        // 先按正文指纹认（不看标题）：认得出就以它为准；认不出（正文太短、几张卡说明一样）才走下面按标题的老办法
        let byText = QuestPrint.best(seen.text)
        var title = byText?.title ?? QuestCards.current(in: body) ?? QuestCards.current(in: seen.text) ?? QuestCards.titleSnap.fix(seen.title) ?? QuestCards.title(prefix: seen.title, text: seen.text + " " + seen.progress.keys.joined(separator: " ")) ?? QuestCards.title(in: seen.title) ?? QuestCards.title(in: seen.text) ?? seen.title
        if byText == nil { title = Self.arcSibling(title, seen: seen) }
        var same = QuestCards.forJob(QuestCards.cards.filter { $0.title == title })
        if let h = byText, let c = QuestCards.cards.first(where: { $0.id == h.id }) { same = [c] }
        // 同名好几个版本、各要不同的东西（Donating to Henesys 有 17 个）：看到了进度就只留对得上的那几个，别把 17 样全算成要交的
        if same.count > 1, !seen.progress.isEmpty {
            let names = Array(seen.progress.keys)
            let hit = same.filter { c in c.steps.contains { st in st.what.map { w in names.contains { Fuzzy.similar($0, w, tolerance: 0.2) } } ?? false } }
            if !hit.isEmpty { same = hit }
        }
        var st = QuestState(title: title, cardId: same.first?.id, accepted: seen.accepted.map { $0 ? .yes : .no } ?? (seen.progress.isEmpty ? .unknown : .yes), steps: [])
        st.minLevel = same.compactMap { $0.level?.min }.min()
        st.repeatable = same.contains { $0.repeat == true }
        st.reward = same.first?.reward
        st.talkOnly = !same.isEmpty && same.allSatisfy { $0.id.hasPrefix("osms.") && $0.steps.isEmpty }
        // 任务线后面几张（顺着 next 走，最多 3 张）要打、要带的
        var cur = same.first, seenTitles: Set<String> = [title]
        while let c = cur, let nx = c.next, !seenTitles.contains(nx), st.later.count < 3, let n = QuestCards.cards.first(where: { $0.title == nx }) {
            seenTitles.insert(nx)
            let needs = n.steps.compactMap { s in s.what.map { Need(what: $0, n: s.n, kill: s.do == "kill") } }
            if !needs.isEmpty { st.later.append(Later(title: nx, needs: needs)) }
            cur = n
        }
        _ = seenTitles
        if let r = same.compactMap(\.rotation).first {
            let when = ["weekly": "每周", "daily": "每天"][r.cadence ?? ""] ?? "定期"
            st.rotation = "\(when)轮换" + (r.pool_size.map { n in "（\(n) 个里抽 \(r.select_count ?? 1) 个）" } ?? "")
        }

        // 步骤：卡上的（同名几个版本的取并集，要几个对不上的写不知道）
        for s in same.flatMap(\.steps) {
            guard let w = s.what, let kind = QuestStep.Kind(cardDo: s.do) else { continue }
            if let i = st.steps.firstIndex(where: { $0.what == w && $0.kind == kind }) {
                if st.steps[i].need != s.n { st.steps[i].need = nil }
                continue
            }
            let maps = s.where ?? s.huntAt?.values.first ?? QuestCards.spots[w] ?? []
            var step = QuestStep(kind: kind, what: w, need: s.n, from: s.from ?? QuestTips.fromAll[w].map { [$0] } ?? [], maps: maps, src: .card)
            step.given = s.got
            // 谁掉是从任务说明句子里读的（OSMS 没有掉落）：界面写“（推测）”
            if s.fromWhy == "任务说明" { step.fromGuess = true }
            st.steps.append(step)
        }
        // 卡上没有步骤：自己写的经验里要的东西
        if st.steps.isEmpty, let note = QuestTips.match(title + " " + seen.text, []), note.card == nil {
            for w in note.need { st.steps.append(QuestStep(kind: QuestTips.mob(w) == w ? .kill : .collect, what: w, need: nil, from: QuestTips.fromAll[w].map { [$0] } ?? [], src: .note)) }
        }

        // 看到的进度：名字对回步骤上的写法；卡上有步骤时对不上的丢掉，没步骤时照记
        let needs = st.steps.map { QuestCore.Need(name: $0.what, kill: $0.kind == .kill, n: $0.need) }
        for name in seen.progress.keys.sorted() {
            guard let p = seen.progress[name], p.count == 2 else { continue }
            if let c = QuestCore.canonical(name, needs: needs.isEmpty ? nil : needs) {
                if let i = st.steps.firstIndex(where: { $0.what == c }) {
                    // 卡上的写法本身读到了：以它为准，不让认花的那份盖掉
                    if st.steps[i].have != nil, c != name { continue }
                    st.steps[i].have = p[0]; st.steps[i].need = p[1]
                } else {
                    let w = MobIndex.fix(c) ?? ItemNames.fix(c) ?? c
                    st.steps.append(QuestStep(kind: MobIndex.isMob(w) ? .kill : .collect, what: w, need: p[1], have: p[0], from: QuestTips.fromAll[w].map { [$0] } ?? [], src: .seen))
                }
            } else { st.dropped.append(name) }
        }

        // 接任务时给的、上一个任务给的：接了就在背包里（没看到进度时当作有了）
        if st.accepted == .yes { for i in st.steps.indices where st.steps[i].given != nil && st.steps[i].have == nil { st.steps[i].have = st.steps[i].need } }
        // 收集的东西资料里没写谁掉：多半是这个任务要打的怪掉的（任务正文常写“被 X 偷走了”），标推测
        // 经验里写了谁掉（items 的 mobs）、任务正文里写了 “from Ghost Stumps”：用它们（不算推测）
        let textMobs = QuestTips.dropMobs(text: seen.text)
        for i in st.steps.indices where st.steps[i].kind == .collect && st.steps[i].given == nil {
            if st.steps[i].from.isEmpty || st.steps[i].from.count == 1 && QuestTips.dropMobs(st.steps[i].what).count > 1 { st.steps[i].from = QuestTips.dropMobs(st.steps[i].what) }
            if st.steps[i].from.isEmpty, st.steps.filter({ $0.kind == .collect }).count == 1 { st.steps[i].from = textMobs }
        }
        let killMobs = st.steps.filter { $0.kind == .kill }.map(\.what)
        for i in st.steps.indices where st.steps[i].kind == .collect && st.steps[i].from.isEmpty && st.steps[i].given == nil && !killMobs.isEmpty {
            st.steps[i].from = killMobs; st.steps[i].fromGuess = true
        }

        // 找谁接：卡上的；交给谁：自己看到的 → 经验 / 卡 → 正文 → 任务线推（QuestFacts，规则不变）
        if let s = same.first?.start, let n = s.npc { st.giver = NpcFact(npc: n, place: s.place, src: .card) }
        if let n = TurnInBook.shared.start[title]?.max(by: { $0.value < $1.value })?.key { st.giver = NpcFact(npc: n, place: st.giver?.npc == n ? st.giver?.place : nil, src: .seen) }
        st.turnIn = QuestFacts.turnIn(text: title + " " + seen.text, items: st.steps.map(\.what), names: names)
        st.matchNote = byText?.note
        st.asksForThings = seen.text.range(of: "\\b(bring|collect|gather|get me|hunt|defeat|take out|eliminate|retrieve|obtain)\\b", options: [.regularExpression, .caseInsensitive]) != nil
        return st
    }
}

extension QuestStep.Kind {
    init?(cardDo d: String) {
        switch d { case "kill": self = .kill; case "collect": self = .collect; default: return nil }
    }
}
