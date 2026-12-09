// 강아지 그림 확인: DogView를 자세 5가지 x 밝고 어두운 바탕으로 PNG(4배)로 찍는다. ref.js가 앱(kcSvg)으로 같은 것을 찍는다.
// 쓰는 법: run.sh <출력 폴더>
import SwiftUI
import ImageIO
import UniformTypeIdentifiers

// looks.json과 같은 생김새(def는 nil = 기본형)
let dogLooks: [(String, DogLook?)] = [
    ("def", nil),
    ("black", DogLook(coat: "black", snout: 90, leg: 10, ear: "flop", tail: "curl", fur: "full", waist: 1)),
    ("cream", DogLook(coat: "cream", snout: 50, leg: 50, ear: "semi", tail: "down", fur: "thin", waist: 0)),
    ("brown", DogLook(coat: "brown", snout: 50, leg: 50, ear: "up", tail: "up", fur: "mid", waist: 0)),
]

@main
struct DogCheck {
    @MainActor
    static func main() {
        let out = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "dogcheck_out"
        try? FileManager.default.createDirectory(atPath: out, withIntermediateDirectories: true)
        guard #available(macOS 13.0, *) else { print("macOS 13 이상이 필요합니다"); exit(1) }
        var made = 0
        for (name, look) in dogLooks {
            for pose in DogPose.allCases {
                for dark in [false, true] {
                    let view = DogView(look: look, pose: pose, dark: dark).frame(width: 190, height: 116)
                    let r = ImageRenderer(content: view)
                    r.scale = 4
                    r.isOpaque = false
                    let file = "\(name)_\(pose.rawValue)_\(dark ? "dark" : "light").png"
                    guard let img = r.cgImage else { print("못 찍음: \(file)"); continue }
                    let url = URL(fileURLWithPath: out).appendingPathComponent(file)
                    guard let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) else { continue }
                    CGImageDestinationAddImage(dest, img, nil)
                    if CGImageDestinationFinalize(dest) { made += 1 }
                }
            }
        }
        print("찍은 그림 \(made)장 -> \(out)")
        exit(made == dogLooks.count * DogPose.allCases.count * 2 ? 0 : 1)
    }
}
