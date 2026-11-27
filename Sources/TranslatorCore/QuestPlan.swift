// 已接任务的清单（每个角色一份 quests.json）：换回以前的任务时进度还在。
import Foundation

/// 已接的一个任务和它的进度
public struct QuestOpen: Codable, Sendable, Equatable {
    public var target: NavTarget
    public var progress: [String: [Int]]
    public var seen: Date
    public init(_ t: NavTarget, progress: [String: [Int]] = [:], seen: Date = Date()) { target = t; self.progress = progress; self.seen = seen }
    public var key: String { Self.key(target) }
    public static func key(_ t: NavTarget) -> String { cleanTitle(t.title) + (t.part.map { "#" + $0 } ?? "") }
    /// 标题前面认花的符号（“› Nella 和废弃都市…”）不算：不然同一个任务会存成两份
    public static func cleanTitle(_ s: String) -> String {
        String(s.drop { !($0.isLetter || $0.isNumber || $0 == "[" || $0 == "【") }).trimmingCharacters(in: .whitespaces)
    }
}
/// 已接任务的清单
public struct QuestBook: Codable, Sendable, Equatable {
    public private(set) var open: [QuestOpen] = []
    public init() {}
    public subscript(_ key: String) -> QuestOpen? { open.first { $0.key == key } }
    /// 看到一个已接的任务。接的是同一串的下一个（上一个正好交给它的 NPC）：上一个算做完
    public mutating func put(_ t: NavTarget, progress: [String: [Int]], now: Date = Date()) {
        let k = QuestOpen.key(t)
        if let i = open.firstIndex(where: { $0.key == k }) {
            open[i].target = t; open[i].seen = now
            open[i].progress.merge(progress) { _, b in b }
            // 以前存下的认花名字（Green Mushroori Caa）一起核对掉
            open[i].progress = QuestCore.clean(open[i].progress, needs: QuestCore.needs(text: t.en ?? "")).keep
            return
        }
        // 同一个任务的标题两次译得不一样（Teo 的收藏 / 茶叶收藏），大意一样就是同一个
        if let i = open.firstIndex(where: { Self.twin($0, QuestOpen(t, progress: progress)) }) {
            open[i].target = t; open[i].seen = now; open[i].progress.merge(progress) { _, b in b }
            return
        }
        open.append(QuestOpen(t, progress: progress, seen: now))
    }
    public mutating func remove(_ key: String) { open.removeAll { $0.key == key } }
    private static func twin(_ a: QuestOpen, _ b: QuestOpen) -> Bool {
        guard let x = a.target.brief, let y = b.target.brief, !x.isEmpty, x == y else { return false }
        return a.progress.isEmpty || b.progress.isEmpty || !Set(a.progress.keys).isDisjoint(with: b.progress.keys)
    }
    /// 追踪框里是英文任务名，清单里是中文的，靠目标名字和要几个对上（像两个任务的不猜）
    public func match(_ it: QuestHelperItem) -> QuestOpen? {
        func score(_ o: QuestOpen) -> Int { it.objectives.filter { x in
            guard let p = o.progress[x.name], p.count == 2, let n = x.count.split(separator: "/").last.flatMap({ Int($0) }) else { return false }
            return p[1] == n
        }.count }
        let hit = open.filter { score($0) > 0 }
        guard let best = hit.map(score).max() else { return nil }
        // 对上几个：对上的目标多的；一样多的取最近看到的（重复存下的旧的不挡路）
        let top = hit.filter { score($0) == best }
        if top.count == 1 { return top[0] }
        let parts = Set(top.map { QuestOpen.cleanTitle($0.target.title) })
        return parts.count == 1 ? top.max { $0.seen < $1.seen } : nil
    }
    /// 以前记下的认花的目标去掉
    public mutating func clean() {
        for i in open.indices { open[i].progress = open[i].progress.filter { QuestHelper.plausible($0.key) }
            let u = QuestHelper.unify(open[i].progress, with: [:]); open[i].progress = u.read.filter { !u.drop.contains($0.key) }
            open[i].target.title = QuestOpen.cleanTitle(open[i].target.title)
            // 知道这个任务要哪几样的：别的任务留下的进度去掉
            if let p = open[i].target.part { let want = Set(p.split(separator: "|").map(String.init)); open[i].progress = open[i].progress.filter { want.contains($0.key) } }
        }
        // 同一个标题：要的东西有重叠（或有一份没记要什么）的是同一个任务，留最近的
        let sorted = open.sorted { $0.seen > $1.seen }
        var kept: [QuestOpen] = []
        for o in sorted {
            let same = kept.contains { k in
                guard k.target.title == o.target.title else { return false }
                let a = Set((k.target.part ?? "").split(separator: "|").map(String.init)), b = Set((o.target.part ?? "").split(separator: "|").map(String.init))
                return o.target.part == nil || a.isEmpty || !a.isDisjoint(with: b) || a.contains { x in b.contains { Fuzzy.distance(Array(x), Array($0), limit: 2) <= 2 } }
            }
            if !same { kept.append(o) }
        }
        open = open.filter { o in kept.contains { $0.key == o.key && $0.seen == o.seen } }
        let all = open.sorted { $0.seen > $1.seen }
        var keep: [QuestOpen] = []
        for o in all where !keep.contains(where: { Self.twin($0, o) }) { keep.append(o) }
        let ids = Set(keep.map(\.key))
        open.removeAll { !ids.contains($0.key) }
    }
    /// 太久没看到的不留
    public mutating func prune(now: Date = Date()) { open.removeAll { now.timeIntervalSince($0.seen) > 30 * 86400 } }
}
