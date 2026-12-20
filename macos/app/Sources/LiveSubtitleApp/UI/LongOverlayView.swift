import SwiftUI

final class LongOverlayUIState: ObservableObject {
    @Published var followBottom: Bool = true
}

struct LongOverlayView: View {
    @ObservedObject var appState: AppState
    @StateObject private var uiState = LongOverlayUIState()

    private var fontSize: CGFloat {
        CGFloat(appState.config.appearance.long.font)
    }

    private var bgAlpha: Double {
        appState.config.appearance.long.alpha
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Circle()
                    .fill(appState.isRecording ? Color.red : Color.white.opacity(0.45))
                    .frame(width: 9, height: 9)
                Text("实时长文")
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundColor(.white.opacity(0.94))
                Spacer()
                if appState.overlayInteractive {
                    Button(uiState.followBottom ? "自动滚底: 开" : "自动滚底: 关") {
                        uiState.followBottom.toggle()
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundColor(.white.opacity(0.82))

                    Button("复制") {
                        appState.copyCurrentTranscript()
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundColor(.white.opacity(0.92))
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .background(Color.white.opacity(0.07))

            Divider().background(Color.white.opacity(0.14))

            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 11) {
                        if appState.segments.isEmpty && appState.activePartial == nil {
                            Text(appState.isRecording ? "正在聆听系统音频..." : "暂无字幕记录")
                                .font(.system(size: max(14, fontSize)))
                                .foregroundColor(.white.opacity(0.6))
                                .padding(.top, 12)
                        }

                        ForEach(appState.segments) { seg in
                            segmentRow(seg)
                                .id(seg.id)
                        }

                        if let partial = appState.activePartial, !partial.text.isEmpty {
                            HStack(alignment: .top, spacing: 8) {
                                Text("[\(partial.formattedTime)]")
                                    .font(.system(size: max(12, fontSize - 1.5), design: .monospaced))
                                    .foregroundColor(.yellow.opacity(0.85))
                                Text(partial.text)
                                    .font(.system(size: fontSize))
                                    .foregroundColor(.white.opacity(0.8))
                                    .italic()
                            }
                            .id("active_partial")
                        }
                    }
                    .padding(16)
                }
                .onChange(of: appState.segments.last) { _, _ in
                    guard uiState.followBottom else { return }
                    if let last = appState.segments.last {
                        withAnimation(.easeOut(duration: 0.15)) {
                            proxy.scrollTo(last.id, anchor: .bottom)
                        }
                    }
                }
                .onChange(of: appState.activePartial?.text) { _, _ in
                    guard uiState.followBottom, appState.activePartial != nil else { return }
                    withAnimation(.easeOut(duration: 0.12)) {
                        proxy.scrollTo("active_partial", anchor: .bottom)
                    }
                }
            }
        }
        .background(
            ZStack {
                GlassBackdropView(material: .hudWindow, blendingMode: .behindWindow)
                Color.black.opacity(bgAlpha * 0.72)
            }
            .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        )
        .liquidGlassCard(cornerRadius: 18)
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

    @ViewBuilder
    private func segmentRow(_ seg: SubtitleSegment) -> some View {
        let translated = appState.translateEnabled && !seg.translation.isEmpty
        let layout = appState.bilingualLayout
        HStack(alignment: .top, spacing: 8) {
            Text("[\(seg.formattedTime)]")
                .font(.system(size: max(12, fontSize - 1.5), design: .monospaced))
                .foregroundColor(.cyan.opacity(0.9))
            VStack(alignment: .leading, spacing: 4) {
                if translated && layout != .originalTop {
                    Text(seg.translation).foregroundColor(.green.opacity(0.92))
                }
                if !translated || layout != .translationOnly {
                    Text(seg.text)
                        .fontWeight(seg.isRefined ? .medium : .regular)
                        .foregroundColor(.white)
                }
                if translated && layout == .originalTop {
                    Text(seg.translation).foregroundColor(.green.opacity(0.92))
                }
            }
            .font(.system(size: fontSize))
            .fixedSize(horizontal: false, vertical: true)
        }
    }
}
