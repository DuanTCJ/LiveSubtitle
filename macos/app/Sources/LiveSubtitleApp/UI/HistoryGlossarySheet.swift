import AppKit
import SwiftUI

enum ManagerSection: String, CaseIterable, Identifiable {
    case history = "history"
    case glossary = "glossary"
    case models = "models"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .history: return "历史记录"
        case .glossary: return "术语词典"
        case .models: return "模型与引擎"
        }
    }

    var icon: String {
        switch self {
        case .history: return "clock.arrow.circlepath"
        case .glossary: return "text.book.closed"
        case .models: return "cpu"
        }
    }
}

@MainActor
final class HistoryWindowController {
    private unowned let appState: AppState
    private var window: NSWindow?

    init(appState: AppState) {
        self.appState = appState
    }

    func show() {
        if window == nil {
            let view = HistoryGlossarySheet(appState: appState)
            let hosting = NSHostingView(rootView: view)
            let win = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 860, height: 560),
                styleMask: [.titled, .closable, .resizable, .miniaturizable, .fullSizeContentView],
                backing: .buffered,
                defer: false
            )
            win.title = "实时字幕"
            win.titleVisibility = .hidden
            win.titlebarAppearsTransparent = true
            win.isOpaque = false
            win.backgroundColor = .clear
            win.contentView = hosting
            win.minSize = NSSize(width: 760, height: 480)
            win.isReleasedWhenClosed = false
            win.center()
            self.window = win
        }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }
}

final class HistorySheetUIState: ObservableObject {
    @Published var selectedSection: ManagerSection = .models
    @Published var newSourceTerm: String = ""
    @Published var newTargetTerm: String = ""
    @Published var hfEndpointDraft: String = ""
}

struct HistoryGlossarySheet: View {
    @ObservedObject var appState: AppState
    @StateObject private var uiState = HistorySheetUIState()

    var body: some View {
        ZStack {
            GlassBackdropView(material: .underWindowBackground, blendingMode: .behindWindow)
                .ignoresSafeArea()

            HStack(spacing: 0) {
                sidebar
                Divider().opacity(0.25)
                contentPane
            }
        }
        .frame(minWidth: 760, minHeight: 480)
        .onAppear {
            uiState.hfEndpointDraft = appState.config.network.hf_endpoint
            appState.refreshHistory()
            appState.checkModels()
        }
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: "captions.bubble.fill")
                    .font(.system(size: 18))
                    .foregroundColor(.accentColor)
                Text("实时字幕")
                    .font(.system(size: 17, weight: .semibold, design: .rounded))
            }
            .padding(.top, 36)
            .padding(.horizontal, 12)
            .padding(.bottom, 10)

            ForEach(ManagerSection.allCases) { section in
                let isSelected = (uiState.selectedSection == section)
                Button {
                    uiState.selectedSection = section
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: section.icon)
                            .font(.system(size: 14, weight: .medium))
                            .frame(width: 20)
                        Text(section.title)
                            .font(.system(size: 14, weight: isSelected ? .semibold : .medium))
                        Spacer()
                    }
                    .foregroundColor(isSelected ? .primary : .secondary)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 9)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(
                        RoundedRectangle(cornerRadius: 11, style: .continuous)
                            .fill(isSelected ? Color.accentColor.opacity(0.18) : Color.clear)
                    )
                }
                .buttonStyle(.plain)
            }

            Spacer()

            VStack(alignment: .leading, spacing: 8) {
                Button {
                    appState.openLogsFolder()
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: "doc.text")
                            .font(.system(size: 13.5, weight: .medium))
                            .frame(width: 20, alignment: .center)
                        Text("打开文本日志")
                            .font(.system(size: 13, weight: .medium))
                        Spacer()
                    }
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                }
                .adaptiveGlassButton()
                .controlSize(.regular)

                Button {
                    appState.openErrorLog()
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: "exclamationmark.bubble")
                            .font(.system(size: 13.5, weight: .medium))
                            .frame(width: 20, alignment: .center)
                        Text("查看错误日志")
                            .font(.system(size: 13, weight: .medium))
                        Spacer()
                    }
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                }
                .adaptiveGlassButton()
                .controlSize(.regular)
            }
            .padding(.bottom, 14)
        }
        .padding(.horizontal, 12)
        .frame(width: 204)
        .background(GlassBackdropView(material: .sidebar, blendingMode: .behindWindow))
    }

    @ViewBuilder
    private var contentPane: some View {
        Group {
            switch uiState.selectedSection {
            case .history:
                historyTab
            case .glossary:
                glossaryTab
            case .models:
                modelsTab
            }
        }
        .padding(.top, 28)
        .padding(.horizontal, 20)
        .padding(.bottom, 18)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var historyTab: some View {
        HSplitView {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("录制历史 (\(appState.historyItems.count))")
                        .font(.system(size: 16, weight: .semibold))
                    Spacer()
                    Button("刷新") { appState.refreshHistory() }
                        .font(.system(size: 13))
                        .adaptiveGlassButton()
                        .controlSize(.small)
                }

                ScrollView(showsIndicators: false) {
                    LazyVStack(spacing: 8) {
                        if appState.historyItems.isEmpty {
                            Text("暂无录制记录")
                                .font(.system(size: 13.5))
                                .foregroundColor(.secondary)
                                .padding(.top, 28)
                        }
                        ForEach(appState.historyItems) { item in
                            let selected = appState.selectedHistory?.id == item.id
                            VStack(alignment: .leading, spacing: 4) {
                                Text(item.title)
                                    .font(.system(size: 13.5, weight: .semibold))
                                    .lineLimit(1)
                                Text("\(item.createdAt) · \(item.formattedDuration) · \(item.segmentCount) 句")
                                    .font(.system(size: 12))
                                    .foregroundColor(.secondary)
                            }
                            .padding(11)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .liquidGlassCard(cornerRadius: 12, tint: selected ? .accentColor.opacity(0.22) : nil)
                            .contentShape(Rectangle())
                            .onTapGesture {
                                appState.fetchHistoryDetail(id: item.id)
                            }
                        }
                    }
                    .padding(.vertical, 2)
                }
            }
            .frame(minWidth: 240, maxWidth: 290)
            .padding(.trailing, 10)

            VStack(alignment: .leading, spacing: 12) {
                if let detail = appState.selectedHistory {
                    HStack(alignment: .top) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(detail.title)
                                .font(.system(size: 16, weight: .semibold))
                            Text("\(detail.createdAt) · 引擎: \(detail.engine) · \(detail.segments.count) 句")
                                .font(.system(size: 12.5))
                                .foregroundColor(.secondary)
                        }
                        Spacer()
                        HStack(spacing: 8) {
                            Button("复制全文") {
                                appState.copyHistoryDetail(detail)
                            }
                            .font(.system(size: 13, weight: .medium))
                            .adaptiveGlassButton()

                            Button("导出 Word") {
                                appState.exportHistoryDocx(id: detail.id)
                            }
                            .font(.system(size: 13, weight: .medium))
                            .adaptiveGlassButton(prominent: true)

                            Button(role: .destructive) {
                                appState.deleteHistory(id: detail.id)
                            } label: {
                                Image(systemName: "trash")
                                    .font(.system(size: 13, weight: .medium))
                            }
                            .adaptiveGlassButton()
                        }
                    }

                    ScrollView(showsIndicators: false) {
                        LazyVStack(alignment: .leading, spacing: 10) {
                            ForEach(detail.segments) { seg in
                                VStack(alignment: .leading, spacing: 4) {
                                    HStack(alignment: .top, spacing: 10) {
                                        Text("[\(seg.formattedTime)]")
                                            .font(.system(size: 12.5, design: .monospaced))
                                            .foregroundColor(.secondary)
                                        Text(seg.text)
                                            .font(.system(size: 14))
                                            .textSelection(.enabled)
                                    }
                                    if !seg.translation.isEmpty {
                                        Text(seg.translation)
                                            .font(.system(size: 13.5))
                                            .foregroundColor(.secondary)
                                            .padding(.leading, 62)
                                            .textSelection(.enabled)
                                    }
                                }
                            }
                        }
                        .padding(14)
                    }
                    .liquidGlassCard(cornerRadius: 16)
                } else {
                    VStack(spacing: 8) {
                        Spacer()
                        Image(systemName: "doc.plaintext")
                            .font(.system(size: 30))
                            .foregroundColor(.secondary.opacity(0.6))
                        Text("在左侧选择一条历史记录以查看全文或导出 Word")
                            .font(.system(size: 14))
                            .foregroundColor(.secondary)
                        Spacer()
                    }
                    .frame(maxWidth: .infinity)
                    .liquidGlassCard(cornerRadius: 16)
                }
            }
            .padding(.leading, 10)
        }
    }

    private var glossaryTab: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 4) {
                Text("术语词典")
                    .font(.system(size: 18, weight: .semibold))
                Text("增删立即同步后端，对新识别的专有名词纠错与翻译实时生效。")
                    .font(.system(size: 13))
                    .foregroundColor(.secondary)
            }

            HStack(spacing: 10) {
                TextField("原词 / 常认错词（如 verstappen）", text: $uiState.newSourceTerm)
                    .font(.system(size: 13.5))
                    .textFieldStyle(.plain)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(Color.primary.opacity(0.06))
                    )
                Image(systemName: "arrow.right")
                    .foregroundColor(.secondary)
                TextField("替换词（如 维斯塔潘）", text: $uiState.newTargetTerm)
                    .font(.system(size: 13.5))
                    .textFieldStyle(.plain)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(Color.primary.opacity(0.06))
                    )
                Button("添加") {
                    appState.addGlossaryEntry(source: uiState.newSourceTerm, target: uiState.newTargetTerm)
                    uiState.newSourceTerm = ""
                    uiState.newTargetTerm = ""
                }
                .font(.system(size: 13.5, weight: .medium))
                .adaptiveGlassButton(prominent: true)
                .disabled(uiState.newSourceTerm.trimmingCharacters(in: .whitespaces).isEmpty ||
                          uiState.newTargetTerm.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            .padding(14)
            .liquidGlassCard(cornerRadius: 14)

            let entries = appState.config.asr.replace.sorted { $0.key.lowercased() < $1.key.lowercased() }
            ScrollView(showsIndicators: false) {
                LazyVStack(spacing: 8) {
                    if entries.isEmpty {
                        Text("暂无术语条目，可在上方添加常用专有名词。")
                            .font(.system(size: 13.5))
                            .foregroundColor(.secondary)
                            .padding(.top, 36)
                    }
                    ForEach(entries, id: \.key) { key, value in
                        HStack(spacing: 12) {
                            Text(key)
                                .font(.system(size: 14, weight: .medium))
                                .frame(maxWidth: .infinity, alignment: .leading)
                            Image(systemName: "arrow.right")
                                .foregroundColor(.secondary)
                            Text(value)
                                .font(.system(size: 14))
                                .frame(maxWidth: .infinity, alignment: .leading)
                            Button(role: .destructive) {
                                appState.removeGlossaryEntry(source: key)
                            } label: {
                                Image(systemName: "trash")
                                    .font(.system(size: 13))
                            }
                            .adaptiveGlassButton()
                            .controlSize(.small)
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)
                        .liquidGlassCard(cornerRadius: 12)
                    }
                }
            }
        }
    }

    private var modelsTab: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text("模型与引擎")
                        .font(.system(size: 18, weight: .semibold))
                    Text("按需下载离线模型，已下载的精校引擎会自动显示在菜单栏中。")
                        .font(.system(size: 13))
                        .foregroundColor(.secondary)
                }
                Spacer()
                Button("刷新状态") {
                    appState.checkModels()
                }
                .font(.system(size: 13, weight: .medium))
                .adaptiveGlassButton()

                Button("一键下载推荐") {
                    appState.downloadModels(["streaming_paraformer", "mlx_whisper"])
                }
                .font(.system(size: 13, weight: .medium))
                .adaptiveGlassButton(prominent: true)
            }

            HStack(spacing: 10) {
                Text("HF 镜像地址")
                    .font(.system(size: 13.5, weight: .medium))
                TextField("留空使用默认，或填写 https://hf-mirror.com", text: $uiState.hfEndpointDraft)
                    .font(.system(size: 13.5))
                    .textFieldStyle(.plain)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(Color.primary.opacity(0.06))
                    )
                Button("保存") {
                    appState.updateHFEndpoint(uiState.hfEndpointDraft)
                }
                .font(.system(size: 13, weight: .medium))
                .adaptiveGlassButton()
            }
            .padding(12)
            .liquidGlassCard(cornerRadius: 14)

            ScrollView(showsIndicators: false) {
                LazyVStack(spacing: 10) {
                    ForEach(appState.modelsStatus) { model in
                        HStack(spacing: 14) {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(model.name)
                                    .font(.system(size: 14, weight: .semibold))
                                Text(model.repoId)
                                    .font(.system(size: 12.5, design: .monospaced))
                                    .foregroundColor(.secondary)
                            }

                            Spacer()

                            Text(model.formattedSize)
                                .font(.system(size: 13, design: .monospaced))
                                .foregroundColor(.secondary)
                                .frame(minWidth: 76, alignment: .trailing)

                            if model.downloading {
                                HStack(spacing: 6) {
                                    ProgressView()
                                        .controlSize(.small)
                                    Text(model.statusText)
                                        .font(.system(size: 12.5, weight: .medium))
                                        .foregroundColor(.secondary)
                                        .lineLimit(1)
                                }
                                .frame(width: 112, alignment: .trailing)
                            } else if model.ready {
                                Label("已就绪", systemImage: "checkmark.circle.fill")
                                    .foregroundColor(.green)
                                    .font(.system(size: 13, weight: .semibold))
                                    .frame(width: 112, alignment: .trailing)
                            } else {
                                Button("下载") {
                                    appState.downloadModels([model.key])
                                }
                                .font(.system(size: 13, weight: .medium))
                                .adaptiveGlassButton()
                                .controlSize(.regular)
                                .frame(width: 112, alignment: .trailing)
                            }
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 12)
                        .liquidGlassCard(cornerRadius: 14)
                    }
                }
                .padding(.vertical, 2)
            }
        }
    }
}
