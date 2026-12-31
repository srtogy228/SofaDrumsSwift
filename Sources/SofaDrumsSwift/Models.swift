import Foundation
import SwiftUI

/// Идентификаторы 9 ударных зон виртуальной барабанной установки.
enum DrumZoneID: String, CaseIterable, Identifiable, Sendable {
    case leftKick = "left_kick"
    case rightKick = "right_kick"
    case snare = "snare"
    case rackTom = "rack_tom"
    case floorTom = "floor_tom"
    case hiHat = "hi_hat"
    case ride = "ride"
    case crash1 = "crash_1"
    case crash2 = "crash_2"

    var id: String { rawValue }

    var label: String {
        switch self {
        case .leftKick: return "LEFT KICK"
        case .rightKick: return "RIGHT KICK"
        case .snare: return "SNARE"
        case .rackTom: return "RACK TOM"
        case .floorTom: return "FLOOR TOM"
        case .hiHat: return "HI-HAT"
        case .ride: return "RIDE"
        case .crash1: return "CRASH 1"
        case .crash2: return "CRASH 2"
        }
    }

    /// Стандартная GM Drum MIDI-нота (канал 10).
    var midiNote: UInt8 {
        switch self {
        case .leftKick: return 35
        case .rightKick: return 36
        case .snare: return 38
        case .rackTom: return 48
        case .floorTom: return 43
        case .hiHat: return 42
        case .ride: return 51
        case .crash1: return 49
        case .crash2: return 57
        }
    }

    var isFootZone: Bool {
        self == .leftKick || self == .rightKick
    }

    /// Клавиша 1..9 для быстрого теста звука.
    var shortcutDigit: Character {
        switch self {
        case .leftKick: return "1"
        case .rightKick: return "2"
        case .snare: return "3"
        case .rackTom: return "4"
        case .floorTom: return "5"
        case .hiHat: return "6"
        case .ride: return "7"
        case .crash1: return "8"
        case .crash2: return "9"
        }
    }

    /// Фирменный цвет зоны (как на референсе SOFA DRUMS).
    var color: Color {
        switch self {
        case .leftKick: return Color(red: 0.29, green: 0.56, blue: 0.89)
        case .rightKick: return Color(red: 0.30, green: 0.79, blue: 0.94)
        case .snare: return Color(red: 0.72, green: 0.95, blue: 0.18)
        case .rackTom: return Color(red: 0.18, green: 0.77, blue: 0.71)
        case .floorTom: return Color(red: 0.48, green: 0.55, blue: 0.87)
        case .hiHat: return Color(red: 0.96, green: 0.73, blue: 0.26)
        case .ride: return Color(red: 0.91, green: 0.42, blue: 0.57)
        case .crash1: return Color(red: 0.95, green: 0.55, blue: 0.22)
        case .crash2: return Color(red: 0.91, green: 0.84, blue: 0.35)
        }
    }

    /// Нормализованный прямоугольник зоны [0..1] для расчёта локального движения и рендера пэда.
    var defaultRect: CGRect {
        switch self {
        case .crash1:   return CGRect(x: 0.24, y: 0.08, width: 0.16, height: 0.14)
        case .crash2:   return CGRect(x: 0.60, y: 0.20, width: 0.16, height: 0.16)
        case .hiHat:    return CGRect(x: 0.18, y: 0.22, width: 0.16, height: 0.14)
        case .rackTom:  return CGRect(x: 0.38, y: 0.16, width: 0.16, height: 0.18)
        case .floorTom: return CGRect(x: 0.48, y: 0.26, width: 0.16, height: 0.20)
        case .snare:    return CGRect(x: 0.28, y: 0.38, width: 0.22, height: 0.18)
        case .ride:     return CGRect(x: 0.52, y: 0.48, width: 0.20, height: 0.18)
        case .leftKick: return CGRect(x: 0.14, y: 0.66, width: 0.16, height: 0.18)
        case .rightKick:return CGRect(x: 0.20, y: 0.82, width: 0.20, height: 0.16)
        }
    }

    /// Смещение выносного callout-лейбла в нормализованных координатах.
    var calloutOffset: CGSize {
        switch self {
        case .crash1:   return CGSize(width: -0.17, height: -0.04)
        case .hiHat:    return CGSize(width: -0.16, height: -0.07)
        case .rackTom:  return CGSize(width: 0.06, height: -0.14)
        case .floorTom: return CGSize(width: 0.12, height: -0.20)
        case .crash2:   return CGSize(width: 0.14, height: -0.10)
        case .snare:    return CGSize(width: 0.02, height: 0.20)
        case .ride:     return CGSize(width: 0.15, height: 0.13)
        case .leftKick: return CGSize(width: -0.14, height: -0.04)
        case .rightKick:return CGSize(width: 0.19, height: 0.02)
        }
    }
}

/// Форма визуального и сенсорного пэда на 02 | HIT MAP.
enum PadShape: String, CaseIterable, Codable, Sendable {
    case ellipse
    case rectangle
    case diamond

    var title: String {
        switch self {
        case .ellipse: return "Овал"
        case .rectangle: return "Прямоуг."
        case .diamond: return "Ромб"
        }
    }

    var next: PadShape {
        switch self {
        case .ellipse: return .rectangle
        case .rectangle: return .diamond
        case .diamond: return .ellipse
        }
    }
}

/// Полная геометрия одного пэда (нормализованные координаты [0..1], форма и угол наклона).
struct PadConfig: Codable, Sendable {
    var x: Double
    var y: Double
    var width: Double
    var height: Double
    var angleDeg: Double
    var shape: PadShape

    var rect: CGRect {
        CGRect(x: x, y: y, width: width, height: height)
    }

    static func defaultFor(_ zone: DrumZoneID) -> PadConfig {
        let r = zone.defaultRect
        return PadConfig(
            x: Double(r.origin.x),
            y: Double(r.origin.y),
            width: Double(r.width),
            height: Double(r.height),
            angleDeg: 0.0,
            shape: zone.isFootZone ? .diamond : .ellipse
        )
    }
}

/// Подтверждённое событие физического удара.
struct DrumHitEvent: Identifiable, Sendable {
    let id = UUID()
    let timestamp: TimeInterval
    let zone: DrumZoneID
    let velocity: Int // 1..127
    let source: String
}
