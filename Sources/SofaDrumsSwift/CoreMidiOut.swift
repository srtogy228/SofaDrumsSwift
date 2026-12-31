import CoreMIDI
import Foundation

/// Нативный виртуальный CoreMIDI-выход для подключения к GarageBand / Logic / Ableton.
final class CoreMidiOut {
    private var client = MIDIClientRef()
    private var source = MIDIEndpointRef()
    private(set) var isReady = false

    init(portName: String = "SofaDrumsSwift Out") {
        let clientStatus = MIDIClientCreate("SofaDrumsSwiftClient" as CFString, nil, nil, &client)
        guard clientStatus == noErr else { return }

        let srcStatus = MIDISourceCreate(client, portName as CFString, &source)
        guard srcStatus == noErr else { return }
        isReady = true
    }

    /// Отправляет MIDI Note On на 10-й барабанный канал GM (0x99).
    func sendHit(note: UInt8, velocity: Int) {
        guard isReady else { return }
        let vel = UInt8(max(1, min(127, velocity)))
        let status: UInt8 = 0x99 // Note On, Channel 10 (GM Drums)

        var packetList = MIDIPacketList()
        var packet = MIDIPacketListInit(&packetList)
        let bytes: [UInt8] = [status, note, vel]
        packet = MIDIPacketListAdd(&packetList, MemoryLayout<MIDIPacketList>.size, packet, 0, bytes.count, bytes)
        _ = MIDIReceived(source, &packetList)
    }

    deinit {
        if source != 0 { MIDIEndpointDispose(source) }
        if client != 0 { MIDIClientDispose(client) }
    }
}
