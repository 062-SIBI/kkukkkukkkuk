// 꾹꾹이 워치 앱(0.5.3, 06 "이번 업데이트 때 위젯이랑 워치", 11/23 '워치용 버튼').
// 손목에서 똥, 킁킁, 꾹을 남긴다. 12/13: 산책 시작과 끝도 여기서 청한다(폰 앱을 열지 않아도 폰이 뒤에서 받는다. 기록과 위치는 폰에만 있다).
// 버튼 색은 앱 산책 화면, 산책 카드와 같다(똥 코랄, 킁킁 노랑, 꾹 파랑). 산책 중 화면은 06 손그림(11/27)대로
// 덩어리 셋이 화면을 채우고(WatchBlobs.swift), 걸은 시간과 거리는 노랑 덩어리 왼쪽 위 구석에 작게 둔다.
// 누른 것은 폰의 WatchLink가 산책 카드와 같은 큐에 남기고, 폰 앱 화면이 걷는 동안 가져간다.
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
    var body: some Scene {
        WindowGroup {
            WatchHome().environmentObject(link)
        }
    }
}

/// 폰과 주고받기. 폰은 산책 상태를 applicationContext로 보내고(가장 최근 것만), 워치는 누른 것을 메시지로 보낸다.
/// 폰이 닿지 않거나 메시지가 실패하면 transferUserInfo로 맡겨 두었다가 닿을 때 보낸다(순서대로, 잃지 않게).
/// 폰이 저장하지 못했다고 답해도 같은 아이디로 다시 맡기고, 끝난 산책이라고 답하면 숫자를 되돌리고 산책 화면을 닫는다.
final class PhoneLink: NSObject, ObservableObject, WCSessionDelegate {
    static let shared = PhoneLink()

    @Published var walking = false
    /// 산책 시작 시각(ms)
    @Published var ws: Double = 0
    @Published var counts: [String: Int] = [:]
    /// 걸은 거리(km). 폰이 산책 상태와 함께 보낸다
    @Published var km: Double = 0
    /// 방금 누른 칸(잠깐 체크 표시)
    @Published var flash: String?
    /// 단추 아래 짧은 글(12/13): 끝난 산책의 값이나 폰에 닿지 않을 때의 안내
    @Published var note: String?
    private var lastAt: Double = 0

    override init() {
        super.init()
        if WCSession.isSupported() {
            WCSession.default.delegate = self
            WCSession.default.activate()
        }
    }

    @MainActor func apply(_ c: [String: Any]) {
        let at = (c["at"] as? Double) ?? 0
        if at > 0 && at < lastAt { return }   // 늦게 온 옛 상태
        lastAt = max(lastAt, at)
        walking = (c["walking"] as? Bool) ?? false
        ws = (c["ws"] as? Double) ?? 0
        counts = ["poop": (c["poop"] as? Int) ?? 0, "sniff": (c["sniff"] as? Int) ?? 0, "pee": (c["pee"] as? Int) ?? 0]
        km = (c["km"] as? Double) ?? 0
        // 12/13 끝 모습: 끝난 지 5분 안이면 걸은 시간, 거리, 횟수를 보인다(산책 카드의 끝 모습과 같은 값)
        if !walking, ws > 0, let end = c["endAt"] as? Double, end.isFinite, Date().timeIntervalSince1970 * 1000 - end < 5 * 60_000 {
            let mins = Int(max(0, end - ws) / 60_000), poop = counts["poop"] ?? 0, sniff = counts["sniff"] ?? 0, pee = counts["pee"] ?? 0
            note = "산책 끝 \(mins)분 " + String(format: "%.1fkm", km) + "\n똥 \(poop) 킁킁 \(sniff) 꾹 \(pee)"
        } else {
            note = nil
        }
    }

    /// 산책 시작과 끝(12/13). 폰이 뒤에서 깨어나 받고, 답으로 온 산책 상태를 그대로 화면에 쓴다(apply).
    /// 끝은 폰에 닿지 않아도 맡겨 두면 누른 시각으로 끝난다. 시작은 늦게 닿으면 엉뚱한 때 시작되므로 맡기지 않는다
    @MainActor func command(_ cmd: String) {
        let s = WCSession.default
        let m: [String: Any] = ["cmd": cmd, "ws": ws, "t": Date().timeIntervalSince1970 * 1000, "id": UUID().uuidString]
        WKInterfaceDevice.current().play(.click)
        guard s.activationState == .activated, s.isReachable else {
            lost(cmd, m)
            return
        }
        s.sendMessage(m, replyHandler: { [weak self] r in
            let open = (r["open"] as? Bool) == true, known = r["walking"] != nil
            if (r["retry"] as? Bool) == true { s.transferUserInfo(m) }   // 폰이 끝을 남기지 못했다: 같은 아이디로 맡겨 둔다
            Task { @MainActor in
                if known { self?.apply(r) } else if cmd == "end" { self?.walking = false }
                if open { self?.note = "폰에서 앱을 한 번 열어 주세요" }
            }
        }, errorHandler: { [weak self] _ in self?.lost(cmd, m) })
    }

    /// 폰에 닿지 않았다. 끝은 맡겨 두고 산책 화면을 닫는다. 시작은 맡기지 않고 알린다
    private func lost(_ cmd: String, _ m: [String: Any]) {
        if cmd == "end" { WCSession.default.transferUserInfo(m) }
        Task { @MainActor in
            if cmd == "end" { self.walking = false } else { self.note = "폰이 가까이 있을 때 시작돼요" }
        }
    }

    @MainActor func tap(_ kind: String) {
        guard walking, ws > 0 else { return }
        let now = Date().timeIntervalSince1970 * 1000
        // 폰 소식이 5시간 넘게 없으면 끝난 산책으로 본다(앱도 5시간 지난 산책은 끝낸다). 옛 산책에 눌림을 보내지 않는다
        if lastAt > 0 && now - lastAt > 5 * 3600 * 1000 {
            walking = false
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
        }
    }

    func session(_ session: WCSession, activationDidCompleteWith activationState: WCSessionActivationState, error: Error?) {
        let c = session.receivedApplicationContext
        Task { @MainActor in self.apply(c) }
    }

    func session(_ session: WCSession, didReceiveApplicationContext applicationContext: [String: Any]) {
        Task { @MainActor in self.apply(applicationContext) }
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

/// 산책 시작과 끝 단추(12/13). 글자 없이 아이콘만 두고 이름은 보이스오버에만 둔다(06: 단추는 아이콘과 숫자만)
private struct CmdButton: View {
    @EnvironmentObject var link: PhoneLink
    let cmd: String
    let icon: String
    let name: String
    let color: Color

    var body: some View {
        Button { link.command(cmd) } label: {
            Image(systemName: icon).font(.system(size: 30, weight: .bold)).foregroundColor(glyph)
                .frame(width: 78, height: 78).background(Circle().fill(color))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(name)
    }
}

struct WatchHome: View {
    @EnvironmentObject var link: PhoneLink

    var body: some View {
        if link.walking && link.ws > 0 {
            // 덩어리 화면은 그대로 두고, 옆으로 넘긴 둘째 장에 '산책 끝' 단추를 둔다(걷다가 잘못 눌러 끝나지 않게)
            TabView {
                BlobPad()
                CmdButton(cmd: "end", icon: "stop.fill", name: "산책 끝내기", color: coral)
            }
            .tabViewStyle(.page)
        } else {
            VStack(spacing: 6) {
                Dots(size: 7)
                CmdButton(cmd: "start", icon: "figure.walk", name: "산책 시작", color: yellow)
                if let n = link.note {
                    Text(n).font(.system(size: 13, weight: .medium)).multilineTextAlignment(.center)
                }
            }
        }
    }
}
