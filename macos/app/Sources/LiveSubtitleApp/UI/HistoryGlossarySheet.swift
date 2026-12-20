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
        case .models: return "扩展与依赖"
        }
    }

    var icon: String {
        switch self {
        case .history: return "clock.arrow.circlepath"
        case .glossary: return "text.book.closed"
        case .models: return "puzzlepiece.extension"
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
            win.minSize = NSSize(width: 820, height: 480)
            win.isReleasedWhenClosed = false
            win.center()
            self.window = win
        }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }
}

enum HistoryDeleteConfirm: Identifiable {
    case single(id: String, title: String)
    case batch(ids: [String])
    case all(count: Int)

    var id: String {
        switch self {
        case .single(let id, _): return "single:\(id)"
        case .batch(let ids): return "batch:\(ids.count)"
        case .all(let count): return "all:\(count)"
        }
    }

    var alertTitle: String {
        switch self {
        case .single: return "删除这条录制历史？"
        case .batch(let ids): return "删除所选的 \(ids.count) 条录制历史？"
        case .all(let count): return "删除全部 \(count) 条录制历史？"
        }
    }

    var alertMessage: String {
        switch self {
        case .single(_, let title):
            return "「\(title)」将被永久删除，此操作无法撤销。"
        case .batch(let ids):
            return "选中的 \(ids.count) 条录制历史将被永久删除，此操作无法撤销。"
        case .all:
            return "所有录制历史将被永久删除，此操作无法撤销。"
        }
    }

    var confirmButtonTitle: String {
        switch self {
        case .single: return "删除"
        case .batch(let ids): return "删除 \(ids.count) 条"
        case .all: return "全部删除"
        }
    }
}

final class HistorySheetUIState: ObservableObject {
    @Published var deletionTarget: ModelStatusItem?
    @Published var historyDeleteConfirm: HistoryDeleteConfirm?
    @Published var isMultiSelecting: Bool = false
    @Published var selectedHistoryIDs: Set<String> = []
    @Published var selectedSection: ManagerSection = .models
    @Published var newSourceTerm: String = ""
    @Published var newTargetTerm: String = ""

    func enterMultiSelect() {
        isMultiSelecting = true
        selectedHistoryIDs.removeAll()
    }

    func exitMultiSelect() {
        isMultiSelecting = false
        selectedHistoryIDs.removeAll()
    }

    func toggleHistorySelection(_ id: String) {
        if selectedHistoryIDs.contains(id) {
            selectedHistoryIDs.remove(id)
        } else {
            selectedHistoryIDs.insert(id)
        }
    }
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
        .frame(minWidth: 820, minHeight: 480)
        .onChange(of: uiState.selectedSection) { _, newValue in
            if newValue != .history && uiState.isMultiSelecting {
                uiState.exitMultiSelect()
            }
        }
        .onChange(of: appState.historyItems) { _, items in
            let validIDs = Set(items.map(\.id))
            uiState.selectedHistoryIDs = uiState.selectedHistoryIDs.intersection(validIDs)
            if items.isEmpty && uiState.isMultiSelecting {
                uiState.exitMultiSelect()
            }
        }
        .onAppear {
            appState.refreshHistory()
            appState.checkModels()
            appState.checkPythonEnvironment()
        }
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                Image(systemName: "captions.bubble.fill")
                    .font(.system(size: 18))
                    .foregroundColor(.accentColor)
                    .frame(width: 20, height: 20)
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
                    .padding(.leading, -2)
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
                    .padding(.leading, -2)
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

    private func formatDisplayDate(_ iso: String) -> String {
        let cleaned = iso.replacingOccurrences(of: "T", with: " ")
        return cleaned.count >= 16 ? String(cleaned.prefix(16)) : cleaned
    }

    private func displayEngineName(_ raw: String) -> String {
        ASREngine(rawValue: raw)?.shortLabel ?? raw
    }

    private var historyTab: some View {
        HStack(alignment: .top, spacing: 16) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 6) {
                    Text(uiState.isMultiSelecting
                         ? "已选 \(uiState.selectedHistoryIDs.count) 项"
                         : "录制历史 (\(appState.historyItems.count))")
                        .font(.system(size: 16, weight: .semibold))
                        .lineLimit(1)
                        .truncationMode(.tail)
                    Spacer(minLength: 4)
                    if uiState.isMultiSelecting {
                        Button("取消") {
                            uiState.exitMultiSelect()
                        }
                        .font(.system(size: 13, weight: .medium))
                        .adaptiveGlassButton(compact: true)
                        .fixedSize()

                        Button(role: .destructive) {
                            let ids = appState.historyItems.map(\.id).filter { uiState.selectedHistoryIDs.contains($0) }
                            guard !ids.isEmpty else { return }
                            uiState.historyDeleteConfirm = .batch(ids: ids)
                        } label: {
                            Image(systemName: "trash")
                                .font(.system(size: 13, weight: .medium))
                        }
                        .adaptiveGlassButton(
                            prominent: !uiState.selectedHistoryIDs.isEmpty,
                            tint: uiState.selectedHistoryIDs.isEmpty ? nil : .red,
                            compact: true
                        )
                        .disabled(uiState.selectedHistoryIDs.isEmpty)
                        .fixedSize()
                        .help("删除所选记录")
                    } else {
                        Button("刷新") { appState.refreshHistory() }
                            .font(.system(size: 13, weight: .medium))
                            .adaptiveGlassButton(compact: true)
                            .fixedSize()

                        Menu {
                            Button {
                                uiState.enterMultiSelect()
                            } label: {
                                Label("多选", systemImage: "checkmark.circle")
                            }
                            .disabled(appState.historyItems.isEmpty)

                            Divider()

                            Button(role: .destructive) {
                                uiState.historyDeleteConfirm = .all(count: appState.historyItems.count)
                            } label: {
                                Label("全部删除", systemImage: "trash")
                            }
                            .disabled(appState.historyItems.isEmpty)
                        } label: {
                            Image(systemName: "ellipsis")
                                .font(.system(size: 13, weight: .medium))
                                .foregroundColor(.primary)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 5)
                                .frame(minHeight: 26)
                                .contentShape(Capsule())
                                .liquidGlassCapsule(interactive: true)
                        }
                        .menuStyle(.borderlessButton)
                        .menuIndicator(.hidden)
                        .fixedSize()
                        .help("更多操作")
                    }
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
                            let isChecked = uiState.selectedHistoryIDs.contains(item.id)
                            let selected = uiState.isMultiSelecting
                                ? isChecked
                                : (appState.selectedHistory?.id == item.id)
                            HStack(spacing: 10) {
                                if uiState.isMultiSelecting {
                                    Image(systemName: isChecked ? "checkmark.circle.fill" : "circle")
                                        .font(.system(size: 16, weight: .medium))
                                        .foregroundColor(isChecked ? .accentColor : .secondary)
                                        .fixedSize()
                                }
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(item.title)
                                        .font(.system(size: 13.5, weight: .semibold))
                                        .lineLimit(1)
                                    Text("\(formatDisplayDate(item.createdAt)) · \(item.formattedDuration) · \(item.segmentCount) 句")
                                        .font(.system(size: 12))
                                        .foregroundColor(.secondary)
                                        .lineLimit(1)
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                            }
                            .padding(11)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .liquidGlassCard(cornerRadius: 12, tint: selected ? .accentColor.opacity(0.22) : nil)
                            .contentShape(Rectangle())
                            .onTapGesture {
                                if uiState.isMultiSelecting {
                                    uiState.toggleHistorySelection(item.id)
                                } else {
                                    appState.fetchHistoryDetail(id: item.id)
                                }
                            }
                        }
                    }
                    .padding(3)
                }
            }
            .frame(width: 264)

            VStack(alignment: .leading, spacing: 12) {
                if let detail = appState.selectedHistory {
                    HStack(alignment: .top, spacing: 10) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(detail.title)
                                .font(.system(size: 16, weight: .semibold))
                                .lineLimit(2)
                                .truncationMode(.tail)
                            Text("\(formatDisplayDate(detail.createdAt)) · \(displayEngineName(detail.engine)) · \(detail.segments.count) 句")
                                .font(.system(size: 12.5))
                                .foregroundColor(.secondary)
                                .lineLimit(1)
                                .truncationMode(.tail)
                        }
                        .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)

                        HStack(spacing: 8) {
                            Button("复制全文") {
                                appState.copyHistoryDetail(detail)
                            }
                            .font(.system(size: 13, weight: .medium))
                            .adaptiveGlassButton(compact: true)
                            .fixedSize()

                            Button("导出 Word") {
                                appState.exportHistoryDocx(id: detail.id)
                            }
                            .font(.system(size: 13, weight: .medium))
                            .adaptiveGlassButton(prominent: true, compact: true)
                            .fixedSize()

                            Button(role: .destructive) {
                                uiState.historyDeleteConfirm = .single(id: detail.id, title: detail.title)
                            } label: {
                                Image(systemName: "trash")
                                    .font(.system(size: 13, weight: .medium))
                            }
                            .adaptiveGlassButton(compact: true)
                            .fixedSize()
                        }
                        .fixedSize()
                        .layoutPriority(1)
                    }

                    ScrollView(showsIndicators: false) {
                        LazyVStack(alignment: .leading, spacing: 14) {
                            ForEach(detail.segments) { seg in
                                VStack(alignment: .leading, spacing: 5) {
                                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                                        Text(seg.formattedTime)
                                            .font(.system(size: 12, weight: .medium, design: .monospaced))
                                            .foregroundColor(.secondary)
                                            .padding(.horizontal, 6)
                                            .padding(.vertical, 2)
                                            .background(
                                                Capsule().fill(Color.primary.opacity(0.06))
                                            )
                                            .fixedSize()
                                        Text(seg.text)
                                            .font(.system(size: 14))
                                            .lineSpacing(4)
                                            .fixedSize(horizontal: false, vertical: true)
                                            .frame(maxWidth: .infinity, alignment: .leading)
                                            .textSelection(.enabled)
                                    }
                                    if !seg.translation.isEmpty {
                                        Text(seg.translation)
                                            .font(.system(size: 13.5))
                                            .foregroundColor(.secondary)
                                            .lineSpacing(4)
                                            .fixedSize(horizontal: false, vertical: true)
                                            .frame(maxWidth: .infinity, alignment: .leading)
                                            .padding(.leading, 56)
                                            .textSelection(.enabled)
                                    }
                                }
                                if seg.id != detail.segments.last?.id {
                                    Divider().opacity(0.25)
                                }
                            }
                        }
                        .padding(16)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .liquidGlassCard(cornerRadius: 16)
                    .padding(2)
                } else {
                    VStack(spacing: 10) {
                        Spacer()
                        Image(systemName: "doc.plaintext")
                            .font(.system(size: 32, weight: .light))
                            .foregroundColor(.secondary.opacity(0.55))
                        Text("选择一条录制历史")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundColor(.primary.opacity(0.85))
                        Text("点击左侧列表查看双语全文、复制或导出 Word")
                            .font(.system(size: 13))
                            .foregroundColor(.secondary)
                            .multilineTextAlignment(.center)
                            .lineSpacing(3)
                            .padding(.horizontal, 28)
                        Spacer()
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .liquidGlassCard(cornerRadius: 16)
                    .padding(2)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .alert(
            uiState.historyDeleteConfirm?.alertTitle ?? "确认删除？",
            isPresented: Binding(
                get: { uiState.historyDeleteConfirm != nil },
                set: { if !$0 { uiState.historyDeleteConfirm = nil } }
            ),
            presenting: uiState.historyDeleteConfirm
        ) { confirm in
            Button("取消", role: .cancel) {}
            Button(confirm.confirmButtonTitle, role: .destructive) {
                switch confirm {
                case .single(let id, _):
                    appState.deleteHistory(id: id)
                case .batch(let ids):
                    appState.deleteHistories(ids: ids)
                    uiState.exitMultiSelect()
                case .all:
                    appState.deleteAllHistory()
                    uiState.exitMultiSelect()
                }
            }
        } message: { confirm in
            Text(confirm.alertMessage)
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

    private func modelRow(_ model: ModelStatusItem) -> some View {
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
                HStack(spacing: 10) {
                    Label("已就绪", systemImage: "checkmark.circle.fill")
                        .foregroundColor(.green)
                        .font(.system(size: 13, weight: .semibold))
                    Button(role: .destructive) {
                        uiState.deletionTarget = model
                    } label: {
                        Image(systemName: "trash")
                            .frame(width: 24, height: 24)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.borderless)
                    .accessibilityLabel("删除" + model.name)
                    .disabled(appState.modelDeletionBlock != nil)
                    .help(appState.modelDeletionBlock ?? "将模型移到废纸篓")
                }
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

    private var modelsTab: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text("扩展与依赖")
                        .font(.system(size: 18, weight: .semibold))
                    Text(AppState.supportsAppleSpeech
                         ? "macOS听写API 与离线翻译开箱即用；使用 Whisper MLX、历史存储与 Word 导出需安装下方依赖。"
                         : "当前为 macOS 15 系统，使用 Whisper MLX 语音识别、历史存储与 Word 导出需安装下方依赖。")
                        .font(.system(size: 13))
                        .foregroundColor(.secondary)
                }
                Spacer()
                Button("刷新状态") {
                    appState.checkPythonEnvironment()
                    appState.checkModels()
                }
                .font(.system(size: 13, weight: .medium))
                .adaptiveGlassButton()
                .fixedSize()
            }

            VStack(alignment: .leading, spacing: 8) {
                Text("运行依赖")
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundColor(.secondary)

                HStack(spacing: 14) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Python 3.12 + MLX 后端环境")
                            .font(.system(size: 14, weight: .semibold))
                        Text(appState.pythonEnvStatus)
                            .font(.system(size: 12.5, design: .monospaced))
                            .foregroundColor(.secondary)
                            .lineLimit(2)
                    }

                    Spacer()

                    if appState.pythonInstalling {
                        HStack(spacing: 6) {
                            ProgressView()
                                .controlSize(.small)
                            Text("安装中…")
                                .font(.system(size: 12.5, weight: .medium))
                                .foregroundColor(.secondary)
                        }
                        .frame(minWidth: 112, alignment: .trailing)
                    } else if appState.pythonEnvReady {
                        HStack(spacing: 8) {
                            Label("已就绪", systemImage: "checkmark.circle.fill")
                                .foregroundColor(.green)
                                .font(.system(size: 13, weight: .semibold))
                            Button("重装") {
                                appState.installPythonEnvironment()
                            }
                            .font(.system(size: 12.5, weight: .medium))
                            .adaptiveGlassButton(compact: true)
                        }
                    } else {
                        Button("一键安装 Python 环境") {
                            appState.installPythonEnvironment()
                        }
                        .font(.system(size: 13, weight: .medium))
                        .adaptiveGlassButton(prominent: true)
                    }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 12)
                .liquidGlassCard(cornerRadius: 14)
            }

            VStack(alignment: .leading, spacing: 8) {
                Text("离线识别扩展")
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundColor(.secondary)

                ScrollView(showsIndicators: false) {
                    LazyVStack(spacing: 10) {
                        ForEach(appState.modelsStatus) { model in
                            modelRow(model)
                        }
                    }
                    .padding(.vertical, 2)
                }
            }
        }
        .alert("将模型移到废纸篓？", isPresented: Binding(
            get: { uiState.deletionTarget != nil },
            set: { if !$0 { uiState.deletionTarget = nil } }
        ), presenting: uiState.deletionTarget) { model in
            Button("取消", role: .cancel) {}
            Button("移到废纸篓", role: .destructive) { appState.trashModel(model) }
        } message: { model in
            Text("\(model.name)（\(model.formattedSize)）将从本机移除。历史字幕、配置和其他模型会保留。")
        }
        .alert("未能删除模型", isPresented: Binding(
            get: { appState.modelDeletionError != nil },
            set: { if !$0 { appState.modelDeletionError = nil } }
        )) {
            Button("好", role: .cancel) {}
        } message: {
            Text(appState.modelDeletionError ?? "")
        }
    }
}
