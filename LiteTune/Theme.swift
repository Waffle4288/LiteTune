import SwiftUI
import UIKit

struct ThemePreset: Identifiable {
    let id: String
    let accent: Color
    let top: Color
    let bottom: Color
    let lyric: Color
}

/// All the look-and-feel settings: colors, font style and lyric layout.
@MainActor
final class ThemeStore: ObservableObject {
    @Published var accent: Color { didSet { Self.save(accent, "theme.accent") } }
    @Published var gradientTop: Color { didSet { Self.save(gradientTop, "theme.top") } }
    @Published var gradientBottom: Color { didSet { Self.save(gradientBottom, "theme.bottom") } }
    @Published var lyricActive: Color { didSet { Self.save(lyricActive, "theme.lyricActive") } }
    @Published var lyricInactive: Color { didSet { Self.save(lyricInactive, "theme.lyricInactive") } }
    @Published var fontStyle: String { didSet { UserDefaults.standard.set(fontStyle, forKey: "theme.font") } }
    @Published var lyricSize: Double { didSet { UserDefaults.standard.set(lyricSize, forKey: "theme.lyricSize") } }
    @Published var lyricsCentered: Bool { didSet { UserDefaults.standard.set(lyricsCentered, forKey: "theme.lyricsCentered") } }

    static let presets: [ThemePreset] = [
        ThemePreset(id: "Violet", accent: Color(red: 0.69, green: 0.56, blue: 0.98),
                    top: Color(red: 0.16, green: 0.10, blue: 0.28), bottom: Color(red: 0.04, green: 0.04, blue: 0.08), lyric: .white),
        ThemePreset(id: "Ocean", accent: Color(red: 0.30, green: 0.78, blue: 0.95),
                    top: Color(red: 0.03, green: 0.18, blue: 0.30), bottom: Color(red: 0.01, green: 0.05, blue: 0.10), lyric: Color(red: 0.85, green: 0.97, blue: 1.0)),
        ThemePreset(id: "Sunset", accent: Color(red: 1.0, green: 0.55, blue: 0.35),
                    top: Color(red: 0.40, green: 0.12, blue: 0.20), bottom: Color(red: 0.08, green: 0.03, blue: 0.08), lyric: Color(red: 1.0, green: 0.90, blue: 0.80)),
        ThemePreset(id: "Forest", accent: Color(red: 0.45, green: 0.85, blue: 0.55),
                    top: Color(red: 0.06, green: 0.22, blue: 0.14), bottom: Color(red: 0.02, green: 0.06, blue: 0.04), lyric: Color(red: 0.88, green: 1.0, blue: 0.90)),
        ThemePreset(id: "Rose", accent: Color(red: 1.0, green: 0.45, blue: 0.70),
                    top: Color(red: 0.32, green: 0.08, blue: 0.22), bottom: Color(red: 0.07, green: 0.02, blue: 0.06), lyric: Color(red: 1.0, green: 0.88, blue: 0.94)),
        ThemePreset(id: "Mono", accent: Color(white: 0.92),
                    top: Color(white: 0.16), bottom: Color(white: 0.03), lyric: .white),
    ]

    init() {
        let first = Self.presets[0]
        accent = Self.load("theme.accent") ?? first.accent
        gradientTop = Self.load("theme.top") ?? first.top
        gradientBottom = Self.load("theme.bottom") ?? first.bottom
        lyricActive = Self.load("theme.lyricActive") ?? first.lyric
        lyricInactive = Self.load("theme.lyricInactive") ?? first.lyric.opacity(0.35)
        fontStyle = UserDefaults.standard.string(forKey: "theme.font") ?? "default"
        lyricSize = UserDefaults.standard.object(forKey: "theme.lyricSize") as? Double ?? 28
        lyricsCentered = UserDefaults.standard.bool(forKey: "theme.lyricsCentered")
    }

    func apply(_ preset: ThemePreset) {
        accent = preset.accent
        gradientTop = preset.top
        gradientBottom = preset.bottom
        lyricActive = preset.lyric
        lyricInactive = preset.lyric.opacity(0.35)
    }

    var design: Font.Design {
        switch fontStyle {
        case "rounded": return .rounded
        case "serif": return .serif
        case "mono": return .monospaced
        default: return .default
        }
    }

    // MARK: Saving colors

    private static func save(_ color: Color, _ key: String) {
        guard let srgb = CGColorSpace(name: CGColorSpace.sRGB),
              let converted = UIColor(color).cgColor.converted(to: srgb, intent: .defaultIntent, options: nil),
              let c = converted.components, c.count >= 4 else { return }
        UserDefaults.standard.set([Double(c[0]), Double(c[1]), Double(c[2]), Double(c[3])], forKey: key)
    }

    private static func load(_ key: String) -> Color? {
        guard let v = UserDefaults.standard.array(forKey: key) as? [Double], v.count == 4 else { return nil }
        return Color(.sRGB, red: v[0], green: v[1], blue: v[2], opacity: v[3])
    }
}

/// Applies the chosen font style everywhere (needs iOS 16.1+, ignored on older versions).
struct ThemedFont: ViewModifier {
    let design: Font.Design

    func body(content: Content) -> some View {
        if #available(iOS 16.1, *) {
            content.fontDesign(design)
        } else {
            content
        }
    }
}

extension View {
    func themed(_ theme: ThemeStore) -> some View {
        self.tint(theme.accent).modifier(ThemedFont(design: theme.design))
    }
}

struct ThemeSettingsSection: View {
    @EnvironmentObject var theme: ThemeStore

    var body: some View {
        Section {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 16) {
                    ForEach(ThemeStore.presets) { preset in
                        Button { theme.apply(preset) } label: {
                            VStack(spacing: 6) {
                                Circle()
                                    .fill(LinearGradient(colors: [preset.top, preset.bottom], startPoint: .top, endPoint: .bottom))
                                    .overlay(Circle().stroke(preset.accent, lineWidth: 3))
                                    .frame(width: 46, height: 46)
                                Text(preset.id).font(.caption2)
                            }
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.vertical, 6)
            }
            ColorPicker("Accent color", selection: $theme.accent, supportsOpacity: false)
            ColorPicker("Background top", selection: $theme.gradientTop, supportsOpacity: false)
            ColorPicker("Background bottom", selection: $theme.gradientBottom, supportsOpacity: false)
            Picker("Font", selection: $theme.fontStyle) {
                Text("Default").tag("default")
                Text("Rounded").tag("rounded")
                Text("Serif").tag("serif")
                Text("Mono").tag("mono")
            }
        } header: {
            Text("Theme")
        } footer: {
            Text("Tap a preset, then fine-tune any color. Background colors show when no background photo is set.")
        }

        Section("Lyrics screen") {
            ColorPicker("Current line", selection: $theme.lyricActive)
            ColorPicker("Other lines", selection: $theme.lyricInactive)
            VStack(alignment: .leading) {
                Text("Text size: \(Int(theme.lyricSize))")
                Slider(value: $theme.lyricSize, in: 18...44, step: 1)
            }
            Toggle("Center lyrics", isOn: $theme.lyricsCentered)
        }
    }
}
