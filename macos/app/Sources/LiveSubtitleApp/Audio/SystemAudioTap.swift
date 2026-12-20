import Foundation
import CoreAudio
import AudioToolbox
import Darwin

/// Captures system-wide audio via Core Audio Process Tap (macOS 14.2+),
/// downmixes to mono, resamples to 16000Hz Float32 PCM, and emits ~40ms chunks.
final class SystemAudioTap {
    typealias PCMCallback = (_ pcmData: Data, _ rms: Float) -> Void

    private let targetSampleRate: Double = 16000.0
    private let targetChunkSamples: Int = 640 // 40ms @ 16kHz

    private var tapID: AudioObjectID = kAudioObjectUnknown
    private var aggregateDeviceID: AudioObjectID = kAudioObjectUnknown
    private var ioProcID: AudioDeviceIOProcID?
    private var isRunning: Bool = false

    private let bufferLock = NSLock()
    private var monoOutBuffer: [Float] = []
    private var resamplePos: Double = 0.0
    private var lastSample: Float = 0.0
    private var inputSampleRate: Double = 48000.0
    private var inputChannels: Int = 2

    private var onPCM: PCMCallback?

    deinit {
        stop()
    }

    func start(onPCM: @escaping PCMCallback) throws {
        if ioProcID != nil { return }

        var excludedProcesses: [AudioObjectID] = []
        if let selfObj = translatePIDToProcessObject(getpid()) {
            excludedProcesses.append(selfObj)
        }

        let tapDesc = CATapDescription(stereoGlobalTapButExcludeProcesses: excludedProcesses)
        tapDesc.name = "LiveSubtitle System Audio Tap"
        tapDesc.isPrivate = true
        tapDesc.muteBehavior = .unmuted

        var createdTapID: AudioObjectID = kAudioObjectUnknown
        let tapStatus = AudioHardwareCreateProcessTap(tapDesc, &createdTapID)
        guard tapStatus == noErr, createdTapID != kAudioObjectUnknown else {
            throw NSError(
                domain: "SystemAudioTap",
                code: Int(tapStatus),
                userInfo: [
                    NSLocalizedDescriptionKey: "创建系统音频 Tap 失败 (OSStatus=\(tapStatus))。请在「系统设置 → 隐私与安全性 → 录屏与系统录音」中允许实时字幕捕获系统音频。"
                ]
            )
        }
        self.tapID = createdTapID

        let tapUID = tapDesc.uuid.uuidString
        let aggUID = "com.local.LiveSubtitle.agg.\(UUID().uuidString)"
        let aggDesc: [String: Any] = [
            kAudioAggregateDeviceNameKey: "LiveSubtitle Tap Device",
            kAudioAggregateDeviceUIDKey: aggUID,
            kAudioAggregateDeviceIsPrivateKey: true,
            kAudioAggregateDeviceIsStackedKey: false,
            kAudioAggregateDeviceTapAutoStartKey: true,
            kAudioAggregateDeviceTapListKey: [
                [
                    kAudioSubTapUIDKey: tapUID,
                    kAudioSubTapDriftCompensationKey: true
                ]
            ]
        ]

        var createdAggID: AudioObjectID = kAudioObjectUnknown
        let aggStatus = AudioHardwareCreateAggregateDevice(aggDesc as CFDictionary, &createdAggID)
        guard aggStatus == noErr, createdAggID != kAudioObjectUnknown else {
            cleanupTapOnly()
            throw NSError(
                domain: "SystemAudioTap",
                code: Int(aggStatus),
                userInfo: [NSLocalizedDescriptionKey: "创建聚合音频设备失败 (OSStatus=\(aggStatus))"]
            )
        }
        self.aggregateDeviceID = createdAggID

        if let fmt = readInputStreamFormat(deviceID: createdAggID) {
            self.inputSampleRate = fmt.mSampleRate > 0 ? fmt.mSampleRate : 48000.0
            self.inputChannels = max(1, Int(fmt.mChannelsPerFrame))
        } else {
            self.inputSampleRate = readNominalSampleRate(deviceID: createdAggID) ?? 48000.0
            self.inputChannels = 2
        }

        bufferLock.lock()
        monoOutBuffer.removeAll(keepingCapacity: true)
        resamplePos = 0.0
        lastSample = 0.0
        bufferLock.unlock()

        var procID: AudioDeviceIOProcID?
        let queue = DispatchQueue(label: "com.local.LiveSubtitle.audiotap", qos: .userInteractive)
        let procStatus = AudioDeviceCreateIOProcIDWithBlock(&procID, createdAggID, queue) { [weak self] _, inInputData, _, _, _ in
            self?.handleInputBufferList(inInputData)
        }
        guard procStatus == noErr, let validProcID = procID else {
            stop()
            throw NSError(
                domain: "SystemAudioTap",
                code: Int(procStatus),
                userInfo: [NSLocalizedDescriptionKey: "注册音频 IOProc 失败 (OSStatus=\(procStatus))"]
            )
        }
        self.ioProcID = validProcID

        let startStatus = AudioDeviceStart(createdAggID, validProcID)
        guard startStatus == noErr else {
            stop()
            throw NSError(
                domain: "SystemAudioTap",
                code: Int(startStatus),
                userInfo: [NSLocalizedDescriptionKey: "启动音频捕获失败 (OSStatus=\(startStatus))"]
            )
        }

        bufferLock.lock()
        self.onPCM = onPCM
        isRunning = true
        bufferLock.unlock()
    }

    func stop() {
        let aggID = aggregateDeviceID
        let procID = ioProcID
        let currentTapID = tapID

        bufferLock.lock()
        isRunning = false
        onPCM = nil
        bufferLock.unlock()
        ioProcID = nil
        aggregateDeviceID = kAudioObjectUnknown
        tapID = kAudioObjectUnknown

        if aggID != kAudioObjectUnknown {
            if let procID {
                AudioDeviceStop(aggID, procID)
                AudioDeviceDestroyIOProcID(aggID, procID)
            }
            AudioHardwareDestroyAggregateDevice(aggID)
        }
        if currentTapID != kAudioObjectUnknown {
            AudioHardwareDestroyProcessTap(currentTapID)
        }

        bufferLock.lock()
        monoOutBuffer.removeAll(keepingCapacity: false)
        resamplePos = 0.0
        lastSample = 0.0
        bufferLock.unlock()
    }

    private func cleanupTapOnly() {
        if tapID != kAudioObjectUnknown {
            AudioHardwareDestroyProcessTap(tapID)
            tapID = kAudioObjectUnknown
        }
    }

    private func handleInputBufferList(_ inInputData: UnsafePointer<AudioBufferList>) {
        bufferLock.lock()
        let running = isRunning
        bufferLock.unlock()
        guard running else { return }
        let abl = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: inInputData))
        guard !abl.isEmpty else { return }

        var monoInput: [Float] = []

        if abl.count == 1 {
            let buf = abl[0]
            guard let rawPtr = buf.mData, buf.mDataByteSize > 0 else { return }
            let channels = max(1, Int(buf.mNumberChannels))
            let totalFloats = Int(buf.mDataByteSize) / MemoryLayout<Float>.size
            let frameCount = totalFloats / channels
            guard frameCount > 0 else { return }

            let ptr = rawPtr.assumingMemoryBound(to: Float.self)
            monoInput.reserveCapacity(frameCount)
            if channels == 1 {
                for i in 0..<frameCount {
                    monoInput.append(ptr[i])
                }
            } else {
                let scale = 1.0 / Float(channels)
                for f in 0..<frameCount {
                    var sum: Float = 0
                    let base = f * channels
                    for c in 0..<channels {
                        sum += ptr[base + c]
                    }
                    monoInput.append(sum * scale)
                }
            }
        } else {
            // Non-interleaved buffers (one buffer per channel)
            guard let firstData = abl[0].mData, abl[0].mDataByteSize > 0 else { return }
            let frameCount = Int(abl[0].mDataByteSize) / MemoryLayout<Float>.size
            guard frameCount > 0 else { return }
            let channelCount = abl.count
            let scale = 1.0 / Float(channelCount)
            monoInput = Array(repeating: 0, count: frameCount)
            for c in 0..<channelCount {
                guard let chPtr = abl[c].mData?.assumingMemoryBound(to: Float.self) else { continue }
                let chFrames = min(frameCount, Int(abl[c].mDataByteSize) / MemoryLayout<Float>.size)
                for f in 0..<chFrames {
                    monoInput[f] += chPtr[f] * scale
                }
            }
            _ = firstData
        }

        guard !monoInput.isEmpty else { return }

        // Linear resample from inputSampleRate -> 16000Hz
        let ratio = inputSampleRate / targetSampleRate
        var chunksToEmit: [(Data, Float)] = []

        bufferLock.lock()
        guard isRunning else { bufferLock.unlock(); return }
        if abs(ratio - 1.0) < 0.0001 {
            monoOutBuffer.append(contentsOf: monoInput)
        } else {
            let count = monoInput.count
            while resamplePos < Double(count) {
                let idx = Int(floor(resamplePos))
                let frac = Float(resamplePos - Double(idx))
                let s0: Float = idx < 0 ? lastSample : monoInput[idx]
                let s1: Float = (idx + 1 < count) ? monoInput[idx + 1] : monoInput[count - 1]
                monoOutBuffer.append(s0 + (s1 - s0) * frac)
                resamplePos += ratio
            }
            resamplePos -= Double(count)
            lastSample = monoInput[count - 1]
        }

        while monoOutBuffer.count >= targetChunkSamples {
            let slice = Array(monoOutBuffer.prefix(targetChunkSamples))
            monoOutBuffer.removeFirst(targetChunkSamples)

            var sumSq: Float = 0
            for v in slice {
                sumSq += v * v
            }
            let rms = sqrt(sumSq / Float(slice.count))
            let data = slice.withUnsafeBytes { Data($0) }
            chunksToEmit.append((data, rms))
        }
        let callback = onPCM
        bufferLock.unlock()

        if let callback {
            for (data, rms) in chunksToEmit {
                callback(data, rms)
            }
        }
    }

    private func translatePIDToProcessObject(_ pid: pid_t) -> AudioObjectID? {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyTranslatePIDToProcessObject,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var pidValue = pid
        var processObj: AudioObjectID = kAudioObjectUnknown
        var outSize = UInt32(MemoryLayout<AudioObjectID>.size)
        let status = AudioObjectGetPropertyData(
            AudioObjectID(kAudioObjectSystemObject),
            &address,
            UInt32(MemoryLayout<pid_t>.size),
            &pidValue,
            &outSize,
            &processObj
        )
        if status == noErr && processObj != kAudioObjectUnknown {
            return processObj
        }
        return nil
    }

    private func readNominalSampleRate(deviceID: AudioObjectID) -> Double? {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyNominalSampleRate,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var rate: Float64 = 0
        var size = UInt32(MemoryLayout<Float64>.size)
        let status = AudioObjectGetPropertyData(deviceID, &address, 0, nil, &size, &rate)
        return (status == noErr && rate > 0) ? rate : nil
    }

    private func readInputStreamFormat(deviceID: AudioObjectID) -> AudioStreamBasicDescription? {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyStreamFormat,
            mScope: kAudioDevicePropertyScopeInput,
            mElement: kAudioObjectPropertyElementMain
        )
        var asbd = AudioStreamBasicDescription()
        var size = UInt32(MemoryLayout<AudioStreamBasicDescription>.size)
        let status = AudioObjectGetPropertyData(deviceID, &address, 0, nil, &size, &asbd)
        return status == noErr ? asbd : nil
    }

    /// Standalone CLI diagnostic runner for `--test-tap`.
    static func runDiagnostic(seconds: Int = 5) -> Int32 {
        print("[test-tap] Starting Core Audio Process Tap for \(seconds)s...")
        let tap = SystemAudioTap()
        var chunkCount = 0
        var maxRMS: Float = 0

        do {
            try tap.start { data, rms in
                chunkCount += 1
                if rms > maxRMS { maxRMS = rms }
                if chunkCount % 25 == 0 {
                    let samples = data.count / MemoryLayout<Float>.size
                    print(String(format: "[test-tap] chunks=%d samples=%d rms=%.5f max_rms=%.5f", chunkCount, samples, rms, maxRMS))
                }
            }
            print("[test-tap] Tap active (inputRate=\(tap.inputSampleRate)Hz, inputChannels=\(tap.inputChannels)). Play audio now...")
            Thread.sleep(forTimeInterval: TimeInterval(seconds))
            tap.stop()
            print(String(format: "[test-tap] Finished. total_chunks=%d max_rms=%.5f", chunkCount, maxRMS))
            return 0
        } catch {
            fputs("[test-tap] Error: \(error.localizedDescription)\n", stderr)
            return 1
        }
    }
}
