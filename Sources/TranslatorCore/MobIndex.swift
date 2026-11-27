// 怪物全量（知识包 Monsters.json，OSMS Data Explorer 整理的客户端数据，CC BY 4.0）：名字、等级、血、经验、刷得最多的图。
// 用来：认怪名（名牌、任务目标）、分清任务目标是怪还是东西、显示等级、搜怪名。
import Foundation

public enum MobIndex {
    public struct Mob: Decodable, Sendable, Equatable {
        public var en: String, lv: Int, hp: Int, exp: Int
        public var boss: Bool?, aggro: Bool?, undead: Bool?
        /// 刷得最多的几张图（多的在前）
        public var maps: [String]?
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

    /// 认错一两个字母的怪名 → 正确写法（长名字容 2 个，短的 1 个，4 个字母以下不改；两个一样像不猜）
    public static func fix(_ s: String) -> String? {
        let k = Array(key(s))
        if let m = byKey[String(k)] { return m.en }
        let lim = k.count >= 10 ? 2 : k.count >= 5 ? 1 : 0
        guard lim > 0 else { return nil }
        var best: [String] = [], bd = Int.max
        for m in all {
            let b = Array(key(m.en))
            guard abs(b.count - k.count) <= lim else { continue }
            let d = Fuzzy.distance(k, b, limit: lim)
            guard d <= lim else { continue }
            if d < bd { bd = d; best = [m.en] } else if d == bd { best.append(m.en) }
        }
        return Set(best).count == 1 ? best[0] : nil
    }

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
        return t.joined(separator: " · ")
    }
}
