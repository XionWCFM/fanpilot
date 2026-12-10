import Foundation

public struct Hotkey: Equatable {
    public static let cmd: UInt32 = 0x0100, shift: UInt32 = 0x0200, opt: UInt32 = 0x0800, ctrl: UInt32 = 0x1000
    static let modifierNames: [(bit: UInt32, name: String, symbol: String)] = [
        (ctrl, "ctrl", "⌃"), (opt, "opt", "⌥"), (shift, "shift", "⇧"), (cmd, "cmd", "⌘"),
    ]
    static let aliases: [String: UInt32] = [
        "cmd": cmd, "command": cmd, "⌘": cmd, "shift": shift, "⇧": shift,
        "opt": opt, "option": opt, "alt": opt, "⌥": opt, "ctrl": ctrl, "control": ctrl, "⌃": ctrl,
    ]

    public let keyCode: UInt32
    public let modifiers: UInt32
    public let key: String

    public init?(_ string: String) {
        let parts = string.lowercased().split(separator: "+").map { $0.trimmingCharacters(in: .whitespaces) }
        guard let last = parts.last, let code = Self.keyCodes[last] else { return nil }
        var mods: UInt32 = 0
        for p in parts.dropLast() {
            guard let bit = Self.aliases[p] else { return nil }
            mods |= bit
        }
        guard mods != 0 || last.hasPrefix("f") && last.count > 1 else { return nil }
        keyCode = code; modifiers = mods; key = last
    }

    public init?(keyCode: UInt32, modifiers: UInt32) {
        guard let name = Self.keyCodes.first(where: { $0.value == keyCode })?.key else { return nil }
        self.init(Self.compose(modifiers, name, \.name, "+"))
    }

    public var string: String { Self.compose(modifiers, key, \.name, "+") }
    public var symbol: String { Self.compose(modifiers, key.uppercased(), \.symbol, "") }

    private static func compose(_ mods: UInt32, _ key: String, _ label: KeyPath<(bit: UInt32, name: String, symbol: String), String>,
                                _ separator: String) -> String {
        (modifierNames.filter { mods & $0.bit != 0 }.map { $0[keyPath: label] } + [key]).joined(separator: separator)
    }

    static let keyCodes: [String: UInt32] = [
        "a": 0, "s": 1, "d": 2, "f": 3, "h": 4, "g": 5, "z": 6, "x": 7, "c": 8, "v": 9,
        "b": 11, "q": 12, "w": 13, "e": 14, "r": 15, "y": 16, "t": 17,
        "1": 18, "2": 19, "3": 20, "4": 21, "6": 22, "5": 23, "=": 24, "9": 25, "7": 26,
        "-": 27, "8": 28, "0": 29, "]": 30, "o": 31, "u": 32, "[": 33, "i": 34, "p": 35,
        "l": 37, "j": 38, "'": 39, "k": 40, ";": 41, "\\": 42, ",": 43, "/": 44, "n": 45,
        "m": 46, ".": 47, "space": 49, "`": 50,
        "f1": 122, "f2": 120, "f3": 99, "f4": 118, "f5": 96, "f6": 97, "f7": 98, "f8": 100,
        "f9": 101, "f10": 109, "f11": 103, "f12": 111, "f13": 105, "f14": 107, "f15": 113,
        "f16": 106, "f17": 64, "f18": 79, "f19": 80, "f20": 90,
    ]
}
