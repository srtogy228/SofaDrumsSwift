import AppKit
import SwiftUI

@main
struct SofaDrumsSwiftApp: App {
    @StateObject private var store = DrumSessionStore()

    init() {
        NSApplication.shared.setActivationPolicy(.regular)
        NSApplication.shared.activate(ignoringOtherApps: true)
    }

    var body: some Scene {
        WindowGroup("SOFA DRUMS (Swift)") {
            ContentView(store: store)
                .frame(minWidth: 1180, minHeight: 680)
                .background(KeyEventCatcher { char in
                    if let zone = DrumZoneID.allCases.first(where: { $0.shortcutDigit == char }) {
                        store.triggerManualHit(zone: zone)
                    }
                })
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1360, height: 760)
    }
}

/// Перехватчик клавиш 1..9 для быстрого теста всех 9 ударных зон.
private struct KeyEventCatcher: NSViewRepresentable {
    let onKey: (Character) -> Void

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            if let ch = event.charactersIgnoringModifiers?.first, ch >= "1" && ch <= "9" {
                onKey(ch)
                return nil
            }
            return event
        }
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {}
}
