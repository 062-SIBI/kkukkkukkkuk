// 홈 화면 위젯의 '산책 끝' 단추(12/13). 앱 프로세스에서 돈다(LiveActivityIntent). 앱을 열지 않는다.
// 실제 끝내기는 앱 쪽 NativeWalk.end가 맡는다(워치의 '산책 끝'과 같은 길): 아이폰 쪽에서 시작한 산책이면 거기서 끝내고,
// 앱 화면이 맡은 산책이면 카드 눌림과 같은 큐에 '끝'을 남겨 웹이 누른 시각으로 끝낸다. 끝난 산책이나 다른 산책의 늦은 누름은 웹이 버린다.
#if canImport(ActivityKit) && canImport(AppIntents)
import AppIntents
import Foundation

@available(iOS 17.0, *)
struct EndWalkIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "산책 끝내기"
    static let isDiscoverable: Bool = false

    @Parameter(title: "산책 시작") var walkStart: Double

    init() {}

    init(walkStart: Double) {
        self.walkStart = walkStart
    }

    func perform() async throws -> some IntentResult {
        let ok = await NativeStart.end?(self.walkStart) ?? false
        print("[walkcard] widget end \(ok)")
        NativeStart.reloadWidget()
        return .result()
    }
}
#endif
