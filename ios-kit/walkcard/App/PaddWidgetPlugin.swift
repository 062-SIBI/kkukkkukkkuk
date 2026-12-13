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

    // 앱 전용 폴더. 빈 문자열은 사용자가 확인한 지우기다. 파일 없음과 읽기 실패를 구분한다.
    private struct Copy: Codable { let rv: Double; let raw: String; var replacedAt: Double? }
    private static let io = DispatchQueue(label: "app.padd.walk.records")
    private static let file = TapQueue.defaultDirectory().appendingPathComponent("records.json")
    private static var revision: Double?
    private static var replacedAt: Double = 0

    @objc func readStore(_ call: CAPPluginCall) {
        DispatchQueue.main.async {
            guard UIApplication.shared.isProtectedDataAvailable else { call.reject("locked"); return }
            Self.io.async {
                let copy: Copy
                do { copy = try JSONDecoder().decode(Copy.self, from: Data(contentsOf: Self.file)) }
                catch let e as CocoaError where e.code == .fileReadNoSuchFile { copy = Copy(rv: 0, raw: "", replacedAt: nil) }
                catch { call.reject("unreadable"); return }
                Self.revision = copy.rv
                Self.replacedAt = copy.replacedAt ?? 0
                call.resolve(["rv": copy.rv, "raw": copy.raw, "replacedAt": Self.replacedAt])
            }
        }
    }

    @objc func writeStore(_ call: CAPPluginCall) {
        Self.io.async {
            guard let last = Self.revision, let rv = call.getDouble("rv"), rv > last,
                  let raw = call.getString("raw"), !raw.isEmpty || call.getBool("replace") == true
            else { call.reject("stale"); return }
            do {
                var dir = Self.file.deletingLastPathComponent()
                try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
                var v = URLResourceValues()
                v.isExcludedFromBackup = true
                try dir.setResourceValues(v)
                let replace = call.getBool("replace") == true
                let cut = replace ? Date().timeIntervalSince1970 * 1000 : Self.replacedAt
                let data = try JSONEncoder().encode(Copy(rv: rv, raw: raw, replacedAt: cut))
                try data.write(to: Self.file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
                Self.revision = rv
                Self.replacedAt = cut
                if replace {
                    DispatchQueue.main.async {
                        let native = NativeWalk.shared
                        if native.start <= cut { native.finish(native.start) }
                        WatchLink.shared.clear(through: cut)
                    }
                }
                call.resolve()
            } catch { call.reject("write failed") }
        }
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
        else if let ws = Double(url.lastPathComponent), url == WalkLink.stop(ws) {
            Task { _ = await WatchLink.shared.stop(ws) }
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
            end: Self.end(call.getObject("end")), resumedAt: call.getDouble("resumedAt") ?? 0
        )
        print("[walkcard] update walking=\(u.walking) km=\(u.km) end=\(u.end != nil)")
        // 12/4: 위젯에서 시작한 산책을 웹이 아직 이어 받지 않았으면, 웹의 '걷는 중 아님'은 카드를 지우지 않는다(웹은 켜자마자 이것부터 보낸다)
        DispatchQueue.main.async {
            if NativeWalk.shared.start == 0 || CardMath.sameWalk(u.end?.startedAt ?? u.startedAt, NativeWalk.shared.start) {
                WatchLink.shared.send(u)
            }
            call.resolve()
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
            // 플러그인이 등록되기 전에 위젯 단추가 앱을 연 때는 NativeWalk에 남아 있다
            let start = NativeWalk.shared.takeOpenStart() || self.pendingStart
            self.pendingStart = false
            // 12/4: 위젯에서 앱을 띄우지 않고 시작한 산책이 있으면 그것을 넘긴다(웹이 그 시작 시각으로 이어 받는다)
            let need = NativeWalk.shared.takeNeedAlways() || (start && NativeWalk.shared.whenInUse)
            var o: [String: Any] = ["action": start ? "start" : "", "needAlways": need]
            if let n = NativeWalk.shared.snapshot() {
                guard UIApplication.shared.applicationState == .active else { call.resolve(["action": ""]); return }
                o["action"] = "native"
                o["start"] = n["start"]
                o["pts"] = n["pts"]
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
}
