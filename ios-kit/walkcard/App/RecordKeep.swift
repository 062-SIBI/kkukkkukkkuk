// 앱 기록(웹 저장소의 kkuk.v3) 사본(12/13). 웹이 저장할 때마다 같은 글을 이 파일에도 둔다(PaddWidget.keepPut).
// 앱을 강제로 끄거나 전원이 꺼진 뒤, 첫 잠금 해제 전에 뒤에서 켜진 때 웹 저장소가 비어 보이면 웹이 여기서 되살린다(keepGet).
// 파일은 Application Support/walkcard/record-keep.txt. 첫 줄은 저장 번호(rv), 그 아래는 기록 글 그대로이고 통째로 바꿔 쓴다(쓰다 꺼져도 옛 파일이 남는다).
// 걸은 길이 들어 있으므로 아이클라우드 백업에서 빼고(NativeWalk와 같다) 폰 밖으로 보내지 않는다.
import Foundation
import UIKit

enum RecordKeep {
    enum Got {
        case none
        case locked
        case have(rv: Double, data: String)
    }

    private static let q = DispatchQueue(label: "app.padd.walk.keep")
    private static var file: URL { TapQueue.defaultDirectory().appendingPathComponent("record-keep.txt") }
    /// 파일에 있는 저장 번호(읽었거나 쓴 뒤에 안다. 없으면 -1). q 안에서만 읽고 쓴다
    private static var known: Double?

    /// 잠금이 풀려 있는지(메인에서만 읽을 수 있다)를 알아 온 뒤 사본 줄(q)에서 일을 한다. 아래 셋은 이 안에서만 부른다
    static func run(_ work: @escaping (_ unlocked: Bool) -> Void) {
        DispatchQueue.main.async {
            let unlocked = UIApplication.shared.isProtectedDataAvailable
            q.async { work(unlocked) }
        }
    }

    /// 파일이 없다는 것까지 확인한 때만 none. 잠금 해제 전이라 읽지 못하면 locked(웹은 빈 기록으로 시작하지 않고 기다린다)
    static func read(unlocked: Bool) -> Got {
        let d: Data
        do {
            d = try Data(contentsOf: file)
        } catch let e as CocoaError where e.code == .fileReadNoSuchFile {
            return .none
        } catch {
            return unlocked ? .none : .locked
        }
        guard let s = String(data: d, encoding: .utf8), let i = s.firstIndex(of: "\n"),
              let rv = Double(String(s[..<i])), s.index(after: i) < s.endIndex else { return .none }
        return .have(rv: rv, data: String(s[s.index(after: i)...]))
    }

    /// 사본보다 옛 번호의 기록은 받지 않는다(빈 화면이나 옛 기록이 새 사본을 덮지 않게). 읽지 못한 파일 위에도 쓰지 않는다
    static func put(rv: Double, data: String, unlocked: Bool) -> Bool {
        if known == nil {
            switch read(unlocked: unlocked) {
            case .locked: return false
            case .have(let old, _): known = old
            case .none: known = -1
            }
        }
        if let k = known, k > rv { return false }
        do {
            try FileManager.default.createDirectory(at: TapQueue.defaultDirectory(), withIntermediateDirectories: true)
            try Data(("\(rv)\n" + data).utf8).write(to: file, options: .atomic)
        } catch {
            return false
        }
        known = rv
        var u = file
        var v = URLResourceValues()
        v.isExcludedFromBackup = true
        try? u.setResourceValues(v)
        return true
    }

    /// '모두 지우기'. 지워졌거나 처음부터 없으면 참(웹은 참을 받은 뒤에만 기록을 지운다)
    static func clear() -> Bool {
        known = nil
        do {
            try FileManager.default.removeItem(at: file)
        } catch let e as CocoaError where e.code == .fileNoSuchFile {
            return true
        } catch {
            return false
        }
        return true
    }
}
