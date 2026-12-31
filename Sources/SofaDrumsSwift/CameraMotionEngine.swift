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
    private let energyLock = NSLock()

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

    /// Возвращает зону с максимальным локальным движением в момент физического стука.
    func pickActiveZone(minEnergy: Double = 0.015) -> (DrumZoneID, Double)? {
        energyLock.lock()
        let snapshot = zoneEnergies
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

        // 1. Обновляем карту локального движения по 9 зонам (с зеркальным отражением по X)
        updateMotionGrid(from: pixelBuffer)

        // 2. Создаём зеркальный CGImage для 60 FPS отображения в SwiftUI
        let ciImage = CIImage(cvPixelBuffer: pixelBuffer).oriented(.upMirrored)
        if let cgImage = ciContext.createCGImage(ciImage, from: ciImage.extent) {
            onFrame?(cgImage)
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
                            if diff > 18 { active += 1 }
                            total += 1
                        }
                    }
                }
                let instant = total > 0 ? Double(active) / Double(total) : 0.0
                let prev = zoneEnergies[zone] ?? 0.0
                // Короткое удержание пика (~2 кадра) для синхронизации с аудио-транзиентом
                newEnergies[zone] = max(instant, prev * 0.55)
            }
            energyLock.lock()
            zoneEnergies = newEnergies
            energyLock.unlock()
        }
        prevLuma = currentLuma
    }
}
