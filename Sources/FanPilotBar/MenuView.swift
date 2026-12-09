import FanPilotCore
import SwiftUI

/// 메뉴바 아이콘을 눌렀을 때 뜨는 패널
struct MenuView: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            header
            Divider()
            section("평소 프로필") {
                ForEach(model.config.profiles) { p in
                    row(p, checked: p.name == model.config.activeProfile) { model.use(p.name) }
                }
            }
            Divider()
            section("잠시 전환 (회의 등)") {
                ForEach(model.config.profiles.filter { $0.name != model.config.activeProfile }) { p in
                    let on = model.overrideActive && model.config.override?.profile == p.name
                    row(p, checked: on) { model.toggleOverride(p.name) }
                }
                HStack {
                    Text("유지 시간").font(.caption).foregroundStyle(.secondary)
                    Picker("", selection: $model.hotkeyMinutes) {
                        Text("다시 누를 때까지").tag(0)
                        Text("30분").tag(30)
                        Text("1시간").tag(60)
                        Text("2시간").tag(120)
                    }
                    .labelsHidden()
                    .controlSize(.small)
                }
                if model.overrideActive {
                    Button("일시 전환 해제 → \(model.config.activeProfile)") { model.clearOverride() }
                        .controlSize(.small)
                }
            }
            if let e = model.lastError {
                Text(e).font(.caption).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true)
            }
            if !model.failedHotkeys.isEmpty {
                Text("등록 실패한 단축키(다른 앱이 사용 중): \(model.failedHotkeys.joined(separator: ", "))")
                    .font(.caption).foregroundStyle(.orange)
            }
            Divider()
            HStack {
                Button("설정…") {
                    openWindow(id: "settings")
                    NSApp.activate(ignoringOtherApps: true)
                }
                Spacer()
                Button("종료") { NSApp.terminate(nil) }
            }
        }
        .padding(14)
        .frame(width: 300)
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline) {
                Text(model.cpuTemp.map { String(format: "%.1f°C", $0) } ?? "--")
                    .font(.system(size: 26, weight: .semibold, design: .rounded))
                Text("CPU 평균").foregroundStyle(.secondary)
                Spacer()
            }
            ForEach(model.fans, id: \.id) { f in
                HStack {
                    Image(systemName: "fan")
                    Text("\(Int(f.rpm)) rpm").monospacedDigit()
                    ProgressView(value: min(1, f.maxRPM > 0 ? f.rpm / f.maxRPM : 0))
                    Text(f.manual ? "수동" : "자동").font(.caption).foregroundStyle(.secondary)
                }
            }
            if model.daemonRunning {
                if let s = model.status, s.emergency {
                    Label("비상 온도 초과 — 최대 속도", systemImage: "flame").foregroundStyle(.red).font(.caption)
                }
                if let err = model.status?.error {
                    Text(err).font(.caption).foregroundStyle(.red)
                }
            } else {
                VStack(alignment: .leading, spacing: 4) {
                    Label("제어 데몬이 실행 중이 아닙니다", systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.orange).font(.caption)
                    Button("데몬 설치 (관리자 암호 필요)") { model.installDaemon() }.controlSize(.small)
                }
            }
        }
    }

    private func section<C: View>(_ title: String, @ViewBuilder _ content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            content()
        }
    }

    private func row(_ p: Profile, checked: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack {
                Image(systemName: checked ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(checked ? Color.accentColor : .secondary)
                Text(p.name)
                Text(summary(p)).font(.caption).foregroundStyle(.secondary)
                Spacer()
                if let hk = p.hotkey.flatMap(Hotkey.init) {
                    Text(hk.symbol).font(.caption.monospaced()).foregroundStyle(.secondary)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.vertical, 2)
    }
}

func summary(_ p: Profile) -> String {
    switch p.mode {
    case .auto: return "macOS 자동"
    case .fixed: return p.rpm >= Profile.maxRPMSentinel ? "최대" : "\(Int(p.rpm)) rpm"
    case .curve: return "커브 \(p.curve.count)점"
    }
}
