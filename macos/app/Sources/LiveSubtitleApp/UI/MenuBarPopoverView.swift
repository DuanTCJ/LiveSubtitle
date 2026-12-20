import AppKit
import SwiftUI
import Translation

final class PopoverTranslationUIState: ObservableObject {
    @Published var translationConfig: Any? = nil
}

struct MenuBarPopoverView: View {
    @ObservedObject var appState: AppState
    @StateObject private var trUI = PopoverTranslationUIState()

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            headerSection

            if let banner = appState.statusBanner, !banner.isEmpty {
                errorBannerCard(banner)
            }

            if let hkWarn = appState.hotkeyWarning, !hkWarn.isEmpty {
                Text(hkWarn)
                    .font(.system(size: 12))
                    .foregroundColor(.secondary)
                    .lineLimit(2)
                    .padding(.horizontal, 4)
            }

            controlsCard
            appearanceCard

            if !appState.historyItems.isEmpty {
                recentHistoryCard
            }

            footerBar
        }
        .padding(16)
        .frame(width: 368)
        .modifier(AppleTranslationDownloadModifier(trUI: trUI, appState: appState))
    }

    private var headerSection: some View {
        HStack(alignment: .center, spacing: 10) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .center, spacing: 8) {
                    Circle()
                        .fill(statusColor)
                        .frame(width: 10, height: 10)
                        .frame(width: 16, height: 20)
                        .shadow(color: statusColor.opacity(0.65), radius: 4)
                    Text("实时字幕")
                        .font(.system(size: 17, weight: .semibold, design: .rounded))
                }

                Text(backendStatusText)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundColor(.secondary)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 2)
                    .liquidGlassCapsule()
            }

            Spacer()

            Button(action: { appState.toggleRecording() }) {
                HStack(alignment: .center, spacing: 7) {
                    Image(systemName: appState.isFinishing ? "hourglass" : (appState.isRecording ? "stop.fill" : "play.fill"))
                        .frame(width: 16, height: 18)
                    Text(appState.isFinishing ? "保存中" : (appState.isRecording ? "停止" : "开始"))
                }
                .font(.system(size: 14, weight: .semibold))
                .frame(minWidth: 66, minHeight: 24)
            }
            .adaptiveGlassButton(prominent: true, tint: appState.isRecording ? .red : .accentColor)
            .controlSize(.large)
            .disabled(appState.isFinishing)
        }
        .padding(.horizontal, 14)
    }

    private func errorBannerCard(_ banner: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 13))
                    .foregroundColor(.orange)
                    .padding(.top, 1)
                Text(banner)
                    .font(.system(size: 12.5))
                    .foregroundColor(.primary)
                    .fixedSize(horizontal: false, vertical: true)
                    .lineLimit(4)
            }
            HStack {
                Spacer()
                Button("查看错误日志") {
                    appState.openErrorLog()
                }
                .font(.system(size: 12, weight: .medium))
                .adaptiveGlassButton()
                .controlSize(.small)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .liquidGlassCard(cornerRadius: 14, tint: .orange.opacity(0.28))
    }

    private var controlsCard: some View {
        VStack(alignment: .leading, spacing: 11) {
            choiceRow("识别引擎", ASREngine.allCases, $appState.engine,
                      label: { $0.shortLabel },
                      reason: { appState.engineUnavailableReason($0) })

            choiceRow("偏向语言", PreferredLanguage.allCases, $appState.preferredLanguage,
                      label: { $0.shortLabel },
                      reason: { appState.languageUnavailableReason($0) },
                      forceHorizontal: true)

            if appState.engine == .appleSpeech {
                Text("macOS听写API 仅支持中 / 日 / 英，其它语言请切换至 Whisper MLX")
                    .font(.system(size: 11.5))
                    .foregroundColor(.secondary)
                    .padding(.top, -4)
            }

            Divider().opacity(0.35)
            choiceRow("显示模式", OverlayMode.allCases, $appState.overlayMode, label: { $0.label })
            toggleRow(title: "实时翻译 (外语 → 中文)", isOn: $appState.translateEnabled)
            if appState.translateEnabled {
                if appState.applePackState == .needsDownload {
                    Button("安装系统离线翻译包") { triggerApplePackDownload() }
                        .adaptiveGlassButton(prominent: true, compact: true)
                        .frame(maxWidth: .infinity, alignment: .trailing)
                }
                choiceRow("双语样式", BilingualLayout.allCases, $appState.bilingualLayout,
                          label: { $0.shortLabel })
            }

            toggleRow(
                title: "字幕鼠标穿透",
                isOn: Binding(
                    get: { appState.passthru },
                    set: { appState.passthru = $0 }
                )
            )

            if !appState.passthru {
                Text("已关闭穿透：可直接拖动字幕或拖拽四边调整宽高")
                    .font(.system(size: 11.5))
                    .foregroundColor(.secondary)
                    .padding(.top, -4)
            }

            toggleRow(
                title: "实时写入文本日志 (带时间戳)",
                isOn: Binding(
                    get: { appState.loggingEnabled },
                    set: { appState.loggingEnabled = $0 }
                )
            )

            toggleRow(
                title: "在 Dock 中保留图标",
                isOn: Binding(
                    get: { appState.showDockIcon },
                    set: { appState.showDockIcon = $0 }
                )
            )
        }
        .padding(14)
        .liquidGlassCard(cornerRadius: 16)
    }

    private func choiceRow<Option: Equatable>(
        _ title: String, _ options: [Option], _ selection: Binding<Option>,
        label: (Option) -> String, reason: (Option) -> String? = { _ in nil },
        forceHorizontal: Bool = false
    ) -> some View {
        let layout = (!forceHorizontal && options.count >= 4)
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 5))
            : AnyLayout(HStackLayout(alignment: .center, spacing: 8))
        return layout {
            Text(title)
                .font(.system(size: 13.5, weight: .medium))
                .frame(width: 60, alignment: .leading)
            OptionSegments(title: title, labels: options.map(label), reasons: options.map(reason),
                           selected: options.firstIndex(of: selection.wrappedValue)) { index in
                selection.wrappedValue = options[index]
            }
            .frame(maxWidth: .infinity)
        }
        .frame(maxWidth: .infinity, alignment: .trailing)
    }

    private func toggleRow(title: String, isOn: Binding<Bool>) -> some View {
        HStack {
            Text(title)
                .font(.system(size: 13.5, weight: .medium))
            Spacer()
            Toggle("", isOn: isOn)
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.small)
        }
    }

    private var appearanceCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Text("字幕外观")
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundColor(.secondary)
                Spacer()
                if appState.hasCustomOverlayGeometry {
                    Button("重置位置") {
                        appState.resetOverlayGeometry()
                    }
                    .font(.system(size: 12, weight: .medium))
                    .adaptiveGlassButton(compact: true)
                }
                Button(appState.overlayVisible ? "隐藏悬浮窗" : "预览悬浮窗") {
                    if appState.overlayVisible {
                        appState.hideOverlay()
                    } else {
                        appState.showOverlayPreview()
                    }
                }
                .font(.system(size: 12.5, weight: .medium))
                .adaptiveGlassButton(compact: true)
            }

            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text("字号")
                        .font(.system(size: 13, weight: .medium))
                    Spacer()
                    Text("\(Int(appState.captionFontSize)) pt")
                        .font(.system(size: 12.5, design: .monospaced))
                        .foregroundColor(.secondary)
                }
                Slider(
                    value: Binding(
                        get: { appState.captionFontSize },
                        set: { appState.captionFontSize = $0.rounded() }
                    ),
                    in: 12...30
                )
            }

            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text("背景不透明度")
                        .font(.system(size: 13, weight: .medium))
                    Spacer()
                    Text("\(Int(appState.captionAlpha * 100))%")
                        .font(.system(size: 12.5, design: .monospaced))
                        .foregroundColor(.secondary)
                }
                Slider(
                    value: Binding(
                        get: { appState.captionAlpha },
                        set: { appState.captionAlpha = ($0 * 20).rounded() / 20 }
                    ),
                    in: 0.25...0.95
                )
            }
        }
        .padding(14)
        .liquidGlassCard(cornerRadius: 16)
    }

    private var recentHistoryCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("最近历史")
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundColor(.secondary)

            ForEach(appState.historyItems.prefix(3)) { item in
                HStack(spacing: 8) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(item.title)
                            .font(.system(size: 13, weight: .medium))
                            .lineLimit(1)
                        Text("\(item.formattedDuration) · \(item.segmentCount) 句")
                            .font(.system(size: 12))
                            .foregroundColor(.secondary)
                    }
                    Spacer()
                    Button("导出 Word") {
                        appState.exportHistoryDocx(id: item.id)
                    }
                    .font(.system(size: 12, weight: .medium))
                    .adaptiveGlassButton()
                    .controlSize(.small)
                }
            }
        }
        .padding(14)
        .liquidGlassCard(cornerRadius: 16)
    }

    private var footerBar: some View {
        HStack(spacing: 8) {
            Button {
                appState.openManagerWindow()
            } label: {
                Label("管理与设置", systemImage: "slider.horizontal.3")
                    .font(.system(size: 13, weight: .medium))
            }
            .adaptiveGlassButton()
            .controlSize(.regular)

            Button {
                appState.openLogsFolder()
            } label: {
                Label("日志", systemImage: "doc.text")
                    .font(.system(size: 13, weight: .medium))
            }
            .adaptiveGlassButton()
            .controlSize(.regular)

            Spacer()

            Button("退出") {
                NSApp.terminate(nil)
            }
            .font(.system(size: 13, weight: .medium))
            .adaptiveGlassButton()
            .controlSize(.regular)
        }
    }

    private func triggerApplePackDownload() {
        trUI.translationConfig = TranslationSession.Configuration(
            source: Locale.Language(identifier: "en"),
            target: Locale.Language(identifier: "zh-Hans")
        )
    }

    private var statusColor: Color {
        if appState.isRecording { return .red }
        return appState.backendConnected ? .green : .orange
    }

    private var backendStatusText: String {
        if !appState.backendConnected { return "后端离线" }
        if appState.isFinishing { return "正在保存字幕…" }
        if appState.isRecording {
            return appState.refineReady ? "录制中 · \(appState.engine.shortLabel)" : "录制中 · 流式识别"
        }
        return "本机离线已就绪"
    }
}

/// AppKit exposes individual disabled segments and their native hover help.
private struct OptionSegments: NSViewRepresentable {
    let title: String
    let labels: [String]
    let reasons: [String?]
    let selected: Int?
    let select: (Int) -> Void

    final class Coordinator: NSObject {
        var select: (Int) -> Void
        init(_ select: @escaping (Int) -> Void) { self.select = select }

        @objc func changed(_ control: NSSegmentedControl) {
            let index = control.selectedSegment
            if index >= 0 && control.isEnabled(forSegment: index) { select(index) }
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator(select) }

    func makeNSView(context: Context) -> NSSegmentedControl {
        let view = NSSegmentedControl(labels: labels, trackingMode: .selectOne,
                                      target: context.coordinator, action: #selector(Coordinator.changed(_:)))
        view.segmentDistribution = .fillEqually
        view.segmentStyle = .rounded
        view.font = .systemFont(ofSize: 12.5, weight: .medium)
        view.setContentHuggingPriority(.defaultLow, for: .horizontal)
        view.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return view
    }

    func updateNSView(_ view: NSSegmentedControl, context: Context) {
        context.coordinator.select = select
        view.setAccessibilityLabel(title)
        if view.segmentCount != labels.count { view.segmentCount = labels.count }
        for i in labels.indices {
            view.setLabel(labels[i], forSegment: i)
            view.setEnabled(reasons[i] == nil, forSegment: i)
            view.setToolTip(reasons[i] ?? labels[i], forSegment: i)
        }
        view.selectedSegment = selected.flatMap { reasons[$0] == nil ? $0 : nil } ?? -1
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: NSSegmentedControl, context: Context) -> CGSize? {
        CGSize(width: proposal.width ?? nsView.intrinsicContentSize.width,
               height: max(26, nsView.intrinsicContentSize.height))
    }
}

private struct AppleTranslationDownloadModifier: ViewModifier {
    @ObservedObject var trUI: PopoverTranslationUIState
    @ObservedObject var appState: AppState

    func body(content: Content) -> some View {
        content.translationTask(trUI.translationConfig as? TranslationSession.Configuration) { session in
            do {
                try await session.prepareTranslation()
                await MainActor.run {
                    appState.statusBanner = nil
                    appState.refreshAppleTranslationStatus()
                    trUI.translationConfig = nil
                }
            } catch {
                await MainActor.run {
                    appState.statusBanner = "系统翻译包下载未完成: \(error.localizedDescription)"
                    trUI.translationConfig = nil
                }
            }
        }
    }
}
