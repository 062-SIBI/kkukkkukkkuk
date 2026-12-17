// 06 12/17 "산책이 끝나면 어디서 끝냈든(워치, 위젯, 앱) 게이지가 바로": 홈 위젯과 잠금 화면 링에 보일 오늘 꾹게이지.
// 앱 홈 카드의 '오늘 꾹게이지'(웹 dayScore)와 같은 값이다. 앱이 셈해 남기고(DayRing), 위젯은 읽기만 한다.
// 앱 그룹에 날짜와 점수만 둔다(위치, 기록, 계정은 넣지 않는다).
import Foundation

struct TodayGauge: Codable, Equatable {
    /// 새벽 4시에 바뀌는 날짜(yyyymmdd, 웹 dayOf)
    let day: Int
    /// 0~100. 그날 산책이 없으면 -1
    let score: Double

    private static var file: URL? {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: "group.app.padd.walk")?.appendingPathComponent("today.json")
    }

    /// 웹 Date와 같은 양력(사용자가 다른 달력을 골라도 날짜를 웹과 같게 센다). 시간대는 폰 설정 그대로
    static var greg: Calendar { var c = Calendar(identifier: .gregorian); c.timeZone = .current; return c }

    /// 웹 dayOf와 같다: 새벽 4시에 바뀌는 날짜. t는 ms
    static func dayKey(_ t: Double) -> Int {
        let c = greg.dateComponents([.year, .month, .day], from: Date(timeIntervalSince1970: t / 1000 - 4 * 3600))
        return (c.year ?? 0) * 10000 + (c.month ?? 0) * 100 + (c.day ?? 0)
    }

    /// 그 날짜(yyyymmdd)의 새벽 4시(ms). 웹 dayStart와 같다
    static func dayStartMs(_ k: Int) -> Double {
        var c = DateComponents()
        c.year = k / 10000
        c.month = (k / 100) % 100
        c.day = k % 100
        c.hour = 4
        return (greg.date(from: c)?.timeIntervalSince1970 ?? 0) * 1000
    }

    /// 다음 새벽 4시(이 시각에 오늘 꾹게이지가 비워진다)
    static func nextDayStart(after d: Date) -> Date {
        let cal = greg
        let four = cal.date(bySettingHour: 4, minute: 0, second: 0, of: d) ?? d
        return four > d ? four : (cal.date(byAdding: .day, value: 1, to: four) ?? d.addingTimeInterval(86400))
    }

    static func read() -> TodayGauge? {
        guard let url = file, let d = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(Self.self, from: d)
    }

    /// 그 시각에 보일 링 값(0~1). 그날 값이 아니거나 그날 산책이 없으면 nil(회색 빈 링)
    func ring(at d: Date) -> Double? {
        guard score >= 0, Self.dayKey(d.timeIntervalSince1970 * 1000) == day else { return nil }
        return max(0, min(100, score)) / 100
    }

    /// 남긴 값이 바뀌었으면 참(위젯을 다시 그릴지 정한다)
    @discardableResult func save() -> Bool {
        guard var url = Self.file else { return false }
        if Self.read() == self { return false }
        do {
            try JSONEncoder().encode(self).write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
            var v = URLResourceValues()
            v.isExcludedFromBackup = true
            try? url.setResourceValues(v)
            return true
        } catch {
            print("[walkcard] today gauge write failed")
            return false
        }
    }

    /// 지웠으면 참
    @discardableResult static func clear() -> Bool {
        guard let url = file, FileManager.default.fileExists(atPath: url.path) else { return false }
        return (try? FileManager.default.removeItem(at: url)) != nil
    }
}
