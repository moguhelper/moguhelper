// 数据包里英文的职业、属性、元素、武器种类 → 中文（自己定的叫法，和 Glossary 的 tooltip 词典一致的优先）
import Foundation

public enum PackWords {
    public static func job(_ s: String) -> String {
        ["Warrior": "战士", "Magician": "魔法师", "Bowman": "弓箭手", "Thief": "飞侠", "Pirate": "海盗", "Beginner": "新手"][s] ?? s
    }
    public static func element(_ s: String) -> String {
        ["Fire": "火", "Ice": "冰", "Lightning": "雷", "Poison": "毒", "Holy": "圣"][s] ?? s
    }
    static let statName: [String: String] = [
        "STR": "力量", "DEX": "敏捷", "INT": "智力", "LUK": "运气", "POP": "人气",
        "WAT": "攻击力", "MAD": "魔法力", "PDD": "物理防御", "MDD": "魔法防御", "ACC": "命中", "EVA": "回避",
        "MHP": "HP", "MMP": "MP", "Speed": "移动速度", "Jump": "跳跃",
    ]
    /// 属性一串：“力量 30 敏捷 10” / “攻击力 +32 命中 +1”。不认识的键不写
    public static func stats(_ d: [String: Int], plus: Bool) -> String {
        let order = ["STR", "DEX", "INT", "LUK", "POP", "WAT", "MAD", "PDD", "MDD", "ACC", "EVA", "MHP", "MMP", "Speed", "Jump"]
        return order.compactMap { k in d[k].flatMap { v in statName[k].map { "\($0) \(plus && v > 0 ? "+" : "")\(v)" } } }.joined(separator: " ")
    }
    public static func weapon(_ s: String) -> String {
        let m = ["1H Sword": "单手剑", "2H Sword": "双手剑", "1H Axe": "单手斧", "2H Axe": "双手斧", "1H BW": "单手钝器", "2H BW": "双手钝器",
                 "Spear": "枪", "Polearm": "矛", "Wand": "短杖", "Staff": "长杖", "Bow": "弓", "Crossbow": "弩", "Claw": "拳套", "Dagger": "短刀",
                 "Knuckle": "指节", "Gun": "短枪"]
        return m[s] ?? s
    }
}

/// 任务奖励（任务卡 reward，OSMS 事实）
public struct QuestReward: Decodable, Sendable, Equatable {
    public struct Item: Decodable, Sendable, Equatable { public var n: String, c: Int }
    public struct Group: Decodable, Sendable, Equatable { public var cls: [String]?; public var items: [String] }
    public struct Town: Decodable, Sendable, Equatable { public var town: String?; public var pts: [Int] }
    public var exp: Int?, meso: Int?, items: [Item]?, pick: [Group]?, random: [Group]?, town: Town?

    /// 一行中文：“经验 982 · 金币 555 · 鸡蛋 ×15 · 按职业挑一样（战士 8 选 1）· 随机给 1 样（7 样里）”。
    /// job：自己的职业（英文，知道的话只写自己能挑的）
    public func text(job: String? = nil) -> String {
        func nm(_ s: String) -> String { ItemNames.zh(s) ?? s }
        var t: [String] = []
        if let e = exp { t.append("经验 \(e)") }
        if let m = meso { t.append("金币 \(m)") }
        for i in items ?? [] { t.append(nm(i.n) + (i.c > 1 ? " ×\(i.c)" : "")) }
        if let p = pick, !p.isEmpty {
            let mine = job.flatMap { j in p.first { $0.cls?.contains(j) == true } }
            if let g = mine { t.append("自己挑一样：" + g.items.prefix(4).map(nm).joined(separator: "、") + (g.items.count > 4 ? " 等 \(g.items.count) 样" : "")) }
            else if p.count == 1 { t.append("自己挑一样（\(p[0].items.count) 选 1）") }
            else { t.append("按职业挑一样（" + p.map { g in (g.cls ?? []).map(PackWords.job).joined(separator: "、") + " \(g.items.count) 选 1" }.joined(separator: "，") + "）") }
        }
        if let r = random, !r.isEmpty {
            let n = r.map(\.items.count).reduce(0, +)
            t.append(n <= 3 ? "随机给一样：" + r.flatMap(\.items).map(nm).joined(separator: "、") : "随机给一样（\(n) 样里）")
        }
        if let w = town, let a = w.pts.first, let b = w.pts.last { t.append("\(w.town ?? "城镇")贡献 " + (a == b ? "\(a)" : "\(a)~\(b)")) }
        return t.joined(separator: " · ")
    }
}
