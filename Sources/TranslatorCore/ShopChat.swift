// 个人商店里的聊天框（右边的白框）：找位置、整理识别出的行。只处理截图像素，不接触游戏。
import Foundation
import CoreGraphics

public enum ShopChatDetector {
    /// 在低分辨率整窗截图里找商店聊天框的白色区域（像素，左上原点）。
    /// 特征（实测，单位点）：白色内区约 258×212，上、左是两点宽的浅蓝灰边（约 (177,203,224)、(141,168,188)），
    /// 往下约 20 点是黑边白底的输入框（左边对齐，约 216 点宽）。
    public static func find(in img: CGImage, scale s: CGFloat) -> CGRect? {
        guard let (buf, w, h) = TooltipDetector.rgba(img) else { return nil }
        @inline(__always) func px(_ x: Int, _ y: Int) -> (Int, Int, Int) {
            let i = (y * w + x) * 4
            return (Int(buf[i]), Int(buf[i + 1]), Int(buf[i + 2]))
        }
        @inline(__always) func white(_ x: Int, _ y: Int) -> Bool { let p = px(x, y); return p.0 >= 250 && p.1 >= 250 && p.2 >= 250 }
        @inline(__always) func border(_ x: Int, _ y: Int) -> Bool {
            let p = px(x, y)
            return p.0 >= 115 && p.0 <= 215 && p.2 - p.0 >= 18 && p.1 - p.0 >= 8 && p.2 - p.1 >= 4
        }
        @inline(__always) func dark(_ x: Int, _ y: Int) -> Bool { let p = px(x, y); return p.0 + p.1 + p.2 < 330 }
        let pt = { (v: CGFloat) in Int((v * s).rounded()) }
        let minW = pt(240), maxW = pt(275)
        for y in 1..<max(2, h - pt(150)) {
            var x = 1
            while x < w - minW {
                guard border(x, y), white(x, y + pt(3)) else { x += 1; continue }
                var n = 0
                while x + n < w, border(x + n, y), white(x + n, y + pt(3)) { n += 1 }
                defer { x += max(n, 1) }
                guard n >= minW, n <= maxW else { continue }
                // 最上面一行字约 10 点以下，左边留白约 5 点：沿留白往下量到底
                let cx = x + pt(3)
                let top = y + pt(3)
                var bottom = top, gap = 0
                var yy = top
                while yy < h, gap <= pt(40) {       // 鼠标可能压住一小段
                    if white(cx, yy) { bottom = yy; gap = 0 } else { gap += 1 }
                    if border(cx, yy), border(cx + pt(40), yy), border(x + n - pt(6), yy) { break }
                    yy += 1
                }
                guard bottom - top >= pt(190), bottom - top <= pt(235) else { continue }
                // 下面的输入框：黑色上边线
                let hasInput = ((bottom + pt(6))...(bottom + pt(34))).contains { r in
                    guard r < h else { return false }
                    var k = 0
                    for c in stride(from: x + pt(6), to: x + pt(200), by: 2) where dark(c, r) { k += 2 }
                    return k >= pt(170)
                }
                guard hasInput else { continue }
                return CGRect(x: x, y: top - pt(1), width: n, height: bottom - top + pt(2))
            }
        }
        return nil
    }





    /// 聊天框（点）→ 商店窗口盖住的范围：主窗口、下面的手续费提示
    public static func window(_ r: CGRect) -> [CGRect] {
        [CGRect(x: r.minX - 237, y: r.minY - 157, width: 523, height: r.height + 193),
         CGRect(x: r.minX - 237, y: r.maxY + 34, width: 230, height: 62)]
    }

    /// 物品说明框弹在聊天框上：框里有不少说明框的深蓝色（这时不能盖中文，会挡住说明框）
    public static func coveredByTooltip(_ img: CGImage, _ r: CGRect) -> Bool {
        guard let (buf, w, h) = TooltipDetector.rgba(img) else { return false }
        var n = 0, t = 0
        for y in stride(from: max(0, Int(r.minY)), to: min(h, Int(r.maxY)), by: 3) {
            for x in stride(from: max(0, Int(r.minX)), to: min(w, Int(r.maxX)), by: 3) {
                let i = (y * w + x) * 4
                t += 1
                if TooltipDetector.isTooltipTint(Int(buf[i]), Int(buf[i + 1]), Int(buf[i + 2])) { n += 1 }
            }
        }
        return t > 0 && n * 100 > t * 4
    }
}
