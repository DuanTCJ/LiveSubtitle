import AppKit
import SwiftUI

/// Behind-window vibrancy backdrop for popovers and modern macOS windows.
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

    @ViewBuilder
    func adaptiveGlassButton(prominent: Bool = false, tint: Color? = nil) -> some View {
        if #available(macOS 26.0, *) {
            if prominent {
                if let tint {
                    self.buttonStyle(.glassProminent).tint(tint)
                } else {
                    self.buttonStyle(.glassProminent)
                }
            } else {
                if let tint {
                    self.buttonStyle(.glass).tint(tint)
                } else {
                    self.buttonStyle(.glass)
                }
            }
        } else {
            if prominent {
                if let tint {
                    self.buttonStyle(.borderedProminent).tint(tint)
                } else {
                    self.buttonStyle(.borderedProminent)
                }
            } else {
                self.buttonStyle(.bordered)
            }
        }
    }
}
