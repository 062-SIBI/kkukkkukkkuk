// 웹(index.html)의 PaddWidget 다리를 아이폰에서 받는 플러그인. MainViewController가 등록한다.
// update: 산책 상태로 카드를 시작, 갱신, 끝낸다. drain: 카드에서 누른 것을 꺼내 준다(지우지 않음). ack: 저장한 것을 지운다.
import Capacitor
import Foundation

@objc(PaddWidgetPlugin)
public class PaddWidgetPlugin: CAPPlugin, CAPBridgedPlugin {
    public let identifier = "PaddWidgetPlugin"
    public let jsName = "PaddWidget"
    public let pluginMethods: [CAPPluginMethod] = [
        CAPPluginMethod(name: "update", returnType: CAPPluginReturnPromise),
        CAPPluginMethod(name: "drain", returnType: CAPPluginReturnPromise),
        CAPPluginMethod(name: "ack", returnType: CAPPluginReturnPromise),
        CAPPluginMethod(name: "consumeLaunch", returnType: CAPPluginReturnPromise),
        CAPPluginMethod(name: "nativeDone", returnType: CAPPluginReturnPromise),
        CAPPluginMethod(name: "askAlways", returnType: CAPPluginReturnPromise),
        CAPPluginMethod(name: "keepGet", returnType: CAPPluginReturnPromise),
        CAPPluginMethod(name: "keepPut", returnType: CAPPluginReturnPromise),
        CAPPluginMethod(name: "keepClear", returnType: CAPPluginReturnPromise)
    ]

    /// 홈 화면 위젯 '산책 시작'으로 열렸는데 웹이 아직 가져가지 않았다(0.5.3)
    private var pendingStart = false

    override public func load() {
        print("[walkcard] plugin loaded")
        WatchLink.shared.start()   // 앱을 켤 때 AppDelegate가 이미 했으면 아무것도 하지 않는다
        // 위젯은 kkukkkukkkuk://walk/start 로 앱을 연다. Capacitor 8은 처음 켤 때 받은 주소도
        // 플러그인이 등록된 뒤(capacitorViewDidAppear)에 이 알림으로 다시 보내 준다(CAPSceneDelegateProxy)
        NotificationCenter.default.addObserver(self, selector: #selector(openedURL(_:)),
                                               name: Notification.Name.capacitorOpenURL, object: nil)
        // 12/9: 위젯 '산책 시작'이 '항상 허용'이 아니어서 앱을 열었을 때(StartWalkIntent가 앱 앞으로 이어 감)
        NotificationCenter.default.addObserver(self, selector: #selector(startAsked(_:)), name: NativeWalk.startNote, object: nil)
        // 12/13: 워치나 위젯이 산책을 시작하거나 끝냈다. 웹이 떠 있으면 바로 가져간다(웹은 이 알림에 consumeLaunch와 drain을 다시 한다)
        NotificationCenter.default.addObserver(self, selector: #selector(poked(_:)), name: NativeWalk.pokeNote, object: nil)
    }

    @objc private func poked(_ note: Notification) {
        DispatchQueue.main.async { self.notifyListeners("launch", data: [:]) }
    }

    @objc private func openedURL(_ note: Notification) {
        guard let o = note.object as? [String: Any], let url = o["url"] as? URL, WalkLink.isStart(url) else { return }
        markStart()
    }

    @objc private func startAsked(_ note: Notification) {
        markStart()
    }

    private func markStart() {
        DispatchQueue.main.async {
            self.pendingStart = true
            print("[walkcard] launch start")
            // 웹이 아직 듣고 있지 않으면 들을 때까지 남겨 둔다(웹은 켤 때 consumeLaunch로도 한 번 묻는다)
            self.notifyListeners("launch", data: [:], retainUntilConsumed: true)
        }
    }

    private static func number(_ v: JSValue?) -> Double? {
        if let n = v as? NSNumber { return n.doubleValue }
        if let d = v as? Double { return d }
        if let i = v as? Int { return Double(i) }
        if let s = v as? String { return Double(s) }
        return nil
    }

    private static func ids(_ v: JSValue?) -> [String] {
        ((v as? JSArray) ?? []).compactMap { $0 as? String }
    }

    private static func look(_ o: JSObject?) -> DogLook? {
        guard let o = o, let coat = o["coat"] as? String, let ear = o["ear"] as? String,
              let tail = o["tail"] as? String, let fur = o["fur"] as? String else { return nil }
        return DogLook(coat: coat, snout: Int(number(o["snout"]) ?? 50), leg: Int(number(o["leg"]) ?? 50),
                       ear: ear, tail: tail, fur: fur, waist: Int(number(o["waist"]) ?? 0))
    }

    private static func end(_ o: JSObject?) -> WalkCardEnd? {
        guard let o = o, let start = number(o["startedAt"]), start > 0 else { return nil }
        return WalkCardEnd(startedAt: start, endedAt: number(o["endedAt"]) ?? start, km: number(o["km"]) ?? 0,
                           ring: number(o["ring"]) ?? -1, pee: Int(number(o["pee"]) ?? 0),
                           poop: Int(number(o["poop"]) ?? 0), sniff: Int(number(o["sniff"]) ?? 0),
                           taken: ids(o["taken"]))
    }

    @objc func update(_ call: CAPPluginCall) {
        let u = WalkCardUpdate(
            walking: call.getBool("walking") ?? false,
            startedAt: call.getDouble("startedAt") ?? 0,
            km: Double(call.getString("km") ?? "") ?? 0,
            pee: call.getInt("pee") ?? 0,
            poop: call.getInt("poop") ?? 0,
            sniff: call.getInt("sniff") ?? 0,
            ring: call.getDouble("ring") ?? -1,
            look: Self.look(call.getObject("look")),
            taken: (call.getArray("taken") ?? []).compactMap { $0 as? String },
            end: Self.end(call.getObject("end"))
        )
        print("[walkcard] update walking=\(u.walking) km=\(u.km) end=\(u.end != nil)")
        // 12/4: 위젯에서 시작한 산책을 웹이 아직 이어 받지 않았으면, 웹의 '걷는 중 아님'은 카드를 지우지 않는다(웹은 켜자마자 이것부터 보낸다)
        if !u.walking && u.end == nil && NativeWalk.shared.start > 0 {
            call.resolve()
            return
        }
        if u.end != nil { NativeStart.reloadWidget() }
        if #available(iOS 16.2, *) {
            WalkCardController.shared.sync(u)
        }
        WatchLink.shared.send(u)   // 0.5.3: 워치 앱에도 산책 상태를 보낸다
        call.resolve()   // 실패로 끝내면 웹이 다리를 끈다. 카드를 못 띄워도 성공으로 답한다
    }

    @objc func drain(_ call: CAPPluginCall) {
        // 큐 파일을 읽지 못하면 거절한다. 빈 목록으로 답하면 웹이 기다리던 산책을 빈 산책으로 정리한다
        guard let taps = TapQueue.shared.pending() else {
            call.reject("walkcard queue unreadable")
            return
        }
        call.resolve(["events": taps.map { $0.json }])
    }

    @objc func ack(_ call: CAPPluginCall) {
        let ids = (call.getArray("ids") ?? []).compactMap { $0 as? String }
        // 카드 갱신과 같은 줄에서 지운다. 먼저 들어온 갱신이 지운 뒤의 큐로 횟수를 세지 않게
        CardChain.shared.run {
            TapQueue.shared.remove(ids: ids)
            call.resolve()
        }
    }

    @objc func consumeLaunch(_ call: CAPPluginCall) {
        // 한 번 가져가면 지운다(같은 누름으로 산책이 두 번 시작되지 않게)
        DispatchQueue.main.async {
            // 플러그인이 등록되기 전에 위젯 단추가 앱을 연 때는 NativeWalk에 남아 있다
            let start = NativeWalk.shared.takeOpenStart() || self.pendingStart
            self.pendingStart = false
            // 12/4: 위젯에서 앱을 띄우지 않고 시작한 산책이 있으면 그것을 넘긴다(웹이 그 시작 시각으로 이어 받는다)
            var need = NativeWalk.shared.takeNeedAlways()
            // 12/13: 위젯이 단추 없이 앱을 열어 시작한 때('앱을 사용하는 동안')도 그 산책이 끝난 뒤 '항상 허용'을 한 번 묻게 한다
            if #available(iOS 17.0, *), start, !NativeWalk.shared.always { need = true }
            var o: [String: Any] = ["action": start ? "start" : "", "needAlways": need]
            if let n = NativeWalk.shared.snapshot() {
                o["action"] = "native"
                o["start"] = n["start"]
                o["pts"] = n["pts"]
                o["end"] = n["end"]   // 12/13: 워치나 위젯에서 이미 끝낸 산책이면 끝 시각(아니면 0)
            }
            call.resolve(o)
        }
    }

    @objc func nativeDone(_ call: CAPPluginCall) {
        let ws = call.getDouble("start") ?? 0
        DispatchQueue.main.async {
            NativeWalk.shared.finish(ws)
            call.resolve()
        }
    }

    @objc func askAlways(_ call: CAPPluginCall) {
        DispatchQueue.main.async {
            call.resolve(["result": NativeWalk.shared.askAlways()])
        }
    }

    // MARK: 기록 사본(12/13, RecordKeep). 잠금 해제 전이라 읽지 못하면 거절한다(웹은 빈 기록으로 시작하지 않고 기다린다)

    @objc func keepGet(_ call: CAPPluginCall) {
        let have = call.getDouble("have") ?? -1
        RecordKeep.run { unlocked in
            // 웹 저장소가 비어 보이는데(have < 0) 폰이 잠겨 있다: 풀릴 때까지 새 사용자로 보지 않는다(사본이 아직 없는 첫 실행도 지킨다)
            if have < 0, !unlocked { call.reject("locked"); return }
            switch RecordKeep.read(unlocked: unlocked) {
            case .locked:
                call.reject("locked")
            case .none:
                call.resolve(["has": false])
            case .have(let rv, let data):
                var o: [String: Any] = ["has": true, "rv": rv]
                if rv > have { o["data"] = data }   // 웹이 가진 것보다 새 사본일 때만 글을 보낸다
                call.resolve(o)
            }
        }
    }

    @objc func keepPut(_ call: CAPPluginCall) {
        let rv = call.getDouble("rv") ?? 0, data = call.getString("data") ?? ""
        RecordKeep.run { unlocked in
            if !data.isEmpty, RecordKeep.put(rv: rv, data: data, unlocked: unlocked) { call.resolve() } else { call.reject("keep not saved") }
        }
    }

    @objc func keepClear(_ call: CAPPluginCall) {
        RecordKeep.run { _ in
            if RecordKeep.clear() { call.resolve() } else { call.reject("keep not cleared") }
        }
    }
}
