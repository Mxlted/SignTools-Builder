import AppKit
import SwiftUI

enum Palette {
    // The last two values apply when Increase Contrast is on.
    private static func color(_ light: Int, _ dark: Int, _ strongLight: Int? = nil, _ strongDark: Int? = nil) -> NSColor {
        NSColor(name: nil) { appearance in
            let rgb: Int
            switch appearance.bestMatch(from: [.aqua, .darkAqua, .accessibilityHighContrastAqua, .accessibilityHighContrastDarkAqua]) {
            case .darkAqua?: rgb = dark
            case .accessibilityHighContrastAqua?: rgb = strongLight ?? light
            case .accessibilityHighContrastDarkAqua?: rgb = strongDark ?? dark
            default: rgb = light
            }
            return NSColor(srgbRed: CGFloat(rgb >> 16) / 255,
                           green: CGFloat((rgb >> 8) & 255) / 255,
                           blue: CGFloat(rgb & 255) / 255, alpha: 1)
        }
    }

    static let paperColor = color(0xF6F2E9, 0x2C2926)
    static let paper = Color(nsColor: paperColor)
    static let surfaceColor = color(0xFFFDF8, 0x211F1D)
    static let surface = Color(nsColor: surfaceColor)
    static let ink = Color(nsColor: color(0x29241E, 0xF9F5EC))
    static let muted = Color(nsColor: color(0x6A635A, 0xBDB6AA, 0x463F37, 0xE0DACE))
    static let rule = Color(nsColor: color(0xDCD6CB, 0x49443F, 0x857D72, 0x968E82))
    static let border = Color(nsColor: color(0xD6D3CD, 0x4A4745, 0x6A635A, 0xBDB6AA))
    static let accent = Color(nsColor: color(0xAD351B, 0xFF916E, 0x8A2410, 0xFFB39A))
    static let selection = Color(nsColor: color(0xAD351B, 0xAC422A))
    static let green = Color(nsColor: color(0x306A48, 0x8BCEA3, 0x1F4F33, 0xAEE3C1))
    static let vermilion = Color(nsColor: color(0xB63718, 0xFD926C))
    static let onVermilion = Color(nsColor: color(0xFFFAF0, 0x31170E))
}

struct Rule: View {
    @Environment(\.displayScale) private var scale
    var body: some View { Rectangle().fill(Palette.rule).frame(height: 1 / scale) }
}

struct SectionHeading: View {
    let title: String
    init(_ title: String) { self.title = title }

    var body: some View {
        Text(title)
            .font(.system(size: 16, weight: .semibold))
            .tracking(-0.25)
            .accessibilityAddTraits(.isHeader)
    }
}

struct ToolButtonStyle: ButtonStyle {
    enum Role { case icon, small, stop, start }
    let role: Role
    @Environment(\.isEnabled) private var enabled
    @State private var hovering = false

    init(_ role: Role) { self.role = role }

    func makeBody(configuration: Configuration) -> some View {
        let icon = role == .icon
        let large = role == .stop || role == .start
        let base = role == .start ? Palette.vermilion : (icon ? .clear : Palette.surface)
        let shape = RoundedRectangle(cornerRadius: large ? 9 : 7, style: .continuous)
        return configuration.label
            .font(.system(size: large ? 13 : 12, weight: large ? .semibold : .medium))
            .foregroundStyle(role == .start ? Palette.onVermilion : (icon && !hovering ? Palette.muted : Palette.ink))
            .padding(.horizontal, icon ? 0 : large ? 15 : 10)
            .frame(minWidth: icon ? 28 : nil, minHeight: large ? 36 : 28)
            .contentShape(shape)
            .background {
                shape.fill(base)
                    .shadow(color: .black.opacity(icon ? 0 : 0.04), radius: 1, y: 1)
                shape.fill(Palette.ink.opacity(configuration.isPressed ? 0.13 : (hovering && enabled ? 0.06 : 0)))
                if !icon && role != .start {
                    shape.strokeBorder(Palette.border)
                    shape.strokeBorder(Palette.ink.opacity(hovering && enabled ? 0.2 : 0))
                }
            }
            .opacity(enabled ? 1 : 0.48)
            .onHover { hovering = $0 }
    }
}

struct SigningStamp: View {
    let state: BuilderState
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static func layer(_ name: String) -> NSImage {
        Bundle.main.url(forResource: name, withExtension: "png").flatMap(NSImage.init(contentsOf:)) ?? NSImage()
    }
    private static let sheet = layer("Paper")
    private static let stamp = layer("Stamp")

    var body: some View {
        let down = state == .signing
        let idle = state == .stopped || state == .failed
        ZStack {
            Image(nsImage: Self.sheet).resizable().interpolation(.high)
            Image(nsImage: Self.stamp).resizable().interpolation(.high)
                .rotationEffect(.degrees(down ? 0 : idle ? -11 : 11), anchor: .center)
                .offset(x: down ? -4 : idle ? -7 : 5, y: down ? 12 : idle ? 9 : 0)
        }
        .frame(width: 105, height: 93)
        .saturation(idle ? 0.45 : 1)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.22), value: state)
        .accessibilityHidden(true)
    }
}

extension BuilderState {
    // A template silhouette of the app icon. A glint identifies active signing, and an exclamation
    // mark means something needs the user, even while the builder keeps running.
    func menuBarImage(attention: Bool) -> NSImage {
        let image = NSImage(size: NSSize(width: 20, height: 18), flipped: true) { _ in
            NSColor.black.set()
            let stamp = NSBezierPath()
            stamp.move(to: NSPoint(x: 3, y: 12.5))
            stamp.curve(to: NSPoint(x: 7.5, y: 9), controlPoint1: NSPoint(x: 3, y: 9), controlPoint2: NSPoint(x: 4, y: 9))
            stamp.curve(to: NSPoint(x: 6.5, y: 4.5), controlPoint1: NSPoint(x: 9, y: 7), controlPoint2: NSPoint(x: 6.5, y: 6.5))
            stamp.appendArc(withCenter: NSPoint(x: 10, y: 4.5), radius: 3.5, startAngle: 180, endAngle: 360)
            stamp.curve(to: NSPoint(x: 12.5, y: 9), controlPoint1: NSPoint(x: 13.5, y: 6.5), controlPoint2: NSPoint(x: 11, y: 7))
            stamp.curve(to: NSPoint(x: 17, y: 12.5), controlPoint1: NSPoint(x: 16, y: 9), controlPoint2: NSPoint(x: 17, y: 9))
            stamp.close()
            if self == .stopped || self == .failed {
                stamp.lineWidth = 1.4
                stamp.lineJoinStyle = .round
                stamp.stroke()
            } else {
                stamp.fill()
            }
            NSBezierPath(roundedRect: NSRect(x: 3, y: 14.5, width: 14, height: 2),
                         xRadius: 0.7, yRadius: 0.7).fill()
            if self == .signing && !attention {
                let glint = NSBezierPath()
                glint.move(to: NSPoint(x: 17, y: 0))
                for (x, y) in [(18, 2), (20, 3), (18, 4), (17, 7), (16, 4), (14, 3), (16, 2)] {
                    glint.line(to: NSPoint(x: x, y: y))
                }
                glint.fill()
            } else if attention || self == .failed {
                NSBezierPath(roundedRect: NSRect(x: 17, y: 1, width: 2, height: 5), xRadius: 1, yRadius: 1).fill()
                NSBezierPath(ovalIn: NSRect(x: 17, y: 7, width: 2, height: 2)).fill()
            }
            return true
        }
        image.isTemplate = true
        return image
    }
}
