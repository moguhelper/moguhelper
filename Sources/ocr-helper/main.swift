// 文字识别小助手（由聊天翻译程序启动的子进程）
// 从标准输入读取：4 字节长度（大端）+ PNG 图片数据；向标准输出写一行 JSON（识别出的文字行）。
// 只处理传进来的图片，不接触游戏，不写文件。
import Foundation
import ImageIO
import OCRCore
import PaddleOCR

setvbuf(stdout, nil, _IOLBF, 0)
let t0 = Date()
func log(_ s: String) { FileHandle.standardError.write(Data(String(format: "[helper %.2fs] %@\n", Date().timeIntervalSince(t0), s).utf8)) }
log("start qos=\(qos_class_self().rawValue)")
// 自定义词由主程序通过环境变量传进来（不在这里读词表，免得词表、解析代码一改子进程就跟着变）
let words = (ProcessInfo.processInfo.environment["CT_CUSTOM_WORDS"] ?? "").split(separator: "\n").map(String.init)
let ocr = ChatOCR(upscale: 1.5, customWords: words)
// 大图（物品说明框）：游戏的像素字体里数字容易认错，实测放大 2 倍最准
let ocrLarge = ChatOCR(upscale: 2.0, customWords: words)
let ocrLarge2 = ChatOCR(upscale: 1.5, customWords: words)
// 退路：精确识别报系统错误（e5rt 识别模型缓存坏了，以前只能重启电脑）时改用快速识别——另一套老识别，字认得糙一些。
// 报错一次就记下，之后 5 分钟内直接用快速的，过了再试一次精确的（2026-11-29，还没在坏掉的时候实测过）
let ocrFast = ChatOCR(upscale: 2.0, customWords: words, fast: true)
var fastUntil = Date.distantPast
// 开源识别 PP-OCRv5（2026-11-29 起默认用它；系统识别的模型缓存经常坏）。CT_OCR_ENGINE=vision 时只用系统识别（对比用）。
// 模型找法：CT_OCR_MODELS → app 里的 Contents/Resources/OCRModels → 开发时往上找 .vendor/ocr-models
func modelDir() -> URL? {
    let fm = FileManager.default
    if let e = ProcessInfo.processInfo.environment["CT_OCR_MODELS"] { return URL(fileURLWithPath: e) }
    let exe = URL(fileURLWithPath: CommandLine.arguments[0]).resolvingSymlinksInPath().deletingLastPathComponent()
    let app = exe.deletingLastPathComponent().appendingPathComponent("Resources/OCRModels")
    if fm.fileExists(atPath: app.appendingPathComponent("rec.onnx").path) { return app }
    var d = exe
    for _ in 0..<5 {
        let v = d.appendingPathComponent(".vendor/ocr-models")
        if fm.fileExists(atPath: v.appendingPathComponent("rec.onnx").path) { return v }
        d = d.deletingLastPathComponent()
    }
    return nil
}
var paddle: PaddleOCR?
var paddleWhy: String?
if ProcessInfo.processInfo.environment["CT_OCR_ENGINE"] == "vision" { paddleWhy = "CT_OCR_ENGINE=vision" }
else if let dir = modelDir() {
    do { paddle = try PaddleOCR(modelDir: dir, threads: 1); log("paddle loaded") }
    catch { paddleWhy = String(describing: error); log("paddle failed: \(error)") }
} else { paddleWhy = "找不到识别模型（OCRModels）" }
var firstReply = true
var dumpCount = 0
let input = FileHandle.standardInput

// 主程序没了（退出、被杀、重新打包）就跟着退出：卡在系统识别里时读不到输入结束，会一直留着变成孤儿
Thread.detachNewThread {
    while getppid() != 1 { sleep(2) }
    exit(0)
}

func readExactly(_ n: Int) -> Data? {
    var buf = Data()
    while buf.count < n {
        let chunk = input.readData(ofLength: n - buf.count)
        if chunk.isEmpty { return nil }
        buf.append(chunk)
    }
    return buf
}

while let head = readExactly(4) {
    let len = head.withUnsafeBytes { Int(UInt32(bigEndian: $0.loadUnaligned(as: UInt32.self))) }
    guard let png = readExactly(len) else { break }
    log("got image \(len) bytes")
    var lines: [OCRLine]? = []      // 识别出错时回 {"error": 系统报错原文}，主程序才分得清“没有字”和“没识别成”，也能记下系统到底报了什么
    var failure: String?
    var usedFast = false, fastWhy: String?
    var usedPaddle = false, paddleErr: String?
    let started = Date()
    autoreleasepool {
        if let src = CGImageSourceCreateWithData(png as CFData, nil),
           let img = CGImageSourceCreateImageAtIndex(src, 0, nil) {
            if let p = paddle {
                do { lines = try p.recognize(img); usedPaddle = true; return }
                catch { paddleErr = String(describing: error); log("paddle error: \(error)") }
            }
            do {
                if Date() < fastUntil { lines = try ocrFast.recognize(img); usedFast = true; log("fast mode") }
                else { lines = img.width >= 600 ? try ChatOCR.recognizeMerged(img, primary: ocrLarge, secondary: ocrLarge2) : try ocr.recognize(img) }
            } catch {
                let accurate = String(describing: error)
                do {
                    lines = try ocrFast.recognize(img)
                    fastUntil = Date(timeIntervalSinceNow: 300); usedFast = true; fastWhy = accurate
                    log("accurate failed, fast ok: " + accurate)
                } catch { lines = nil; failure = accurate + " | fast: " + String(describing: error) }
            }
        }
    }
    log("recognized \(lines?.count ?? -1) lines \(usedPaddle ? "paddle" : usedFast ? "fast" : "vision") \(Int(Date().timeIntervalSince(started) * 1000))ms\(failure.map { " error: " + $0 } ?? "")")
    // 用了快速识别：回 {"fast": [...], "why": 精确识别的报错}，主程序记日志、面板能提示
    struct Fast: Encodable { var fast: [OCRLine]; var why: String? }
    // 说明用的哪种识别：每个子进程第一张、开源识别出错改用系统识别的那张 → {"lines": [...], "engine": …, "why": …, "ms": …}
    struct Tagged: Encodable { var lines: [OCRLine]; var engine: String; var why: String?; var ms: Int }
    let ms = Int(Date().timeIntervalSince(started) * 1000)
    let tag: Tagged? = lines.flatMap { l in
        if usedPaddle { return firstReply ? Tagged(lines: l, engine: "PP-OCRv5", why: nil, ms: ms) : nil }
        if let e = paddleErr { return Tagged(lines: l, engine: "vision", why: "开源识别出错：" + e, ms: ms) }
        return firstReply ? Tagged(lines: l, engine: "vision", why: paddleWhy, ms: ms) : nil
    }
    if lines != nil { firstReply = false }
    let json = failure.flatMap { try? JSONEncoder().encode(["error": $0]) }
        ?? tag.flatMap { try? JSONEncoder().encode($0) }
        ?? (usedFast ? lines.flatMap { try? JSONEncoder().encode(Fast(fast: $0, why: fastWhy)) } : nil)
        ?? (try? JSONEncoder().encode(lines)) ?? Data("[]".utf8)
    // 调试：设置了 CT_DEBUG_DUMP 才把收到的图和识别结果存到 <目录>/ocr/（换识别引擎做对比用，最多 600 张；正常使用不写任何文件）
    if let dir = ProcessInfo.processInfo.environment["CT_DEBUG_DUMP"], dumpCount < 600 {
        let d = URL(fileURLWithPath: dir).appendingPathComponent("ocr")
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        let name = String(format: "%d-%03d", getpid(), dumpCount); dumpCount += 1
        try? png.write(to: d.appendingPathComponent(name + ".png"))
        try? json.write(to: d.appendingPathComponent(name + ".json"))
    }
    FileHandle.standardOutput.write(json)
    FileHandle.standardOutput.write(Data("\n".utf8))
}
