// 꾹꾹이 워치 앱(0.5.3, 06 "이번 업데이트 때 위젯이랑 워치", 11/23 '워치용 버튼').
// 시작과 끝은 폰이 바로 받을 때만 보낸다. 기록 단추는 연결이 돌아오면 다시 보낸다.
// 버튼 색은 앱 산책 화면, 산책 카드와 같다(똥 코랄, 킁킁 노랑, 꾹 파랑). 산책 중 화면은 06 손그림(11/27)대로
// 덩어리 셋이 화면을 채우고(WatchBlobs.swift), 걸은 시간과 거리는 노랑 덩어리 왼쪽 위 구석에 작게 둔다.
// 누른 것은 폰의 WatchLink가 산책 카드와 같은 큐에 남기고, 폰 앱 화면이 걷는 동안 가져간다.
// 12/14: 산책하는 동안 걷기 운동 세션으로 이 화면을 앞에 둔다(WalkKeeper.swift). 위쪽에 숫자 없는 작은 꾹꾹이 링(산책 카드의 링과 같은 값).
import SwiftUI
import WatchConnectivity
import WatchKit

private let coral = Color(red: 1.0, green: 0x6B / 255.0, blue: 0x57 / 255.0)
private let yellow = Color(red: 0xEF / 255.0, green: 0xB0 / 255.0, blue: 0x2F / 255.0)
private let blue = Color(red: 0x3B / 255.0, green: 0x9D / 255.0, blue: 0xF5 / 255.0)
private let glyph = Color(red: 0.12, green: 0.12, blue: 0.12)

@main
struct KkukWatchApp: App {
    @StateObject private var link = PhoneLink.shared
    @Environment(\.scenePhase) private var phase
    var body: some Scene {
        WindowGroup {
            WatchHome().environmentObject(link)
        }
        .onChange(of: phase) { p in
            // 운동 세션은 앱이 앞에 있을 때만 열 수 있다. 폰에서 시작한 산책은 워치 앱을 켤 때 연다
            if p == .active { WalkKeeper.shared.sync(walking: link.walking, ws: link.ws) }
        }
    }
}

/// 폰과 주고받기. 폰은 산책 상태를 applicationContext로 보내고(가장 최근 것만), 워치는 누른 것을 메시지로 보낸다.
/// 폰이 닿지 않거나 메시지가 실패하면 transferUserInfo로 맡겨 두었다가 닿을 때 보낸다(순서대로, 잃지 않게).
/// 폰이 저장하지 못했다고 답해도 같은 아이디로 다시 맡기고, 끝난 산책이라고 답하면 숫자를 되돌리고 산책 화면을 닫는다.
final class PhoneLink: NSObject, ObservableObject, WCSessionDelegate {
    static let shared = PhoneLink()

    @Published var walking = false
    @Published var busy = false
    @Published var failed = false
    @Published var end: Double = 0
    /// 산책 시작 시각(ms)
    @Published var ws: Double = 0
    @Published var counts: [String: Int] = [:]
    /// 걸은 거리(km). 폰이 산책 상태와 함께 보낸다
    @Published var km: Double = 0
    /// 꾹꾹이 링(0~1, 평소 산책을 알아가는 중이면 -1). 폰이 산책 카드와 같은 값을 보낸다
    @Published var ring: Double = -1
    /// 방금 누른 칸(잠깐 체크 표시)
    @Published var flash: String?
    private var lastAt: Double = 0

    override init() {
        super.init()
        #if targetEnvironment(simulator)
        // 그림 확인용(snap-1214 가지에만 있다): 시뮬레이터에서 -kkSnap 상태 로 켜면 가짜 산책 상태를 보인다
        if let snap = UserDefaults.standard.string(forKey: "kkSnap") {
            let now = Date().timeIntervalSince1970 * 1000
            lastAt = now
            switch snap {
            case "walking", "learning", "stop":
                walking = true; ws = now - 754_000; km = 1.2
                counts = ["poop": 1, "sniff": 0, "pee": 3]; ring = snap == "learning" ? -1 : 0.7
            case "ended":
                ws = now - 2_254_000; end = now - 60_000; km = 2.0
                counts = ["poop": 1, "sniff": 2, "pee": 5]; ring = 1
            default: break
            }
            return
        }
        #endif
        if WCSession.isSupported() {
            WCSession.default.delegate = self
            WCSession.default.activate()
        }
    }

    @MainActor func apply(_ c: [String: Any]) {
        let at = (c["at"] as? Double) ?? 0
        guard at > 0, at >= lastAt else { return }
        lastAt = max(lastAt, at)
        end = (c["end"] as? Double) ?? 0
        if walking != (c["walking"] as? Bool) { failed = false; flash = nil }
        walking = (c["walking"] as? Bool) ?? false
        ws = (c["ws"] as? Double) ?? 0
        counts = ["poop": (c["poop"] as? Int) ?? 0, "sniff": (c["sniff"] as? Int) ?? 0, "pee": (c["pee"] as? Int) ?? 0]
        km = (c["km"] as? Double) ?? 0
        ring = (c["ring"] as? Double) ?? -1
        WalkKeeper.shared.sync(walking: walking, ws: ws)
    }

    @MainActor func control() {
        guard !busy else { return }
        let s = WCSession.default
        guard s.activationState == .activated else { failed = true; return }
        busy = true
        failed = false
        let m: [String: Any] = ["action": walking ? "stop" : "start", "ws": ws, "t": Date().timeIntervalSince1970 * 1000]
        let finish: (Bool) -> Void = { ok in
            DispatchQueue.main.async {
                self.busy = false
                self.failed = !ok
                WKInterfaceDevice.current().play(ok ? .success : .failure)
            }
        }
        s.sendMessage(m, replyHandler: { reply in
            Task { @MainActor in self.apply(reply) }
            finish(reply["ok"] as? Bool == true)
        }, errorHandler: { _ in finish(false) })
    }

    @MainActor func tap(_ kind: String) {
        guard walking, ws > 0 else { return }
        let now = Date().timeIntervalSince1970 * 1000
        // 폰 소식이 5시간 넘게 없으면 끝난 산책으로 본다(앱도 5시간 지난 산책은 끝낸다). 옛 산책에 눌림을 보내지 않는다
        if lastAt > 0 && now - lastAt > 5 * 3600 * 1000 {
            walking = false
            WalkKeeper.shared.sync(walking: false, ws: 0)
            return
        }
        let m: [String: Any] = ["kind": kind, "ws": ws, "t": now, "id": UUID().uuidString]
        let sentWs = ws, sentAt = lastAt   // 이 눌림을 보낸 산책과 그때의 폰 소식(늦게 온 답이 새 산책을 건드리지 않게)
        counts[kind, default: 0] += 1   // 폰의 답을 기다리지 않고 바로 올린다(폰이 다음 상태로 맞춘다)
        flash = kind
        WKInterfaceDevice.current().play(.click)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { [weak self] in
            if self?.flash == kind { self?.flash = nil }
        }
        let s = WCSession.default
        if s.activationState == .activated && s.isReachable {
            // 폰 답(PR #23 Codex P0, 11/27): ok면 끝, retry(폰이 저장하지 못함)면 같은 아이디로 맡겨 두었다가 다시,
            // 그 밖(끝난 산책이거나 읽지 못한 눌림)이면 올린 숫자를 되돌린다
            s.sendMessage(m, replyHandler: { [weak self] reply in
                if (reply["ok"] as? Bool) == true { return }
                if (reply["retry"] as? Bool) == true {
                    s.transferUserInfo(m)
                    return
                }
                let ended = (reply["ended"] as? Bool) == true
                Task { @MainActor in self?.refused(kind, ended: ended, ws: sentWs, at: sentAt) }
            }, errorHandler: { _ in s.transferUserInfo(m) })
        } else {
            s.transferUserInfo(m)
        }
    }

    /// 폰이 받지 않은 눌림: 올린 숫자를 되돌린다. 끝난 산책이면 산책 화면을 닫는다.
    /// 그사이 폰이 새 상태(다른 산책이거나 같은 산책의 새 횟수)를 보냈으면 그 상태가 맞으므로 건드리지 않는다(PR #24 Codex)
    @MainActor private func refused(_ kind: String, ended: Bool, ws sentWs: Double, at sentAt: Double) {
        guard ws == sentWs, lastAt == sentAt else { return }
        counts[kind] = max(0, (counts[kind] ?? 0) - 1)
        if ended {
            walking = false
            flash = nil
            WalkKeeper.shared.sync(walking: false, ws: 0)
        }
    }

    func session(_ session: WCSession, activationDidCompleteWith activationState: WCSessionActivationState, error: Error?) {
        let c = session.receivedApplicationContext
        Task { @MainActor in self.apply(c) }
    }

    func session(_ session: WCSession, didReceiveApplicationContext applicationContext: [String: Any]) {
        Task { @MainActor in self.apply(applicationContext) }
    }

    func session(_ session: WCSession, didReceiveMessage message: [String: Any]) {
        Task { @MainActor in self.apply(message) }
    }
}

/// 로고 점 셋
private struct Dots: View {
    let size: CGFloat
    var body: some View {
        ZStack {
            Circle().fill(coral).frame(width: size, height: size).offset(x: -size * 0.62, y: size * 0.28)
            Circle().fill(yellow).frame(width: size, height: size).offset(x: 0, y: -size * 0.28)
            Circle().fill(blue).frame(width: size, height: size).offset(x: size * 0.62, y: size * 0.28)
        }
        .frame(width: size * 2.3, height: size * 1.6)
        .accessibilityHidden(true)
    }
}

/// 꾹꾹이 링: 숫자 없이 얼마나 했는지만(산책 카드의 링과 같은 모양). -1이면 점선(평소 산책을 알아가는 중)
private struct TopRing: View {
    let value: Double
    let size: CGFloat
    var body: some View {
        let w = max(2, size * 0.2)
        ZStack {
            Circle().stroke(glyph.opacity(0.2), lineWidth: w)
            if value < 0 {
                Circle().stroke(glyph.opacity(0.55), style: StrokeStyle(lineWidth: w, dash: [w * 0.7, w * 1.1]))
            } else {
                Circle()
                    .trim(from: 0, to: CGFloat(max(0.001, min(1, value))))
                    .stroke(glyph, style: StrokeStyle(lineWidth: w, lineCap: .round))
                    .rotationEffect(.degrees(-90))
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

/// 덩어리 버튼 하나. 화면 전체 크기로 겹쳐 두고, 누르는 자리는 덩어리 모양으로만 받는다(사이 틈은 아무것도 아님).
/// 아이콘만 둔다(산책 카드 B안과 같이 글자 없음). 누르면 0.8초 동안 체크와 밝아짐, 짧은 진동
private struct BlobButton: View {
    @EnvironmentObject var link: PhoneLink
    let kind: String
    let name: String
    let color: Color
    let blob: Blob
    let size: CGSize

    var body: some View {
        let n = link.counts[kind] ?? 0
        let on = link.flash == kind
        let s = size.width * 0.17
        Button { link.tap(kind) } label: {
            ZStack {
                blob.shape.fill(color)
                if on { blob.shape.fill(Color.white.opacity(0.22)) }
                Group {
                    if on {
                        Image(systemName: "checkmark").font(.system(size: s * 0.7, weight: .heavy))
                    } else {
                        KkIcon(kind: kind)
                    }
                }
                .foregroundColor(glyph)
                .frame(width: s, height: s)
                .position(x: blob.icon.x * size.width, y: blob.icon.y * size.height)
            }
            .frame(width: size.width, height: size.height)
            .contentShape(blob.shape)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(name) 기록, 지금 \(n)번")
    }
}

/// 산책 중 화면: 덩어리 셋(왼쪽 아래 똥, 위 킁킁, 오른쪽 꾹)과 노랑 덩어리 구석의 걸은 시간, 거리
private struct BlobPad: View {
    @EnvironmentObject var link: PhoneLink

    var body: some View {
        GeometryReader { geo in
            let size = geo.size, big = size.width > 180
            ZStack(alignment: .topLeading) {
                BlobButton(kind: "sniff", name: "킁킁", color: yellow, blob: Blobs.sniff, size: size)
                BlobButton(kind: "pee", name: "꾹", color: blue, blob: Blobs.pee, size: size)
                BlobButton(kind: "poop", name: "똥", color: coral, blob: Blobs.poop, size: size)
                HStack(alignment: .center, spacing: 4) {
                    TopRing(value: link.ring, size: big ? 14 : 13)
                    HStack(alignment: .firstTextBaseline, spacing: 5) {
                        // 흐르는 시간 글은 가장 긴 값 너비를 잡으므로 너비를 정해 준다(한 시간이 넘으면 줄여 맞춤)
                        Text(timerInterval: Date(timeIntervalSince1970: link.ws / 1000)...Date.distantFuture, countsDown: false)
                            .font(.system(size: big ? 15 : 14, weight: .bold))
                            .monospacedDigit()
                            .minimumScaleFactor(0.7)
                            .frame(width: big ? 46 : 43, alignment: .leading)
                        Text(String(format: "%.1fkm", link.km))
                            .font(.system(size: big ? 13 : 12, weight: .semibold))
                            .monospacedDigit()
                    }
                }
                .lineLimit(1)
                .foregroundColor(glyph)
                .padding(.leading, size.width * 0.075)
                .padding(.top, size.height * 0.05)
                .allowsHitTesting(false)   // 글 위를 눌러도 킁킁 덩어리가 받게
                .accessibilityElement(children: .combine)
            }
            .frame(width: size.width, height: size.height)
        }
        .padding(.horizontal, 4)
        .padding(.bottom, 4)
    }
}

struct WatchHome: View {
    @EnvironmentObject var link: PhoneLink
    @State private var page = UserDefaults.standard.string(forKey: "kkSnap") == "stop" ? 1 : 0   // 그림 확인용(snap-1214)

    private var control: some View {
        Button { link.control() } label: {
            Image(systemName: link.busy ? "hourglass" : link.failed ? "arrow.clockwise.circle.fill" :
                    link.walking ? "stop.circle.fill" : "play.circle.fill")
                .resizable().scaledToFit().foregroundColor(link.walking ? coral : blue)
                .frame(width: link.walking ? 54 : 70, height: link.walking ? 54 : 70)   // 12/14 06: 시작 단추는 조금 더 크게(끝내기 쪽은 그대로)
        }.buttonStyle(.plain).disabled(link.busy)
         .accessibilityLabel(link.walking ? "산책 끝내기" : "산책 시작")
    }

    var body: some View {
        if link.walking && link.ws > 0 {
            TabView(selection: $page) { BlobPad().tag(0); control.tag(1) }.tabViewStyle(.page)
        } else {
            VStack(spacing: 10) {
                if link.end > link.ws && Date().timeIntervalSince1970 * 1000 - link.end < 300000 {
                    let sec = Int((link.end - link.ws) / 1000)
                    Text(String(format: "%d:%02d   %.1fkm", sec / 60, sec % 60, link.km)).monospacedDigit()
                    HStack {
                        ForEach(["poop","sniff","pee"], id: \.self) { k in
                            KkIcon(kind: k).frame(width: 16, height: 16).foregroundColor(k == "poop" ? coral : k == "sniff" ? yellow : blue)
                            Text("\(link.counts[k] ?? 0)")
                        }
                    }
                } else {
                    Dots(size: 12)
                    // 12/14: 워치에서도 산책을 시작한다(1-1). 예전 글(폰에서 시작하면)은 맞지 않아 바꾼다
                    Text("눌러서 산책을 시작하고\n여기서 바로 기록해요")
                        .font(.system(size: 14, weight: .medium))
                        .multilineTextAlignment(.center)
                }
                control
            }
        }
    }
}
