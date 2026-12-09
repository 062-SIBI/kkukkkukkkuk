// 위젯에서 앱을 띄우지 않고 시작한 산책(12/4). 앱 화면(웹)이 열릴 때까지 아이폰 쪽에서 GPS를 기록하고 산책 카드를 띄운다.
// 웹이 열리면 consumeLaunch로 시작 시각과 점을 가져가 그 시각으로 산책을 이어 받고, nativeDone으로 여기 기록을 끝낸다.
// 위치가 '항상 허용'일 때만 시작한다(앱이 화면 없이 GPS를 새로 켜는 것은 이때만 된다).
// 점은 이 앱 안 파일(Application Support/nativewalk.json)에만 둔다. 폰 밖으로 보내지 않는다.
import CoreLocation
import Foundation
#if canImport(ActivityKit)
import ActivityKit
#endif

final class NativeWalk: NSObject, CLLocationManagerDelegate {
    static let shared = NativeWalk()

    private let lm = CLLocationManager()
    /// 시작 시각(ms). 0이면 걷는 중이 아니다
    private(set) var start: Double = 0
    /// [ms, 위도, 경도, 정확도m, 속도m/s(-1이면 모름)]
    private var pts: [[Double]] = []
    private var meters: Double = 0
    private var last: CLLocation?
    private var savedAt = Date.distantPast
    private var syncedAt = Date.distantPast
    private var session: AnyObject?
    private var setUp = false

    private static let needKey = "padd.nativeWalk.needAlways"
    /// 위젯 단추가 앱을 열어 산책을 시작하라고 했다(웹이 consumeLaunch로 가져가면 지운다, 메인 스레드)
    private var openStart = false
    static let startNote = Notification.Name("padd.walkcard.openStart")

    func takeOpenStart() -> Bool {
        let v = openStart
        openStart = false
        return v
    }
    private static let maxPts = 20000

    private var file: URL? {
        guard let d = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else { return nil }
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d.appendingPathComponent("nativewalk.json")
    }

    override private init() { super.init() }

    /// 앱이 켜질 때 한 번(AppDelegate, 메인 스레드). 위젯 단추가 부를 길을 열고, 걷던 기록이 있으면 이어 받는다
    func setup() {
        if setUp { return }
        setUp = true
        lm.delegate = self
        NativeStart.run = { await MainActor.run { NativeWalk.shared.begin() } }
        NativeStart.openStart = {
            NativeWalk.shared.openStart = true
            NotificationCenter.default.post(name: NativeWalk.startNote, object: nil)
        }
        if #available(iOS 17.0, *) { NativeStart.foreground = { ($0 as? StartWalkIntent)?.continueInApp() } }
        load()
        if start > 0 {
            // 5시간 넘은 기록은 버린다(웹의 '끝내지 않은 산책' 규칙과 같다)
            if Date().timeIntervalSince1970 * 1000 - start > 5 * 3600e3 { finish(start) } else { runGPS() }
        }
    }

    var always: Bool { lm.authorizationStatus == .authorizedAlways }

    /// 위젯 단추에서 왔는데 '항상 허용'이 아니어서 시작하지 못했다(웹이 한 번 가져가면 지운다)
    func takeNeedAlways() -> Bool {
        let v = UserDefaults.standard.bool(forKey: Self.needKey)
        if v { UserDefaults.standard.removeObject(forKey: Self.needKey) }
        return v
    }

    /// 웹의 '항상 허용으로 바꾸기'. always: 이미 됨, asked: 아이폰 권한 창을 띄움, settings: 창을 더 띄울 수 없어 설정으로 보내야 함
    func askAlways() -> String {
        switch lm.authorizationStatus {
        case .authorizedAlways:
            return "always"
        case .notDetermined:
            lm.requestAlwaysAuthorization()
            return "asked"
        case .authorizedWhenInUse:
            // 아이폰은 '항상'으로 올리는 창을 앱마다 한 번만 띄운다
            let k = "padd.nativeWalk.alwaysAsked"
            if UserDefaults.standard.bool(forKey: k) { return "settings" }
            UserDefaults.standard.set(true, forKey: k)
            lm.requestAlwaysAuthorization()
            return "asked"
        default:
            return "settings"
        }
    }

    /// 위젯 단추. 시작했거나 이미 걷는 중이면 참
    func begin() -> Bool {
        if start > 0 { return true }
        if cardWalking() { return true }   // 앱에서 이미 걷는 중(카드가 떠 있음)
        guard CLLocationManager.locationServicesEnabled(), always else {
            UserDefaults.standard.set(true, forKey: Self.needKey)
            print("[walkcard] native start: not always")
            return false
        }
        start = (Date().timeIntervalSince1970 * 1000).rounded()
        pts = []
        meters = 0
        last = nil
        save()
        runGPS()
        sync()
        return true
    }

    /// 웹이 가져갈 값
    func snapshot() -> [String: Any]? {
        guard start > 0 else { return nil }
        return ["start": start, "pts": pts]
    }

    /// 웹이 이어 받았거나 버렸다. 시작 시각이 다르면 아무것도 하지 않는다
    func finish(_ ws: Double) {
        guard start > 0, abs(ws - start) < 2000 else { return }
        lm.stopUpdatingLocation()
        if #available(iOS 17.0, *) { (session as? CLBackgroundActivitySession)?.invalidate() }
        session = nil
        start = 0
        pts = []
        meters = 0
        last = nil
        if let f = file { try? FileManager.default.removeItem(at: f) }
        NativeStart.reloadWidget()
    }

    private func runGPS() {
        lm.desiredAccuracy = kCLLocationAccuracyBest
        lm.distanceFilter = kCLDistanceFilterNone
        lm.activityType = .fitness
        lm.pausesLocationUpdatesAutomatically = false
        lm.allowsBackgroundLocationUpdates = true
        lm.showsBackgroundLocationIndicator = true
        if #available(iOS 17.0, *), session == nil { session = CLBackgroundActivitySession() }
        lm.startUpdatingLocation()
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard start > 0 else { return }
        // 웹이 끝내 이어 받지 않으면(앱을 안 열었거나 등록 전) 5시간 뒤 스스로 끝낸다(GPS가 내내 켜져 있지 않게)
        if Date().timeIntervalSince1970 * 1000 - start > 5 * 3600e3 { finish(start); return }
        for l in locations {
            let t = (l.timestamp.timeIntervalSince1970 * 1000).rounded()
            if t < start - 60000 { continue }
            if pts.count < Self.maxPts {
                pts.append([t, (l.coordinate.latitude * 1e6).rounded() / 1e6, (l.coordinate.longitude * 1e6).rounded() / 1e6,
                            l.horizontalAccuracy.rounded(), l.speed >= 0 ? (l.speed * 10).rounded() / 10 : -1])
            }
            // 카드에 보일 거리만 대강 센다(웹이 이어 받을 때 자기 계산으로 다시 센다)
            if l.horizontalAccuracy > 0 && l.horizontalAccuracy <= 60 {
                if let p = last {
                    let d = l.distance(from: p)
                    if d >= 3 && d < 200 { meters += d; last = l } else if d >= 200 { last = l }
                } else { last = l }
            }
        }
        let now = Date()
        if now.timeIntervalSince(savedAt) > 10 { save() }
        if now.timeIntervalSince(syncedAt) > 15 { sync() }
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        print("[walkcard] native gps error \(error)")
    }

    private func sync() {
        syncedAt = Date()
        let u = WalkCardUpdate(walking: true, startedAt: start, km: meters / 1000, pee: 0, poop: 0, sniff: 0, ring: -1,
                               look: nil, taken: [], end: nil)
        if #available(iOS 16.2, *) { WalkCardController.shared.sync(u) }
        WatchLink.shared.send(u)
    }

    private func cardWalking() -> Bool {
        #if canImport(ActivityKit)
        if #available(iOS 16.2, *) {
            return Activity<WalkActivityAttributes>.activities.contains {
                ($0.activityState == .active || $0.activityState == .stale) && !$0.content.state.ended
            }
        }
        #endif
        return false
    }

    private func save() {
        savedAt = Date()
        guard let f = file else { return }
        let o: [String: Any] = ["start": start, "meters": meters, "pts": pts]
        if let d = try? JSONSerialization.data(withJSONObject: o) {
            try? d.write(to: f, options: .atomic)
            // 걸은 길은 아이클라우드 백업에도 넣지 않는다(폰 밖으로 보내지 않음, 12/9)
            var u = f
            var v = URLResourceValues()
            v.isExcludedFromBackup = true
            try? u.setResourceValues(v)
        }
    }

    private func load() {
        guard let f = file, let d = try? Data(contentsOf: f),
              let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
              let s = o["start"] as? Double, s > 0 else { return }
        start = s
        meters = o["meters"] as? Double ?? 0
        pts = (o["pts"] as? [[Double]]) ?? []
    }
}
