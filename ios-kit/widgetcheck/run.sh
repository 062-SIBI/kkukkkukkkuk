#!/bin/bash
# 위젯 그림 확인(맥에서): WalkStartWidget.swift를 앱 프로젝트 없이 작은 시뮬레이터 앱으로 빌드해 위젯 모습을 PNG로 찍는다
# 쓰는 법: bash ios-kit/widgetcheck/run.sh <출력 폴더>
set -euo pipefail
OUT="$(mkdir -p "${1:-widgetcheck_out}" && cd "${1:-widgetcheck_out}" && pwd)"
HERE="$(cd "$(dirname "$0")" && pwd)"
KIT="$HERE/../walkcard"
WORK="$(mktemp -d)"
APP="$WORK/widgetcheck.app"
mkdir -p "$APP"
# 진짜 파일은 고치지 않고 복사본에서만 private을 푼다(그림 앱이 모습 구조체를 부를 수 있게)
sed -E 's/^private (struct|func|let) /\1 /' "$KIT/Extension/WalkStartWidget.swift" > "$WORK/WalkStartWidget.swift"
ARCH=$(uname -m); [ "$ARCH" = "arm64" ] || ARCH=x86_64
SDK=$(xcrun -sdk iphonesimulator --show-sdk-path)
# 경고까지 남긴다(진짜 위젯도 같은 파일을 빌드한다)
xcrun -sdk iphonesimulator swiftc -parse-as-library -target "$ARCH-apple-ios17.0-simulator" -sdk "$SDK" \
  -module-name widgetcheck \
  "$HERE/main.swift" "$HERE/WidgetTipData.swift" "$WORK/WalkStartWidget.swift" "$HERE/../watch/WatchBlobs.swift" "$KIT"/Shared/*.swift \
  -o "$APP/widgetcheck" 2>&1 | tee "$OUT/compile.log"
test -x "$APP/widgetcheck"
cp "$HERE/Info.plist" "$APP/Info.plist"
# 위젯 아이콘(kk-poop, kk-nose, kk-pee)
xcrun actool "$KIT/Extension/Assets.xcassets" --compile "$APP" --platform iphonesimulator \
  --minimum-deployment-target 17.0 --target-device iphone --output-format human-readable-text \
  --output-partial-info-plist "$WORK/assets.plist" 2>&1 | tail -20 | tee "$OUT/actool.log"
codesign -s - --force "$APP" 2>/dev/null || true
pick() { xcrun simctl list devices available | grep -E "$1" | tail -1 | sed -E 's/.*\(([0-9A-Fa-f-]{36})\).*/\1/'; }
DEV=$(pick 'iPhone .*Pro Max'); [ -n "$DEV" ] || DEV=$(pick 'iPhone')
echo "시뮬레이터: $DEV"
xcrun simctl boot "$DEV" || true
xcrun simctl bootstatus "$DEV" -b
xcrun simctl install "$DEV" "$APP"
xcrun simctl launch --console-pty "$DEV" app.padd.widgetcheck > "$OUT/console.txt" 2>&1 &
DATA=$(xcrun simctl get_app_container "$DEV" app.padd.widgetcheck data)
for i in $(seq 1 60); do [ -f "$DATA/Documents/widgetcheck/done.txt" ] && break; sleep 2; done
sleep 1
cp "$DATA"/Documents/widgetcheck/* "$OUT/" || true
cat "$OUT/console.txt" | tail -20 || true
xcrun simctl shutdown "$DEV" || true
ls "$OUT"
test -f "$OUT/done.txt"
