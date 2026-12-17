// 위젯에서 앱을 띄우지 않고 시작한 산책(12/4). 앱 화면(웹)이 열릴 때까지 아이폰 쪽에서 GPS를 기록하고 산책 카드를 띄운다.
// 웹이 열리면 consumeLaunch로 시작 시각과 점을 가져가 그 시각으로 산책을 이어 받고, nativeDone으로 여기 기록을 끝낸다.
// 위치가 '항상 허용'일 때만 시작한다(앱이 화면 없이 GPS를 새로 켜는 것은 이때만 된다).
// 점은 이 앱 안 파일(Application Support/nativewalk.json)에만 둔다. 폰 밖으로 보내지 않는다.
import CoreLocation
import Foundation
import UIKit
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
    /// 06 12/16: 멈춘 시간(ms). 앱 화면 없이 걷는 동안 링의 킁킁 몫을 셈한다(RingBasis)
    private var stillMs: Double = 0
    /// 마지막으로 받아들인 점의 시각(ms)
    private var lastFix: Double = 0
    private var stillAnc: CLLocation?   // 멈춘 시간을 세는 기준점(웹 W.anc처럼 5m 벗어나면 옮김)
    private var last: CLLocation?
    private var savedAt = Date.distantPast
    private var syncedAt = Date.distantPast
    private var session: AnyObject?
    private var setUp = false
    private(set) var ready = false

    /// 위젯 단추가 앱을 열어 산책을 시작하라고 했다(웹이 consumeLaunch로 가져가면 지운다, 메인 스레드)
    private var openStart = false
    static let startNote = Notification.Name("padd.walkcard.openStart")
    static let changed = Notification.Name("padd.walkcard.changed")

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
        NativeStart.stop = { await WatchLink.shared.stop($0) }
        NativeStart.run = { await WatchLink.shared.begin() }
        NativeStart.openStart = {
            NativeWalk.shared.openStart = true
            NotificationCenter.default.post(name: NativeWalk.startNote, object: nil)
        }
        if #available(iOS 17.0, *) { NativeStart.foreground = { ($0 as? StartWalkIntent)?.continueInApp() } }
        for name in [UIApplication.protectedDataDidBecomeAvailableNotification, UIApplication.didBecomeActiveNotification] {
            NotificationCenter.default.addObserver(self, selector: #selector(recover(_:)), name: name, object: nil)
        }
        // 06 12/17 "워치에서 끝내도 위젯이 계속 산책 중": 앱이 앞에 있을 때 위젯을 다시 그리는 것은 하루 다시 그리기 한도에서 빠진다(애플 문서).
        // 앱이 앞에 오면 한 번 다시 그려, 뒤에서 한도에 걸려 놓친 끝 모습과 오늘 꾹게이지를 바로 맞춘다. 뒤에서는 거리와 횟수만 바뀐 다시 그리기를 줄인다(NativeStart.reloadIfChanged)
        _ = NotificationCenter.default.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main) { _ in
            NativeStart.appActive = true
            NativeStart.reloadWidget()
        }
        _ = NotificationCenter.default.addObserver(forName: UIApplication.willResignActiveNotification, object: nil, queue: .main) { _ in
            NativeStart.appActive = false
        }
        NativeStart.appActive = UIApplication.shared.applicationState == .active
        recover()
    }

    @objc private func recover(_ notification: Notification? = nil) {
        guard !ready, UIApplication.shared.isProtectedDataAvailable || PaddWidgetPlugin.canReadRecords,
              let queue = TapQueue.shared.pending(), load() else { return }
        ready = true
        WatchLink.shared.recover()
        NativeStart.bump = { WatchLink.shared.bump($0, $1, $2) }
        if start > 0 {
            // 5시간 넘은 기록은 버린다(웹의 '끝내지 않은 산책' 규칙과 같다)
            if Date().timeIntervalSince1970 * 1000 - start > 5 * 3600e3 ||
                queue.contains(where: { $0.type == "end" && $0.ws == self.start }) {
                finish(start)
            } else { if always { runGPS() }; sync() }
        }
        NotificationCenter.default.post(name: Self.changed, object: nil)
    }

    var always: Bool { lm.authorizationStatus == .authorizedAlways }
    var whenInUse: Bool { lm.authorizationStatus == .authorizedWhenInUse }

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        guard ready else { return }
        let allowed = always
        CardChain.shared.run {
            guard var d = WalkDisplay.read(), d.background != allowed else { return }
            d.background = allowed
            d.save()
            NativeStart.reloadWidget()
        }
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
    func begin(watch: Bool = false) -> Bool {
        guard ready else { return false }
        if start > 0 { return true }
        if cardWalking() { return true }   // 앱에서 이미 걷는 중(카드가 떠 있음)
        guard watch || (CLLocationManager.locationServicesEnabled() && always) else {
            print("[walkcard] native start: not always")
            return false
        }
        start = (Date().timeIntervalSince1970 * 1000).rounded()
        pts = []
        meters = 0
        stillMs = 0
        lastFix = 0
        stillAnc = nil
        last = nil
        guard save() else { start = 0; return false }
        if always { runGPS() }  // 사용 중 허용이면 워치에서 시간과 횟수를 먼저 남기고, 앱이 보일 때부터 위치를 받는다
        sync()
        NotificationCenter.default.post(name: Self.changed, object: nil)
        return true
    }

    /// 워치, 잠금 화면 카드, 위젯의 끝내기: 끝 눌림(그때까지의 점과 함께)만 남긴다. GPS와 이 기록은 ended까지 그대로 둔다
    /// (06 12/17: 끝 모습을 남기기 전에 GPS를 끄면 뒤에 있던 앱이 바로 멈출 수 있다)
    func markEnd(_ ws: Double, at: Date) -> Bool {
        guard ready, start == 0 || CardMath.sameWalk(ws, start) else { return false }
        return TapQueue.shared.stop(ws, at: at, pts: start > 0 ? pts : nil)
    }

    /// 끝 모습을 남긴 뒤 아이폰 쪽 기록을 닫는다. 위젯은 끝 모습을 남길 때 이미 다시 그렸으므로 여기서는 그리지 않는다
    func ended(_ ws: Double) {
        finish(ws, reload: false)
        NotificationCenter.default.post(name: Self.changed, object: nil)
    }

    /// 웹이 가져갈 값
    func snapshot() -> [String: Any]? {
        guard start > 0 else { return nil }
        return ["start": start, "pts": pts]
    }

    /// 이 산책을 아이폰이 기록하는 중이면 멈춘 시간(ms). 앱 화면이 이어 받았거나 다른 산책이면 nil(메인 스레드)
    func stillFor(_ ws: Double) -> Double? {
        guard start > 0, CardMath.sameWalk(ws, start) else { return nil }
        return stillMs
    }

    /// 웹이 이어 받았거나 버렸다. 시작 시각이 다르면 아무것도 하지 않는다
    func finish(_ ws: Double, reload: Bool = true) {
        guard start > 0, CardMath.sameWalk(ws, start) else { return }
        lm.stopUpdatingLocation()
        if #available(iOS 17.0, *) { (session as? CLBackgroundActivitySession)?.invalidate() }
        session = nil
        start = 0
        pts = []
        meters = 0
        stillMs = 0
        lastFix = 0
        stillAnc = nil
        last = nil
        if let f = file { try? FileManager.default.removeItem(at: f) }
        if reload { NativeStart.reloadWidget() }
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
            // 순서가 뒤바뀐 점(앞서 받은 점보다 이른 시각)은 거리와 멈춘 시간 모두에서 보지 않는다(웹 gpsFix와 같다)
            if l.horizontalAccuracy > 0 && l.horizontalAccuracy <= 60 && (lastFix == 0 || t >= lastFix) {
                if let p = last {
                    let d = l.distance(from: p)
                    if d >= 3 && d < 200 { meters += d; last = l } else if d >= 200 { last = l }
                } else { last = l }
                // 06 12/16: 멈춘 시간도 대강 센다(웹 gpsFix의 킁킁 시간 규칙, 기준점도 웹처럼 따로 5m): 속도가 있으면 0.35m/s 미만,
                // 없으면 기준점에서 6초 넘게 5m를 못 벗어났을 때. 점 사이는 20초까지만, 45초 넘게 끊겼으면 세지 않고 기준점을 새로 잡는다.
                // 순서가 뒤바뀐 점은 보지 않는다. 튀는 점 거르기(웹 jumpCheck)는 하지 않는다: 웹이 이어 받으면 웹 값으로 바뀐다
                if lastFix == 0 { lastFix = t; stillAnc = l }
                else {
                    var moved = false
                    if t - lastFix > 45000 { moved = true }
                    else {
                        if let a = stillAnc { moved = l.distance(from: a) >= 5 } else { moved = true }
                        let ancT = ((stillAnc?.timestamp.timeIntervalSince1970 ?? 0) * 1000).rounded()   // t처럼 ms로 반올림(웹은 반올림한 시각끼리 견준다)
                        let still = l.speed >= 0 ? l.speed < 0.35 : (!moved && stillAnc != nil && t - ancT > 6000)
                        if still { stillMs += min(t - lastFix, 20000) }
                    }
                    lastFix = t
                    if moved { stillAnc = l }
                }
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

    @discardableResult private func save() -> Bool {
        savedAt = Date()
        guard let f = file else { return false }
        let o: [String: Any] = ["start": start, "meters": meters, "still": stillMs, "pts": pts]
        if let d = try? JSONSerialization.data(withJSONObject: o) {
            guard (try? d.write(to: f, options: .atomic)) != nil else { return false }
            // 걸은 길은 아이클라우드 백업에도 넣지 않는다(폰 밖으로 보내지 않음, 12/9)
            var u = f
            var v = URLResourceValues()
            v.isExcludedFromBackup = true
            try? u.setResourceValues(v)
            return true
        }
        return false
    }

    private func load() -> Bool {
        guard let f = file else { return false }
        let d: Data
        do { d = try Data(contentsOf: f) }
        catch let e as CocoaError where e.code == .fileReadNoSuchFile { return true }
        catch { return false }
        guard let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
              let s = o["start"] as? Double, s > 0 else { return TapQueue.quarantine(f) }
        start = s
        meters = o["meters"] as? Double ?? 0
        stillMs = o["still"] as? Double ?? 0
        pts = (o["pts"] as? [[Double]]) ?? []
        return true
    }
}
