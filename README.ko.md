# FanPilot

[English](README.md) | **한국어**

CPU 평균 온도로 맥북 팬을 제어하는 가벼운 오픈소스 도구입니다. [Macs Fan Control](https://crystalidea.com/macs-fan-control)을 대신할 수 있도록 만들었습니다.
CLI와 메뉴바 GUI를 모두 지원하며, **단축키 한 번으로 "회의 모드"(예: 3000rpm 고정)로 전환**할 수 있습니다.

```
$ fanpilot language ko   # 표시 언어를 한국어로 (기본은 영어)
$ fanpilot status
CPU 평균  52.3°C
프로필    default — 커브 45°→0% 55°→40% 65°→55% 75°→75% 85°→100%  [⌃⌥⌘1]
팬 0      2620 rpm  (목표 2620, 범위 2317~6550, 수동)
데몬      실행 중
```

## 기능

| 기능 | 설명 |
|---|---|
| **온도 커브** | CPU 평균 온도를 기준으로 그래프를 그려 팬 속도를 정합니다. 예를 들어 "50°C에서 30%, 60°C부터 50%"처럼 지정할 수 있으며, 점과 점 사이는 선형 보간됩니다. |
| **고정 RPM** | 온도와 상관없이 지정한 RPM(또는 최대 속도)으로 고정합니다. |
| **여러 트랙(프로필)** | 평소, 회의, 최대처럼 규칙을 여러 개 만들어 두고 전환합니다. |
| **전역 단축키** | 예를 들어 `⌃⌥⌘M`을 누르면 회의 모드로 전환되고, 한 번 더 누르면 원래대로 돌아옵니다. 30분이나 1시간 뒤 자동 복귀하도록 설정할 수도 있습니다. |
| **상시 동작** | root LaunchDaemon으로 부팅 시 자동 시작되고, 프로세스가 죽으면 launchd가 다시 띄웁니다. 잠자기에서 깨어난 뒤 SMC가 초기화되면 다시 적용합니다. |
| **CLI + GUI** | 모든 기능을 터미널에서도 쓸 수 있습니다. Raycast, 단축어, 스크립트와 연동할 때 유용합니다. |
| **다국어** | 영어(기본)와 한국어를 지원합니다. CLI, 메뉴바 앱, 데몬 로그에 모두 적용됩니다. |
| **저메모리** | 데몬은 메모리를 몇 MB만 쓰고, 메뉴바 앱도 약 16MB(phys_footprint)입니다. 외부 의존성은 없습니다. |

## 설치

### 소스에서 빌드 (권장)

Xcode 또는 Command Line Tools(Swift 5.9 이상)가 필요합니다.

```bash
git clone https://github.com/XionWCFM/fanpilot.git
cd fanpilot
./scripts/install.sh      # 빌드 → /Applications/FanPilot.app 설치 → 데몬 등록 (관리자 암호 필요)
```

### 릴리스 zip 다운로드

[Releases](https://github.com/XionWCFM/fanpilot/releases)에서 `FanPilot.zip`을 받아 `/Applications`에 넣습니다.
앱은 애드혹으로만 서명되어 있으므로, 처음 실행하기 전에 격리 속성을 제거해야 합니다.

```bash
xattr -dr com.apple.quarantine /Applications/FanPilot.app
open /Applications/FanPilot.app        # 메뉴에서 "데몬 설치"를 누르면 관리자 암호를 묻습니다
```

> ⚠️ **다른 팬 제어 앱(Macs Fan Control, TG Pro, Stats 팬 제어 등)과 동시에 쓰지 마세요.** 서로 팬 설정을 덮어씁니다.
> 설치할 때 실행 중인 팬 제어 앱이 있으면 경고를 표시합니다.

### 제거

```bash
./scripts/uninstall.sh    # 데몬 제거 + 팬을 macOS 자동 제어로 복구 + 앱 삭제
```

## 사용법

### GUI (메뉴바)

- 메뉴바에는 팬 아이콘과 CPU 평균 온도가 표시됩니다. 일시 전환 중이면 `48° · meeting`처럼 프로필 이름이 함께 나옵니다.
- **평소 프로필**은 기본으로 쓰는 규칙입니다.
- **잠시 전환**은 회의처럼 잠깐만 다른 규칙을 쓸 때 사용합니다. 유지 시간을 "다시 누를 때까지", 30분, 1시간, 2시간 중에서 고를 수 있습니다.
- **설정…** 창에서 그래프의 점을 드래그해 옮기거나, 빈 곳을 클릭해 점을 추가할 수 있습니다. 숫자를 직접 입력해도 됩니다. 지금 온도는 주황색 선으로 표시되고, 단축키는 녹화해서 지정합니다.

### CLI

```bash
fanpilot status                       # 현재 상태
fanpilot profiles                     # 프로필 목록 (● 평소, ▶ 일시 전환 중)
fanpilot preview default              # 온도별로 몇 rpm이 될지 표로 확인

# 프로필 만들기/수정
fanpilot curve default 50:30 60:50 80:100   # 50°C→30%, 60°C→50%, 80°C→100%
fanpilot fixed meeting 3000                  # 3000rpm 고정
fanpilot fixed turbo max                     # 항상 최대
fanpilot hotkey meeting ctrl+opt+cmd+m       # 전역 단축키 (메뉴바 앱 실행 중일 때 동작)

# 전환
fanpilot use default                  # 평소 프로필 변경
fanpilot override meeting --for 1h    # 1시간 동안 회의 모드
fanpilot toggle meeting               # 켜져 있으면 끄고, 꺼져 있으면 켬 (Raycast/단축어용)
fanpilot override off                 # 평소 프로필로 복귀
```

`fanpilot help`로 전체 명령을 볼 수 있습니다.

### 언어

기본 언어는 영어입니다. 한국어로 바꾸는 방법은 세 가지입니다.

- CLI: `fanpilot language ko` (되돌리기: `fanpilot language en`)
- 메뉴바 앱: **설정… → 일반 → Language / 언어**에서 고른 뒤 저장
- 설정 파일: `"language": "ko"`

설정 파일에 저장되므로 CLI, 메뉴바 앱, 데몬 로그가 함께 바뀝니다. 명령 하나만 다른 언어로 보려면 `FANPILOT_LANG=en fanpilot status`처럼 환경변수를 쓰세요.

### 커브 규칙

- 퍼센트는 **팬 최대 RPM 기준**입니다. 예를 들어 M4 MacBook Pro는 범위가 2317~6550이므로 50%는 3275rpm입니다. 팬 최소 RPM보다 낮게는 내려가지 않습니다.
- **0%는 "macOS에 맡김"**입니다. 저온에서는 기본 동작처럼 팬이 멈출 수 있습니다. 경계에서 켜졌다 꺼졌다 하지 않도록 3°C 히스테리시스를 둡니다.
- 첫 점보다 낮은 온도에서는 첫 점의 값을, 마지막 점보다 높은 온도에서는 마지막 점의 값을 그대로 씁니다.

### 설정 파일

설정은 `~/Library/Application Support/FanPilot/config.json`에 저장되며, 사람이 직접 편집해도 됩니다. 데몬은 파일이 바뀐 것을 2초 안에 감지해 반영합니다. 잘못된 설정이 들어오면 무시하고 이전 설정을 유지합니다.

```json
{
  "activeProfile": "default",
  "intervalSeconds": 2,
  "emergencyTemp": null,
  "language": "ko",
  "override": { "profile": "meeting", "until": "2026-12-10T10:00:00Z" },
  "profiles": [
    { "name": "default", "mode": "curve",
      "curve": [ { "temp": 45, "percent": 0 }, { "temp": 60, "percent": 50 }, { "temp": 85, "percent": 100 } ],
      "hotkey": "ctrl+opt+cmd+1" },
    { "name": "meeting", "mode": "fixed", "rpm": 3000, "hotkey": "ctrl+opt+cmd+m" },
    { "name": "auto", "mode": "auto" }
  ]
}
```

- `mode`: `curve`(온도 기반), `fixed`(고정 RPM), `auto`(macOS 기본) 중 하나입니다.
- `language`: `en`(기본) 또는 `ko`.
- `emergencyTemp`: 이 온도 이상이면 어떤 프로필이든 최대 속도로 돌립니다. **기본값은 꺼짐(`null`)**이라, 회의 모드처럼 설정한 값이 그대로 유지됩니다. 과열되면 Apple Silicon 칩이 스스로 성능을 낮춥니다.

## 동작 방식

```
┌──────────────┐  config.json 수정   ┌───────────────────────┐   SMC 쓰기   ┌─────┐
│ 메뉴바 앱    │ ──────────────────▶ │ fanpilot daemon (root) │ ───────────▶ │ 팬  │
│ CLI          │ ◀────────────────── │ 2초마다: 온도→결정→적용 │ ◀─────────── │ 센서│
└──────────────┘  /var/run/...status └───────────────────────┘   SMC 읽기   └─────┘
```

- 팬 제어(SMC 쓰기)에는 root 권한이 필요합니다. 그래서 **제어는 LaunchDaemon(`com.xionwcfm.fanpilot`) 하나만** 담당하고, GUI와 CLI는 일반 권한으로 설정 파일만 수정합니다. 권한 경계가 단순하고 GUI가 꺼져 있어도 제어는 계속됩니다.
- CPU 평균 온도는 칩 세대(M1~M5, Intel)별 CPU 코어 센서의 평균입니다. 순간적인 튐을 줄이려고 지수 이동 평균을 적용합니다. 센서를 알 수 없는 칩이면 SMC 키를 자동으로 탐색하고, 온도를 읽지 못하면 안전하게 macOS에 맡깁니다.
- Apple Silicon(M1~M4)에서는 `Ftst=1`로 thermalmonitord의 제어를 해제한 뒤 `F0Md=1`, `F0Tg=<rpm>`을 씁니다. 제어를 넘겨받는 데 몇 초가 걸리므로, 바뀐 프로필은 상태 파일에 먼저 기록합니다. 데몬이 종료되면(SIGTERM/SIGINT) 항상 macOS 자동 제어로 되돌립니다.
- SMC 쓰기를 줄이려고 50rpm 미만의 변화는 무시합니다.

```
Sources/
  FanPilotCore/   SMC.swift(IOKit), Sensors.swift(CPU 평균), Fans.swift(팬 제어),
                  Config.swift(설정·커브), Controller.swift(제어 루프), Hotkey.swift, Installer.swift,
                  L10n.swift(다국어: 문장을 L("English", "한국어")로 나란히 적음)
  fanpilot/       CLI + 데몬 진입점
  FanPilotBar/    SwiftUI 메뉴바 앱, 커브 편집기, Carbon 전역 단축키
```

## 개발

```bash
swift build
swift test                                   # 커브/결정/설정/단축키/다국어 단위 테스트
.build/debug/fanpilot daemon --dry-run       # 팬에 쓰지 않고 결정만 출력 (root 불필요)
./scripts/build-app.sh                       # dist/FanPilot.app (universal)
```

## 로드맵

- [ ] 팬별 개별 커브 (팬이 2개인 모델)
- [ ] GPU 온도나 최대 코어 온도 같은 다른 기준 센서 선택
- [ ] Developer ID 서명 + 공증, Homebrew cask
- [ ] Intel Mac 실기기 검증

## 감사

센서 키 목록과 Apple Silicon 팬 잠금 해제 절차는 [exelban/stats](https://github.com/exelban/stats)(MIT)를 참고했습니다.

## 라이선스

MIT
