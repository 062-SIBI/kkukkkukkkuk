// 워치 앱과 주고받기(0.5.3, 06 "이번 업데이트 때 위젯이랑 워치"). 폰 앱 쪽.
// 1) 웹이 산책 상태를 보낼 때(PaddWidget.update) 워치에 산책 중인지, 시작 시각, 거리, 보이는 횟수를 보낸다(applicationContext, 가장 최근 것만 남음).
// 2) 워치에서 누른 똥, 킁킁, 꾹은 산책 카드 버튼과 같은 큐(TapQueue)에 남긴다. 웹은 걷는 동안 늘 그 큐를 가져가므로(widgetDrain)
//    앱 화면 코드는 바꾸지 않는다. 카드가 떠 있으면 카드 숫자도 바로 올린다.
// 워치는 메시지가 실패하거나 폰이 저장하지 못했다고 답하면 같은 눌림을 transferUserInfo로 다시 보낸다.
// PR #23 Codex 리뷰 P0 셋(11/27): 같은 아이디는 폰 앱이 다시 켜져도 한 번만 남기고(큐에도 워치 아이디를 그대로, WatchMemo),
// 폰이 저장하지 못하면 워치에 다시 보내라고 답하며 앱 메모리에서도 다시 넣어 보고,
// 끝난 산책에 그 뒤 누른 것은 받지 않는다(워치가 끊긴 사이 산책이 끝난 때. 워치에는 끝났다고 답한다).
import Foundation
import WatchConnectivity

final class WatchLink: NSObject, WCSessionDelegate {
    static let shared = WatchLink()

    /// 워치 눌림 기억(받은 아이디, 끝난 산책). 파일에 두어 폰 앱이 다시 켜져도 남는다. CardChain 안에서만 읽고 쓴다
    private let memo = WatchMemoStore()
    /// 폰이 저장하지 못한 워치 눌림(앱 메모리, 100개까지). 다음 산책 상태가 올 때 같은 아이디로 다시 넣어 본다. CardChain 안에서만
    private var held: [WatchTap] = []
    private var started = false

    private var session: WCSession? { WCSession.isSupported() ? WCSession.default : nil }

    /// 앱이 켜질 때 한 번(AppDelegate, patch-ios.js post). 화면 없이 뒤에서 깨어난 때도 워치 눌림을 받게
    func start() {
        guard !started, let s = session else { return }
        started = true
        s.delegate = self
        s.activate()
        print("[watch] session start")
    }

    // 카드가 꺼져 있어도 같은 큐에서 폰, 워치, 위젯의 표시값을 확정한다.
    func recover() {
        CardChain.shared.run {
            WalkDisplay.appFile = TapQueue.defaultDirectory().appendingPathComponent("walk.json")
            self.memo.load()
            if self.memo.ready { await self.retryHeld(); self.refresh() }
            NativeStart.reloadWidget()
        }
    }

    private var display: WalkDisplay? {
        if let d = WalkDisplay.read() { return d }
        guard let ws = memo.value.current else { return nil }
        let c = CardMath.delta(TapQueue.shared.pending() ?? [], walkStart: ws, taken: [])
        return WalkDisplay(ws: ws, km: 0, ring: -1, counts: c, end: nil, look: nil)
    }

    func send(_ u: WalkCardUpdate) {
        CardChain.shared.run { await self.publish(u) }
    }

    func clear(through cut: Double) {
        CardChain.shared.run {
            self.held = []
            let old = (TapQueue.shared.pending() ?? []).filter { $0.t <= cut }
            if !old.isEmpty { TapQueue.shared.remove(ids: old.map { $0.id }) }
            let idle = WalkCardUpdate(walking: false, startedAt: 0, km: 0, pee: 0, poop: 0, sniff: 0, ring: -1, look: nil, taken: [], end: nil)
            await self.publish(idle, reset: true)
        }
    }

    private func publish(_ u: WalkCardUpdate, reset: Bool = false) async {
        guard memo.ready else { return }
        let old = display, e = u.end
        let ws = e?.startedAt ?? u.startedAt, queue = TapQueue.shared.pending() ?? []
        if u.walking {
            let ended = memo.value.ends[WatchMemo.key(ws)] ?? 0
            if ended > 0 && u.resumedAt < ended { return }
            if queue.contains(where: { $0.type == "end" && $0.ws == ws && $0.t > u.resumedAt }) { return }
        } else if !reset, let old = old {
            if e == nil, let end = old.end, Date().timeIntervalSince1970 * 1000 - end < 300000 { return }
            if e != nil && old.ws > ws { return }
        }
        let now = Date().timeIntervalSince1970 * 1000
        memo.update { $0.note(walking: u.walking, startedAt: ws, end: e.map { (startedAt: $0.startedAt, endedAt: $0.endedAt) }, now: now) }
        await retryHeld()
        let base = CardCounts(pee: e?.pee ?? u.pee, poop: e?.poop ?? u.poop, sniff: e?.sniff ?? u.sniff)
        let delta = CardMath.delta(TapQueue.shared.pending() ?? [], walkStart: ws, taken: Set(e?.taken ?? u.taken))
        var d = WalkDisplay(ws: ws, km: e?.km ?? u.km, ring: e?.ring ?? u.ring, counts: CardMath.shown(base: base, delta: delta),
                            end: e?.endedAt, look: u.look ?? (old?.ws == ws ? old?.look : nil))
        d.background = await MainActor.run { NativeWalk.shared.always }
        d.resumedAt = u.resumedAt
        // 06 12/16: 앱 화면이 이어 받기 전의 산책(워치나 위젯에서 시작)은 아이폰이 링을 셈한다(RingBasis). 워치, 위젯, 카드에 같은 값
        var card = u
        if u.walking, e == nil, u.ring < 0 {
            if let o = old, CardMath.sameWalk(o.ws, ws), o.end == nil, o.nativeRing != true, o.ring >= 0 {
                // 앱 화면이 이미 이어 받아 링을 보냈다(아이폰 기록을 막 넘기는 사이, 넘긴 직후 늦게 온 아이폰 갱신): 앱 값을 그대로 둔다(아스트라 12/16)
                d.ring = o.ring
                card = u.with(ring: o.ring)
            } else if let still = await MainActor.run(body: { NativeWalk.shared.stillFor(ws) }) {
                d.nativeRing = true
                d.still = still
                if let r = Self.ring(d) {
                    d.ring = r
                    card = u.with(ring: r)
                }
            }
        }
        show(d)
        if old?.ws != ws || old?.end != d.end { NativeStart.reloadWidget() }
        if #available(iOS 16.2, *) { await WalkCardController.shared.apply(card, lifetime: d.lifetime) }
    }

    /// 아이폰이 셈하는 링(앱 화면이 이어 받기 전). 남겨 둔 기준이 없으면 nil(점선 그대로)
    private static func ring(_ d: WalkDisplay) -> Double? {
        RingBasis.current()?.ring(ws: d.ws, meters: d.km * 1000, stillMs: d.still ?? 0, pee: d.counts.pee, poop: d.counts.poop)
    }

    func bump(_ ws: Double, _ kind: String, _ by: Int) {
        guard memo.ready, var d = WalkDisplay.read(), d.walking, CardMath.sameWalk(d.ws, ws) else { return }
        d.counts[kind] = max(0, d.counts[kind] + by)
        if d.nativeRing == true, let r = Self.ring(d) { d.ring = r }   // 06 12/16: 기록이 늘거나 줄면 링도 다시 셈한다
        show(d)
    }

    private func show(_ d: WalkDisplay) {
        d.save()
        NativeStart.reloadIfChanged(pee: d.counts.pee, poop: d.counts.poop, sniff: d.counts.sniff, ended: !d.walking, ring: d.ring, km: d.km)
        push(d)
    }

    private func context(_ d: WalkDisplay) -> [String: Any] {
        ["walking": d.walking, "at": Date().timeIntervalSince1970 * 1000,
            "ws": d.ws, "end": d.end ?? 0, "km": d.km, "ring": d.ring, "pee": d.counts.pee, "poop": d.counts.poop, "sniff": d.counts.sniff]
    }

    private func push(_ d: WalkDisplay) {
        guard let s = session, s.activationState == .activated, s.isPaired, s.isWatchAppInstalled else { return }
        let ctx = context(d)
        try? s.updateApplicationContext(ctx)
        if s.isReachable { s.sendMessage(ctx, replyHandler: nil, errorHandler: nil) }
    }

    private func refresh() {
        CardChain.shared.run { if self.memo.ready, let d = self.display { self.push(d) } }
    }

    func begin(watchAt: Double? = nil) async -> Bool {
        await withCheckedContinuation { reply in
            CardChain.shared.run {
                guard self.memo.ready else { reply.resume(returning: false); return }
                let d = self.display
                if let t = watchAt, let end = d?.end, t <= end {
                    reply.resume(returning: false)
                    return
                }
                if let d = d, d.walking, Date().timeIntervalSince(d.at) < 5 * 3600 {
                    self.push(d); reply.resume(returning: true); return
                }
                let ok = await MainActor.run { NativeWalk.shared.begin(watch: watchAt != nil) }
                // begin이 보낸 상태까지 전달한 뒤 워치에 답한다.
                CardChain.shared.run { reply.resume(returning: ok) }
            }
        }
    }

    func stop(_ ws: Double, at: Date = Date()) async -> Bool {
        await withCheckedContinuation { reply in
            CardChain.shared.run {
                guard self.memo.ready, let d = self.display, d.walking, CardMath.sameWalk(ws, d.ws),
                      at.timeIntervalSince1970 * 1000 >= max(d.ws, d.resumedAt ?? 0),
                      let taps = TapQueue.shared.pending(), !taps.contains(where: { $0.type == "end" && $0.ws == d.ws && $0.t >= (d.resumedAt ?? 0) }),
                      await MainActor.run(body: { NativeWalk.shared.stop(d.ws, at: at) })
                else { reply.resume(returning: false); return }
                let e = WalkCardEnd(startedAt: d.ws, endedAt: (at.timeIntervalSince1970 * 1000).rounded(), km: d.km,
                    ring: d.ring, pee: d.counts.pee, poop: d.counts.poop, sniff: d.counts.sniff, taken: taps.map { $0.id })
                await self.publish(WalkCardUpdate(walking: false, startedAt: 0, km: 0, pee: 0, poop: 0, sniff: 0, ring: -1, look: nil, taken: [], end: e))
                reply.resume(returning: true)
            }
        }
    }

    // MARK: 워치에서 온 눌림

    func session(_ session: WCSession, didReceiveMessage message: [String: Any], replyHandler: @escaping ([String: Any]) -> Void) {
        if let action = message["action"] as? String, let t = message["t"] as? Double,
           abs(Date().timeIntervalSince1970 * 1000 - t) < 30000 {
            Task {
                var ok = false
                if action == "start" {
                    ok = await self.begin(watchAt: t)
                } else if action == "stop", let ws = message["ws"] as? Double {
                    ok = await self.stop(ws, at: min(Date(), Date(timeIntervalSince1970: t / 1000)))
                }
                let success = ok
                CardChain.shared.run {
                    var state = self.memo.ready ? self.display.map(self.context) ?? [:] : [:]
                    state["ok"] = success
                    replyHandler(state)
                }
            }
            return
        }
        record(message) { v in replyHandler(Self.reply(v)) }
    }

    func session(_ session: WCSession, didReceiveMessage message: [String: Any]) {
        record(message) { _ in }
    }

    func session(_ session: WCSession, didReceiveUserInfo userInfo: [String: Any] = [:]) {
        record(userInfo) { _ in }
    }

    private enum Verdict { case saved, retry, ended, bad }

    /// 워치에 보내는 답: ok(남겼거나 이미 남김), retry(폰이 저장하지 못함, 같은 아이디로 다시), ended(끝난 산책이라 받지 않음)
    private static func reply(_ v: Verdict) -> [String: Any] {
        ["ok": v == .saved, "retry": v == .retry, "ended": v == .ended]
    }

    private func record(_ m: [String: Any], done: @escaping (Verdict) -> Void) {
        guard let tap = WatchTap(m) else {
            done(.bad)
            return
        }
        CardChain.shared.run { done(await self.save(tap)) }
    }

    /// 워치 눌림 하나를 큐에 남긴다. CardChain 안에서만 부른다
    private func save(_ tap: WatchTap) async -> Verdict {
        if memo.value.knows(tap.id) { return .saved }   // 다시 보낸 같은 눌림(폰 앱이 다시 켜졌어도 파일에 남은 기억으로)
        if memo.value.isStale(ws: tap.ws, t: tap.t) {
            print("[watch] stale tap \(tap.kind)")
            return .ended
        }
        // 워치 시계가 조금 달라도 산책 안으로 넣는다(웹은 산책 시작 1분 전부터 지금 1분 뒤까지만 받는다)
        let at = Date(timeIntervalSince1970: min(tap.t, Date().timeIntervalSince1970 * 1000) / 1000)
        guard memo.ready, let r = TapQueue.shared.appendWatch(id: tap.id, kind: tap.kind, at: at, walkStart: tap.ws) else {
            if !held.contains(where: { $0.id == tap.id }), held.count < 100 { held.append(tap) }   // 앱이 켜져 있는 동안 다시 넣어 본다
            return .retry
        }
        memo.update { m in
            m.remember(tap.id)
            return true
        }
        print("[watch] tap \(tap.kind)")
        if r.added, #available(iOS 16.2, *) {
            await CardActs.bump(walkStart: tap.ws, kind: tap.kind, by: 1, lastId: nil)
        } else if r.added {
            bump(tap.ws, tap.kind, 1)
        }
        return .saved
    }

    /// 저장하지 못했던 워치 눌림을 다시 넣어 본다(또 못 하면 save가 다시 담는다). CardChain 안에서만 부른다
    private func retryHeld() async {
        guard !held.isEmpty else { return }
        let list = held
        held = []
        for tap in list { _ = await save(tap) }
    }

    // MARK: WCSessionDelegate(아이폰 쪽에서 꼭 있어야 하는 것)

    func session(_ session: WCSession, activationDidCompleteWith activationState: WCSessionActivationState, error: Error?) {
        if activationState == .activated { refresh() }
        if let error = error { print("[watch] activate failed: \(error)") }
    }

    func sessionDidBecomeInactive(_ session: WCSession) {}
    func sessionReachabilityDidChange(_ session: WCSession) { if session.isReachable { refresh() } }

    func sessionDidDeactivate(_ session: WCSession) {
        session.activate()   // 워치를 바꿔 끼운 때 새 워치와 다시 잇는다(애플 안내)
    }
}

private extension WalkCardUpdate {
    /// 링만 바꾼 같은 갱신(아이폰이 셈한 링을 산책 카드에도 보이게)
    func with(ring r: Double) -> WalkCardUpdate {
        WalkCardUpdate(walking: walking, startedAt: startedAt, km: km, pee: pee, poop: poop, sniff: sniff, ring: r,
                       look: look, taken: taken, end: end, resumedAt: resumedAt)
    }
}

/// 워치가 보낸 눌림 하나(메시지나 userInfo를 읽은 것). 형식이 틀리면 nil
private struct WatchTap {
    let kind: String
    let ws: Double
    let t: Double
    let id: String

    init?(_ m: [String: Any]) {
        guard let kind = m["kind"] as? String, ["pee", "poop", "sniff"].contains(kind),
              let ws = m["ws"] as? Double, ws.isFinite, ws > 0,
              let t = m["t"] as? Double, t.isFinite,
              let id = m["id"] as? String, !id.isEmpty else { return nil }
        self.kind = kind
        self.ws = ws
        self.t = t
        self.id = id
    }
}
