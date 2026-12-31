# SofaDrumsSwift — контекст для агента

- **Назначение**: нативное macOS-приложение (Swift/SwiftUI) — смежный проект к `SofaDrums`, превращающий диван, подушки и напольные зоны в виртуальную барабанную установку на 9 зон без игры по воздуху (строго по физическому стуку + CV).
- **Стек**: Swift 5.9+ / Swift 6, SwiftUI, AVFoundation (камера), AVAudioEngine (микрофон + низколатентный синтезатор/сэмплер), CoreMIDI (виртуальный порт для GarageBand/Logic).
- **Ключевые файлы**:
  - `Package.swift` — конфигурация SwiftPM для macOS 14+.
  - `Sources/SofaDrumsSwift/Models.swift` — 9 зон, геометрия, события ударов, метрики.
  - `Sources/SofaDrumsSwift/AudioEngine.swift` — `AVAudioEngine` (детектор транзиентов микрофона + полифонический барабанный движок).
  - `Sources/SofaDrumsSwift/CoreMidiOut.swift` — нативный виртуальный CoreMIDI-выход (`SofaDrumsSwift Out`).
  - `Sources/SofaDrumsSwift/CameraMotionEngine.swift` — `AVFoundation` видеозахват + локальная карта движения по 9 зонам.
  - `Sources/SofaDrumsSwift/ContentView.swift` — Split-Screen HUD (`01 | PERFORMANCE`, голографический `02 | HIT MAP`, правый дашборд `SOFA DRUMS`).
  - `scripts/build_app.sh` — сборка нативного `SofaDrumsSwift.app` с иконкой и подписью.
- **Документация**: `docs/README.md`, `docs/ADR.md`, `docs/TASKS.md`, `docs/DoD.md`, корневой `README.md`.
- **Проверка сборки**: `swift build -c release && ./scripts/build_app.sh`.
