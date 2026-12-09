import FanPilotCore
import SwiftUI

/// 프로필 편집 창. 수정 내용은 "저장"을 눌러야 설정 파일에 기록된다.
struct SettingsView: View {
    @EnvironmentObject var model: AppModel
    @State private var draft: Config = .default
    @State private var selected: String?
    @State private var errors: [String] = []
    @State private var loaded = false

    private var dirty: Bool { draft != model.config }

    var body: some View {
        NavigationSplitView {
            List(selection: $selected) {
                Section("프로필") {
                    ForEach(draft.profiles) { p in
                        HStack {
                            Text(p.name)
                            Spacer()
                            if p.name == draft.activeProfile { Text("평소").font(.caption).foregroundStyle(.secondary) }
                        }
                        .tag(p.name)
                    }
                }
                Section { Text("일반").tag("__general") }
            }
            .safeAreaInset(edge: .bottom) {
                HStack {
                    Button { addProfile() } label: { Image(systemName: "plus") }
                    Button { removeSelected() } label: { Image(systemName: "minus") }
                        .disabled(selectedIndex == nil || draft.profiles.count <= 1)
                    Spacer()
                }
                .buttonStyle(.borderless)
                .padding(8)
            }
            .navigationSplitViewColumnWidth(min: 160, ideal: 180)
        } detail: {
            VStack(spacing: 0) {
                ScrollView {
                    Group {
                        if selected == "__general" {
                            GeneralSettings(draft: $draft)
                        } else if let i = selectedIndex {
                            ProfileEditor(profile: $draft.profiles[i], isActive: draft.activeProfile == draft.profiles[i].name,
                                          makeActive: { draft.activeProfile = draft.profiles[i].name },
                                          rename: { rename(at: i, to: $0) },
                                          otherHotkeys: Set(draft.profiles.enumerated().filter { $0.offset != i }.compactMap { $0.element.hotkey }))
                                .id(draft.profiles[i].id)
                        } else {
                            Text("왼쪽에서 프로필을 선택하세요").foregroundStyle(.secondary).padding(40)
                        }
                    }
                    .padding(20)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                Divider()
                footer
            }
        }
        .frame(minWidth: 720, minHeight: 560)
        .onAppear {
            guard !loaded else { return }
            loaded = true
            draft = model.config
            selected = draft.activeProfile
        }
        .onChange(of: model.config) { newValue in
            // 저장하지 않은 편집이 없을 때만 외부(CLI/단축키) 변경을 반영
            if !dirty || draft.profiles == newValue.profiles { draft.override = newValue.override; draft.activeProfile = newValue.activeProfile }
        }
    }

    private var selectedIndex: Int? { draft.profiles.firstIndex { $0.name == selected } }

    private var footer: some View {
        HStack {
            if !errors.isEmpty {
                Text(errors.joined(separator: " · ")).foregroundStyle(.red).font(.caption).lineLimit(2)
            } else if dirty {
                Text("저장하지 않은 변경이 있습니다").foregroundStyle(.secondary).font(.caption)
            }
            Spacer()
            Button("되돌리기") { draft = model.config; errors = [] }.disabled(!dirty)
            Button("저장") {
                // 이름을 바꿨다면 선택 유지
                errors = model.save(draft)
            }
            .keyboardShortcut("s")
            .buttonStyle(.borderedProminent)
            .disabled(!dirty)
        }
        .padding(12)
    }

    /// 이름 변경 시 평소/일시 전환 참조와 선택도 함께 바꾼다. 실패하면 false.
    private func rename(at i: Int, to new: String) -> Bool {
        let new = new.trimmingCharacters(in: .whitespaces)
        let old = draft.profiles[i].name
        guard !new.isEmpty, new != old else { return new == old }
        guard draft.profile(named: new) == nil || new.lowercased() == old.lowercased() else {
            errors = ["이미 있는 이름입니다: \(new)"]
            return false
        }
        draft.profiles[i].name = new
        if draft.activeProfile == old { draft.activeProfile = new }
        if draft.override?.profile == old { draft.override?.profile = new }
        selected = new
        errors = []
        return true
    }

    private func addProfile() {
        var n = 1
        while draft.profile(named: "profile\(n)") != nil { n += 1 }
        let p = Profile(name: "profile\(n)", mode: .fixed, rpm: 3000)
        draft.profiles.append(p)
        selected = p.name
    }

    private func removeSelected() {
        guard let i = selectedIndex else { return }
        let name = draft.profiles[i].name
        draft.profiles.remove(at: i)
        if draft.activeProfile == name { draft.activeProfile = draft.profiles.first?.name ?? "" }
        if draft.override?.profile == name { draft.override = nil }
        selected = draft.profiles.first?.name
    }
}

// MARK: - 프로필 편집

struct ProfileEditor: View {
    @EnvironmentObject var model: AppModel
    @Binding var profile: Profile
    var isActive: Bool
    var makeActive: () -> Void
    var rename: (String) -> Bool
    var otherHotkeys: Set<String>
    @State private var selectedPoint: Int?
    @State private var name = ""

    private var fan: FanInfo? { model.fans.first }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                TextField("이름 (Enter로 변경)", text: $name, onCommit: { if !rename(name) { name = profile.name } })
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 200)
                    .onAppear { name = profile.name }
                if isActive {
                    Label("평소 프로필", systemImage: "checkmark.seal.fill").foregroundStyle(.green)
                } else {
                    Button("평소 프로필로 지정", action: makeActive)
                }
            }

            Picker("모드", selection: $profile.mode) {
                Text("커브 (온도 기반)").tag(ProfileMode.curve)
                Text("고정 RPM").tag(ProfileMode.fixed)
                Text("macOS 자동").tag(ProfileMode.auto)
            }
            .pickerStyle(.segmented)
            .onChange(of: profile.mode) { mode in
                if mode == .curve && profile.curve.isEmpty { profile.curve = Config.default.profiles[1].curve }
                if mode == .fixed && profile.rpm <= 0 { profile.rpm = 3000 }
            }

            switch profile.mode {
            case .curve: curveSection
            case .fixed: fixedSection
            case .auto:
                Text("팬 제어를 macOS에 맡깁니다. 저온에서는 팬이 멈출 수 있습니다.").foregroundStyle(.secondary)
            }

            Divider()
            HotkeyField(hotkey: $profile.hotkey, taken: otherHotkeys)
            Text("단축키를 누르면 이 프로필로 잠시 전환되고, 다시 누르면 평소 프로필로 돌아옵니다.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    private var curveSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("CPU 평균 온도에 따른 팬 속도 (최대 RPM 대비 %). 점을 드래그하거나 빈 곳을 클릭해 추가하세요. 0%는 macOS에 맡깁니다.")
                .font(.caption).foregroundStyle(.secondary)
            CurveEditor(points: $profile.curve, selection: $selectedPoint, currentTemp: model.cpuTemp)
                .frame(height: 240)
            ForEach(profile.curve.indices, id: \.self) { i in
                HStack {
                    Image(systemName: i == selectedPoint ? "largecircle.fill.circle" : "circle")
                        .foregroundStyle(Color.accentColor)
                    TextField("", value: $profile.curve[i].temp, format: .number).frame(width: 50)
                    Text("°C →")
                    TextField("", value: $profile.curve[i].percent, format: .number).frame(width: 50)
                    Text("%")
                    if profile.curve[i].percent <= 0 {
                        Text("macOS 자동").font(.caption).foregroundStyle(.secondary)
                    } else if let fan {
                        Text("≈ \(Int(FanCurve.rpm(percent: profile.curve[i].percent, minRPM: fan.minRPM, maxRPM: fan.maxRPM))) rpm")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button { profile.curve.remove(at: i); selectedPoint = nil } label: { Image(systemName: "trash") }
                        .buttonStyle(.borderless)
                        .disabled(profile.curve.count <= 1)
                }
                .textFieldStyle(.roundedBorder)
                .onTapGesture { selectedPoint = i }
            }
        }
    }

    private var fixedSection: some View {
        let lo = fan?.minRPM ?? 1000, hi = fan?.maxRPM ?? 7000
        let isMax = profile.rpm >= Profile.maxRPMSentinel
        return VStack(alignment: .leading, spacing: 8) {
            Toggle("항상 최대 속도", isOn: Binding(get: { isMax }, set: { profile.rpm = $0 ? Profile.maxRPMSentinel : (lo + hi) / 2 }))
            if !isMax {
                HStack {
                    Slider(value: Binding(get: { min(hi, max(lo, profile.rpm)) }, set: { profile.rpm = ($0 / 50).rounded() * 50 }),
                           in: lo...hi)
                    TextField("", value: $profile.rpm, format: .number).frame(width: 70).textFieldStyle(.roundedBorder)
                    Text("rpm")
                }
                Text("온도와 관계없이 이 속도로 고정합니다. 범위: \(Int(lo))~\(Int(hi)) rpm")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}

// MARK: - 단축키 입력

struct HotkeyField: View {
    @EnvironmentObject var model: AppModel
    @Binding var hotkey: String?
    var taken: Set<String>
    @State private var recording = false
    @State private var monitor: Any?
    @State private var message: String?

    var body: some View {
        HStack {
            Text("단축키")
            Button(recording ? "키 조합을 누르세요… (Esc 취소)" : (hotkey.flatMap(Hotkey.init)?.symbol ?? "녹화")) {
                recording ? stop() : start()
            }
            .frame(minWidth: 160)
            if hotkey != nil {
                Button("지우기") { hotkey = nil }
            }
            if let message { Text(message).font(.caption).foregroundStyle(.orange) }
        }
        .onDisappear { stop() }
    }

    private func start() {
        message = nil
        recording = true
        model.suspendHotkeys() // 녹화 중 기존 단축키가 가로채지 않도록
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { e in
            if e.keyCode == 53 { stop(); return nil } // Esc
            var mods: UInt32 = 0
            if e.modifierFlags.contains(.command) { mods |= Hotkey.cmd }
            if e.modifierFlags.contains(.option) { mods |= Hotkey.opt }
            if e.modifierFlags.contains(.control) { mods |= Hotkey.ctrl }
            if e.modifierFlags.contains(.shift) { mods |= Hotkey.shift }
            if let hk = Hotkey(keyCode: UInt32(e.keyCode), modifiers: mods) {
                if taken.contains(where: { Hotkey($0) == hk }) {
                    message = "다른 프로필이 쓰는 단축키입니다"
                } else {
                    hotkey = hk.string
                    stop()
                }
            } else {
                message = "⌃/⌥/⌘ 중 하나 이상과 함께 누르세요"
            }
            return nil
        }
    }

    private func stop() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        if recording { model.registerHotkeys() }
        recording = false
    }
}

// MARK: - 일반 설정

struct GeneralSettings: View {
    @EnvironmentObject var model: AppModel
    @Binding var draft: Config

    var body: some View {
        Form {
            Section("제어") {
                Stepper("제어 주기: \(String(format: "%.1f", draft.intervalSeconds))초",
                        value: $draft.intervalSeconds, in: 1...10, step: 0.5)
                Toggle("비상 온도 안전장치", isOn: Binding(
                    get: { draft.emergencyTemp != nil },
                    set: { draft.emergencyTemp = $0 ? 95 : nil }))
                if let t = draft.emergencyTemp {
                    Stepper("\(Int(t))°C 이상이면 어떤 프로필이든 최대 속도",
                            value: Binding(get: { t }, set: { draft.emergencyTemp = $0 }), in: 70...110, step: 1)
                }
                Text("기본은 꺼져 있습니다. 끄면 고정/회의 모드는 온도와 관계없이 설정을 그대로 유지합니다 (Apple Silicon은 과열 시 칩이 스스로 성능을 낮춥니다).")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("앱") {
                Toggle("로그인 시 메뉴바 앱 실행", isOn: Binding(get: { model.launchAtLogin }, set: { model.launchAtLogin = $0 }))
                LabeledContent("데몬", value: model.daemonRunning ? "실행 중" : "실행 중 아님")
                LabeledContent("설정 파일", value: model.configURL.path)
                    .textSelection(.enabled)
            }
        }
        .formStyle(.grouped)
    }
}
