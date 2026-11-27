// 任务的判断层：交给谁、要做的事知不知道、能不能交。和界面无关，没有资料表（公开版）也能用。
// 规矩：资料里没写的就是“不知道”，不能当成“没有”或“做完了”；每个结论记下从哪来，推出来的要让玩家看出没核实。
// （2026-11-26：Alex's Request 卡上没写步骤、没写交给谁，被判成“东西齐了，交给 Alex”，其实要去 Henesys 找 Chief Stan）
import Foundation

/// 三种结果：是、不是、不知道
public enum Tri: String, Sendable, Equatable { case yes, no, unknown }

/// 一个 NPC 结论和它的来源
public struct NpcFact: Sendable, Equatable {
    public enum Source: String, Sendable { case own = "自己写的经验", card = "任务卡", text = "任务正文", chain = "按任务线推的" }
    public var npc: String, place: String?, src: Source
    public init(npc: String, place: String? = nil, src: Source) { self.npc = npc; self.place = place; self.src = src }
    /// 任务线推出来的没核实：界面上写“可能”
    public var sure: Bool { src != .chain }
    public var label: String { npc + (place.map { "（\($0)）" } ?? "") }
}

public enum QuestFacts {
    /// 交给谁。先看经验、任务卡（用户定），再从正文读（“Bring them to …”），再按任务线推；都没有就是 nil = 不知道。
    /// 绝不拿接任务的人顶上。names：见过的 NPC 名字
    public static func turnIn(text: String, items: [String], names: [String]) -> NpcFact? {
        let n = QuestTips.match(text, items)
        if let n, let who = n.npc { return NpcFact(npc: who, place: n.town, src: n.card == nil ? .own : .card) }
        if let who = WalkNav.endNpc(text: text, names: names) { return NpcFact(npc: who, src: .text) }
        if let id = n?.card, let c = QuestCards.card(id), c.steps.isEmpty, let p = QuestCards.chainNext(c), let who = p.npc {
            return NpcFact(npc: who, place: p.place, src: .chain)
        }
        return nil
    }

    /// 要做的事知不知道：屏幕上看到了进度，或任务卡写了步骤，或自己写过经验。
    /// 任务卡步骤是空的 = 资料里没有（93 张没写交给谁的卡步骤全是空的），不是“什么都不用做”
    public static func stepsKnown(text: String, items: [String], progress: [String: [Int]]) -> Bool {
        if !progress.isEmpty { return true }
        guard let n = QuestTips.match(text, items) else { return false }
        if let id = n.card { return !(QuestCards.card(id)?.steps.isEmpty ?? true) }
        return true
    }

    /// 能不能交：有没够的 = 不能；看到的都够了 = 能；什么都没看到 = 不知道
    /// （自己写的经验里什么都不用带的“说话任务”除外：那是确认过的）
    public static func ready(text: String, items: [String], progress: [String: [Int]]) -> Tri {
        let seen = progress.values.filter { $0.count == 2 }
        if seen.contains(where: { $0[0] < $0[1] }) { return .no }
        if !seen.isEmpty { return .yes }
        if let n = QuestTips.match(text, items), n.card == nil, n.need.isEmpty, n.npc != nil { return .yes }
        return .unknown
    }

    /// 日志用一行：交给谁（来源）、步骤知不知道、能不能交
    public static func describe(text: String, items: [String], names: [String], progress: [String: [Int]]) -> String {
        let t = turnIn(text: text, items: items, names: names)
        return "交给 \(t.map { "\($0.label)〔\($0.src.rawValue)〕" } ?? "不知道")，步骤\(stepsKnown(text: text, items: items, progress: progress) ? "知道" : "不知道")，能交 \(ready(text: text, items: items, progress: progress).rawValue)"
    }
}
