// SPDX-License-Identifier: MIT

import SwiftUI

/// The RouteVPN colours, the same as on Android. The app is always dark.
enum Palette {
    static let background = Color(hex: 0x15212F)
    static let surface = Color(hex: 0x1C2B3B)
    static let raised = Color(hex: 0x1F3042)
    static let selected = Color(hex: 0x26405E)
    static let border = Color(hex: 0x2C3E52)
    static let fieldBorder = Color(hex: 0x34475C)
    static let chip = Color(hex: 0x233A57)
    static let onChip = Color(hex: 0xCFE0FB)
    static let text = Color(hex: 0xE9EAF0)
    static let label = Color(hex: 0xC9D0DA)
    static let secondary = Color(hex: 0xA3AEBC)
    static let primary = Color(hex: 0x2563EB)
    static let accent = Color(hex: 0x3B82F0)
    static let link = Color(hex: 0x7DB0F7)
    static let error = Color(hex: 0xFF9B9B)
    static let danger = Color(hex: 0xF08A91)
    static let dangerBorder = Color(hex: 0x5A2D35)
    static let dangerTile = Color(hex: 0xD64E58).opacity(0.25)
    static let success = Color(hex: 0x6FD19C)
    static let successBadge = Color(hex: 0x1E3B30)
    static let onSuccessBadge = Color(hex: 0x7FD8A8)
    static let connected = Color(hex: 0x2F8F62)
    static let disabled = Color(hex: 0x3A4A5C)
    static let warning = Color(hex: 0xF5B54A)
    static let noticeSurface = Color(hex: 0x3D3219)
    static let noticeText = Color(hex: 0xFFDC94)
}

extension Color {
    init(hex: UInt32) {
        self.init(
            .sRGB, red: Double(hex >> 16 & 0xFF) / 255, green: Double(hex >> 8 & 0xFF) / 255, blue: Double(hex & 0xFF) / 255
        )
    }
}

/// A line icon from the asset catalog, in the current foreground colour.
struct Icon: View {
    let name: String
    let size: CGFloat

    init(_ name: String, size: CGFloat = 22) {
        self.name = name
        self.size = size
    }

    var body: some View {
        Image("ic_" + name).resizable().frame(width: size, height: size).accessibilityHidden(true)
    }
}

/// The logo and the name, as on every first screen.
struct Wordmark: View {
    let font: Font

    var body: some View {
        (Text(verbatim: "Route") + Text(verbatim: "VPN").foregroundColor(Palette.accent)).font(font.weight(.bold))
    }
}

struct PrimaryButton: View {
    let title: String
    var busy = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            ZStack {
                Text(title).font(.headline).opacity(busy ? 0 : 1)
                if busy { ProgressView().tint(.white) }
            }
            .frame(maxWidth: .infinity, minHeight: 52)
            .background(Palette.primary)
            .foregroundColor(.white)
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .disabled(busy)
        .accessibilityLabel(busy ? tr("routevpn_loading") : title)
    }
}

/// A text link with a full-size touch target.
struct LinkButton: View {
    let title: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title).font(.subheadline.weight(.semibold)).frame(minHeight: 44).contentShape(Rectangle())
        }
        .foregroundColor(Palette.link)
    }
}

/// "New to RouteVPN? Sign up".
struct PromptLink: View {
    let prompt: String
    let title: String
    let action: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            Text(prompt).font(.subheadline).foregroundColor(Palette.secondary)
            LinkButton(title: title, action: action)
        }
        .frame(maxWidth: .infinity)
    }
}

struct Card: ViewModifier {
    var radius: CGFloat = 24

    func body(content: Content) -> some View {
        content
            .background(Palette.surface)
            .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: radius, style: .continuous).stroke(Palette.border))
    }
}

extension View {
    func card(radius: CGFloat = 24) -> some View {
        modifier(Card(radius: radius))
    }

    /// The content of a screen opened from the menu.
    func screenColumn() -> some View {
        padding(.horizontal, 16).padding(.bottom, MainView.barSpace).column()
    }

    /// The background and title of a screen opened from the menu.
    func screen(title: String) -> some View {
        foregroundColor(Palette.text)
            .background(Palette.background.ignoresSafeArea())
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
    }

    /// One centred column on an iPad.
    func column() -> some View {
        frame(maxWidth: 480).frame(maxWidth: .infinity)
    }
}

/// A country's round flag, or the bolt for AUTO.
struct LocationBadge: View {
    let option: LocationOption
    var size: CGFloat = 38

    var body: some View {
        Group {
            if option.isAuto {
                Icon("bolt", size: size * 0.53).foregroundColor(Palette.link)
                    .frame(width: size, height: size).background(Palette.chip)
            } else if let flag = UIImage(named: "flag_" + option.countryCode.lowercased()) {
                Image(uiImage: flag).resizable().frame(width: size, height: size)
            } else {
                Text(verbatim: option.countryCode).font(.caption.weight(.bold)).foregroundColor(Palette.onChip)
                    .frame(width: size, height: size).background(Palette.chip)
            }
        }
        .clipShape(Circle())
        .overlay(Circle().stroke(Color.white.opacity(0.14)))
        .accessibilityHidden(true)
    }
}
