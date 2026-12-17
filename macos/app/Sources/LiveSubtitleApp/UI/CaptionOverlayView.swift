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
        let primaryText: String = {
            guard let seg else {
                return appState.isRecording ? "正在聆听系统音频..." : "实时字幕已就绪"
            }
            if appState.translateEnabled, !seg.translation.isEmpty {
                return seg.translation
            }
            return seg.text
        }()

        let secondaryText: String? = {
            guard let seg, appState.translateEnabled, !seg.translation.isEmpty else { return nil }
            return seg.text
        }()

        HStack(alignment: .center, spacing: 14) {
            Circle()
                .fill(appState.isRecording ? Color.red : Color.white.opacity(0.45))
                .frame(width: 10, height: 10)
                .shadow(color: appState.isRecording ? .red.opacity(0.85) : .clear, radius: 5)

            VStack(alignment: .leading, spacing: 4) {
                Text(primaryText)
                    .font(.system(size: fontSize, weight: .semibold))
                    .foregroundColor(.white)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                    .shadow(color: .black.opacity(0.65), radius: 2, x: 0, y: 1)

                if let secondaryText, !secondaryText.isEmpty {
                    Text(secondaryText)
                        .font(.system(size: max(13, fontSize - 3), weight: .regular))
                        .foregroundColor(.white.opacity(0.82))
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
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
        .padding(4)
    }
}
