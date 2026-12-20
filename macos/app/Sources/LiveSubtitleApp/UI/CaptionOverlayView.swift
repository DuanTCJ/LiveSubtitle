import SwiftUI

struct CaptionOverlayView: View {
    @ObservedObject var appState: AppState

    private var fontSize: CGFloat {
        CGFloat(appState.config.appearance.caption.font)
    }

    private var bgAlpha: Double {
        appState.config.appearance.caption.alpha
    }

    var body: some View {
        let seg = appState.latestDisplaySegment
        let hasTranslation = appState.translateEnabled && !(seg?.translation.isEmpty ?? true)

        let primaryText: String = {
            guard let seg else {
                return appState.isRecording ? "正在聆听系统音频..." : "实时字幕已就绪"
            }
            if hasTranslation {
                switch appState.bilingualLayout {
                case .translationTop, .translationOnly:
                    return seg.translation
                case .originalTop:
                    return seg.text
                }
            }
            return seg.text
        }()

        let secondaryText: String? = {
            guard let seg, hasTranslation else { return nil }
            switch appState.bilingualLayout {
            case .translationTop:
                return seg.text
            case .originalTop:
                return seg.translation
            case .translationOnly:
                return nil
            }
        }()

        let secondaryIsTranslation = (appState.bilingualLayout == .originalTop)

        HStack(alignment: .center, spacing: 14) {
            Circle()
                .fill(appState.isRecording ? Color.red : Color.white.opacity(0.45))
                .frame(width: 10, height: 10)
                .shadow(color: appState.isRecording ? .red.opacity(0.85) : .clear, radius: 5)

            VStack(alignment: .leading, spacing: 5) {
                Text(primaryText)
                    .font(.system(size: fontSize, weight: .semibold))
                    .foregroundColor(.white)
                    .multilineTextAlignment(.leading)
                    .shadow(color: .black.opacity(0.65), radius: 2, x: 0, y: 1)

                if let secondaryText, !secondaryText.isEmpty {
                    Text(secondaryText)
                        .font(.system(size: max(13, fontSize - 2.5), weight: secondaryIsTranslation ? .medium : .regular))
                        .foregroundColor(secondaryIsTranslation ? Color(red: 0.68, green: 0.96, blue: 0.80) : .white.opacity(0.78))
                        .multilineTextAlignment(.leading)
                        .shadow(color: .black.opacity(0.55), radius: 1.5, x: 0, y: 1)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .animation(.easeOut(duration: 0.15), value: primaryText)
            .animation(.easeOut(duration: 0.15), value: secondaryText)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 14)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(
            ZStack {
                GlassBackdropView(material: .hudWindow, blendingMode: .behindWindow)
                Color.black.opacity(bgAlpha * 0.72)
            }
            .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        )
        .liquidGlassCard(cornerRadius: 20)
        .overlay(alignment: .bottomTrailing) {
            if appState.overlayInteractive {
                Image(systemName: "arrow.up.left.and.arrow.down.right")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundColor(.white.opacity(0.55))
                    .padding(10)
            }
        }
        .padding(4)
        .background(appState.overlayInteractive ? Color.white.opacity(0.002) : Color.clear)
    }
}
