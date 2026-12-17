// 홈 화면과 잠금 화면 위젯(0.5.3에서 시작, 12/9 시안 2-1로 바꿈: 시안_1209/위젯_시안2-1_단추꽉_1209.png).
// 앱 그룹의 표시값을 먼저 읽고, 아직 없을 때만 산책 카드를 본다.
// 그래서 위젯, 아일랜드, 잠금 화면 카드, 앱, 워치의 숫자가 같다(카드 값은 웹이 보낸 횟수와 카드 큐로 맞춘다, WalkCardController).
// 모습 셋:
//   산책 안 할 때: 링 안 강아지와 '산책 시작'. 링은 오늘 꾹게이지(앱 홈 카드와 같은 값, TodayGauge)만큼 차고 강아지 자세도 그 값을 따른다.
//     오늘 산책이 없으면 회색 빈 링과 서 있는 강아지(06 12/17). 위젯 어디를 눌러도 시작(iOS 17부터 앱을 열지 않는 단추 StartWalkIntent).
//     위치를 '항상 허용'하지 않았으면 StartWalkIntent가 앱을 열어 시작한다.
//   산책 중: 위 줄은 11/23 카드(걸은 시간, 거리, 숫자 없는 링 안 강아지), 아래는 칸 전체가 그 색인 단추 셋(아이콘과 횟수).
//     한 번 누르면 한 번 기록(RecordTapIntent, 잠금 화면 카드 단추와 같은 길). 위젯에는 되돌리기가 없다(지우기는 앱에서).
//   산책 끝 5분: 단추 없이 횟수 줄과 누운 강아지. 링은 그 산책의 꾹게이지(잠금 화면 카드와 같은 값).
//     5분 뒤 '산책 시작'으로 돌아간다(카드가 끝 모습을 5분 남기는 것과 같다).
// 큰 위젯은 위 모습 아래에 '그거 아세요?' 한 줄. 문장은 빌드 때 index.html의 TIPS에서 옮긴다(WidgetTipData.swift).
// 강아지는 앱 kcSvg와 같은 그림(DogDraw.swift). 산책 중과 끝에는 카드에 실린 꾸민 모습, 산책 밖에서는 기본형(앱 그룹이 없어서).
// iOS 16에서는 단추 대신 횟수 글이고, 누르면 앱이 열린다.
import AppIntents   // Button(intent:)는 SwiftUI와 AppIntents를 함께 들여와야 쓸 수 있다
import SwiftUI
import WidgetKit
#if canImport(ActivityKit)
import ActivityKit
#endif

private let coral = Color(red: 1.0, green: 0x6B / 255.0, blue: 0x57 / 255.0)
private let yellow = Color(red: 0xEF / 255.0, green: 0xB0 / 255.0, blue: 0x2F / 255.0)
private let blue = Color(red: 0x3B / 255.0, green: 0x9D / 255.0, blue: 0xF5 / 255.0)
/// 앱 바탕(밝은 화면은 크림, 어두운 화면은 먹색)
private let paper = Color(UIColor { $0.userInterfaceStyle == .dark
    ? UIColor(red: 0.12, green: 0.115, blue: 0.11, alpha: 1)
    : UIColor(red: 0.965, green: 0.952, blue: 0.925, alpha: 1) })
private let ink = Color(UIColor { $0.userInterfaceStyle == .dark ? .white : UIColor(red: 0.12, green: 0.12, blue: 0.12, alpha: 1) })
/// 링 안 동그라미 바탕
private let ringFill = Color(UIColor { $0.userInterfaceStyle == .dark
    ? UIColor(red: 0.19, green: 0.18, blue: 0.17, alpha: 1)
    : UIColor(red: 0.93, green: 0.92, blue: 0.89, alpha: 1) })
/// 색 칸 위 아이콘과 숫자(산책 카드와 같은 먹색)
private let glyph = Color(red: 0.12, green: 0.12, blue: 0.12)

private struct WKind {
    let key: String
    let name: String
    let color: Color
    let icon: String
}

/// 앱 산책 화면과 같은 순서(왼쪽부터 똥, 킁킁, 꾹)
private let wkinds = [
    WKind(key: "poop", name: "똥", color: coral, icon: "kk-poop"),
    WKind(key: "sniff", name: "킁킁", color: yellow, icon: "kk-nose"),
    WKind(key: "pee", name: "꾹", color: blue, icon: "kk-pee")
]

// MARK: - 문장 고르기

enum WidgetTips {
    /// 그 달에 보일 수 있는 줄인가(from, to가 0이면 늘. 12월에서 2월처럼 해를 넘는 범위도 받는다)
    static func inMonth(_ m: Int, from: Int, to: Int) -> Bool {
        if from == 0 || to == 0 { return true }
        return from <= to ? (m >= from && m <= to) : (m >= from || m <= to)
    }

    /// 그날의 한 줄. 같은 날에는 늘 같은 줄이다
    static func pick(_ date: Date) -> String {
        let cal = Calendar(identifier: .gregorian)
        let m = cal.component(.month, from: date)
        let ok = WidgetTipData.rows.filter { inMonth(m, from: $0.1, to: $0.2) }
        guard !ok.isEmpty else { return "오늘 산책도 우리만의 기준으로" }
        let day = cal.ordinality(of: .day, in: .era, for: date) ?? 0
        return ok[day % ok.count].0
    }
}

// MARK: - 산책 카드에서 읽은 값

/// 위젯이 보일 산책 값(떠 있는 산책 카드에서 읽는다)
struct WalkSnap {
    var start: Date
    var km: Double
    /// 링 값(0~1), 기준을 배우는 중이면 -1
    var ring: Double
    var pee: Int
    var poop: Int
    var sniff: Int
    var ended: Bool
    var endedAt: Date?
    /// 오래된 카드(30분 넘게 갱신 없음): 단추를 받지 않으므로 숫자만
    var stale: Bool
    var at: Date?
    var look: DogLook?

    var walkStartMs: Double { start.timeIntervalSince1970 * 1000 }

    func count(_ key: String) -> Int {
        switch key {
        case "poop": return poop
        case "sniff": return sniff
        default: return pee
        }
    }

    /// 강아지 자세: 끝났으면 누움, 기준을 배우는 중이면 킁킁(11/23 카드), 아니면 앱 규칙(kcPose)
    var pose: DogPose {
        if ended { return .lie }
        if ring < 0 { return .sniff }
        return DogPose.pose(ring: ring)
    }

    /// 산책 끝 모습을 거둘 시각(끝나고 5분)
    var endUntil: Date { (endedAt ?? at ?? start).addingTimeInterval(5 * 60) }
}

/// 지금 떠 있는 산책 카드. 걷는 중 카드가 먼저이고, 없으면 끝난 지 5분이 안 된 카드
private func currentWalk(_ now: Date) -> WalkSnap? {
    if let d = WalkDisplay.read() {
        guard d.ws > 0 else { return nil }
        let w = WalkSnap(start: Date(timeIntervalSince1970: d.ws / 1000), km: d.km, ring: d.ring,
                         pee: d.counts.pee, poop: d.counts.poop, sniff: d.counts.sniff, ended: !d.walking,
                         endedAt: d.end.map { Date(timeIntervalSince1970: $0 / 1000) },
                         stale: now.timeIntervalSince(d.at) > d.lifetime, at: d.at, look: d.look)
        return w.ended && now >= w.endUntil ? nil : w
    }
    #if canImport(ActivityKit)
    if #available(iOS 16.2, *) {
        let all = Activity<WalkActivityAttributes>.activities
        func snap(_ a: Activity<WalkActivityAttributes>) -> WalkSnap {
            let s = a.content.state
            return WalkSnap(start: a.attributes.startedAt, km: s.km, ring: s.ring, pee: s.pee, poop: s.poop, sniff: s.sniff,
                            ended: s.ended, endedAt: s.endedAt, stale: a.activityState == .stale, at: s.at, look: a.attributes.look)
        }
        if let a = all.first(where: { ($0.activityState == .active || $0.activityState == .stale) && !$0.content.state.ended }) {
            return snap(a)
        }
        let done = all.filter { $0.activityState != .dismissed && $0.content.state.ended }.map(snap)
            .filter { $0.endUntil > now }
            .max { ($0.endedAt ?? $0.start) < ($1.endedAt ?? $1.start) }
        return done
    }
    #endif
    return nil
}

// MARK: - 타임라인

struct StartEntry: TimelineEntry {
    let date: Date
    let tip: String
    /// 걷는 중이거나 끝난 지 5분 안이면 그 산책
    var walk: WalkSnap? = nil
    /// 06 12/17: 오늘 꾹게이지(0~1, 앱 홈 카드와 같은 값). 오늘 산책이 없거나 아직 모르면 nil
    var day: Double? = nil

    /// 산책 안 할 때 강아지 자세: 오늘 꾹게이지를 따른다(앱 kcPose). 오늘 산책이 없으면 서 있다
    var dayPose: DogPose { day.map { DogPose.pose(ring: $0) } ?? .stand }
}

struct StartProvider: TimelineProvider {
    func placeholder(in context: Context) -> StartEntry {
        StartEntry(date: Date(), tip: WidgetTips.pick(Date()))
    }

    func getSnapshot(in context: Context, completion: @escaping (StartEntry) -> Void) {
        let now = Date()
        if context.isPreview {
            completion(StartEntry(date: now, tip: WidgetTips.pick(now)))
            return
        }
        completion(StartEntry(date: now, tip: WidgetTips.pick(now), walk: currentWalk(now), day: TodayGauge.read()?.ring(at: now)))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<StartEntry>) -> Void) {
        let cal = Calendar.current
        let now = Date()
        // 06 12/17: 오늘 꾹게이지(앱이 남긴 값). 새벽 4시가 지나면 그날 값이 아니므로 빈 링이다
        let today = TodayGauge.read()
        if let w = currentWalk(now) {
            if w.ended {
                // 끝 모습은 5분. 그다음 칸은 '산책 시작'(이 산책까지 더한 오늘 꾹게이지)이고, 다 지나면 다시 물어 날마다의 줄을 받는다
                let back = w.endUntil, flip = TodayGauge.nextDayStart(after: now)
                var entries = [StartEntry(date: now, tip: WidgetTips.pick(now), walk: w, day: today?.ring(at: now))]
                // 끝 모습 사이에 새벽 4시가 지나면 그때 잠금 화면 링의 오늘 꾹게이지를 비운다(12/17 아스트라)
                if flip < back { entries.append(StartEntry(date: flip, tip: WidgetTips.pick(flip), walk: w, day: today?.ring(at: flip))) }
                entries.append(StartEntry(date: back, tip: WidgetTips.pick(back), day: today?.ring(at: back)))
                completion(Timeline(entries: entries, policy: .after(back.addingTimeInterval(60))))
            } else {
                // 걷는 중: 걸은 시간은 글자가 스스로 센다. 숫자는 앱과 카드 단추가 바뀔 때마다 다시 그리게 하고(NativeStart.reloadWidget),
                // 그렇지 못한 때를 위해 15분마다 다시 본다
                completion(Timeline(entries: [StartEntry(date: now, tip: WidgetTips.pick(now), walk: w)],
                                    policy: .after(now.addingTimeInterval(15 * 60))))
            }
            return
        }
        // 자정마다 그날의 줄, 다음 새벽 4시에 오늘 꾹게이지를 비운다
        let midnight = cal.startOfDay(for: now)
        var dates = [now, TodayGauge.nextDayStart(after: now)]
        for d in 1..<7 {
            if let day = cal.date(byAdding: .day, value: d, to: midnight) { dates.append(day) }
        }
        let entries = dates.sorted().map { StartEntry(date: $0, tip: WidgetTips.pick($0), day: today?.ring(at: $0)) }
        completion(Timeline(entries: entries, policy: .atEnd))
    }
}

// MARK: - 작은 조각

/// 로고 점 셋(코랄, 노랑, 파랑 나란히. 시안 2-1의 '산책 시작' 아래)
private struct Dots: View {
    let size: CGFloat
    var body: some View {
        HStack(spacing: size * 0.45) {
            Circle().fill(coral).frame(width: size, height: size)
            Circle().fill(yellow).frame(width: size, height: size)
            Circle().fill(blue).frame(width: size, height: size)
        }
        .accessibilityHidden(true)
    }
}

/// 숫자 없는 링 안의 강아지. ring이 nil이면 링 없이 회색 테두리(오늘 산책이 없을 때), -1이면 점선(기준을 배우는 중).
/// 06 12/17: 산책 안 할 때는 오늘 꾹게이지, 산책 끝 5분은 그 산책의 꾹게이지(잠금 화면 카드와 같은 값)만큼 찬다
private struct DogRing: View {
    @Environment(\.colorScheme) private var scheme
    let ring: Double?
    let look: DogLook?
    let pose: DogPose
    let size: CGFloat
    /// 산책 끝 모습인데 그 산책의 링 값이 없을 때(기준을 배우는 중): 예전처럼 다 채운 검은 테두리
    var ended = false

    var body: some View {
        let w = max(3, size * 0.075)
        ZStack {
            Circle().fill(ringFill).padding(w / 2)
            // 강아지가 링을 채우게 그림 틀을 링만큼 키우고 링 안쪽으로 자른다(그림 틀에는 둘레 여백이 있다)
            DogView(look: look, pose: pose, dark: scheme == .dark)
                .frame(width: size * (pose == .lie ? 1.0 : 1.14))
                .offset(x: size * (pose == .lie ? 0.035 : 0.04), y: pose == .lie ? -size * 0.07 : -size * 0.055)
                .shadow(color: .black.opacity(scheme == .dark ? 0 : 0.28), radius: size * 0.012)
                .frame(width: size, height: size)
                .clipShape(Circle().inset(by: w))
            if ended && (ring ?? -1) < 0 {
                Circle().stroke(ink, lineWidth: w).padding(w / 2)
            } else if let v = ring {
                Circle().stroke(ink.opacity(0.13), lineWidth: w).padding(w / 2)
                if v < 0 {
                    Circle().stroke(ink.opacity(0.5), style: StrokeStyle(lineWidth: w, dash: [w * 0.6, w * 0.9]))
                        .padding(w / 2)
                } else {
                    Circle().trim(from: 0, to: CGFloat(max(0.001, min(1, v))))
                        .stroke(ink, style: StrokeStyle(lineWidth: w, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                        .padding(w / 2)
                }
            } else {
                Circle().stroke(ink.opacity(0.13), lineWidth: w).padding(w / 2)
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

/// 걸은 시간(걷는 중에는 스스로 흐르고, 끝났거나 오래된 카드는 멈춘 값)
private struct Elapsed: View {
    let w: WalkSnap
    var body: some View {
        if w.ended {
            Text(durationText((w.endedAt ?? w.start).timeIntervalSince(w.start)))
        } else if w.stale {
            Text(durationText((w.at ?? w.start).timeIntervalSince(w.start)))
        } else {
            Text(timerInterval: w.start...Date.distantFuture, countsDown: false)
        }
    }
}

private func durationText(_ seconds: TimeInterval) -> String {
    let s = max(0, Int(seconds))
    let h = s / 3600, m = (s % 3600) / 60, sec = s % 60
    return h > 0 ? String(format: "%d:%02d:%02d", h, m, sec) : String(format: "%d:%02d", m, sec)
}

private func kmText(_ km: Double) -> String { String(format: "%.1fkm", km) }

/// 단추 한 칸의 모습: 칸 전체가 그 색, 안에 아이콘과 횟수. vertical이면 아이콘 위, 횟수 아래(작은 위젯)
private struct CellFace: View {
    let kind: WKind
    let n: Int
    let vertical: Bool
    let icon: CGFloat
    let font: CGFloat

    var body: some View {
        let parts = Group {
            Image(kind.icon).renderingMode(.original).resizable().scaledToFit().frame(width: icon, height: icon)
            Text("\(n)").font(.system(size: font, weight: .bold).monospacedDigit())
        }
        Group {
            if vertical {
                VStack(spacing: 4) { parts }
            } else {
                HStack(spacing: 10) { parts }
            }
        }
        .foregroundStyle(glyph)
        .lineLimit(1)
        .minimumScaleFactor(0.6)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(RoundedRectangle(cornerRadius: vertical ? 14 : 18, style: .continuous).fill(kind.color))
        .contentShape(Rectangle())
    }
}

/// 단추 칸: iOS 17부터 앱을 열지 않고 한 번 기록한다(잠금 화면 카드 단추와 같은 RecordTapIntent).
/// 오래된 카드거나 iOS 16이면 누를 수 없는 숫자 칸(누르면 위젯 주소로 앱이 열린다)
private struct TapCellW: View {
    let kind: WKind
    let w: WalkSnap
    let vertical: Bool
    let icon: CGFloat
    let font: CGFloat

    var body: some View {
        let n = w.count(kind.key)
        let face = CellFace(kind: kind, n: n, vertical: vertical, icon: icon, font: font)
        Group {
            if #available(iOS 17.0, *), !w.stale {
                Button(intent: RecordTapIntent(kind: kind.key, walkStart: w.walkStartMs, fromWidget: true)) { face }
                    .buttonStyle(.plain)
            } else {
                face
            }
        }
        .accessibilityLabel("\(kind.name) 기록, 이번 산책 \(n)번")
    }
}

/// 산책 끝 횟수 줄(● 똥 1 ● 킁킁 2 ● 꾹 5)
private struct CountLine: View {
    let w: WalkSnap
    let size: CGFloat
    /// 항목 사이(글자 크기 배수)
    var gap: CGFloat = 0.9
    var body: some View {
        HStack(spacing: size * gap) {
            ForEach(wkinds, id: \.key) { k in
                HStack(spacing: size * 0.3) {
                    Circle().fill(k.color).frame(width: size * 0.6, height: size * 0.6)
                    Text("\(k.name) \(w.count(k.key))").font(.system(size: size, weight: .bold))
                }
            }
        }
        .foregroundColor(ink)
        .lineLimit(1)
        .minimumScaleFactor(0.7)
        .accessibilityElement(children: .combine)
    }
}

private extension View {
    /// iOS 17부터는 위젯 바탕을 containerBackground로 줘야 한다(안 주면 '바탕을 정해 주세요' 화면)
    @ViewBuilder func widgetBackground(_ color: Color) -> some View {
        if #available(iOS 17.0, *) {
            containerBackground(for: .widget) { color }
        } else {
            background(color)
        }
    }
}

/// 항상 허용을 확인한 경우만 뒤에서 시작한다. 그 밖에는 위젯 주소로 앱을 직접 연다.
private struct StartTap<Content: View>: View {
    let content: Content
    init(@ViewBuilder _ c: () -> Content) { content = c() }
    var body: some View {
        if #available(iOS 17.0, *), WalkDisplay.read()?.background == true {
            Button(intent: StartWalkIntent()) { content }.buttonStyle(.plain)
        } else {
            content
        }
    }
}

private struct StopTap: View {
    @Environment(\.widgetFamily) private var family
    let w: WalkSnap
    var size: CGFloat = 36
    /// 누르는 자리(그림보다 크게). 0이면 그림 크기
    var hit: CGFloat = 0
    var body: some View {
        let icon = Image(systemName: "stop.circle.fill").resizable().frame(width: size, height: size).foregroundColor(coral)
            .frame(width: max(size, hit), height: max(size, hit)).contentShape(Rectangle())
        Group {
            if #available(iOS 17.0, *) {
                Button(intent: EndWalkIntent(w.walkStartMs)) { icon }.buttonStyle(.plain)
            } else if family == .systemSmall {
                icon
            } else {
                // 12/14: iOS 16은 위젯 안에서 묻지 못하므로 앱을 열어 '산책을 끝낼까요?'를 띄운다(바로 끝내지 않는다)
                Link(destination: WalkLink.end(w.walkStartMs)) { icon }
            }
        }.accessibilityLabel("산책 끝내기")
    }
}

// MARK: - 산책 중

/// 중간과 큰 위젯의 산책 중 모습. 단추 칸은 위 줄 아래 남은 높이를 다 쓴다(시안 2-1처럼 위젯 높이의 절반 가까이).
/// 큰 위젯은 모두 키우고 맨 아래에 '그거 아세요?' 칸
private struct WalkingMedium: View {
    let w: WalkSnap
    let tip: String?

    var body: some View {
        let big = tip != nil
        VStack(spacing: big ? 12 : 8) {
            HStack(alignment: .center, spacing: 8) {
                Elapsed(w: w)
                    .font(.system(size: big ? 44 : 38, weight: .bold).monospacedDigit())
                    .lineLimit(1).minimumScaleFactor(0.6)
                    .frame(width: big ? 146 : 128, alignment: .leading)
                Text(kmText(w.km))
                    .font(.system(size: big ? 24 : 22, weight: .semibold).monospacedDigit())
                    .lineLimit(1).minimumScaleFactor(0.7)
                Spacer(minLength: 0)
                StopTap(w: w)
            }
            .foregroundColor(ink)
            HStack(spacing: 8) {
                ForEach(wkinds, id: \.key) { k in
                    TapCellW(kind: k, w: w, vertical: false, icon: big ? 36 : 30, font: big ? 36 : 30)
                }
            }
            .frame(maxHeight: .infinity)
            if let tip = tip {
                TipBlock(tip: tip)
            }
        }
        .widgetBackground(paper)
    }
}

/// 작은 위젯의 산책 중 모습(12/14 06 "조그만 위젯 버튼은 애플워치 디자인 쓰자", 뒤이어 "좀만 더 깔끔했으면"):
/// 맨 위 한 줄에 작은 링, 걸은 시간, 거리, 끝내기를 덩어리 밖에 두고, 그 아래 남은 칸에 워치와 같은 덩어리 셋
/// (왼쪽 아래 똥, 위 킁킁, 오른쪽 꾹, WatchBlobs.swift를 같이 쓴다). 덩어리마다 아이콘 아래 횟수로 모양을 맞춘다
/// (위젯은 눌러도 떨림이 없어 숫자로 눌린 것을 보인다). 끝내기가 덩어리 밖에 있어 덩어리를 누르다 산책이 끝나지 않는다.
/// 누르는 자리는 덩어리끼리 겹치지 않는 네모로 나눈다(위젯이 모양대로 누름을 가르지 않아도 엉뚱한 기록이 되지 않게)
private struct WalkingSmall: View {
    let w: WalkSnap
    static let head: CGFloat = 22
    /// 덩어리 칸: 위 줄 아래 남은 칸 전체(워치 화면처럼 칸 모양대로 늘여 그린다)
    static func blobArea(_ sz: CGSize) -> CGRect {
        let top = head + 6
        return CGRect(x: 0, y: top, width: sz.width, height: max(1, sz.height - top))
    }
    /// 위 줄 양 끝을 덩어리 바깥 끝(모양 점의 0.014)에 맞춘다
    static func edge(_ sz: CGSize) -> CGFloat { sz.width * 0.014 }
    var body: some View {
        GeometryReader { g in
            let sz = g.size
            let a = WalkingSmall.blobArea(sz), e = WalkingSmall.edge(sz)
            ZStack(alignment: .topLeading) {
                // 왼쪽에 링과 걸은 시간, 오른쪽에 거리와 끝내기(시간 글자 칸은 늘 같은 너비라 거리는 오른쪽에 붙인다)
                HStack(alignment: .center, spacing: 3) {
                    MiniRing(value: w.ring, size: 12, color: ink)
                    // 거리는 늘 다 보이게 먼저 자리를 잡고, 걸은 시간이 남은 자리에서 줄어든다(작은 폰, 1시간 넘은 산책)
                    Elapsed(w: w)
                        .font(.system(size: 15, weight: .bold).monospacedDigit())
                        .lineLimit(1).minimumScaleFactor(0.45)
                        .frame(minWidth: 28, maxWidth: 46, alignment: .leading)
                    Spacer(minLength: 0)
                    Text(kmText(w.km))
                        .font(.system(size: 11, weight: .semibold).monospacedDigit())
                        .foregroundColor(ink.opacity(0.55))
                        .lineLimit(1).fixedSize()
                }
                .foregroundColor(ink)
                .frame(width: max(40, sz.width - 2 * e - 26), height: WalkingSmall.head)   // 끝내기 단추 앞까지
                .padding(.leading, e)
                .allowsHitTesting(false)
                .accessibilityElement(children: .combine)
                ZStack(alignment: .topLeading) {
                    BlobFace(kind: wkinds[1], w: w, blob: Blobs.sniff, size: a.size)
                    BlobFace(kind: wkinds[2], w: w, blob: Blobs.pee, size: a.size)
                    BlobFace(kind: wkinds[0], w: w, blob: Blobs.poop, size: a.size)
                    if #available(iOS 17.0, *), !w.stale {
                        ForEach(0..<BlobHitMap.cells.count, id: \.self) { i in
                            let c = BlobHitMap.cells[i]
                            BlobHit(kind: wkinds[c.kind], w: w, rect: c.rect, size: a.size, spoken: c.spoken)
                        }
                    } else {
                        // 누를 수 없을 때(iOS 16, 오래된 카드)도 횟수는 읽어 준다
                        Color.clear
                            .accessibilityElement()
                            .accessibilityLabel("똥 \(w.poop)번, 킁킁 \(w.sniff)번, 꾹 \(w.pee)번")
                    }
                }
                .frame(width: a.width, height: a.height)
                .position(x: a.midX, y: a.midY)   // 자리를 옮기는 대신 놓는 자리로(누르는 자리도 그림과 같이 놓이게)
                StopTap(w: w, size: 22, hit: 28)
                    .position(x: sz.width - e - 11, y: WalkingSmall.head / 2)
            }
            .frame(width: sz.width, height: sz.height)
        }
        .widgetBackground(paper)
    }
}

/// 덩어리 하나: 색 모양과 아이콘, 횟수(누름은 BlobHit가 받는다). row면 아이콘과 숫자를 옆으로, at이 있으면 그 자리(0~1)에
private struct BlobFace: View {
    let kind: WKind
    let w: WalkSnap
    let blob: Blob
    let size: CGSize
    var row = false
    var at: CGPoint? = nil
    var body: some View {
        let s = min(size.width, size.height) * 0.17
        let p = at ?? blob.icon
        let icon = Image(kind.icon).renderingMode(.original).resizable().scaledToFit().frame(width: s, height: s)
        let n = Text("\(w.count(kind.key))").font(.system(size: s * 0.8, weight: .bold).monospacedDigit())
        ZStack {
            blob.shape.fill(kind.color)
            Group {
                if row { HStack(spacing: 4) { icon; n } } else { VStack(spacing: 1) { icon; n } }
            }
            .foregroundStyle(glyph)
            .position(x: p.x * size.width, y: p.y * size.height)
        }
        .frame(width: size.width, height: size.height)
        .accessibilityHidden(true)
    }
}

/// 누르는 자리 지도(12/14 아스트라 검토): 위젯은 모양대로 누름을 가르지 않을 수 있어, 칸을 14x14로 나누고
/// 칸 한가운데가 들어가는 덩어리로 정한 뒤 줄마다 이어진 칸을 한 네모로 묶는다(덩어리 사이 틈은 아무 기록도 아님).
/// 그림과 어긋나는 곳은 덩어리 가장자리 반 칸(작은 위젯에서 5pt 안팎)뿐이다. 읽어 주기는 종류마다 가장 큰 네모 하나만.
/// 작은 위젯은 끝내기 단추를 덩어리 칸 밖 위 줄에 두므로 덩어리 칸 전체를 쓴다(12/14 정돈)
enum BlobHitMap {
    struct Cell { let kind: Int; let rect: CGRect; let spoken: Bool }
    static let cells: [Cell] = {
        let n = 14, unit = CGRect(x: 0, y: 0, width: 1, height: 1)
        let paths = [Blobs.poop.shape.path(in: unit), Blobs.sniff.shape.path(in: unit), Blobs.pee.shape.path(in: unit)]   // wkinds 순서(똥, 킁킁, 꾹)
        var runs: [(Int, CGRect)] = []
        for r in 0..<n {
            var c = 0
            let kind = { (col: Int) -> Int? in
                let box = CGRect(x: CGFloat(col) / CGFloat(n), y: CGFloat(r) / CGFloat(n), width: 1 / CGFloat(n), height: 1 / CGFloat(n))
                return paths.firstIndex(where: { $0.contains(CGPoint(x: box.midX, y: box.midY)) })
            }
            while c < n {
                guard let k = kind(c) else { c += 1; continue }
                var e = c + 1
                while e < n, kind(e) == k { e += 1 }
                runs.append((k, CGRect(x: CGFloat(c) / CGFloat(n), y: CGFloat(r) / CGFloat(n), width: CGFloat(e - c) / CGFloat(n), height: 1 / CGFloat(n))))
                c = e
            }
        }
        var big: [Int: Int] = [:]
        for (i, x) in runs.enumerated() where big[x.0] == nil || x.1.width > runs[big[x.0]!].1.width { big[x.0] = i }
        return runs.enumerated().map { Cell(kind: $0.element.0, rect: $0.element.1, spoken: big[$0.element.0] == $0.offset) }
    }()
}

/// 누르는 자리(0~1 네모). 그 칸의 기록 단추
@available(iOS 17.0, *)
private struct BlobHit: View {
    let kind: WKind
    let w: WalkSnap
    let rect: CGRect
    let size: CGSize
    let spoken: Bool
    var body: some View {
        Button(intent: RecordTapIntent(kind: kind.key, walkStart: w.walkStartMs, fromWidget: true)) {
            Color.clear.contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .frame(width: rect.width * size.width, height: rect.height * size.height)
        .position(x: rect.midX * size.width, y: rect.midY * size.height)
        .accessibilityLabel("\(kind.name) 기록, 이번 산책 \(w.count(kind.key))번")
        .accessibilityHidden(!spoken)
    }
}

/// 워치와 같은 숫자 없는 작은 링. -1이면 점선(평소 산책을 알아가는 중)
private struct MiniRing: View {
    let value: Double
    let size: CGFloat
    var color: Color = glyph
    var body: some View {
        let lw = max(2, size * 0.2)
        ZStack {
            Circle().stroke(color.opacity(0.2), lineWidth: lw)
            if value < 0 {
                Circle().stroke(color.opacity(0.55), style: StrokeStyle(lineWidth: lw, dash: [lw * 0.7, lw * 1.1]))
            } else {
                Circle().trim(from: 0, to: CGFloat(max(0.001, min(1, value))))
                    .stroke(color, style: StrokeStyle(lineWidth: lw, lineCap: .round))
                    .rotationEffect(.degrees(-90))
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

// MARK: - 산책 끝(5분)

private struct EndedMedium: View {
    let w: WalkSnap
    let tip: String?
    var body: some View {
        let big = tip != nil
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: big ? 10 : 6) {
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("산책 끝").font(.system(size: big ? 16 : 14, weight: .bold))
                        HStack(alignment: .firstTextBaseline, spacing: 18) {
                            Elapsed(w: w).font(.system(size: big ? 44 : 34, weight: .bold).monospacedDigit())
                            Text(kmText(w.km)).font(.system(size: big ? 24 : 20, weight: .semibold).monospacedDigit())
                        }
                        .lineLimit(1).minimumScaleFactor(0.7)
                    }
                    Spacer(minLength: 0)
                    DogRing(ring: w.ring, look: w.look, pose: .lie, size: big ? 84 : 56, ended: true)
                }
                CountLine(w: w, size: big ? 18 : 15)
                Text("5분 뒤 '산책 시작'으로 돌아가요")
                    .font(.system(size: big ? 14 : 12, weight: .medium))
                    .foregroundColor(ink.opacity(0.55))
            }
            .frame(maxWidth: .infinity, maxHeight: big ? .infinity : nil, alignment: big ? .leading : .topLeading)
            if let tip = tip {
                TipBlock(tip: tip)
            }
        }
        .foregroundColor(ink)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .widgetBackground(paper)
    }
}

/// 작은 위젯의 산책 끝: 위에 시간과 거리, 오른쪽에 누운 강아지 링, 아래에 횟수 줄(중간 위젯 끝 모습을 줄인 것)
private struct EndedSmall: View {
    let w: WalkSnap
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("산책 끝").font(.system(size: 13, weight: .bold))
            HStack(alignment: .center, spacing: 4) {
                VStack(alignment: .leading, spacing: 2) {
                    Elapsed(w: w).font(.system(size: 26, weight: .bold).monospacedDigit()).lineLimit(1).minimumScaleFactor(0.6)
                    Text(kmText(w.km)).font(.system(size: 14, weight: .semibold)).foregroundColor(ink.opacity(0.55))
                }
                Spacer(minLength: 0)
                DogRing(ring: w.ring, look: w.look, pose: .lie, size: 62, ended: true)
            }
            Spacer(minLength: 0)
            CountLine(w: w, size: 13, gap: 0.6)
        }
        .foregroundColor(ink)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .widgetBackground(paper)
    }
}

// MARK: - 산책 안 할 때

/// 큰 위젯 맨 아래 '그거 아세요?' 칸(둥근 바탕 위 한두 줄)
private struct TipBlock: View {
    let tip: String
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("그거 아세요?")
                .font(.system(size: 13, weight: .bold))
                .foregroundColor(ink.opacity(0.55))
            Text(tip)
                .font(.system(size: 17, weight: .semibold))
                .foregroundColor(ink)
                .lineLimit(2)
                .minimumScaleFactor(0.85)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
        .frame(maxWidth: .infinity, minHeight: 92, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(ringFill))
    }
}

/// 화면 읽기 프로그램이 읽을 말(오늘 꾹게이지가 있으면 함께)
private func startLabel(_ day: Double?) -> String {
    guard let d = day else { return "꾹꾹이 산책 시작" }
    return "꾹꾹이 산책 시작, 오늘 꾹게이지 \(Int((d * 100).rounded()))"
}

private struct StartMedium: View {
    let tip: String?
    /// 오늘 꾹게이지(0~1), 없으면 nil
    let day: Double?
    let pose: DogPose
    var body: some View {
        let big = tip != nil
        VStack(spacing: 12) {
            StartTap {
                HStack(spacing: big ? 22 : 18) {
                    DogRing(ring: day, look: nil, pose: pose, size: big ? 150 : 104)
                    VStack(alignment: .leading, spacing: 6) {
                        Text("산책 시작").font(.system(size: big ? 32 : 28, weight: .bold)).foregroundColor(ink)
                        Text("누르면 바로 시작해요").font(.system(size: big ? 15 : 13, weight: .medium)).foregroundColor(ink.opacity(0.55))
                        Dots(size: big ? 13 : 11).padding(.top, 4)
                    }
                    Spacer(minLength: 0)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .contentShape(Rectangle())
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(startLabel(day))
            if let tip = tip {
                TipBlock(tip: tip)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .widgetBackground(paper)
    }
}

private struct StartSmall: View {
    let day: Double?
    let pose: DogPose
    var body: some View {
        StartTap {
            VStack(spacing: 8) {
                DogRing(ring: day, look: nil, pose: pose, size: 92)
                Text("산책 시작").font(.system(size: 17, weight: .bold)).foregroundColor(ink)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .contentShape(Rectangle())
        }
        .widgetBackground(paper)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(startLabel(day))
    }
}

// MARK: - 잠금 화면

/// 잠금 화면 동그라미: 링 안 강아지. 산책 중이면 누르면 앱(위젯 주소), 아니면 산책 시작.
/// 06 12/17: 산책 안 할 때(끝난 지 5분 안 포함)는 오늘 꾹게이지만큼 찬 링과 그 값에 맞는 자세
private struct LockCircle: View {
    let w: WalkSnap?
    let day: Double?
    let dayPose: DogPose
    private func arc(_ v: Double) -> some View {
        Circle().trim(from: 0, to: CGFloat(max(0.001, min(1, v))))
            .stroke(style: StrokeStyle(lineWidth: 3.5, lineCap: .round))
            .rotationEffect(.degrees(-90)).padding(2)
    }
    var body: some View {
        let walking = w.map { !$0.ended } ?? false
        let face = ZStack {
            AccessoryWidgetBackground()
            if let w = w, walking {
                if w.ring >= 0 {
                    arc(w.ring)
                } else {
                    Circle().stroke(style: StrokeStyle(lineWidth: 3.5, dash: [2.5, 3.5])).padding(2)
                }
            } else {
                Circle().stroke(lineWidth: 3.5).opacity(0.35).padding(2)
                if let d = day { arc(d) }
            }
            DogView(look: w?.look, pose: walking ? (w?.pose ?? .stand) : dayPose, dark: true).padding(11)
        }
        if walking {
            face.accessibilityLabel("꾹꾹이 산책 중, 앱 열기")
        } else {
            StartTap { face }.accessibilityLabel(startLabel(day))
        }
    }
}

/// 잠금 화면 네모: 산책 중이면 시간, 거리, 단추 셋. 아니면 강아지(오늘 꾹게이지에 맞는 자세)와 '산책 시작'
private struct LockRect: View {
    let w: WalkSnap?
    let day: Double?
    let dayPose: DogPose
    var body: some View {
        if let w = w, !w.ended {
            VStack(alignment: .leading, spacing: 3) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Elapsed(w: w).font(.system(size: 17, weight: .bold).monospacedDigit()).lineLimit(1).minimumScaleFactor(0.7)
                        .frame(width: 62, alignment: .leading)
                    Text(kmText(w.km)).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                }
                HStack(spacing: 4) {
                    ForEach(wkinds, id: \.key) { k in LockPill(kind: k, w: w) }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        } else {
            StartTap {
                HStack(spacing: 8) {
                    DogView(look: nil, pose: dayPose, dark: true).frame(width: 44, height: 28)
                    Text("산책 시작").font(.system(size: 16, weight: .bold))
                    Spacer(minLength: 0)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(AccessoryWidgetBackground().clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous)))
            }
            .accessibilityLabel(startLabel(day))
        }
    }
}

/// 잠금 화면 네모 안 단추(아이폰이 한 가지 색으로 바꿔 보인다)
private struct LockPill: View {
    let kind: WKind
    let w: WalkSnap
    var body: some View {
        let n = w.count(kind.key)
        let face = HStack(spacing: 3) {
            Image(kind.icon).renderingMode(.template).resizable().scaledToFit().frame(width: 12, height: 12)
            Text("\(n)").font(.system(size: 13, weight: .bold).monospacedDigit())
        }
        .frame(maxWidth: .infinity, minHeight: 22)
        .background(AccessoryWidgetBackground().clipShape(Capsule()))
        Group {
            if #available(iOS 17.0, *), !w.stale {
                Button(intent: RecordTapIntent(kind: kind.key, walkStart: w.walkStartMs, fromWidget: true)) { face }.buttonStyle(.plain)
            } else {
                face
            }
        }
        .accessibilityLabel("\(kind.name) 기록, 이번 산책 \(n)번")
    }
}

/// 날짜 위 한 줄: '산책 중 12:34 꾹 3' 또는 '꾹꾹이 산책 시작'
private struct LockInline: View {
    let w: WalkSnap?
    var body: some View {
        if let w = w, !w.ended {
            if w.stale {
                Text("산책 중 \(durationText((w.at ?? w.start).timeIntervalSince(w.start))) 꾹 \(w.pee)")
            } else {
                Text("산책 중 ") + Text(w.start, style: .timer) + Text(" 꾹 \(w.pee)")
            }
        } else {
            Text("꾹꾹이 산책 시작")
        }
    }
}

// MARK: - 고르기

struct StartView: View {
    @Environment(\.widgetFamily) private var family
    let entry: StartEntry

    private var destination: URL {
        guard let w = entry.walk else { return WalkLink.start }
        // 12/14: 잠금 화면은 끝난 지 5분 안이어도 '산책 시작' 모습이므로 누르면 새 산책을 시작한다
        if w.ended, [.accessoryCircular, .accessoryRectangular, .accessoryInline].contains(family) { return WalkLink.start }
        if #available(iOS 17.0, *) { return WalkLink.open }
        // iOS 16 작은 위젯은 단추를 못 두므로 누르면 앱을 열어 '산책을 끝낼까요?'를 띄운다(12/14, 바로 끝내지 않는다)
        return family == .systemSmall && !w.ended ? WalkLink.end(w.walkStartMs) : WalkLink.open
    }
    var body: some View { face.widgetURL(destination) }
    @ViewBuilder private var face: some View {
        let w = entry.walk
        switch family {
        case .accessoryCircular:
            LockCircle(w: w, day: entry.day, dayPose: entry.dayPose).widgetBackground(.clear)
        case .accessoryRectangular:
            LockRect(w: w, day: entry.day, dayPose: entry.dayPose).widgetBackground(.clear)
        case .accessoryInline:
            LockInline(w: w).widgetBackground(.clear)
        case .systemLarge:
            if let w = w {
                if w.ended { EndedMedium(w: w, tip: entry.tip) } else { WalkingMedium(w: w, tip: entry.tip) }
            } else {
                StartMedium(tip: entry.tip, day: entry.day, pose: entry.dayPose)
            }
        case .systemMedium:
            if let w = w {
                if w.ended { EndedMedium(w: w, tip: nil) } else { WalkingMedium(w: w, tip: nil) }
            } else {
                StartMedium(tip: nil, day: entry.day, pose: entry.dayPose)
            }
        default:   // .systemSmall
            if let w = w {
                if w.ended { EndedSmall(w: w) } else { WalkingSmall(w: w) }
            } else {
                StartSmall(day: entry.day, pose: entry.dayPose)
            }
        }
    }
}

struct WalkStartWidget: Widget {
    let kind = NativeStart.widgetKind

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: StartProvider()) { entry in
            StartView(entry: entry)
        }
        .configurationDisplayName("산책")
        .description("산책을 시작하고, 걷는 중에는 똥, 킁킁, 꾹을 바로 기록해요.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge, .accessoryCircular, .accessoryRectangular, .accessoryInline])
    }
}
