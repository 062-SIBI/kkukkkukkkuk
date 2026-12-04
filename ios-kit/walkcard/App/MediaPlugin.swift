// 웹(index.html)의 저장 단추가 부르는 사진 저장 부품(Media). MainViewController가 등록한다(12/4).
// savePhoto({path}): 앱 캐시에 쓴 카드 그림 파일을 사진 앱에 바로 넣는다. 앨범은 만들지 않아 '추가만' 권한을 묻는다.
// 웹은 이 부품이 있으면 공유 창 대신 이것을 쓰고(pwcMedia), 거절이나 실패면 예전처럼 공유 창을 띄운다.
// 그림은 폰 밖으로 나가지 않는다.
import Capacitor
import Foundation
import Photos

@objc(MediaPlugin)
public class MediaPlugin: CAPPlugin, CAPBridgedPlugin {
    public let identifier = "MediaPlugin"
    public let jsName = "Media"
    public let pluginMethods: [CAPPluginMethod] = [
        CAPPluginMethod(name: "savePhoto", returnType: CAPPluginReturnPromise)
    ]

    @objc func savePhoto(_ call: CAPPluginCall) {
        guard let p = call.getString("path"), !p.isEmpty else { call.reject("path 없음"); return }
        let url: URL
        if let u = URL(string: p), u.isFileURL { url = u } else { url = URL(fileURLWithPath: p) }
        guard FileManager.default.fileExists(atPath: url.path) else { call.reject("파일 없음"); return }

        PHPhotoLibrary.requestAuthorization(for: .addOnly) { st in
            guard st == .authorized || st == .limited else { call.reject("denied"); return }
            PHPhotoLibrary.shared().performChanges({
                PHAssetCreationRequest.forAsset().addResource(with: .photo, fileURL: url, options: nil)
            }, completionHandler: { ok, err in
                if ok { call.resolve() } else { call.reject(err?.localizedDescription ?? "저장 못 함") }
            })
        }
    }
}
