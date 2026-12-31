# Критерии готовности (DoD) — SofaDrumsSwift

- `swift build -c release` завершается без ошибок.
- `./scripts/build_app.sh` собирает валидный `SofaDrumsSwift.app` с отдельной иконкой `AppIcon.icns`, `Info.plist` (камера + микрофон) и подписью `codesign`.
- Соблюдены правила репозитория (ветка `master`, актуальные `AGENTS.md`, `docs/*`, регистрация в корневом `AGENTS.md`).
