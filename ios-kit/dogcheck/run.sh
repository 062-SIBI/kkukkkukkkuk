#!/bin/bash
# 강아지 그림 확인(맥에서): DogDraw.swift를 앱 프로젝트 없이 따로 빌드해 PNG를 찍는다
# 쓰는 법: bash ios-kit/dogcheck/run.sh <출력 폴더>
set -euo pipefail
OUT="${1:-dogcheck_out}"
HERE="$(cd "$(dirname "$0")" && pwd)"
mkdir -p "$OUT"
BIN="$(mktemp -d)/dogcheck"
swiftc -parse-as-library "$HERE/main.swift" "$HERE/../walkcard/Shared/DogLook.swift" "$HERE/../walkcard/Shared/DogDraw.swift" -o "$BIN"
"$BIN" "$OUT"
