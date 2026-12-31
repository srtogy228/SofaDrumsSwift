import AVFoundation
import Combine
import Foundation
import SwiftUI

/// Главный менеджер состояния сессии SofaDrumsSwift (MVVM / @MainActor).
@MainActor
final class DrumSessionStore: ObservableObject {
    @Published var currentFrame: CGImage?
    @Published var totalHits: Int = 0
    @Published var targetHits: Int = 524
    @Published var elapsedSeconds: TimeInterval = 0
    @Published var recentEvents: [DrumHitEvent] = []
    @Published var lastVelocityPerZone: [DrumZoneID: Int] = [:]
    @Published var lastHitTimePerZone: [DrumZoneID: TimeInterval] = [:]
    @Published var zoneHistory: [DrumZoneID: [(TimeInterval, Int)]] = [:]
    @Published var lastActiveZone: DrumZoneID?

    @Published var presetName: String = "METAL"
    @Published var takeName: String = "TAKE 02"
    @Published var zoneRects: [DrumZoneID: CGRect] = [:]
    @Published var isCalibrating: Bool = false
    @Published var selectedCalibrationZone: DrumZoneID = .snare
    @Published var muteBuiltInAudio: Bool = false {
        didSet { audioEngine.muteBuiltInAudio = muteBuiltInAudio }
    }
    @Published var micThreshold: Double = 0.06 {
        didSet { audioEngine.transientThreshold = Float(micThreshold) }
    }
    @Published var statusText: String = "Запуск камеры и микрофона..."

    private let camera = CameraMotionEngine()
    private let audioEngine = DrumAudioEngine()
    private let midiOut = CoreMidiOut(portName: "SofaDrumsSwift Out")

    private var startUptime: TimeInterval = ProcessInfo.processInfo.systemUptime
    private var timer: Timer?
    private let cooldownLock = NSLock()
    private var lastZoneTriggerUptime: [DrumZoneID: TimeInterval] = [:]
    private let zoneCooldown: TimeInterval = 0.090
    private let calibrationStorageKey = "SofaDrumsSwift.zoneRects.v1"

    init() {
        for zone in DrumZoneID.allCases {
            lastVelocityPerZone[zone] = 0
            lastHitTimePerZone[zone] = -10.0
            zoneHistory[zone] = []
            zoneRects[zone] = zone.defaultRect
        }
        loadSavedZoneRects()
        camera.updateZoneRects(zoneRects)
    }

    func rect(for zone: DrumZoneID) -> CGRect {
        zoneRects[zone] ?? zone.defaultRect
    }

    /// Перемещает центр пэда в нормализованные координаты [0..1] и сохраняет калибровку.
    func moveZone(_ zone: DrumZoneID, normalizedCenter: CGPoint) {
        var r = rect(for: zone)
        let cx = max(r.width * 0.5, min(1.0 - r.width * 0.5, Double(normalizedCenter.x)))
        let cy = max(r.height * 0.5, min(1.0 - r.height * 0.5, Double(normalizedCenter.y)))
        r.origin.x = cx - r.width * 0.5
        r.origin.y = cy - r.height * 0.5
        zoneRects[zone] = r
        selectedCalibrationZone = zone
        camera.updateZoneRects(zoneRects)
        saveZoneRects()
    }

    /// Масштабирует размер выбранного пэда вокруг его центра и сохраняет калибровку.
    func scaleZone(_ zone: DrumZoneID, factor: Double) {
        var r = rect(for: zone)
        let cx = r.midX
        let cy = r.midY
        let newW = max(0.08, min(0.42, Double(r.width) * factor))
        let newH = max(0.07, min(0.36, Double(r.height) * factor))
        r = CGRect(
            x: max(0.0, min(1.0 - newW, Double(cx) - newW * 0.5)),
            y: max(0.0, min(1.0 - newH, Double(cy) - newH * 0.5)),
            width: newW,
            height: newH
        )
        zoneRects[zone] = r
        camera.updateZoneRects(zoneRects)
        saveZoneRects()
    }

    /// Сбрасывает все 9 зон к дефолтной раскладке.
    func resetZonePositions() {
        for zone in DrumZoneID.allCases {
            zoneRects[zone] = zone.defaultRect
        }
        camera.updateZoneRects(zoneRects)
        UserDefaults.standard.removeObject(forKey: calibrationStorageKey)
    }

    private func saveZoneRects() {
        var payload: [String: [Double]] = [:]
        for (zone, r) in zoneRects {
            payload[zone.rawValue] = [Double(r.origin.x), Double(r.origin.y), Double(r.width), Double(r.height)]
        }
        if let data = try? JSONEncoder().encode(payload) {
            UserDefaults.standard.set(data, forKey: calibrationStorageKey)
        }
    }

    private func loadSavedZoneRects() {
        guard let data = UserDefaults.standard.data(forKey: calibrationStorageKey),
              let payload = try? JSONDecoder().decode([String: [Double]].self, from: data) else {
            return
        }
        for zone in DrumZoneID.allCases {
            if let arr = payload[zone.rawValue], arr.count == 4 {
                zoneRects[zone] = CGRect(x: arr[0], y: arr[1], width: arr[2], height: arr[3])
            }
        }
    }

    func start() {
        startUptime = ProcessInfo.processInfo.systemUptime

        camera.onFrame = { [weak self] cgImage in
            Task { @MainActor [weak self] in
                self?.currentFrame = cgImage
            }
        }

        audioEngine.transientThreshold = Float(micThreshold)
        // Прямой триггер звука и CoreMIDI прямо в аудио-потоке (без ожидания MainActor / UI!)
        let camRef = camera
        let audioRef = audioEngine
        let midiRef = midiOut
        let cdLock = cooldownLock
        let cdSec = zoneCooldown
        let sessionStart = startUptime

        audioEngine.onPhysicalTransientRealtime = { [weak self] audioPeak in
            let uptime = ProcessInfo.processInfo.systemUptime
            guard let (zone, motionEnergy) = camRef.pickActiveZone(minEnergy: 0.008) else {
                return
            }

            cdLock.lock()
            let prev = self?.lastZoneTriggerUptime[zone] ?? -10.0
            if (uptime - prev) < cdSec {
                cdLock.unlock()
                return
            }
            self?.lastZoneTriggerUptime[zone] = uptime
            cdLock.unlock()

            let normAudio = Double(max(0, min(1, audioPeak)))
            let normMotion = min(1.0, motionEnergy / 0.25)
            let combined = 0.72 * normAudio + 0.28 * normMotion
            let velocity = max(1, min(127, Int(round(1.0 + pow(combined, 0.85) * 126.0))))

            // Мгновенный звук и MIDI (< 3 мс от физического контакта)
            audioRef.trigger(zone: zone, velocity: velocity)
            midiRef.sendHit(note: zone.midiNote, velocity: velocity)

            // Обновление HUD — асинхронно на MainActor
            let now = uptime - sessionStart
            Task { @MainActor [weak self] in
                self?.recordHitUI(zone: zone, velocity: velocity, now: now, source: "physical_rt")
            }
        }

        requestPermissionsAndStart()

        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 1.0 / 30.0, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.elapsedSeconds = ProcessInfo.processInfo.systemUptime - self.startUptime
            }
        }
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        camera.stop()
        audioEngine.stop()
    }

    func resetSession() {
        startUptime = ProcessInfo.processInfo.systemUptime
        elapsedSeconds = 0
        totalHits = 0
        recentEvents.removeAll()
        lastActiveZone = nil
        for zone in DrumZoneID.allCases {
            lastVelocityPerZone[zone] = 0
            lastHitTimePerZone[zone] = -10.0
            zoneHistory[zone] = []
        }
    }

    /// Ручной тест любой из 9 зон (клавиши 1..9 или клик по пэду).
    func triggerManualHit(zone: DrumZoneID, velocity: Int = 106) {
        let now = ProcessInfo.processInfo.systemUptime - startUptime
        emitHit(zone: zone, velocity: velocity, now: now, source: "manual")
    }

    private func requestPermissionsAndStart() {
        AVCaptureDevice.requestAccess(for: .video) { [weak self] camGranted in
            AVCaptureDevice.requestAccess(for: .audio) { [weak self] micGranted in
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    if camGranted { self.camera.start() }
                    self.audioEngine.start()
                    let camLabel = camGranted ? "CAM ON" : "CAM OFF"
                    let micLabel = (micGranted && self.audioEngine.isMicrophoneActive) ? "MIC ON" : "MIC OFF"
                    let bufLabel = String(format: "%.1fms", self.audioEngine.estimatedLatencyMs)
                    let midiLabel = self.midiOut.isReady ? "MIDI ON" : "MIDI OFF"
                    self.statusText = "\(camLabel) • \(micLabel) • \(bufLabel) • \(midiLabel)"
                }
            }
        }
    }

    private func emitHit(zone: DrumZoneID, velocity: Int, now: TimeInterval, source: String) {
        audioEngine.trigger(zone: zone, velocity: velocity)
        midiOut.sendHit(note: zone.midiNote, velocity: velocity)
        recordHitUI(zone: zone, velocity: velocity, now: now, source: source)
    }

    private func recordHitUI(zone: DrumZoneID, velocity: Int, now: TimeInterval, source: String) {
        let event = DrumHitEvent(timestamp: now, zone: zone, velocity: velocity, source: source)
        totalHits += 1
        lastActiveZone = zone
        lastVelocityPerZone[zone] = velocity
        lastHitTimePerZone[zone] = now

        recentEvents.append(event)
        if recentEvents.count > 160 {
            recentEvents.removeFirst(recentEvents.count - 160)
        }

        var hist = zoneHistory[zone] ?? []
        hist.append((now, velocity))
        if hist.count > 24 { hist.removeFirst(hist.count - 24) }
        zoneHistory[zone] = hist
    }
}
