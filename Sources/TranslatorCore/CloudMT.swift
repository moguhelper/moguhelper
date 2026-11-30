// 精准翻译：用户自己填 DeepSeek 的 API 密钥、自己打开（默认关，用户 2026-11-30 定）。
// 打开后机器翻译这一步改用 DeepSeek（聊天文字会发到 DeepSeek，不发截图）；词表、固定句式照样先用，只有剩下的句子发出去。
// 失败、超时、占位符丢了都退回本机翻译。密钥由 app 存在钥匙串里，这里只在内存里拿着用，不写日志。
import Foundation

public enum CloudMT {
    nonisolated(unsafe) public static var enabled = false
    nonisolated(unsafe) public static var key: String?
    /// 打开了而且有密钥
    public static var on: Bool { enabled && !(key ?? "").isEmpty }
    /// 最近一次的结果（给界面、日志看）：成功的毫秒数或失败原因
    nonisolated(unsafe) public static var lastNote: String?
    nonisolated(unsafe) public static var log: ((String) -> Void)?
    nonisolated(unsafe) private static var fails = 0, pauseUntil = Date.distantPast

    static let system = """
    You translate MapleStory (an online game) chat from English into natural, casual Simplified Chinese as a Chinese player would say it.
    Rules: output ONLY the translation on one line, no explanation, no quotes. Keep tokens like ZQXA or ZQXB exactly unchanged (they stand for game terms). \
    Keep player names, numbers, prices and item names in brackets unchanged. Understand gamer slang, abbreviations and typos (e.g. sry=sorry, frend=friend, \
    r u=are you, jpt=can I join your party, ks=kill steal, cc=change channel, pm=private message, ea=each, S>=selling, B>=buying).
    """

    /// 翻一句。key 为空或连着失败暂停时返回 nil（调用方退回本机翻译）
    public static func translate(_ en: String, key k: String? = nil, timeout: TimeInterval = 4) async -> String? {
        guard let key = k ?? key, !key.isEmpty else { return nil }
        if k == nil, Date() < pauseUntil { return nil }
        let body: [String: Any] = ["model": "deepseek-chat", "temperature": 0.3, "max_tokens": 200, "stream": false,
                                   "messages": [["role": "system", "content": system], ["role": "user", "content": en]]]
        guard let url = URL(string: "https://api.deepseek.com/chat/completions"), let data = try? JSONSerialization.data(withJSONObject: body) else { return nil }
        var req = URLRequest(url: url, timeoutInterval: timeout); req.httpMethod = "POST"; req.httpBody = data
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("Bearer " + key, forHTTPHeaderField: "Authorization")
        let t0 = Date()
        func fail(_ why: String) -> String? {
            lastNote = why; fails += 1
            // 连着失败 3 次（没网、密钥错、余额不足）：5 分钟内不再试，直接本机翻译
            if fails >= 3 { pauseUntil = Date().addingTimeInterval(300); log?("mt: 精准翻译连着失败 3 次（\(why)），5 分钟内先用本机翻译") }
            else { log?("mt: 精准翻译失败（\(why)），这句改用本机翻译") }
            return nil
        }
        guard let (d, r) = try? await URLSession.shared.data(for: req) else { return fail("网络不通或超时") }
        let code = (r as? HTTPURLResponse)?.statusCode ?? 0
        guard code == 200 else {
            let why = code == 401 ? "密钥不对" : code == 402 ? "余额不足" : code == 429 ? "请求太频繁" : "服务出错 \(code)"
            return fail(why)
        }
        guard let j = try? JSONSerialization.jsonObject(with: d) as? [String: Any], let c = (j["choices"] as? [[String: Any]])?.first,
              let m = c["message"] as? [String: Any], var out = m["content"] as? String else { return fail("返回看不懂") }
        out = out.trimmingCharacters(in: .whitespacesAndNewlines)
        if let nl = out.firstIndex(of: "\n") { out = String(out[..<nl]) }
        // 词表的占位符必须原样留着
        let rx = try? NSRegularExpression(pattern: "ZQX[A-Z]+")
        let need = Set((rx?.matches(in: en, range: NSRange(en.startIndex..., in: en)) ?? []).compactMap { Range($0.range, in: en).map { String(en[$0]) } })
        guard !out.isEmpty, need.allSatisfy(out.contains) else { return fail("译文不完整") }
        fails = 0
        lastNote = "\(Int(Date().timeIntervalSince(t0) * 1000)) ms"
        return out
    }
}
