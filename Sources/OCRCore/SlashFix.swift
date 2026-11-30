import Foundation

/// 开源识别（PP-OCRv5）读游戏像素字的固定毛病：数量里的斜杠认成 s 或 “(”（“106s 20”“106 ( 20”），
/// 前面多出图标、边框认成的点和引号（“..106 / 20 Slate”）。只改两个数字中间的，“+20 (18 +2)”这种有右括号的不动
public enum SlashFix {
    public static func apply(_ s: String) -> String {
        var t = s
        t = t.replacingOccurrences(of: "(?<=[0-9]) ?s ?(?=[0-9])", with: " / ", options: .regularExpression)
        t = t.replacingOccurrences(of: "(?<=[0-9]) ?\\( ?(?=[0-9]+(?![0-9]*[^()]*\\)))", with: " / ", options: .regularExpression)
        // 0 认成字母 O：“O ( 100”“Os100” → “0 / 100”
        t = t.replacingOccurrences(of: "\\b[Oo] ?[s(/] ?(?=[0-9])", with: "0 / ", options: .regularExpression)
        t = t.replacingOccurrences(of: "^[.'`,\"]+(?=[0-9])", with: "", options: .regularExpression)
        return t
    }
}
