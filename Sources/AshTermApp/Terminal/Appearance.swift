import AppKit
import SwiftTerm
import SwiftUI

struct RGB: Codable, Hashable {
    var r: Double
    var g: Double
    var b: Double

    init(_ hex: UInt32) {
        r = Double((hex >> 16) & 0xFF) / 255
        g = Double((hex >> 8) & 0xFF) / 255
        b = Double(hex & 0xFF) / 255
    }

    init(r: Double, g: Double, b: Double) {
        self.r = r
        self.g = g
        self.b = b
    }

    var nsColor: NSColor { NSColor(srgbRed: r, green: g, blue: b, alpha: 1) }
    var terminalColor: SwiftTerm.Color {
        SwiftTerm.Color(red: UInt16(r * 65535), green: UInt16(g * 65535), blue: UInt16(b * 65535))
    }
}

/// Colors of a terminal: background, text, cursor and optionally the 16 ANSI colors.
struct TerminalPalette: Codable, Hashable, Identifiable {
    var id: String
    var name: String
    var background: RGB
    var foreground: RGB
    var cursor: RGB?
    var selection: RGB?
    /// `nil` keeps the standard xterm colors.
    var ansi: [RGB]?
}

enum ThemeLibrary {
    /// Follows the system appearance, like Terminal.app's "Basic" profile.
    static let systemID = "system"

    private static let solarizedANSI: [RGB] = [
        0x073642, 0xDC322F, 0x859900, 0xB58900, 0x268BD2, 0xD33682, 0x2AA198, 0xEEE8D5,
        0x002B36, 0xCB4B16, 0x586E75, 0x657B83, 0x839496, 0x6C71C4, 0x93A1A1, 0xFDF6E3,
    ].map(RGB.init)

    static let builtIn: [TerminalPalette] = [
        TerminalPalette(id: "pro", name: "Pro", background: RGB(0x000000), foreground: RGB(0xF2F2F2),
                        cursor: RGB(0x4D4D4D), selection: RGB(0x414141)),
        TerminalPalette(id: "solarized-dark", name: "Solarized Dark", background: RGB(0x002B36),
                        foreground: RGB(0x839496), cursor: RGB(0x93A1A1), selection: RGB(0x073642), ansi: solarizedANSI),
        TerminalPalette(id: "solarized-light", name: "Solarized Light", background: RGB(0xFDF6E3),
                        foreground: RGB(0x657B83), cursor: RGB(0x586E75), selection: RGB(0xEEE8D5), ansi: solarizedANSI),
    ]

    static func system(_ scheme: ColorScheme) -> TerminalPalette {
        scheme == .dark
            ? TerminalPalette(id: systemID, name: "Системная", background: RGB(0x1E1E21), foreground: RGB(0xE6E6E6))
            : TerminalPalette(id: systemID, name: "Системная", background: RGB(0xFFFFFF), foreground: RGB(0x1A1A1A))
    }

    static var importedDirectory: URL {
        HistoryRecorder.supportDirectory.appendingPathComponent("themes")
    }

    static var imported: [TerminalPalette] {
        let files = (try? FileManager.default.contentsOfDirectory(at: importedDirectory, includingPropertiesForKeys: nil)) ?? []
        return files.filter { $0.pathExtension == "json" }
            .compactMap { try? JSONDecoder().decode(TerminalPalette.self, from: Data(contentsOf: $0)) }
            .sorted { $0.name < $1.name }
    }

    static func palette(id: String, scheme: ColorScheme) -> TerminalPalette {
        if id == systemID { return system(scheme) }
        return (builtIn + imported).first { $0.id == id } ?? system(scheme)
    }

    /// Imports an iTerm2 `.itermcolors` file (a plist of color dictionaries).
    @discardableResult
    static func importITermColors(from url: URL) throws -> TerminalPalette {
        let data = try Data(contentsOf: url)
        guard let plist = try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] else {
            throw CocoaError(.fileReadCorruptFile)
        }
        func color(_ key: String) -> RGB? {
            guard let entry = plist[key] as? [String: Any],
                  let r = entry["Red Component"] as? Double, let g = entry["Green Component"] as? Double,
                  let b = entry["Blue Component"] as? Double
            else { return nil }
            return RGB(r: r, g: g, b: b)
        }
        guard let background = color("Background Color"), let foreground = color("Foreground Color") else {
            throw CocoaError(.fileReadCorruptFile)
        }
        let ansi = (0..<16).compactMap { color("Ansi \($0) Color") }
        let name = url.deletingPathExtension().lastPathComponent
        let palette = TerminalPalette(
            id: "imported-" + name.lowercased().replacingOccurrences(of: " ", with: "-"),
            name: name, background: background, foreground: foreground,
            cursor: color("Cursor Color"), selection: color("Selection Color"),
            ansi: ansi.count == 16 ? ansi : nil
        )
        try FileManager.default.createDirectory(at: importedDirectory, withIntermediateDirectories: true)
        try JSONEncoder().encode(palette).write(to: importedDirectory.appendingPathComponent(palette.id + ".json"))
        return palette
    }
}

enum CursorShape: String, CaseIterable, Identifiable {
    case block, bar, underline
    var id: String { rawValue }

    var title: String {
        switch self {
        case .block: "Блок"
        case .bar: "Вертикальная черта"
        case .underline: "Подчёркивание"
        }
    }

    func style(blinking: Bool) -> CursorStyle {
        switch self {
        case .block: blinking ? .blinkBlock : .steadyBlock
        case .bar: blinking ? .blinkBar : .steadyBar
        case .underline: blinking ? .blinkUnderline : .steadyUnderline
        }
    }
}

/// The user's terminal settings, applied to every session view.
struct TerminalProfile: Equatable {
    var themeID: String
    var fontName: String
    var fontSize: Double
    var cursor: CursorShape
    var cursorBlinks: Bool
    var optionAsMeta: Bool

    static let systemFontName = "SF Mono"

    var font: NSFont {
        let size = CGFloat(fontSize)
        if fontName != Self.systemFontName, let font = NSFont(name: fontName, size: size) { return font }
        return .monospacedSystemFont(ofSize: size, weight: .regular)
    }

    /// Monospaced font families installed on this Mac, for the settings picker.
    static var availableFonts: [String] {
        let manager = NSFontManager.shared
        let families = manager.availableFontFamilies.filter { family in
            guard let member = manager.availableMembers(ofFontFamily: family)?.first,
                  let name = member.first as? String,
                  let font = NSFont(name: name, size: 12)
            else { return false }
            return font.isFixedPitch && !family.hasPrefix(".")
        }
        return [systemFontName] + families.filter { $0 != systemFontName }.sorted()
    }
}

extension Preferences {
    static let themeID = "terminalTheme"
    static let fontName = "terminalFont"
    static let fontSize = "terminalFontSize"
    static let cursorShape = "terminalCursor"
    static let cursorBlinks = "terminalCursorBlinks"
    static let optionAsMeta = "terminalOptionAsMeta"
    static let restoreSessions = "restoreSessions"
    static let showMenuBarItem = "showMenuBarItem"
}
