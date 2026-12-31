import AVFoundation
import AudioToolbox
import CoreAudio
import Foundation

/// Двухдвижковый сверхнизколатентный аудиодвижок:
/// 1) outputEngine (AVAudioSourceNode) — независимый вывод без Aggregate Device (~2.7 мс).
/// 2) inputEngine (AVAudioSinkNode) — независимый захват микрофона для мгновенного детектора удара.
final class DrumAudioEngine {
    private struct ActiveVoice {
        let zoneIndex: Int
        var cursor: Int
        let gain: Float
    }

    private let outputEngine = AVAudioEngine()
    private let inputEngine = AVAudioEngine()
    private var sourceNode: AVAudioSourceNode?
    private var sinkNode: AVAudioSinkNode?

    private var sampleTables: [[Float]] = []
    private var activeVoices: [ActiveVoice] = []
    private let voiceLock = NSLock()
    private let maxVoices = 24

    private var renderSampleRate: Double = 44100.0

    var muteBuiltInAudio = false
    var transientThreshold: Float = 0.055
    /// Вызывается прямо в real-time аудио-потоке микрофона при физическом стуке.
    var onPhysicalTransientRealtime: ((Float) -> Void)?

    private var noiseFloor: Float = 0.008
    private var prevRMS: Float = 0.0
    private var lastTriggerTime: TimeInterval = 0
    private var lastSpeakerOutputTime: TimeInterval = 0
    private let refractorySeconds: TimeInterval = 0.055
    private let speakerEchoGuardSeconds: TimeInterval = 0.095
    private let micLock = NSLock()

    private(set) var isMicrophoneActive = false
    private(set) var isAudioOutputActive = false
    private(set) var estimatedLatencyMs: Double = 3.0

    init() {
        let hwRate = outputEngine.outputNode.outputFormat(forBus: 0).sampleRate
        renderSampleRate = hwRate > 0 ? hwRate : 44100.0
        synthesizeAllBuffers(sampleRate: renderSampleRate)
        setupOutputGraph()
    }

    private func setupOutputGraph() {
        let outFormat = AVAudioFormat(standardFormatWithSampleRate: renderSampleRate, channels: 1)!

        let src = AVAudioSourceNode(format: outFormat) { [weak self] _, _, frameCount, audioBufferList -> OSStatus in
            guard let self else { return noErr }
            let abl = UnsafeMutableAudioBufferListPointer(audioBufferList)
            guard let outBuf = abl[0].mData?.assumingMemoryBound(to: Float.self) else { return noErr }
            let nFrames = Int(frameCount)

            for i in 0..<nFrames { outBuf[i] = 0 }
            if self.muteBuiltInAudio { return noErr }

            self.voiceLock.lock()
            var idx = 0
            while idx < self.activeVoices.count {
                var voice = self.activeVoices[idx]
                let table = self.sampleTables[voice.zoneIndex]
                let remaining = table.count - voice.cursor
                let count = min(nFrames, remaining)
                if count > 0 {
                    let gain = voice.gain
                    let start = voice.cursor
                    for i in 0..<count {
                        outBuf[i] += table[start + i] * gain
                    }
                    voice.cursor += count
                }
                if voice.cursor >= table.count {
                    self.activeVoices.remove(at: idx)
                } else {
                    self.activeVoices[idx] = voice
                    idx += 1
                }
            }
            self.voiceLock.unlock()

            for i in 0..<nFrames {
                outBuf[i] = tanhf(outBuf[i])
            }
            return noErr
        }
        sourceNode = src
        outputEngine.attach(src)
        outputEngine.connect(src, to: outputEngine.mainMixerNode, format: outFormat)
        outputEngine.mainMixerNode.outputVolume = 0.95
    }

    private func setDeviceBufferSize(audioUnit: AudioUnit?, frames: UInt32) -> UInt32 {
        guard let audioUnit else { return frames }
        var deviceID = AudioDeviceID(0)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        let status = AudioUnitGetProperty(
            audioUnit,
            kAudioOutputUnitProperty_CurrentDevice,
            kAudioUnitScope_Global,
            0,
            &deviceID,
            &size
        )
        guard status == noErr && deviceID != 0 else { return frames }

        var targetFrames = frames
        var propAddr = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyBufferFrameSize,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        AudioObjectSetPropertyData(
            deviceID,
            &propAddr,
            0,
            nil,
            UInt32(MemoryLayout<UInt32>.size),
            &targetFrames
        )

        // Читаем фактический размер буфера, который принял CoreAudio
        var actualFrames = frames
        var actualSize = UInt32(MemoryLayout<UInt32>.size)
        AudioObjectGetPropertyData(deviceID, &propAddr, 0, nil, &actualSize, &actualFrames)
        return actualFrames
    }

    private func startInputEngine() {
        let inputNode = inputEngine.inputNode
        let inputFormat = inputNode.outputFormat(forBus: 0)
        guard inputFormat.sampleRate > 0 && inputFormat.channelCount > 0 else {
            isMicrophoneActive = false
            return
        }

        if let existing = sinkNode {
            inputEngine.detach(existing)
            sinkNode = nil
        }

        let sink = AVAudioSinkNode { [weak self] _, frameCount, audioBufferList -> OSStatus in
            guard let self else { return noErr }
            let abl = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: audioBufferList))
            guard let data = abl[0].mData?.assumingMemoryBound(to: Float.self) else { return noErr }
            self.processMicFrames(data, count: Int(frameCount))
            return noErr
        }
        sinkNode = sink
        inputEngine.attach(sink)
        inputEngine.connect(inputNode, to: sink, format: inputFormat)

        _ = setDeviceBufferSize(audioUnit: inputNode.audioUnit, frames: 64)
        inputEngine.prepare()
        do {
            try inputEngine.start()
            isMicrophoneActive = true
        } catch {
            isMicrophoneActive = false
        }
    }

    func start() {
        // 1. Запускаем полностью независимый вывод звука (без Aggregate Device)
        let actualOutFrames = setDeviceBufferSize(audioUnit: outputEngine.outputNode.audioUnit, frames: 128)
        estimatedLatencyMs = (Double(actualOutFrames) / renderSampleRate) * 1000.0
        outputEngine.prepare()
        do {
            try outputEngine.start()
            isAudioOutputActive = true
        } catch {
            isAudioOutputActive = false
        }

        // 2. Запускаем независимый захват микрофона
        startInputEngine()
    }

    func stop() {
        inputEngine.stop()
        outputEngine.stop()
        voiceLock.lock()
        activeVoices.removeAll()
        voiceLock.unlock()
        isAudioOutputActive = false
        isMicrophoneActive = false
    }

    private func processMicFrames(_ samples: UnsafePointer<Float>, count: Int) {
        guard count > 0 else { return }
        var sumSq: Float = 0
        var peak: Float = 0
        for i in 0..<count {
            let s = samples[i]
            sumSq += s * s
            let a = abs(s)
            if a > peak { peak = a }
        }
        let rms = sqrtf(sumSq / Float(count))
        let now = ProcessInfo.processInfo.systemUptime

        micLock.lock()
        let flux = max(0, rms - prevRMS)
        prevRMS = rms
        if rms < transientThreshold {
            noiseFloor = 0.92 * noiseFloor + 0.08 * rms
        }

        // Если динамики Mac только что сыграли барабан, временно повышаем порог против эха
        let inEchoWindow = (!muteBuiltInAudio) && ((now - lastSpeakerOutputTime) < speakerEchoGuardSeconds)
        let effectiveThreshold = inEchoWindow ? max(transientThreshold * 2.6, 0.24) : transientThreshold

        let aboveAbs = peak >= effectiveThreshold || rms >= effectiveThreshold * 0.65
        let aboveFloor = rms >= max(noiseFloor * 2.0, 0.012)
        let rising = flux >= effectiveThreshold * 0.18
        let cooldownOK = (now - lastTriggerTime) >= refractorySeconds

        var triggeredPeak: Float?
        if aboveAbs && aboveFloor && rising && cooldownOK {
            lastTriggerTime = now
            triggeredPeak = min(1.0, peak)
        }
        micLock.unlock()

        if let hitPeak = triggeredPeak {
            onPhysicalTransientRealtime?(hitPeak)
        }
    }

    /// Мгновенно запускает барабан в real-time микшере (0 мс задержки планировщика).
    func trigger(zone: DrumZoneID, velocity: Int) {
        guard !muteBuiltInAudio, isAudioOutputActive,
              let zoneIdx = DrumZoneID.allCases.firstIndex(of: zone) else { return }
        let vel = Float(max(1, min(127, velocity))) / 127.0
        let gain = 0.22 + 0.78 * vel

        micLock.lock()
        lastSpeakerOutputTime = ProcessInfo.processInfo.systemUptime
        micLock.unlock()

        voiceLock.lock()
        if activeVoices.count >= maxVoices {
            activeVoices.removeFirst()
        }
        activeVoices.append(ActiveVoice(zoneIndex: zoneIdx, cursor: 0, gain: gain))
        voiceLock.unlock()
    }

    // MARK: - Процедурный синтез 9 барабанных таблиц под частоту CoreAudio

    private func synthesizeAllBuffers(sampleRate sr: Double) {
        sampleTables = DrumZoneID.allCases.map { zone in
            synthesizeSamples(for: zone, sr: sr)
        }
    }

    private func synthesizeSamples(for zone: DrumZoneID, sr: Double) -> [Float] {
        switch zone {
        case .leftKick:
            return synthKick(count: Int(sr * 0.28), sr: sr, baseHz: 46.0)
        case .rightKick:
            return synthKick(count: Int(sr * 0.28), sr: sr, baseHz: 51.0)
        case .snare:
            return synthSnare(count: Int(sr * 0.24), sr: sr)
        case .rackTom:
            return synthTom(count: Int(sr * 0.30), sr: sr, startHz: 188.0, endHz: 108.0)
        case .floorTom:
            return synthTom(count: Int(sr * 0.36), sr: sr, startHz: 118.0, endHz: 66.0)
        case .hiHat:
            return synthCymbal(count: Int(sr * 0.12), sr: sr, decay: 28.0, bells: [3150.0, 4720.0])
        case .ride:
            return synthCymbal(count: Int(sr * 0.44), sr: sr, decay: 6.5, bells: [540.0, 860.0, 1340.0])
        case .crash1:
            return synthCymbal(count: Int(sr * 0.54), sr: sr, decay: 4.5, bells: [410.0, 690.0, 1120.0])
        case .crash2:
            return synthCymbal(count: Int(sr * 0.54), sr: sr, decay: 4.8, bells: [465.0, 780.0, 1290.0])
        }
    }

    private func synthKick(count: Int, sr: Double, baseHz: Double) -> [Float] {
        var out = [Float](repeating: 0, count: count)
        var phase = 0.0
        for i in 0..<count {
            let t = Double(i) / sr
            let freq = baseHz + 135.0 * exp(-t * 36.0)
            phase += 2.0 * .pi * freq / sr
            let body = sin(phase) * exp(-t * 9.2)
            let click = (Double.random(in: -1...1) * 0.35 + sin(2.0 * .pi * 1750.0 * t)) * exp(-t * 140.0)
            out[i] = Float(max(-1.0, min(1.0, body * 0.92 + click * 0.25)))
        }
        return out
    }

    private func synthSnare(count: Int, sr: Double) -> [Float] {
        var out = [Float](repeating: 0, count: count)
        var phase = 0.0
        var prevNoise = 0.0
        for i in 0..<count {
            let t = Double(i) / sr
            let freq = 175.0 + 48.0 * exp(-t * 50.0)
            phase += 2.0 * .pi * freq / sr
            let body = sin(phase) * exp(-t * 17.5)
            let raw = Double.random(in: -1...1)
            let hp = raw - 0.65 * prevNoise
            prevNoise = raw
            let wires = hp * exp(-t * 13.5)
            out[i] = Float(max(-1.0, min(1.0, body * 0.55 + wires * 0.68)))
        }
        return out
    }

    private func synthTom(count: Int, sr: Double, startHz: Double, endHz: Double) -> [Float] {
        var out = [Float](repeating: 0, count: count)
        var phase = 0.0
        for i in 0..<count {
            let t = Double(i) / sr
            let freq = endHz + (startHz - endHz) * exp(-t * 16.0)
            phase += 2.0 * .pi * freq / sr
            let body = sin(phase) * exp(-t * 7.4)
            let attack = Double.random(in: -1...1) * 0.16 * exp(-t * 95.0)
            out[i] = Float(max(-1.0, min(1.0, body * 0.90 + attack)))
        }
        return out
    }

    private func synthCymbal(count: Int, sr: Double, decay: Double, bells: [Double]) -> [Float] {
        var out = [Float](repeating: 0, count: count)
        var prev = 0.0
        for i in 0..<count {
            let t = Double(i) / sr
            let raw = Double.random(in: -1...1)
            let hp = raw - 0.85 * prev
            prev = raw
            var metallic = 0.0
            for f in bells { metallic += sin(2.0 * .pi * f * t) }
            metallic /= Double(bells.count)
            let env = exp(-t * decay)
            out[i] = Float(max(-1.0, min(1.0, (hp * 0.62 + metallic * 0.28) * env)))
        }
        return out
    }
}
