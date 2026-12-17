// 06 12/17 "산책이 끝나면 어디서 끝냈든(워치, 위젯, 앱) 그 산책을 반영해 게이지가 바로": 위젯과 잠금 화면 링의 오늘 꾹게이지를 셈해 남긴다(TodayGauge).
// 앱 화면(웹)이 걷는 중이 아닐 때 보낸 오늘 몫(DayPart, 웹 dayBasis)이 기본이다. 워치나 위젯, 잠금 화면 카드에서 끝낸 산책을
// 웹이 아직 받지 않았으면 그 산책을 웹 dayScore와 같은 식으로 더해 본다. 새 산책이 그 시간대 평소 산책(웹 baseline) 표본에 드는 것,
// 이어 걸은 산책, 새벽 4시가 지난 다음 날의 평소 하루까지 웹과 똑같이 셈하고, 거리와 멈춘 시간만 아이폰이 대강 센 값이라 어림이다.
// 웹이 그 산책을 받으면 웹이 센 값으로 바뀐다.
// 오늘 몫과 기다리는 산책은 이 앱 안 파일(Application Support/dayring.json)에 숫자만 둔다. CardChain 안에서만 부른다(파일을 한 번에 하나씩 읽고 쓴다).
import Foundation

/// 웹 dayBasis가 보낸 오늘 몫
struct DayPart: Codable, Equatable {
    struct Three: Codable, Equatable {
        var dist: Double
        var sniff: Double
        var kkuk: Double
        subscript(_ k: String) -> Double {
            get { k == "dist" ? dist : (k == "sniff" ? sniff : kkuk) }
            set { if k == "dist" { dist = newValue } else if k == "sniff" { sniff = newValue } else { kkuk = newValue } }
        }
        static let zero = Three(dist: 0, sniff: 0, kkuk: 0)
    }
    /// 그날의 평소 값(웹 dayScore가 그날 처음에 정하는 것)
    struct Norm: Codable, Equatable {
        /// 평소 하루(웹 dayBaseline)
        let B: Three
        /// 평소 하루 나가는 횟수(2번 이상일 때만, 아니면 0)
        let usual: Int
        /// 똥을 셈에 넣는가
        let pc: Bool
        /// 시간대 표본이 5번이 안 될 때 섞는 임시 쪽 값(웹 baseline의 Q)
        let q: Three
        /// 지난 14일 가운데 그 시간대에 나간 날의 비율(웹 hardShare)
        let hp: [String: Double]
    }
    /// 다음 날(새벽 4시 뒤)의 평소 값을 셈할 재료(웹 dayBasis의 nd). 앱을 열기 전에 다음 날 끝낸 산책은 이것으로 그날 평소 값을 셈한다.
    /// 웹이 아직 받지 않은 산책이 든 날도 하루 줄로 더하므로 다음 날 기준에 빠지지 않는다(아스트라 12/17 2차. 예전에는 웹이 미리 셈한 값이라 빠졌다)
    struct Ing: Codable, Equatable {
        /// 몸무게로 정한 임시 기준(웹 provBase)
        let pb: Three
        /// 배변 습관(0 모름이나 둘 다, 1 밖에서만, 2 주로 집 안)
        let ph: Int
        /// 지난날 하루 줄: [날짜, 거리 m, 멈춘 시간 ms, 꾹 수, 똥 수, 나간 횟수, 힘든 시간대 산책이 있었나(0, 1), 나간 시간대(아침 1, 낮 2, 저녁 4를 더함)]
        var days: [[Double]]
        /// 임시 쪽 값(웹 baseQ)을 셀 산책: 새것부터 15번(ga), 힘든 시간대가 아닌 것 15번(gp)과 그 전체 수(gpn). 한 줄은 [시작 ms, 거리, 멈춘 시간, 꾹 수]
        var ga: [[Double]]
        var gp: [[Double]]
        var gpn: Int

        /// 그날(dk)의 평소 값. 웹 dayBaseline(dk), baseQ(dk), hardHas와 같은 식(dk 앞 14일, 달력 날짜로 자름)
        func norm(for dk: Int) -> Norm {
            let ds = TodayGauge.dayStartMs(dk), from = ds - 14 * 864e5
            var by: [Int: [Double]] = [:]
            for r in days {
                let k = Int(r[0]), s = TodayGauge.dayStartMs(k)
                if k != dk && s >= from && s < ds { by[k] = r }   // 같은 날 줄이 둘이면 뒤의 것(아이폰이 더한 줄)
            }
            let all = by.keys.sorted(by: >)
            var keys = Array(all.prefix(14))
            // 웹 고침 5: 힘든 시간대 산책이 있는 날은 평소 하루에서 뺀다. 보통 날이 5일 이상 남을 때만
            let plain = keys.filter { (by[$0]?[6] ?? 0) == 0 }
            if plain.count >= 5 { keys = plain }
            let rows = keys.compactMap { by[$0] }, n = rows.count, P = pb
            var B = P, poopRate = 0.0, walks = 1.0
            if n > 0 {
                let mix = min(1, Double(n) / 5)
                func bl(_ v: Double, _ p: Double) -> Double { v * mix + p * (1 - mix) }
                B = Three(dist: bl(max(150, DayPart.median(rows.map { $0[1] })), P.dist),
                          sniff: bl(max(30000, DayPart.median(rows.map { $0[2] })), P.sniff),
                          kkuk: bl(max(1, DayPart.median(rows.map { $0[3] })), P.kkuk))
                poopRate = Double(rows.filter { $0[4] > 0 }.count) / Double(n)
                walks = DayPart.median(rows.map { $0[5] })
            }
            var hp: [String: Double] = [:]
            for (i, sl) in RingBasis.slotNames.enumerated() {
                let c = all.filter { k in (Int(by[k]?[7] ?? 0) >> i) & 1 == 1 }.count
                hp[sl] = all.isEmpty ? 0 : Double(c) / Double(all.count)
            }
            // 임시 쪽 값: 그날 산책은 세지 않는다. 힘든 시간대가 아닌 산책이 5번 이상이면 그것만, 새것부터 14번
            let ga2 = ga.filter { TodayGauge.dayKey($0[0]) != dk }, gp2 = gp.filter { TodayGauge.dayKey($0[0]) != dk }
            let wa = Array((gpn - (gp.count - gp2.count) >= 5 ? gp2 : ga2).prefix(14))
            var q = P
            if !wa.isEmpty {
                let mixA = min(1, Double(wa.count) / 3)
                let DA = max(150, DayPart.median(wa.map { $0[1] })), KA = max(1, DayPart.median(wa.map { $0[3] })),
                    NA = max(30000, DayPart.median(wa.map { $0[2] }))
                q = Three(dist: DA * mixA + P.dist * (1 - mixA), sniff: NA * mixA + P.sniff * (1 - mixA), kkuk: KA * mixA + P.kkuk * (1 - mixA))
            }
            let u = n >= 5 ? (walks != 0 && walks.isFinite ? walks : 1).rounded(.down) : 0
            return Norm(B: B, usual: u >= 2 ? Int(u) : 0, pc: ph == 1 || (ph != 2 && n >= 5 && poopRate >= 0.5), q: q, hp: hp)
        }
    }
    /// 한 시간대의 평소 산책 표본(웹 baseline). 새것부터 최근 산책(a)과 힘든 시간대가 아닌 산책(p)을 15번씩.
    /// 한 줄은 [시작 시각 ms, 거리 m, 멈춘 시간 ms, 꾹 수]
    struct Smp: Codable, Equatable {
        var a: [[Double]]
        var p: [[Double]]
        /// 힘든 시간대가 아닌 산책 전체 수
        var pn: Int
    }
    /// 새벽 4시에 바뀌는 날짜(yyyymmdd)
    var day: Int
    /// 그날 오늘 꾹게이지(0~100), 산책이 없으면 -1
    var score: Double
    var norm: Norm
    var nd: Ing
    /// 꾹을 셈에 넣는가(웹 RING_KKUK)
    let kk: Bool
    /// 오늘 산책: [시작 ms, 끝 ms, 거리 m, 멈춘 시간 ms, 꾹 수, 똥 수, 힘든 시간대 꼬리표(0, 1)]. 웹 기록 차례(새것부터)
    var tw: [[Double]]
    var smp: [String: Smp]
    /// 아침, 낮, 저녁 힘든 시간대 등급(0 보통, 1 짧게, 2 쉬만)
    var lv: [Int]
    /// 웹이 오늘 산책에 이미 넣은 카드, 워치 눌림 아이디(새것부터). 늦게 닿은 눌림을 웹이 넣었는지 이것으로 안다(아스트라 12/17 3차)
    var wid: [String]

    static let keys = ["dist", "sniff", "kkuk"]
    static let hardF: [Double] = [1, 0.5, 0]
    static let dayMiss = 0.5
    static let outGap = 10.0 * 60000

    /// 웹 median과 같다
    static func median(_ a: [Double]) -> Double {
        guard !a.isEmpty else { return 0 }
        let b = a.sorted()
        return b.count % 2 == 1 ? b[(b.count - 1) / 2] : (b[b.count / 2 - 1] + b[b.count / 2]) / 2
    }

    private static func slotIndex(_ sl: String) -> Int { RingBasis.slotNames.firstIndex(of: sl) ?? 0 }

    private func level(_ i: Int) -> Int { lv.indices.contains(i) && (lv[i] == 1 || lv[i] == 2) ? lv[i] : 0 }

    /// 오늘 합계(웹 sumWalks와 같은 차례로 더한다)
    var total: Three {
        var t = Three.zero
        for r in tw {
            t.dist += r[2]
            t.sniff += r[3]
            t.kkuk += r[4]
        }
        return t
    }

    var poop: Double { tw.reduce(0) { $0 + $1[5] } }

    /// 웹 outings: 시작 차례로 놓고, 앞 기록들이 가장 늦게 끝난 때와 10분이 안 되면 한 번으로 묶는다. 묶음마다 시작 시각들
    var outs: [[Double]] {
        var g: [[Double]] = [], end = 0.0
        for r in tw.sorted(by: { $0[0] < $1[0] }) {
            if !g.isEmpty && r[0] - end < Self.outGap { g[g.count - 1].append(r[0]) } else { g.append([r[0]]) }
            end = max(end, r[1] > 0 ? r[1] : r[0])
        }
        return g
    }

    /// 이날 합계 한 줄(nd.days 모양). 다음 날 평소 값을 셈할 때 지난날로 넣는다(웹 dayBaseline의 sumWalks, hardHas)
    var summaryRow: [Double] {
        let t = total
        var mk = 0
        for r in tw { mk |= 1 << Self.slotIndex(RingBasis.slot(r[0])) }
        return [Double(day), t.dist, t.sniff, t.kkuk, poop, Double(outs.count), tw.contains { $0.count > 6 && $0[6] > 0 } ? 1 : 0, Double(mk)]
    }

    /// 웹 baseline(시간대, 뺄 산책, 그날)과 같은 식: 그 시간대 최근 14번(보통 산책이 5번 이상이면 힘든 시간대 산책은 뺌)의 가운데 값.
    /// 5번이 안 되면 임시 쪽 q와 섞는다
    func slotBase(_ sl: String, without x: Double? = nil) -> Three {
        let q = norm.q
        guard let s = smp[sl] else { return q }
        var a = s.a, pl = s.p, pn = s.pn
        if let x = x {
            if let i = a.firstIndex(where: { CardMath.sameWalk($0[0], x) }) { a.remove(at: i) }
            if let i = pl.firstIndex(where: { CardMath.sameWalk($0[0], x) }) { pl.remove(at: i); pn -= 1 }
        }
        let pick = Array((pn >= 5 ? pl : a).prefix(14))
        guard !pick.isEmpty else { return q }
        let mix = min(1, Double(pick.count) / 5)
        func bl(_ v: Double, _ p: Double) -> Double { mix >= 1 ? v : v * mix + p * (1 - mix) }
        return Three(dist: bl(max(150, Self.median(pick.map { $0[1] })), q.dist),
                     sniff: bl(max(30000, Self.median(pick.map { $0[2] })), q.sniff),
                     kkuk: bl(max(1, Self.median(pick.map { $0[3] })), q.kkuk))
    }

    /// 웹 hardShare: 평소 하루에서 시간대마다 차지하는 몫(그 시간대 평소 산책 × 그 시간대에 나간 날의 비율)
    func share() -> [String: Three] {
        var e: [String: Three] = [:], sum = Three.zero
        for sl in RingBasis.slotNames {
            let p = norm.hp[sl] ?? 0
            let b: Three? = p != 0 ? slotBase(sl) : nil
            var x = Three.zero
            for k in Self.keys {
                x[k] = b.map { $0[k] * p } ?? 0
                sum[k] += x[k]
            }
            e[sl] = x
        }
        var out: [String: Three] = [:]
        for sl in RingBasis.slotNames {
            var x = Three.zero
            for k in Self.keys { x[k] = sum[k] > 0 ? (e[sl]?[k] ?? 0) / sum[k] : 1.0 / 3 }
            out[sl] = x
        }
        return out
    }

    /// 웹 dayScore의 한 번의 평소 몫: 그 번에 든 산책마다 그 시간대 평소 산책(자기는 빼고) 가운데 큰 값
    private func outBase(_ g: [Double]) -> Three {
        var b = Three.zero
        for w in g {
            let sb = slotBase(RingBasis.slot(w), without: w)
            for k in Self.keys { b[k] = max(b[k], sb[k]) }
        }
        return b
    }

    /// 이 몫에 산책 하나를 더한 몫과 점수.
    /// 웹이 이미 끝난 것으로 받은 산책이면 그대로. 웹이 끝나기 전 값으로 들고 있던 산책(이어 걸은 산책)이면 새 값으로 바꾼다.
    /// 그 산책이 다음 날이면 이날까지를 지난날 하루 줄로 넣고 그날 평소 값을 셈한 뒤 그날 첫 산책으로 셈한다(nd).
    /// tag: 이 산책에 이미 붙은 힘든 시간대 꼬리표(이어 걸은 산책), dayLv: 걷는 사이 웹이 보낸 그날 힘든 시간대 등급(아스트라 12/17 2차)
    func adding(ws w: Double, end e: Double, meters: Double, still: Double, pee: Int, poop pp: Int,
                tag: Int? = nil, lv dayLv: [Int]? = nil, hardFor: (Int) -> [Int]?) -> DayPart {
        let dk = TodayGauge.dayKey(w)
        var p = self
        let lvOk = dayLv.flatMap { l in l.count == 3 && l.allSatisfy({ $0 >= 0 && $0 <= 2 }) ? l : nil }
        if dk != day {
            guard dk > day else { return self }   // 몫보다 앞날의 산책은 셈하지 않는다
            if !tw.isEmpty { p.nd.days.append(summaryRow) }
            let from = TodayGauge.dayStartMs(dk) - 14 * 864e5
            p.nd.days.removeAll { TodayGauge.dayStartMs(Int($0[0])) < from }   // 그날 셈에 들지 않는 오래된 줄
            p.day = dk
            p.score = -1
            p.tw = []
            p.norm = p.nd.norm(for: dk)
            p.lv = lvOk ?? hardFor(dk) ?? [0, 0, 0]
        } else {
            if let r = tw.first(where: { CardMath.sameWalk($0[0], w) }), r[1] + 1000 >= e { return self }
            if let l = lvOk { p.lv = l }   // 웹 dayScore는 끝낸 때의 그날 등급을 쓴다
        }
        let sl = RingBasis.slot(w)
        // 웹은 끝낸 산책에 그 시간대 등급을 꼬리표(hard)로 붙이고(이미 붙은 꼬리표가 있으면 그대로), 꼬리표가 붙은 산책은 보통 산책 표본에 넣지 않는다
        let hard = (tag ?? 0) > 0 || p.level(Self.slotIndex(sl)) > 0
        let m = max(0, meters), st = max(0, still), k = Double(max(0, pee))
        // 웹은 이어 걷는 산책을 기록에서 뺐다가 끝나면 맨 앞에 다시 넣는다
        p.tw.removeAll { CardMath.sameWalk($0[0], w) }
        p.tw.insert([w, e, m, st, k, Double(max(0, pp)), hard ? 1 : 0], at: 0)
        var s = p.smp[sl] ?? Smp(a: [], p: [], pn: 0)
        if let i = s.a.firstIndex(where: { CardMath.sameWalk($0[0], w) }) { s.a.remove(at: i) }
        if let i = s.p.firstIndex(where: { CardMath.sameWalk($0[0], w) }) { s.p.remove(at: i); s.pn -= 1 }
        s.a.insert([w, m, st, k], at: 0)
        if !hard {
            s.p.insert([w, m, st, k], at: 0)
            s.pn += 1
        }
        p.smp[sl] = s
        // 다음 날 임시 쪽 값에 셀 산책(웹 goodWalks: 거리 200km, 멈춤 24시간, 꾹 1000번까지)
        if let i = p.nd.ga.firstIndex(where: { CardMath.sameWalk($0[0], w) }) { p.nd.ga.remove(at: i) }
        if let i = p.nd.gp.firstIndex(where: { CardMath.sameWalk($0[0], w) }) { p.nd.gp.remove(at: i); p.nd.gpn -= 1 }
        if m <= 2e5 && st <= 864e5 && k <= 1000 {
            p.nd.ga.insert([w, m, st, k], at: 0)
            if !hard {
                p.nd.gp.insert([w, m, st, k], at: 0)
                p.nd.gpn += 1
            }
        }
        p.nd.ga = Array(p.nd.ga.prefix(15))
        p.nd.gp = Array(p.nd.gp.prefix(15))
        p.score = p.computed()
        return p
    }

    /// 웹이 이미 받은 산책에 늦게 닿은 워치 눌림(끝내기 전에 누름) 하나를 더한 몫. 웹도 다음에 큐를 가져가면 그 산책에 더한다(웹 wgTake)
    func addingTap(ws w: Double, kind: String) -> DayPart {
        guard kind == "pee" || kind == "poop", let i = tw.firstIndex(where: { CardMath.sameWalk($0[0], w) }) else { return self }
        var p = self
        if kind == "poop" {
            p.tw[i][5] += 1
        } else {
            p.tw[i][4] += 1
            func bump(_ rows: inout [[Double]]) {
                if let j = rows.firstIndex(where: { CardMath.sameWalk($0[0], w) }) { rows[j][3] += 1 }
            }
            let sl = RingBasis.slot(p.tw[i][0])
            if var s = p.smp[sl] {
                bump(&s.a)
                bump(&s.p)
                p.smp[sl] = s
            }
            // 다음 날 임시 쪽 값 표본: 꾹이 1000번을 넘으면 웹 goodWalks처럼 뺀다(아스트라 12/17 3차)
            if let j = p.nd.ga.firstIndex(where: { CardMath.sameWalk($0[0], w) }) {
                p.nd.ga[j][3] += 1
                if p.nd.ga[j][3] > 1000 { p.nd.ga.remove(at: j) }
            }
            if let j = p.nd.gp.firstIndex(where: { CardMath.sameWalk($0[0], w) }) {
                p.nd.gp[j][3] += 1
                if p.nd.gp[j][3] > 1000 { p.nd.gp.remove(at: j); p.nd.gpn -= 1 }
            }
        }
        p.score = p.computed()
        return p
    }

    /// 웹 dayScore와 같은 식(오늘 산책이 하나 이상일 때)
    func computed() -> Double {
        let outs = self.outs
        guard !outs.isEmpty else { return -1 }
        let T = total, poop = self.poop, B = norm.B, usual = norm.usual, pc = norm.pc
        let KS = kk ? Self.keys : ["dist", "sniff"]
        let bs = outs.map { outBase($0) }
        // 나가지 않은 산책 몫은 절반까지만 채운다(웹 고침 4)
        var C = T
        if usual >= 2 {
            var U = Three.zero
            for b in bs { for k in KS { U[k] += max(b[k], B[k] / Double(usual)) } }
            for k in KS {
                let u = min(B[k], U[k])
                if u < B[k] && T[k] > u { C[k] = u + Self.dayMiss * min(T[k] - u, B[k] - u) }
            }
        }
        var parts: [Double] = []
        if kk { parts.append(min(1, C.kkuk / B.kkuk)) }
        parts.append(min(1.2, C.sniff / B.sniff))
        parts.append(min(1.2, C.dist / B.dist))
        if pc { parts.append(poop > 0 ? 1 : 0) }
        var sc = (parts.reduce(0, +) / Double(parts.count) * 100).rounded()
        // 힘든 날(웹 고침 5): 오늘 필요한 양 R로 한 번 더 셈하고 더 높을 때만 쓴다
        var R = B
        if lv.reduce(0, +) > 0 {
            let SH = share()
            for k in Self.keys {
                var f = 0.0
                for (i, sl) in RingBasis.slotNames.enumerated() { f += (SH[sl]?[k] ?? 1.0 / 3) * Self.hardF[level(i)] }
                R[k] = B[k] * f
            }
        }
        let hardCut = R.dist < B.dist * 0.999 || R.sniff < B.sniff * 0.999
        if hardCut {
            var shScore = 0.0
            if R.dist <= 0 && R.sniff <= 0 {
                shScore = (T.kkuk > 0 || poop > 0) ? 100 : 0
            } else {
                var Ch = T
                if usual >= 2 {
                    var Uh = Three.zero
                    for (g, b) in zip(outs, bs) {
                        let gf = Self.hardF[level(Self.slotIndex(RingBasis.slot(g.first ?? 0)))]
                        for k in KS { Uh[k] += gf * max(b[k], B[k] / Double(usual)) }
                    }
                    for k in KS {
                        let u = min(R[k], Uh[k])
                        if u < R[k] && T[k] > u { Ch[k] = u + Self.dayMiss * min(T[k] - u, R[k] - u) }
                    }
                }
                func nd(_ k: String, _ cap: Double) -> Double { min(cap, R[k] > 0 ? Ch[k] / R[k] : 1) }
                var ps: [Double] = []
                if kk { ps.append(nd("kkuk", 1)) }
                ps.append(nd("sniff", 1.2))
                ps.append(nd("dist", 1.2))
                if pc { ps.append(poop > 0 ? 1 : 0) }
                shScore = (ps.reduce(0, +) / Double(ps.count) * 100).rounded()
            }
            if shScore > sc { sc = shScore }
        }
        return max(0, min(100, sc))
    }
}

extension DayPart {
    private static func num(_ v: Any?) -> Double? {
        // 참, 거짓은 숫자로 받지 않는다(NSNumber로 오면 1, 0이 되므로 따로 거른다)
        if let n = v as? NSNumber { return CFGetTypeID(n) == CFBooleanGetTypeID() ? nil : n.doubleValue }
        if let d = v as? Double { return d }
        if let i = v as? Int { return Double(i) }
        return nil
    }

    private static func parseThree(_ v: Any?) -> Three? {
        guard let o = v as? [String: Any], let d = num(o["dist"]), let s = num(o["sniff"]), let k = num(o["kkuk"]),
              d.isFinite, s.isFinite, k.isFinite, d > 0, s > 0, k > 0 else { return nil }
        return Three(dist: d, sniff: s, kkuk: k)
    }

    /// 줄들: 줄마다 n개의 유한한 숫자, 첫 값(시작 시각)은 0보다 큼. 웹 기록에 이상한 값(음수 거리 등)이 있어도 웹이 셈한 그대로 받는다
    private static func parseRows(_ v: Any?, _ n: Int, max: Int) -> [[Double]]? {
        guard let arr = v as? [Any], arr.count <= max else { return nil }
        var out: [[Double]] = []
        for x in arr {
            guard let r = x as? [Any], r.count == n else { return nil }
            var row: [Double] = []
            for y in r { guard let n2 = num(y), n2.isFinite else { return nil }; row.append(n2) }
            guard row[0] > 0 else { return nil }
            out.append(row)
        }
        return out
    }

    private static func parseNorm(_ v: Any?) -> Norm? {
        guard let o = v as? [String: Any], let B = parseThree(o["B"]),
              let usual = num(o["usual"]), usual >= 0, usual < 50,
              let pc = o["pc"] as? Bool, let q = parseThree(o["q"]), let hpO = o["hp"] as? [String: Any] else { return nil }
        var hp: [String: Double] = [:]
        for sl in RingBasis.slotNames {
            guard let p = num(hpO[sl]), p.isFinite, p >= 0, p <= 1 else { return nil }
            hp[sl] = p
        }
        return Norm(B: B, usual: Int(usual), pc: pc, q: q, hp: hp)
    }

    private static func parseDay(_ v: Any?) -> Int? {
        guard let d = num(v), d.isFinite, d > 19000000, d < 30000000, d == d.rounded() else { return nil }
        return Int(d)
    }

    private static func parseIng(_ v: Any?) -> Ing? {
        guard let o = v as? [String: Any], let pb = parseThree(o["pb"]), let ph = num(o["ph"]), ph == 0 || ph == 1 || ph == 2,
              let days = parseRows(o["days"], 8, max: 40), let ga = parseRows(o["ga"], 4, max: 40), let gp = parseRows(o["gp"], 4, max: 40),
              let gpn = num(o["gpn"]), gpn.isFinite, gpn >= Double(gp.count), gpn < 1e7,
              days.allSatisfy({ parseDay($0[0]) != nil && $0[7] >= 0 && $0[7] <= 7 && $0[7] == $0[7].rounded() }) else { return nil }
        return Ing(pb: pb, ph: Int(ph), days: days, ga: ga, gp: gp, gpn: Int(gpn))
    }

    /// 웹이 basis.day로 보낸 값. 모양이 틀리거나 값이 이상하면 nil(링 기준 basis는 따로 받으므로 그쪽에는 영향이 없다)
    init?(js v: Any?) {
        guard let o = v as? [String: Any], let day = Self.parseDay(o["day"]),
              let score = Self.num(o["score"]), score.isFinite, score >= -1, score <= 100,
              let norm = Self.parseNorm(o), let kk = o["kk"] as? Bool,
              let tw = Self.parseRows(o["tw"], 7, max: 200),
              let smpO = o["smp"] as? [String: Any], let nd = Self.parseIng(o["nd"]),
              let lvA = o["lv"] as? [Any], lvA.count == RingBasis.slotNames.count else { return nil }
        var smp: [String: Smp] = [:]
        for sl in RingBasis.slotNames {
            guard let so = smpO[sl] as? [String: Any], let a = Self.parseRows(so["a"], 4, max: 40), let pl = Self.parseRows(so["p"], 4, max: 40),
                  let pn = Self.num(so["pn"]), pn.isFinite, pn >= Double(pl.count), pn < 1e7 else { return nil }
            smp[sl] = Smp(a: a, p: pl, pn: Int(pn))
        }
        var lv: [Int] = []
        for x in lvA { guard let n = Self.num(x), n == 0 || n == 1 || n == 2 else { return nil }; lv.append(Int(n)) }
        // 눌림 아이디: 없으면 빈 목록. 글자가 아니거나 너무 긴 것은 버린다
        let widA = (o["wid"] as? [Any]) ?? []
        guard widA.count <= 400 else { return nil }
        let wid = widA.compactMap { $0 as? String }.filter { !$0.isEmpty && $0.count <= 64 }
        self.init(day: day, score: score, norm: norm, nd: nd, kk: kk, tw: tw, smp: smp, lv: lv, wid: wid)
    }
}

enum DayRing {
    /// 아이폰 쪽에서 끝냈고 웹이 아직 받지 않은 산책
    struct Pending: Codable, Equatable {
        let ws: Double
        let end: Double
        let meters: Double
        let still: Double
        var pee: Int
        var poop: Int
        /// 걷는 사이 웹이 보낸 그날 힘든 시간대 등급과 이 산책에 이미 붙은 꼬리표(웹이 보내지 않은 산책이면 nil)
        let lv: [Int]?
        let hard: Int?
    }
    /// 끝낸 산책에 늦게 닿은 워치 눌림(끝내기 전에 누름). 웹이 그 산책에 넣었다고 알릴 때까지(DayPart.wid) 몫에 더한다
    struct Late: Codable, Equatable {
        let id: String
        let ws: Double
        let kind: String
    }
    private struct Store: Codable {
        var part: DayPart?
        var pending: [Pending] = []
        var late: [Late] = []
    }

    private static var file: URL? {
        guard let d = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else { return nil }
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d.appendingPathComponent("dayring.json")
    }

    private static func load() -> Store {
        guard let f = file, let d = try? Data(contentsOf: f), let s = try? JSONDecoder().decode(Store.self, from: d) else { return Store() }
        return s
    }

    private static func store(_ s: Store) {
        guard var f = file, let d = try? JSONEncoder().encode(s) else { return }
        guard (try? d.write(to: f, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])) != nil else {
            print("[walkcard] day ring write failed")
            return
        }
        var v = URLResourceValues()
        v.isExcludedFromBackup = true
        try? f.setResourceValues(v)
    }

    /// 오늘 몫과 기다리는 산책으로 셈한 값
    /// 늦게 닿은 눌림은 그 산책을 더한 바로 뒤에 더한다: 웹이 받은 산책의 것은 기다리는 산책보다 먼저(다음 날로 넘기 전),
    /// 기다리는 산책의 것은 그 산책 값(끝낼 때 횟수)을 넣은 뒤에(아스트라 12/17 3차)
    private static func gauge(_ s: Store) -> TodayGauge? {
        guard var p = s.part else { return nil }
        let waiting = { (ws: Double) in s.pending.contains { CardMath.sameWalk($0.ws, ws) } }
        for l in s.late where !waiting(l.ws) { p = p.addingTap(ws: l.ws, kind: l.kind) }
        let hard = RingBasis.current()?.hard ?? []
        for x in s.pending.sorted(by: { $0.ws < $1.ws }) {
            p = p.adding(ws: x.ws, end: x.end, meters: x.meters, still: x.still, pee: x.pee, poop: x.poop, tag: x.hard, lv: x.lv,
                         hardFor: { d in hard.first(where: { $0.day == d })?.lv })
            for l in s.late where CardMath.sameWalk(l.ws, x.ws) { p = p.addingTap(ws: l.ws, kind: l.kind) }
        }
        return TodayGauge(day: p.day, score: p.score)
    }

    /// 웹이 오늘 몫을 보냈다. 웹이 끝난 것으로 받은 산책, 끝 눌림을 웹이 가져간 산책, 지난날의 산책은 기다리는 목록에서 뺀다.
    /// 이어 걷기 전의 값으로 들고 있는 산책(끝 시각이 앞섬)은 남긴다. 값이 바뀌었으면 위젯을 다시 그린다
    static func webSent(_ part: DayPart) {
        var s = load()
        let queue = TapQueue.shared.pending()
        s.part = part
        s.pending = s.pending.filter { x in
            if part.tw.contains(where: { CardMath.sameWalk($0[0], x.ws) && $0[1] + 1000 >= x.end }) { return false }
            if TodayGauge.dayKey(x.ws) < part.day { return false }
            // 끝 눌림을 웹이 가져갔으면 웹 값이 맞다(큐를 못 읽으면 남겨 둔다)
            if let q = queue, !q.contains(where: { $0.type == "end" && CardMath.sameWalk($0.ws, x.ws) }) { return false }
            return true
        }
        // 늦게 닿은 눌림: 웹이 그 산책에 넣었다고 알렸으면(wid) 새 몫에 들어 있다. 큐에서 빠졌는데 웹이 넣지 않았으면 웹이 버린 것이다.
        // 웹이 산책만 먼저 받고 눌림은 아직 큐에 있으면 남겨 둔다(아스트라 12/17 3차. 저장 확인이 늦어 큐에 남아도 웹이 넣었으면 뺀다)
        let pend = s.pending
        s.late = s.late.filter { l in
            guard !part.wid.contains(l.id),
                  part.tw.contains(where: { CardMath.sameWalk($0[0], l.ws) }) || pend.contains(where: { CardMath.sameWalk($0.ws, l.ws) }) else { return false }
            if let q = queue { return q.contains { $0.id == l.id } }
            return true
        }
        if let q = queue { lateFromQueue(&s, q) }
        store(s)
        if let g = gauge(s), g.save() { NativeStart.reloadWidget() }
    }

    /// 늦게 닿은 눌림을 몇 개까지 둘지. 워치가 끊긴 채 걸으면 산책 하나의 눌림이 모두 늦게 닿는다(아스트라 12/17 4차. 40개였을 때 앞의 것이 빠졌다)
    private static let lateMax = 300

    /// 큐에 남은 눌림 가운데 웹이 받은 산책(tw)의 것인데 웹이 아직 넣지 않은 것(wid에 없음)을 늦게 닿은 눌림으로 둔다.
    /// 앱에서 끝내는 사이에 닿은 워치 눌림은 그때 아직 걷는 중이라 lateTap을 거치지 않았다(아스트라 12/17 4차).
    /// 기다리는 산책은 끝낼 때 큐의 눌림까지 횟수에 넣었으므로 빼고, 끝낸 뒤에 누른 것(웹처럼 끝 시각보다 늦으면. 아스트라 12/17 5차)과 되돌린 것도 뺀다
    private static func lateFromQueue(_ s: inout Store, _ queue: [Tap]) {
        guard let p = s.part else { return }
        let undone = Set(queue.compactMap { $0.type == "undo" ? $0.ref : nil })
        for q in queue where q.type == "pee" || q.type == "poop" {
            guard !undone.contains(q.id), !p.wid.contains(q.id), !s.late.contains(where: { $0.id == q.id }),
                  !s.pending.contains(where: { CardMath.sameWalk($0.ws, q.ws) }),
                  let r = p.tw.first(where: { CardMath.sameWalk($0[0], q.ws) }), r.count > 1, q.t <= r[1] else { continue }
            s.late.append(Late(id: q.id, ws: q.ws, kind: q.type))
        }
        if s.late.count > lateMax { s.late.removeFirst(s.late.count - lateMax) }
    }

    /// 산책이 끝난 모습을 남긴 뒤(WatchLink.publish). 웹이 오늘 몫을 보낸 뒤, 끝 모습을 남기기 전에 닿은 워치 눌림을 더한다
    static func queueSync() {
        var s = load()
        guard s.part != nil, let queue = TapQueue.shared.pending() else { return }
        let before = s.late.map { $0.id }
        lateFromQueue(&s, queue)
        guard s.late.map({ $0.id }) != before else { return }
        store(s)
        if let g = gauge(s), g.save() { NativeStart.reloadWidget() }
    }

    /// 워치, 위젯, 잠금 화면 카드에서 산책을 끝냈다. 기다리는 목록에 넣고(같은 산책이면 새 값으로) 셈해 남긴다.
    /// 위젯은 이어서 끝 모습을 남길 때 다시 그리므로 여기서는 그리지 않는다
    static func nativeEnded(ws: Double, end: Double, meters: Double, still: Double, pee: Int, poop: Int, lv: [Int]?, hard: Int?) {
        var s = load()
        guard s.part != nil else { return }   // 앱을 한 번도 열지 않아 오늘 몫이 없다: 셈하지 않는다
        s.pending.removeAll { CardMath.sameWalk($0.ws, ws) }
        // 이어 걸은 뒤 다시 끝냈다: 그 사이 늦게 닿은 눌림은 이번 횟수(웹 횟수와 큐에 남은 눌림)에 이미 들어 있다
        s.late.removeAll { CardMath.sameWalk($0.ws, ws) }
        s.pending.append(Pending(ws: ws, end: end, meters: meters, still: still, pee: pee, poop: poop, lv: lv, hard: hard))
        if s.pending.count > 40 { s.pending.removeFirst(s.pending.count - 40) }
        store(s)
        gauge(s)?.save()
    }

    /// 끝낸 뒤에 늦게 닿은 워치 눌림(끝내기 전에 누른 것). 웹이 그 산책에 넣었다고 알릴 때까지 몫에 더해 둔다.
    /// 웹이 아직 받지 않은 산책(기다리는 산책)이어도 횟수를 바꾸지 않고 아이디로 둔다: 웹이 산책만 먼저 받고 이 눌림은 나중에 가져갈 수 있어서다(아스트라 12/17 3차)
    static func lateTap(ws: Double, kind: String, id: String) {
        guard kind == "pee" || kind == "poop" else { return }   // 킁킁 횟수는 오늘 꾹게이지에 쓰지 않는다
        var s = load()
        guard let p = s.part, !p.wid.contains(id), !s.late.contains(where: { $0.id == id }),
              s.pending.contains(where: { CardMath.sameWalk($0.ws, ws) }) || p.tw.contains(where: { CardMath.sameWalk($0[0], ws) }) else { return }
        s.late.append(Late(id: id, ws: ws, kind: kind))
        if s.late.count > lateMax { s.late.removeFirst(s.late.count - lateMax) }
        store(s)
        if let g = gauge(s), g.save() { NativeStart.reloadWidget() }
    }

    /// 기록을 모두 지우거나 가져왔을 때. 앱이 새 기록으로 다시 보낼 때까지 링은 비운다
    static func clear() {
        if let f = file { try? FileManager.default.removeItem(at: f) }
        if TodayGauge.clear() { NativeStart.reloadWidget() }
    }
}
