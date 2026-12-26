import SwiftUI

extension UIColor {
    convenience init(hex: Int) {
        self.init(
            red: CGFloat((hex >> 16) & 255) / 255, green: CGFloat((hex >> 8) & 255) / 255,
            blue: CGFloat(hex & 255) / 255, alpha: 1)
    }
}

extension Color {
    init(_ light: Int, _ dark: Int? = nil) {
        self.init(uiColor: UIColor { style in UIColor(hex: style.userInterfaceStyle == .dark ? dark ?? light : light) })
    }
    static let canvas = Color(0xFCFAF6, 0x171715)
    static let panel = Color(0xF1ECE3, 0x292925)
    static let ink = Color(0x282620, 0xF6F1E9)
    static let faded = Color(0x746F66, 0xB8B3AA)
    static let vermilion = Color(0xB34326, 0xF08D6D)
}

extension Font {
    static func book(_ size: CGFloat, _ weight: Font.Weight = .regular) -> Font {
        .system(size: size, weight: weight, design: .serif)
    }
}

extension Ink {
    var ui: UIColor {
        switch self {
        case .honey: UIColor(hex: 0xFBD265)
        case .mint: UIColor(hex: 0x82DCAD)
        case .sky: UIColor(hex: 0x88C9F0)
        case .rose: UIColor(hex: 0xF89B9F)
        case .lilac: UIColor(hex: 0xC8A8F5)
        }
    }
    var tint: Color { Color(uiColor: ui) }
}

extension Typesetting {
    var preferredScheme: ColorScheme? {
        appearance == .system ? nil : (dark ? .dark : .light)
    }

    var dark: Bool {
        switch appearance {
        case .dark: true
        case .light: false
        default: page == .black || page == .grey
        }
    }

    var background: Color {
        switch page {
        case .white: Color(dark ? 0x151516 : 0xFFFFFF)
        case .cream: Color(dark ? 0x262525 : 0xEEEDED)
        case .sand: Color(dark ? 0x32271D : 0xEDDCB9)
        case .green: Color(dark ? 0x1B2923 : 0xDBE5D4)
        case .grey: Color(dark ? 0x49494C : 0xE5E7EB)
        case .bold: Color(dark ? 0x141414 : 0xFFFFFF)
        case .focus: Color(dark ? 0x26231D : 0xFDFBF2)
        case .black: Color(dark ? 0x080809 : 0xF5F5F5)
        }
    }

    var foreground: UIColor {
        switch page {
        case .white: UIColor(hex: dark ? 0xE8E8E9 : 0x242425)
        case .cream: UIColor(hex: dark ? 0xEAE6DF : 0x171616)
        case .sand: UIColor(hex: dark ? 0xDFCAA7 : 0x493423)
        case .green: UIColor(hex: dark ? 0xD5E4D7 : 0x283627)
        case .grey: UIColor(hex: dark ? 0xD4D3D7 : 0x3D4146)
        case .bold: UIColor(hex: dark ? 0xFAFAFA : 0x181818)
        case .focus: UIColor(hex: dark ? 0xF2EFDF : 0x211F12)
        case .black: UIColor(hex: dark ? 0xC9C9C7 : 0x101010)
        }
    }
}

extension View {
    @ViewBuilder func readingCircle() -> some View {
        if #available(iOS 26.0, *) {
            self.glassEffect(.regular.interactive(), in: Circle())
        } else {
            self.background(.thinMaterial, in: Circle())
                .overlay(Circle().strokeBorder(.primary.opacity(0.13), lineWidth: 0.6))
        }
    }
}

struct RoundButton: View {
    let icon: String
    let label: String
    var emphasized = false
    var action: () -> Void
    var body: some View {
        Button(action: action) {
            Image(systemName: icon).font(.system(size: 17, weight: .medium))
                .frame(width: 42, height: 42)
                .foregroundStyle(emphasized ? .white : Color.ink)
                .background(emphasized ? Color(0xB34326) : Color.panel, in: Circle())
        }
        .accessibilityLabel(label)
    }
}

struct PageTitle<Controls: View>: View {
    let title: String
    @ViewBuilder var controls: () -> Controls
    var body: some View {
        HStack(spacing: 10) {
            Text(title).font(.book(35, .semibold)).tracking(-1).lineLimit(1).minimumScaleFactor(0.7)
            Spacer(minLength: 0)
            controls()
        }
        .foregroundStyle(Color.ink).padding(.horizontal, 22).padding(.vertical, 16)
    }
}

struct CloseButton: View {
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        Button {
            dismiss()
        } label: {
            Image(systemName: "xmark")
        }.accessibilityLabel("Закрыть")
    }
}

extension View {
    func errors(_ library: Library) -> some View {
        alert(
            AppIdentity.name,
            isPresented: Binding(get: { library.problem != nil }, set: { if !$0 { library.problem = nil } })
        ) {
            Button("Закрыть", role: .cancel) {}
        } message: {
            Text(library.problem ?? "")
        }
    }
}
