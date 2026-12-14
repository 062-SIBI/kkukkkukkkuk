// 위젯 그림 확인: WalkStartWidget.swift의 모습들을 위젯 크기로 PNG(3배)로 찍는다.
// 시뮬레이터에 깔아 켜면 Documents에 찍고 스스로 끝난다(run.sh)
import SwiftUI
import UIKit

private let tileLight = Color(red: 0xF6 / 255.0, green: 0xF3 / 255.0, blue: 0xEC / 255.0)
private let tileDark = Color(red: 0x1F / 255.0, green: 0x1D / 255.0, blue: 0x1C / 255.0)
private let lockBg = LinearGradient(colors: [Color(red: 0.33, green: 0.38, blue: 0.50), Color(red: 0.12, green: 0.14, blue: 0.22)],
                                    startPoint: .top, endPoint: .bottom)

/// 홈 화면 칸: 둥근 바탕과 위젯 안쪽 여백(16)
struct HomeTile<C: View>: View {
    let w: CGFloat, h: CGFloat, dark: Bool
    let content: C
    init(_ w: CGFloat, _ h: CGFloat, dark: Bool, @ViewBuilder _ c: () -> C) { self.w = w; self.h = h; self.dark = dark; content = c() }
    var body: some View {
        content
            .padding(16)
            .frame(width: w, height: h)
            .background(RoundedRectangle(cornerRadius: 22, style: .continuous).fill(dark ? tileDark : tileLight))
            .padding(12)
            .background(Color(white: dark ? 0.05 : 0.82))
            .environment(\.colorScheme, dark ? .dark : .light)
    }
}

/// 잠금 화면 칸: 파란 바탕 위 흰 글씨(아이폰은 한 가지 색으로 바꿔 보인다)
struct LockTile<C: View>: View {
    let w: CGFloat, h: CGFloat
    let content: C
    init(_ w: CGFloat, _ h: CGFloat, @ViewBuilder _ c: () -> C) { self.w = w; self.h = h; content = c() }
    var body: some View {
        content
            .frame(width: w, height: h)
            .foregroundStyle(.white)
            .padding(14)
            .background(lockBg)
            .environment(\.colorScheme, .dark)
    }
}

@MainActor
func save<V: View>(_ name: String, _ v: V, to dir: URL) -> Bool {
    let r = ImageRenderer(content: v)
    r.scale = 3
    guard let img = r.uiImage, let data = img.pngData() else { print("[widgetcheck] 못 찍음 \(name)"); return false }
    do { try data.write(to: dir.appendingPathComponent(name + ".png")); return true } catch { print("[widgetcheck] 저장 실패 \(name) \(error)"); return false }
}

@MainActor
func renderAll() {
    let dir = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("widgetcheck")
    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    let now = Date()
    let walking = WalkSnap(start: now.addingTimeInterval(-754), km: 1.2, ring: 0.7, pee: 3, poop: 1, sniff: 0,
                           ended: false, endedAt: nil, stale: false, at: now, look: nil)
    let ended = WalkSnap(start: now.addingTimeInterval(-2254), km: 2.0, ring: 1, pee: 5, poop: 1, sniff: 2,
                         ended: true, endedAt: now, stale: false, at: now, look: nil)
    let learning = WalkSnap(start: now.addingTimeInterval(-192), km: 0.2, ring: -1, pee: 1, poop: 0, sniff: 0,
                            ended: false, endedAt: nil, stale: false, at: now, look: nil)
    let stale = WalkSnap(start: now.addingTimeInterval(-3754), km: 2.4, ring: 0.9, pee: 6, poop: 1, sniff: 3,
                         ended: false, endedAt: nil, stale: true, at: now.addingTimeInterval(-1900), look: nil)
    let busy = WalkSnap(start: now.addingTimeInterval(-4123), km: 3.4, ring: 1, pee: 12, poop: 3, sniff: 10,
                        ended: false, endedAt: nil, stale: false, at: now, look: nil)
    let tip = WidgetTips.pick(now)
    var ok = 0, all = 0
    func go<V: View>(_ n: String, _ v: V) { all += 1; if save(n, v, to: dir) { ok += 1 } }

    for dark in [false, true] {
        let s = dark ? "dark" : "light"
        go("medium_walking_\(s)", HomeTile(364, 170, dark: dark) { WalkingMedium(w: walking, tip: nil) })
        go("medium_start_\(s)", HomeTile(364, 170, dark: dark) { StartMedium(tip: nil) })
        go("medium_ended_\(s)", HomeTile(364, 170, dark: dark) { EndedMedium(w: ended, tip: nil) })
        go("small_walking_\(s)", HomeTile(170, 170, dark: dark) { WalkingSmall(w: walking) })
        go("small_start_\(s)", HomeTile(170, 170, dark: dark) { StartSmall() })
        go("small_learning_\(s)", HomeTile(170, 170, dark: dark) { WalkingSmall(w: learning) })
        go("small_ended_\(s)", HomeTile(170, 170, dark: dark) { EndedSmall(w: ended) })
        go("small_stale_\(s)", HomeTile(170, 170, dark: dark) { WalkingSmall(w: stale) })
        go("small_walking_mini_\(s)", HomeTile(158, 158, dark: dark) { WalkingSmall(w: walking) })
        go("small_busy_\(s)", HomeTile(170, 170, dark: dark) { WalkingSmall(w: busy) })
        go("small_busy_mini_\(s)", HomeTile(158, 158, dark: dark) { WalkingSmall(w: busy) })
        go("large_walking_\(s)", HomeTile(364, 382, dark: dark) { WalkingMedium(w: walking, tip: tip) })
        go("large_start_\(s)", HomeTile(364, 382, dark: dark) { StartMedium(tip: tip) })
        go("large_ended_\(s)", HomeTile(364, 382, dark: dark) { EndedMedium(w: ended, tip: tip) })
    }
    // 누르는 자리 지도 확인(Claude 확인용): 작은 위젯 위에 누름 네모를 종류 색 테두리로
    go("small_hitmap", HomeTile(170, 170, dark: false) {
        ZStack {
            WalkingSmall(w: walking)
            GeometryReader { g in
                let a = WalkingSmall.blobArea(g.size)
                ZStack(alignment: .topLeading) {
                    ForEach(0..<BlobHitMap.cells.count, id: \.self) { i in
                        let c = BlobHitMap.cells[i]
                        Rectangle().stroke([Color.red, Color.green, Color.purple][c.kind], lineWidth: c.spoken ? 2 : 0.7)
                            .frame(width: c.rect.width * a.width, height: c.rect.height * a.height)
                            .position(x: c.rect.midX * a.width, y: c.rect.midY * a.height)
                    }
                }
                .frame(width: a.width, height: a.height)
                .offset(x: a.minX, y: a.minY)
                Rectangle().stroke(Color.orange, lineWidth: 1.5).frame(width: 28, height: 28)
                    .position(x: g.size.width - WalkingSmall.edge(g.size) - 11, y: WalkingSmall.head / 2)
            }
        }
    })
    print("[widgetcheck] 누르는 네모 \(BlobHitMap.cells.count)개")
    go("lock_circle_walking", LockTile(76, 76) { LockCircle(w: walking) })
    go("lock_circle_start", LockTile(76, 76) { LockCircle(w: nil) })
    go("lock_rect_walking", LockTile(172, 76) { LockRect(w: walking) })
    go("lock_rect_start", LockTile(172, 76) { LockRect(w: nil) })
    go("lock_inline_walking", LockTile(250, 26) { LockInline(w: walking).font(.system(size: 15, weight: .semibold)) })
    go("lock_inline_start", LockTile(250, 26) { LockInline(w: nil).font(.system(size: 15, weight: .semibold)) })
    print("[widgetcheck] 찍은 그림 \(ok)/\(all) -> \(dir.path)")
    try? "\(ok)/\(all)".write(to: dir.appendingPathComponent("done.txt"), atomically: true, encoding: .utf8)
}

@main
struct WidgetCheckApp: App {
    var body: some Scene {
        WindowGroup {
            Text("widgetcheck")
                .task {
                    try? await Task.sleep(nanoseconds: 500_000_000)
                    renderAll()
                    exit(0)
                }
        }
    }
}
