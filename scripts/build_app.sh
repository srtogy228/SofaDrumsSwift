#!/bin/zsh
set -euo pipefail

PROJECT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
APP_DIR="$PROJECT_DIR/SofaDrumsSwift.app"
ICON_SRC="$PROJECT_DIR/assets/icon.png"

echo "1/4 Сборка нативного ARM64 бинарника (swiftc -O)..."
cd "$PROJECT_DIR"
mkdir -p "$PROJECT_DIR/.build/release" /tmp/sofa_swift_cache
BIN_PATH="$PROJECT_DIR/.build/release/SofaDrumsSwift"
swiftc -O -parse-as-library \
  -target arm64-apple-macosx14.0 \
  -module-cache-path /tmp/sofa_swift_cache \
  -framework AVFoundation \
  -framework AudioToolbox \
  -framework CoreAudio \
  -framework CoreMIDI \
  -framework CoreImage \
  -framework AppKit \
  -framework SwiftUI \
  Sources/SofaDrumsSwift/*.swift \
  -o "$BIN_PATH"

echo "2/4 Подготовка бандла SofaDrumsSwift.app..."
rm -rf "$APP_DIR"
mkdir -p "$APP_DIR/Contents/MacOS" "$APP_DIR/Contents/Resources"
cp "$BIN_PATH" "$APP_DIR/Contents/MacOS/SofaDrumsSwift"
chmod +x "$APP_DIR/Contents/MacOS/SofaDrumsSwift"

if [ -f "$ICON_SRC" ]; then
  echo "3/4 Сборка нативной иконки AppIcon.icns..."
  python3 - "$ICON_SRC" "$APP_DIR/Contents/Resources/AppIcon.icns" <<'PY'
import struct
import sys
from pathlib import Path

src_path, dst_path = Path(sys.argv[1]), Path(sys.argv[2])
# Используем встроенный OpenCV из смежного venv если доступен, иначе упаковываем исходный 1024x1024 PNG в ic10
try:
    sys.path.insert(0, str(Path.cwd().parent / "SofaDrums/.venv/lib/python3.9/site-packages"))
    import cv2  # type: ignore
    img = cv2.imread(str(src_path), cv2.IMREAD_UNCHANGED)
    specs = [(b"icp4", 16), (b"icp5", 32), (b"icp6", 64), (b"ic07", 128), (b"ic08", 256), (b"ic09", 512), (b"ic10", 1024)]
    body = bytearray()
    for tag, size in specs:
        resized = cv2.resize(img, (size, size), interpolation=cv2.INTER_AREA)
        ok, enc = cv2.imencode(".png", resized)
        if ok:
            data = enc.tobytes()
            body.extend(struct.pack(">4sI", tag, 8 + len(data)))
            body.extend(data)
except Exception:
    data = src_path.read_bytes()
    body = bytearray(struct.pack(">4sI", b"ic10", 8 + len(data)) + data)

dst_path.write_bytes(struct.pack(">4sI", b"icns", 8 + len(body)) + bytes(body))
PY
fi

cat > "$APP_DIR/Contents/Info.plist" <<'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleDevelopmentRegion</key>
  <string>ru</string>
  <key>CFBundleExecutable</key>
  <string>SofaDrumsSwift</string>
  <key>CFBundleIconFile</key>
  <string>AppIcon</string>
  <key>CFBundleIdentifier</key>
  <string>com.srtogy228.sofadrumsswift</string>
  <key>CFBundleInfoDictionaryVersion</key>
  <string>6.0</string>
  <key>CFBundleName</key>
  <string>SofaDrumsSwift</string>
  <key>CFBundlePackageType</key>
  <string>APPL</string>
  <key>CFBundleShortVersionString</key>
  <string>0.1.0</string>
  <key>CFBundleVersion</key>
  <string>1</string>
  <key>LSMinimumSystemVersion</key>
  <string>14.0</string>
  <key>NSHighResolutionCapable</key>
  <true/>
  <key>NSCameraUsageDescription</key>
  <string>SofaDrumsSwift использует камеру для определения активной из 9 ударных зон.</string>
  <key>NSMicrophoneUsageDescription</key>
  <string>SofaDrumsSwift использует микрофон для фиксации реальных физических ударов.</string>
</dict>
</plist>
EOF

echo "4/4 Ad-hoc подпись SofaDrumsSwift.app..."
codesign --force --deep --sign - "$APP_DIR" >/dev/null 2>&1 || true
echo "Готово: $APP_DIR"
