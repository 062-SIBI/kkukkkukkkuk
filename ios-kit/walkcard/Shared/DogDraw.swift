// 강아지 그림: index.html의 kcSvg를 그대로 옮긴 것(움직임 없이 자세 하나만).
// 먼저 테두리 색으로 한 번(조금 굵게), 그 위에 털 색으로 한 번 그려 바깥 테두리만 남긴다.
// UIKit을 쓰지 않는다(맥에서도 그림 확인용으로 빌드한다. ios-kit/dogcheck).
import SwiftUI
import CoreGraphics

// 자세: kcPose와 같다
enum DogPose: String, CaseIterable {
    case stand, sniff, walk, sit, lie

    // ring은 꾹게이지(0~1). 0보다 작으면 아직 준비 전이라 서 있다
    static func pose(ring: Double) -> DogPose {
        guard ring >= 0 else { return .stand }
        let s = ring * 100
        if s >= 100 { return .lie }
        if s >= 85 { return .sit }
        if s >= 60 { return .walk }
        if s >= 30 { return .sniff }
        return .stand
    }
}

extension DogLook {
    // KC_DEF
    static let standard = DogLook(coat: "white", snout: 50, leg: 50, ear: "up", tail: "up", fur: "mid", waist: 0)

    // kcLook과 같다: 표에 없는 이름과 0~100 밖의 길이는 기본값으로
    var sanitized: DogLook {
        let d = DogLook.standard
        func n(_ v: Int, _ z: Int) -> Int { (0...100).contains(v) ? v : z }
        return DogLook(coat: DogPaint.coats[coat] != nil ? coat : d.coat,
                       snout: n(snout, d.snout), leg: n(leg, d.leg),
                       ear: DogShapes.ears[ear] != nil ? ear : d.ear,
                       tail: DogShapes.tails[tail] != nil ? tail : d.tail,
                       fur: (fur == "thin" || fur == "full") ? fur : "mid",
                       waist: waist == 1 ? 1 : 0)
    }
}

// 색: KC_COAT, kcHex, kcMix, kcLum
enum DogPaint {
    static let coats: [String: String] = [
        "black": "#1B1712", "brown": "#5B3A29", "chestnut": "#96603B", "ocher": "#D09A55",
        "cream": "#EBDDBF", "white": "#FBF8F1", "gray": "#8C8881",
    ]

    static func rgb(_ h: String) -> [Int] {
        let s = Array(h)
        guard s.count >= 7 else { return [0, 0, 0] }
        return [1, 3, 5].map { Int(String(s[$0...$0 + 1]), radix: 16) ?? 0 }
    }

    static func mix(_ a: String, _ b: String, _ t: Double) -> String {
        let x = rgb(a), y = rgb(b)
        return "#" + (0..<3).map { i -> String in
            let v = Int((Double(x[i]) + Double(y[i] - x[i]) * t + 0.5).rounded(.down))
            return String(format: "%02x", max(0, min(255, v)))
        }.joined()
    }

    static func lum(_ h: String) -> Double {
        let c = rgb(h)
        return (0.2126 * Double(c[0]) + 0.7152 * Double(c[1]) + 0.0722 * Double(c[2])) / 255
    }

    static func color(_ h: String, _ o: Double = 1) -> Color {
        let c = rgb(h)
        return Color(.sRGB, red: Double(c[0]) / 255, green: Double(c[1]) / 255, blue: Double(c[2]) / 255, opacity: o)
    }
}

// 귀와 꼬리 모양: KC_EAR, KC_TAIL
enum DogShapes {
    enum Op { case m, l, c, z }
    struct Ear { var sway: (Double, Double)? = nil; var soft: Double? = nil; var p: [(Op, [Double])] }
    struct EarSet { var b: [Ear] = []; var f: [Ear] = [] }
    struct Spiral { let c: (Double, Double); let r0: Double; let r1: Double; let a0: Double; let a1: Double }
    struct Tail { var b: [(Double, Double)]? = nil; var s: Spiral? = nil; let w: [String: [Double]] }

    static let ears: [String: EarSet] = [
        "up": EarSet(b: [
            Ear(p: [(.m, [-0.30, -0.95]), (.l, [-0.02, -1.50]), (.l, [0.22, -0.97]), (.z, [])]),
            Ear(p: [(.m, [-0.80, -0.60]), (.l, [-0.52, -1.68]), (.l, [-0.12, -0.99]), (.z, [])]),
        ]),
        "semi": EarSet(b: [
            Ear(p: [(.m, [-0.32, -0.52]), (.l, [-0.068, -1.348]), (.l, [0.364, -1.024]), (.l, [0.076, -1.114]), (.l, [0.274, -0.866]), (.z, [])]),
            Ear(p: [(.m, [-0.80, -0.60]), (.l, [-0.52, -1.52]), (.l, [-0.04, -1.16]), (.l, [-0.36, -1.26]), (.l, [-0.14, -0.985]), (.z, [])]),
        ]),
        "flop": EarSet(f: [
            Ear(sway: (-0.30, -0.95), soft: 0, p: [
                (.m, [-0.12, -0.98]),
                (.c, [-0.52, -1.20, -1.30, -1.16, -1.60, -0.74]),
                (.c, [-1.82, -0.40, -1.86, -0.02, -1.66, 0.04]),
                (.c, [-1.42, 0.10, -1.28, -0.20, -1.20, -0.48]),
                (.c, [-1.12, -0.72, -0.90, -0.82, -0.62, -0.76]),
                (.z, []),
            ]),
        ]),
    ]

    static let tails: [String: Tail] = [
        "up": Tail(b: [(0, 0), (-6, -10), (-9, -21), (-4, -31)],
                   w: ["thin": [7, 0, 2.2], "mid": [10, 1, 3.2], "full": [10.5, 8, 5.5]]),
        "curl": Tail(s: Spiral(c: (13, -17), r0: 12, r1: 6.5, a0: 115, a1: 410),
                     w: ["thin": [6.5, 0, 3], "mid": [9.5, 0.5, 5], "full": [11.5, 4.5, 7]]),
        "down": Tail(b: [(0, 0), (-8, -1), (-13, 9), (-12, 24)],
                     w: ["thin": [6.5, 0, 2.2], "mid": [9, 1, 3.4], "full": [10, 7, 5.5]]),
    ]
}

// 그림 하나: 치수와 각도를 kcSvg와 같은 식으로 계산해 두고 그린다
struct DogPainter {
    let c: DogLook
    let dark: Bool
    let G = 150.0, BL = 72.0, BH = 30.0, LW = 9.5, HR = 16.0, FR = 20000.0, ew = 2.4, nw = 16.5, snh = 12.5
    let L: Double, SN: Double
    let bx0: Double, bx1: Double, by0: Double, by1: Double, hipY: Double, bhx: Double, fhx: Double, D: Double, legH: Double
    let nbx: Double, nby: Double, hx: Double, hy: Double, snx: Double, sny: Double, tipx: Double, tipy: Double
    let sniff: Double, sitA: Double, dropy: Double, rest: Double, bxw: Double
    let fill: String, edge: String, eye: String, nose: String
    let tk: Double
    let tailSpec: DogShapes.Tail, tw: [Double], tb: (Double, Double)
    let J: (Double, Double), T1: (Double, Double), T0: (Double, Double)
    let tailsit: Double, taillie: Double
    let ears: DogShapes.EarSet

    init(look: DogLook?, dark: Bool) {
        let c = (look ?? DogLook.standard).sanitized
        self.c = c
        self.dark = dark
        let coat = DogPaint.coats[c.coat] ?? "#FBF8F1"
        L = 12 + 24 * Double(c.leg) / 100
        SN = 5 + 18 * Double(c.snout) / 100
        bx0 = 78; bx1 = bx0 + BL; by1 = G - L; by0 = by1 - BH; hipY = by1 - 7
        bhx = bx0 + 13; fhx = bx1 - 13; D = fhx - bhx; legH = L + 7
        nbx = bx1 - 11; nby = by0 + 11; hx = bx1 + 5; hy = by0 - 4
        snx = hx + HR * 0.3; sny = hy + 4.5; tipx = snx + SN + snh / 2; tipy = sny

        // 코끝이 그 높이에 닿는 고개 각도(1도씩)
        let nbx = self.nbx, nby = self.nby, tipx = self.tipx, tipy = self.tipy
        func solve(_ ty: Double, _ mx: Int) -> Double {
            var best = 0
            for a in 0...mx {
                best = a
                let r = Double(a) * .pi / 180, dx = tipx - nbx, dy = tipy - nby
                if nby + dx * sin(r) + dy * cos(r) >= ty { break }
            }
            return Double(best)
        }
        sniff = solve(G - 6, 74)
        sitA = asin(max(0.14, min(0.9, (L - 3) / D))) * 180 / .pi
        dropy = L - 2
        rest = solve(G - 10 - dropy, 60)
        bxw = fhx - D * cos(sitA * .pi / 180)

        let dk = DogPaint.lum(coat) < 0.42
        fill = dark ? DogPaint.mix(coat, "#FFFFFF", 0.22) : coat
        eye = dk ? "#FFFDF8" : "#1B1712"
        nose = DogPaint.mix(coat, dk ? "#FFFFFF" : "#000000", 0.34)
        edge = dark ? DogPaint.mix(coat, "#FFFFFF", 0.5) : DogPaint.mix(coat, "#1B1712", DogPaint.lum(coat) > 0.8 ? 0.62 : 0.45)
        tk = c.waist == 1 ? 7.5 : 0

        tailSpec = DogShapes.tails[c.tail] ?? DogShapes.tails["up"]!
        tw = tailSpec.w[c.fur] ?? tailSpec.w["mid"]!
        tb = (bx0 + 5.5, by0 + 8)
        ears = DogShapes.ears[c.ear] ?? DogShapes.ears["up"]!
        let spec = tailSpec, tbv = tb, twv = tw
        func cl(_ t: Double) -> (Double, Double) { DogPainter.tailPoint(spec, tbv, t) }
        J = cl(0.54); T1 = cl(1); T0 = cl(0)

        // 꼬리 끝이 땅을 뚫지 않는 각도
        let T0v = T0, T1v = T1, Gv = G
        func toGround(_ baseY: Double, _ dir: Double, _ mx: Int) -> Double {
            let tx = T1v.0 - T0v.0, ty = T1v.1 - T0v.1, goal = Gv - DogPainter.tailWidth(twv, 1) / 2 - 1.5
            var best = 0.0
            for a in 0...mx {
                let r = Double(a) * dir * .pi / 180, y = baseY + tx * sin(r) + ty * cos(r)
                best = Double(a) * dir
                if dir > 0 ? y <= goal : y >= goal { break }
            }
            return best
        }
        let sr = -sitA * .pi / 180
        let sitY = hipY + (T0.0 - fhx) * sin(sr) + (T0.1 - hipY) * cos(sr)
        let kind = spec.s != nil ? "curl" : (T1.1 > T0.1 ? "down" : "up")
        tailsit = kind == "down" ? sitA + toGround(sitY, 1, 120) : kind == "curl" ? sitA * 0.55 : sitA * 0.2
        taillie = kind == "down" ? toGround(T0.1 + dropy, 1, 120) : kind == "curl" ? 0 : toGround(T0.1 + dropy, -1, 170)
    }

    static func tailPoint(_ ts: DogShapes.Tail, _ tb: (Double, Double), _ t: Double) -> (Double, Double) {
        var q: (Double, Double)
        if let sp = ts.s {
            let an = (sp.a0 + (sp.a1 - sp.a0) * t) * .pi / 180, rr = sp.r0 + (sp.r1 - sp.r0) * t
            q = (sp.c.0 + rr * cos(an), sp.c.1 + rr * sin(an))
        } else {
            let P = ts.b ?? [(0, 0), (0, 0), (0, 0), (0, 0)]
            let u = 1 - t, k0 = u * u * u, k1 = 3 * u * u * t, k2 = 3 * u * t * t, k3 = t * t * t
            q = (k0 * P[0].0 + k1 * P[1].0 + k2 * P[2].0 + k3 * P[3].0, k0 * P[0].1 + k1 * P[1].1 + k2 * P[2].1 + k3 * P[3].1)
        }
        return (tb.0 + q.0, tb.1 + q.1)
    }

    static func tailWidth(_ w: [Double], _ t: Double) -> Double {
        w[0] + (w[2] - w[0]) * t + w[1] * sin(Double.pi * pow(t, 0.8))
    }

    // 소수 한 자리로(kcSvg의 f와 같다)
    func f(_ n: Double) -> Double { (n * 10 + 0.5).rounded(.down) / 10 }
    func pt(_ x: Double, _ y: Double) -> CGPoint { CGPoint(x: f(x), y: f(y)) }
    func ell(_ cx: Double, _ cy: Double, _ rx: Double, _ ry: Double) -> Path {
        Path(ellipseIn: CGRect(x: f(cx) - f(rx), y: f(cy) - f(ry), width: 2 * f(rx), height: 2 * f(ry)))
    }
    func rrect(_ x: Double, _ y: Double, _ w: Double, _ h: Double, _ r: Double) -> Path {
        let rect = CGRect(x: f(x), y: f(y), width: f(w), height: f(h))
        let rr = min(CGFloat(f(r)), rect.width / 2, rect.height / 2)
        return Path(roundedRect: rect, cornerSize: CGSize(width: rr, height: rr), style: .circular)
    }

    // 축(x,y)으로 돌린 칠판
    func piv(_ g: GraphicsContext, _ x: Double, _ y: Double, _ deg: Double) -> GraphicsContext {
        guard deg != 0 else { return g }
        var g = g
        let px = f(x), py = f(y)
        g.translateBy(x: px, y: py)
        g.rotate(by: .degrees(deg))
        g.translateBy(x: -px, y: -py)
        return g
    }

    // 칠: pass 1은 테두리 색(조금 굵게), pass 0은 털 색
    func paint(_ g: GraphicsContext, _ p: Path, _ pass: Int, soft: Double = 0) {
        if pass == 1 {
            g.fill(p, with: .color(DogPaint.color(edge)))
            g.stroke(p, with: .color(DogPaint.color(edge)), style: StrokeStyle(lineWidth: f(ew + soft), lineCap: .round, lineJoin: .round))
        } else {
            g.fill(p, with: .color(DogPaint.color(fill)))
            if soft > 0 {
                g.stroke(p, with: .color(DogPaint.color(fill)), style: StrokeStyle(lineWidth: soft, lineCap: .butt, lineJoin: .round))
            }
        }
    }

    func polygon(_ pts: [(Double, Double)]) -> Path {
        var p = Path()
        for (i, q) in pts.enumerated() {
            if i == 0 { p.move(to: pt(q.0, q.1)) } else { p.addLine(to: pt(q.0, q.1)) }
        }
        p.closeSubpath()
        return p
    }

    // 꼬리 한 마디: 가운데 줄 양옆으로 굵기만큼 벌린 모양
    func seg(_ t0: Double, _ t1: Double) -> Path {
        let n = 16
        var A: [(Double, Double)] = [], B: [(Double, Double)] = []
        for i in 0...n {
            let t = t0 + (t1 - t0) * Double(i) / Double(n)
            let p = DogPainter.tailPoint(tailSpec, tb, t)
            let q1 = DogPainter.tailPoint(tailSpec, tb, min(1, t + 0.02)), q0 = DogPainter.tailPoint(tailSpec, tb, max(0, t - 0.02))
            let dx = q1.0 - q0.0, dy = q1.1 - q0.1
            var dd = (dx * dx + dy * dy).squareRoot()
            if dd == 0 { dd = 1 }
            let w = DogPainter.tailWidth(tw, t) / 2
            A.append((p.0 - dy / dd * w, p.1 + dx / dd * w))
            B.append((p.0 + dy / dd * w, p.1 - dx / dd * w))
        }
        return polygon(A + B.reversed())
    }

    func dot(_ g: GraphicsContext, _ q: (Double, Double), _ r: Double, _ pass: Int) {
        paint(g, ell(q.0, q.1, r, r), pass)
    }

    func tail(_ g: GraphicsContext, _ pass: Int, _ deg: Double) {
        let t = piv(g, T0.0, T0.1, deg)
        dot(t, T0, DogPainter.tailWidth(tw, 0) / 2, pass)
        paint(t, seg(0, 0.58), pass)
        dot(t, J, DogPainter.tailWidth(tw, 0.54) / 2, pass)
        paint(t, seg(0.5, 1), pass)
        dot(t, T1, DogPainter.tailWidth(tw, 1) / 2, pass)
    }

    func leg(_ g: GraphicsContext, _ x: Double, front: Bool, _ pass: Int, _ deg: Double) {
        let ox = x + (front ? 5.5 : 0)
        let l = piv(g, ox, hipY, deg)
        paint(l, rrect(ox - LW / 2, hipY, LW, legH, LW / 2), pass)
        paint(l, ell(ox + 1.6, G - 3.2, LW * 0.72, 3.3), pass)
    }

    func earPath(_ e: DogShapes.Ear) -> Path {
        var p = Path()
        func q(_ a: [Double], _ i: Int) -> CGPoint { pt(hx + a[i] * HR, hy + a[i + 1] * HR) }
        for (op, a) in e.p {
            switch op {
            case .m: p.move(to: q(a, 0))
            case .l: p.addLine(to: q(a, 0))
            case .c: p.addCurve(to: q(a, 4), control1: q(a, 0), control2: q(a, 2))
            case .z: p.closeSubpath()
            }
        }
        return p
    }

    func drawEars(_ g: GraphicsContext, _ list: [DogShapes.Ear], _ pass: Int) {
        for e in list { paint(g, earPath(e), pass, soft: e.soft ?? 2.2) }
    }

    // 반원 호(각도가 커지는 쪽 = SVG sweep 1)
    func arc(_ p: inout Path, _ from: CGPoint, _ to: CGPoint, _ a0: Double, _ a1: Double) {
        let cx = Double(from.x + to.x) / 2, cy = Double(from.y + to.y) / 2
        let r = Double(hypot(to.x - from.x, to.y - from.y)) / 2
        let parts = 2, step = (a1 - a0) / Double(parts)
        let k = 4.0 / 3.0 * tan(step * .pi / 180 / 4)
        for i in 0..<parts {
            let s = (a0 + step * Double(i)) * .pi / 180, e = (a0 + step * Double(i + 1)) * .pi / 180
            let p0x = cx + r * cos(s), p0y = cy + r * sin(s), p3x = cx + r * cos(e), p3y = cy + r * sin(e)
            let c1 = CGPoint(x: p0x - k * r * sin(s), y: p0y + k * r * cos(s))
            let c2 = CGPoint(x: p3x + k * r * sin(e), y: p3y - k * r * cos(e))
            let p3 = CGPoint(x: p3x, y: p3y)
            p.addCurve(to: i == parts - 1 ? to : p3, control1: c1, control2: c2)
        }
    }

    // 몸통: 핫도그(일자) 또는 허리가 들어간 모양
    func bodyPath() -> Path {
        let r1 = BH / 2, r2 = (BH - tk) / 2
        var p = Path()
        p.move(to: pt(bx0 + r2, by0))
        p.addLine(to: pt(bx1 - r1, by0))
        arc(&p, pt(bx1 - r1, by0), pt(bx1 - r1, by1), -90, 90)
        p.addCurve(to: pt(bx0 + r2, by1 - tk), control1: pt(bx1 - r1 - BL * 0.30, by1), control2: pt(bx0 + r2 + BL * 0.22, by1 - tk))
        arc(&p, pt(bx0 + r2, by1 - tk), pt(bx0 + r2, by0), 90, 270)
        p.closeSubpath()
        return p
    }

    func line(_ a: CGPoint, _ b: CGPoint) -> Path {
        var p = Path()
        p.move(to: a)
        p.addLine(to: b)
        return p
    }

    func rig(_ g0: GraphicsContext, _ pass: Int, _ pose: DogPose) {
        let sit = pose == .sit, lie = pose == .lie
        // 누우면 몸 전체를 dropy만큼 내린다(아주 먼 축으로 조금 돌리기, kcSvg의 far와 같은 식)
        var d = g0
        if lie {
            let a = ((dropy / (FR + (bx0 + bx1) / 2) * 180 / .pi) * 1e5).rounded() / 1e5
            d.translateBy(x: -FR, y: 0)
            d.rotate(by: .degrees(a))
            d.translateBy(x: FR, y: 0)
        }
        leg(d, fhx, front: true, pass, lie ? -83 : 0)
        let t = piv(d, fhx, hipY, sit ? f(-sitA) : 0)
        tail(t, pass, sit ? f(tailsit) : pose == .sniff ? 10 : lie ? f(taillie) : 0)
        if !sit && !lie {
            leg(t, bhx, front: true, pass, 0)
            leg(t, bhx, front: false, pass, 0)
        }
        paint(t, bodyPath(), pass)
        if tk > 0 { paint(t, ell(bhx + 1.5, hipY - 4, 9.5, 10.5), pass) }
        if sit || lie { paint(t, ell(bhx + 3, hipY + 1, 14, 10.5), pass) }

        let neckDeg: Double = sit ? f(sitA * 0.88) : pose == .sniff ? sniff : lie ? rest : 0
        let n = piv(t, nbx, nby, neckDeg)
        n.stroke(line(pt(nbx, nby), pt(hx - 2, hy + 5)), with: .color(DogPaint.color(pass == 1 ? edge : fill)),
                 style: StrokeStyle(lineWidth: f(nw + (pass == 1 ? ew : 0)), lineCap: .round))
        if pass == 0 {
            // 목줄
            let nx = nbx + (hx - nbx) * 0.5, ny = nby + (hy + 5 - nby) * 0.5, na = atan2(hy + 5 - nby, hx - 2 - nbx)
            n.stroke(line(pt(nx - sin(na) * nw * 0.48, ny + cos(na) * nw * 0.48), pt(nx + sin(na) * nw * 0.48, ny - cos(na) * nw * 0.48)),
                     with: .color(DogPaint.color("#FF6B57")), style: StrokeStyle(lineWidth: 4.2, lineCap: .butt))
        }
        drawEars(n, ears.b, pass)
        paint(n, ell(hx, hy, HR, HR * 0.93), pass)
        paint(n, rrect(snx, sny - snh / 2, SN + snh / 2, snh, snh / 2), pass)
        drawEars(n, ears.f, pass)
        if pass == 0 {
            n.fill(ell(tipx - 1, tipy - 1.2, 3.3, 2.8), with: .color(DogPaint.color(nose)))
            if sit { n.fill(ell(tipx - 5, sny + snh / 2 + 2.2, 2.6, 4), with: .color(DogPaint.color("#FF6B57"))) }
            if lie {
                // 감은 눈
                let s = pt(hx + HR * 0.36 - 3, hy - HR * 0.2)
                var p = Path()
                p.move(to: s)
                p.addQuadCurve(to: CGPoint(x: s.x + 6, y: s.y), control: CGPoint(x: s.x + 3, y: s.y + 2.6))
                n.stroke(p, with: .color(DogPaint.color(eye)), style: StrokeStyle(lineWidth: 1.7, lineCap: .round))
            } else {
                n.fill(ell(hx + HR * 0.36, hy - HR * 0.2, 2.3, 2.3), with: .color(DogPaint.color(eye)))
            }
        }
        // 앉은 앞발과 누운 앞발
        if sit { paint(d, ell(bxw + 15, G - 3.3, LW * 0.9, 3.5), pass) }
        if lie { paint(d, ell(bhx + 17, G - 3.3 - dropy, LW * 0.9, 3.5), pass) }
        leg(d, fhx, front: false, pass, lie ? -90 : 0)
    }

    // viewBox "34 40 190 116"을 틀 가운데에 맞춰 그린다
    func draw(in context: GraphicsContext, size: CGSize, pose: DogPose) {
        let s = min(size.width / 190, size.height / 116)
        guard s > 0 else { return }
        var g = context
        g.translateBy(x: (size.width - 190 * s) / 2, y: (size.height - 116 * s) / 2)
        g.scaleBy(x: s, y: s)
        g.translateBy(x: -34, y: -40)
        // 땅 그림자
        g.fill(ell((bx0 + bx1) / 2 + 6, G + 1, BL * 0.62 + 8, 3.4),
               with: .color(DogPaint.color(dark ? "#000000" : "#1B1712", dark ? 0.35 : 0.08)))
        rig(g, 1, pose)
        rig(g, 0, pose)
        if pose == .lie {
            // 잠든 표시 zz
            let zx = f(hx + HR + 4), zy = f(hy - HR + dropy - 9)
            var p = Path()
            p.move(to: CGPoint(x: zx, y: zy)); p.addLine(to: CGPoint(x: zx + 5, y: zy))
            p.addLine(to: CGPoint(x: zx, y: zy + 6)); p.addLine(to: CGPoint(x: zx + 5, y: zy + 6))
            let z2 = CGPoint(x: f(zx + 8.5), y: f(zy - 5))
            p.move(to: z2); p.addLine(to: CGPoint(x: z2.x + 4, y: z2.y))
            p.addLine(to: CGPoint(x: z2.x, y: z2.y + 5)); p.addLine(to: CGPoint(x: z2.x + 4, y: z2.y + 5))
            g.stroke(p, with: .color(DogPaint.color(dark ? "#CFC8BC" : "#6F685D")),
                     style: StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round))
        }
    }
}

// 위젯과 잠금 화면 카드에 넣는 강아지. 틀에 맞춰 줄이고 늘린다(가로세로 190:116)
struct DogView: View {
    let look: DogLook?
    let pose: DogPose
    let dark: Bool

    var body: some View {
        Canvas { ctx, size in
            DogPainter(look: look, dark: dark).draw(in: ctx, size: size, pose: pose)
        }
        .aspectRatio(190.0 / 116.0, contentMode: .fit)
        .accessibilityHidden(true)
    }
}
