import Foundation
import NaturalLanguage
import Translation

enum AppleTranslationPackState: Equatable {
    case unknown
    case installed
    case needsDownload
    case unsupported
}

/// On-device Apple Translation.framework translator (macOS 26+) running on Apple Neural Engine.
/// Zero extra LLM download, ~20-50ms latency, zero GPU contention with MLX Whisper/Parakeet.
@MainActor
final class AppleNativeTranslator {
    private var cache: [String: String] = [:]
    private var cacheOrder: [String] = []
    private let cacheCapacity = 2000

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
        guard #available(macOS 26.0, *) else { return .unsupported }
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

        guard #available(macOS 26.0, *) else {
            return (nil, false)
        }

        let sourceLang = detectSourceLanguage(src)
        let targetLang = Locale.Language(identifier: targetIdentifier)
        let availability = LanguageAvailability()
        let status = await availability.status(from: sourceLang, to: targetLang)

        guard status == .installed else {
            return (nil, status == .supported)
        }

        do {
            let session = TranslationSession(installedSource: sourceLang, target: targetLang)
            let response = try await session.translate(src)
            let translated = response.targetText.trimmingCharacters(in: .whitespacesAndNewlines)
            if !translated.isEmpty {
                storeCache(key: cacheKey, value: translated)
                return (applyGlossary(translated, glossary: glossary), false)
            }
        } catch {
            return (nil, false)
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
