import AVFoundation
import Foundation

/// Низколатентный аудиодвижок на AVAudioEngine:
/// 1) Полифонический синтез и воспроизведение 9 барабанных зон.
/// 2) Захват микрофона MacBook и детектор физических ударов (транзиентов).
final class DrumAudioEngine {
    private let engine = AVAudioEngine()
    private var playerPool: [AVAudioPlayerNode] = []
    private var poolCursor = 0
    private var buffers: [DrumZoneID: AVAudioPCMBuffer] = [:]
    private let sampleRate: Double = 44100.0

    var muteBuiltInAudio = false
    var transientThreshold: Float = 0.06
    var onPhysicalTransient: ((Float) -> Void)?

    private var noiseFloor: Float = 0.008
    private var prevRMS: Float = 0.0
    private var lastTriggerTime: TimeInterval = 0
    private let refractorySeconds: TimeInterval = 0.048
    private let lock = NSLock()

    private(set) var isMicrophoneActive = false
    private(set) var isAudioOutputActive = false

    init() {
        setupPlaybackNodes()
        synthesizeAllBuffers()
    }

    private func setupPlaybackNodes() {
        let format = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 1)!
        for _ in 0..<16 {
            let node = AVAudioPlayerNode()
            engine.attach(node)
            engine.connect(node, to: engine.mainMixerNode, format: format)
            playerPool.append(node)
        }
        engine.mainMixerNode.outputVolume = 0.92
    }

    func start() {
        installMicrophoneTapIfAuthorized()
        do {
            try engine.start()
            isAudioOutputActive = true
        } catch {
            isAudioOutputActive = false
        }
    }

    func stop() {
        if isMicrophoneActive {
            engine.inputNode.removeTap(onBus: 0)
            isMicrophoneActive = false
        }
        engine.stop()
        isAudioOutputActive = false
    }

    private func installMicrophoneTapIfAuthorized() {
        let inputNode = engine.inputNode
        let inputFormat = inputNode.outputFormat(forBus: 0)
        guard inputFormat.sampleRate > 0 && inputFormat.channelCount > 0 else {
            isMicrophoneActive = false
            return
        }

        inputNode.removeTap(onBus: 0)
        inputNode.installTap(onBus: 0, bufferSize: 256, format: inputFormat) { [weak self] buffer, _ in
            self?.processMicBuffer(buffer)
        }
        isMicrophoneActive = true
    }

    private func processMicBuffer(_ buffer: AVAudioPCMBuffer) {
        guard let channelData = buffer.floatChannelData?[0] else { return }
        let frameCount = Int(buffer.frameLength)
        guard frameCount > 0 else { return }

        var sumSq: Float = 0
        var peak: Float = 0
        for i in 0..<frameCount {
            let s = channelData[i]
            sumSq += s * s
            let a = abs(s)
            if a > peak { peak = a }
        }
        let rms = sqrt(sumSq / Float(frameCount))
        let now = ProcessInfo.processInfo.systemUptime

        lock.lock()
        let flux = max(0, rms - prevRMS)
        prevRMS = rms
        if rms < transientThreshold {
            noiseFloor = 0.92 * noiseFloor + 0.08 * rms
        }
        let aboveAbs = peak >= transientThreshold || rms >= transientThreshold * 0.65
        let aboveFloor = rms >= max(noiseFloor * 2.2, 0.015)
        let rising = flux >= transientThreshold * 0.22
        let cooldownOK = (now - lastTriggerTime) >= refractorySeconds

        var triggeredPeak: Float?
        if aboveAbs && aboveFloor && rising && cooldownOK {
            lastTriggerTime = now
            triggeredPeak = min(1.0, peak)
        }
        lock.unlock()

        if let hitPeak = triggeredPeak {
            onPhysicalTransient?(hitPeak)
        }
    }

    /// Мгновенно воспроизводит барабан с учётом MIDI velocity (1..127).
    func trigger(zone: DrumZoneID, velocity: Int) {
        guard !muteBuiltInAudio, isAudioOutputActive, let buffer = buffers[zone] else { return }
        let vel = Float(max(1, min(127, velocity))) / 127.0
        let gain = 0.22 + 0.78 * vel

        lock.lock()
        let node = playerPool[poolCursor]
        poolCursor = (poolCursor + 1) % playerPool.count
        lock.unlock()

        node.volume = gain
        if node.isPlaying { node.stop() }
        node.scheduleBuffer(buffer, at: nil, options: .interrupts, completionHandler: nil)
        node.play()
    }

    // MARK: - Процедурный синтез 9 барабанных буферов в памяти

    private func synthesizeAllBuffers() {
        let format = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 1)!
        for zone in DrumZoneID.allCases {
            let samples = synthesizeSamples(for: zone)
            guard let buf = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(samples.count)) else {
                continue
            }
            buf.frameLength = AVAudioFrameCount(samples.count)
            if let dst = buf.floatChannelData?[0] {
                for i in 0..<samples.count {
                    dst[i] = samples[i]
                }
            }
            buffers[zone] = buf
        }
    }

    private func synthesizeSamples(for zone: DrumZoneID) -> [Float] {
        let sr = sampleRate
        switch zone {
        case .leftKick:
            return synthKick(count: Int(sr * 0.28), baseHz: 46.0)
        case .rightKick:
            return synthKick(count: Int(sr * 0.28), baseHz: 51.0)
        case .snare:
            return synthSnare(count: Int(sr * 0.24))
        case .rackTom:
            return synthTom(count: Int(sr * 0.30), startHz: 188.0, endHz: 108.0)
        case .floorTom:
            return synthTom(count: Int(sr * 0.36), startHz: 118.0, endHz: 66.0)
        case .hiHat:
            return synthCymbal(count: Int(sr * 0.12), decay: 28.0, bells: [3150.0, 4720.0])
        case .ride:
            return synthCymbal(count: Int(sr * 0.44), decay: 6.5, bells: [540.0, 860.0, 1340.0])
        case .crash1:
            return synthCymbal(count: Int(sr * 0.54), decay: 4.5, bells: [410.0, 690.0, 1120.0])
        case .crash2:
            return synthCymbal(count: Int(sr * 0.54), decay: 4.8, bells: [465.0, 780.0, 1290.0])
        }
    }

    private func synthKick(count: Int, baseHz: Double) -> [Float] {
        var out = [Float](repeating: 0, count: count)
        var phase = 0.0
        for i in 0..<count {
            let t = Double(i) / sampleRate
            let freq = baseHz + 135.0 * exp(-t * 36.0)
            phase += 2.0 * .pi * freq / sampleRate
            let body = sin(phase) * exp(-t * 9.2)
            let click = (Double.random(in: -1...1) * 0.35 + sin(2.0 * .pi * 1750.0 * t)) * exp(-t * 140.0)
            out[i] = Float(max(-1.0, min(1.0, body * 0.92 + click * 0.25)))
        }
        return out
    }

    private func synthSnare(count: Int) -> [Float] {
        var out = [Float](repeating: 0, count: count)
        var phase = 0.0
        var prevNoise = 0.0
        for i in 0..<count {
            let t = Double(i) / sampleRate
            let freq = 175.0 + 48.0 * exp(-t * 50.0)
            phase += 2.0 * .pi * freq / sampleRate
            let body = sin(phase) * exp(-t * 17.5)
            let raw = Double.random(in: -1...1)
            let hp = raw - 0.65 * prevNoise
            prevNoise = raw
            let wires = hp * exp(-t * 13.5)
            out[i] = Float(max(-1.0, min(1.0, body * 0.55 + wires * 0.68)))
        }
        return out
    }

    private func synthTom(count: Int, startHz: Double, endHz: Double) -> [Float] {
        var out = [Float](repeating: 0, count: count)
        var phase = 0.0
        for i in 0..<count {
            let t = Double(i) / sampleRate
            let freq = endHz + (startHz - endHz) * exp(-t * 16.0)
            phase += 2.0 * .pi * freq / sampleRate
            let body = sin(phase) * exp(-t * 7.4)
            let attack = Double.random(in: -1...1) * 0.16 * exp(-t * 95.0)
            out[i] = Float(max(-1.0, min(1.0, body * 0.90 + attack)))
        }
        return out
    }

    private func synthCymbal(count: Int, decay: Double, bells: [Double]) -> [Float] {
        var out = [Float](repeating: 0, count: count)
        var prev = 0.0
        for i in 0..<count {
            let t = Double(i) / sampleRate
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
