#!/bin/bash
# 데몬 제거(팬을 macOS 자동 제어로 복구) + 앱 삭제. 설정 파일은 남긴다.
set -euo pipefail
pkill -x FanPilotBar 2>/dev/null || true
if [[ -x /usr/local/bin/fanpilot ]]; then
  sudo /usr/local/bin/fanpilot uninstall
elif [[ -x /Applications/FanPilot.app/Contents/Resources/fanpilot ]]; then
  sudo /Applications/FanPilot.app/Contents/Resources/fanpilot uninstall
fi
rm -rf /Applications/FanPilot.app
echo "제거 완료. 설정 파일: ~/Library/Application Support/FanPilot/config.json (필요 없으면 삭제)"
