import Foundation

/// root LaunchDaemon 설치/제거. 부팅 시 자동 시작되고, 죽으면 launchd가 다시 띄운다.
public enum Installer {
    public static let label = "com.xionwcfm.fanpilot"
    public static let binaryPath = "/usr/local/bin/fanpilot"
    public static let plistPath = "/Library/LaunchDaemons/\(label).plist"
    public static let logPath = "/var/log/fanpilot.log"

    public static var isInstalled: Bool { FileManager.default.fileExists(atPath: plistPath) }

    /// - Parameters:
    ///   - source: 설치할 fanpilot 실행 파일
    ///   - user: 설정 파일을 소유할 사용자 (로그인 사용자)
    public static func install(source: String, user: String) throws {
        guard getuid() == 0 else { throw InstallError(L("Root privileges required (sudo)", "root 권한이 필요합니다 (sudo)")) }
        guard let pw = getpwnam(user) else { throw InstallError(L("No such user: ", "사용자 없음: ") + user) }
        let home = String(cString: pw.pointee.pw_dir)
        let fm = FileManager.default

        // 1) 실행 파일 복사
        try fm.createDirectory(atPath: "/usr/local/bin", withIntermediateDirectories: true)
        let resolvedSource = URL(fileURLWithPath: source).resolvingSymlinksInPath().path
        if resolvedSource != binaryPath {
            try? fm.removeItem(atPath: binaryPath)
            try fm.copyItem(atPath: resolvedSource, toPath: binaryPath)
        }
        chmod(binaryPath, 0o755)
        chown(binaryPath, 0, 0)

        // 2) 사용자 설정 파일 준비 (사용자 소유)
        let configURL = ConfigStore.defaultURL(home: home)
        if !fm.fileExists(atPath: configURL.path) { try ConfigStore.save(.default, to: configURL) }
        chown(configURL.deletingLastPathComponent().path, pw.pointee.pw_uid, pw.pointee.pw_gid)
        chown(configURL.path, pw.pointee.pw_uid, pw.pointee.pw_gid)

        // 3) LaunchDaemon plist
        let plist: [String: Any] = [
            "Label": label,
            "ProgramArguments": [binaryPath, "daemon", "--config", configURL.path],
            "RunAtLoad": true,
            "KeepAlive": true,
            "StandardOutPath": logPath,
            "StandardErrorPath": logPath,
        ]
        let data = try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
        try data.write(to: URL(fileURLWithPath: plistPath))
        chmod(plistPath, 0o644)
        chown(plistPath, 0, 0)

        // 4) (재)시작
        _ = launchctl(["bootout", "system/\(label)"])
        let r = launchctl(["bootstrap", "system", plistPath])
        guard r == 0 else { throw InstallError(L("launchctl bootstrap failed", "launchctl bootstrap 실패") + " (\(r))") }
    }

    public static func uninstall() throws {
        guard getuid() == 0 else { throw InstallError(L("Root privileges required (sudo)", "root 권한이 필요합니다 (sudo)")) }
        _ = launchctl(["bootout", "system/\(label)"])
        try? FileManager.default.removeItem(atPath: plistPath)
        try? FileManager.default.removeItem(atPath: StatusStore.url.path)
        // 데몬이 종료되며 복구하지만, 한 번 더 확실히
        if let smc = try? SMC() { try? Fans(smc: smc).restoreAuto() }
        try? FileManager.default.removeItem(atPath: binaryPath)
    }

    @discardableResult
    static func launchctl(_ args: [String]) -> Int32 {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/launchctl")
        p.arguments = args
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        do { try p.run() } catch { return -1 }
        p.waitUntilExit()
        return p.terminationStatus
    }
}

public struct InstallError: Error, CustomStringConvertible {
    public let description: String
    public init(_ d: String) { description = d }
}
