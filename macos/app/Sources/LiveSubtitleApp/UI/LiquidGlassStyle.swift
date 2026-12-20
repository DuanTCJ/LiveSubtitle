import AppKit
import SwiftUI

/// Behind-window vibrancy backdrop for modern macOS windows and floating HUDs.
struct GlassBackdropView: NSViewRepresentable {
    var material: NSVisualEffectView.Material = .popover
    var blendingMode: NSVisualEffectView.BlendingMode = .behindWindow

    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = material
        view.blendingMode = blendingMode
        view.state = .active
        view.isEmphasized = true
        return view
    }

    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {
        nsView.material = material
        nsView.blendingMode = blendingMode
        nsView.state = .active
    }
}

/// True macOS 26/27 Liquid Glass Capsule button style with uniform height and zero legacy AppKit bevels.
struct LiquidGlassPillButtonStyle: ButtonStyle {
    var prominent: Bool = false
    var tint: Color? = nil
    var compact: Bool = false

    func makeBody(configuration: Configuration) -> some View {
        let hPad: CGFloat = compact ? 11 : 14
        let vPad: CGFloat = compact ? 5 : 7
        let minH: CGFloat = compact ? 26 : 30
        let activeTint = tint ?? Color.accentColor

        configuration.label
            .lineLimit(1)
            .foregroundColor(prominent ? .white : .primary)
            .padding(.horizontal, hPad)
            .padding(.vertical, vPad)
            .frame(minHeight: minH)
            .contentShape(Capsule())
            .modifier(
                LiquidGlassButtonSurface(
                    prominent: prominent,
                    tint: prominent ? activeTint : tint,
                    isPressed: configuration.isPressed
                )
            )
            .scaleEffect(configuration.isPressed ? 0.97 : 1.0)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

private struct LiquidGlassButtonSurface: ViewModifier {
    var prominent: Bool
    var tint: Color?
    var isPressed: Bool

    func body(content: Content) -> some View {
        if #available(macOS 26.0, *) {
            let glass: Glass = {
                var g = Glass.regular.interactive()
                if prominent, let tint {
                    g = g.tint(tint)
                } else if let tint {
                    g = g.tint(tint.opacity(0.35))
                }
                return g
            }()
            content
                .background(
                    Capsule()
                        .fill(prominent ? (tint ?? Color.accentColor).opacity(isPressed ? 0.85 : 0.92) : Color.clear)
                )
                .glassEffect(glass, in: Capsule())
        } else {
            content
                .background(
                    Capsule()
                        .fill(prominent ? (tint ?? Color.accentColor).opacity(isPressed ? 0.8 : 0.95) : Color.primary.opacity(isPressed ? 0.14 : 0.08))
                        .overlay(
                            Capsule().strokeBorder(Color.white.opacity(prominent ? 0.25 : 0.18), lineWidth: 0.75)
                        )
                )
        }
    }
}

struct LiquidGlassCardModifier: ViewModifier {
    var cornerRadius: CGFloat = 16
    var tint: Color? = nil

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        if #available(macOS 26.0, *) {
            if let tint {
                content
                    .glassEffect(.regular.tint(tint), in: shape)
            } else {
                content
                    .glassEffect(.regular, in: shape)
            }
        } else {
            content
                .background(
                    shape
                        .fill(.ultraThinMaterial)
                        .overlay(
                            shape.fill((tint ?? .white).opacity(tint == nil ? 0.04 : 0.14))
                        )
                        .overlay(
                            shape.strokeBorder(Color.white.opacity(0.18), lineWidth: 0.75)
                        )
                )
        }
    }
}

struct LiquidGlassCapsuleModifier: ViewModifier {
    var tint: Color? = nil
    var interactive: Bool = false

    func body(content: Content) -> some View {
        if #available(macOS 26.0, *) {
            let base: Glass = {
                var g = Glass.regular
                if let tint { g = g.tint(tint) }
                if interactive { g = g.interactive() }
                return g
            }()
            content.glassEffect(base, in: Capsule())
        } else {
            content
                .background(
                    Capsule()
                        .fill(.thinMaterial)
                        .overlay(
                            Capsule().fill((tint ?? .white).opacity(tint == nil ? 0.06 : 0.18))
                        )
                        .overlay(
                            Capsule().strokeBorder(Color.white.opacity(0.2), lineWidth: 0.75)
                        )
                )
        }
    }
}

extension View {
    func liquidGlassCard(cornerRadius: CGFloat = 16, tint: Color? = nil) -> some View {
        modifier(LiquidGlassCardModifier(cornerRadius: cornerRadius, tint: tint))
    }

    func liquidGlassCapsule(tint: Color? = nil, interactive: Bool = false) -> some View {
        modifier(LiquidGlassCapsuleModifier(tint: tint, interactive: interactive))
    }

    func adaptiveGlassButton(prominent: Bool = false, tint: Color? = nil, compact: Bool = false) -> some View {
        self.buttonStyle(LiquidGlassPillButtonStyle(prominent: prominent, tint: tint, compact: compact))
    }
}
