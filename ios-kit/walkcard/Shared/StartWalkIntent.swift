// 홈 화면 위젯의 '산책 시작' 단추(12/4, 06 "위젯에서 앱을 열지 않고 시작"). 앱 프로세스에서 돈다(LiveActivityIntent).
// 실제 시작은 앱 쪽 NativeWalk가 맡는다: 위치가 '항상 허용'이면 앱을 띄우지 않고 GPS 기록과 산책 카드를 시작한다.
// 위젯 익스텐션에는 NativeWalk가 없으므로 앱이 켜질 때(AppDelegate) NativeStart.run을 채운다.
// '항상 허용'이 아니면 시작하지 않고 표시만 남긴다(앱을 다음에 열 때 웹이 권한을 바꿀지 묻는다).
import Foundation
#if canImport(WidgetKit)
import WidgetKit
#endif

enum NativeStart {
    /// 앱 프로세스에서만 채워진다. 시작했거나 이미 걷는 중이면 참
    static var run: (() async -> Bool)?
    /// 위젯 종류 이름(WalkStartWidget.kind와 같아야 한다)
    static let widgetKind = "WalkStart"

    static func reloadWidget() {
        #if canImport(WidgetKit)
        WidgetCenter.shared.reloadTimelines(ofKind: widgetKind)
        #endif
    }
}

#if canImport(ActivityKit) && canImport(AppIntents)
import AppIntents

@available(iOS 17.0, *)
struct StartWalkIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "산책 시작"
    static let isDiscoverable: Bool = false

    init() {}

    func perform() async throws -> some IntentResult {
        let ok = await NativeStart.run?() ?? false
        print("[walkcard] widget start \(ok)")
        NativeStart.reloadWidget()
        return .result()
    }
}
#endif
