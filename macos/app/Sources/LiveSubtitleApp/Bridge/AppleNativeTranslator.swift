import AppKit
import Foundation
import NaturalLanguage
import SwiftUI
import Translation

enum AppleTranslationPackState: Equatable {
    case unknown
    case installed
    case needsDownload
    case unsupported
}

/// On-device Apple Translation.framework translator (macOS 15+) running on Apple Neural Engine.
/// Uses direct `TranslationSession(installedSource:target:)` on macOS 26+, and falls back to
/// a hidden non-activating `.translationTask` SwiftUI host on macOS 15.x.
@MainActor
final class AppleNativeTranslator {
    private var cache: [String: String] = [:]
    private var cacheOrder: [String] = []
    private let cacheCapacity = 2000
    private var macOS15Bridge: MacOS15TranslationBridge?

    func shutdown() {
        macOS15Bridge?.shutdown()
        macOS15Bridge = nil
    }

    func isMostlyChinese(_ text: String) -> Bool {
        let chars = text.unicodeScalars.filter { !CharacterSet.whitespacesAndNewlines.contains($0) && CharacterSet.alphanumerics.contains($0) }
        guard !chars.isEmpty else { return true }
        let cjk = chars.filter { $0.value >= 0x4E00 && $0.value <= 0x9FFF }.count
        return Double(cjk) / Double(chars.count) > 0.5
    }

    func detectSourceLanguage(_ text: String) -> Locale.Language {
        let recognizer = NLLanguageRecognizer()
        recognizer.processString(text)
        if let dominant = recognizer.dominantLanguage {
            switch dominant {
            case .english: return Locale.Language(identifier: "en")
            case .japanese: return Locale.Language(identifier: "ja")
            case .korean: return Locale.Language(identifier: "ko")
            case .french: return Locale.Language(identifier: "fr")
            case .german: return Locale.Language(identifier: "de")
            case .spanish: return Locale.Language(identifier: "es")
            case .russian: return Locale.Language(identifier: "ru")
            case .italian: return Locale.Language(identifier: "it")
            case .portuguese: return Locale.Language(identifier: "pt")
            default: break
            }
        }
        return Locale.Language(identifier: "en")
    }

    func checkEnglishToChineseStatus() async -> AppleTranslationPackState {
        let availability = LanguageAvailability()
        let status = await availability.status(
            from: Locale.Language(identifier: "en"),
            to: Locale.Language(identifier: "zh-Hans")
        )
        switch status {
        case .installed:
            return .installed
        case .supported:
            return .needsDownload
        case .unsupported:
            return .unsupported
        @unknown default:
            return .unknown
        }
    }

    func translate(
        _ text: String,
        targetIdentifier: String = "zh-Hans",
        glossary: [String: String] = [:]
    ) async -> (translation: String?, needsLanguagePack: Bool) {
        let src = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !src.isEmpty else { return (nil, false) }
        if targetIdentifier.lowercased().hasPrefix("zh") && isMostlyChinese(src) {
            return (nil, false)
        }

        let cacheKey = "\(targetIdentifier)|\(src)"
        if let cached = cache[cacheKey] {
            return (applyGlossary(cached, glossary: glossary), false)
        }

        let sourceLang = detectSourceLanguage(src)
        let targetLang = Locale.Language(identifier: targetIdentifier)
        let availability = LanguageAvailability()
        let status = await availability.status(from: sourceLang, to: targetLang)

        guard status == .installed else {
            return (nil, status == .supported)
        }

        let rawTranslated: String?
        if #available(macOS 26.0, *) {
            do {
                let session = TranslationSession(installedSource: sourceLang, target: targetLang)
                let response = try await session.translate(src)
                rawTranslated = response.targetText
            } catch {
                rawTranslated = nil
            }
        } else {
            let bridge = macOS15Bridge ?? {
                let b = MacOS15TranslationBridge()
                macOS15Bridge = b
                return b
            }()
            rawTranslated = await bridge.translate(src, from: sourceLang, to: targetLang)
        }

        if let translated = rawTranslated?.trimmingCharacters(in: .whitespacesAndNewlines),
           !translated.isEmpty {
            storeCache(key: cacheKey, value: translated)
            return (applyGlossary(translated, glossary: glossary), false)
        }
        return (nil, false)
    }

    private func storeCache(key: String, value: String) {
        cache[key] = value
        cacheOrder.append(key)
        if cacheOrder.count > cacheCapacity {
            let oldest = cacheOrder.removeFirst()
            cache.removeValue(forKey: oldest)
        }
    }

    private func applyGlossary(_ text: String, glossary: [String: String]) -> String {
        guard !glossary.isEmpty else { return text }
        var result = text
        for key in glossary.keys.sorted(by: { $0.count > $1.count }) {
            guard !key.isEmpty, let val = glossary[key], !val.isEmpty else { continue }
            result = result.replacingOccurrences(of: key, with: val, options: .caseInsensitive)
        }
        return result
    }
}

// MARK: - macOS 15.x `.translationTask` Hidden Host Bridge

@MainActor
private final class MacOS15TranslationBridgeState: ObservableObject {
    @Published var configuration: TranslationSession.Configuration? = nil
    var onSessionReady: ((TranslationSession) async -> Void)?
}

private struct MacOS15TranslationHostView: View {
    @ObservedObject var state: MacOS15TranslationBridgeState

    var body: some View {
        Color.clear
            .frame(width: 1, height: 1)
            .translationTask(state.configuration) { session in
                let handler = await MainActor.run { state.onSessionReady }
                await handler?(session)
            }
    }
}

@MainActor
private final class MacOS15TranslationBridge {
    private struct PendingRequest {
        let id: UUID
        let text: String
        let source: Locale.Language
        let target: Locale.Language
        let continuation: CheckedContinuation<String?, Never>
    }

    private let state = MacOS15TranslationBridgeState()
    private var hostPanel: NSPanel?
    private var queue: [PendingRequest] = []
    private var activeRequest: PendingRequest?
    private var timeoutTask: Task<Void, Never>?

    init() {
        state.onSessionReady = { [weak self] session in
            guard let self else { return }
            let current = await MainActor.run { self.activeRequest }
            guard let current else { return }
            let result: String?
            do {
                let response = try await session.translate(current.text)
                result = response.targetText
            } catch {
                result = nil
            }
            await MainActor.run {
                self.completeActiveRequest(id: current.id, result: result)
            }
        }
    }

    func translate(_ text: String, from source: Locale.Language, to target: Locale.Language) async -> String? {
        await withCheckedContinuation { cont in
            let req = PendingRequest(
                id: UUID(),
                text: text,
                source: source,
                target: target,
                continuation: cont
            )
            queue.append(req)
            processNextIfNeeded()
        }
    }

    func shutdown() {
        timeoutTask?.cancel()
        timeoutTask = nil
        if let active = activeRequest {
            activeRequest = nil
            active.continuation.resume(returning: nil)
        }
        let remaining = queue
        queue.removeAll()
        for req in remaining {
            req.continuation.resume(returning: nil)
        }
        state.configuration = nil
        state.onSessionReady = nil
        hostPanel?.orderOut(nil)
        hostPanel?.close()
        hostPanel = nil
    }

    private func ensureHostPanel() {
        guard hostPanel == nil else { return }
        let panel = NSPanel(
            contentRect: NSRect(x: -10000, y: -10000, width: 1, height: 1),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.alphaValue = 0
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.collectionBehavior = [.canJoinAllSpaces, .ignoresCycle, .stationary]
        panel.contentView = NSHostingView(rootView: MacOS15TranslationHostView(state: state))
        panel.orderBack(nil)
        self.hostPanel = panel
    }

    private func processNextIfNeeded() {
        guard activeRequest == nil, !queue.isEmpty else { return }
        let req = queue.removeFirst()
        activeRequest = req
        ensureHostPanel()

        timeoutTask?.cancel()
        let reqID = req.id
        timeoutTask = Task { @MainActor [weak self] in
            do { try await Task.sleep(for: .seconds(10)) } catch { return }
            self?.completeActiveRequest(id: reqID, result: nil)
        }

        if var existing = state.configuration,
           existing.source == req.source,
           existing.target == req.target {
            existing.invalidate()
            state.configuration = existing
        } else {
            state.configuration = TranslationSession.Configuration(
                source: req.source,
                target: req.target
            )
        }
    }

    private func completeActiveRequest(id: UUID, result: String?) {
        guard let active = activeRequest, active.id == id else { return }
        timeoutTask?.cancel()
        timeoutTask = nil
        activeRequest = nil
        active.continuation.resume(returning: result)
        processNextIfNeeded()
    }
}
