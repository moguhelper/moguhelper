// 怪物全量（知识包 Monsters.json，OSMS Data Explorer 整理的客户端数据，CC BY 4.0）：名字、等级、血、经验、刷得最多的图。
// 用来：认怪名（名牌、任务目标）、分清任务目标是怪还是东西、显示等级、搜怪名。
import Foundation

public enum MobIndex {
    public struct Mob: Decodable, Sendable, Equatable {
        public var en: String, lv: Int, hp: Int, exp: Int
        public var boss: Bool?, aggro: Bool?, undead: Bool?
        /// 刷得最多的几张图（多的在前）
        public var maps: [String]?
        /// 属性：怕（伤害加倍）、抗（减半）、免疫；Fire/Ice/Lightning/Poison/Holy
        public var weak: [String]?, strong: [String]?, immune: [String]?
        /// 会给自己加状态（加攻、加防……）、会让人中异常状态、有魔法攻击、攻击带异常状态
        public var buff: Bool?, debuff: Bool?, magic: Bool?, status: Bool?
        /// 命中、回避、物理防御、每次回多少血
        public var acc: Int?, eva: Int?, pdd: Int?, regen: Int?
        /// 不会动不会打、打不动
        public var passive: Bool?, invincible: Bool?
        /// 死了分裂成什么（King Slime → 11 只 Slime）
        public struct Split: Decodable, Sendable, Equatable { public var n: String, c: Int }
        public var splits: [Split]?
    }
    private struct File: Decodable { var mobs: [Mob] }
    public static let all: [Mob] = {
        let u = ProcessInfo.processInfo.environment["CT_MONSTERS"].map { URL(fileURLWithPath: $0) } ?? Bundle.main.url(forResource: "Monsters", withExtension: "json")
        return u.flatMap { try? Data(contentsOf: $0) }.flatMap { try? JSONDecoder().decode(File.self, from: $0) }?.mobs ?? []
    }()
    private static func key(_ s: String) -> String { String(s.lowercased().filter { $0.isLetter || $0.isNumber }) }
    private static let byKey: [String: Mob] = { var m: [String: Mob] = [:]; for x in all { m[key(x.en)] = m[key(x.en)] ?? x }; return m }()
    public static var names: [String] { all.map(\.en) }
    /// 怪的中文名：QuestNames.json 的 "mob"（我们定好的译名，任务窗口翻译也用它）
    private static let zhTable: [String: String] = {
        guard let u = Bundle.main.url(forResource: "QuestNames", withExtension: "json") ?? Bundle.module.url(forResource: "QuestNames", withExtension: "json"),
              let d = try? Data(contentsOf: u), let j = try? JSONSerialization.jsonObject(with: d) as? [String: Any], let m = j["mob"] as? [String: String] else { return [:] }
        var out: [String: String] = [:]
        for (k, v) in m { out[key(k)] = v }
        return out
    }()
    public static func zh(_ name: String) -> String? { zhTable[key(name)] }

    /// 这个名字是不是怪（大小写、标点不管）
    public static func info(_ name: String) -> Mob? { byKey[key(name)] }
    public static func isMob(_ name: String) -> Bool { info(name) != nil }

    private static let snapper = NameSnap(names, rule: .mobs)
    /// 认错一两个字母的怪名 → 正确写法（规则见 NameSnap.Rule.mobs）
    public static func fix(_ s: String) -> String? { snapper.fix(s) }
    /// 只容 1 个字母、而且不是拼对的普通单词（NPC 对话里整段像怪名的：Stume → Stump）
    static let strict = NameSnap(names, rule: .one)

    /// 搜怪名：名字里有这几个字（不分大小写、不管空格）、或者认错一两个字母。等级低的在前
    public static func search(_ q: String, limit: Int = 8) -> [Mob] {
        let k = key(q)
        guard k.count >= 2 else { return [] }
        var hit = all.filter { key($0.en).contains(k) }
        if hit.isEmpty, let f = fix(q), let m = info(f) { hit = [m] }
        return Array(hit.sorted { ($0.lv, $0.en) < ($1.lv, $1.en) }.prefix(limit))
    }

    /// 一句话介绍：Lv 14 · 血 233 · 经验 26/只 · BOSS · 会主动打人
    public static func label(_ m: Mob) -> String {
        var t = ["\(m.lv) 级", "血 \(m.hp)", "经验 \(m.exp)/只"]
        if m.boss == true { t.append("BOSS") }
        if m.aggro == true { t.append("会主动打人") }
        if m.undead == true { t.append("不死系") }
        if let s = traits(m) { t.append(s) }
        return t.joined(separator: " · ")
    }
    /// 打法相关的：“怕火 · 抗雷 · 会魔法攻击 · 会回血 · 死了变成 11 只 Slime”。没有就 nil
    public static func traits(_ m: Mob) -> String? {
        var t: [String] = []
        if let w = m.weak, !w.isEmpty { t.append("怕" + w.map(PackWords.element).joined(separator: "、")) }
        if let w = m.strong, !w.isEmpty { t.append("抗" + w.map(PackWords.element).joined(separator: "、")) }
        if let w = m.immune, !w.isEmpty { t.append("不吃" + w.map(PackWords.element).joined(separator: "、")) }
        if m.magic == true { t.append("会魔法攻击") }
        if m.status == true || m.debuff == true { t.append("会让人中异常状态") }
        if m.buff == true { t.append("会给自己加状态") }
        if let r = m.regen, r > 0 { t.append("会回血") }
        if m.invincible == true { t.append("打不动") }
        if m.passive == true { t.append("不会打人") }
        if let s = m.splits, !s.isEmpty { t.append("死了变成 " + s.map { "\($0.c) 只 \($0.n)" }.joined(separator: "、")) }
        return t.isEmpty ? nil : t.joined(separator: " · ")
    }
}
