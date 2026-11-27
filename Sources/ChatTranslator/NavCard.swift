// 任务导航：打开任务详情时记住这个任务；识别小地图标题知道在哪张图；在侧边面板显示怎么走。只显示文字，不操作游戏。
import AppKit
import SwiftUI
import TranslatorCore

@MainActor
final class NavModel: ObservableObject {
    @Published private(set) var target: NavTarget? = UserDefaults.standard.data(forKey: "navTarget").flatMap { try? JSONDecoder().decode(NavTarget.self, from: $0) }
    /// find：还差这样东西，但没有哪里出的资料
    enum Goal: Equatable { case start, mob(String), find(String), end }
    @Published var goal: Goal = .end { didSet { if goal != oldValue { update() } } }
    /// 箭头要指的方向和话
    @Published private(set) var hint: NavHint?
    /// 正在拖动导航条
    @Published var moving = false
    /// 小地图标题读到的几行（交给走图记录认图；室内图收起的一行标题要靠它认）
    var onTitle: (([String]) -> Void)?
    /// 追踪框里某个目标涨了几个
    var onGain: ((String, Int) -> Void)?
    /// 没有怪物资料时：自己在这张图见过、打过的怪
    var seenMobs: (() -> [(name: String, lv: Int?, kills: Int)])?
    struct SeenMob: Equatable { var name: String, lv: Int?, kills: Int }
    @Published private(set) var seenHere: [SeenMob] = []
    func refreshSeen() {
        let l = (seenMobs?() ?? []).map { SeenMob(name: $0.name, lv: $0.lv, kills: $0.kills) }
        if l != seenHere { seenHere = l }
    }
    /// 这种怪是不是现在的任务要打的（打它，或收集它掉的）
    func taskMob(_ m: String) -> (text: String, done: Bool)? {
        guard target?.accepted == true || !progress.isEmpty else { return nil }
        if let p = progress[m], p.count == 2 { return p[0] >= p[1] ? ("任务 ✓", true) : ("任务 \(p[0])/\(p[1])", false) }
        if tipAll.contains(m) || tipMobs.contains(m) { return tipLeft(m).map { ("任务 \($0[0])/\($0[1])", false) } ?? ("任务 ✓", true) }
        return nil
    }
    /// 任务追踪里东西的数量（双复核用）
    var onCounts: (([(String, Int)]) -> Void)?
    var playerName: () -> String = { "" }
    var myLevel: () -> Int? = { nil }
    /// 还差等级：要几级才能交 / 才能接（够了、不知道自己几级就是 nil）
    var lackLevel: Int? {
        guard let t = target, let me = myLevel() else { return nil }
        let need = t.accepted == true ? t.level : nil
        return need.flatMap { me < $0 ? $0 : nil }
    }
    /// 现在只差等级：别指着去找 NPC
    var waitLevel: Int? { goal == .start || goal == .end ? lackLevel : nil }
    var client: OCRClient?
    private var seenMini = true
    /// 组队任务的这一关；试过的组合
    var stage: StageGuide? { walkHere?().flatMap { QuestTips.guide(map: $0) } }
    @Published var tried: Set<String> = []
    private var idleAt = Date.distantPast
    /// NPC 让选的几项（带答案、✗），说完就清空
    @Published private(set) var choices: [Entry] = []
    func setChoices(_ c: [Entry]) {
        guard c.map(\.chinese) != choices.map(\.chinese) else { return }
        choices = c; onQuestChange?()
    }
    // MARK: 没有地图资料时带路（自己走过的、朋友传的）
    @Published private(set) var walkGoals: [WalkNav.Goal] = []
    @Published private(set) var walkGoal: WalkNav.Goal?
    @Published private(set) var walkUnknown: [String] = []
    private var walkHint: NavHint?
    func setWalk(goals: [WalkNav.Goal], unknown: [String]) {
        if walkGoals != goals { walkGoals = goals }
        if walkUnknown != unknown { walkUnknown = unknown }
    }
    /// 打开任务就自动带路；自己点过别的就按点的，换了任务再自动
    private var walkPicked: String?
    func autoWalk() {
        guard let t = target, walkPicked != QuestOpen.key(t) else { return }
        // 只有确定齐了才算齐（没看到进度是“不知道”，不是齐了）
        let done = readyTri == .yes
        // 知道找谁接、找谁交的：按点中的这一步；点的那样没去过就不带，别带到别处
        let g = endNpc != nil || fromNpc != nil ? walkFor(goal) : WalkNav.auto(walkGoals, accepted: t.accepted == true, ready: done)
        if g != walkGoal {
            trace("nav: 自动带路 \(g?.label ?? "不带（东西没齐、不知道去哪收集）") 步骤 \(goal)；\(factsText)")
            walkGoal = g; walkHint = nil; updateHint()
        }
    }
    func setWalk(goal: WalkNav.Goal?) { walkPicked = target.map { QuestOpen.key($0) }; walkGoal = goal; walkHint = nil; onWalk?(); updateHint() }
    func setWalk(shortcut s: String?) { if s != shortcut { shortcut = s } }
    func setWalk(hint: NavHint?) { guard walkHint != hint else { return }; walkHint = hint; updateHint() }
    var onWalk: (() -> Void)?
    var active: Bool { walkGoal != nil || target != nil || stage != nil }
    /// 小地图窗口的位置（窗口内的点）
    private var miniRect: CGRect?
    /// 坐车 / 回城卷更快时的说明
    @Published private(set) var shortcut: String?
    /// 要的东西都够了，可以交
    var ready: Bool { target.map { NavDB.shared.next(progress, target: $0) == .end } ?? false }
    var onQuestChange: (() -> Void)?

    /// 任务目标的进度（名字 → [已有, 要几个]），打开任务详情时更新
    @Published private(set) var progress: [String: [Int]] = UserDefaults.standard.dictionary(forKey: "navProgress") as? [String: [Int]] ?? [:]
    init() {
        goal = Self.firstGoal(target); applyProgress(); updateHint()
    }

    /// 看到新的进度：打够了自动换下一个目标。进度没变就不动（不跟用户手动点的抢）
    /// sure：任务详情（不透明，读得准）；追踪框的要核对过才用
    private var progressGuard = ProgressGuard()
    func setProgress(_ objectives: [(name: String, count: String)], sure: Bool = true) {
        guard let t = target else { return }
        // 观察日志（回放测试用）：一行 JSON，只有文字
        if let d = try? JSONSerialization.data(withJSONObject: ["src": sure ? "任务窗口" : "追踪框", "quest": tipTitle ?? t.title, "obj": objectives.map { [$0.name, $0.count] }], options: [.sortedKeys]), let j = String(data: d, encoding: .utf8) { trace("obs: \(j)") }
        var read = NavDB.shared.progress(objectives, target: t)
        if !sure { read = progressGuard.accept(read, now: progress) }
        // 追踪框里的数涨了：告诉走图记录（公开版记“这张图有这种怪”）
        if !sure { for (k, v) in read { if let o = progress[k], o.count == 2, v.count == 2, o[1] == v[1], v[0] > o[0], v[0] - o[0] <= 10 { onGain?(k, v[0] - o[0]) } } }
        var old = progress
        // 核对（QuestCore）：这次读到、卡上没有的写一行；以前存下的认花名字一起去掉
        let needs = QuestCore.needs(text: t.en ?? "")
        let lost = objectives.map(\.name).filter { read[$0] == nil && QuestCore.canonical($0, needs: needs) == nil }
        if !lost.isEmpty { trace("nav: 丢掉（任务卡上没有）\(lost)") }
        let c = QuestCore.clean(old, needs: needs)
        if !c.dropped.isEmpty { trace("nav: 清掉以前记下的认花名字 \(c.dropped)") }
        old = c.keep
        let u = QuestHelper.unify(read, with: old); read = u.read; for k in u.drop { old[k] = nil }
        let new = old.merging(read) { _, b in b }
        if !new.isEmpty, t.accepted == nil { var x = t; x.accepted = true; x.notStarted = false; setTarget(x) }
        guard new != progress else { return }
        progress = new
        UserDefaults.standard.set(new, forKey: "navProgress")
        applyProgress()
        updateHint()
        if let t = target, t.accepted == true { note(t, new) }
        trace("nav: 进度 \(new) → \(goal)")
    }
    private func applyProgress() {
        guard let t = target, !t.notStarted else { return }
        switch NavDB.shared.next(progress, target: t) {
        case .mob(let m): goal = .mob(m)
        case .end: goal = .end
        case .keep:
            // 现在这种怪的已经够了，剩下的不知道哪里出：别再指着已经打完的怪
            // 东西没齐也别指着去交
            var stuck = goal == .end || goal == .start && t.accepted == true
            if case .mob(let m) = goal { stuck = mobDone(m) }
            if case .find(let n) = goal, tipMob(n) == n ? tipLeft(n) == nil : progress[n].map({ $0[0] >= $0[1] }) ?? false { stuck = true }
            // 东西换成打哪种怪（按钮是怪）
            if case .find(let n) = goal, let m = tipMob(n), m != n { goal = .find(m) }
            if stuck, let n = progress.filter({ $0.value[0] < $0.value[1] }).keys.sorted().first { goal = .find(tipMob(n) ?? n) }
        }
    }
    /// 按钮上的进度：“ 75/75”
    func progressText(_ mob: String) -> String {
        // 打它本身的数在前（0/50），没有才看它掉的东西（0/30）
        let ns = (progress[mob].map { [$0] } ?? []) + counts(mob)
        if mobDone(mob) { return " ✓" }
        return ns.first { $0[0] < $0[1] }.map { " \($0[0])/\($0[1])" } ?? ""
    }
    /// 和这种怪有关的目标（打它本身，或它掉的东西）的进度
    private func counts(_ mob: String) -> [[Int]] {
        guard let t = target else { return [] }
        return progress.filter { $0.key == mob || NavDB.shared.mob(forObjective: $0.key, target: t) == mob }.map(\.value)
    }
    func mobDone(_ mob: String) -> Bool { let c = counts(mob); return !c.isEmpty && c.allSatisfy { $0[0] >= $0[1] } }
    enum State { case todo, doing, done
        var color: Color { switch self { case .todo: return .mSub; case .doing: return Color(nsColor: Maple.warn); case .done: return Color(nsColor: Maple.done) } }
    }
    var startState: State { target?.accepted == true ? .done : target?.notStarted == true ? .doing : .todo }
    func mobState(_ m: String) -> State { mobDone(m) ? .done : target?.accepted == true ? .doing : .todo }
    /// 一样东西：没有进度或 0 个 = 没开始
    func itemState(_ n: String) -> State { progress[n].map { $0[0] >= $0[1] ? .done : $0[0] > 0 ? .doing : .todo } ?? .todo }
    func countText(_ n: String) -> String { progress[n].map { " \($0[0])/\($0[1])" } ?? "" }
    /// 还没够、又没有哪里出的资料的东西
    /// 要收集、已经够了的（按钮上打绿色 ✓，和打怪一样别收起来）
    var doneItems: [String] {
        guard let t = target else { return [] }
        return progress.filter { $0.value.count == 2 && $0.value[0] >= $0.value[1] && NavDB.shared.mob(forObjective: $0.key, target: t) == nil && tipMob($0.key) == nil }.keys.sorted()
    }
    var unknownItems: [String] {
        guard let t = target else { return [] }
        return progress.filter { $0.value[0] < $0.value[1] && NavDB.shared.mob(forObjective: $0.key, target: t) == nil }.keys.sorted()
    }
    func useUp(_ n: String) -> Bool { target.map { NavDB.shared.useUp(n, target: $0) } ?? false }
    /// 目标的名字：资料里没有的任务用屏幕上认到、系统翻译的
    func name(_ n: String) -> String { target?.zh?[n] ?? QuestTips.mobZh(n) ?? (NavDB.shared.hasMob(n) ? NavDB.shared.mobName(n) : NavDB.shared.itemName(n)) }
    /// 资料里没有的任务：怎么做（经验）
    var tip: String? { target.flatMap { QuestTips.note(text: $0.en ?? "", items: progress.keys.sorted()) } }
    private var tipItems: [String] { progress.keys.sorted() }
    /// 找谁接、找谁交（经验里有的，或刚和谁说完话接的）
    var fromText: String? { target.flatMap { t in QuestTips.from(text: t.en ?? "", items: tipItems) ?? (t.giver ?? acceptedFrom(t)).map { g in g + (walkNpc?(g).map { "（\($0)）" } ?? "") } } }
    /// 早就接了、没看到是谁给的：正文里只提到一个 NPC 就是他（活动任务 “Maple Administrator is handing out gifts”）；没接的不猜，免得带错人
    private func acceptedFrom(_ t: NavTarget) -> String? {
        guard t.accepted == true else { return nil }
        return WalkNav.endNpc(text: t.en ?? "", names: npcNames?() ?? [])
    }
    var walkHere: (() -> String?)?
    /// 走过的图（按名字）→ 可以带去
    var walkMap: ((String) -> WalkNav.Goal?)?
    var tipTitle: String? { target.flatMap { QuestTips.title(text: $0.en ?? "", items: tipItems) } }
    /// 这一样要打谁（自己写的经验、任务卡、怪物资料）
    func tipMob(_ n: String) -> String? { target == nil ? nil : QuestTips.mob(n) }
    /// 知道交给谁：点哪个按钮，下面只写哪个（用户定，别混在一起）
    var stepwise: Bool { target != nil && endNpc != nil }
    var stepLines: [(String, State)] {
        guard let t = target else { return [] }
        func line(_ n: String, _ verb: String) -> (String, State) { (verb + " " + name(n) + countText(n) + (itemState(n) == .done ? " ✓" : ""), itemState(n)) }
        switch goal {
        case .start: return [(t.accepted == true ? "已经接了 ✓" : "找 \(fromText ?? "") 接任务", t.accepted == true ? .done : .doing)]
        case .find(let g):
            if tipMob(g) == nil { return [line(g, "收集")] }
            let drops = progress.keys.sorted().filter { $0 != g && tipMob($0) == g }
            return (progress[g] != nil ? [line(g, "打")] : []) + drops.map { line($0, "收集") }
        default:
            let left = tipMobs.map { "打 " + name($0) + tipCount($0) } + unknownItems.filter { tipMob($0) == nil }.map { "找 " + name($0) + countText($0) }
            if !left.isEmpty { return [("还不能交，先去" + left.joined(separator: "、"), .todo)] }
            // 什么都没看到不等于齐了：资料里没写要做什么就照实说
            switch readyTri {
            case .yes: return [("东西齐了，可以交了 ✓", .done)]
            case .no: return [("还不能交，东西没齐", .todo)]
            case .unknown:
                let who = endText ?? "交任务的人"
                return [stepsKnown ? ("还没看到进度，打开任务详情看一眼", .todo) : ("资料里没写这一步要做什么，先去找 " + who + (turnIn?.sure == false ? "（按任务线推的，没核实）" : ""), .doing)]
            }
        }
    }
    var stepTip: String? {
        let k: String
        switch goal { case .start: k = "start"; case .find(let n): k = n; default: k = "end" }
        return QuestTips.part(k, text: target?.en ?? "", items: tipItems)
    }
    /// 这个任务要打的怪，打够的也在
    var tipAll: [String] { Array(Set(progress.keys.compactMap { tipMob($0) })).sorted() }
    /// 还要打的怪（打它本身、它掉的东西合成一个）
    var tipMobs: [String] { Array(Set(unknownItems.compactMap { tipMob($0) })).filter { tipLeft($0) != nil }.sorted() }
    /// 这种怪还差多少：任务要的是它掉的东西（Pig's Ribbon）就只看东西够没够，别看以前误记的“打怪 0/20”
    private func tipLeft(_ m: String) -> [Int]? {
        let drops = progress.filter { $0.key != m && tipMob($0.key) == m && $0.value.count == 2 }
        if !drops.isEmpty { return drops.filter { $0.value[0] < $0.value[1] }.sorted { $0.key < $1.key }.first?.value }
        return (progress[m].map { [$0] } ?? []).first { $0.count == 2 && $0[0] < $0[1] }
    }
    func tipCount(_ m: String) -> String { tipLeft(m).map { " \($0[0])/\($0[1])" } ?? "" }
    var fromNpc: String? { fromText?.components(separatedBy: "（")[0] }
    /// 交给谁（判断层 QuestFacts）：经验、任务卡 → 正文 → 任务线推断；都没有就是不知道，不拿接任务的人顶上
    var turnIn: NpcFact? { target.flatMap { QuestFacts.turnIn(text: $0.en ?? "", items: tipItems, names: npcNames?() ?? []) } }
    var endNpc: String? { turnIn?.npc }
    /// 要做的事知不知道、能不能交（三种：能 / 不能 / 不知道）
    var stepsKnown: Bool { target.map { QuestFacts.stepsKnown(text: $0.en ?? "", items: tipItems, progress: progress) } ?? false }
    var readyTri: Tri { target.map { QuestFacts.ready(text: $0.en ?? "", items: tipItems, progress: progress) } ?? .unknown }
    var factsText: String { target.map { QuestFacts.describe(text: $0.en ?? "", items: tipItems, names: npcNames?() ?? [], progress: progress) } ?? "没有任务" }
    /// 见过的、资料里有的 NPC 名字（从任务正文里认交任务的人）
    var npcNames: (() -> [String])?
    private var endTown: String? { endNpc.flatMap { n in walkNpc?(n) ?? turnIn?.place } }
    var endText: String? { endNpc.map { n in (turnIn?.sure == false ? "可能是 " : "") + n + (endTown.map { "（\($0)）" } ?? "") } }
    func pick(_ g: Goal) {
        goal = g
        walkPicked = nil; onWalk?()
    }
    /// 点中的这一步要去哪张图
    var tipDest: String? {
        guard target != nil else { return nil }
        func at(_ who: String, _ p: String) -> String? {
            let h = walkHops?(p)
            if h == 0 { return "就在这张图：\(who)" }
            return "目的地：\(who) 在「\(p)」" + (h.map { "，走路 \($0) 张图" } ?? "，地图资料里连不到")
        }
        switch goal {
        case .start:
            guard let t = fromText, let n = fromNpc, let i = t.firstIndex(of: "（") else { return nil }
            return at(n, String(t[t.index(after: i)...].dropLast()))
        case .find(let n):
            // 和箭头带去的那张图一致
            if let g = walkFor(goal), let a = g.label.range(of: "（"), let b = g.label.range(of: "）", options: .backwards), a.upperBound <= b.lowerBound {
                return at(WalkNav.mobOf(g).map { name($0) } ?? name(n), String(g.label[a.upperBound..<b.lowerBound]))
            }
            let l = seenPlaces?(n) ?? []
            return (l.first { walkHops?($0) != nil } ?? l.first).flatMap { at(name(n), $0) }
        case .end: return endNpc.flatMap { n in endTown.flatMap { at(n, $0) } }
        default: return nil
        }
    }
    /// 点中的这一步，箭头带去哪
    private func walkFor(_ g: Goal) -> WalkNav.Goal? {
        switch g {
        case .start: fromNpc.flatMap { n in walkGoals.first { $0.label.hasPrefix("找 \(n)（") } }
        case .find(let n): walkGoals.first { $0.label.hasPrefix("捡 \(n)（") || $0.label.hasPrefix("打 \(n)（") }
            // 要的东西打谁掉：“打 Ribbon Pig” 也算 Pig's Ribbon、“打 Blue Mushroom” 也算 Blue Mushroom Cap
            ?? walkGoals.first { g in WalkNav.mobOf(g).map { m in QuestTips.mob(n) == m || n.lowercased().hasPrefix(m.lowercased() + " ") } ?? false }
            ?? (seenPlaces?(n) ?? []).lazy.compactMap { self.walkMap?($0) }.first
        case .end: endNpc.flatMap { n in walkGoals.first { $0.label.hasPrefix("找 \(n)（") } ?? endTown.flatMap { walkMap?($0) } }
        default: nil
        }
    }
    /// 没有资料表：东西捡到过的图、NPC 在哪张图、走过的图要走几张
    var walkNpc: ((String) -> String?)?
    var walkHops: ((String) -> Int?)?
    /// 还没接 → 去接；要打怪 → 先去打怪；否则去交
    private static func firstGoal(_ t: NavTarget?) -> Goal {
        if t?.notStarted == true { return .start }
        if let m = t?.mobs.first { return .mob(m) }
        return .end
    }

    func setTarget(_ t: NavTarget?) {
        guard t != target else { return }
        // 同一个任务、只是这次识别略有出入：进度和手动选的目标留着
        // 已经接了的不会变回没接（这次没看到进度而已）
        var t = t
        // 同名、要的东西完全不一样：是同一组里的另一个任务（看不到要的东西时当成同一个）
        if let a = t?.part, let b = target?.part, a != b, Set(a.split(separator: "|")).isDisjoint(with: b.split(separator: "|")) == false || NavTarget.samePart(a, b) { t?.part = b }
        // 以前存的任务没有 part：和已记下的进度比，一样都对不上也算另一个
        let mine = target?.part.map { Set($0.split(separator: "|").map(String.init)) } ?? Set(progress.keys)
        let other = t?.part != nil && !mine.isEmpty && t?.part != target?.part && (target?.part != nil || Set(t!.part!.split(separator: "|").map(String.init)).isDisjoint(with: mine))
        if t?.part == nil, t?.title == target?.title { t?.part = target?.part }
        // accepted == false：在“可接”页看到的（放弃了又能接），以它为准
        if t != nil, t?.title == target?.title, target?.accepted == true, t?.accepted == nil { t?.accepted = true; t?.notStarted = false }
        guard t != target else { return }
        let same = t != nil && !other && t?.title == target?.title && t?.notStarted == target?.notStarted && t?.mobs == target?.mobs
        if t != nil, closed { closed = false; UserDefaults.standard.set(false, forKey: "navClosed") }
        target = t
        UserDefaults.standard.set(t.flatMap { try? JSONEncoder().encode($0) }, forKey: "navTarget")
        // 任务窗口里看得到全部目标（part）：不在里面的进度是别的任务留下的，去掉
        if same, let p = t?.part {
            let keep = Set(p.split(separator: "|").map(String.init))
            let stale = progress.keys.filter { !keep.contains($0) }
            if !stale.isEmpty { for k in stale { progress[k] = nil }; UserDefaults.standard.set(progress, forKey: "navProgress"); trace("nav: 去掉别的任务留下的进度 \(stale.sorted())") }
        }
        if !same, let t { trace("nav: 换任务 \(t.title)；\(factsText)") }
        if !same {
            progress = [:]; progressGuard = ProgressGuard(); UserDefaults.standard.removeObject(forKey: "navProgress")
            goal = Self.firstGoal(t)
            // 换回以前接着的：进度还在
            if let t, t.accepted == true, let o = book[QuestOpen.key(t)], !o.progress.isEmpty { progress = QuestCore.clean(o.progress, needs: QuestCore.needs(text: t.en ?? "")).keep; UserDefaults.standard.set(progress, forKey: "navProgress"); applyProgress() }
        }
        if let t { if t.accepted == true { note(t, progress) } else if t.accepted == false { drop(QuestOpen.key(t)) } }
        update()
        trace("nav: 目标 \(t.map(\.title) ?? "无")")
        if let t { trace("nav: 任务经验 " + (QuestTips.matched(text: t.en ?? "", items: progress.keys.sorted()).map { "对上 \($0)" } ?? "没有（任务卡 \(QuestCards.count) 张）")) }
        onQuestChange?()
    }
    private func update() { updateHint() }
    private func updateHint() {
        var h: NavHint?
        // 有任务就一定显示点什么：没走过、不知道在哪也要说清楚
        if walkGoal != nil {
            h = walkHint ?? NavHint(dir: .none, text: "走过的门还连不到那里")
        } else if stepwise {
            // 没走过的地方也要有一句，不然像坏了
            switch goal {
            case .find(let n):
                let p = seenPlaces?(n).first
                h = NavHint(dir: .none, text: p.map { "\(name(n)) 在 \($0)，这张图还没走过" } ?? WalkNav.anyMob(target?.en ?? "").map { "\(name(n))：\($0)" } ?? "还不知道 \(name(n)) 在哪")
            case .start: h = target?.accepted == true ? nil : fromText.map { NavHint(dir: .none, text: "找 \($0)，还没见过") }
            default: h = endText.map { NavHint(dir: .none, text: "找 \($0)，还没见过") }
            }
        }
        if h != hint { hint = h; trace("nav: 箭头 \(h.map { "\($0.dir) \($0.text)" } ?? "无")") }
    }


    /// 识别还没准备好 / 卡住了：认不出地图时写这个原因
    @Published private(set) var ocrNotice: String?
    private func setNotice(_ s: String?) {
        guard s != ocrNotice else { return }
        ocrNotice = s
        updateHint()
    }
    private var helperBusy = false
    private var helperLog = ""
    /// 用户点 × 结束导航后，不自动从追踪里再选上（打开任务详情才重新开始）
    private var closed = UserDefaults.standard.bool(forKey: "navClosed")
    func close() { closed = true; UserDefaults.standard.set(true, forKey: "navClosed"); if target == nil { objectWillChange.send(); onQuestChange?() }; setTarget(nil) }

    /// 每 3 秒：看右上角的 Quest Helper（玩家可能把它往下挪，躲开 buff 图标：范围放大到右边上半截，靠标题认），更新进度；没在导航时自动导航第一个追踪的任务
    func helperTick(locator: GameWindowLocator, g: GameWindowInfo, client: OCRClient) async {
        loadBook()
        guard !helperBusy, target != nil || !closed else { return }
        helperBusy = true; defer { helperBusy = false }
        let win = g.frameTopLeft.size
        let r = CGRect(x: win.width - 260, y: 28, width: 260, height: 400).intersection(CGRect(origin: .zero, size: win))
        guard let img = await withTimeout(2, { await locator.capture(g, rect: r, outputScale: 2) }),
              let raw = await withTimeout(3, { client.recognize(img) }) else { return }
        guard var items = QuestHelper.parse(raw) else { return }
        // 背包压在这块上时，它的页签会被当成任务
        items.removeAll { $0.objectives.isEmpty && ["equip", "use", "setup", "etc", "cash", "deco"].contains($0.title.lowercased().filter(\.isLetter)) }
        if items.allSatisfy({ $0.objectives.isEmpty }),
           let b = await withTimeout(3, { client.recognize(QuestHelper.boost(img)) }), let again = QuestHelper.parse(b), !again.isEmpty { items = again }
        let log = items.map { "\($0.title): " + $0.objectives.map { "\($0.name) \($0.count)" }.joined(separator: ", ") }.joined(separator: " | ")
        if log != helperLog { helperLog = log; trace("nav: 追踪 \(log)") }
        onCounts?(items.flatMap { $0.objectives.compactMap { o in Int(o.count.split(separator: "/").first ?? "").map { (o.name, $0) } } })
        // 正在带路的任务：追踪框里的目标和它对得上（名字一样、要几个一样）就直接用，不用先在清单里对号
        if target != nil,
           let it = items.first(where: { it in it.objectives.contains { x in progress[x.name].map { $0.count == 2 && "\($0[1])" == x.count.split(separator: "/").last.map(String.init) } ?? false } }) {
            setProgress(it.objectives, sure: false)
        }
        // 追踪里的都是接了的：记进清单（现在导航的由下面处理）
        for it in items where !it.objectives.isEmpty {
            guard let o = book.match(it) else { continue }
            if let t = target, QuestOpen.key(t) == o.key { setProgress(it.objectives, sure: false) }
            else { note(o.target, bookGuards[o.key, default: ProgressGuard()].accept(NavDB.shared.progress(it.objectives, target: o.target), now: o.progress)) }
        }
    }

    // MARK: 接了的任务清单

    /// 已接的任务（每个角色一份 quests.json）
    @Published private(set) var book = QuestBook()
    private var bookName: String?, bookGuards: [String: ProgressGuard] = [:]
    private func bookURL(_ n: String) -> URL { dataDir.appendingPathComponent("角色/\(n)/quests.json") }
    /// 认出角色、换角色：换成那个角色的清单
    private func loadBook() {
        let n = playerName()
        guard !n.isEmpty, n != bookName else { return }
        let old = bookName, mine = old == nil ? book.open : []
        bookName = n; bookGuards = [:]
        // 换了角色：上一个角色的任务不跟过来（还在它自己的清单里）
        if old != nil, target != nil { setTarget(nil) }
        var b = (try? Data(contentsOf: bookURL(n))).flatMap { try? JSONDecoder().decode(QuestBook.self, from: $0) } ?? QuestBook()
        for o in mine { b.put(o.target, progress: o.progress) }
        b.prune(); b.clean(); book = b; saveBook()
        if target != nil { let u = QuestHelper.unify(progress.filter { QuestHelper.plausible($0.key) }, with: [:]); progress = u.read.filter { !u.drop.contains($0.key) }; applyProgress() }
        onQuestChange?()
    }
    private func saveBook() {
        guard let n = bookName, let d = try? JSONEncoder().encode(book) else { return }
        let u = bookURL(n)
        try? FileManager.default.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? d.write(to: u, options: .atomic)
    }
    var lastTalk: (() -> String?)?
    /// 这样东西在哪捡到过：自己的、朋友传的在前，再是自带的经验
    var seenPlaces: ((String) -> [String])?
    private func note(_ t: NavTarget, _ p: [String: [Int]]) {
        let k = QuestOpen.key(t)
        var t = t
        t.giver = QuestTips.npc(text: t.en ?? "", items: p.keys.sorted()) ?? t.giver ?? book[k]?.target.giver
        // 刚和 NPC 说完话就多了这个任务：是他给的
        if book[k] == nil, t.giver == nil, let n = lastTalk?(), t.accepted == true { t.giver = n; trace("nav: \(t.title) 是 \(n) 给的") }
        if target?.title == t.title, target?.giver != t.giver { target?.giver = t.giver }
        // 没变化的一小时才记一次时间，别一直写盘
        if let o = book[k], o.target == t, o.progress.merging(p, uniquingKeysWith: { _, b in b }) == o.progress, Date().timeIntervalSince(o.seen) < 3600 { return }
        book.put(t, progress: p)
        saveBook()
    }
    /// 不再做了：交掉、放弃、或用户点 ✕
    func drop(_ key: String) {
        guard book[key] != nil else { return }
        book.remove(key); bookGuards[key] = nil
        saveBook(); onQuestChange?()
    }
    func finish(_ key: String) {
        trace("nav: 交完了 \(book[key]?.target.title ?? key)")
        if let t = target, QuestOpen.key(t) == key { setTarget(nil) }
        drop(key)
    }

    /// 每 2 秒：截左上角小地图标题那一小块识别，交给走图记录（室内图收起的一行标题要靠它认）。没在导航就 8 秒一次
    private var busy = false
    func tick(locator: GameWindowLocator, g: GameWindowInfo, client: OCRClient) async {
        if !active { guard Date().timeIntervalSince(idleAt) > 8 else { return }; idleAt = Date() }
        guard !busy else { return }
        busy = true; defer { busy = false }
        let win = g.frameTopLeft.size
        // 小地图可能被拖到别处：先在整窗里找它
        if let small = await withTimeout(2, { await locator.capture(g, rect: CGRect(origin: .zero, size: win), outputScale: 1) }) {
            let f = await Task.detached { MiniMap.find(in: small, scale: 1) }.value
            seenMini = f != nil; miniRect = f ?? miniRect
        }
        let m = miniRect ?? CGRect(x: 0, y: 28, width: 300, height: 80)
        // 没找到小地图窗口（室内只有一行标题）：按宽的截
        let r = CGRect(x: m.minX, y: m.minY, width: max(m.width, seenMini ? 150 : 320), height: 80).intersection(CGRect(origin: .zero, size: win))
        guard let img = await withTimeout(2, { await locator.capture(g, rect: r, outputScale: 2) }),
              let lines = await withTimeout(3, { client.recognize(img) }) else { setNotice(client.notice); return }
        setNotice(nil)
        onTitle?(lines.map(\.text))
    }
}

struct NavOrGuide: View {
    @ObservedObject var model: NavModel
    var tight = false, smallMobs = false
    var body: some View { NavCard(model: model, tight: tight, smallMobs: smallMobs) }
}

/// 这张图见过的怪（打怪时的名牌、追踪框涨了），任务要打的在前；等级没看到就用怪物资料里的
struct MobRows: View {
    @ObservedObject var model: NavModel
    /// 面板放不下：少列几个
    var small = false
    var body: some View {
        if !model.seenHere.isEmpty {
            let all = model.seenHere.sorted { (model.taskMob($0.name).map { $0.done ? 1 : 0 } ?? 2, $0.lv ?? 999, $0.name) < (model.taskMob($1.name).map { $0.done ? 1 : 0 } ?? 2, $1.lv ?? 999, $1.name) }
            Text("这张图见过的怪" + (small ? "" : "（打怪时看到名字就记下）")).font(.system(size: 10)).foregroundStyle(Color.mSub)
            FlowChips(items: all.prefix(small ? 6 : 12).map { m in
                let t = model.taskMob(m.name)
                let zh = QuestTips.mobZh(m.name).map { "\($0) " } ?? ""
                return (zh + m.name + ((m.lv ?? MobIndex.info(m.name)?.lv).map { " Lv.\($0)" } ?? "") + (t.map { " · " + $0.text } ?? ""), t.map { $0.done ? Color(nsColor: Maple.done) : Color(nsColor: Maple.warn) } ?? Color.mText)
            })
        }
    }
}

/// 一排放不下就换到下一行（按原来大小排，不缩字）
struct Wrap: Layout {
    var spacing: CGFloat = 6, line: CGFloat = 4
    private func rows(_ width: CGFloat, _ subviews: Subviews) -> [(CGPoint, CGSize)] {
        var out: [(CGPoint, CGSize)] = [], x: CGFloat = 0, y: CGFloat = 0, h: CGFloat = 0
        for v in subviews {
            var z = v.sizeThatFits(.unspecified); z.width = min(z.width, width)
            if x > 0, x + z.width > width { x = 0; y += h + line; h = 0 }
            out.append((CGPoint(x: x, y: y), z)); x += z.width + spacing; h = max(h, z.height)
        }
        return out
    }
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let r = rows(proposal.width ?? .infinity, subviews)
        return CGSize(width: r.map { $0.0.x + $0.1.width }.max() ?? 0, height: r.map { $0.0.y + $0.1.height }.max() ?? 0)
    }
    func placeSubviews(in b: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (v, r) in zip(subviews, rows(b.width, subviews)) { v.place(at: CGPoint(x: b.minX + r.0.x, y: b.minY + r.0.y), proposal: ProposedViewSize(r.1)) }
    }
}

/// 一排会换行的小标签
private struct FlowChips: View {
    let items: [(String, Color)]
    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 110), spacing: 4, alignment: .leading)], alignment: .leading, spacing: 3) {
            ForEach(Array(items.enumerated()), id: \.offset) { _, it in
                Text(it.0).font(.system(size: 10, weight: .semibold)).foregroundStyle(it.1).lineLimit(1).minimumScaleFactor(0.75)
                    .padding(.horizontal, 5).frame(height: 17).frame(maxWidth: .infinity, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: 4).fill(Color.black.opacity(0.05)))
            }
        }
    }
}

/// 组队任务：这一关怎么过；要试组合的列出来，试过的点一下划掉
struct StageCard: View {
    @ObservedObject var model: NavModel
    let guide: StageGuide
    var body: some View {
        WidgetCard(title: "任务助手 · \(guide.title)") {
            ForEach(guide.lines, id: \.self) { Text($0).font(.system(size: 11)).foregroundStyle(Color.mText).fixedSize(horizontal: false, vertical: true) }
            let all = guide.combos
            if !all.isEmpty {
                let left = all.count - model.tried.intersection(all).count
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 40, maximum: 56), spacing: 4)], alignment: .leading, spacing: 4) {
                    ForEach(all, id: \.self) { c in
                        let no = model.tried.contains(c)
                        Button { if no { model.tried.remove(c) } else { model.tried.insert(c) } } label: {
                            Text(c).font(.system(size: 11, weight: .bold)).strikethrough(no).monospacedDigit()
                                .foregroundStyle(no ? Color.mSub.opacity(0.6) : Color.mText).frame(maxWidth: .infinity).frame(height: 18)
                                .background(RoundedRectangle(cornerRadius: 4).fill(Color.black.opacity(no ? 0.02 : 0.08)))
                        }.buttonStyle(.plain)
                    }
                }
                HStack(spacing: 8) {
                    Text("还剩 \(left) 种" + (guide.pick?.note.map { "；" + $0 } ?? "")).foregroundStyle(Color.mSub)
                    Spacer(minLength: 0)
                    if !model.tried.isEmpty { Button("重来") { model.tried = [] }.buttonStyle(.plain).foregroundStyle(Color(nsColor: Maple.warn)) }
                }.font(.system(size: 10)).lineLimit(1)
            }
        }
        .padding(.horizontal, 8).padding(.top, 5)
    }
}

struct NavCard: View {
    @ObservedObject var model: NavModel
    /// 面板放不下：步骤只留两行，去掉次要的几行
    var tight = false
    var smallMobs = false
    /// 标题条右边的关闭
    private var bar: some View {
        Button { model.close() } label: {
            Image(systemName: "xmark").font(.system(size: 9, weight: .bold)).foregroundStyle(.white)
                .frame(width: 22, height: MapleCardView.strip).contentShape(Rectangle())
        }.buttonStyle(.plain).help("结束导航").frame(height: MapleCardView.strip)
    }
    var body: some View {
        if !model.choices.isEmpty {
            // 正在选：先换成选项，选完变回任务
            WidgetCard(title: "任务助手 · 选哪个") {
                ForEach(Array(model.choices.enumerated()), id: \.offset) { _, e in
                    (Text(e.chinese).foregroundStyle(Color(nsColor: e.color ?? Maple.text)).fontWeight(e.color == nil || e.color == Maple.text ? .regular : .bold)
                        + Text(e.original.isEmpty ? "" : "   " + e.original).font(.system(size: 10)).foregroundStyle(Color.mSub))
                        .font(.system(size: 12)).fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(.horizontal, 8).padding(.top, 5)
        } else if let g = model.stage {
            StageCard(model: model, guide: g)
        } else if let q = model.target {
            WidgetCard(title: "任务助手 · \(model.tipTitle ?? q.title)") {
                // 放不下就换行（按钮多了会挤成“已接 ✓ Chief…”）
                Wrap {
                    // 三步：接 → 收集 / 打怪 → 交。每步灰 = 没开始、橙 = 进行中、绿 = 完成
                    if let n = model.fromNpc { pick((q.accepted == true ? "已接 ✓ " : "去接 ") + n, .start, q.accepted == true ? .done : .doing) }
                    // 不知道是谁给的，也要让人看出已经接了
                    else if q.accepted == true { pick("已接 ✓", .start, .done) }
                    // 只列还没够的（够了的在下面“要完成”里是绿的）；全够了只剩一个绿勾
                    ForEach(q.mobs.filter { !model.mobDone($0) || model.goal == .mob($0) && !model.ready }, id: \.self) { m in
                        pick((q.mobGuess ? "打 \(m)？" : "打 \(m)") + model.progressText(m), .mob(m), model.mobState(m)) }
                    if case .mob(let m) = model.goal, !q.mobs.contains(m), !model.mobDone(m) { pick("打 \(m)？" + model.progressText(m), .mob(m), model.mobState(m)) }
                    // 要打的都列：够了的绿色 ✓（用户要求，别收起来）
                    ForEach(model.tipAll, id: \.self) { m in pick("打 " + model.name(m) + (model.tipMobs.contains(m) ? model.tipCount(m) : " ✓"), .find(m), model.tipMobs.contains(m) ? .doing : .done) }
                    ForEach(model.doneItems, id: \.self) { n in pick("找 " + model.name(n) + " ✓", .find(n), .done) }
                    ForEach(model.unknownItems.filter { model.tipMob($0) == nil }, id: \.self) { n in
                        pick(model.useUp(n) ? "用掉 " + model.name(n) : "找 " + model.name(n) + model.countText(n), .find(n), .doing) }
                    // 有“可以交了”按钮时不再单独写“东西齐了”（重复）
                    if model.ready, model.endNpc == nil {
                        Text("东西齐了 ✓").font(.system(size: 10, weight: .bold)).foregroundStyle(NavModel.State.done.color).lineLimit(1)
                    }
                    // 能交 → “可以交了”；资料里没写要做什么 → “去找”（推出来的带 ？）；其余 “去交”
                    if let n = model.endNpc {
                        let r = model.readyTri, sure = model.turnIn?.sure != false
                        pick((r == .yes ? "可以交了 " : model.stepsKnown ? "去交 " : "去找 ") + n + (sure ? "" : "？"), .end, r == .yes || !model.stepsKnown ? .doing : .todo)
                    }
                }
                if !tight, let s = model.walkHere?() { Text("现在在 " + s).font(.system(size: 10)).foregroundStyle(Color.mSub).lineLimit(1) }
                if model.walkGoal == nil, !model.walkUnknown.isEmpty {
                    Text("任务里提到、还没去过或没见过：" + model.walkUnknown.joined(separator: "、")).font(.system(size: 10)).foregroundStyle(Color.mSub).lineLimit(2)
                }
                // 挤的时候：步骤和上面的按钮重复，有目的地就不写
                if model.stepwise { ForEach(Array(model.stepLines.enumerated()), id: \.offset) { _, l in Text(l.0).font(.system(size: 11)).foregroundStyle(l.1 == .todo ? Color.mText : l.1.color).fixedSize(horizontal: false, vertical: true) } }
                else if !tight || model.tipDest == nil { howTo(q).font(.system(size: 11)).lineLimit(tight ? 2 : 5).fixedSize(horizontal: false, vertical: true) }
                if let s = model.tipDest { Text(s).font(.system(size: 11, weight: .semibold)).foregroundStyle(Color.mText).lineLimit(2) }
                if let s = model.stepwise ? model.stepTip : model.tip, !s.isEmpty { Text("经验：" + s).font(.system(size: 11)).foregroundStyle(Color.mText).fixedSize(horizontal: false, vertical: true) }
                if !tight, model.tip == nil, !model.stepwise, let b = q.brief { Text("大意：" + b).font(.system(size: 10)).foregroundStyle(Color.mSub).lineLimit(3).fixedSize(horizontal: false, vertical: true) }
                if let n = model.waitLevel {
                    Text("先升到 \(n) 级，再去").font(.system(size: 11, weight: .semibold)).foregroundStyle(Color(nsColor: Maple.warn))
                }
                if !tight, let s = model.shortcut {
                    Text("更快：" + s).font(.system(size: 11)).foregroundStyle(Color(nsColor: Maple.warn)).fixedSize(horizontal: false, vertical: true)
                }
                MobRows(model: model, small: smallMobs)
            }
            .overlay(alignment: .topTrailing) { bar }
            .padding(.horizontal, 8).padding(.top, 5)
        }
    }
    /// 怪的等级（怪物全量里有的）：“（14 级）”
    private func lvTag(_ n: String) -> String { MobIndex.info(n).map { "（\($0.lv) 级）" } ?? "" }
    /// 用自己的话写怎么完成：接 → 打怪、收集（带进度）→ 交。做完的绿色打 ✓
    private func howTo(_ t: NavTarget) -> Text {
        var steps: [[(String, NavModel.State)]] = []
        if t.accepted != true, let w = model.fromText { steps.append([("找 \(w) 接任务", .doing)]) }
        func amount(_ n: String) -> String {
            if model.itemState(n) == .done { return " ✓" }
            return model.progress[n].map { " \($0[0])/\($0[1])" } ?? ""
        }
        var todo: [(String, NavModel.State)] = []
        // 先打怪、再收集（打谁掉）。是不是怪：怪物资料（Monsters.json）里有，或有中文译名
        let all = model.progress.keys.sorted()
        func isMob(_ n: String) -> Bool { QuestTips.mobZh(n) != nil || MobIndex.isMob(n) }
        for n in all where isMob(n) { todo.append(("打 \(model.name(n))\(lvTag(n))\(amount(n))", model.itemState(n))) }
        for n in all where !isMob(n) {
            let m = model.tipMob(n)
            todo.append(("收集 \(model.name(n))\(amount(n))" + (m.map { "（打 \(model.name($0))）" } ?? ""), model.itemState(n)))
        }
        if todo.isEmpty { for m in t.mobs { todo.append(("打 \(model.name(m))\(lvTag(m))\(t.mobGuess ? "（推测）" : "")", model.mobState(m))) } }
        if !todo.isEmpty { steps.append(todo) }
        if let n = model.lackLevel, let me = model.myLevel() { steps.insert([("升到 \(n) 级\(t.accepted == true ? "" : "才能接")（现在 \(me) 级）", .doing)], at: t.accepted == true ? steps.count : 0) }
        if !todo.isEmpty { steps.append([("回去找 \(model.endNpc ?? "给任务的 NPC") 交任务", model.ready ? .doing : .todo)]) }
        if steps.isEmpty { return Text("没看到要打什么、要交什么，看下面的大意").foregroundStyle(Color.mSub) }
        var out = AttributedString()
        for (i, st) in steps.enumerated() {
            var no = AttributedString((i == 0 ? "" : "\n") + "\(i + 1). "); no.foregroundColor = .mSub
            out += no
            for (k, (text, state)) in st.enumerated() {
                var sep = AttributedString(k == 0 ? "" : "，"); sep.foregroundColor = .mSub
                var a = AttributedString(text); a.foregroundColor = state == .todo ? .mText : state.color
                out += sep + a
            }
        }
        return Text(out)
    }
    private func pick(_ t: String, _ g: NavModel.Goal, _ state: NavModel.State) -> some View {
        let on = model.goal == g
        return Button { model.pick(g) } label: {
            Text(t).font(.system(size: 10, weight: .bold)).lineLimit(1).minimumScaleFactor(0.7)
                .foregroundStyle(on ? .white : state.color).padding(.horizontal, 6).frame(height: 18)
                .background(RoundedRectangle(cornerRadius: 4).fill(on ? (state == .todo ? Color(nsColor: Maple.strip) : state.color) : Color.black.opacity(0.06)))
        }.buttonStyle(.plain)
    }
}

/// 游戏画面上的箭头条：一个会动的箭头 + 一句话。鼠标穿透，不挡操作。
struct NavArrowView: View {
    @ObservedObject var model: NavModel
    var body: some View {
        if let h = model.hint ?? (model.moving ? NavHint(dir: .none, text: "导航会显示在这里（没有任务）") : nil) {
            HStack(spacing: 8) {
                if let icon = icon(h.dir) { MovingArrow(icon: icon, dir: h.dir).id(icon) }
                VStack(alignment: .leading, spacing: 1) {
                    Text(h.lines.0).font(.system(size: 14, weight: .bold)).foregroundStyle(.white)
                    if let s = h.lines.1 { Text(s).font(.system(size: 11, weight: .semibold)).foregroundStyle(.white.opacity(0.85)) }
                }
                .lineLimit(1).truncationMode(.tail).minimumScaleFactor(0.8).shadow(color: .black, radius: 0, x: 1, y: 1)
            }
            .padding(.horizontal, 12).padding(.vertical, 4)
            .background(RoundedRectangle(cornerRadius: 12).fill(.black.opacity(0.55)))
            .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(model.moving ? .yellow : .white.opacity(0.3), lineWidth: model.moving ? 2 : 1))
            .contentShape(Rectangle())
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
    private func icon(_ d: NavHint.Dir) -> String? {
        switch d {
        case .left: "arrow.left"; case .right: "arrow.right"; case .up: "arrow.up"; case .down: "arrow.down"; case .upLeft: "arrow.up.left"; case .upRight: "arrow.up.right"; case .downLeft: "arrow.down.left"; case .downRight: "arrow.down.right"; case .here: "checkmark"; case .none: nil
        }
    }
}
private struct MovingArrow: View {
    let icon: String, dir: NavHint.Dir
    @State private var on = false
    private var move: CGSize {
        switch dir {
        case .left: CGSize(width: -4, height: 0); case .right: CGSize(width: 4, height: 0)
        case .up: CGSize(width: 0, height: -3); case .down: CGSize(width: 0, height: 3)
        case .upLeft: CGSize(width: -3, height: -3); case .upRight: CGSize(width: 3, height: -3)
        case .downLeft: CGSize(width: -3, height: 3); case .downRight: CGSize(width: 3, height: 3)
        case .here, .none: .zero
        }
    }
    var body: some View {
        Image(systemName: icon).font(.system(size: 24, weight: .black)).foregroundStyle(Color(nsColor: Maple.rgb(255, 210, 60)))
            .shadow(color: .black, radius: 0, x: 1, y: 1)
            .offset(x: on ? move.width : 0, y: on ? move.height : 0)
            .onAppear { withAnimation(.easeInOut(duration: 0.45).repeatForever(autoreverses: true)) { on = true } }
    }
}
@MainActor
final class NavArrowPanel: NSObject {
    let panel = makePanel(clickThrough: true)
    private let model: NavModel
    private var game = CGRect.zero, placing = false
    init(_ model: NavModel) {
        self.model = model
        super.init()
        let host = DragHost(rootView: AnyView(NavArrowView(model: model)))
        host.canDrag = { [weak self] in self?.movable == true }
        panel.contentView = host
        NotificationCenter.default.addObserver(self, selector: #selector(moved), name: NSWindow.didMoveNotification, object: panel)
    }
    /// 移动模式：可以用鼠标拖；关掉后恢复鼠标穿透
    var movable = false {
        didSet {
            panel.ignoresMouseEvents = !movable
            panel.isMovableByWindowBackground = movable
            model.moving = movable
        }
    }
    /// 用户拖到的位置：在游戏画面里的比例（0~1，左上原点），换窗口大小也不会跑出去。nil = 默认（中间偏上）
    private var spot: CGPoint? {
        get { (UserDefaults.standard.array(forKey: "navArrowSpot") as? [Double]).flatMap { $0.count == 2 ? CGPoint(x: $0[0], y: $0[1]) : nil } }
        set { if let v = newValue { UserDefaults.standard.set([v.x, v.y], forKey: "navArrowSpot") } else { UserDefaults.standard.removeObject(forKey: "navArrowSpot") } }
    }
    func resetSpot() { spot = nil }
    private static let size = CGSize(width: 300, height: 48), bar: CGFloat = 28
    private var room: CGSize { CGSize(width: max(1, game.width - Self.size.width), height: max(1, game.height - Self.bar - Self.size.height)) }
    @objc private func moved() {
        guard movable, !placing, game != .zero, NSEvent.pressedMouseButtons != 0 else { return }
        let g = Coords.toAppKit(game)
        let x = (panel.frame.minX - g.minX) / room.width, y = (g.maxY - panel.frame.maxY - Self.bar) / room.height
        spot = CGPoint(x: min(1, max(0, x)), y: min(1, max(0, y)))
    }
    /// 放在游戏画面中间偏上（小地图、队伍血条下面一点），或用户拖到的地方
    func show(over game: CGRect, level: NSWindow.Level) {
        self.game = game
        let o = spot.map { CGPoint(x: game.minX + $0.x * room.width, y: game.minY + Self.bar + $0.y * room.height) }
            ?? CGPoint(x: game.midX - Self.size.width / 2, y: game.minY + Self.bar + (game.height - Self.bar) * 0.23)
        let f = Coords.toAppKit(CGRect(origin: o, size: Self.size))
        // 正在拖的时候不抢
        if panel.frame != f, !(movable && NSEvent.pressedMouseButtons != 0) { placing = true; panel.setFrame(f, display: true); placing = false }
        if panel.level != level { panel.level = level }
        if !panel.isVisible { panel.orderFrontRegardless() }
    }
    func hide() { if panel.isVisible { panel.orderOut(nil) } }
}

/// 导航条的内容：移动模式下按住哪里都能拖（SwiftUI 自己会吞掉鼠标，窗口背景拖动不起作用；游戏在前台时第一下点击也要收）
private final class DragHost: NSHostingView<AnyView> {
    var canDrag: () -> Bool = { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { canDrag() }
    override func mouseDown(with event: NSEvent) {
        if canDrag(), let w = window { w.performDrag(with: event) } else { super.mouseDown(with: event) }
    }
}

/// 面板顶部最多能用多高（SidePanel 按面板高度算）
final class SideSpace: ObservableObject { @Published var budget: CGFloat = 400 }

/// 侧边面板顶部：角色、收益卡（经验统计开着才有）+ 导航卡（有任务才有）
struct SideHeader: View {
    let exp: ExpModel?
    let nav: NavModel?
    @ObservedObject var space: SideSpace
    var onHeight: (CGFloat) -> Void = { _ in }
    var body: some View {
        // GeometryReader：里面比外面高时也从顶上排，不会居中溢出
        GeometryReader { geo in
            // 从宽松到紧凑，用第一个放得下的（给聊天留够地方）
            ViewThatFits(in: .vertical) {
                // 图一直在：先少列掉落，再收短任务卡
                stack(84, 3)
                stack(84, 3, false, true)
                if exp != nil { stack(68, 2, false, true); stack(68, 1, false, true); stack(68, 0, false, true); stack(60, 1, true); stack(60, 0, true); stack(48, 0, true) }
            }
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { onHeight($0) }
            .frame(width: geo.size.width, height: space.budget, alignment: .top)
        }
    }
    private func stack(_ chart: CGFloat, _ rows: Int, _ tight: Bool = false, _ smallMobs: Bool = false) -> some View {
        VStack(spacing: 0) {
            if let exp { ExpWidgets(model: exp, chartHeight: chart, lootRows: rows) }
            if let nav { NavOrGuide(model: nav, tight: tight, smallMobs: tight || smallMobs) }
        }
        .fixedSize(horizontal: false, vertical: true)
    }
}
