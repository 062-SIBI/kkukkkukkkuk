// 카드의 버튼. 앱 프로세스에서 돌아(LiveActivityIntent) 앱 안 큐에 남기고 카드 숫자를 바로 올린다.
// 큐에 남기지 못하면 숫자도 올리지 않는다. 버튼이 보일 때 누른 것이므로, 그사이 카드가 끝났어도 큐에는 남긴다
// (웹이 시작 시각 ws로 끝난 산책에 붙인다). 오래된 카드(30분 넘게 갱신 없음)에서는 받지 않는다.
// 12/9 A안: 같은 칸을 잇달아 눌러도 누른 만큼 기록한다. 이 산책의 가장 최근 눌림이 0.25초 안(앞뒤) 같은 종류일 때만 두 번 전달로 보고 버린다.
#if canImport(ActivityKit) && canImport(AppIntents)
import ActivityKit
import AppIntents
import Foundation

@available(iOS 17.0, *)
struct RecordTapIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "산책 기록"
    static let isDiscoverable: Bool = false

    @Parameter(title: "종류") var kind: String
    @Parameter(title: "산책 시작") var walkStart: Double
    /// 홈 화면과 잠금 화면 위젯의 단추(12/11 검토): 위젯 화면은 늦게 바뀔 수 있어 끝난 산책의 단추가 남아 있을 수 있다.
    /// 그 산책의 카드가 지금 떠 있을 때만 받는다. 산책 카드와 아일랜드의 단추는 예전처럼 끝난 바로 뒤의 누름도 받는다
    @Parameter(title: "위젯에서", default: false) var fromWidget: Bool

    init() {}

    init(kind: String, walkStart: Double, fromWidget: Bool = false) {
        self.kind = kind
        self.walkStart = walkStart
        self.fromWidget = fromWidget
    }

    func perform() async throws -> some IntentResult {
        let at = Date(), kind = self.kind, ws = self.walkStart, fromWidget = self.fromWidget
        let made = TapIdBox()
        await CardChain.shared.run {
            let snap = CardActs.snapshot(ws)
            guard NativeStart.bump != nil else { return } // 첫 잠금 해제 전
            if let d = WalkDisplay.read() {
                guard d.walking, CardMath.sameWalk(d.ws, ws), at.timeIntervalSince(d.at) < d.lifetime else { made.stray = true; return }
            } else if snap.stale || (fromWidget && snap.live == nil) { made.stray = true; return }
            var seen = TapQueue.shared.pending() ?? []
            let ids = Set(seen.map { $0.id })
            seen += TapQueue.shared.recentTaps(now: at).filter { !ids.contains($0.id) }   // 웹이 이미 가져간 눌림까지
            if CardMath.queueRepeat(seen, kind: kind, walkStart: ws, at: at) { return }
            guard let id = TapQueue.shared.append(kind: kind, at: at, walkStart: ws) else { return }
            if snap.live != nil { made.id = id }
            await CardActs.bump(walkStart: ws, kind: kind, by: 1, lastId: id)
        }.value
        // 홈 화면과 잠금 화면 위젯 숫자도 바로(12/9 시안 2-1, 아일랜드와 카드에서 누른 것도)
        if made.id != nil || made.stray { NativeStart.reloadWidget() }
        // 흰 테두리를 markSec 뒤 비운다. 따로 띄우지 않고 이 인텐트 안에서 기다린다(줄은 비워 둔 채라 그사이 다른 누름은 바로 돈다).
        // 12/9: 5.2초에서 줄였다(누른 칸이 되돌리기로 바뀌지 않으니 오래 남길 까닭이 없다)
        if let id = made.id {
            try? await Task.sleep(nanoseconds: UInt64((CardActs.markSec + 0.2) * 1_000_000_000))
            await CardChain.shared.run { await CardActs.clearLast(walkStart: ws, id: id) }.value
        }
        return .result()
    }
}

/// 줄 안에서 만든 눌림 아이디를 줄 밖으로 꺼내는 상자
private final class TapIdBox: @unchecked Sendable {
    var id: String?
    var stray = false
}
#endif
