# SofaDrumsSwift

Нативное macOS-приложение на **Swift + SwiftUI + AVFoundation + AVAudioEngine + CoreMIDI** (смежный проект к `SofaDrums`).

## Особенности
- **Нативный ARM64 бинарник** без Python, `.venv` и окна Терминала — запускается двойным кликом по `SofaDrumsSwift.app`.
- **Строго физический удар (без игры по воздуху)**: микрофон MacBook через `AVAudioEngine` фиксирует реальный физический стук по подушке/дивану/полу, а камера (`AVFoundation`) мгновенно определяет, в какой из 9 зон произошло движение, и вычисляет `MIDI velocity` (1–127).
- **Встроенный низколатентный движок + CoreMIDI**: полифоническое воспроизведение синтетических барабанов через `AVAudioEngine` (переключатель `Mute` для игры только через GarageBand/Logic по виртуальному порту `SofaDrumsSwift Out`).
- **Split-Screen HUD**: сверху слева `01 | PERFORMANCE`, снизу слева голографический `02 | HIT MAP` с 3D-пэдами и неоновыми вспышками, справа дашборд `SOFA DRUMS` (`HITS`, `ELAPSED`, волновая форма `NOW`, 9 строк `HIT HISTORY` + LED `MIDI VELOCITY`).
- **Клавиши `1`–`9`**: быстрая проверка звучания всех 9 инструментов.

## Сборка и запуск

```bash
cd applications/SofaDrumsSwift
./scripts/build_app.sh
open SofaDrumsSwift.app
```
