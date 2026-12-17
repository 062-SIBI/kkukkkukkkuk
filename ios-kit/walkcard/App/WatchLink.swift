// 워치 앱과 주고받기(0.5.3, 06 "이번 업데이트 때 위젯이랑 워치"). 폰 앱 쪽.
// 1) 웹이 산책 상태를 보낼 때(PaddWidget.update) 워치에 산책 중인지, 시작 시각, 거리, 보이는 횟수를 보낸다(applicationContext, 가장 최근 것만 남음).
// 2) 워치에서 누른 똥, 킁킁, 꾹은 산책 카드 버튼과 같은 큐(TapQueue)에 남긴다. 웹은 걷는 동안 늘 그 큐를 가져가므로(widgetDrain)
//    앱 화면 코드는 바꾸지 않는다. 카드가 떠 있으면 카드 숫자도 바로 올린다.
// 워치는 메시지가 실패하거나 폰이 저장하지 못했다고 답하면 같은 눌림을 transferUserInfo로 다시 보낸다.
// PR #23 Codex 리뷰 P0 셋(11/27): 같은 아이디는 폰 앱이 다시 켜져도 한 번만 남기고(큐에도 워치 아이디를 그대로, WatchMemo),
// 폰이 저장하지 못하면 워치에 다시 보내라고 답하며 앱 메모리에서도 다시 넣어 보고,
// 끝난 산책에 그 뒤 누른 것은 받지 않는다(워치가 끊긴 사이 산책이 끝난 때. 워치에는 끝났다고 답한다).
import Foundation
import UIKit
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
            if self.memo.ready {
                await self.retryHeld()
                await self.finishQueuedEnd()
                // 끝 모습을 남긴 뒤 카드를 끝내기 전에 멈췄으면 카드도 끝낸다(아스트라 12/17 3차)
                if #available(iOS 16.2, *), let d = WalkDisplay.read(), !d.walking { await WalkCardController.shared.endIfWalking(d) }
                self.refresh()
            }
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
        // 06 12/17: 웹이 센 멈춘 시간(걷는 중에만 온다). 워치나 카드에서 끝낸 순간 오늘 꾹게이지를 어림할 때 쓴다(DayRing)
        if u.walking, e == nil, let s = u.still { d.still = s }
        // 12/17 아스트라: 웹이 걷는 중에 보낸 정확한 거리, 그날 등급, 이 산책의 꼬리표. 같은 산책이면 다음 갱신에 빠져도 앞의 값을 둔다
        if u.walking, e == nil {
            let same = old.map { CardMath.sameWalk($0.ws, ws) && $0.end == nil } ?? false
            d.dm = u.dm ?? (same ? old?.dm : nil)
            d.lv = u.lv ?? (same ? old?.lv : nil)
            d.wh = u.wh ?? (same ? old?.wh : nil)
        }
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
        // 12/17 아스트라 4차: 웹이 오늘 몫을 보낸 뒤 이 끝 모습을 남기기 전에 닿은 워치 눌림(그때는 걷는 중이라 늦은 눌림으로 두지 않았다)
        if !u.walking { DayRing.queueSync() }
        if old?.ws != ws || old?.end != d.end { NativeStart.reloadWidget() }
        if #available(iOS 16.2, *) { await WalkCardController.shared.apply(card, lifetime: d.lifetime) }
    }

    /// 아이폰이 셈하는 링(앱 화면이 이어 받기 전). 남겨 둔 기준이 없으면 nil(점선 그대로)
    private static func ring(_ d: WalkDisplay) -> Double? {
        RingBasis.current()?.ring(ws: d.ws, meters: meters(d), stillMs: d.still ?? 0, pee: d.counts.pee, poop: d.counts.poop, lv: d.lv)
    }

    /// 거리(m). 웹이 보낸 정확한 거리가 km(10m 단위로 반올림한 값)와 맞으면 그 값, 아니면(그 뒤 아이폰이 더 셌으면) km
    private static func meters(_ d: WalkDisplay) -> Double {
        if let m = d.dm, abs(m - d.km * 1000) <= 5.5 { return m }
        return d.km * 1000
    }

    /// 끝 모습을 만들고 오늘 꾹게이지를 어림해 남긴다(아래 stop, 앱이 멈춰 마저 끝낼 때). CardChain 안에서만 부른다
    private func endOf(_ d: WalkDisplay, at endedAt: Double, taps: [Tap]) -> WalkCardEnd {
        // 12/17 아스트라: 앱 화면이 셈한 링(앱에서 시작한 산책)에는 앱이 아직 받지 않은 마지막 눌림이 빠져 있을 수 있다.
        // 큐에 이 산책의 눌림이 남아 있으면 아이폰이 같은 식(RingBasis)으로 다시 셈해 큰 쪽을 끝 모습에 쓴다.
        // 이어 걸은 산책은 뺀다(아스트라 12/17 2차): 웹은 첫 구간을 평소 기준에서 빼고 셈하는데 아이폰 기준에는 그 구간이 들어 있어 링이 크게 뛴다
        var ring = d.ring
        if d.nativeRing != true, (d.resumedAt ?? 0) <= 0, taps.contains(where: { $0.type != "end" && CardMath.sameWalk($0.ws, d.ws) }),
           let r = Self.ring(d) {
            ring = max(ring, r)
        }
        DayRing.nativeEnded(ws: d.ws, end: endedAt, meters: Self.meters(d), still: d.still ?? 0, pee: d.counts.pee, poop: d.counts.poop,
                            lv: d.lv, hard: d.wh)
        return WalkCardEnd(startedAt: d.ws, endedAt: endedAt, km: d.km,
            ring: ring, pee: d.counts.pee, poop: d.counts.poop, sniff: d.counts.sniff, taken: taps.map { $0.id })
    }

    /// 12/17 아스트라: 끝 눌림을 남긴 뒤 끝 모습을 남기기 전에 앱이 멈췄으면(아래 stop), 다음에 켜질 때 마저 끝낸다.
    /// 그대로 두면 웹이 큐를 가져갈 때까지 위젯과 워치가 '산책 중'으로 남는다. CardChain 안에서만 부른다
    private func finishQueuedEnd() async {
        guard let d = WalkDisplay.read(), d.walking, let taps = TapQueue.shared.pending(),
              let t = taps.filter({ $0.type == "end" && $0.ws == d.ws && $0.t >= (d.resumedAt ?? 0) }).map({ $0.t }).max() else { return }
        print("[watch] finish queued end")
        let e = endOf(d, at: t, taps: taps)
        await publish(WalkCardUpdate(walking: false, startedAt: 0, km: 0, pee: 0, poop: 0, sniff: 0, ring: -1, look: nil, taken: [], end: e))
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

    /// 워치, 잠금 화면 카드, 위젯에서 끝냈다.
    /// 06 12/17 "워치에서 끝내도 위젯이 계속 산책 중": 폰 앱이 뒤에 있어도 끝 모습을 남길 때까지 멈추지 않게 백그라운드 작업으로 감싸고,
    /// 끝 눌림 → 오늘 꾹게이지 어림 → 끝 모습 남기기(위젯 다시 그리기, 카드 끝내기) → 아이폰 쪽 GPS 끄기 차례로 한다.
    /// 예전에는 GPS를 먼저 꺼서 앱이 끝 모습을 남기기 전에 멈출 수 있었고, 위젯도 아직 걷는 중일 때 한 번 더 그렸다
    func stop(_ ws: Double, at: Date = Date()) async -> Bool {
        let task = BackgroundTask()
        await MainActor.run { task.begin("padd.walkStop") }
        let ok: Bool = await withCheckedContinuation { reply in
            CardChain.shared.run {
                guard self.memo.ready, let d = self.display, d.walking, CardMath.sameWalk(ws, d.ws),
                      at.timeIntervalSince1970 * 1000 >= max(d.ws, d.resumedAt ?? 0),
                      let taps = TapQueue.shared.pending(), !taps.contains(where: { $0.type == "end" && $0.ws == d.ws && $0.t >= (d.resumedAt ?? 0) }),
                      await MainActor.run(body: { NativeWalk.shared.markEnd(d.ws, at: at) })
                else { reply.resume(returning: false); return }
                let endedAt = (at.timeIntervalSince1970 * 1000).rounded()
                let e = self.endOf(d, at: endedAt, taps: taps)
                await self.publish(WalkCardUpdate(walking: false, startedAt: 0, km: 0, pee: 0, poop: 0, sniff: 0, ring: -1, look: nil, taken: [], end: e))
                await MainActor.run { NativeWalk.shared.ended(d.ws) }
                reply.resume(returning: true)
            }
        }
        await MainActor.run { task.end() }
        return ok
    }

    // MARK: 워치에서 온 눌림

    func session(_ session: WCSession, didReceiveMessage message: [String: Any], replyHandler: @escaping ([String: Any]) -> Void) {
        if let action = message["action"] as? String, let t = message["t"] as? Double,
           abs(Date().timeIntervalSince1970 * 1000 - t) < 30000 {
            Task {
                // 워치에 답할 때까지 백그라운드 작업으로 감싼다(아스트라 12/17 3차: stop의 작업은 답보다 먼저 끝나 그 사이 앱이 멈출 수 있었다)
                let task = BackgroundTask()
                await MainActor.run { task.begin("padd.watchAction") }
                var ok = false
                if action == "start" {
                    ok = await self.begin(watchAt: t)
                } else if action == "stop", let ws = message["ws"] as? Double {
                    ok = await self.stop(ws, at: min(Date(), Date(timeIntervalSince1970: t / 1000)))
                }
                let success = ok
                await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
                    CardChain.shared.run {
                        var state = self.memo.ready ? self.display.map(self.context) ?? [:] : [:]
                        state["ok"] = success
                        replyHandler(state)
                        done.resume()
                    }
                }
                await MainActor.run { task.end() }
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
        // 12/17 아스트라: 워치에서 끝낸 뒤에 늦게 닿은 눌림(끝내기 전에 누름)도 오늘 꾹게이지에 더한다. 웹이 받기 전 산책일 때만.
        // 그 산책을 이어 걷는 중이면 걷는 값(bump)에 이미 들었고 끝낼 때 새 값으로 바뀐다
        if r.added {
            let walkingThis = self.display.map({ $0.walking && CardMath.sameWalk($0.ws, tap.ws) }) ?? false
            if !walkingThis { DayRing.lateTap(ws: tap.ws, kind: tap.kind, id: tap.id) }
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
                       look: look, taken: taken, end: end, resumedAt: resumedAt, still: still, dm: dm, lv: lv, wh: wh)
    }
}

/// 앱이 뒤에 있을 때 하던 일을 마칠 시간을 받는다(메인 스레드에서 begin, end)
private final class BackgroundTask {
    private var id = UIBackgroundTaskIdentifier.invalid

    func begin(_ name: String) {
        id = UIApplication.shared.beginBackgroundTask(withName: name) { [weak self] in self?.end() }
    }

    func end() {
        guard id != .invalid else { return }
        UIApplication.shared.endBackgroundTask(id)
        id = .invalid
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
