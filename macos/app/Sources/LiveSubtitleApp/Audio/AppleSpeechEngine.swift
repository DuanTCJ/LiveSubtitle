import AVFoundation
import CoreMedia
import Foundation
import Speech

/// Native macOS 26+ on-device Apple Neural Engine streaming transcriber (SpeechAnalyzer + SpeechTranscriber).
/// Replaces the 2.3 GB Parakeet model with zero local weight downloads and minimal CPU/GPU usage.
@available(macOS 26.0, *)
final class AppleSpeechEngine {
    typealias PartialHandler = @Sendable (_ idx: Int, _ t: Double, _ text: String) -> Void
    typealias FinalHandler = @Sendable (_ idx: Int, _ t: Double, _ text: String) -> Void
    typealias StatusHandler = @Sendable (_ message: String?) -> Void

    private let inputFormat = AVAudioFormat(
        commonFormat: .pcmFormatFloat32,
        sampleRate: 16000,
        channels: 1,
        interleaved: false
    )!

    private let feedLock = NSLock()
    private var continuation: AsyncStream<AnalyzerInput>.Continuation?
    private var targetFormat: AVAudioFormat?
    private var converter: AVAudioConverter?
    private var isActive = false

    private var analyzer: SpeechAnalyzer?
    private var resultTask: Task<Void, Never>?
    private var startDate = Date()

    func start(
        localeIdentifier: String,
        onPartial: @escaping PartialHandler,
        onFinal: @escaping FinalHandler,
        onStatus: @escaping StatusHandler
    ) async throws {
        await stop()

        let requested = Locale(identifier: localeIdentifier)
        guard let supported = await SpeechTranscriber.supportedLocale(equivalentTo: requested) else {
            throw NSError(
                domain: "AppleSpeechEngine",
                code: 1,
                userInfo: [NSLocalizedDescriptionKey: "当前 macOS听写API 不支持该语种: \(localeIdentifier)"]
            )
        }

        let transcriber = SpeechTranscriber(
            locale: supported,
            preset: .timeIndexedProgressiveTranscription
        )

        if let installReq = try await AssetInventory.assetInstallationRequest(supporting: [transcriber]) {
            onStatus("正在下载 macOS 听写离线语音资产 (\(localeIdentifier))…")
            try await installReq.downloadAndInstall()
            onStatus(nil)
        }

        let bestFormat = await SpeechAnalyzer.bestAvailableAudioFormat(
            compatibleWith: [transcriber],
            considering: inputFormat
        ) ?? inputFormat

        let conv: AVAudioConverter? = (bestFormat == inputFormat)
            ? nil
            : AVAudioConverter(from: inputFormat, to: bestFormat)

        let speechAnalyzer = SpeechAnalyzer(modules: [transcriber])
        try await speechAnalyzer.prepareToAnalyze(in: bestFormat)

        var streamCont: AsyncStream<AnalyzerInput>.Continuation!
        let inputSequence = AsyncStream<AnalyzerInput> { cont in
            streamCont = cont
        }

        feedLock.lock()
        self.targetFormat = bestFormat
        self.converter = conv
        self.continuation = streamCont
        self.isActive = true
        feedLock.unlock()

        self.analyzer = speechAnalyzer
        self.startDate = Date()

        let sessionStart = self.startDate
        self.resultTask = Task {
            var nextIdx = 1
            do {
                for try await result in transcriber.results {
                    let text = String(result.text.characters)
                        .trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !text.isEmpty else { continue }
                    let rawT = result.range.start.seconds
                    let t = rawT.isFinite && rawT >= 0 ? rawT : max(0, Date().timeIntervalSince(sessionStart))
                    if result.isFinal {
                        let idx = nextIdx
                        nextIdx += 1
                        onFinal(idx, t, text)
                    } else {
                        onPartial(nextIdx, t, text)
                    }
                }
            } catch is CancellationError {
                // Normal stop
            } catch {
                onStatus("macOS听写API 识别中断: \(error.localizedDescription)")
            }
        }

        try await speechAnalyzer.start(inputSequence: inputSequence)
    }

    /// Feed raw 16kHz mono Float32 PCM bytes from SystemAudioTap.
    func feedPCM(_ data: Data) {
        let sampleCount = data.count / MemoryLayout<Float>.size
        guard sampleCount > 0 else { return }

        feedLock.lock()
        guard isActive, let cont = continuation, let targetFmt = targetFormat else {
            feedLock.unlock()
            return
        }
        let conv = converter
        feedLock.unlock()

        guard let srcBuffer = AVAudioPCMBuffer(
            pcmFormat: inputFormat,
            frameCapacity: AVAudioFrameCount(sampleCount)
        ) else { return }
        srcBuffer.frameLength = AVAudioFrameCount(sampleCount)

        data.withUnsafeBytes { raw in
            guard let srcPtr = raw.bindMemory(to: Float.self).baseAddress,
                  let dstPtr = srcBuffer.floatChannelData?[0] else { return }
            dstPtr.update(from: srcPtr, count: sampleCount)
        }

        let bufferToSend: AVAudioPCMBuffer
        if let conv {
            let ratio = targetFmt.sampleRate / inputFormat.sampleRate
            let outCapacity = max(1, AVAudioFrameCount(ceil(Double(sampleCount) * ratio)) + 16)
            guard let outBuffer = AVAudioPCMBuffer(pcmFormat: targetFmt, frameCapacity: outCapacity) else {
                return
            }
            var provided = false
            var convErr: NSError?
            conv.convert(to: outBuffer, error: &convErr) { _, outStatus in
                if provided {
                    outStatus.pointee = .noDataNow
                    return nil
                }
                provided = true
                outStatus.pointee = .haveData
                return srcBuffer
            }
            guard convErr == nil, outBuffer.frameLength > 0 else { return }
            bufferToSend = outBuffer
        } else {
            bufferToSend = srcBuffer
        }

        cont.yield(AnalyzerInput(buffer: bufferToSend))
    }

    func stop() async {
        feedLock.lock()
        isActive = false
        let cont = continuation
        continuation = nil
        converter = nil
        targetFormat = nil
        feedLock.unlock()

        cont?.finish()
        if let currentAnalyzer = analyzer {
            try? await currentAnalyzer.finalizeAndFinishThroughEndOfInput()
            analyzer = nil
        }
        if let task = resultTask {
            _ = await task.value
            resultTask = nil
        }
    }
}
