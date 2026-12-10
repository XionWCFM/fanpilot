import Foundation

public enum Installer {
    public static let label = "com.xionwcfm.fanpilot"
    public static let binaryPath = "/usr/local/bin/fanpilot"
    public static let plistPath = "/Library/LaunchDaemons/\(label).plist"
    public static let logPath = "/var/log/fanpilot.log"

    public static func install(source: String, user: String) throws {
        try requireRoot()
        guard let pw = getpwnam(user)?.pointee else { throw InstallError(L("No such user: ", "사용자 없음: ") + user) }
        let fm = FileManager.default

        try fm.createDirectory(atPath: "/usr/local/bin", withIntermediateDirectories: true)
        let resolved = URL(fileURLWithPath: source).resolvingSymlinksInPath().path
        if resolved != binaryPath {
            try? fm.removeItem(atPath: binaryPath)
            try fm.copyItem(atPath: resolved, toPath: binaryPath)
        }
        chmod(binaryPath, 0o755)
        chown(binaryPath, 0, 0)

        let configURL = ConfigStore.defaultURL(home: String(cString: pw.pw_dir))
        if !fm.fileExists(atPath: configURL.path) { try ConfigStore.save(.default, to: configURL) }
        chown(configURL.deletingLastPathComponent().path, pw.pw_uid, pw.pw_gid)
        chown(configURL.path, pw.pw_uid, pw.pw_gid)

        let plist: [String: Any] = [
            "Label": label,
            "ProgramArguments": [binaryPath, "daemon", "--config", configURL.path],
            "RunAtLoad": true,
            "KeepAlive": true,
            "StandardOutPath": logPath,
            "StandardErrorPath": logPath,
        ]
        try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0).write(to: URL(fileURLWithPath: plistPath))
        chmod(plistPath, 0o644)
        chown(plistPath, 0, 0)

        launchctl("bootout", "system/\(label)")
        let r = launchctl("bootstrap", "system", plistPath)
        guard r == 0 else { throw InstallError(L("launchctl bootstrap failed", "launchctl bootstrap 실패") + " (\(r))") }
    }

    public static func uninstall() throws {
        try requireRoot()
        launchctl("bootout", "system/\(label)")
        for path in [plistPath, StatusStore.url.path] { try? FileManager.default.removeItem(atPath: path) }
        if let smc = try? SMC() { try? Fans(smc: smc).restoreAuto() }
        try? FileManager.default.removeItem(atPath: binaryPath)
    }

    private static func requireRoot() throws {
        guard getuid() == 0 else { throw InstallError(L("Root privileges required (sudo)", "root 권한이 필요합니다 (sudo)")) }
    }

    @discardableResult
    static func launchctl(_ args: String...) -> Int32 {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/launchctl")
        p.arguments = args
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        guard (try? p.run()) != nil else { return -1 }
        p.waitUntilExit()
        return p.terminationStatus
    }
}

public struct InstallError: Error, CustomStringConvertible {
    public let description: String
    public init(_ d: String) { description = d }
}
