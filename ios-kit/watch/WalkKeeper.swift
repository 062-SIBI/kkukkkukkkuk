// 산책 중 워치 화면을 꾹꾹이로 둔다(12/14, 06 "산책 시작 후 끝날 때까지 꾹꾹이 화면 유지").
// 걷기 운동 세션을 열어 두면 워치OS가 이 앱을 앞에 둔다. 손목을 들면 다른 앱(재생 화면 등) 대신 꾹꾹이가 보인다.
// 꾹꾹이는 건강 앱에 운동 기록을 남기지 않는다: 운동 기록 빌더를 쓰지 않고 세션만 열었다 닫는다. 건강 데이터도 읽지 않는다.
// 애플은 세션을 열려면 '운동' 쓰기 권한을 요구한다. 처음 산책 때 한 번 묻고, 거절하면 세션 없이 예전처럼 돈다.
// 운동 세션은 앱이 앞에 있을 때만 열 수 있어서, 워치 앱이 앞에 있을 때(켰을 때, 돌아왔을 때, 앞에서 산책 상태를 받을 때) 연다.
// 폰 소식이 끊겨도 세션이 끝없이 돌지 않게 산책 시작에서 5시간이 지나면 닫는다(앱도 5시간 지난 산책은 끝낸다).
// 다른 운동 앱이 세션을 가져가면 그 산책에서는 다시 열지 않는다(사용자가 고른 다른 운동을 끊지 않게). 권한은 앱을 켤 때마다 한 번까지만 묻는다.
import Foundation
import HealthKit
import WatchKit

@MainActor
final class WalkKeeper: NSObject, HKWorkoutSessionDelegate {
    static let shared = WalkKeeper()

    private let store = HKHealthStore()
    private var session: HKWorkoutSession?
    /// 지금 열어 두어야 하는지. 권한 답이 늦게 와도 그사이 산책이 끝났으면 열지 않는다
    private var want = false
    private var ws: Double = 0
    private var asking = false
    private var asked = false
    /// 다른 운동에 세션을 내준 산책(이 산책에서는 다시 열지 않는다). 워치 앱이 다시 켜져도 기억한다
    private var yielded: Double {
        get { UserDefaults.standard.double(forKey: "kk.keep.yielded") }
        set { UserDefaults.standard.set(newValue, forKey: "kk.keep.yielded") }
    }
    private static let limit: Double = 5 * 3600 * 1000

    /// 산책 상태가 바뀌었거나 앱이 앞으로 왔을 때 부른다. ws는 산책 시작 시각(ms)
    func sync(walking: Bool, ws: Double) {
        #if targetEnvironment(simulator)
        if UserDefaults.standard.string(forKey: "kkSnap") != nil { return }   // 그림 확인용(snap-1214): 건강 권한 창을 띄우지 않는다
        #endif
        let fresh = walking && ws > 0 && Date().timeIntervalSince1970 * 1000 - ws < Self.limit
        if fresh && ws != self.ws { stop() }   // 다른 산책이면 새로 연다
        want = fresh
        self.ws = fresh ? ws : 0
        if fresh { start() } else { stop() }
    }

    private func start() {
        guard session == nil, !asking, ws != yielded, HKHealthStore.isHealthDataAvailable(),
              WKApplication.shared().applicationState == .active else { return }
        let type = HKObjectType.workoutType()
        switch store.authorizationStatus(for: type) {
        case .sharingAuthorized:
            open()
        case .notDetermined:
            guard !asked else { return }
            asked = true
            asking = true
            store.requestAuthorization(toShare: [type], read: []) { _, _ in
                Task { @MainActor in
                    let k = WalkKeeper.shared
                    k.asking = false
                    if k.want, k.store.authorizationStatus(for: type) == .sharingAuthorized { k.start() }
                }
            }
        default:
            break   // 거절: 화면 유지만 빠지고 기록은 그대로
        }
    }

    private func open() {
        guard session == nil, want else { return }
        let c = HKWorkoutConfiguration()
        c.activityType = .walking
        c.locationType = .outdoor
        do {
            let s = try HKWorkoutSession(healthStore: store, configuration: c)
            s.delegate = self
            session = s
            s.startActivity(with: Date())
            let left = max(0, ws + Self.limit - Date().timeIntervalSince1970 * 1000) / 1000
            Task { @MainActor [weak s] in
                try? await Task.sleep(nanoseconds: UInt64(left * 1_000_000_000))
                let k = WalkKeeper.shared
                if let s = s, k.session === s { k.want = false; k.stop() }
            }
            print("[keep] workout on")
        } catch {
            print("[keep] workout failed: \(error)")
        }
    }

    private func stop() {
        guard let s = session else { return }
        session = nil
        s.end()   // 빌더가 없으니 꾹꾹이가 건강 앱에 운동 기록을 남기지 않는다
        print("[keep] workout off")
    }

    nonisolated func workoutSession(_ workoutSession: HKWorkoutSession, didChangeTo toState: HKWorkoutSessionState,
                                    from fromState: HKWorkoutSessionState, date: Date) {
        guard toState == .ended else { return }
        Task { @MainActor in WalkKeeper.shared.lost(workoutSession) }
    }

    nonisolated func workoutSession(_ workoutSession: HKWorkoutSession, didFailWithError error: Error) {
        print("[keep] workout error: \(error)")
        Task { @MainActor in WalkKeeper.shared.lost(workoutSession) }
    }

    /// 우리가 닫지 않았는데 세션이 끝났다(다른 운동 앱이 가져감, 시스템 오류). 이 산책에서는 다시 열지 않는다
    private func lost(_ s: HKWorkoutSession) {
        guard session === s else { return }   // stop()으로 닫은 세션은 이미 session이 비어 있다
        session = nil
        yielded = ws
        print("[keep] workout lost")
    }
}
