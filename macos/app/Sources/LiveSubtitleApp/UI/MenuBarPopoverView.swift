import SwiftUI

struct MenuBarPopoverView: View {
    @ObservedObject var appState: AppState

    var body: some View {
        ZStack {
            GlassBackdropView(material: .popover, blendingMode: .behindWindow)
                .ignoresSafeArea()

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
        }
        .frame(width: 368)
    }

    private var headerSection: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 8) {
                    Circle()
                        .fill(statusColor)
                        .frame(width: 10, height: 10)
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
                Label(
                    appState.isRecording ? "停止" : "开始",
                    systemImage: appState.isRecording ? "stop.fill" : "play.fill"
                )
                .font(.system(size: 14, weight: .semibold))
                .padding(.horizontal, 12)
                .padding(.vertical, 5)
            }
            .adaptiveGlassButton(prominent: true, tint: appState.isRecording ? .red : .accentColor)
            .controlSize(.large)
        }
        .padding(.horizontal, 2)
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
            let installedEngines = appState.availableEngines
            if installedEngines.count > 1 {
                VStack(alignment: .leading, spacing: 6) {
                    Text("精校引擎")
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundColor(.secondary)
                    Picker("", selection: Binding(
                        get: { appState.engine },
                        set: { appState.engine = $0 }
                    )) {
                        ForEach(installedEngines) { eng in
                            Text(eng.shortLabel)
                                .font(.system(size: 13))
                                .tag(eng)
                        }
                    }
                    .pickerStyle(.segmented)
                    .controlSize(.regular)
                    .labelsHidden()
                }
            } else if let onlyEngine = installedEngines.first {
                HStack {
                    Text("精校引擎")
                        .font(.system(size: 13.5, weight: .medium))
                    Spacer()
                    Text(onlyEngine.shortLabel)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundColor(.secondary)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 3)
                        .liquidGlassCapsule()
                }
            } else if appState.backendConnected {
                HStack {
                    Label("尚未安装精校模型", systemImage: "arrow.down.circle")
                        .font(.system(size: 13))
                        .foregroundColor(.orange)
                    Spacer()
                    Button("去下载") {
                        appState.openManagerWindow()
                    }
                    .font(.system(size: 12.5, weight: .medium))
                    .adaptiveGlassButton()
                    .controlSize(.small)
                }
            }

            Divider().opacity(0.35)

            HStack {
                Text("显示模式")
                    .font(.system(size: 13.5, weight: .medium))
                Spacer()
                Picker("", selection: Binding(
                    get: { appState.overlayMode },
                    set: { appState.overlayMode = $0 }
                )) {
                    ForEach(OverlayMode.allCases) { m in
                        Text(m.label).tag(m)
                    }
                }
                .pickerStyle(.segmented)
                .frame(width: 172)
                .labelsHidden()
            }

            if appState.isTranslateModelReady {
                toggleRow(
                    title: "MLX 离线翻译 (外语 → 中文)",
                    isOn: Binding(
                        get: { appState.translateEnabled },
                        set: { appState.translateEnabled = $0 }
                    )
                )
            }

            toggleRow(
                title: "字幕鼠标穿透",
                isOn: Binding(
                    get: { appState.passthru },
                    set: { appState.passthru = $0 }
                )
            )

            toggleRow(
                title: "实时写入文本日志 (带时间戳)",
                isOn: Binding(
                    get: { appState.loggingEnabled },
                    set: { appState.loggingEnabled = $0 }
                )
            )
        }
        .padding(14)
        .liquidGlassCard(cornerRadius: 16)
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
            HStack {
                Text("字幕外观")
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundColor(.secondary)
                Spacer()
                Button(appState.overlayVisible ? "隐藏悬浮窗" : "预览悬浮窗") {
                    if appState.overlayVisible {
                        appState.hideOverlay()
                    } else {
                        appState.showOverlayPreview()
                    }
                }
                .font(.system(size: 12.5, weight: .medium))
                .adaptiveGlassButton()
                .controlSize(.small)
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
                appState.shutdown()
                NSApp.terminate(nil)
            }
            .font(.system(size: 13, weight: .medium))
            .adaptiveGlassButton()
            .controlSize(.regular)
        }
    }

    private var statusColor: Color {
        if appState.isRecording { return .red }
        return appState.backendConnected ? .green : .orange
    }

    private var backendStatusText: String {
        if !appState.backendConnected { return "后端离线" }
        if appState.isRecording { return appState.refineReady ? "录制中 · MLX 精校" : "录制中 · 流式识别" }
        return "本机离线已就绪"
    }
}
