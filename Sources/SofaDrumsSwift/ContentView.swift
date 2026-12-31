import AppKit
import SwiftUI

private let bgDark = Color(red: 0.04, green: 0.06, blue: 0.08)
private let dividerColor = Color(red: 0.14, green: 0.18, blue: 0.22)
private let limeAccent = Color(red: 0.72, green: 0.95, blue: 0.18)
private let cyanAccent = Color(red: 0.30, green: 0.79, blue: 0.94)
private let mutedText = Color(red: 0.52, green: 0.56, blue: 0.60)

/// Главный Split-Screen интерфейс SOFA DRUMS (60% видео слева + 40% дашборд справа).
struct ContentView: View {
    @ObservedObject var store: DrumSessionStore

    var body: some View {
        GeometryReader { geo in
            let leftW = geo.size.width * 0.60
            let rightW = geo.size.width - leftW

            HStack(spacing: 0) {
                // Левая часть: 01 PERFORMANCE (сверху) + 02 HIT MAP (снизу)
                VStack(spacing: 1) {
                    PerformanceCameraPane(frame: store.currentFrame)
                        .frame(width: leftW, height: geo.size.height * 0.50)

                    HitMapCameraPane(store: store)
                        .frame(width: leftW, height: geo.size.height * 0.50)
                }
                .background(Color.black)

                Rectangle()
                    .fill(dividerColor)
                    .frame(width: 1)

                // Правая часть: графитовый дашборд SOFA DRUMS
                DashboardPane(store: store)
                    .frame(width: max(360, rightW - 1), height: geo.size.height)
            }
        }
        .background(bgDark)
        .onAppear { store.start() }
        .onDisappear { store.stop() }
    }
}

// MARK: - 01 | PERFORMANCE

private struct PerformanceCameraPane: View {
    let frame: CGImage?

    var body: some View {
        ZStack(alignment: .bottomTrailing) {
            if let frame {
                Image(decorative: frame, scale: 1.0)
                    .resizable()
                    .scaledToFill()
                    .clipped()
            } else {
                ZStack {
                    Color(red: 0.08, green: 0.09, blue: 0.11)
                    Text("Ожидание камеры MacBook...")
                        .font(.system(size: 14, weight: .medium, design: .monospaced))
                        .foregroundStyle(mutedText)
                }
            }

            CornerBadge(number: "01", title: "PERFORMANCE")
                .padding(12)
        }
        .clipped()
    }
}

// MARK: - 02 | HIT MAP (голографический слой + 3D пэды + выноски)

private struct HitMapCameraPane: View {
    @ObservedObject var store: DrumSessionStore

    var body: some View {
        ZStack(alignment: .bottomTrailing) {
            GeometryReader { geo in
                let size = geo.size
                ZStack {
                    // Голографическая сине-бирюзовая подложка живого видео
                    if let frame = store.currentFrame {
                        Image(decorative: frame, scale: 1.0)
                            .resizable()
                            .scaledToFill()
                            .frame(width: size.width, height: size.height)
                            .clipped()
                            .saturation(0.15)
                            .contrast(1.25)
                            .colorMultiply(Color(red: 0.18, green: 0.42, blue: 0.68))
                    } else {
                        Color(red: 0.05, green: 0.12, blue: 0.22)
                    }

                    // 3D голографические пэды (Овал / Прямоуг. / Ромб + наклон) и выносные линии
                    Canvas { ctx, canvasSize in
                        let now = store.elapsedSeconds
                        for zone in DrumZoneID.allCases {
                            let cfg = store.padConfig(for: zone)
                            let rect = cfg.rect
                            let cx = rect.midX * canvasSize.width
                            let cy = rect.midY * canvasSize.height
                            let rx = max(18, rect.width * canvasSize.width * 0.48)
                            let ry = max(12, rect.height * canvasSize.height * 0.42)
                            let dt = now - (store.lastHitTimePerZone[zone] ?? -10)
                            let flash = max(0.0, 1.0 - dt / 0.32)
                            let col = zone.color
                            let isSelected = store.isCalibrating && store.selectedCalibrationZone == zone

                            var localCtx = ctx
                            localCtx.translateBy(x: cx, y: cy)
                            if abs(cfg.angleDeg) > 0.1 {
                                localCtx.rotate(by: .degrees(cfg.angleDeg))
                            }

                            switch cfg.shape {
                            case .diamond:
                                var diamond = Path()
                                diamond.move(to: CGPoint(x: 0, y: -ry))
                                diamond.addLine(to: CGPoint(x: rx, y: 0))
                                diamond.addLine(to: CGPoint(x: 0, y: ry))
                                diamond.addLine(to: CGPoint(x: -rx, y: 0))
                                diamond.closeSubpath()

                                var innerD = Path()
                                innerD.move(to: CGPoint(x: 0, y: -ry * 0.58))
                                innerD.addLine(to: CGPoint(x: rx * 0.58, y: 0))
                                innerD.addLine(to: CGPoint(x: 0, y: ry * 0.58))
                                innerD.addLine(to: CGPoint(x: -rx * 0.58, y: 0))
                                innerD.closeSubpath()

                                if flash > 0.05 || isSelected {
                                    localCtx.fill(diamond, with: .color(col.opacity(isSelected ? 0.30 : 0.45 * flash)))
                                }
                                localCtx.stroke(diamond, with: .color(isSelected ? .white : col), lineWidth: (flash > 0.1 || isSelected) ? 3.2 : 1.8)
                                localCtx.stroke(innerD, with: .color(col.opacity(0.7)), lineWidth: 1.0)

                            case .rectangle:
                                let box = CGRect(x: -rx, y: -ry, width: rx * 2, height: ry * 2)
                                let innerBox = CGRect(x: -rx * 0.72, y: -ry * 0.72, width: rx * 1.44, height: ry * 1.44)
                                let outerPath = Path(roundedRect: box, cornerRadius: min(14, min(rx, ry) * 0.35))
                                let innerPath = Path(roundedRect: innerBox, cornerRadius: min(9, min(rx, ry) * 0.25))
                                if flash > 0.05 || isSelected {
                                    localCtx.fill(outerPath, with: .color(col.opacity(isSelected ? 0.30 : 0.48 * flash)))
                                }
                                localCtx.stroke(outerPath, with: .color(isSelected ? .white : col), lineWidth: (flash > 0.1 || isSelected) ? 3.2 : 2.0)
                                localCtx.stroke(innerPath, with: .color(col.opacity(0.75)), lineWidth: 1.0)

                            case .ellipse:
                                let oval = CGRect(x: -rx, y: -ry, width: rx * 2, height: ry * 2)
                                let inner = CGRect(x: -rx * 0.62, y: -ry * 0.62, width: rx * 1.24, height: ry * 1.24)
                                if flash > 0.05 || isSelected {
                                    localCtx.fill(Path(ellipseIn: oval), with: .color(col.opacity(isSelected ? 0.32 : 0.50 * flash)))
                                    if flash > 0.05 {
                                        localCtx.fill(Path(ellipseIn: inner), with: .color(Color.white.opacity(0.45 * flash)))
                                    }
                                }
                                localCtx.stroke(Path(ellipseIn: oval), with: .color(isSelected ? .white : col), lineWidth: (flash > 0.1 || isSelected) ? 3.2 : 2.0)
                                localCtx.stroke(Path(ellipseIn: inner), with: .color(col.opacity(0.75)), lineWidth: 1.0)
                            }

                            // Центральная точка пэда
                            let dot = CGRect(x: -3, y: -3, width: 6, height: 6)
                            localCtx.fill(Path(ellipseIn: dot), with: .color(.white))

                            // Ломаная выноска к лейблу (скрываем в режиме калибровки)
                            if !store.isCalibrating {
                                let off = zone.calloutOffset
                                let lx = max(56, min(canvasSize.width - 56, (rect.midX + off.width) * canvasSize.width))
                                let ly = max(18, min(canvasSize.height - 28, (rect.midY + off.height) * canvasSize.height))
                                var leader = Path()
                                leader.move(to: CGPoint(x: cx, y: cy))
                                leader.addLine(to: CGPoint(x: cx + (lx - cx) * 0.5, y: ly))
                                leader.addLine(to: CGPoint(x: lx, y: ly))
                                ctx.stroke(leader, with: .color(col.opacity(0.85)), lineWidth: 1.1)
                            }
                        }
                    }

                    // Интерактивные пэды (перетаскивание в режиме калибровки) или выносные лейблы
                    if store.isCalibrating {
                        // Подписи зон поверх пэдов (без перехвата кликов)
                        ForEach(DrumZoneID.allCases) { zone in
                            let rect = store.rect(for: zone)
                            let cx = rect.midX * size.width
                            let cy = rect.midY * size.height
                            let pw = max(54, rect.width * size.width)
                            let ph = max(32, rect.height * size.height)
                            let isSelected = store.selectedCalibrationZone == zone

                            ZStack {
                                RoundedRectangle(cornerRadius: 6)
                                    .stroke(
                                        isSelected ? Color.white : zone.color.opacity(0.8),
                                        style: StrokeStyle(lineWidth: isSelected ? 2 : 1, dash: [4, 3])
                                    )
                                Text(zone.label)
                                    .font(.system(size: 10, weight: .bold, design: .monospaced))
                                    .foregroundStyle(.white)
                                    .padding(.horizontal, 5)
                                    .padding(.vertical, 2)
                                    .background(Color.black.opacity(0.76))
                                    .cornerRadius(3)
                            }
                            .frame(width: pw, height: ph)
                            .position(x: cx, y: cy)
                            .allowsHitTesting(false)
                        }

                        // Нативный AppKit-перехватчик мыши и жестов трекпада (drag + pinch-to-resize + two-finger rotate)
                        PadDragOverlay(
                            onStartDrag: { pt, viewSize in
                                findClosestZone(at: pt, in: viewSize)
                            },
                            onDrag: { zone, pt, viewSize in
                                let nx = pt.x / max(1.0, viewSize.width)
                                let ny = pt.y / max(1.0, viewSize.height)
                                store.moveZone(zone, normalizedCenter: CGPoint(x: nx, y: ny))
                            },
                            onPinchScale: { magnification, pt, viewSize in
                                if let hovered = findClosestZone(at: pt, in: viewSize) {
                                    store.selectedCalibrationZone = hovered
                                }
                                let factor = max(0.85, min(1.15, 1.0 + Double(magnification)))
                                store.scaleZone(store.selectedCalibrationZone, factor: factor)
                            },
                            onRotateGesture: { deltaDeg in
                                store.rotateZone(store.selectedCalibrationZone, deltaDeg: deltaDeg)
                            }
                        )
                    } else {
                        ForEach(DrumZoneID.allCases) { zone in
                            let rect = store.rect(for: zone)
                            let off = zone.calloutOffset
                            let lx = max(56, min(size.width - 56, (rect.midX + off.width) * size.width))
                            let ly = max(18, min(size.height - 28, (rect.midY + off.height) * size.height))
                            let isFlashing = (store.elapsedSeconds - (store.lastHitTimePerZone[zone] ?? -10)) < 0.28

                            Button(action: { store.triggerManualHit(zone: zone) }) {
                                Text(zone.label)
                                    .font(.system(size: 10, weight: .bold, design: .monospaced))
                                    .foregroundStyle(isFlashing ? Color.black : zone.color)
                                    .padding(.horizontal, 7)
                                    .padding(.vertical, 3)
                                    .background(isFlashing ? zone.color : Color(red: 0.06, green: 0.08, blue: 0.11).opacity(0.92))
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 2)
                                            .stroke(zone.color, lineWidth: 1)
                                    )
                            }
                            .buttonStyle(.plain)
                            .position(x: lx, y: ly)
                        }
                    }
                }
                .overlay(alignment: .top) {
                    if store.isCalibrating {
                        let sel = store.selectedCalibrationZone
                        let selCfg = store.padConfig(for: sel)
                        HStack(spacing: 6) {
                            Text(sel.label)
                                .font(.system(size: 11, weight: .bold, design: .monospaced))
                                .foregroundStyle(limeAccent)

                            Button(selCfg.shape.title) { store.cycleZoneShape(sel) }
                                .buttonStyle(.bordered).controlSize(.mini)

                            Text("W").font(.system(size: 10, design: .monospaced)).foregroundStyle(mutedText)
                            Button("−") { store.scaleZone(sel, widthFactor: 0.88, heightFactor: 1.0) }
                                .buttonStyle(.bordered).controlSize(.mini)
                            Button("+") { store.scaleZone(sel, widthFactor: 1.14, heightFactor: 1.0) }
                                .buttonStyle(.bordered).controlSize(.mini)

                            Text("H").font(.system(size: 10, design: .monospaced)).foregroundStyle(mutedText)
                            Button("−") { store.scaleZone(sel, widthFactor: 1.0, heightFactor: 0.88) }
                                .buttonStyle(.bordered).controlSize(.mini)
                            Button("+") { store.scaleZone(sel, widthFactor: 1.0, heightFactor: 1.14) }
                                .buttonStyle(.bordered).controlSize(.mini)

                            Button("↺") { store.rotateZone(sel, deltaDeg: -5) }
                                .buttonStyle(.bordered).controlSize(.mini)
                            Button("↻") { store.rotateZone(sel, deltaDeg: 5) }
                                .buttonStyle(.bordered).controlSize(.mini)

                            Spacer()
                            Button("Сброс") { store.resetZonePositions() }
                                .buttonStyle(.bordered).controlSize(.mini)
                            Button("Готово") { store.isCalibrating = false }
                                .buttonStyle(.borderedProminent).controlSize(.mini)
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 6)
                        .background(Color(red: 0.05, green: 0.07, blue: 0.10).opacity(0.94))
                    }
                }
            }

            CornerBadge(number: "02", title: "HIT MAP")
                .padding(12)
        }
        .clipped()
    }

    private func findClosestZone(at point: CGPoint, in size: CGSize) -> DrumZoneID? {
        var bestZone: DrumZoneID?
        var bestDist = Double.greatestFiniteMagnitude
        for zone in DrumZoneID.allCases {
            let rect = store.rect(for: zone)
            let cx = rect.midX * size.width
            let cy = rect.midY * size.height
            let dx = Double(point.x - cx)
            let dy = Double(point.y - cy)
            let d = hypot(dx, dy)
            if d < bestDist {
                bestDist = d
                bestZone = zone
            }
        }
        return bestZone
    }
}

/// Нативный AppKit-слой перетаскивания и трекпад-жестов (drag, pinch magnify, rotate).
private struct PadDragOverlay: NSViewRepresentable {
    let onStartDrag: (CGPoint, CGSize) -> DrumZoneID?
    let onDrag: (DrumZoneID, CGPoint, CGSize) -> Void
    let onPinchScale: (CGFloat, CGPoint, CGSize) -> Void
    let onRotateGesture: (Double) -> Void

    func makeNSView(context: Context) -> DragCatcherNSView {
        let view = DragCatcherNSView()
        view.onStartDrag = onStartDrag
        view.onDrag = onDrag
        view.onPinchScale = onPinchScale
        view.onRotateGesture = onRotateGesture
        return view
    }

    func updateNSView(_ nsView: DragCatcherNSView, context: Context) {
        nsView.onStartDrag = onStartDrag
        nsView.onDrag = onDrag
        nsView.onPinchScale = onPinchScale
        nsView.onRotateGesture = onRotateGesture
    }
}

private final class DragCatcherNSView: NSView {
    var onStartDrag: ((CGPoint, CGSize) -> DrumZoneID?)?
    var onDrag: ((DrumZoneID, CGPoint, CGSize) -> Void)?
    var onPinchScale: ((CGFloat, CGPoint, CGSize) -> Void)?
    var onRotateGesture: ((Double) -> Void)?
    private var activeZone: DrumZoneID?

    override var isFlipped: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseDown(with event: NSEvent) {
        let pt = convert(event.locationInWindow, from: nil)
        activeZone = onStartDrag?(pt, bounds.size)
        if let z = activeZone {
            onDrag?(z, pt, bounds.size)
        }
    }

    override func mouseDragged(with event: NSEvent) {
        guard let z = activeZone else { return }
        let pt = convert(event.locationInWindow, from: nil)
        onDrag?(z, pt, bounds.size)
    }

    override func mouseUp(with event: NSEvent) {
        activeZone = nil
    }

    /// Развод / свод двух пальцев на трекпаде MacBook — плавное изменение размера пэда.
    override func magnify(with event: NSEvent) {
        let pt = convert(event.locationInWindow, from: nil)
        onPinchScale?(event.magnification, pt, bounds.size)
    }

    /// Поворот двумя пальцами на трекпаде — наклон пэда.
    override func rotate(with event: NSEvent) {
        onRotateGesture?(-Double(event.rotation))
    }
}

private struct CornerBadge: View {
    let number: String
    let title: String

    var body: some View {
        HStack(spacing: 5) {
            Text(number)
                .foregroundStyle(limeAccent)
            Text("|")
                .foregroundStyle(mutedText)
            Text(title)
                .foregroundStyle(.white)
        }
        .font(.system(size: 11, weight: .semibold, design: .monospaced))
        .padding(.horizontal, 9)
        .padding(.vertical, 4)
        .background(Color(red: 0.06, green: 0.07, blue: 0.09).opacity(0.88))
        .overlay(RoundedRectangle(cornerRadius: 2).stroke(dividerColor, lineWidth: 1))
    }
}

// MARK: - Правый дашборд SOFA DRUMS

private struct DashboardPane: View {
    @ObservedObject var store: DrumSessionStore

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            // 1. Шапка: логотип + SOFA DRUMS | METAL / TAKE 02
            HStack(alignment: .center) {
                HStack(spacing: 10) {
                    EqualizerLogo()
                    VStack(alignment: .leading, spacing: 1) {
                        Text("SOFA DRUMS")
                            .font(.system(size: 22, weight: .black, design: .rounded))
                            .foregroundStyle(.white)
                        Text("SWIFT NATIVE • AUDIO-GATED")
                            .font(.system(size: 9, weight: .bold, design: .monospaced))
                            .foregroundStyle(mutedText)
                    }
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 2) {
                    Text(store.presetName)
                        .font(.system(size: 13, weight: .bold, design: .monospaced))
                        .foregroundStyle(limeAccent)
                    Text(store.takeName)
                        .font(.system(size: 11, weight: .medium, design: .monospaced))
                        .foregroundStyle(mutedText)
                }
            }

            Divider().background(dividerColor)

            // 2. Счётчик HITS + ELAPSED
            HStack(alignment: .bottom) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("HITS")
                        .font(.system(size: 10, weight: .semibold, design: .monospaced))
                        .foregroundStyle(mutedText)
                    HStack(alignment: .firstTextBaseline, spacing: 5) {
                        Text(String(format: "%03d", store.totalHits))
                            .font(.system(size: 32, weight: .bold, design: .monospaced))
                            .foregroundStyle(.white)
                        Text("/ \(store.targetHits)")
                            .font(.system(size: 14, weight: .medium, design: .monospaced))
                            .foregroundStyle(mutedText)
                    }
                    GeometryReader { pb in
                        let ratio = min(1.0, Double(store.totalHits) / Double(max(1, store.targetHits)))
                        ZStack(alignment: .leading) {
                            Capsule().fill(dividerColor).frame(height: 3)
                            Capsule().fill(limeAccent).frame(width: max(6, pb.size.width * ratio), height: 3)
                        }
                    }
                    .frame(height: 4)
                    .frame(maxWidth: 165)
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 4) {
                    Text("ELAPSED")
                        .font(.system(size: 10, weight: .semibold, design: .monospaced))
                        .foregroundStyle(mutedText)
                    Text(formatElapsed(store.elapsedSeconds))
                        .font(.system(size: 28, weight: .bold, design: .monospaced))
                        .foregroundStyle(.white)
                }
            }

            // 3. Волновая форма событий вокруг NOW (-1.0 s .. +1.0 s)
            WaveformTimelineView(events: store.recentEvents, now: store.elapsedSeconds)
                .frame(height: 112)

            Divider().background(dividerColor)

            // 4. Таблица 9 инструментов
            HStack {
                Text("INSTRUMENT").frame(maxWidth: .infinity, alignment: .leading)
                Text("HIT HISTORY").frame(width: 112, alignment: .leading)
                Text("MIDI VELOCITY").frame(width: 130, alignment: .trailing)
            }
            .font(.system(size: 10, weight: .semibold, design: .monospaced))
            .foregroundStyle(mutedText)

            VStack(spacing: 2) {
                ForEach(DrumZoneID.allCases) { zone in
                    InstrumentRow(
                        zone: zone,
                        velocity: store.lastVelocityPerZone[zone] ?? 0,
                        history: store.zoneHistory[zone] ?? [],
                        now: store.elapsedSeconds,
                        isActive: store.lastActiveZone == zone,
                        onTap: { store.triggerManualHit(zone: zone) }
                    )
                }
            }

            Spacer(minLength: 4)

            // 5. Компактная панель настроек (GarageBand MIDI-only + порог микрофона + Reset)
            HStack(spacing: 10) {
                Toggle("MIDI-only", isOn: $store.muteBuiltInAudio)
                    .toggleStyle(.switch)
                    .controlSize(.mini)
                    .font(.system(size: 10, weight: .medium, design: .monospaced))
                    .foregroundStyle(.white)

                HStack(spacing: 4) {
                    Text("MIC")
                        .font(.system(size: 10, weight: .semibold, design: .monospaced))
                        .foregroundStyle(mutedText)
                    Slider(value: $store.micThreshold, in: 0.02...0.25)
                        .controlSize(.mini)
                        .frame(width: 78)
                }

                Spacer()

                Text(store.statusText)
                    .font(.system(size: 9, weight: .medium, design: .monospaced))
                    .foregroundStyle(mutedText)
                    .lineLimit(1)

                Button(store.isCalibrating ? "Done" : "Calibrate") {
                    store.isCalibrating.toggle()
                }
                .buttonStyle(.borderedProminent)
                .tint(store.isCalibrating ? limeAccent : Color.gray.opacity(0.35))
                .controlSize(.mini)

                Button("Reset") { store.resetSession() }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
            }
        }
        .padding(18)
        .background(bgDark)
    }

    private func formatElapsed(_ seconds: TimeInterval) -> String {
        let mins = Int(seconds) / 60
        let secs = seconds - Double(mins * 60)
        return String(format: "%02d:%05.2f", mins, secs)
    }
}

private struct EqualizerLogo: View {
    private let heights: [CGFloat] = [10, 20, 28, 17, 11]

    var body: some View {
        HStack(spacing: 3) {
            ForEach(0..<heights.count, id: \.self) { idx in
                RoundedRectangle(cornerRadius: 1.5)
                    .fill(limeAccent)
                    .frame(width: 3.5, height: heights[idx])
                    .rotationEffect(.degrees(10))
            }
        }
    }
}

private struct WaveformTimelineView: View {
    let events: [DrumHitEvent]
    let now: TimeInterval

    var body: some View {
        VStack(spacing: 4) {
            Canvas { ctx, size in
                let midY = size.height * 0.50
                let midX = size.width * 0.50
                let halfW = size.width * 0.48

                var axis = Path()
                axis.move(to: CGPoint(x: 0, y: midY))
                axis.addLine(to: CGPoint(x: size.width, y: midY))
                ctx.stroke(axis, with: .color(dividerColor), lineWidth: 1)

                for ev in events {
                    let dt = ev.timestamp - now
                    guard dt >= -1.0 && dt <= 0.15 else { continue }
                    let px = midX + dt * halfW
                    let amp = max(9.0, (Double(ev.velocity) / 127.0) * (size.height * 0.42))
                    let tailW = max(24.0, halfW * 0.24)
                    let isNow = abs(dt) < 0.10
                    let col = isNow ? limeAccent : cyanAccent

                    var wave = Path()
                    var topPts: [CGPoint] = []
                    var botPts: [CGPoint] = []
                    let steps = 12
                    for s in 0...steps {
                        let frac = Double(s) / Double(steps)
                        let sx = min(size.width, px + frac * tailW)
                        let env = amp * exp(-frac * 3.0) * (0.72 + 0.28 * abs(sin(frac * 9.0)))
                        topPts.append(CGPoint(x: sx, y: midY - env))
                        botPts.append(CGPoint(x: sx, y: midY + env))
                    }
                    if let first = topPts.first {
                        wave.move(to: first)
                        for p in topPts.dropFirst() { wave.addLine(to: p) }
                        for p in botPts.reversed() { wave.addLine(to: p) }
                        wave.closeSubpath()
                        ctx.fill(wave, with: .color(col.opacity(isNow ? 0.88 : 0.65)))
                    }
                }

                // Линия NOW в центре
                var nowLine = Path()
                nowLine.move(to: CGPoint(x: midX, y: 4))
                nowLine.addLine(to: CGPoint(x: midX, y: size.height - 4))
                ctx.stroke(nowLine, with: .color(.white), lineWidth: 1.8)
                ctx.fill(Path(ellipseIn: CGRect(x: midX - 3, y: 2, width: 6, height: 6)), with: .color(.white))
                ctx.fill(Path(ellipseIn: CGRect(x: midX - 3, y: size.height - 8, width: 6, height: 6)), with: .color(.white))
            }

            HStack {
                Text("-1.0 s")
                Spacer()
                Text("-0.5 s")
                Spacer()
                Text("NOW").foregroundStyle(.white)
                Spacer()
                Text("+0.5 s")
                Spacer()
                Text("+1.0 s")
            }
            .font(.system(size: 10, weight: .medium, design: .monospaced))
            .foregroundStyle(mutedText)
        }
    }
}

private struct InstrumentRow: View {
    let zone: DrumZoneID
    let velocity: Int
    let history: [(TimeInterval, Int)]
    let now: TimeInterval
    let isActive: Bool
    let onTap: () -> Void

    var body: some View {
        Button(action: onTap) {
            HStack(spacing: 8) {
                Rectangle()
                    .fill(isActive ? zone.color : Color.clear)
                    .frame(width: 3, height: 24)

                Circle()
                    .stroke(zone.color, lineWidth: 1.6)
                    .frame(width: 12, height: 12)

                Text(zone.label)
                    .font(.system(size: 11, weight: .bold, design: .monospaced))
                    .foregroundStyle(zone.color)
                    .frame(maxWidth: .infinity, alignment: .leading)

                // HIT HISTORY (окно 4 сек)
                Canvas { ctx, size in
                    let midY = size.height * 0.5
                    var line = Path()
                    line.move(to: CGPoint(x: 0, y: midY))
                    line.addLine(to: CGPoint(x: size.width, y: midY))
                    ctx.stroke(line, with: .color(dividerColor), lineWidth: 1)

                    for (ts, vel) in history {
                        let age = now - ts
                        guard age >= 0 && age <= 4.0 else { continue }
                        let hx = size.width - (age / 4.0) * size.width
                        let tickH = max(3.0, (Double(vel) / 127.0) * (size.height * 0.45))
                        var tick = Path()
                        tick.move(to: CGPoint(x: hx, y: midY - tickH))
                        tick.addLine(to: CGPoint(x: hx, y: midY + tickH))
                        ctx.stroke(tick, with: .color(zone.color), lineWidth: 1.8)
                    }
                }
                .frame(width: 108, height: 22)

                // MIDI VELOCITY: 12 LED-сегментов + число
                HStack(spacing: 2.5) {
                    let lit = velocity > 0 ? Int(round((Double(velocity) / 127.0) * 12.0)) : 0
                    ForEach(0..<12, id: \.self) { seg in
                        RoundedRectangle(cornerRadius: 1)
                            .fill(seg < lit ? zone.color : Color(red: 0.16, green: 0.18, blue: 0.21))
                            .frame(width: 4.5, height: 13)
                    }
                }

                Text(velocity > 0 ? String(format: "%03d", velocity) : "-")
                    .font(.system(size: 11, weight: .bold, design: .monospaced))
                    .foregroundStyle(velocity > 0 ? .white : mutedText)
                    .frame(width: 30, alignment: .trailing)
            }
            .padding(.vertical, 3)
            .padding(.trailing, 4)
            .background(isActive ? zone.color.opacity(0.11) : Color.clear)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}
