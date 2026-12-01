// 任务导航：打开任务详情时记住这个任务；识别小地图标题知道在哪张图；在侧边面板显示怎么走。只显示文字，不操作游戏。
import AppKit
import SwiftUI
import TranslatorCore

@MainActor
final class NavModel: ObservableObject {
    @Published private(set) var target: NavTarget? = UserDefaults.standard.data(forKey: "navTarget").flatMap { try? JSONDecoder().decode(NavTarget.self, from: $0) }
    /// find：还差这样东西，但没有哪里出的资料
    enum Goal: Equatable { case start, mob(String), find(String), end
        /// 是“做”里面的一项（打怪、收集）
        var isStep: Bool { switch self { case .mob, .find: true; default: false } }
    }
    @Published var goal: Goal = .end { didSet { if goal != oldValue { update() } } }
    /// 箭头要指的方向和话
    @Published private(set) var hint: NavHint?
    /// 正在拖动导航条
    @Published var moving = false
    /// 导航条下面的示意小地图（室内没小地图、或要走隐藏门时）
    @Published private(set) var sketch: MapSketch?
    func setSketch(_ s: MapSketch?) { if s != sketch { sketch = s; trace("nav: 示意小地图 \(s.map { "\(Int($0.w))×\(Int($0.h)) 目标 \($0.goal.map { "\($0.name) \(Int($0.x)),\(Int($0.y))" } ?? "无")\($0.hidden ? " 隐藏门" : "") 自己 \($0.me.map { "\(Int($0.x)),\(Int($0.y))" } ?? "不知道")" } ?? "不显示")") } }
    /// 小地图标题读到的几行（交给走图记录认图；室内图收起的一行标题要靠它认）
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
        // 任务模型里：打它本身，或收集它掉的东西
        guard let q = quest, let s = q.steps.first(where: { $0.what == m && $0.kind == .kill }) ?? q.steps.first(where: { $0.from.contains(m) && $0.done != .yes }) ?? q.steps.first(where: { $0.from.contains(m) }) else { return nil }
        if s.done == .yes { return ("任务 ✓", true) }
        return ("任务 " + (s.have.map { h in "\(h)/\(s.need.map(String.init) ?? "?")" } ?? s.need.map { "要 \($0) 个" } ?? ""), false)
    }
    /// 任务追踪里东西的数量（双复核用）
    var onCounts: (([(String, Int)]) -> Void)?
    var playerName: () -> String = { "" }
    var myLevel: () -> Int? = { nil }
    /// 地图资料（自己走的 + 数据包）、现在在哪张图（升级推荐、能接的任务算远近用）
    var packNow: (() -> MoguPack?)?
    var mapNow: (() -> String?)?

    // MARK: 升级助手、能接的任务（没在带任务时显示；OSMS 数据算的）
    private var planCache: (key: String, at: Date, spots: [LevelPlan.Spot], picks: [QuestPlanner.Pick])?
    /// 自己的属性（属性窗口读到的；每个角色一份 stats.json）。升级推荐按它算打怪快慢、打不打得中
    @Published private(set) var myStats: CharStats?
    private func statsURL(_ n: String) -> URL { dataDir.appendingPathComponent("角色/\(n)/stats.json") }
    func setStats(_ st: CharStats) {
        guard st.hasDetail || st.level != nil, st != myStats else { return }
        var m = st
        // 只看到左半（没开详情）：保留上次读到的攻击、命中
        if !st.hasDetail, let old = myStats { m.attackMin = old.attackMin; m.attackMax = old.attackMax; m.accuracy = old.accuracy; m.evasion = old.evasion; m.weaponDef = old.weaponDef; m.magic = old.magic }
        guard m != myStats else { return }
        myStats = m; planCache = nil
        trace("stat: Lv \(m.level ?? 0) \(m.job ?? "?") 攻击 \(m.attackMin ?? 0)-\(m.attackMax ?? 0) 命中 \(m.accuracy ?? 0) 回避 \(m.evasion ?? 0) 力敏智运 \(m.str ?? 0)/\(m.dex ?? 0)/\(m.int ?? 0)/\(m.luk ?? 0)")
        if let n = bookName, let d = try? JSONEncoder().encode(m) {
            let u = statsURL(n); try? FileManager.default.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true); try? d.write(to: u, options: .atomic)
        }
    }
    /// 做完的任务（任务窗口 Completed 页签读到的，卡上的标题），每个角色一份 done.json
    @Published private(set) var doneTitles: Set<String> = []
    private func doneURL(_ n: String) -> URL { dataDir.appendingPathComponent("角色/\(n)/done.json") }
    /// 记下做完的任务（只记对得上任务卡的）
    func markDone(_ raw: [String]) {
        let ts = Set(raw.compactMap(QuestCards.listTitle)).subtracting(doneTitles)
        guard !ts.isEmpty, let n = bookName else { return }
        doneTitles.formUnion(ts); planCache = nil
        trace("quest: 做完的任务 +\(ts.count)（共 \(doneTitles.count)）：\(ts.sorted().joined(separator: "、"))")
        let u = doneURL(n)
        try? FileManager.default.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true)
        if let d = try? JSONEncoder().encode(doneTitles.sorted()) { try? d.write(to: u, options: .atomic) }
    }
    /// 正在做的任务（追踪框、任务窗口看到的，英文标题）
    var activeTitles: [String] { book.open.map { $0.target.enTitle ?? $0.target.title } }
    /// 正在做的任务在任务窗口里读到的英文（对话选项推答案用，只在本机）
    var questTexts: [String] { ([target?.en] + book.open.map { $0.target.en }).compactMap { $0 } }
    /// 推荐的打怪图、能接的任务：等级、所在的图、正在做的任务变了才重算，最多 20 秒一次
    var plan: (spots: [LevelPlan.Spot], picks: [QuestPlanner.Pick]) {
        guard let lv = myLevel(), let pack = packNow?() else { return ([], []) }
        let at = mapNow?() ?? nil
        let hunt = huntNow?() ?? [:]
        let key = "\(lv)|\(at ?? "")|\(hunt.values.reduce(0) { $0 + $1.minutes / 10 })|\(activeTitles.sorted().joined(separator: ","))|\(JobName.current ?? "")|\(doneTitles.count)|\(myStats?.accuracy ?? 0)|\(myStats?.attackMax ?? 0)"
        if let c = planCache, c.key == key, Date().timeIntervalSince(c.at) < 20 { return (c.spots, c.picks) }
        let real = hunt.compactMapValues { h -> (perHour: Int, minutes: Int)? in h.minutes >= 10 ? (h.exp * 60 / h.minutes, h.minutes) : nil }
        let spots = LevelPlan.spots(level: lv, pack: pack, from: at, stats: myStats, limit: 4, measured: real)
        let picks = QuestPlanner.available(level: lv, active: Set(activeTitles), done: doneTitles, pack: pack, from: at, limit: 4)
        planCache = (key, Date(), spots, picks)
        trace("plan: Lv \(lv) 在 \(at ?? "?")：推荐打怪 \(spots.map(\.line)) | 能接 \(picks.map(\.line))")
        return (spots, picks)
    }
    /// 从升级助手卡点的去处（“打 X（图）” / “找 NPC（图）”），面板上高亮
    @Published private(set) var planGoal: String?
    /// 自己每张图的打怪记录（经验统计给）：推荐按真实效率排
    var huntNow: (() -> [String: HuntMap])?
    func goHunt(_ s: LevelPlan.Spot) {
        guard let pack = packNow?(), let m = s.mobs.first else { return }
        let g = WalkNav.mobGoal(m.name, s.key, s.name, pack)
        planGoal = s.key; trace("plan: 去升级 \(g.label)"); setWalk(goal: g)
    }
    func goQuest(_ p: QuestPlanner.Pick) {
        guard let pack = packNow?(), let n = p.giver, let g = WalkNav.npcGoal(NpcFact(npc: n, place: p.place, src: .card), pack: pack, from: mapNow?() ?? nil) else { trace("plan: 带不去 \(p.title)（地图资料里找不到 \(p.giver ?? "?")）"); return }
        planGoal = p.title; trace("plan: 去接 \(p.title) → \(g.label)"); setWalk(goal: g)
    }
    func stopPlan() { planGoal = nil; setWalk(goal: nil) }
    /// 正在带的任务：任务线进度、和别的正在做的任务顺路的
    var chainLine: String? { quest.flatMap { QuestPlanner.chain($0.title)?.line } }
    var togetherLine: String? {
        guard let q = quest else { return nil }
        let t = QuestPlanner.together(q.title, with: activeTitles)
        guard !t.isEmpty else { return nil }
        return "顺路：" + t.prefix(2).map { "\($0.quest) 也要打 " + $0.shared.map { QuestTips.mobZh($0) ?? $0 }.joined(separator: "、") }.joined(separator: "；") + "，可以一起打"
    }
    /// 还差等级：要几级才能交 / 才能接（够了、不知道自己几级就是 nil）
    var lackLevel: Int? {
        guard let t = target, let me = myLevel() else { return nil }
        // 接了：屏幕上写的“Reaching Level”（交任务要几级）；没接：任务卡上几级才能接
        let need = t.accepted == true ? t.level : quest?.minLevel
        return need.flatMap { me < $0 ? $0 : nil }
    }
    /// 现在只差等级：别指着去找 NPC
    var waitLevel: Int? { goal == .start || goal == .end ? lackLevel : nil }
    var client: OCRClient?
    /// 组队任务的这一关；试过的组合
    var stage: StageGuide? { walkHere?().flatMap { QuestTips.guide(map: $0) } }
    @Published var tried: Set<String> = []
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
        // 去哪只看点中的这一步（下一步由任务模型定）；点的那样没去过就不带，别带到别处
        _ = t
        let g = walkFor(goal)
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
    /// 坐车 / 回城卷更快时的说明
    @Published private(set) var shortcut: String?
    /// 要的东西都够了，可以交
    var ready: Bool { quest?.ready == .yes }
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
        if let d = try? JSONSerialization.data(withJSONObject: ["src": sure ? "任务窗口" : "追踪框", "quest": t.title, "obj": objectives.map { [$0.name, $0.count] }], options: [.sortedKeys]), let j = String(data: d, encoding: .utf8) { trace("obs: \(j)") }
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
        // 下一步只由任务模型定：第一个没做完的步骤 → 都做完了去交；模型说不知道就不动
        guard let q = quest else { return }
        switch q.next {
        case .step(let i): goal = goal(of: q.steps[i])
        case .turnIn: goal = .end
        case .accept: goal = .start
        case .unknown:
            // 卡对不上、正文要带东西或打怪：不知道齐没齐，别默认“去交”（用户定：东西没齐不带去交）
            if goal == .end, q.cardId == nil, q.asksForThings, let m = t.mobs.first { goal = .mob(m) }
        }
    }
    enum State { case todo, doing, done
        var color: Color { switch self { case .todo: return .mSub; case .doing: return Color(nsColor: Maple.warn); case .done: return Color(nsColor: Maple.done) } }
    }
    /// 目标的名字：资料里没有的任务用屏幕上认到、系统翻译的
    func name(_ n: String) -> String { target?.zh?[n] ?? QuestTips.mobZh(n) ?? (NavDB.shared.hasMob(n) ? NavDB.shared.mobName(n) : NavDB.shared.itemName(n)) }
    /// 资料里没有的任务：怎么做（经验）
    var tip: String? { target.flatMap { QuestTips.note(text: $0.en ?? "", items: progress.keys.sorted()) } }
    private var tipItems: [String] { progress.keys.sorted() }
    /// 找谁接、找谁交（经验里有的，或刚和谁说完话接的）
    var fromText: String? {
        if let g = quest?.giver { return g.npc + ((walkNpc?(g.npc) ?? g.place).map { "（\($0)）" } ?? "") }
        return oldFromText
    }
    private var oldFromText: String? { target.flatMap { t in QuestTips.from(text: t.en ?? "", items: tipItems) ?? (t.giver ?? acceptedFrom(t)).map { g in g + (walkNpc?(g).map { "（\($0)）" } ?? "") } } }
    /// 早就接了、没看到是谁给的：正文里只提到一个 NPC 就是他（活动任务 “Maple Administrator is handing out gifts”）；没接的不猜，免得带错人
    private func acceptedFrom(_ t: NavTarget) -> String? {
        guard t.accepted == true else { return nil }
        return WalkNav.endNpc(text: t.en ?? "", names: npcNames?() ?? [])
    }
    var walkHere: (() -> String?)?
    /// 现在这张图是不是城镇（数据包 isTown）
    var hereIsTown: (() -> Bool)?
    /// 走过的图（按名字）→ 可以带去
    var walkMap: ((String) -> WalkNav.Goal?)?
    /// 知道交给谁：点哪个按钮，下面只写哪个（用户定，别混在一起）
    var stepwise: Bool { target != nil && endNpc != nil }
    var stepLines: [(String, State)] {
        guard let t = target, let q = quest else { return [] }
        switch goal {
        case .start: return [(t.accepted == true ? "已经接了 ✓" : "找 \(fromText ?? "接任务的人") 接任务", t.accepted == true ? .done : .doing)]
        case .mob(let g), .find(let g):
            // 这一步，加上要它掉的东西（打 蓝蘑菇 → 收集 蓝蘑菇的盖子）
            let mine = q.steps.filter { $0.what == g || $0.from.contains(g) }
            return mine.map { (stepText($0, detail: true), state(of: $0)) }
        case .end:
            let left = q.steps.filter { $0.done != .yes }
            switch q.ready {
            case .yes: return [("东西齐了，可以交了 ✓", .done)]
            case .no: return [("还不能交，先去" + left.filter { $0.done == .no }.map { stepText($0, detail: false) }.joined(separator: "、"), .todo)]
            case .unknown:
                let who = endText ?? "交任务的人"
                if q.steps.isEmpty, q.cardId == nil, q.asksForThings { return [("任务资料对不上这个任务；正文说要带东西或打怪，打开任务详情看一眼进度，先别去交", .todo)] }
                return [q.steps.isEmpty ? ((q.talkOnly ? "不用打怪、不用带东西，去找 " + who + " 说话就行" : "资料里没写这一步要做什么，先去找 " + who) + (turnIn?.sure == false ? "（按任务线推的，没核实）" : ""), .doing)
                                        : ("还没看到进度，打开任务详情看一眼", .todo)]
            }
        }
    }
    var stepTip: String? {
        let k: String
        switch goal { case .start: k = "start"; case .find(let n): k = n; default: k = "end" }
        // 任务经验没写这一步：用这样东西自己的经验（店里买、找谁做、哪里捡）
        if let p = QuestTips.part(k, text: target?.en ?? "", items: tipItems) { return p }
        if case .find(let n) = goal { return QuestTips.tip(n)?.tip }
        return nil
    }
    var fromNpc: String? { fromText?.components(separatedBy: "（")[0] }
    /// 交给谁（判断层 QuestFacts）：经验、任务卡 → 正文 → 任务线推断；都没有就是不知道，不拿接任务的人顶上
    var turnIn: NpcFact? { quest?.turnIn }
    var endNpc: String? { turnIn?.npc }
    /// 要做的事知不知道、能不能交（三种：能 / 不能 / 不知道）
    var stepsKnown: Bool { quest.map { !$0.steps.isEmpty || $0.talkOnly } ?? false }
    var factsText: String { quest?.summary ?? "没有任务" }

    // MARK: 任务模型（QuestState）：面板只照它画
    private var questMemo: (key: String, q: QuestState?)?
    /// 任务卡 + 看到的（接没接、进度）→ 步骤、能不能交、下一步
    var quest: QuestState? {
        guard let t = target else { return nil }
        let names = npcNames?() ?? []
        let key = "\(t.enTitle ?? "")|\(t.en ?? "")|\(t.accepted.map { "\($0)" } ?? "?")|\(t.notStarted)|\(progress.sorted { $0.key < $1.key })|\(names.count)|\(TurnInBook.shared.end.count)"
        if let m = questMemo, m.key == key { return m.q }
        let q = QuestState.make(QuestSeen(title: t.enTitle ?? t.en ?? t.title, text: t.en ?? "", accepted: t.notStarted ? false : t.accepted, progress: progress), names: names)
        questMemo = (key, q)
        return q
    }
    /// 按钮对应的步骤：打怪 → .mob，收集 → .find
    func goal(of s: QuestStep) -> Goal { s.kind == .kill ? .mob(s.what) : .find(s.what) }
    func state(of s: QuestStep) -> State { s.done == .yes ? .done : s.have != nil ? .doing : .todo }
    /// 一步的说明：“打 绿蘑菇（14 级）0/25 · 多在 A、B” / “收集 蓝蘑菇的盖子 13/15 · 打 蓝蘑菇掉”
    func stepText(_ s: QuestStep, detail: Bool) -> String {
        let n = s.done == .yes ? " ✓" : s.have.map { h in " \(h)/\(s.need.map(String.init) ?? "?")" } ?? s.need.map { " 要 \($0) 个" } ?? ""
        var t = s.kind.rawValue + " " + name(s.what) + (s.kind == .kill ? (MobIndex.info(s.what).map { "（\($0.lv) 级）" } ?? "") : "") + n
        if let g = s.given { t += g == "start" ? "（接任务时给的）" : "（上一个任务给的）" }
        guard detail, s.done != .yes else { return t }
        if s.kind == .kill, let m = MobIndex.info(s.what), let tr = MobIndex.traits(m) { t += " · " + tr }
        if s.kind == .collect, !s.from.isEmpty { t += " · 打 " + s.from.prefix(2).map(name).joined(separator: "、") + " 掉" + (s.fromGuess ? "（推测）" : "") }
        // 和箭头一致：带去哪张图就写哪张；带不去才写卡上的“多在”
        if let g = stepWalk(s), let a = g.label.range(of: "（") { t += " · 去 " + g.label[a.upperBound...].dropLast() }
        else if !s.maps.isEmpty { t += " · 多在 " + s.maps.prefix(2).joined(separator: "、") }
        return t
    }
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
            return "目的地：\(who) 在「\(MapNames.show(p))」" + (h.map { "，走路 \($0) 张图" } ?? "，地图资料里连不到")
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
        case .find(let n) where questStep(n) != nil, .mob(let n) where questStep(n) != nil:
            // 任务模型里的一步：打它（或打掉它的怪），或去捡到过的图
            stepWalk(questStep(n)!)
        case .find(let n): walkGoals.first { $0.label.hasPrefix("捡 \(n)（") || $0.label.hasPrefix("打 \(n)（") }
            // 要的东西打谁掉：“打 Ribbon Pig” 也算 Pig's Ribbon、“打 Blue Mushroom” 也算 Blue Mushroom Cap
            ?? walkGoals.first { g in WalkNav.mobOf(g).map { m in QuestTips.mob(n) == m || n.lowercased().hasPrefix(m.lowercased() + " ") } ?? false }
            ?? (seenPlaces?(n) ?? []).lazy.compactMap { self.walkMap?($0) }.first
        case .end: endNpc.flatMap { n in walkGoals.first { $0.label.hasPrefix("找 \(n)（") } ?? endTown.flatMap { walkMap?($0) } }
        // 打怪这一步：和“找”一样去刷这种怪的图（以前靠地图表带，删掉以后这一步一直不带路）
        case .mob(let m): walkFor(.find(m))
        }
    }
    /// 一步现在去哪（main 给：知识包 + 现在在哪张图）
    var stepGoalNow: ((QuestStep) -> WalkNav.Goal?)?
    /// 任务模型里这个名字的一步
    func questStep(_ n: String) -> QuestStep? { quest?.steps.first { $0.what == n } }
    /// 这一步带去哪（walkGoals 由任务模型生成，见 WalkNav.goals(quest:)）
    func stepWalk(_ s: QuestStep) -> WalkNav.Goal? {
        // 好几种怪都掉：和 WalkNav.goals 一样挑最近的那种（walkGoals 里每种怪一个去处，按生成顺序就是近的在前）
        if s.kind == .collect, s.from.count > 1, let g = stepGoalNow?(s) { return walkGoals.first { $0.label == g.label && $0.map == g.map } ?? g }
        return walkGoals.first { $0.label.hasSuffix("）") && ($0.label.hasPrefix("捡 \(s.what)（") || WalkNav.mobOf($0).map { m in s.kind == .kill ? m == s.what : s.from.contains(m) || s.what.lowercased().hasPrefix(m.lowercased() + " ") || QuestTips.mob(s.what) == m } ?? false) }
    }
    /// 东西捡到过的图、NPC 在哪张图、走过的图要走几张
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
        // 关掉的就是这个任务、任务窗口从关之前一直开着：不自己打开（关了任务窗口再打开 = 自己想看，照常打开）
        if let t, closed, t.title == closedTitle, !questWindowReopened { return }
        if t != nil, closed { trace("nav: 任务助手重新打开（\(t!.title)）"); closed = false; closedTitle = nil; questWindowReopened = false; UserDefaults.standard.set(false, forKey: "navClosed"); UserDefaults.standard.set(nil, forKey: "navClosedTitle") }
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
            if let t, t.accepted == true, let o = book[QuestOpen.key(t)], !o.progress.isEmpty { progress = QuestCore.clean(o.progress, needs: QuestCore.needs(text: t.en ?? "")).keep; UserDefaults.standard.set(progress, forKey: "navProgress") }
            // 下一步一律按任务模型（2026-11-30：只收集东西、不打怪的任务，firstGoal 直接给了“去交”，模型说的“收集 X”没用上）
            applyProgress()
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
            h = walkHint ?? NavHint(dir: .none, text: "资料里查不到从这里去那里的路")
        } else if stepwise {
            // 没走过的地方也要有一句，不然像坏了
            switch goal {
            case .find(let n), .mob(let n):
                let p = seenPlaces?(n).first
                h = NavHint(dir: .none, text: p.map { "\(name(n)) 在 \($0)，这张图还没走过" } ?? QuestTips.tip(n).map { "\(name(n))：\($0.tip)" } ?? WalkNav.anyMob(target?.en ?? "").map { "\(name(n))：\($0)" } ?? "还不知道 \(name(n)) 在哪")
            case .start: h = target?.accepted == true ? nil : fromText.map { NavHint(dir: .none, text: "找 \($0)，还没见过") }
            default: h = endText.map { NavHint(dir: .none, text: "找 \($0)，还没见过") }
            }
        }
        if h != hint { hint = h; trace("nav: 箭头 \(h.map { "\($0.dir) \($0.text)" } ?? "无")") }
    }


    /// 识别还没准备好 / 卡住了：认不出地图时写这个原因
    @Published private(set) var ocrNotice: String?
    func setNotice(_ s: String?) {
        guard s != ocrNotice else { return }
        ocrNotice = s
        updateHint()
    }
    private var helperBusy = false
    private var helperLog = ""
    /// 用户点 × 结束导航后，不自动从追踪里再选上（打开任务详情才重新开始）
    private var closed = UserDefaults.standard.bool(forKey: "navClosed")
    /// 关掉任务助手（用户点 ✕）：箭头、自己点的升级目标一起停；游戏里追踪框、任务窗口还是这个任务也不再自己打开，
    /// 换成别的任务、或在任务窗口里点了别的任务才重新出来（2026-11-29 用户：关了导航还在，让我去别处）
    @Published private(set) var closedTitle: String? = UserDefaults.standard.string(forKey: "navClosedTitle")
    private var closedTarget: NavTarget?
    func close() {
        trace("nav: 用户关了任务助手（\(target?.title ?? "没有任务")），停止带路")
        closedTitle = target?.title; closedTarget = target; UserDefaults.standard.set(closedTitle, forKey: "navClosedTitle")
        closed = true; UserDefaults.standard.set(true, forKey: "navClosed")
        questWindowReopened = false
        planGoal = nil
        if target == nil { objectWillChange.send(); onQuestChange?() }
        setTarget(nil)
        setWalk(goal: nil)
    }
    /// 关掉任务助手以后，游戏里的任务窗口关过：再打开时照常显示任务助手（2026-11-29 用户：又打开任务了怎么不切回来）
    private var questWindowReopened = false
    func questWindowClosed() {
        guard closed, closedTitle != nil, !questWindowReopened else { return }
        questWindowReopened = true
        trace("nav: 任务窗口关了，下次打开任务就重新显示任务助手")
    }
    /// 升级助手里点“重新打开”
    func reopen() {
        guard let t = closedTarget ?? closedTitle.map({ NavTarget(title: $0) }) else { return }
        trace("nav: 用户重新打开任务助手（\(t.title)）")
        closedTitle = nil; closedTarget = nil; UserDefaults.standard.set(nil, forKey: "navClosedTitle")
        setTarget(t)
    }

    /// 每 3 秒：看右上角的 Quest Helper（玩家可能把它往下挪，躲开 buff 图标：范围放大到右边上半截，靠标题认），更新进度；没在导航时自动导航第一个追踪的任务
    /// 带路的任务在追踪框里出现过（标题）、之后连着几次没看到
    private var trackerHad: String?, trackerGone = 0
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
        // 带路的任务从追踪框里没了（交了、放弃了），追踪框里只剩一个任务：换成它（2026-11-29 交了 Shawn 接了 Eliminate Monsters，任务助手还停在 Shawn）
        if let t = target, !items.isEmpty {
            let tracked = items.filter { !$0.objectives.isEmpty }
            let here = items.contains { it in Fuzzy.similar(it.title.lowercased(), t.title.lowercased(), tolerance: 0.25) || t.title.lowercased().hasPrefix(it.title.lowercased().replacingOccurrences(of: ".", with: "")) }
            if here { trackerHad = t.title; trackerGone = 0 }
            else if trackerHad == t.title {
                trackerGone += 1
                if trackerGone >= 2, tracked.count == 1 {
                    let q = QuestState.make(QuestSeen(title: tracked[0].title, accepted: true))
                    if q.cardId != nil, q.title != t.title {
                        trace("nav: 追踪框里没有 \(t.title) 了（交了或放弃），换成追踪的 \(q.title)")
                        var nt = NavTarget(title: q.title); nt.accepted = true
                        trackerHad = nil; trackerGone = 0
                        setTarget(nt); setProgress(tracked[0].objectives, sure: false)
                    }
                }
            }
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
        doneTitles = Set((try? Data(contentsOf: doneURL(n))).flatMap { try? JSONDecoder().decode([String].self, from: $0) } ?? [])
        trace("quest: \(n) 做完的任务 \(doneTitles.count) 个")
        myStats = (try? Data(contentsOf: statsURL(n))).flatMap { try? JSONDecoder().decode(CharStats.self, from: $0) }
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
        // 只列任务要打、还没打够的（用户定：和任务无关的怪不显示，2026-11-27 Perion 的活动火鸡）
        let need = model.seenHere.filter { model.taskMob($0.name).map { !$0.done } ?? false }
        if !need.isEmpty {
            let all = need.sorted { (model.taskMob($0.name).map { $0.done ? 1 : 0 } ?? 2, $0.lv ?? 999, $0.name) < (model.taskMob($1.name).map { $0.done ? 1 : 0 } ?? 2, $1.lv ?? 999, $1.name) }
            Text("这张图就有任务要打的怪").font(.system(size: 10)).foregroundStyle(Color.mSub)
            FlowChips(items: all.prefix(small ? 6 : 12).map { m in
                let t = model.taskMob(m.name)
                let zh = QuestTips.mobZh(m.name).map { "\($0) " } ?? ""
                return (zh + m.name + ((m.lv ?? MobIndex.info(m.name)?.lv).map { " Lv.\($0)" } ?? "") + (MobIndex.info(m.name)?.weak.map { " 怕" + $0.map(PackWords.element).joined(separator: "") } ?? "") + (t.map { " · " + $0.text } ?? ""), t.map { $0.done ? Color(nsColor: Maple.done) : Color(nsColor: Maple.warn) } ?? Color.mText)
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
    /// 标题条右边：任务助手 / 升级助手 切换（用户定 2026-11-29，代替原来的 ✕）
    private var bar: some View { HelperSwitch(model: model, quest: true) }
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
            WidgetCard(title: "任务助手 · \(q.title)", reserve: 130) {
                // 放不下就换行（按钮多了会挤成“已接 ✓ Chief…”）
                if let qs = model.quest { questButtons(q, qs) }
                if !tight, let s = model.walkHere?() { Text("现在在 " + MapNames.show(s) + (model.hereIsTown?() == true ? "（城镇）" : "")).font(.system(size: 10)).foregroundStyle(Color.mSub).lineLimit(1) }
                if model.walkGoal == nil, !model.walkUnknown.isEmpty {
                    Text("任务里提到、还没去过或没见过：" + model.walkUnknown.joined(separator: "、")).font(.system(size: 10)).foregroundStyle(Color.mSub).lineLimit(2)
                }
                // 挤的时候：步骤和上面的按钮重复，有目的地就不写
                if let qs = model.quest, model.goal.isStep, !qs.steps.isEmpty { questStepList(qs) }
                else { ForEach(Array(model.stepLines.enumerated()), id: \.offset) { _, l in Text(l.0).font(.system(size: 11)).foregroundStyle(l.1 == .todo ? Color.mText : l.1.color).fixedSize(horizontal: false, vertical: true) } }
                if let s = model.tipDest { Text(s).font(.system(size: 11, weight: .semibold)).foregroundStyle(Color.mText).lineLimit(2) }
                if let s = model.stepwise ? model.stepTip : model.tip, !s.isEmpty { Text("经验：" + s).font(.system(size: 11)).foregroundStyle(Color.mText).fixedSize(horizontal: false, vertical: true) }
                if !tight, model.tip == nil, !model.stepwise, let b = q.brief { Text("大意：" + b).font(.system(size: 10)).foregroundStyle(Color.mSub).lineLimit(3).fixedSize(horizontal: false, vertical: true) }
                if !tight, let c = model.chainLine { Text(c).font(.system(size: 10)).foregroundStyle(Color.mSub).lineLimit(2).fixedSize(horizontal: false, vertical: true) }
                if let t = model.togetherLine { Text(t).font(.system(size: 10, weight: .semibold)).foregroundStyle(Color(nsColor: Maple.done)).lineLimit(2).fixedSize(horizontal: false, vertical: true) }
                if let qs = model.quest, !qs.later.isEmpty {
                    Text("这条任务线后面要：" + qs.later.map { l in l.needs.map { ($0.kill ? "打 " : "") + model.name($0.what) + ($0.n.map { " ×\($0)" } ?? "") }.joined(separator: "、") + "（\(l.title)）" }.joined(separator: "；") + "，可以顺路先攒")
                        .font(.system(size: 10)).foregroundStyle(Color.mText).lineLimit(3).fixedSize(horizontal: false, vertical: true)
                }
                if !tight, let qs = model.quest, let r = qs.rewardText {
                    Text("奖励：" + r + (qs.rotation.map { " · " + $0 } ?? "")).font(.system(size: 10)).foregroundStyle(Color.mSub).lineLimit(2).fixedSize(horizontal: false, vertical: true)
                }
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
        } else if let lv = model.myLevel() {
            LevelCard(model: model, level: lv, tight: tight)
        }
    }
    /// 三张卡：接 → 做 → 交（用户定 2026-11-27）。点“做”，下面列出要做的每一项；全部照任务模型画
    @ViewBuilder private func questButtons(_ t: NavTarget, _ q: QuestState) -> some View {
        Wrap {
            if q.accepted == .yes { pick("已接 ✓" + (model.fromNpc.map { " " + $0 } ?? ""), .start, .done) }
            else { pick("去接 " + (model.fromNpc ?? "？"), .start, .doing) }
            let done = q.steps.filter { $0.done == .yes }.count
            let doing = model.goal.isStep
            let st: NavModel.State = !q.steps.isEmpty && done == q.steps.count ? .done : q.accepted == .yes ? .doing : .todo
            stage(q.talkOnly ? "要做：说话就行" + (q.accepted == .yes ? " ✓" : "") : q.steps.isEmpty ? "要做什么：资料里没写" : (q.steps.count == 1 && q.steps[0].need != nil ? "要做 \(q.steps[0].have.map(String.init) ?? "?")/\(q.steps[0].need!)" : "要做 \(done)/\(q.steps.count) 项") + (st == .done ? " ✓" : ""), on: doing, q.talkOnly && q.accepted == .yes ? .done : st) {
                if let s = q.steps.first(where: { $0.done != .yes }) ?? q.steps.first { model.pick(model.goal(of: s)) }
            }
            if let f = q.turnIn {
                let label = q.talkOnly ? "去找 " : q.ready == .yes ? "可以交了 " : q.steps.isEmpty ? "去找 " : "去交 "
                pick(label + f.npc + (f.sure ? "" : "？"), .end, q.ready == .yes || q.steps.isEmpty ? .doing : .todo)
            } else {
                stage(q.ready == .yes ? "东西齐了 ✓，不知道交给谁" : "交给谁：不知道", on: model.goal == .end, q.ready == .yes ? .done : .todo) { model.pick(.end) }
            }
        }
    }
    /// “做”下面的清单：每一项一行，点哪一项箭头就带去哪；点中的那项写去哪张图
    @ViewBuilder private func questStepList(_ q: QuestState) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            ForEach(Array(q.steps.enumerated()), id: \.offset) { _, s in
                let g = model.goal(of: s), on = model.goal == g, st = model.state(of: s)
                Button { model.pick(g) } label: {
                    HStack(alignment: .firstTextBaseline, spacing: 5) {
                        Text(st == .done ? "✓" : on ? "▶" : "·").font(.system(size: 10, weight: .bold)).foregroundStyle(st == .done ? st.color : on ? Color(nsColor: Maple.warn) : Color.mSub).frame(width: 10)
                        Text(model.stepText(s, detail: on)).font(.system(size: 11, weight: on ? .semibold : .regular))
                            .foregroundStyle(st == .done ? st.color : on ? Color(nsColor: Maple.warn) : Color.mText).fixedSize(horizontal: false, vertical: true)
                    }.contentShape(Rectangle())
                }.buttonStyle(.plain)
            }
        }
    }
    private func stage(_ t: String, on: Bool, _ state: NavModel.State, _ act: @escaping () -> Void) -> some View {
        Button(action: act) {
            Text(t).font(.system(size: 10, weight: .bold)).lineLimit(1).minimumScaleFactor(0.7)
                .foregroundStyle(on ? .white : state.color).padding(.horizontal, 6).frame(height: 18)
                .background(RoundedRectangle(cornerRadius: 4).fill(on ? (state == .todo ? Color(nsColor: Maple.strip) : state.color) : Color.black.opacity(0.06)))
        }.buttonStyle(.plain)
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
          VStack(spacing: 4) {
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
            .frame(height: 48)
            if let k = model.sketch { MapSketchView(s: k).frame(width: NavArrowPanel.sketchSize(k).width, height: NavArrowPanel.sketchSize(k).height) }
          }
          .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
    }
    private func icon(_ d: NavHint.Dir) -> String? {
        switch d {
        case .left: "arrow.left"; case .right: "arrow.right"; case .up: "arrow.up"; case .down: "arrow.down"; case .upLeft: "arrow.up.left"; case .upRight: "arrow.up.right"; case .downLeft: "arrow.down.left"; case .downRight: "arrow.down.right"; case .here: "checkmark"; case .trap: "xmark.circle.fill"; case .none: nil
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
        case .here, .none, .trap: .zero
        }
    }
    var body: some View {
        Image(systemName: icon).font(.system(size: 24, weight: .black)).foregroundStyle(dir == .trap ? Color(nsColor: Maple.rgb(235, 50, 40)) : Color(nsColor: Maple.rgb(255, 210, 60)))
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
    private static let bar: CGFloat = 28
    private static let base = CGSize(width: 300, height: 48)
    /// 示意小地图多大：宽最多 220，高按图的比例（60~150）
    static func sketchSize(_ s: MapSketch) -> CGSize {
        let h = min(150, max(60, 220 * s.vh / max(1, s.vw)))
        return CGSize(width: min(220, h * s.vw / max(1, s.vh)), height: h)
    }
    private var size: CGSize { model.sketch.map { CGSize(width: Self.base.width, height: Self.base.height + 4 + Self.sketchSize($0).height) } ?? Self.base }
    private var room: CGSize { CGSize(width: max(1, game.width - size.width), height: max(1, game.height - Self.bar - size.height)) }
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
            ?? CGPoint(x: game.midX - size.width / 2, y: game.minY + Self.bar + (game.height - Self.bar) * 0.23)
        let f = Coords.toAppKit(CGRect(origin: o, size: size))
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


/// 没在带任务时：升级助手（去哪打、哪种怪划算、能接什么任务），点一下就带路。数据全是 OSMS 的
struct LevelCard: View {
    @ObservedObject var model: NavModel
    let level: Int
    var tight = false
    var body: some View {
        let p = model.plan
        WidgetCard(title: "升级助手 · Lv \(level)", reserve: 130) {
            if p.spots.isEmpty && p.picks.isEmpty {
                Text("还没有地图资料，走两步再看").font(.system(size: 10)).foregroundStyle(Color.mSub)
            }
            if !p.spots.isEmpty {
                Text(model.myStats?.avgDamage != nil ? "去哪打（按你的攻击、命中算打怪快慢，越近越好）" : "去哪打（等级合适的怪 × 只数，越近越好；打开属性窗口的详情，能按你的攻击算）").font(.system(size: 10)).foregroundStyle(Color.mSub)
                ForEach(Array(p.spots.prefix(tight ? 2 : 3).enumerated()), id: \.offset) { _, s in
                    row(s.line, on: model.planGoal == s.key) { model.planGoal == s.key ? model.stopPlan() : model.goHunt(s) }
                }
            }
            if !tight {
                let best = LevelPlan.bestMobs(level: level, limit: 4)
                if !best.isEmpty {
                    Text("最划算的怪：" + best.map { m in
                        (MobIndex.zh(m.en) ?? m.en) + " Lv.\(m.lv)" + (LevelPlan.accNeeded(m, level: level).map { need in
                            model.myStats?.accuracy.map { $0 >= need ? "（打得中）" : "（命中不够：要约 \(need)，你 \($0)）" } ?? "（命中约 \(need)）" } ?? "")
                    }.joined(separator: "、")).font(.system(size: 10)).foregroundStyle(Color.mText).lineLimit(3).fixedSize(horizontal: false, vertical: true)
                        .help("按“经验 ÷ 血”排，每点血给的经验多的在前。命中：每下都打得中大概要多少命中（常见估算公式，看自己属性窗口的命中比一比）")
                }
            }
            if !p.picks.isEmpty {
                Text("能接的任务（等级够、前置做过；经验高、近的在前）").font(.system(size: 10)).foregroundStyle(Color.mSub)
                ForEach(Array(p.picks.prefix(tight ? 2 : 3).enumerated()), id: \.offset) { _, q in
                    row(q.line, on: model.planGoal == q.title) { model.planGoal == q.title ? model.stopPlan() : model.goQuest(q) }
                }
            }
        }
        .overlay(alignment: .topTrailing) { HelperSwitch(model: model, quest: false) }
        .padding(.horizontal, 8).padding(.top, 5)
    }
    private func row(_ t: String, on: Bool, _ act: @escaping () -> Void) -> some View {
        Button(action: act) {
            HStack(alignment: .firstTextBaseline, spacing: 5) {
                Text(on ? "▶" : "·").font(.system(size: 10, weight: .bold)).foregroundStyle(on ? Color(nsColor: Maple.warn) : Color.mSub).frame(width: 10)
                Text(t).font(.system(size: 11, weight: on ? .semibold : .regular)).foregroundStyle(on ? Color(nsColor: Maple.warn) : Color.mText)
                    .lineLimit(2).fixedSize(horizontal: false, vertical: true)
            }.contentShape(Rectangle())
        }.buttonStyle(.plain).help(on ? "再点一下不带路" : "点一下带路过去")
    }
}

/// 任务助手、升级助手两个按钮（像聊天翻译标题条上的按钮）：点“升级助手”= 关掉任务助手、停止带路；点“任务助手”= 回到关掉的那个任务
struct HelperSwitch: View {
    @ObservedObject var model: NavModel
    /// 现在显示的是任务助手
    let quest: Bool
    var body: some View {
        HStack(spacing: 4) {
            tab("任务助手", on: quest, enabled: quest || model.closedTitle != nil) { if !quest { model.reopen() } }
                .help(quest || model.closedTitle != nil ? "看任务" : "还没有任务：在游戏里打开任务窗口点一个任务")
            tab("升级助手", on: !quest, enabled: true) { if quest { model.close() } }
                .help("去哪打怪升级（会停掉任务的带路）")
        }
        .padding(.trailing, 6).frame(height: MapleCardView.strip)
    }
    private func tab(_ t: String, on: Bool, enabled: Bool, _ act: @escaping () -> Void) -> some View {
        Button(action: act) { MapleButtonLabel(title: t, pressed: on) }
            .buttonStyle(.plain).opacity(enabled ? 1 : 0.45).disabled(!enabled || on)
    }
}

/// 导航小地图：有 OSMS 渲染图（已下到本机）就用它当底图，没有就只画示意。
/// 标记：门（蓝圈）、NPC（绿点）、要去的地方（红圈闪；隐藏门写“隐藏门”）、自己（黄点）
struct MapSketchView: View {
    let s: MapSketch
    @ObservedObject private var images = MapImages.shared
    @State private var on = false
    var body: some View {
        GeometryReader { geo in
            let bg = s.img.flatMap { images.crop($0, x: s.vx, y: s.vy, w: s.vw, h: s.vh) }
            let pad: CGFloat = bg == nil ? 8 : 0
            let sx = (geo.size.width - pad * 2) / max(1, s.vw), sy = (geo.size.height - pad * 2) / max(1, s.vh)
            let pt = { (p: MapSketch.Spot) in CGPoint(x: pad + (p.x - s.vx) * sx, y: pad + (p.y - s.vy) * sy) }
            let inView = { (p: MapSketch.Spot) in p.x >= s.vx && p.x <= s.vx + s.vw && p.y >= s.vy && p.y <= s.vy + s.vh }
            ZStack(alignment: .topLeading) {
                if let bg {
                    Image(nsImage: bg).resizable().interpolation(.high).frame(width: geo.size.width, height: geo.size.height)
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                } else {
                    RoundedRectangle(cornerRadius: 8).fill(.black.opacity(0.55))
                }
                RoundedRectangle(cornerRadius: 8).strokeBorder(.white.opacity(0.5), lineWidth: 1)
                ForEach(Array(s.doors.filter(inView).enumerated()), id: \.offset) { _, d in
                    Circle().strokeBorder(Color(red: 0.4, green: 0.7, blue: 1), lineWidth: 2).frame(width: 9, height: 9).position(pt(d))
                }
                if bg == nil {
                    ForEach(Array(s.npcs.filter(inView).enumerated()), id: \.offset) { _, n in
                        Circle().fill(Color.green).frame(width: 6, height: 6).position(pt(n))
                    }
                }
                if let g = s.goal {
                    Circle().strokeBorder(Color.red, lineWidth: 3).frame(width: on ? 22 : 13, height: on ? 22 : 13)
                        .shadow(color: .black, radius: 1).position(pt(g))
                    Text(s.hidden ? "隐藏门" : "这里").font(.system(size: 11, weight: .heavy)).foregroundStyle(.white)
                        .padding(.horizontal, 3).background(RoundedRectangle(cornerRadius: 3).fill(Color.red.opacity(0.85)))
                        .position(x: min(geo.size.width - 22, max(22, pt(g).x)), y: pt(g).y < 26 ? pt(g).y + 18 : pt(g).y - 17)
                }
                if let m = s.me, inView(m) {
                    Circle().fill(Color.yellow).frame(width: 9, height: 9).overlay(Circle().stroke(.black, lineWidth: 1.5)).position(pt(m))
                }
            }
        }
        .onAppear { withAnimation(.easeInOut(duration: 0.6).repeatForever(autoreverses: true)) { on = true } }
    }
}
