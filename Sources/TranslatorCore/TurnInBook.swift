// 玩家自己看到的“这个任务交给谁 / 找谁接”：和 NPC 说话时对话框里列着 “(Lv.10) Alex's Request (Completable)”，
// 说明这个 NPC 就是交这个任务的人（Available = 他发这个任务）。开源任务卡没有“交给谁”，这是我们自己补的事实。
// 只存本机（数据目录 turnins.json）；以后可以随贡献包导出。
import Foundation

public struct TurnInBook: Codable, Sendable, Equatable {
    public enum Role: String, Codable, Sendable { case end, start }
    /// 任务名 → NPC 名 → 看到几次（名字偶尔认花，取次数最多的）
    public var end: [String: [String: Int]] = [:]
    public var start: [String: [String: Int]] = [:]
    public init() {}

    /// 对话框里的一个任务选项 → 任务名和它对这个 NPC 是交还是接。认不出返回 nil
    /// “(Lv.10) Alex's Request (Completable)”、“Alex's Request (Complete)”、“(Lv.8) Bigger Mushrooms (Available)”
    public static func option(_ raw: String) -> (title: String, role: Role)? {
        guard let m = raw.range(of: "\\(\\s*(Completable|Complete|Available)\\s*\\)?\\s*$", options: [.regularExpression, .caseInsensitive]) else { return nil }
        let tag = raw[m].lowercased()
        var t = String(raw[..<m.lowerBound])
        t = t.replacingOccurrences(of: "^\\s*[0-9]{1,2}\\s*[.)、]\\s*", with: "", options: .regularExpression)
            .replacingOccurrences(of: "^\\s*\\(\\s*Lv\\.?\\s*[0-9Oo]{1,3}\\s*\\)\\s*", with: "", options: [.regularExpression, .caseInsensitive])
            .trimmingCharacters(in: .whitespaces)
        guard t.filter(\.isLetter).count >= 4 else { return nil }
        // 名字按任务卡对回（认错一两个字母）；卡上没有的原样记
        return (QuestCards.titleSnap.fix(t) ?? t, tag.contains("available") ? .start : .end)
    }

    /// 记一次；新的事实返回 true（好写日志、存盘）
    public mutating func see(_ title: String, npc: String, role: Role) -> Bool {
        var d = role == .end ? end : start
        let first = d[title]?[npc] == nil
        d[title, default: [:]][npc, default: 0] += 1
        if role == .end { end = d } else { start = d }
        return first
    }

    /// 这个任务交给谁（自己看到的，次数最多的）
    public func endNpc(_ title: String) -> String? { end[title]?.max { ($0.value, $1.key) < ($1.value, $0.key) }?.key }

    /// 全局一份（app 启动时从数据目录读进来）
    nonisolated(unsafe) public static var shared = TurnInBook()
}

extension QuestCards {
    /// 任务卡上的标题（对回认花的任务名用）
    static let titleSnap = NameSnap(cards.map(\.title), rule: .targets)
    /// 任务列表里的一行（可能截断、认花）→ 卡上的标题；对不上 nil
    public static func listTitle(_ raw: String) -> String? {
        let t = raw.trimmingCharacters(in: .whitespaces)
        if Set(cards.map(\.title)).contains(t) { return t }
        return titleSnap.fix(t) ?? title(prefix: t)
    }
    /// 被截断的标题（任务列表里 “First Greeting with Jake, th…”）：去掉末尾的省略号，至少 12 个字、只有一张卡的标题以它开头才算
    /// 几张卡都以它开头（“[Forest of Patience] Sa…” 有 Diet Medicine、Anti-Aging Medicine 两张，2026-11-30）：
    /// 看正文、进度里有没有某张卡要的东西 / 怪（Pink Anthurium），只有一张对上才给
    static func title(prefix raw: String, text: String = "") -> String? {
        var t = raw.trimmingCharacters(in: .whitespaces)
        while let l = t.last, l == "." || l == "…" || l == " " { t.removeLast() }
        let k = t.lowercased().filter { $0.isLetter || $0.isNumber }
        guard k.count >= 12 else { return nil }
        let hits = Set(cards.map(\.title).filter { $0.lowercased().filter { $0.isLetter || $0.isNumber }.hasPrefix(k) })
        if hits.count == 1 { return hits.first }
        let body = text.lowercased()
        guard hits.count > 1, !body.isEmpty else { return nil }
        let byNeed = hits.filter { h in cards.contains { $0.title == h && $0.steps.contains { $0.what.map { body.contains($0.lowercased()) } ?? false } } }
        return byNeed.count == 1 ? byNeed.first : nil
    }
    /// 正文里现在这个任务：正文开头可能先是任务线的名字（它常常也是第一个任务的标题），后面才是现在这个任务。
    /// 前 160 个字里先出现的是任务线名、后面又出现这条线里的别的任务 → 取后面那个；只有一个而且就在开头 → 取它。都不是 nil
    static func current(in text: String) -> String? {
        let t = String(text.lowercased().prefix(160))
        var hits: [(String, Int)] = []
        for c in Set(cards.map(\.title)) {
            if let r = t.range(of: c.lowercased()) { hits.append((c, t.distance(from: t.startIndex, to: r.lowerBound))) }
        }
        hits.sort { ($0.1, -$0.0.count) < ($1.1, -$1.0.count) }
        guard let first = hits.first else { return nil }
        let isArc = cards.contains { $0.arc == first.0 }
        if isArc, let later = hits.dropFirst().first(where: { h in h.1 >= first.1 + first.0.count && cards.contains { $0.title == h.0 && $0.arc == first.0 } }) { return later.0 }
        return first.1 <= 3 ? first.0 : nil
    }
    /// 正文里的任务标题（前面可能还有任务线的名字 “Alex the Runaway Kid Talking to Stan …”）：
    /// 卡上的标题在正文前 120 个字里出现得最早的；同一位置取最长的
    static func title(in text: String) -> String? {
        let t = String(text.lowercased().prefix(120))
        let hits = Set(cards.map(\.title)).compactMap { c -> (String, Int)? in
            guard let r = t.range(of: c.lowercased()) else { return nil }
            return (c, t.distance(from: t.startIndex, to: r.lowerBound))
        }
        return hits.min { ($0.1, -$0.0.count) < ($1.1, -$1.0.count) }?.0
    }
}
