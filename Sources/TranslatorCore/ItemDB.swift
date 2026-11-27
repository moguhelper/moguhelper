// 物品名的认法（不靠物品表）：屏幕上读到的名字 → 像个名字就用；认花、截断、被挡住半截的对回以前见过的写法。
// 中文名在 ItemNames（Glossary 里自己翻的），英文名单和卖价在知识包 ItemNames.json。
import Foundation

public enum ItemDB {
    static func key(_ s: String) -> String {
        String(s.folding(options: .diacriticInsensitive, locale: nil).lowercased().filter { $0.isLetter || $0.isNumber || $0 == "%" })
    }
    /// 屏幕上的物品名（说明框标题、商店一行）：像个名字就用，去掉强化的 (+3)
    public static func screenName(_ raw: String) -> String? { plainName(raw) }
    static func plainName(_ raw: String) -> String? {
        let t = raw.replacingOccurrences(of: "\\s*\\(\\+\\s*[0-9]+\\)\\s*$", with: "", options: .regularExpression)
            .replacingOccurrences(of: "\\s{2,}", with: " ", options: .regularExpression).trimmingCharacters(in: .whitespaces)
        guard t.range(of: "^[A-Z0-9][A-Za-z0-9'’.,():%+& -]{2,39}$", options: .regularExpression) != nil, t.filter(\.isLetter).count >= 3 else { return nil }
        return t
    }
    /// 捡到提示里的名字对上取过图标的名字：一样的；太长被截断的（Orange Mushro...）按开头；认错一个字母的（数字要一样）。像好几个的不猜
    public static func same(_ name: String, in known: [String]) -> String? {
        if known.contains(name) { return name }
        var t = name
        while t.hasSuffix(".") || t.hasSuffix("…") { t.removeLast() }
        let hit: [String]
        if t != name {
            guard t.count >= 6 else { return nil }
            hit = known.filter { $0.lowercased().hasPrefix(t.lowercased()) }
        } else {
            let k = Array(key(name)), d = k.filter(\.isNumber)
            guard k.count >= 7 else { return nil }
            hit = known.filter { let o = Array(key($0)); return abs(o.count - k.count) <= 1 && o.filter(\.isNumber) == d && Fuzzy.distance(k, o, limit: 1) <= 1 }
        }
        return hit.count == 1 ? hit[0] : nil
    }
    /// 没有物品表（公开版）：两个名字是不是同一样东西、其中一个认错了（Blue Ove / Blue Dye）。返回拼对的那个；看不出来返回 nil
    public static func better(_ a: String, _ b: String) -> String? {
        let x = Array(key(a)), y = Array(key(b))
        guard a != b, min(x.count, y.count) >= 6, x.filter(\.isNumber) == y.filter(\.isNumber), Fuzzy.distance(x, y, limit: 2) <= 2 else { return nil }
        func bad(_ s: String) -> Int { s.lowercased().split(whereSeparator: { !$0.isLetter && $0 != "'" }).filter { $0.count >= 2 && !SpellCheck.isCorrect(String($0)) }.count }
        let p = bad(a), q = bad(b)
        return p < q ? a : q < p ? b : nil
    }
    static func closeColor(_ a: [Int], _ b: [Int]) -> Bool { a.count != 3 || b.count != 3 ? a.count == b.count : zip(a, b).allSatisfy { abs($0 - $1) <= 8 } }
    /// 认错的名字 → 已有的、图标颜色也一样的正确名字；反过来，这个才是对的：哪些旧的要扔掉
    public static func dedupe(_ name: String, color: [Int], among: [String: [Int]]) -> (use: String, drop: [String]) {
        let twins = among.filter { closeColor($0.value, color) }.keys.compactMap { o in better(name, o).map { (o, $0) } }
        if let t = twins.first(where: { $0.1 != name }) { return (t.0, []) }
        return (name, twins.map(\.0))
    }
    /// 认得可能差一点的名字 → 以前见过的写法（Orange Mushron、Arrows for Cros..）
    public static func seenName(_ name: String, in known: [String]) -> String? {
        if known.contains(name) { return name }
        func bare(_ s: String) -> String { var t = s; while let c = t.last, c == "." || c == "…" || c == " " { t.removeLast() }; return t }
        let cut = known.filter { bare($0) != $0 }, t = bare(name)
        // 截断的写法优先（捡东西的提示里长名字都是截断的）
        if let k = cut.first(where: { bare($0) == t }) { return k }
        if let k = same(name, in: known.filter { !cut.contains($0) }) { return k }
        guard let k = same(t, in: cut.map(bare)) else { return nil }
        return cut.first { bare($0) == k }
    }
    /// 认花的捡东西提示（Fragment of Ma.. X Hearned. (Etc)、Octopus Leg Wil earned）：“earned” 前面去掉一两截，能对上见过的名字就算。数量读不出当 1
    public static func looseEarned(_ text: String, known: [String]) -> (name: String, n: Int)? {
        guard !text.contains(" : "), let e = text.range(of: "\\s[a-zA-Z0-9]{0,2}[ecg]a[a-z]{1,4}[dct]\\b", options: .regularExpression) else { return nil }
        let w = text[..<e.lowerBound].split(separator: " ").map(String.init)
        for drop in 0...2 where w.count > drop {
            let tail = w.suffix(drop)
            guard tail.allSatisfy({ $0.count <= 4 }) else { break }
            let t = w.dropLast(drop).joined(separator: " ")
            guard t.filter(\.isLetter).count >= 7, let k = seenName(t, in: known) ?? cutName(t, in: known) else { continue }
            let d = tail.first(where: { $0.range(of: "^[xX×]?[0-9]{1,4}$", options: .regularExpression) != nil })?.filter(\.isNumber)
            return (k, max(1, d.flatMap { Int($0) } ?? 1))
        }
        return nil
    }
    /// 截断的名字又认错一个字母（Fragment or Ma...）：和全名的开头比
    static func cutName(_ t: String, in known: [String]) -> String? {
        let k = Array(key(t))
        guard k.count >= 10 else { return nil }
        let hit = known.filter { let o = Array(key($0)); return o.count > k.count && o.filter(\.isNumber) == k.filter(\.isNumber) && Fuzzy.distance(k, Array(o.prefix(k.count)), limit: 1) <= 1 }
        return hit.count == 1 ? hit[0] : nil
    }
    /// 没见过的名字，普通识别读到的写法：每个词都拼得对才用（Milk Jug）。比较用的键不分大小写、空格
    public static func spelled(_ text: String) -> (key: String, name: String, n: Int)? {
        guard let i = HuntLog.item(text), HuntLog.category(text) != nil, !i.name.contains("."), let n = plainName(i.name), n.filter(\.isNumber).isEmpty else { return nil }
        let ok = n.lowercased().split(whereSeparator: { !$0.isLetter && $0 != "'" }).allSatisfy { $0.count >= 2 && SpellCheck.isCorrect(String($0)) }
        return (key(n), ok ? n : "", i.n)
    }
    /// 逐像素读到的名字前半截被挡住（“Pumpkin Piece” 只读到 “Piece”）：是见过的名字的后半截就算那个；对上好几个分不清的不要
    public static func tailName(_ n: String, in known: [String]) -> String? {
        if known.contains(n) { return n }
        let tails = Set(known.filter { $0.count > n.count && $0.hasSuffix(" " + n) })
        if tails.count == 1 { return tails.first }
        return tails.isEmpty ? n : nil
    }
    /// 捡到的东西叫什么：按字形逐像素读到的（exact）像个名字就收；普通识别读到的要以前见过这个名字
    public static func pickedName(_ text: String, exact: Bool, known: [String] = []) -> (name: String, n: Int)? {
        guard let i = HuntLog.item(text) else { return nil }
        // 普通识别读到的：以前见过这个名字才算，用见过的写法
        if !exact { return Self.seenName(i.name, in: known).map { ($0, i.n) } }
        guard HuntLog.category(text) != nil, i.name.range(of: "^[A-Z0-9][A-Za-z0-9'’.,():%+& -]{2,39}$", options: .regularExpression) != nil else { return nil }
        // 前半截被挡住（“Bows” ← “Arrows for Bows”）：见过的名字和攻略站物品名单里只有一个这样结尾的就补全
        if let t = Self.tailName(i.name, in: known), t != i.name || known.contains(t) { return (t, i.n) }
        return Self.tailName(i.name, in: ItemNames.all).map { ($0, i.n) }
    }
}
