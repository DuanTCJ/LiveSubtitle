import Foundation
import AppKit
import SwiftUI

enum ASREngine: String, CaseIterable, Identifiable {
    case appleSpeech = "apple-speech"
    case mlxWhisper = "mlx-whisper"

    var id: String { rawValue }

    var label: String {
        switch self {
        case .appleSpeech: return "macOS听写API (系统神经引擎)"
        case .mlxWhisper: return "Whisper MLX (多语种)"
        }
    }

    var shortLabel: String {
        switch self {
        case .appleSpeech: return "macOS听写API"
        case .mlxWhisper: return "Whisper MLX"
        }
    }

    var modelKey: String? {
        switch self {
        case .appleSpeech: return nil
        case .mlxWhisper: return "mlx_whisper"
        }
    }
}

enum PreferredLanguage: String, CaseIterable, Identifiable {
    case zh = "zh"
    case ja = "ja"
    case en = "en"
    case auto = "auto"

    var id: String { rawValue }

    var shortLabel: String {
        switch self {
        case .zh: return "中文"
        case .ja: return "日语"
        case .en: return "英语"
        case .auto: return "其它"
        }
    }

    var appleLocaleIdentifier: String {
        switch self {
        case .zh: return "zh-CN"
        case .ja: return "ja-JP"
        case .en, .auto: return "en-US"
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

enum TranslationProvider: String, CaseIterable, Identifiable {
    case apple = "apple"
    case mlx = "mlx"

    var id: String { rawValue }

    var shortLabel: String {
        switch self {
        case .apple: return "Apple 本地"
        case .mlx: return "MLX 本地"
        }
    }
}

enum BilingualLayout: String, CaseIterable, Identifiable {
    case translationTop = "translation_top"
    case originalTop = "original_top"
    case translationOnly = "translation_only"

    var id: String { rawValue }

    var shortLabel: String {
        switch self {
        case .translationTop: return "双语(译上)"
        case .originalTop: return "双语(原上)"
        case .translationOnly: return "仅译文"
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
    let path: String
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
        var custom_x: Double? = nil
        var custom_y: Double? = nil
        var custom_width: Double? = nil
        var custom_height: Double? = nil
    }

    struct LongAppearance: Codable {
        var width: Double = 460
        var height_pct: Double = 0.62
        var font: Double = 14
        var alpha: Double = 0.65
        var right_margin: Double = 28
        var custom_x: Double? = nil
        var custom_y: Double? = nil
        var custom_width: Double? = nil
        var custom_height: Double? = nil
    }

    struct Appearance: Codable {
        var mode: String = "caption"
        var passthru: Bool = true
        var show_dock_icon: Bool? = true
        var bilingual_layout: String? = "translation_top"
        var caption: CaptionAppearance = CaptionAppearance()
        var long: LongAppearance = LongAppearance()
    }

    struct ASR: Codable {
        var refine: Bool = true
        var engine: String = "mlx-whisper"
        var language: String? = "auto"
        var mlx_whisper_repo: String = "mlx-community/whisper-large-v3-turbo-8bit"
        var sensevoice_lang: String = "auto"
        var speech_th: Double = 0.008
        var silence: Double = 0.65
        var max_seg: Double = 8.0
        var replace: [String: String] = [:]
    }

    struct Translate: Codable {
        var enabled: Bool = false
        var provider: String? = "apple"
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
    @Published var modelDeletionError: String?
    @Published var pythonEnvReady: Bool = false
    @Published var pythonEnvStatus: String = "正在检测 Python 3.12 环境…"
    @Published var pythonInstalling: Bool = false
    private var queuedDownloads: Set<String> = []

    @Published var statusBanner: String?
    @Published var hotkeyWarning: String?
    @Published var lastExportedPath: String?
    @Published var currentLogPath: String?
    @Published var applePackState: AppleTranslationPackState = .unknown

    static var supportsAppleSpeech: Bool {
        if #available(macOS 26.0, *) { return true }
        return false
    }

    let dataDir: URL
    var logsDir: URL { dataDir.appendingPathComponent("logs", isDirectory: true) }
    private let configURL: URL
    private let backend = BackendClient()
    private let appleTranslator = AppleNativeTranslator()
    private let appleSpeechEngineBox: Any?
    private let audioTap = SystemAudioTap()
    private var appleSpeechActive = false
    private var lastNonAutoLanguage: PreferredLanguage = .en
    @Published private(set) var isFinishing = false
    private var sessionID: String?
    private var pendingTranslations = 0
    private var drained = false
    private var quitPending = false
    private var translationTimeout: Task<Void, Never>?
    private var overlayAutoHideTask: Task<Void, Never>?
    private let overlayAutoHideDelaySeconds: UInt64 = 5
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
        if #available(macOS 26.0, *) {
            self.appleSpeechEngineBox = AppleSpeechEngine()
        } else {
            self.appleSpeechEngineBox = nil
        }
        self.configURL = dataDir.appendingPathComponent("config.json")
        self.config = Self.loadConfig(from: configURL)
        if !Self.supportsAppleSpeech {
            self.config.asr.engine = ASREngine.mlxWhisper.rawValue
        } else if self.config.asr.engine != ASREngine.mlxWhisper.rawValue {
            self.config.asr.engine = ASREngine.appleSpeech.rawValue
        }
        self.config.translate.provider = "apple"
        if let savedLang = PreferredLanguage(rawValue: self.config.asr.language ?? "auto"), savedLang != .auto {
            self.lastNonAutoLanguage = savedLang
        }
        if self.config.asr.engine == ASREngine.appleSpeech.rawValue && (self.config.asr.language ?? "auto") == "auto" {
            self.config.asr.language = self.lastNonAutoLanguage.rawValue
        }

        setupBackend()
        setupHotkeys()
        panelController = SubtitlePanelController(appState: self)
        backend.start(dataDir: dataDir)
        refreshAppleTranslationStatus()
        checkPythonEnvironment()
    }

    private func resolveMacosRootDirectory() -> URL? {
        let fm = FileManager.default
        if let envDir = ProcessInfo.processInfo.environment["LIVESUBTITLE_BACKEND_DIR"], !envDir.isEmpty {
            let parent = URL(fileURLWithPath: envDir).deletingLastPathComponent()
            if fm.fileExists(atPath: parent.appendingPathComponent("scripts/setup_python.sh").path) {
                return parent
            }
        }
        var probe = Bundle.main.bundleURL.deletingLastPathComponent()
        for _ in 0..<6 {
            if fm.fileExists(atPath: probe.appendingPathComponent("scripts/setup_python.sh").path) {
                return probe
            }
            let mac = probe.appendingPathComponent("macos")
            if fm.fileExists(atPath: mac.appendingPathComponent("scripts/setup_python.sh").path) {
                return mac
            }
            let parent = probe.deletingLastPathComponent()
            if parent.path == probe.path { break }
            probe = parent
        }
        let fallback = URL(fileURLWithPath: "/Users/craigl/AgentsWorkspace/LiveSubtitle/macos")
        if fm.fileExists(atPath: fallback.appendingPathComponent("scripts/setup_python.sh").path) {
            return fallback
        }
        return nil
    }

    func checkPythonEnvironment() {
        guard !pythonInstalling else { return }
        pythonEnvStatus = "正在检测…"
        let root = resolveMacosRootDirectory()
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let root else {
                DispatchQueue.main.async {
                    self?.pythonEnvReady = false
                    self?.pythonEnvStatus = "未找到后端目录"
                }
                return
            }
            let pythonCandidates: [URL] = [
                URL(fileURLWithPath: "/opt/homebrew/bin/python3.12"),
                URL(fileURLWithPath: "/usr/local/bin/python3.12"),
                URL(fileURLWithPath: "/Library/Frameworks/Python.framework/Versions/3.12/bin/python3.12"),
                root.appendingPathComponent("backend/.venv/bin/python"),
            ]
            guard let py = pythonCandidates.first(where: { FileManager.default.isExecutableFile(atPath: $0.path) }) else {
                DispatchQueue.main.async {
                    self?.pythonEnvReady = false
                    self?.pythonEnvStatus = "未安装系统 Python 3.12"
                }
                return
            }
            let proc = Process()
            proc.executableURL = py
            proc.arguments = [
                "-c",
                "import platform, mlx.core as mx, mlx_whisper, websockets, docx; print(f'Python {platform.python_version()} · {mx.default_device()}')"
            ]
            let pipe = Pipe()
            proc.standardOutput = pipe
            proc.standardError = pipe
            do {
                try proc.run()
                proc.waitUntilExit()
                let data = pipe.fileHandleForReading.readDataToEndOfFile()
                let out = String(data: data, encoding: .utf8)?
                    .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                let ok = (proc.terminationStatus == 0)
                DispatchQueue.main.async {
                    self?.pythonEnvReady = ok
                    self?.pythonEnvStatus = ok
                        ? (out.isEmpty ? "Python 3.12 · MLX 就绪" : out)
                        : "依赖不完整，请点击「一键安装」"
                }
            } catch {
                DispatchQueue.main.async {
                    self?.pythonEnvReady = false
                    self?.pythonEnvStatus = "检测失败: \(error.localizedDescription)"
                }
            }
        }
    }

    func installPythonEnvironment() {
        guard !pythonInstalling else { return }
        guard let root = resolveMacosRootDirectory() else {
            pythonEnvStatus = "未找到 setup_python.sh 脚本"
            return
        }
        let script = root.appendingPathComponent("scripts/setup_python.sh")
        guard FileManager.default.fileExists(atPath: script.path) else {
            pythonEnvStatus = "未找到 \(script.lastPathComponent)"
            return
        }

        pythonInstalling = true
        pythonEnvStatus = "正在安装 Python 3.12 与 MLX 依赖…"

        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let proc = Process()
            proc.executableURL = URL(fileURLWithPath: "/bin/bash")
            proc.arguments = [script.path]
            proc.currentDirectoryURL = root

            let pipe = Pipe()
            proc.standardOutput = pipe
            proc.standardError = pipe

            pipe.fileHandleForReading.readabilityHandler = { handle in
                let data = handle.availableData
                guard !data.isEmpty, let chunk = String(data: data, encoding: .utf8) else { return }
                let lines = chunk.split(whereSeparator: \.isNewline).map(String.init)
                if let last = lines.last(where: { !$0.trimmingCharacters(in: .whitespaces).isEmpty }) {
                    DispatchQueue.main.async {
                        self?.pythonEnvStatus = last
                    }
                }
            }

            do {
                try proc.run()
                proc.waitUntilExit()
                pipe.fileHandleForReading.readabilityHandler = nil
                let ok = (proc.terminationStatus == 0)
                DispatchQueue.main.async {
                    guard let self else { return }
                    self.pythonInstalling = false
                    if ok {
                        self.checkPythonEnvironment()
                        if !self.backendConnected {
                            self.backend.start(dataDir: self.dataDir)
                        }
                    } else {
                        self.pythonEnvReady = false
                        self.pythonEnvStatus = "安装失败 (code=\(proc.terminationStatus))，请检查网络后重试"
                    }
                }
            } catch {
                pipe.fileHandleForReading.readabilityHandler = nil
                DispatchQueue.main.async {
                    self?.pythonInstalling = false
                    self?.pythonEnvReady = false
                    self?.pythonEnvStatus = "无法启动安装脚本: \(error.localizedDescription)"
                }
            }
        }
    }

    func refreshAppleTranslationStatus() {
        Task { @MainActor in
            self.applePackState = await self.appleTranslator.checkEnglishToChineseStatus()
            self.selectAvailableTranslation()
        }
    }

    var engine: ASREngine {
        get {
            guard Self.supportsAppleSpeech else { return .mlxWhisper }
            return ASREngine(rawValue: config.asr.engine) ?? .appleSpeech
        }
        set {
            let effective: ASREngine = (!Self.supportsAppleSpeech && newValue == .appleSpeech) ? .mlxWhisper : newValue
            config.asr.engine = effective.rawValue
            if effective == .appleSpeech && preferredLanguage == .auto {
                config.asr.language = lastNonAutoLanguage.rawValue
            }
            saveAndSyncConfig()
        }
    }

    var preferredLanguage: PreferredLanguage {
        get {
            let lang = PreferredLanguage(rawValue: config.asr.language ?? "auto") ?? .auto
            if engine == .appleSpeech && lang == .auto {
                return lastNonAutoLanguage
            }
            return lang
        }
        set {
            if newValue != .auto {
                lastNonAutoLanguage = newValue
            }
            config.asr.language = newValue.rawValue
            saveAndSyncConfig()
        }
    }

    func languageUnavailableReason(_ lang: PreferredLanguage) -> String? {
        if engine == .appleSpeech && lang == .auto {
            return "macOS听写API 仅支持中 / 日 / 英，其它语言请切换至 Whisper MLX"
        }
        return nil
    }

    var availableEngines: [ASREngine] {
        ASREngine.allCases.filter { eng in
            engineUnavailableReason(eng) == nil
        }
    }

    func engineUnavailableReason(_ eng: ASREngine) -> String? {
        if eng == .appleSpeech && !Self.supportsAppleSpeech {
            return "需要 macOS 26 及以上系统，当前系统请使用 Whisper MLX"
        }
        guard let key = eng.modelKey else { return nil }
        return modelUnavailableReason(key)
    }

    func modelUnavailableReason(_ key: String) -> String? {
        guard backendConnected else { return "后端未连接，请重新连接后选择。" }
        guard let model = modelsStatus.first(where: { $0.key == key }) else {
            return "正在读取模型状态…"
        }
        if model.downloading { return "模型正在下载，完成后即可选择。" }
        if !model.ready {
            let state = model.sizeBytes > 0 ? "文件不完整" : "尚未下载"
            return "\(model.name)\(state)，请到「管理与设置 → 模型与引擎」下载。"
        }
        return nil
    }

    func translationUnavailableReason(_ provider: TranslationProvider) -> String? {
        switch provider {
        case .mlx: return modelUnavailableReason("translate_mlx")
        case .apple:
            switch applePackState {
            case .unknown: return "正在检查系统翻译包…"
            case .unsupported: return "系统不支持当前语言组合。"
            case .needsDownload: return "请先点击下方的「安装系统翻译包」。"
            case .installed: return nil
            }
        }
    }

    private func selectAvailableTranslation() {
        guard !modelsStatus.isEmpty, applePackState != .unknown,
              translationUnavailableReason(translationProvider) != nil else { return }
        if let alternative = TranslationProvider.allCases.first(where: { translationUnavailableReason($0) == nil }) {
            translationProvider = alternative
        } else if translationProvider == .mlx {
            translationProvider = .apple
        }
    }

    var overlayMode: OverlayMode {
        get { OverlayMode(rawValue: config.appearance.mode) ?? .caption }
        set {
            config.appearance.mode = newValue.rawValue
            saveConfig()
            panelController?.updateLayout()
        }
    }

    var effectivePassthru: Bool {
        config.appearance.passthru && isRecording
    }

    var overlayInteractive: Bool {
        !effectivePassthru
    }

    var showDockIcon: Bool {
        get { config.appearance.show_dock_icon ?? true }
        set {
            config.appearance.show_dock_icon = newValue
            saveConfig()
            applyActivationPolicy()
        }
    }

    func applyActivationPolicy() {
        let policy: NSApplication.ActivationPolicy = showDockIcon ? .regular : .accessory
        if NSApp.activationPolicy() != policy {
            NSApp.setActivationPolicy(policy)
        }
    }

    var passthru: Bool {
        get { config.appearance.passthru }
        set {
            config.appearance.passthru = newValue
            saveConfig()
            panelController?.updatePassthru(effectivePassthru)
        }
    }

    var translateEnabled: Bool {
        get { config.translate.enabled }
        set {
            config.translate.enabled = newValue
            saveAndSyncConfig()
            panelController?.updateLayout()
            if newValue && translationProvider == .apple {
                refreshAppleTranslationStatus()
            }
        }
    }

    var translationProvider: TranslationProvider {
        get { TranslationProvider(rawValue: config.translate.provider ?? "apple") ?? .apple }
        set {
            config.translate.provider = newValue.rawValue
            saveAndSyncConfig()
        }
    }

    var bilingualLayout: BilingualLayout {
        get { BilingualLayout(rawValue: config.appearance.bilingual_layout ?? "translation_top") ?? .translationTop }
        set {
            config.appearance.bilingual_layout = newValue.rawValue
            saveConfig()
            panelController?.updateLayout()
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
        guard !isFinishing else { return }
        if isRecording {
            stopRecording()
        } else {
            startRecording()
        }
    }

    func updateOverlayCustomFrame(_ rect: NSRect) {
        switch overlayMode {
        case .caption:
            config.appearance.caption.custom_x = rect.origin.x
            config.appearance.caption.custom_y = rect.origin.y
            config.appearance.caption.custom_width = rect.size.width
            config.appearance.caption.custom_height = rect.size.height
        case .long:
            config.appearance.long.custom_x = rect.origin.x
            config.appearance.long.custom_y = rect.origin.y
            config.appearance.long.custom_width = rect.size.width
            config.appearance.long.custom_height = rect.size.height
        }
        saveConfig()
        noteOverlayActivity()
    }

    var hasCustomOverlayGeometry: Bool {
        switch overlayMode {
        case .caption:
            return config.appearance.caption.custom_width != nil
        case .long:
            return config.appearance.long.custom_width != nil
        }
    }

    func resetOverlayGeometry() {
        switch overlayMode {
        case .caption:
            config.appearance.caption.custom_x = nil
            config.appearance.caption.custom_y = nil
            config.appearance.caption.custom_width = nil
            config.appearance.caption.custom_height = nil
        case .long:
            config.appearance.long.custom_x = nil
            config.appearance.long.custom_y = nil
            config.appearance.long.custom_width = nil
            config.appearance.long.custom_height = nil
        }
        saveConfig()
        panelController?.updateLayout()
    }

    func startRecording() {
        guard !isRecording, !isFinishing else { return }
        guard backendConnected else {
            statusBanner = "后端未连接，正在尝试重新启动..."
            backend.start(dataDir: dataDir)
            return
        }
        statusBanner = nil
        cancelOverlayAutoHide()
        segments.removeAll()
        activePartial = nil

        let id = UUID().uuidString
        let useAppleSpeech = Self.supportsAppleSpeech && (engine == .appleSpeech)
        let useHybridPreview = Self.supportsAppleSpeech && (engine == .mlxWhisper && preferredLanguage != .auto)
        let startAppleEngine = useAppleSpeech || useHybridPreview
        let speechEngineBox = self.appleSpeechEngineBox
        appleSpeechActive = startAppleEngine

        do {
            try audioTap.start { [weak self] pcmData, rms in
                guard let self else { return }
                if startAppleEngine {
                    if #available(macOS 26.0, *), let speechEngine = speechEngineBox as? AppleSpeechEngine {
                        speechEngine.feedPCM(pcmData)
                    }
                }
                if !useAppleSpeech {
                    self.backend.sendPCM(pcmData)
                }
                DispatchQueue.main.async {
                    guard self.sessionID == id, self.isRecording else { return }
                    self.audioLevel = rms
                }
            }
        } catch {
            appleSpeechActive = false
            statusBanner = error.localizedDescription
            return
        }

        sessionID = id
        isRecording = true
        overlayVisible = true
        panelController?.show()
        panelController?.updatePassthru(effectivePassthru)
        backend.sendJSON([
            "cmd": "start", "session_id": id,
            "engine": config.asr.engine,
            "translate": config.translate.enabled
        ])

        if startAppleEngine, #available(macOS 26.0, *), let speechEngine = speechEngineBox as? AppleSpeechEngine {
            let localeId = preferredLanguage.appleLocaleIdentifier
            Task { @MainActor [weak self] in
                guard let self else { return }
                do {
                    try await speechEngine.start(
                        localeIdentifier: localeId,
                        onPartial: { [weak self] idx, t, text in
                            Task { @MainActor in
                                guard let self, self.sessionID == id, self.isRecording else { return }
                                let replaced = self.applyLocalGlossary(text)
                                self.activePartial = SubtitleSegment(
                                    idx: idx, t: t, text: replaced, translation: "", isRefined: false
                                )
                            }
                        },
                        onFinal: { [weak self] idx, t, text in
                            guard useAppleSpeech else { return }
                            Task { @MainActor in
                                guard let self, self.sessionID == id else { return }
                                let replaced = self.applyLocalGlossary(text)
                                if self.activePartial?.idx == idx {
                                    self.activePartial = nil
                                }
                                self.upsertSegment(idx: idx, t: t, text: replaced, isRefined: true)
                                self.backend.sendJSON([
                                    "cmd": "external_segment",
                                    "session_id": id,
                                    "idx": idx,
                                    "t": t,
                                    "text": replaced
                                ])
                            }
                        },
                        onStatus: { [weak self] msg in
                            Task { @MainActor in
                                guard let self, self.sessionID == id else { return }
                                if useAppleSpeech {
                                    self.statusBanner = msg
                                }
                            }
                        }
                    )
                    if self.sessionID == id && useAppleSpeech {
                        self.refineReady = true
                    }
                } catch {
                    if self.sessionID == id && useAppleSpeech {
                        self.statusBanner = "macOS听写API 启动失败: \(error.localizedDescription)"
                        self.stopRecording()
                    }
                }
            }
        }
    }

    private func applyLocalGlossary(_ text: String) -> String {
        let map = config.asr.replace
        guard !map.isEmpty else { return text }
        var out = text
        for key in map.keys.sorted(by: { $0.count > $1.count }) {
            guard !key.isEmpty, let val = map[key] else { continue }
            out = out.replacingOccurrences(of: key, with: val, options: .caseInsensitive)
        }
        return out
    }

    func stopRecording(hideOverlay: Bool = false) {
        if hideOverlay { self.hideOverlay() }
        guard isRecording, let id = sessionID else { return }
        let hadAppleSpeech = appleSpeechActive
        appleSpeechActive = false
        audioTap.stop()
        isRecording = false
        isFinishing = true
        audioLevel = 0
        panelController?.updatePassthru(effectivePassthru)
        if hadAppleSpeech, #available(macOS 26.0, *), let speechEngine = self.appleSpeechEngineBox as? AppleSpeechEngine {
            Task { @MainActor [weak self] in
                guard let self else { return }
                await speechEngine.stop()
                guard self.sessionID == id else { return }
                self.backend.sendJSON(["cmd": "stop", "session_id": id])
            }
        } else {
            backend.sendJSON(["cmd": "stop", "session_id": id])
        }
    }

    func requestQuit() {
        quitPending = true
        if isRecording { stopRecording() }
    }

    private func finishIfReady() {
        guard drained, pendingTranslations == 0, let id = sessionID else { return }
        drained = false
        translationTimeout?.cancel()
        backend.sendJSON(["cmd": "finish", "session_id": id])
    }

    private func endSession(saved: Bool) {
        if isRecording { audioTap.stop() }
        isRecording = false
        isFinishing = false
        audioLevel = 0
        panelController?.updatePassthru(effectivePassthru)
        activePartial = nil
        sessionID = nil
        pendingTranslations = 0
        drained = false
        translationTimeout?.cancel()
        if quitPending {
            quitPending = false
            NSApp.reply(toApplicationShouldTerminate: saved)
        } else if overlayVisible {
            scheduleOverlayAutoHide()
        }
    }

    func showOverlayPreview() {
        cancelOverlayAutoHide()
        overlayVisible = true
        panelController?.show(activateIfInteractive: true)
    }

    func hideOverlay() {
        cancelOverlayAutoHide()
        overlayVisible = false
        panelController?.hide()
    }

    func noteOverlayActivity() {
        guard overlayAutoHideTask != nil else { return }
        scheduleOverlayAutoHide()
    }

    private func scheduleOverlayAutoHide() {
        overlayAutoHideTask?.cancel()
        let delay = overlayAutoHideDelaySeconds
        overlayAutoHideTask = Task { @MainActor [weak self] in
            do { try await Task.sleep(for: .seconds(delay)) } catch { return }
            guard let self, !self.isRecording, !self.isFinishing, self.overlayVisible else {
                self?.overlayAutoHideTask = nil
                return
            }
            if self.panelController?.isUserInteracting == true {
                self.scheduleOverlayAutoHide()
                return
            }
            self.hideOverlay()
        }
    }

    private func cancelOverlayAutoHide() {
        overlayAutoHideTask?.cancel()
        overlayAutoHideTask = nil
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

    func deleteHistories(ids: [String]) {
        guard !ids.isEmpty else { return }
        if let selectedID = selectedHistory?.id, ids.contains(selectedID) {
            selectedHistory = nil
        }
        backend.sendJSON(["cmd": "delete_histories", "ids": ids])
    }

    func deleteAllHistory() {
        selectedHistory = nil
        backend.sendJSON(["cmd": "delete_all_history"])
    }

    func exportHistoryDocx(id: String) {
        backend.sendJSON(["cmd": "export_docx", "id": id])
    }

    func checkModels() {
        backend.sendJSON(["cmd": "check_models"])
    }

    func downloadModels(_ keys: [String]) {
        guard backendConnected else { return }
        let targets = keys.filter { key in
            !queuedDownloads.contains(key) && !modelsStatus.contains { $0.key == key && ($0.ready || $0.downloading) }
        }
        guard !targets.isEmpty else { return }
        queuedDownloads.formUnion(targets)
        for idx in modelsStatus.indices where targets.contains(modelsStatus[idx].key) {
            modelsStatus[idx].downloading = true
            modelsStatus[idx].statusText = "准备下载..."
        }
        backend.sendJSON(["cmd": "download_models", "targets": targets])
    }

    var modelDeletionBlock: String? {
        if !backendConnected { return "请先连接后端。" }
        if isRecording || isFinishing { return "请先停止录制并等待字幕保存完成。" }
        if !queuedDownloads.isEmpty || modelsStatus.contains(where: { $0.downloading }) {
            return "请等待模型下载完成。"
        }
        return nil
    }

    func trashModel(_ model: ModelStatusItem) {
        if let reason = modelDeletionBlock {
            modelDeletionError = reason
            return
        }
        let root = dataDir.appendingPathComponent("models", isDirectory: true).standardizedFileURL
        let folder = URL(fileURLWithPath: model.path, isDirectory: true).standardizedFileURL
        let fm = FileManager.default
        do {
            let properties: Set<URLResourceKey> = [.isDirectoryKey, .isSymbolicLinkKey]
            let info = try folder.resourceValues(forKeys: properties)
            guard modelsStatus.contains(where: { $0.key == model.key && $0.path == model.path && $0.ready }),
                  folder.deletingLastPathComponent().path == root.path,
                  folder.lastPathComponent == model.repoId.split(separator: "/").last.map(String.init),
                  info.isDirectory == true, info.isSymbolicLink != true,
                  try root.resourceValues(forKeys: properties).isSymbolicLink != true else {
                modelDeletionError = "模型目录已变化或不在本机模型目录中，请刷新状态后重试。"
                return
            }
            try fm.trashItem(at: folder, resultingItemURL: nil)
            for i in modelsStatus.indices where modelsStatus[i].path == model.path {
                modelsStatus[i].ready = false
                modelsStatus[i].sizeBytes = 0
                modelsStatus[i].statusText = "未下载"
            }
            modelsStatus.removeAll { $0.role == "local" && $0.path == model.path }
            backend.sendJSON(["cmd": "model_removed", "key": model.key])
            updateModelSelection()
        } catch {
            modelDeletionError = "无法将模型移到废纸篓：\(error.localizedDescription)"
            checkModels()
        }
    }

    private func updateModelSelection() {
        let installed = availableEngines
        if let first = installed.first, !installed.contains(engine) { engine = first }
        if installed.isEmpty { refineReady = false }
        selectAvailableTranslation()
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
        cancelOverlayAutoHide()
        audioTap.stop()
        appleTranslator.shutdown()
        hotkeyManager.unregisterAll()
        backend.stop()
    }

    func saveConfig() {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let data = try? encoder.encode(config) {
            do {
                try data.write(to: configURL, options: .atomic)
            } catch {
                statusBanner = "配置保存失败: \(error.localizedDescription)"
            }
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
            if !connected {
                self.queuedDownloads.removeAll()
                self.endSession(saved: false)
            }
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

        if let id = payload["session_id"] as? String, id != sessionID { return }
        switch type {
        case "drained":
            drained = true
            if pendingTranslations > 0 {
                translationTimeout = Task { @MainActor [weak self] in
                    do { try await Task.sleep(for: .seconds(30)) } catch { return }
                    guard let self, self.drained else { return }
                    self.statusBanner = "部分翻译等待超时，已保留原文。"
                    self.pendingTranslations = 0
                    self.finishIfReady()
                }
            }
            finishIfReady()
        case "saved":
            endSession(saved: true)
        case "save_failed":
            statusBanner = payload["message"] as? String
            endSession(saved: false)
        case "translate_apple":
            if let idx = payload["idx"] as? Int, let text = payload["text"] as? String {
                triggerAppleTranslation(idx: idx, text: text)
            }
        case "state":
            if let ready = payload["refine_ready"] as? Bool {
                refineReady = ready
            }
            if let eng = payload["engine"] as? String, !eng.isEmpty {
                config.asr.engine = (!Self.supportsAppleSpeech && eng == ASREngine.appleSpeech.rawValue)
                    ? ASREngine.mlxWhisper.rawValue
                    : eng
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
            activePartial = nil
            upsertSegment(idx: idx, t: payload["t"] as? Double, text: text, isRefined: true)

        case "translated":
            let idx = payload["idx"] as? Int ?? 0
            let translation = payload["translation"] as? String ?? ""
            if let i = segments.lastIndex(where: { $0.idx == idx }) {
                segments[i].translation = translation
            }

        case "models_status":
            if let rawItems = payload["items"] as? [[String: Any]] {
                modelsStatus = rawItems.map { item in
                    let ready = item["ready"] as? Bool ?? false
                    let key = item["key"] as? String ?? ""
                    let downloading = (item["downloading"] as? Bool ?? false) || queuedDownloads.contains(key)
                    return ModelStatusItem(
                        key: key,
                        name: item["name"] as? String ?? "",
                        repoId: item["repo_id"] as? String ?? "",
                        path: item["path"] as? String ?? "",
                        role: item["role"] as? String ?? "",
                        ready: ready,
                        downloading: downloading,
                        sizeBytes: (item["size_bytes"] as? NSNumber)?.int64Value ?? 0,
                        approxSizeMB: item["approx_size_mb"] as? Int ?? 0,
                        progress: ready ? 100.0 : 0.0,
                        statusText: ready ? "已就绪" : (downloading ? "下载中..." : "未下载")
                    )
                }
                updateModelSelection()
            }

        case "model_progress":
            let key = payload["name"] as? String ?? ""
            let pct = payload["percent"] as? Double ?? 0
            let status = payload["status"] as? String ?? ""
            let msg = payload["message"] as? String ?? ""
            if status == "ready" || status == "error" { queuedDownloads.remove(key) }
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

    private func triggerAppleTranslation(idx: Int, text: String) {
        guard let id = sessionID else { return }
        pendingTranslations += 1
        let glossary = config.asr.replace.merging(config.translate.glossary) { _, new in new }
        Task { @MainActor in
            let (translated, needsPack) = await self.appleTranslator.translate(
                text,
                targetIdentifier: "zh-Hans",
                glossary: glossary
            )
            guard self.sessionID == id, self.pendingTranslations > 0 else { return }
            defer {
                self.pendingTranslations -= 1
                self.finishIfReady()
            }
            if needsPack {
                self.applePackState = .needsDownload
                self.statusBanner = "尚未安装 macOS 离线翻译语言包（英→中），请在菜单栏弹窗点击「安装系统翻译包」。"
                return
            }
            if let translated, !translated.isEmpty {
                if let i = self.segments.lastIndex(where: { $0.idx == idx }) {
                    self.segments[i].translation = translated
                }
                self.backend.sendJSON([
                    "cmd": "save_translation", "session_id": id,
                    "idx": idx,
                    "translation": translated
                ])
            }
        }
    }

    private func upsertSegment(idx: Int, t: Double?, text: String, isRefined: Bool) {
        if let last = segments.last, last.idx >= idx,
           let i = segments.lastIndex(where: { $0.idx == idx }) {
            segments[i].text = text
            if let t { segments[i].t = t }
            if isRefined { segments[i].isRefined = true }
        } else {
            let segment = SubtitleSegment(
                idx: idx, t: t ?? 0, text: text, translation: "", isRefined: isRefined
            )
            // A refine-only segment may arrive after a later streaming final.
            if let last = segments.last, last.idx > idx,
               let next = segments.firstIndex(where: { $0.idx > idx }) {
                segments.insert(segment, at: next)
            } else {
                segments.append(segment)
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
