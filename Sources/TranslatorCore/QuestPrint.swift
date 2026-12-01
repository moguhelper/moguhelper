import Foundation

/// 按任务窗口里的正文认是哪个任务（2026-11-30 用户同意：根治“标题是任务线名 / 被截断 / 认花了”就对不上卡）。
/// 数据包每张卡有 OSMS 任务说明的指纹 fp（private/tools/osms/add_fingerprints.py 生成，不放原文）：
/// 小写、只留字母数字分词 → 连着 3 个词一组算 FNV-1a 32 位 → 只留偶数。这里对读到的正文做一样的事，数每张卡命中几个。
/// 两边算法改一处要一起改。
public enum QuestPrint {
    public struct Hit: Sendable, Equatable {
        public var id: String, title: String
        /// 命中几个、读到的正文一共几个、第二像的命中几个
        public var hits: Int, of: Int, second: Int
        public var note: String { "正文指纹 \(hits)/\(of)，第二像 \(second)" }
    }
    static func words(_ t: String) -> [String] {
        t.lowercased().replacingOccurrences(of: "’", with: "'")
            .split(whereSeparator: { !(("a"..."z").contains($0) || ("0"..."9").contains($0)) }).map(String.init)
    }
    static func fnv(_ s: String) -> UInt32 {
        var h: UInt32 = 0x811c9dc5
        for b in s.utf8 { h ^= UInt32(b); h = h &* 0x01000193 }
        return h
    }
    public static func prints(_ t: String) -> Set<UInt32> {
        let w = words(t)
        guard w.count >= 3 else { return [] }
        var out = Set<UInt32>()
        for i in 0..<(w.count - 2) { let h = fnv(w[i] + " " + w[i + 1] + " " + w[i + 2]); if h % 2 == 0 { out.insert(h) } }
        return out
    }
    /// 指纹 → 哪几张卡（第一次用时建）
    static let index: [UInt32: [Int]] = {
        var d: [UInt32: [Int]] = [:]
        for (i, c) in QuestCards.cards.enumerated() { for h in c.fp ?? [] { d[h, default: []].append(i) } }
        return d
    }()
    /// 读到的正文最像哪张卡。至少命中 3 个、比第二像的多 2 个以上才给（几张卡说明一模一样时取不出来，交给别的办法）。
    /// 门槛试过：OSMS 全部说明每段、连着两段拿来认自己，“多 2 个”认对 1534、认不出 248、认错 0；“多一倍”认对只有 1181（任务线前后两张常有一段一样）
    public static func best(_ text: String) -> Hit? {
        let p = prints(text)
        guard p.count >= 3, !index.isEmpty else { return nil }
        var n: [Int: Int] = [:]
        for h in p { for i in index[h] ?? [] { n[i, default: 0] += 1 } }
        let r = n.sorted { $0.value > $1.value }
        guard let top = r.first, top.value >= 3 else { return nil }
        let second = r.dropFirst().first?.value ?? 0
        guard top.value >= second + 2 else { return nil }
        let c = QuestCards.cards[top.key]
        return Hit(id: c.id, title: c.title, hits: top.value, of: p.count, second: second)
    }
}
