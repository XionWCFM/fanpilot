#!/bin/bash
# 빌드 → /Applications/FanPilot.app 설치 → root 데몬 등록 → 메뉴바 앱 실행
set -euo pipefail
cd "$(dirname "$0")/.."

./scripts/build-app.sh

echo "==> /Applications/FanPilot.app"
pkill -x FanPilotBar 2>/dev/null || true
rm -rf /Applications/FanPilot.app
cp -R dist/FanPilot.app /Applications/

echo "==> 데몬 설치 (관리자 암호가 필요합니다)"
sudo /Applications/FanPilot.app/Contents/Resources/fanpilot install --user "$USER"

open /Applications/FanPilot.app
echo
echo "완료. 메뉴바의 팬 아이콘을 확인하세요. CLI: fanpilot status"
