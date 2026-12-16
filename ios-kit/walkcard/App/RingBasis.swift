// 06 12/16 "폰에서 앱을 켜야만 워치에 링이 보여요": 앱 화면(웹)이 아직 이어 받지 않은 산책(워치나 위젯에서 시작)도
// 산책 카드와 같은 꾹꾹이 링을 보인다. 웹이 걷는 중이 아닐 때 보낸 시간대별 평소 기준(baseline)과 오늘, 내일의 힘든 시간대 등급으로
// 웹 gaugeDetail과 같은 식을 셈한다. 거리와 멈춘 시간은 NativeWalk가 대강 센 값이라, 웹이 이어 받으면 웹이 센 값으로 바뀐다.
// 기준은 이 앱 안 파일(Application Support/ringbasis.json)에만 둔다. 숫자만 있고 위치나 기록은 없다.
import Foundation

struct RingBasis: Codable, Equatable {
    struct Slot: Codable, Equatable {
        /// 평소 거리(m)
        let dist: Double
        /// 평소 꾹 횟수
        let kkuk: Double
        /// 평소 멈춘 시간(ms, 웹의 w.sniff)
        let sniff: Double
        /// 똥을 셈에 넣는가(배변 습관)
        let poop: Bool
        /// 몸무게 공식이 차지하는 몫(0~1). 0.01보다 크면 평소보다 더 걸어도 100%까지만 친다
        let prov: Double
    }
    struct Hard: Codable, Equatable {
        /// 새벽 4시에 바뀌는 날짜(yyyymmdd, 웹 dayOf)
        let day: Int
        /// 아침, 낮, 저녁 등급(0 보통, 1 짧게, 2 쉬만)
        let lv: [Int]
    }
    let slots: [String: Slot]
    let hard: [Hard]

    static let slotNames = ["morning", "day", "evening"]

    /// 웹 Date와 같은 양력(사용자가 다른 달력을 골라도 날짜를 웹과 같게 센다). 시간대는 폰 설정 그대로
    private static var greg: Calendar { var c = Calendar(identifier: .gregorian); c.timeZone = .current; return c }

    /// 웹 slotOf와 같다: 4~11시 아침, 11~17시 낮, 그 밖은 저녁
    static func slot(_ t: Double) -> String {
        let h = greg.component(.hour, from: Date(timeIntervalSince1970: t / 1000))
        return (h >= 4 && h < 11) ? "morning" : ((h >= 11 && h < 17) ? "day" : "evening")
    }

    /// 웹 dayOf와 같다: 새벽 4시에 바뀌는 날짜
    static func day(_ t: Double) -> Int {
        let c = greg.dateComponents([.year, .month, .day], from: Date(timeIntervalSince1970: t / 1000 - 4 * 3600))
        return (c.year ?? 0) * 10000 + (c.month ?? 0) * 100 + (c.day ?? 0)
    }

    /// 꾹꾹이 링(0~1). 웹 gaugeDetail의 점수/100과 같은 식. 그 시간대 기준이 없으면 nil
    func ring(ws: Double, meters: Double, stillMs: Double, pee: Int, poop: Int) -> Double? {
        let sl = Self.slot(ws)
        guard let b = slots[sl], let i = Self.slotNames.firstIndex(of: sl) else { return nil }
        let dk = Self.day(ws)
        var hl = 0
        if let h = hard.first(where: { $0.day == dk }), h.lv.indices.contains(i) { hl = h.lv[i] }
        if hl != 1 && hl != 2 { hl = 0 }
        let capP = b.prov > 0.01 ? 1.0 : 1.2
        // 힘든 시간대 등급 1(짧게)은 값을 2배로 쳐 준다(웹 HARD_F[1] = 0.5)
        func part(_ v: Double, _ cap: Double) -> Double { min(cap, hl == 1 ? v / 0.5 : v) }
        var parts = [part(Double(pee) / b.kkuk, 1), part(stillMs / b.sniff, capP), part(meters / b.dist, capP)]
        if b.poop { parts.append(poop > 0 ? 1 : 0) }
        var sc = (parts.reduce(0, +) / Double(parts.count) * 100).rounded()
        if hl == 2 && (pee > 0 || poop > 0) { sc = 100 }   // 쉬만 등급은 꾹이나 똥이 있으면 다 찬다
        return max(0, min(100, sc)) / 100
    }

    // MARK: 저장

    private static let lock = NSLock()
    private static var cached: RingBasis?
    private static var loaded = false

    private static var file: URL? {
        guard let d = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else { return nil }
        return d.appendingPathComponent("ringbasis.json")
    }

    /// 남겨 둔 기준. 아직 없거나(새 판을 깐 뒤 앱을 열기 전) 잠겨서 못 읽으면 nil
    static func current() -> RingBasis? {
        lock.lock()
        defer { lock.unlock() }
        if !loaded, let f = file {
            do {
                cached = try JSONDecoder().decode(RingBasis.self, from: Data(contentsOf: f))
                loaded = true
            } catch let e as CocoaError where e.code == .fileReadNoSuchFile {
                loaded = true
            } catch {
                // 잠긴 폰(처음 잠금 해제 전)이면 다음에 다시 읽는다
            }
        }
        return cached
    }

    /// 남겼으면(또는 이미 같은 값이 있으면) 참
    @discardableResult func save() -> Bool {
        guard let f = Self.file else { return false }
        Self.lock.lock()
        defer { Self.lock.unlock() }
        if Self.loaded && Self.cached == self { return true }
        try? FileManager.default.createDirectory(at: f.deletingLastPathComponent(), withIntermediateDirectories: true)
        guard let d = try? JSONEncoder().encode(self),
              (try? d.write(to: f, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])) != nil else {
            print("[walkcard] ring basis write failed")
            return false
        }
        var u = f
        var v = URLResourceValues()
        v.isExcludedFromBackup = true
        try? u.setResourceValues(v)
        Self.cached = self
        Self.loaded = true
        return true
    }

    /// 기록을 모두 지우거나 가져왔을 때. 다음 기준이 올 때까지 링은 점선이다
    static func clear() {
        lock.lock()
        defer { lock.unlock() }
        if let f = file { try? FileManager.default.removeItem(at: f) }
        cached = nil
        loaded = true
    }
}

extension RingBasis {
    private static func num(_ v: Any?) -> Double? {
        // 참, 거짓은 숫자로 받지 않는다(NSNumber로 오면 1, 0이 되므로 따로 거른다)
        if let n = v as? NSNumber { return CFGetTypeID(n) == CFBooleanGetTypeID() ? nil : n.doubleValue }
        if let d = v as? Double { return d }
        if let i = v as? Int { return Double(i) }
        return nil
    }

    /// 웹이 PaddWidget.update로 보낸 basis. 모양이 틀리거나 값이 이상하면 nil(남겨 둔 기준을 바꾸지 않는다)
    init?(js o: [String: Any]) {
        guard let s = o["slots"] as? [String: Any], let h = o["hard"] as? [Any], !h.isEmpty else { return nil }
        var slots: [String: Slot] = [:]
        for name in Self.slotNames {
            guard let v = s[name] as? [String: Any],
                  let dist = Self.num(v["dist"]), let kkuk = Self.num(v["kkuk"]),
                  let sniff = Self.num(v["sniff"]), let prov = Self.num(v["prov"]),
                  dist.isFinite, kkuk.isFinite, sniff.isFinite, prov.isFinite,
                  dist > 0, kkuk > 0, sniff > 0, prov >= 0, prov <= 1 else { return nil }
            // 참, 거짓은 WebKit이 NSNumber로 넘기므로 숫자 0, 1과 가르지 않는다(웹은 늘 참, 거짓을 보낸다)
            guard let poop = v["poop"] as? Bool else { return nil }
            slots[name] = Slot(dist: dist, kkuk: kkuk, sniff: sniff, poop: poop, prov: prov)
        }
        // 하나라도 모양이 틀리면 통째로 받지 않는다(남겨 둔 기준을 그대로 둔다)
        var hard: [Hard] = []
        for item in h {
            guard let x = item as? [String: Any], let day = Self.num(x["day"]), day.isFinite, day > 0, day < 1e9,
                  let lv = x["lv"] as? [Any], lv.count == Self.slotNames.count else { return nil }
            // 등급은 0, 1, 2만 받는다(웹 hardOk와 같다. 그 밖의 값이 하나라도 있으면 통째로 받지 않는다)
            var levels: [Int] = []
            for v in lv {
                guard let n = Self.num(v), n == 0 || n == 1 || n == 2 else { return nil }
                levels.append(Int(n))
            }
            hard.append(Hard(day: Int(day), lv: levels))
        }
        self.init(slots: slots, hard: hard)
    }
}
