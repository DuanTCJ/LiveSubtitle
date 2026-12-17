import Foundation
import AppKit
import SwiftUI

enum ASREngine: String, CaseIterable, Identifiable {
    case mlxWhisper = "mlx-whisper"
    case parakeetEn = "parakeet-en"
    case sensevoiceCPU = "sensevoice-cpu"

    var id: String { rawValue }

    var label: String {
        switch self {
        case .mlxWhisper: return "多语种 MLX (Whisper Turbo)"
        case .parakeetEn: return "纯英语极速 (Parakeet MLX)"
        case .sensevoiceCPU: return "CPU 省电 (SenseVoice)"
        }
    }

    var shortLabel: String {
        switch self {
        case .mlxWhisper: return "多语种 MLX"
        case .parakeetEn: return "英语极速"
        case .sensevoiceCPU: return "CPU 省电"
        }
    }

    var modelKey: String {
        switch self {
        case .mlxWhisper: return "mlx_whisper"
        case .parakeetEn: return "parakeet_en"
        case .sensevoiceCPU: return "sensevoice_cpu"
        }
    }
}

enum OverlayMode: String, CaseIterable, Identifiable {
    case caption = "caption"
    case long = "long"

    var id: String { rawValue }

    var label: String {
        switch self {
        case .caption: return "短字幕条"
        case .long: return "长文面板"
        }
    }
}

struct SubtitleSegment: Identifiable, Equatable {
    let idx: Int
    var t: Double
    var text: String
    var translation: String
    var isRefined: Bool

    var id: Int { idx }

    var formattedTime: String {
        let sec = max(0, Int(t.rounded()))
        return String(format: "%02d:%02d", sec / 60, sec % 60)
    }
}

struct HistorySummary: Identifiable, Equatable {
    let id: String
    let createdAt: String
    let title: String
    let duration: Double
    let engine: String
    let segmentCount: Int
    let charCount: Int
    let docxPath: String

    var formattedDuration: String {
        let sec = max(0, Int(duration.rounded()))
        return String(format: "%02d:%02d", sec / 60, sec % 60)
    }
}

struct HistoryDetail: Equatable {
    let id: String
    let createdAt: String
    let title: String
    let duration: Double
    let engine: String
    let docxPath: String
    let segments: [SubtitleSegment]
}

struct ModelStatusItem: Identifiable, Equatable {
    let key: String
    let name: String
    let repoId: String
    let role: String
    var ready: Bool
    var downloading: Bool
    var sizeBytes: Int64
    var approxSizeMB: Int
    var progress: Double
    var statusText: String

    var id: String { key }

    var formattedSize: String {
        if sizeBytes > 0 {
            let mb = Double(sizeBytes) / (1024.0 * 1024.0)
            return mb >= 1024 ? String(format: "%.2f GB", mb / 1024.0) : String(format: "%.0f MB", mb)
        }
        return "约 \(approxSizeMB) MB"
    }
}

struct AppConfig: Codable {
    struct Hotkeys: Codable {
        var start_stop: String = "cmd+opt+shift+s"
        var mode: String = "cmd+opt+shift+l"
        var translate: String = "cmd+opt+shift+t"
        var window: String = "cmd+opt+shift+o"
        var hide: String = "cmd+opt+shift+q"
        var passthru: String = "cmd+opt+shift+m"
    }

    struct CaptionAppearance: Codable {
        var width_pct: Double = 0.42
        var height: Double = 96
        var font: Double = 17
        var alpha: Double = 0.72
        var bottom_margin: Double = 64
    }

    struct LongAppearance: Codable {
        var width: Double = 460
        var height_pct: Double = 0.62
        var font: Double = 14
        var alpha: Double = 0.65
        var right_margin: Double = 28
    }

    struct Appearance: Codable {
        var mode: String = "caption"
        var passthru: Bool = true
        var caption: CaptionAppearance = CaptionAppearance()
        var long: LongAppearance = LongAppearance()
    }

    struct ASR: Codable {
        var refine: Bool = true
        var engine: String = "mlx-whisper"
        var mlx_whisper_repo: String = "mlx-community/whisper-large-v3-turbo-8bit"
        var parakeet_repo: String = "mlx-community/parakeet-tdt-0.6b-v2"
        var sensevoice_lang: String = "auto"
        var speech_th: Double = 0.008
        var silence: Double = 0.65
        var max_seg: Double = 8.0
        var replace: [String: String] = [:]
    }

    struct Translate: Codable {
        var enabled: Bool = false
        var target: String = "zh"
        var model_repo: String = "mlx-community/Qwen2.5-0.5B-Instruct-4bit"
        var max_chars: Int = 400
        var glossary: [String: String] = [:]
    }

    struct Network: Codable {
        var hf_endpoint: String = ""
    }

    struct Logging: Codable {
        var enabled: Bool = true
    }

    struct Export: Codable {
        var backend: String = "local"
    }

    var hotkeys: Hotkeys = Hotkeys()
    var appearance: Appearance = Appearance()
    var asr: ASR = ASR()
    var translate: Translate = Translate()
    var network: Network = Network()
    var logging: Logging = Logging()
    var export: Export = Export()
}

@MainActor
final class AppState: ObservableObject {
    @Published var config: AppConfig
    @Published var isRecording: Bool = false
    @Published var backendConnected: Bool = false
    @Published var refineReady: Bool = false
    @Published var overlayVisible: Bool = false
    @Published var audioLevel: Float = 0.0

    @Published var activePartial: SubtitleSegment?
    @Published var segments: [SubtitleSegment] = []

    @Published var historyItems: [HistorySummary] = []
    @Published var selectedHistory: HistoryDetail?
    @Published var modelsStatus: [ModelStatusItem] = []

    @Published var statusBanner: String?
    @Published var hotkeyWarning: String?
    @Published var lastExportedPath: String?
    @Published var currentLogPath: String?

    let dataDir: URL
    var logsDir: URL { dataDir.appendingPathComponent("logs", isDirectory: true) }
    private let configURL: URL
    private let backend = BackendClient()
    private var audioTap: AnyObject?
    private let hotkeyManager = GlobalHotkeyManager()
    private var panelController: SubtitlePanelController?
    private var managerWindowController: HistoryWindowController?
    private var reviewPopoverWindow: NSWindow?

    init() {
        if let envDir = ProcessInfo.processInfo.environment["LIVESUBTITLE_DATA_DIR"], !envDir.isEmpty {
            self.dataDir = URL(fileURLWithPath: envDir)
        } else {
            let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
            self.dataDir = appSupport.appendingPathComponent("LiveSubtitle", isDirectory: true)
        }
        try? FileManager.default.createDirectory(at: dataDir, withIntermediateDirectories: true)
        self.configURL = dataDir.appendingPathComponent("config.json")
        self.config = Self.loadConfig(from: configURL)

        setupBackend()
        setupHotkeys()
        panelController = SubtitlePanelController(appState: self)
        backend.start(dataDir: dataDir)
    }

    var engine: ASREngine {
        get { ASREngine(rawValue: config.asr.engine) ?? .mlxWhisper }
        set {
            config.asr.engine = newValue.rawValue
            saveAndSyncConfig()
        }
    }

    var availableEngines: [ASREngine] {
        ASREngine.allCases.filter { eng in
            modelsStatus.first(where: { $0.key == eng.modelKey })?.ready == true
        }
    }

    var isTranslateModelReady: Bool {
        modelsStatus.first(where: { $0.key == "translate_mlx" })?.ready == true
    }

    var overlayMode: OverlayMode {
        get { OverlayMode(rawValue: config.appearance.mode) ?? .caption }
        set {
            config.appearance.mode = newValue.rawValue
            saveConfig()
            panelController?.updateLayout()
        }
    }

    var passthru: Bool {
        get { config.appearance.passthru }
        set {
            config.appearance.passthru = newValue
            saveConfig()
            panelController?.updatePassthru(newValue)
        }
    }

    var translateEnabled: Bool {
        get { config.translate.enabled }
        set {
            config.translate.enabled = newValue
            saveAndSyncConfig()
        }
    }

    var loggingEnabled: Bool {
        get { config.logging.enabled }
        set {
            config.logging.enabled = newValue
            saveAndSyncConfig()
        }
    }

    var errorLogURL: URL { logsDir.appendingPathComponent("backend_error.log") }

    func openLogsFolder() {
        try? FileManager.default.createDirectory(at: logsDir, withIntermediateDirectories: true)
        if let path = currentLogPath, FileManager.default.fileExists(atPath: path) {
            NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
        } else {
            NSWorkspace.shared.open(logsDir)
        }
    }

    func openErrorLog() {
        try? FileManager.default.createDirectory(at: logsDir, withIntermediateDirectories: true)
        if !FileManager.default.fileExists(atPath: errorLogURL.path) {
            FileManager.default.createFile(atPath: errorLogURL.path, contents: nil)
        }
        NSWorkspace.shared.open(errorLogURL)
    }

    var captionFontSize: Double {
        get { config.appearance.caption.font }
        set {
            config.appearance.caption.font = newValue
            saveConfig()
        }
    }

    var captionAlpha: Double {
        get { config.appearance.caption.alpha }
        set {
            config.appearance.caption.alpha = newValue
            saveConfig()
        }
    }

    var latestDisplaySegment: SubtitleSegment? {
        if let partial = activePartial, !partial.text.isEmpty {
            return partial
        }
        return segments.last
    }

    func toggleRecording() {
        if isRecording {
            stopRecording()
        } else {
            startRecording()
        }
    }

    func startRecording() {
        guard backendConnected else {
            statusBanner = "后端未连接，正在尝试重新启动..."
            backend.start(dataDir: dataDir)
            return
        }
        guard #available(macOS 14.2, *) else {
            statusBanner = "需要 macOS 14.2 及以上版本以使用系统音频捕获。"
            return
        }

        statusBanner = nil
        segments.removeAll()
        activePartial = nil

        let tap = (audioTap as? SystemAudioTap) ?? SystemAudioTap()
        self.audioTap = tap

        do {
            try tap.start { [weak self] pcmData, rms in
                guard let self else { return }
                self.backend.sendPCM(pcmData)
                DispatchQueue.main.async {
                    self.audioLevel = rms
                }
            }
        } catch {
            statusBanner = error.localizedDescription
            return
        }

        isRecording = true
        overlayVisible = true
        panelController?.show()
        backend.sendJSON([
            "cmd": "start",
            "engine": config.asr.engine,
            "translate": config.translate.enabled
        ])
    }

    func stopRecording(hideOverlay: Bool = false) {
        if #available(macOS 14.2, *), let tap = audioTap as? SystemAudioTap {
            tap.stop()
        }
        isRecording = false
        audioLevel = 0
        backend.sendJSON(["cmd": "stop"])
        if hideOverlay {
            overlayVisible = false
            panelController?.hide()
        }
    }

    func showOverlayPreview() {
        overlayVisible = true
        panelController?.show()
    }

    func hideOverlay() {
        overlayVisible = false
        panelController?.hide()
    }

    func openManagerWindow() {
        if managerWindowController == nil {
            managerWindowController = HistoryWindowController(appState: self)
        }
        refreshHistory()
        checkModels()
        managerWindowController?.show()
    }

    func openReviewWindows() {
        openManagerWindow()
        showOverlayPreview()
        if reviewPopoverWindow == nil {
            let hosting = NSHostingView(rootView: MenuBarPopoverView(appState: self))
            let win = NSWindow(
                contentRect: NSRect(x: 80, y: 200, width: 368, height: 520),
                styleMask: [.titled, .closable, .fullSizeContentView],
                backing: .buffered,
                defer: false
            )
            win.title = "LiveSubtitle Popover Preview"
            win.titleVisibility = .hidden
            win.titlebarAppearsTransparent = true
            win.isOpaque = false
            win.backgroundColor = .clear
            win.contentView = hosting
            win.isReleasedWhenClosed = false
            self.reviewPopoverWindow = win
        }
        reviewPopoverWindow?.orderFront(nil)
    }

    func refreshHistory() {
        backend.sendJSON(["cmd": "list_history"])
    }

    func fetchHistoryDetail(id: String) {
        backend.sendJSON(["cmd": "get_history", "id": id])
    }

    func deleteHistory(id: String) {
        if selectedHistory?.id == id {
            selectedHistory = nil
        }
        backend.sendJSON(["cmd": "delete_history", "id": id])
    }

    func exportHistoryDocx(id: String) {
        backend.sendJSON(["cmd": "export_docx", "id": id])
    }

    func checkModels() {
        backend.sendJSON(["cmd": "check_models"])
    }

    func downloadModels(_ keys: [String]) {
        for idx in modelsStatus.indices where keys.contains(modelsStatus[idx].key) {
            modelsStatus[idx].downloading = true
            modelsStatus[idx].statusText = "准备下载..."
        }
        backend.sendJSON(["cmd": "download_models", "targets": keys])
    }

    func addGlossaryEntry(source: String, target: String) {
        let s = source.trimmingCharacters(in: .whitespacesAndNewlines)
        let t = target.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !s.isEmpty, !t.isEmpty else { return }
        config.asr.replace[s] = t
        saveAndSyncConfig()
    }

    func removeGlossaryEntry(source: String) {
        config.asr.replace.removeValue(forKey: source)
        saveAndSyncConfig()
    }

    func updateHFEndpoint(_ endpoint: String) {
        config.network.hf_endpoint = endpoint.trimmingCharacters(in: .whitespacesAndNewlines)
        saveAndSyncConfig()
    }

    func copyCurrentTranscript() {
        let lines = segments.map { seg -> String in
            if seg.translation.isEmpty {
                return "[\(seg.formattedTime)] \(seg.text)"
            }
            return "[\(seg.formattedTime)] \(seg.text)\n\(seg.translation)"
        }
        let text = lines.joined(separator: "\n")
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    func copyHistoryDetail(_ detail: HistoryDetail) {
        let lines = detail.segments.map { seg -> String in
            if seg.translation.isEmpty {
                return "[\(seg.formattedTime)] \(seg.text)"
            }
            return "[\(seg.formattedTime)] \(seg.text)\n\(seg.translation)"
        }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(lines.joined(separator: "\n"), forType: .string)
    }

    func shutdown() {
        if #available(macOS 14.2, *), let tap = audioTap as? SystemAudioTap {
            tap.stop()
        }
        hotkeyManager.unregisterAll()
        backend.stop()
    }

    func saveConfig() {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let data = try? encoder.encode(config) {
            try? data.write(to: configURL)
        }
    }

    func saveAndSyncConfig() {
        saveConfig()
        guard let data = try? JSONEncoder().encode(config),
              let dict = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return
        }
        backend.sendJSON(["cmd": "update_config", "config": dict])
    }

    private func setupHotkeys() {
        hotkeyManager.onAction = { [weak self] action in
            guard let self else { return }
            switch action {
            case .startStop:
                self.toggleRecording()
            case .toggleMode:
                self.overlayMode = (self.overlayMode == .caption) ? .long : .caption
            case .toggleTranslate:
                self.translateEnabled.toggle()
            case .togglePassthru:
                self.passthru.toggle()
            case .hideOverlay:
                self.stopRecording(hideOverlay: true)
            case .openManager:
                self.openManagerWindow()
            }
        }

        let conflicts = hotkeyManager.register(hotkeys: [
            .startStop: config.hotkeys.start_stop,
            .toggleMode: config.hotkeys.mode,
            .toggleTranslate: config.hotkeys.translate,
            .togglePassthru: config.hotkeys.passthru,
            .hideOverlay: config.hotkeys.hide,
            .openManager: config.hotkeys.window,
        ])
        if !conflicts.isEmpty {
            hotkeyWarning = "部分全局热键冲突: " + conflicts.joined(separator: ", ")
        }
    }

    private func setupBackend() {
        backend.onConnectionChanged = { [weak self] connected, errorMsg in
            guard let self else { return }
            self.backendConnected = connected
            if let errorMsg {
                self.statusBanner = errorMsg
            } else if connected {
                self.statusBanner = nil
                self.saveAndSyncConfig()
                self.checkModels()
                self.refreshHistory()
            }
        }

        backend.onJSONEvent = { [weak self] payload in
            self?.handleBackendEvent(payload)
        }
    }

    private func handleBackendEvent(_ payload: [String: Any]) {
        guard let type = payload["type"] as? String else { return }

        switch type {
        case "state":
            if let rec = payload["recording"] as? Bool {
                isRecording = rec
            }
            if let ready = payload["refine_ready"] as? Bool {
                refineReady = ready
            }
            if let eng = payload["engine"] as? String, !eng.isEmpty {
                config.asr.engine = eng
            }

        case "partial":
            let idx = payload["idx"] as? Int ?? 0
            let t = payload["t"] as? Double ?? 0
            let text = payload["text"] as? String ?? ""
            activePartial = SubtitleSegment(idx: idx, t: t, text: text, translation: "", isRefined: false)

        case "final":
            let idx = payload["idx"] as? Int ?? 0
            let t = payload["t"] as? Double ?? 0
            let text = payload["text"] as? String ?? ""
            activePartial = nil
            upsertSegment(idx: idx, t: t, text: text, isRefined: false)

        case "refined":
            let idx = payload["idx"] as? Int ?? 0
            let text = payload["text"] as? String ?? ""
            if activePartial?.idx == idx {
                activePartial = nil
            }
            upsertSegment(idx: idx, t: nil, text: text, isRefined: true)

        case "translated":
            let idx = payload["idx"] as? Int ?? 0
            let translation = payload["translation"] as? String ?? ""
            if let i = segments.firstIndex(where: { $0.idx == idx }) {
                segments[i].translation = translation
            }

        case "models_status":
            if let rawItems = payload["items"] as? [[String: Any]] {
                modelsStatus = rawItems.map { item in
                    let ready = item["ready"] as? Bool ?? false
                    let downloading = item["downloading"] as? Bool ?? false
                    return ModelStatusItem(
                        key: item["key"] as? String ?? "",
                        name: item["name"] as? String ?? "",
                        repoId: item["repo_id"] as? String ?? "",
                        role: item["role"] as? String ?? "",
                        ready: ready,
                        downloading: downloading,
                        sizeBytes: (item["size_bytes"] as? NSNumber)?.int64Value ?? 0,
                        approxSizeMB: item["approx_size_mb"] as? Int ?? 0,
                        progress: ready ? 100.0 : 0.0,
                        statusText: ready ? "已就绪" : (downloading ? "下载中..." : "未下载")
                    )
                }
                // Auto-select an installed engine if the configured one is not present
                let readyEngines = availableEngines
                if !readyEngines.isEmpty && !readyEngines.contains(engine) {
                    engine = readyEngines[0]
                }
                if !isTranslateModelReady && translateEnabled {
                    translateEnabled = false
                }
            }

        case "model_progress":
            let key = payload["name"] as? String ?? ""
            let pct = payload["percent"] as? Double ?? 0
            let status = payload["status"] as? String ?? ""
            let msg = payload["message"] as? String ?? ""
            if let i = modelsStatus.firstIndex(where: { $0.key == key }) {
                modelsStatus[i].progress = pct
                modelsStatus[i].downloading = (status == "downloading")
                if status == "ready" {
                    modelsStatus[i].ready = true
                    modelsStatus[i].statusText = "已就绪"
                } else if status == "error" {
                    modelsStatus[i].statusText = "失败: \(msg)"
                } else {
                    modelsStatus[i].statusText = msg.isEmpty ? String(format: "%.0f%%", pct) : msg
                }
            }

        case "history_list":
            if let rawItems = payload["items"] as? [[String: Any]] {
                historyItems = rawItems.map { item in
                    HistorySummary(
                        id: item["id"] as? String ?? "",
                        createdAt: item["created_at"] as? String ?? "",
                        title: item["title"] as? String ?? "",
                        duration: item["duration"] as? Double ?? 0,
                        engine: item["engine"] as? String ?? "",
                        segmentCount: item["segment_count"] as? Int ?? 0,
                        charCount: item["char_count"] as? Int ?? 0,
                        docxPath: item["docx_path"] as? String ?? ""
                    )
                }
            }

        case "history_detail":
            if let item = payload["item"] as? [String: Any] {
                let rawSegs = item["segments"] as? [[String: Any]] ?? []
                let segs = rawSegs.enumerated().map { offset, s in
                    SubtitleSegment(
                        idx: s["idx"] as? Int ?? (offset + 1),
                        t: s["t"] as? Double ?? 0,
                        text: s["text"] as? String ?? "",
                        translation: s["translation"] as? String ?? "",
                        isRefined: true
                    )
                }
                selectedHistory = HistoryDetail(
                    id: item["id"] as? String ?? "",
                    createdAt: item["created_at"] as? String ?? "",
                    title: item["title"] as? String ?? "",
                    duration: item["duration"] as? Double ?? 0,
                    engine: item["engine"] as? String ?? "",
                    docxPath: item["docx_path"] as? String ?? "",
                    segments: segs
                )
            }

        case "log_file":
            if let path = payload["path"] as? String {
                currentLogPath = path
            }

        case "exported":
            if let path = payload["path"] as? String {
                lastExportedPath = path
                let url = URL(fileURLWithPath: path)
                NSWorkspace.shared.activateFileViewerSelecting([url])
                refreshHistory()
            }

        case "error":
            if let msg = payload["message"] as? String {
                statusBanner = msg
            }

        default:
            break
        }
    }

    private func upsertSegment(idx: Int, t: Double?, text: String, isRefined: Bool) {
        if let i = segments.firstIndex(where: { $0.idx == idx }) {
            segments[i].text = text
            if let t { segments[i].t = t }
            if isRefined { segments[i].isRefined = true }
        } else {
            segments.append(
                SubtitleSegment(
                    idx: idx,
                    t: t ?? 0,
                    text: text,
                    translation: "",
                    isRefined: isRefined
                )
            )
            if segments.count > 500 {
                segments.removeFirst(segments.count - 500)
            }
        }
    }

    private static func loadConfig(from url: URL) -> AppConfig {
        if let data = try? Data(contentsOf: url),
           let decoded = try? JSONDecoder().decode(AppConfig.self, from: data) {
            return decoded
        }
        return AppConfig()
    }
}
