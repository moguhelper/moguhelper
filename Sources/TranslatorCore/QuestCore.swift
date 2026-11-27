// 任务核心（重搭的骨架，见 private/docs/任务与导航体检.md）：读屏观察 → 核对 → 任务状态 → 下一步。
// 这里不碰界面、不认冒险岛的画面；读屏的结果当成“观察”交进来，核对过的才算数。
// 第一块：观察核对——读到的目标名先对回任务卡上的写法，对不上就不进进度（2026-11-26 认花的名字变成一排重复按钮）。
import Foundation

public enum QuestCore {
    /// 任务卡（或自己写的经验）上这个任务要的一样东西
    public struct Need: Sendable, Equatable {
        public var name: String
        /// 打怪（卡上打怪一般不写只数，游戏里是 0/25）
        public var kill: Bool
        public var n: Int?
    }

    /// 这个任务要什么：按任务正文里的标题对卡（别拿已经记下的进度名去对，那些可能是认花的）。
    /// nil = 不知道（没对上卡，或卡上步骤是空的）
    public static func needs(text: String) -> [Need]? {
        guard let note = QuestTips.match(text, []) else { return nil }
        if let id = note.card {
            guard let c = QuestCards.card(id), !c.steps.isEmpty else { return nil }
            // 同名的几个版本（轮换任务 Donating to Henesys 有 18 个）：标题分不出是哪个，几个版本要的都算，别把真进度当认花丢掉
            let same = QuestCards.cards.filter { $0.title == c.title }
            if same.count > 1 {
                var out: [Need] = []
                for s in same.flatMap(\.steps) { if let w = s.what, !out.contains(where: { $0.name == w }) { out.append(Need(name: w, kill: s.do == "kill", n: nil)) } }
                return out.isEmpty ? nil : out
            }
            return c.steps.compactMap { s in s.what.map { Need(name: $0, kill: s.do == "kill", n: s.n) } }
        }
        return note.need.isEmpty ? nil : note.need.map { Need(name: $0, kill: QuestTips.mob($0) == $0, n: nil) }
    }

    /// 读到的一个目标名 → 卡上的写法。卡上没写要什么：原样收下；写了但对不上：nil（丢掉）
    public static func canonical(_ name: String, needs: [Need]?) -> String? {
        guard let needs, !needs.isEmpty else { return name }
        if let n = needs.first(where: { $0.name.caseInsensitiveCompare(name) == .orderedSame }) { return n.name }
        let k = Fuzzy.normalize(name)
        guard k.count >= 4 else { return nil }
        let d = needs.map { n -> (String, Int) in
            let b = Fuzzy.normalize(n.name)
            return (n.name, Fuzzy.distance(k, b, limit: max(k.count, b.count)))
        }.sorted { $0.1 < $1.1 }
        guard let best = d.first else { return nil }
        let lim = max(2, Int(Double(max(k.count, Fuzzy.normalize(best.0).count)) * 0.3))
        // 最近的那个要够近，而且第二近的明显更远（Green Mushroom / Green Mushroom Cap 只差 3 个字母）
        guard best.1 <= lim, d.count == 1 || d[1].1 >= best.1 + 2 else { return nil }
        return best.0
    }

    /// 核对一批进度：名字换成卡上的写法，对不上的丢掉；卡上的写法和认花的都有时以卡上写法那份为准
    public static func clean(_ p: [String: [Int]], needs: [Need]?) -> (keep: [String: [Int]], dropped: [String]) {
        var keep: [String: [Int]] = [:], dropped: [String] = []
        for k in p.keys.sorted() {
            guard let c = canonical(k, needs: needs) else { dropped.append(k); continue }
            // 卡上的写法本身读到了：以它为准，不让认花的那份盖掉
            if keep[c] != nil, c != k { continue }
            keep[c] = p[k]
        }
        return (keep, dropped)
    }
}
