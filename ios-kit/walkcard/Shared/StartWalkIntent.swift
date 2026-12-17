// 홈 화면 위젯의 '산책 시작' 단추(12/4, 06 "위젯에서 앱을 열지 않고 시작"). 앱 프로세스에서 돈다(LiveActivityIntent).
// 실제 시작은 앱 쪽 NativeWalk가 맡는다: 위치가 '항상 허용'이면 앱을 띄우지 않고 GPS 기록과 산책 카드를 시작한다.
// 위젯 익스텐션에는 NativeWalk가 없으므로 앱이 켜질 때(AppDelegate) NativeStart.run을 채운다.
// '항상 허용'이 아니면 앱을 열어 시작한다(12/9 06 "눌러도 반응이 없으면 안 됨"): 인텐트가 앱 앞으로 이어 가기를 청하고,
// 앱이 앞에 오면 위젯 주소(kkukkkukkkuk://walk/start)로 연 것과 같이 웹에 '시작'을 알린다(NativeStart.openStart).
import Foundation
#if canImport(WidgetKit)
import WidgetKit
#endif

// 앱만 CardChain 안에서 쓴다. 앱 그룹에는 위치, 경로, 계정, 눌림 목록을 넣지 않는다.
struct WalkDisplay: Codable {
    var ws: Double, km: Double, ring: Double, counts: CardCounts
    var end: Double?, look: DogLook?
    var at = Date()
    var background = false
    var resumedAt: Double?
    /// 06 12/16: 앱 화면이 이어 받기 전의 산책이라 아이폰이 링을 셈했다(RingBasis). 기록이 늘 때 같은 식으로 다시 셈한다
    var nativeRing: Bool?
    /// 그때 아이폰이 센 멈춘 시간(ms, 링의 킁킁 몫)
    var still: Double?
    /// 12/17 아스트라: 웹이 걷는 중에 보낸 반올림하지 않은 거리(m), 그날 힘든 시간대 등급, 이 산책의 꼬리표. 끝낼 때 오늘 꾹게이지 어림에 쓴다
    var dm: Double?
    var lv: [Int]?
    var wh: Int?
    var walking: Bool { ws > 0 && end == nil }
    var lifetime: TimeInterval { background ? 1800 : 5 * 3600 }
    static var appFile: URL? // 앱에서만 설정한다. 위젯은 그룹이 없으면 카드로 돌아간다.
    private static var file: URL? {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: "group.app.padd.walk")?.appendingPathComponent("walk.json") ?? appFile
    }
    static func read() -> Self? {
        guard let url = file else { return nil }
        return try? JSONDecoder().decode(Self.self, from: Data(contentsOf: url))
    }
    func save() {
        guard var url = Self.file else { return }
        do {
            try JSONEncoder().encode(self).write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
            var v = URLResourceValues()
            v.isExcludedFromBackup = true
            try url.setResourceValues(v)
        } catch { print("[walkcard] display write failed") }
    }
}

enum NativeStart {
    static var stop: ((Double) async -> Bool)?
    static var bump: ((Double, String, Int) -> Void)?
    /// 앱 프로세스에서만 채워진다. 시작했거나 이미 걷는 중이면 참
    static var run: (() async -> Bool)?
    /// 앱 프로세스에서만 채워진다. 앱이 앞에 왔을 때 위젯 주소로 연 것처럼 웹에 산책 시작을 알린다
    static var openStart: (() -> Void)?
    /// 앱 프로세스에서만 채워진다. 앞으로 이어 가기를 청하는 오류를 만든다(ForegroundContinuableIntent는 위젯 익스텐션에서 쓸 수 없어 앱 쪽 파일에 둔다)
    static var foreground: ((Any) -> Error?)?
    /// 위젯 종류 이름(WalkStartWidget.kind와 같아야 한다)
    static let widgetKind = "WalkStart"

    static func reloadWidget() {
        #if canImport(WidgetKit)
        WidgetCenter.shared.reloadTimelines(ofKind: widgetKind)
        #endif
    }

    /// 산책 카드 값이 바뀌었을 때 위젯을 다시 그리게 한다. 끝남과 링 모양(점선인지)이 바뀌면 늘 바로.
    /// 앱이 앞에 있으면 횟수는 바로, 거리와 링 값은 5분에 한 번까지.
    /// 06 12/17 "워치에서 끝내도 위젯이 계속 산책 중": 앱이 뒤에 있을 때 다시 그리기는 하루 한도(40~70번쯤, 애플 문서)에서 빠진다.
    /// 걷는 동안 다 써 버리면 끝 모습이 무시될 수 있어, 뒤에서는 횟수, 거리, 링 값만 바뀐 다시 그리기를 10분에 한 번까지로 줄인다
    /// (위젯 단추로 누른 것은 RecordTapIntent가 따로 다시 그리고, 잠금 화면 카드와 워치는 바로 바뀐다)
    private static var lastKey = ""
    private static var lastCounts = ""
    private static var lastSoft = ""
    private static var lastAt = Date.distantPast
    private static var active = false
    private static let lock = NSLock()

    /// 앱이 앞에 있는가(앱 프로세스에서 NativeWalk가 채운다. 위젯 익스텐션에서는 늘 거짓)
    static var appActive: Bool {
        get { lock.lock(); defer { lock.unlock() }; return active }
        set { lock.lock(); active = newValue; lock.unlock() }
    }

    static func reloadIfChanged(pee: Int, poop: Int, sniff: Int, ended: Bool, ring: Double, km: Double) {
        let key = "\(ended),\(ring < 0)"
        let counts = "\(pee),\(poop),\(sniff)"
        let soft = String(format: "%.1f,%.2f", km, ring)
        lock.lock()
        let now = Date(), gap = now.timeIntervalSince(lastAt)
        var go = key != lastKey
        // 끝 모습은 거의 바뀌지 않는다. 바뀌면(앱 화면이 끝낸 산책을 받아 거리와 링을 고침) 바로 다시 그린다(12/17 아스트라)
        if !go && ended && (counts != lastCounts || soft != lastSoft) { go = true }
        if !go && counts != lastCounts { go = active || gap >= 600 }
        if !go && soft != lastSoft { go = gap >= (active ? 300 : 600) }
        if go { lastKey = key; lastCounts = counts; lastSoft = soft; lastAt = now }
        lock.unlock()
        if go { reloadWidget() }
    }
}

#if canImport(ActivityKit) && canImport(AppIntents)
import AppIntents

@available(iOS 17.0, *)
struct EndWalkIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "산책 끝내기"
    static let isDiscoverable = false
    @Parameter(title: "산책 시작") var walkStart: Double
    init() {}
    init(_ ws: Double) { walkStart = ws }
    func perform() async throws -> some IntentResult {
        _ = await NativeStart.stop?(walkStart)
        NativeStart.reloadWidget()
        return .result()
    }
}

@available(iOS 17.0, *)
struct StartWalkIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "산책 시작"
    static let isDiscoverable: Bool = false

    init() {}

    func perform() async throws -> some IntentResult {
        let ok = await NativeStart.run?() ?? false
        print("[walkcard] widget start \(ok)")
        NativeStart.reloadWidget()
        if !ok {
            // '항상 허용'이 아니라 뒤에서 시작하지 못했다: 앱을 열어 시작한다
            if let e = NativeStart.foreground?(self) { throw e }
            await MainActor.run { NativeStart.openStart?() }   // 이어 가기를 못 청하면 다음에 앱을 열 때 시작한다
        }
        return .result()
    }
}
#endif
