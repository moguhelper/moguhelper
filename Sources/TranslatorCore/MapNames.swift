// 地图中文名：QuestNames.json 的 "map"（我们自己定的词根译名，和 Glossary 里的地名一致）。
// 整名 = 词根 + 编号（I、II、3）+ 尖括号里的标记（<Camp>、<Area 2>、<Level 1>）。
// 游戏里小地图写的是英文，面板上的“现在在 / 目的地”中英一起写，方便对照。
import Foundation

public enum MapNames {
    static func key(_ s: String) -> String { String(s.lowercased().filter { $0.isLetter || $0.isNumber }) }
    private static let file: [String: Any] = {
        guard let u = Bundle.main.url(forResource: "QuestNames", withExtension: "json") ?? Bundle.module.url(forResource: "QuestNames", withExtension: "json"),
              let d = try? Data(contentsOf: u), let j = try? JSONSerialization.jsonObject(with: d) as? [String: Any] else { return [:] }
        return j
    }()
    static let table: [String: String] = {
        var out: [String: String] = [:]
        for (k, v) in file["map"] as? [String: String] ?? [:] { out[key(k)] = v }
        return out
    }()
    static let tags: [String: String] = file["mapTags"] as? [String: String] ?? [:]
    /// 词根的英文写法（聊天里认整名用）
    public static var bases: [String] { Array((file["map"] as? [String: String] ?? [:]).keys) }

    /// 尖括号里的标记：表里有的直接用；“Area 2” → 2 区，“Easy Level 1” → 简单 第 1 关，“Step 3” → 第 3 步，纯数字原样
    static func tag(_ t: String) -> String {
        if let z = tags[t] { return z }
        let s = t.trimmingCharacters(in: .whitespaces)
        if let m = s.range(of: #"^Area (\d+)$"#, options: .regularExpression) { return String(s[m]).replacingOccurrences(of: "Area ", with: "") + " 区" }
        if let r = s.range(of: #"(\d+)$"#, options: .regularExpression) {
            let n = String(s[r]), head = s[..<r.lowerBound].trimmingCharacters(in: .whitespaces)
            switch head {
            case "Level": return "第 \(n) 关"
            case "Easy Level": return "简单 第 \(n) 关"
            case "Normal Level": return "普通 第 \(n) 关"
            case "Step": return "第 \(n) 步"
            case "": return n
            default: break
            }
        }
        return t
    }

    /// 中文名；词根没有译名返回 nil
    public static func zh(_ en: String) -> String? {
        var s = en.trimmingCharacters(in: .whitespaces), mark: String?, num: String?
        if let r = s.range(of: #"\s*<([^>]*)>\s*$"#, options: .regularExpression) {
            mark = String(s[r]).trimmingCharacters(in: CharacterSet(charactersIn: " <>")); s = String(s[..<r.lowerBound])
        }
        if let r = s.range(of: #"\s+([IVX]+|\d+)$"#, options: .regularExpression), table[key(s)] == nil {
            num = s[r].trimmingCharacters(in: .whitespaces); s = String(s[..<r.lowerBound])
        }
        guard let base = table[key(s)] else { return nil }
        return base + (num.map { " " + $0 } ?? "") + (mark.map { "<" + tag($0) + ">" } ?? "")
    }
    /// 面板用：中文（英文）；没有中文就英文
    public static func show(_ en: String) -> String { zh(en).map { "\($0)（\(en)）" } ?? en }
    /// 只要中文，没有就英文
    public static func short(_ en: String) -> String { zh(en) ?? en }
}
