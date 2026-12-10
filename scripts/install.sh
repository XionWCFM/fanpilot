#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."

./scripts/build-app.sh

echo "==> /Applications/FanPilot.app"
pkill -x FanPilotBar 2>/dev/null || true
rm -rf /Applications/FanPilot.app
cp -R dist/FanPilot.app /Applications/

CLI=/Applications/FanPilot.app/Contents/Resources/fanpilot
if cmp -s "$CLI" /usr/local/bin/fanpilot && launchctl print system/com.xionwcfm.fanpilot >/dev/null 2>&1; then
  echo "==> 데몬 변경 없음, 재설치 생략"
else
  echo "==> 데몬 설치 (관리자 암호가 필요합니다)"
  sudo "$CLI" install --user "$USER"
fi

open /Applications/FanPilot.app
echo
echo "완료. 메뉴바의 팬 아이콘을 확인하세요. CLI: fanpilot status"
