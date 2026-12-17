// 웹(index.html)의 PaddWidget 다리를 아이폰에서 받는 플러그인. MainViewController가 등록한다.
// update: 산책 상태로 카드를 시작, 갱신, 끝낸다. drain: 카드에서 누른 것을 꺼내 준다(지우지 않음). ack: 저장한 것을 지운다.
import Capacitor
import Foundation
import UIKit

@objc(PaddWidgetPlugin)
public class PaddWidgetPlugin: CAPPlugin, CAPBridgedPlugin {
    public let identifier = "PaddWidgetPlugin"
    public let jsName = "PaddWidget"
    public let pluginMethods: [CAPPluginMethod] = [
        CAPPluginMethod(name: "readStore", returnType: CAPPluginReturnPromise),
        CAPPluginMethod(name: "writeStore", returnType: CAPPluginReturnPromise),
        CAPPluginMethod(name: "update", returnType: CAPPluginReturnPromise),
        CAPPluginMethod(name: "drain", returnType: CAPPluginReturnPromise),
        CAPPluginMethod(name: "ack", returnType: CAPPluginReturnPromise),
        CAPPluginMethod(name: "consumeLaunch", returnType: CAPPluginReturnPromise),
        CAPPluginMethod(name: "nativeDone", returnType: CAPPluginReturnPromise),
        CAPPluginMethod(name: "askAlways", returnType: CAPPluginReturnPromise)
    ]

    /// 홈 화면 위젯 '산책 시작'으로 열렸는데 웹이 아직 가져가지 않았다(0.5.3)
    private var pendingStart = false
    /// 12/14: iOS 16 위젯 끝내기로 앱을 열었을 때 그 산책의 시작 시각(ms). 웹이 consumeLaunch로 가져가면 지운다
    private var pendingEnd: Double = 0

    // 앱 전용 폴더. 빈 문자열은 사용자가 확인한 지우기다. 파일 없음과 읽기 실패를 구분한다.
    private struct Copy: Codable { let rv: Double; let raw: String; var replacedAt: Double? }
    private static let io = DispatchQueue(label: "app.padd.walk.records")
    private static let file = TapQueue.defaultDirectory().appendingPathComponent("records.json")
    private static var current: (rv: Double, cut: Double)?  // io 안에서는 번호와 교체 시각만 기억한다

    // 다시 잠긴 폰도 첫 잠금 해제 뒤에는 이 보호 등급의 사본을 읽을 수 있다.
    static var canReadRecords: Bool {
        guard let f = try? FileHandle(forReadingFrom: file) else { return false }
        defer { try? f.close() }
        return (try? f.read(upToCount: 1))?.count == 1
    }

    private static func readCopy() throws -> Copy {
        let empty = Copy(rv: 0, raw: "", replacedAt: nil)
        let bytes: Data
        do { bytes = try Data(contentsOf: file) }
        catch let e as CocoaError where e.code == .fileReadNoSuchFile { return empty }
        if let c = try? JSONDecoder().decode(Copy.self, from: bytes), c.rv > 0 {
            if c.raw.isEmpty && c.replacedAt != nil { return c }
            if let obj = try? JSONSerialization.jsonObject(with: Data(c.raw.utf8)) as? [String: Any],
               obj["walks"] is [Any], ["spots", "routes"].allSatisfy({ obj[$0] == nil || obj[$0] is [Any] }) { return c }
        }
        // 읽기 오류는 위로 보낸다. 읽었지만 깨진 파일만 같은 백업 제외 폴더에 따로 둔다.
        try FileManager.default.moveItem(at: file, to: file.appendingPathExtension("bad-\(UUID().uuidString)"))
        return empty
    }

    @objc func readStore(_ call: CAPPluginCall) {
        DispatchQueue.main.async {
            guard NativeWalk.shared.ready || UIApplication.shared.isProtectedDataAvailable else { call.reject("locked"); return }
            Self.io.async {
                Self.current = nil
                guard let c = try? Self.readCopy() else { call.reject("unreadable"); return }
                Self.current = (c.rv, c.replacedAt ?? 0)
                call.resolve(["rv": c.rv, "raw": c.raw, "replacedAt": c.replacedAt ?? 0])
            }
        }
    }

    @objc func writeStore(_ call: CAPPluginCall) {
        DispatchQueue.main.async {
            guard NativeWalk.shared.ready || UIApplication.shared.isProtectedDataAvailable else { call.reject("locked"); return }
            Self.io.async { Self.writeCopy(call) }
        }
    }

    private static func writeCopy(_ call: CAPPluginCall) {
        if current == nil, let c = try? readCopy() { current = (c.rv, c.replacedAt ?? 0) }
        guard let last = current, call.getDouble("base") == last.rv,
              let rv = call.getDouble("rv"), rv > last.rv,
              let raw = call.getString("raw"), !raw.isEmpty || call.getBool("replace") == true
        else { call.reject("stale"); return }
        do {
            var dir = Self.file.deletingLastPathComponent()
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            var v = URLResourceValues()
            v.isExcludedFromBackup = true
            try dir.setResourceValues(v)
            let replace = call.getBool("replace") == true
            let cut = replace ? Date().timeIntervalSince1970 * 1000 : last.cut
            let c = Copy(rv: rv, raw: raw, replacedAt: cut)
            let data = try JSONEncoder().encode(c)
            try data.write(to: Self.file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
            Self.current = (rv, cut)
            if replace {
                RingBasis.clear()   // 06 12/16(아스트라): 모두 지우기, 가져오기 뒤에는 예전 기록으로 만든 링 기준을 쓰지 않는다. 앱이 새 기록으로 다시 보낸다
                CardChain.shared.run { DayRing.clear() }   // 06 12/17: 위젯의 오늘 꾹게이지도 같다
                DispatchQueue.main.async {
                    let native = NativeWalk.shared
                    if native.start <= cut { native.finish(native.start) }
                    WatchLink.shared.clear(through: cut)
                }
            }
            call.resolve()
        } catch { call.reject("write failed") }
    }

    override public func load() {
        print("[walkcard] plugin loaded")
        WatchLink.shared.start()   // 앱을 켤 때 AppDelegate가 이미 했으면 아무것도 하지 않는다
        // 위젯은 kkukkkukkkuk://walk/start 로 앱을 연다. Capacitor 8은 처음 켤 때 받은 주소도
        // 플러그인이 등록된 뒤(capacitorViewDidAppear)에 이 알림으로 다시 보내 준다(CAPSceneDelegateProxy)
        NotificationCenter.default.addObserver(self, selector: #selector(openedURL(_:)),
                                               name: Notification.Name.capacitorOpenURL, object: nil)
        // 12/9: 위젯 '산책 시작'이 '항상 허용'이 아니어서 앱을 열었을 때(StartWalkIntent가 앱 앞으로 이어 감)
        NotificationCenter.default.addObserver(self, selector: #selector(startAsked(_:)), name: NativeWalk.startNote, object: nil)
        for name in [NativeWalk.changed, UIApplication.didBecomeActiveNotification] {
            NotificationCenter.default.addObserver(self, selector: #selector(changed(_:)), name: name, object: nil)
        }
    }

    @objc private func changed(_ note: Notification) {
        notifyListeners("launch", data: [:], retainUntilConsumed: true)
    }

    @objc private func openedURL(_ note: Notification) {
        guard let o = note.object as? [String: Any], let url = o["url"] as? URL else { return }
        if WalkLink.isStart(url) { markStart() }
        else if let ws = Double(url.lastPathComponent), url == WalkLink.end(ws) {
            // 12/14: iOS 16 위젯의 끝내기. 웹이 그 산책이면 '산책을 끝낼까요?'를 띄운다(바로 끝내지 않는다)
            DispatchQueue.main.async {
                self.pendingEnd = ws
                self.notifyListeners("launch", data: [:], retainUntilConsumed: true)
            }
        }
        else if let ws = Double(url.lastPathComponent), url == WalkLink.stop(ws) {
            Task { _ = await WatchLink.shared.stop(ws) }   // 예전 위젯 그림이 남아 있을 때만 온다
        }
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

    /// 아침, 낮, 저녁 힘든 시간대 등급 셋(0, 1, 2). 모양이 틀리면 nil
    private static func levels(_ a: JSArray?) -> [Int]? {
        guard let a = a, a.count == 3 else { return nil }
        let l = a.compactMap { number($0) }.compactMap { $0 == 0 || $0 == 1 || $0 == 2 ? Int($0) : nil }
        return l.count == 3 ? l : nil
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
            end: Self.end(call.getObject("end")), resumedAt: call.getDouble("resumedAt") ?? 0,
            still: call.getDouble("still").flatMap { $0.isFinite && $0 >= 0 ? $0 : nil },
            dm: call.getDouble("dm").flatMap { $0.isFinite && $0 >= 0 ? $0 : nil },
            lv: Self.levels(call.getArray("lv")),
            wh: call.getInt("wh").flatMap { $0 == 1 || $0 == 2 ? $0 : nil }
        )
        print("[walkcard] update walking=\(u.walking) km=\(u.km) end=\(u.end != nil)")
        // 06 12/16: 걷는 중이 아닐 때 웹이 보낸 링 기준(시간대별 평소 값과 힘든 시간대 등급). 앱 화면 없이 걷는 동안 링을 셈한다
        // 남기지 못했으면 웹에 알려 다음에 다시 보내게 한다(basisSaved: false)
        let basis = call.getObject("basis")
        let basisSaved: Bool? = basis.map { (b: JSObject) -> Bool in RingBasis(js: b as [String: Any])?.save() ?? false }
        // 06 12/17: 같이 온 오늘 꾹게이지 몫(위젯과 잠금 화면 링). 모양이 틀리면 이것만 받지 않는다
        let day = basis.flatMap { DayPart(js: ($0 as [String: Any])["day"]) }
        // 12/4: 위젯에서 시작한 산책을 웹이 아직 이어 받지 않았으면, 웹의 '걷는 중 아님'은 카드를 지우지 않는다(웹은 켜자마자 이것부터 보낸다)
        DispatchQueue.main.async {
            if let day = day { CardChain.shared.run { DayRing.webSent(day) } }
            if NativeWalk.shared.start == 0 || CardMath.sameWalk(u.end?.startedAt ?? u.startedAt, NativeWalk.shared.start) {
                WatchLink.shared.send(u)
            }
            if let ok = basisSaved { call.resolve(["basisSaved": ok]) } else { call.resolve() }
        }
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
            guard NativeWalk.shared.ready else { call.reject("locked"); return }
            // 플러그인이 등록되기 전에 위젯 단추가 앱을 연 때는 NativeWalk에 남아 있다
            let start = NativeWalk.shared.takeOpenStart() || self.pendingStart
            self.pendingStart = false
            // 12/4: 위젯에서 앱을 띄우지 않고 시작한 산책이 있으면 그것을 넘긴다(웹이 그 시작 시각으로 이어 받는다)
            let need = start && NativeWalk.shared.whenInUse
            var o: [String: Any] = ["action": start ? "start" : "", "needAlways": need]
            if let n = NativeWalk.shared.snapshot() {
                guard UIApplication.shared.applicationState == .active else { call.resolve(["action": ""]); return }
                o["action"] = "native"
                o["needAlways"] = false
                o["start"] = n["start"]
                o["pts"] = n["pts"]
            }
            if self.pendingEnd > 0 { o["askEnd"] = self.pendingEnd; self.pendingEnd = 0 }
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
}
