// 开源文字识别：PP-OCRv5（PaddleOCR，Apache 2.0）检测 + 英文识别模型，用 ONNX Runtime（MIT）在 CPU 上跑。
// 换掉苹果系统识别（2026-11-29 用户定）：系统识别的模型缓存经常坏（e5rt 报错），坏了只能重启电脑。
// 只处理传进来的图片（内存中），不接触游戏进程，不写文件。
// 流程：DB 检测出文字块（游戏字都是横的，只取水平矩形）→ 每块缩到 48 高交给识别模型 → CTC 取最可能的字。
import Foundation
import CoreGraphics
import COrt
import OCRCore

public final class PaddleOCR: @unchecked Sendable {
    public struct LoadError: Error, CustomStringConvertible { public var description: String }
    private let det: OpaquePointer
    private let rec: OpaquePointer
    private let chars: [String]
    /// 检测时整张图最长边缩到多少（游戏截图是 2 倍像素，字够大；480 就开始丢字）
    public var limit = 640   // 实测 640 和 960 一样准（字错 5.7% vs 5.9%），宽图快一倍
    /// 识别时文字块左右各多留几分之一个字高（检测框贴得太紧会丢最后一个字母：Site I → Site）
    public var pad = 0.3

    /// dir 里要有 det.onnx、rec.onnx
    public init(modelDir: URL, threads: Int = 2) throws {
        func load(_ n: String) throws -> OpaquePointer {
            var err = [CChar](repeating: 0, count: 512)
            guard let m = ort_shim_load(modelDir.appendingPathComponent(n).path, Int32(threads), &err, err.count) else {
                throw LoadError(description: "\(n): " + String(cString: err))
            }
            return m
        }
        det = try load("det.onnx")
        rec = try load("rec.onnx")
        guard let raw = ort_shim_meta(rec, "character") else { throw LoadError(description: "rec.onnx 里没有字表") }
        var cs = String(cString: raw).components(separatedBy: "\n")
        free(raw)
        while cs.last == "" { cs.removeLast() }
        chars = cs
    }
    deinit { ort_shim_free(det); ort_shim_free(rec) }

    public struct RunError: Error, CustomStringConvertible { public var description: String }

    private func run(_ m: OpaquePointer, _ input: [Float], _ shape: [Int64]) throws -> (data: [Float], shape: [Int64]) {
        var out: UnsafeMutablePointer<Float>?
        var oshape = [Int64](repeating: 0, count: 4)
        var odim = 0
        var err = [CChar](repeating: 0, count: 512)
        let rc = input.withUnsafeBufferPointer { ip in
            shape.withUnsafeBufferPointer { sp in
                ort_shim_run(m, ip.baseAddress, sp.baseAddress, shape.count, &out, &oshape, &odim, &err, err.count)
            }
        }
        guard rc == 0, let p = out else { throw RunError(description: String(cString: err)) }
        defer { free(p) }
        let s = Array(oshape.prefix(odim))
        let n = s.reduce(1) { $0 * Int($1) }
        return (Array(UnsafeBufferPointer(start: p, count: n)), s)
    }

    /// 把图（或其中一块）缩放成 w×h，返回 BGR 三个通道的 0~255 值（模型按 BGR 训练）
    static func pixels(_ img: CGImage, _ w: Int, _ h: Int) -> [UInt8]? {
        var buf = [UInt8](repeating: 0, count: w * h * 4)
        let ok = buf.withUnsafeMutableBytes { p -> Bool in
            guard let ctx = CGContext(data: p.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return false }
            ctx.interpolationQuality = .high
            ctx.draw(img, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        return ok ? buf : nil
    }

    struct Box { var x0, y0, x1, y1: Double }

    /// 找文字块（原图像素坐标）
    func detect(_ img: CGImage) throws -> [Box] {
        let w = img.width, h = img.height
        let r = min(1.0, Double(limit) / Double(max(w, h)))
        let nh = max(32, Int((Double(h) * r / 32).rounded()) * 32), nw = max(32, Int((Double(w) * r / 32).rounded()) * 32)
        guard let px = Self.pixels(img, nw, nh) else { return [] }
        let mean: [Float] = [0.485, 0.456, 0.406], std: [Float] = [0.229, 0.224, 0.225]
        var input = [Float](repeating: 0, count: 3 * nw * nh)
        let plane = nw * nh
        for i in 0..<plane {
            // 内存里是 RGBX；模型要 BGR
            let b = Float(px[i * 4 + 2]) / 255, g = Float(px[i * 4 + 1]) / 255, rr = Float(px[i * 4]) / 255
            input[i] = (b - mean[0]) / std[0]
            input[plane + i] = (g - mean[1]) / std[1]
            input[2 * plane + i] = (rr - mean[2]) / std[2]
        }
        let (prob, shape) = try run(det, input, [1, 3, Int64(nh), Int64(nw)])
        guard shape.count == 4 else { return [] }
        let ph = Int(shape[2]), pw = Int(shape[3])
        // 连通块（4 邻接），每块的外接矩形、面积、平均把握
        var label = [Int32](repeating: 0, count: ph * pw)
        var boxes: [Box] = []
        var stack: [Int] = []
        var next: Int32 = 0
        let sx = Double(w) / Double(pw), sy = Double(h) / Double(ph)
        for start in 0..<(ph * pw) where prob[start] > 0.3 && label[start] == 0 {
            next += 1
            label[start] = next; stack.append(start)
            var minX = pw, minY = ph, maxX = 0, maxY = 0, area = 0
            var sum: Float = 0
            while let i = stack.popLast() {
                let x = i % pw, y = i / pw
                area += 1; sum += prob[i]
                minX = min(minX, x); maxX = max(maxX, x); minY = min(minY, y); maxY = max(maxY, y)
                for j in [x > 0 ? i - 1 : -1, x < pw - 1 ? i + 1 : -1, y > 0 ? i - pw : -1, y < ph - 1 ? i + pw : -1] where j >= 0 && label[j] == 0 && prob[j] > 0.3 {
                    label[j] = next; stack.append(j)
                }
            }
            let bw = maxX - minX + 1, bh = maxY - minY + 1
            guard bh >= 3, area >= 8, sum / Float(area) >= 0.5 else { continue }
            // 往外扩（DB 的 unclip）：面积 × 1.6 ÷ 周长
            let off = Double(area) * 1.6 / Double(2 * (bw + bh))
            boxes.append(Box(x0: max(0, (Double(minX) - off) * sx), y0: max(0, (Double(minY) - off) * sy),
                             x1: min(Double(w), (Double(minX + bw) + off) * sx), y1: min(Double(h), (Double(minY + bh) + off) * sy)))
        }
        return Self.joinRows(boxes).sorted { (($0.y0 / 8).rounded(), $0.x0) < (($1.y0 / 8).rounded(), $1.x0) }
    }

    /// 同一行、隔得近的几块并成一块再认（检测常把一行切成几截：“Fartacus():” + “) : u figure out…”，
    /// 聊天解析只要贴左边的那截，后半截就丢了）。和系统识别一样：隔开 3 个字以上的才算两段（聊天字 + 背后名牌）
    static func joinRows(_ input: [Box]) -> [Box] {
        var boxes = input.sorted { $0.x0 < $1.x0 }
        var merged = true
        while merged {
            merged = false
            outer: for i in boxes.indices {
                for j in boxes.indices where j != i {
                    let a = boxes[i], b = boxes[j]
                    guard b.x0 >= a.x0 else { continue }
                    let ha = a.y1 - a.y0, hb = b.y1 - b.y0, h = max(ha, hb)
                    let overlap = min(a.y1, b.y1) - max(a.y0, b.y0)
                    // 上下大半重叠、高矮差不多、中间空得不多（字宽约半个字高，3 个字 ≈ 1.5 个字高）
                    guard overlap > 0.6 * min(ha, hb), min(ha, hb) > 0.6 * h, b.x0 - a.x1 < 1.5 * h else { continue }
                    boxes[i] = Box(x0: a.x0, y0: min(a.y0, b.y0), x1: max(a.x1, b.x1), y1: max(a.y1, b.y1))
                    boxes.remove(at: j)
                    merged = true
                    break outer
                }
            }
        }
        return boxes
    }

    /// 认一块：缩到 48 高，CTC 取每一步最可能的字，合并重复、去掉空白。返回文字和平均把握
    func read(_ crop: CGImage) throws -> (String, Double) {
        let h = 48, w = max(16, Int((48 * Double(crop.width) / Double(crop.height)).rounded(.up)))
        guard let px = Self.pixels(crop, w, h) else { return ("", 0) }
        let plane = w * h
        var input = [Float](repeating: 0, count: 3 * plane)
        for i in 0..<plane {
            input[i] = (Float(px[i * 4 + 2]) / 255 - 0.5) / 0.5
            input[plane + i] = (Float(px[i * 4 + 1]) / 255 - 0.5) / 0.5
            input[2 * plane + i] = (Float(px[i * 4]) / 255 - 0.5) / 0.5
        }
        let (y, shape) = try run(rec, input, [1, 3, Int64(h), Int64(w)])
        guard shape.count == 3 else { return ("", 0) }
        let steps = Int(shape[1]), k = Int(shape[2])
        // 下标 0 是空白；1…字表；字表外多出来的一个是空格
        var out = "", ps: [Float] = [], last = 0
        for t in 0..<steps {
            var bi = 0, bp: Float = -1
            for c in 0..<k { let v = y[t * k + c]; if v > bp { bp = v; bi = c } }
            if bi != 0 && bi != last {
                out += bi - 1 < chars.count ? chars[bi - 1] : " "
                ps.append(bp)
            }
            last = bi
        }
        return (out, ps.isEmpty ? 0 : Double(ps.reduce(0, +) / Float(ps.count)))
    }

    /// 识别整张图里的文字行（坐标 0~1、左上原点，和系统识别的 OCRLine 一样）
    public func recognize(_ img: CGImage) throws -> [OCRLine] {
        let w = Double(img.width), h = Double(img.height)
        var lines: [OCRLine] = []
        for b in try detect(img) {
            let x0 = Int(b.x0), y0 = Int(b.y0), x1 = Int(b.x1), y1 = Int(b.y1)
            guard x1 - x0 >= 4, y1 - y0 >= 4 else { continue }
            let pad = Int(Double(y1 - y0) * pad)
            let r = CGRect(x: max(0, x0 - pad), y: y0, width: min(Int(w), x1 + pad) - max(0, x0 - pad), height: y1 - y0)
            guard let crop = img.cropping(to: r) else { continue }
            let (t, c) = try read(crop)
            guard !t.trimmingCharacters(in: .whitespaces).isEmpty else { continue }
            lines.append(OCRLine(text: SlashFix.apply(t.trimmingCharacters(in: .whitespaces)), minX: Double(x0) / w, maxX: Double(x1) / w,
                                 minY: Double(y0) / h, maxY: Double(y1) / h, confidence: c))
        }
        return lines
    }
}
