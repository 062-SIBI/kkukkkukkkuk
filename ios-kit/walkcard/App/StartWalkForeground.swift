// 위젯 '산책 시작'에서 '항상 허용'이 없을 때 앱을 앞으로 열어 시작하게 한다(12/9).
// ForegroundContinuableIntent는 앱 익스텐션에서 쓸 수 없어서(빌드 오류) 앱 타깃에만 들어가는 이 파일에서 붙인다.
#if canImport(ActivityKit) && canImport(AppIntents)
import AppIntents

@available(iOS 17.0, *)
extension StartWalkIntent: ForegroundContinuableIntent {
    func continueInApp() -> Error {
        needsToContinueInForegroundError("앱에서 산책을 시작해요") {
            await MainActor.run { NativeStart.openStart?() }
        }
    }
}
#endif
