// 文字比较用的小工具（任务名、对话、怪名对号）：只留字母数字、切词、四字片段。
import Foundation

public enum QuestDB {
    static func letters(_ s: String) -> String {
        String(s.lowercased().unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) }.map(Character.init))
    }
    static func gramList(_ s: String) -> [String] {
        let c = Array(letters(s))
        guard c.count >= 4 else { return [] }
        return (0...(c.count - 4)).map { String(c[$0..<$0 + 4]) }
    }
    static func grams(_ s: String) -> Set<String> { Set(gramList(s)) }
    /// 小写、只留字母数字，按空白切词
    static func words(_ s: String) -> [String] {
        let lowered = s.lowercased().replacingOccurrences(of: "’", with: "'")
            .replacingOccurrences(of: "'s\\b", with: "", options: .regularExpression)
        return lowered.components(separatedBy: CharacterSet.alphanumerics.inverted).filter { !$0.isEmpty }
    }
    static func norm(_ s: String) -> String { words(s).joined(separator: " ") }
}
