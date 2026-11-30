// 聊天翻译记录：每条新消息的原文、译文、谁翻的（词表 / 固定句式 / 机器翻译），一天一个文件，只存在本机，不上传。
// 用来找“翻得不好的说法”补进词表（Glossary.json）：Mac、以后 Windows 都用得上（用户 2026-11-29 同意）。
// 文件：MoguHelper/聊天记录/2026-11-29.tsv，每行 时间<TAB>来源<TAB>原文<TAB>译文；只留 30 天。
import Foundation

enum ChatLog {
    private static let dir = dataDir.appendingPathComponent("聊天记录")
    private static let queue = DispatchQueue(label: "chatlog", qos: .utility)
    nonisolated(unsafe) private static var seen: Set<String> = []
    nonisolated(unsafe) private static var cleaned = false
    private static let day: DateFormatter = { let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd"; return f }()
    private static let time: DateFormatter = { let f = DateFormatter(); f.dateFormat = "HH:mm:ss"; return f }()

    /// 记一条（同一句这次运行只记一次）
    static func add(raw: String, chinese: String, source: String) {
        let now = Date()
        queue.async {
            guard seen.insert(raw).inserted else { return }
            if seen.count > 5000 { seen.removeAll() }
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            if !cleaned { cleaned = true; cleanOld() }
            let f = dir.appendingPathComponent(day.string(from: now) + ".tsv")
            func clean(_ s: String) -> String { s.replacingOccurrences(of: "\t", with: " ").replacingOccurrences(of: "\n", with: " ") }
            let line = [time.string(from: now), source, clean(raw), clean(chinese)].joined(separator: "\t") + "\n"
            guard let d = line.data(using: .utf8) else { return }
            if let h = try? FileHandle(forWritingTo: f) { h.seekToEndOfFile(); h.write(d); try? h.close() }
            else { try? d.write(to: f) }
        }
    }

    /// 30 天以前的删掉
    private static func cleanOld() {
        let limit = Date().addingTimeInterval(-30 * 86400)
        for f in (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? [] where f.pathExtension == "tsv" {
            if let d = day.date(from: f.deletingPathExtension().lastPathComponent), d < limit { try? FileManager.default.removeItem(at: f) }
        }
    }
}
