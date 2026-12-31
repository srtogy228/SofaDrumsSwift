import AVFoundation
import CoreImage
import Foundation

/// Захват камеры MacBook через AVFoundation + быстрая карта локального движения по 9 зонам.
final class CameraMotionEngine: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate {
    private let session = AVCaptureSession()
    private let queue = DispatchQueue(label: "com.srtogy228.sofadrums.camera", qos: .userInteractive)
    private let ciContext = CIContext(options: [.useSoftwareRenderer: false])

    private let gridW = 160
    private let gridH = 90
    private var prevLuma: [UInt8] = []
    private var zoneEnergies: [DrumZoneID: Double] = [:]
    private var lastKnownZone: DrumZoneID?
    private var lastKnownZoneUptime: TimeInterval = 0
    private let energyLock = NSLock()
    private let previewQueue = DispatchQueue(label: "com.srtogy228.sofadrums.preview", qos: .userInitiated)
    private var isRenderingPreview = false

    private var zoneRects: [DrumZoneID: CGRect] = Dictionary(
        uniqueKeysWithValues: DrumZoneID.allCases.map { ($0, $0.defaultRect) }
    )
    private let rectsLock = NSLock()

    var onFrame: ((CGImage) -> Void)?
    private(set) var isCameraRunning = false

    func updateZoneRects(_ rects: [DrumZoneID: CGRect]) {
        rectsLock.lock()
        zoneRects = rects
        rectsLock.unlock()
    }

    func start() {
        queue.async { [weak self] in
            self?.configureAndStartSession()
        }
    }

    func stop() {
        queue.async { [weak self] in
            guard let self else { return }
            if self.session.isRunning {
                self.session.stopRunning()
            }
            self.isCameraRunning = false
        }
    }

    /// Возвращает зону с максимальным движением (или последнюю активную зону за 400 мс, чтобы не пропускать первый стук).
    func pickActiveZone(minEnergy: Double = 0.008) -> (DrumZoneID, Double)? {
        let now = ProcessInfo.processInfo.systemUptime
        energyLock.lock()
        let snapshot = zoneEnergies
        let cachedZone = lastKnownZone
        let cachedAge = now - lastKnownZoneUptime
        energyLock.unlock()

        var bestZone: DrumZoneID?
        var bestVal = minEnergy
        for (zone, val) in snapshot where val > bestVal {
            bestVal = val
            bestZone = zone
        }
        if let z = bestZone {
            return (z, bestVal)
        }
        if let cz = cachedZone, cachedAge <= 0.40 {
            return (cz, minEnergy)
        }
        return nil
    }

    private func configureAndStartSession() {
        guard !session.isRunning else { return }
        session.beginConfiguration()
        session.sessionPreset = .hd1280x720

        guard let device = AVCaptureDevice.default(for: .video),
              let input = try? AVCaptureDeviceInput(device: device),
              session.canAddInput(input) else {
            session.commitConfiguration()
            return
        }
        session.addInput(input)

        let output = AVCaptureVideoDataOutput()
        output.videoSettings = [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA
        ]
        output.alwaysDiscardsLateVideoFrames = true
        output.setSampleBufferDelegate(self, queue: queue)

        if session.canAddOutput(output) {
            session.addOutput(output)
        }
        session.commitConfiguration()
        session.startRunning()
        isCameraRunning = session.isRunning
    }

    func captureOutput(
        _ output: AVCaptureOutput,
        didOutput sampleBuffer: CMSampleBuffer,
        from connection: AVCaptureConnection
    ) {
        guard let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }

        // 1. Сначала мгновенно обновляем карту движения (< 0.3 мс, не блокируется рендером превью!)
        updateMotionGrid(from: pixelBuffer)

        // 2. Рендер CGImage для SwiftUI выносим в отдельную очередь (если занята — кадр превью пропускаем, а движение уже учтено)
        if !isRenderingPreview {
            isRenderingPreview = true
            let ciImage = CIImage(cvPixelBuffer: pixelBuffer).oriented(.upMirrored)
            previewQueue.async { [weak self] in
                guard let self else { return }
                if let cgImage = self.ciContext.createCGImage(ciImage, from: ciImage.extent) {
                    self.onFrame?(cgImage)
                }
                self.queue.async { [weak self] in
                    self?.isRenderingPreview = false
                }
            }
        }
    }

    private func updateMotionGrid(from pixelBuffer: CVPixelBuffer) {
        CVPixelBufferLockBaseAddress(pixelBuffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(pixelBuffer, .readOnly) }

        guard let base = CVPixelBufferGetBaseAddress(pixelBuffer) else { return }
        let width = CVPixelBufferGetWidth(pixelBuffer)
        let height = CVPixelBufferGetHeight(pixelBuffer)
        let bytesPerRow = CVPixelBufferGetBytesPerRow(pixelBuffer)
        let ptr = base.assumingMemoryBound(to: UInt8.self)

        var currentLuma = [UInt8](repeating: 0, count: gridW * gridH)
        for gy in 0..<gridH {
            let sy = (gy * height) / gridH
            let rowOffset = sy * bytesPerRow
            for gx in 0..<gridW {
                // Зеркалим X, чтобы совпадало с отображаемым кадром
                let sx = ((gridW - 1 - gx) * width) / gridW
                let px = rowOffset + sx * 4
                let b = Int(ptr[px])
                let g = Int(ptr[px + 1])
                let r = Int(ptr[px + 2])
                currentLuma[gy * gridW + gx] = UInt8((r * 77 + g * 150 + b * 29) >> 8)
            }
        }

        if prevLuma.count == currentLuma.count {
            rectsLock.lock()
            let rectsSnapshot = zoneRects
            rectsLock.unlock()

            var newEnergies: [DrumZoneID: Double] = [:]
            for zone in DrumZoneID.allCases {
                let rect = rectsSnapshot[zone] ?? zone.defaultRect
                let x0 = max(0, Int(rect.minX * Double(gridW)))
                let x1 = min(gridW - 1, Int(rect.maxX * Double(gridW)))
                let y0 = max(0, Int(rect.minY * Double(gridH)))
                let y1 = min(gridH - 1, Int(rect.maxY * Double(gridH)))

                var active = 0
                var total = 0
                if x1 > x0 && y1 > y0 {
                    for y in y0...y1 {
                        let baseIdx = y * gridW
                        for x in x0...x1 {
                            let idx = baseIdx + x
                            let diff = abs(Int(currentLuma[idx]) - Int(prevLuma[idx]))
                            if diff > 12 { active += 1 }
                            total += 1
                        }
                    }
                }
                let instant = total > 0 ? Double(active) / Double(total) : 0.0
                let prev = zoneEnergies[zone] ?? 0.0
                // Держим пик движения ~3 кадра для синхронизации с мгновенным аудио-транзиентом
                newEnergies[zone] = max(instant, prev * 0.78)
            }
            var topZone: DrumZoneID?
            var topVal = 0.012
            for (z, v) in newEnergies where v > topVal {
                topVal = v
                topZone = z
            }
            energyLock.lock()
            zoneEnergies = newEnergies
            if let tz = topZone {
                lastKnownZone = tz
                lastKnownZoneUptime = ProcessInfo.processInfo.systemUptime
            }
            energyLock.unlock()
        }
        prevLuma = currentLuma
    }
}
