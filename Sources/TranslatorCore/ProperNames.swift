// 聊天里的专有名词：物品、怪、NPC、地图的全量名单（OSMS 数据包），两个词以上的整名认出来，
// 翻译前换成占位符，翻译后换回我们定的中文名（有的话）或原样英文——别让系统翻译把 “Blue Mushroom Cap” 拆开乱翻。
// 单个词的名字（Leaf、Egg、Meat）和日常英语分不开，不认。地图名后面的编号（Ant Tunnel IV）一起认。
import Foundation

public enum ProperNames {
    /// 小写整名 → 原写法
    static let table: [String: String] = {
        var out: [String: String] = [:]
        func add(_ s: String?) {
            guard let s = s?.trimmingCharacters(in: .whitespaces), s.split(separator: " ").count >= 2, s.count <= 40 else { return }
            let k = key(s)
            if out[k] == nil { out[k] = s }
        }
        ItemNames.all.forEach(add)
        MobIndex.all.forEach { add($0.en); $0.maps?.forEach(add) }
        for c in QuestCards.cards { add(c.start?.npc); add(c.end?.npc); add(c.start?.place); add(c.end?.place) }
        MapNames.bases.forEach(add)
        return out
    }()
    static func key(_ s: String) -> String { s.lowercased().split(whereSeparator: { !$0.isLetter && !$0.isNumber && $0 != "'" }).joined(separator: " ") }
    public static var count: Int { table.count }
    /// 中文名：物品、怪有我们自己定的就用，没有返回 nil（保留英文）
    public static func zh(_ en: String) -> String? { ItemNames.zh(en) ?? MobIndex.zh(en) ?? MapNames.zh(en) }

    /// 句子里的整名（最长的优先，不重叠）：(原文里的范围, 名单上的写法)
    public static func find(in s: String) -> [(Range<String.Index>, String)] {
        guard let re = try? NSRegularExpression(pattern: "[A-Za-z0-9'][A-Za-z0-9']*") else { return [] }
        let words = re.matches(in: s, range: NSRange(s.startIndex..., in: s)).compactMap { Range($0.range, in: s) }
        var out: [(Range<String.Index>, String)] = [], i = 0
        while i < words.count {
            var hit = false
            for n in stride(from: min(6, words.count - i), through: 2, by: -1) {
                let k = key(words[i..<(i + n)].map { String(s[$0]) }.joined(separator: " "))
                if let name = table[k] {
                    // 地图名后面跟着编号（Ant Tunnel IV、West Rocky Mountain 2）：一起算进去
                    var end = i + n - 1, full = name
                    if end + 1 < words.count, MapNames.zh(name) != nil, s[words[end + 1]].range(of: #"^([IVX]+|\d)$"#, options: .regularExpression) != nil {
                        end += 1; full = name + " " + s[words[end]]
                    }
                    out.append((words[i].lowerBound..<words[end].upperBound, full)); i = end + 1; hit = true; break
                }
            }
            if !hit { i += 1 }
        }
        return out
    }
}
