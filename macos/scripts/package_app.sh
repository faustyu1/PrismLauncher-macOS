#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
MACOS_DIR="$(cd "${SCRIPT_DIR}/.." && pwd)"
REPO_ROOT="$(cd "${MACOS_DIR}/.." && pwd)"

BUILD_CONFIG="release"
SIGN_IDENTITY="-"
CREATE_DMG=0
VERSION="12.0.0"

while [[ $# -gt 0 ]]; do
    case "$1" in
        --debug)
            BUILD_CONFIG="debug"
            shift
            ;;
        --release)
            BUILD_CONFIG="release"
            shift
            ;;
        --adhoc)
            SIGN_IDENTITY="-"
            shift
            ;;
        --sign)
            SIGN_IDENTITY="$2"
            shift 2
            ;;
        --dmg)
            CREATE_DMG=1
            shift
            ;;
        --version)
            VERSION="$2"
            shift 2
            ;;
        *)
            echo "Unknown argument: $1" >&2
            exit 1
            ;;
    esac
done

echo "==> Step 1: Build Java helper JARs"
"${SCRIPT_DIR}/build_jars.sh"

echo "==> Step 2: Build Swift executable (${BUILD_CONFIG})"
swift build --package-path "${MACOS_DIR}" -c "${BUILD_CONFIG}"
BIN_DIR="$(swift build --package-path "${MACOS_DIR}" -c "${BUILD_CONFIG}" --show-bin-path)"
EXECUTABLE="${BIN_DIR}/PrismLauncher"

if [[ ! -x "${EXECUTABLE}" ]]; then
    echo "Error: Executable not found at ${EXECUTABLE}" >&2
    exit 1
fi

DIST_DIR="${MACOS_DIR}/dist"
APP_BUNDLE="${DIST_DIR}/Prism Launcher.app"
CONTENTS="${APP_BUNDLE}/Contents"
MACOS_BIN_DIR="${CONTENTS}/MacOS"
RESOURCES_DIR="${CONTENTS}/Resources"
FRAMEWORKS_DIR="${CONTENTS}/Frameworks"

rm -rf "${APP_BUNDLE}"
mkdir -p "${MACOS_BIN_DIR}" "${RESOURCES_DIR}/jars" "${MACOS_BIN_DIR}/jars" "${FRAMEWORKS_DIR}"

echo "==> Step 3: Copy executable and JARs"
cp "${EXECUTABLE}" "${MACOS_BIN_DIR}/PrismLauncher"
chmod +x "${MACOS_BIN_DIR}/PrismLauncher"

cp "${MACOS_DIR}/Resources/jars/"*.jar "${RESOURCES_DIR}/jars/"
cp "${MACOS_DIR}/Resources/jars/"*.jar "${MACOS_BIN_DIR}/jars/"

echo "==> Step 4: Copy icons, built-in Prism instance icons, and compile Liquid Glass Assets.car"
cp "${REPO_ROOT}/program_info/prismlauncher.icns" "${RESOURCES_DIR}/PrismLauncher.icns"

BUILTIN_ICONS_OUT="${RESOURCES_DIR}/instance_icons"
mkdir -p "${BUILTIN_ICONS_OUT}"
# Copy 128x128 PNG built-in icons (forge, liteloader)
if [[ -d "${REPO_ROOT}/launcher/resources/multimc/128x128/instances" ]]; then
    cp "${REPO_ROOT}/launcher/resources/multimc/128x128/instances/"*.png "${BUILTIN_ICONS_OUT}/" 2>/dev/null || true
fi
# Rasterize scalable SVG built-in instance icons to crisp 256x256 PNGs (or copy SVG fallback)
if [[ -d "${REPO_ROOT}/launcher/resources/multimc/scalable/instances" ]]; then
    for svg in "${REPO_ROOT}/launcher/resources/multimc/scalable/instances/"*.svg; do
        [[ -f "${svg}" ]] || continue
        base="$(basename "${svg}" .svg)"
        if command -v rsvg-convert >/dev/null 2>&1; then
            rsvg-convert -w 256 -h 256 --keep-aspect-ratio "${svg}" -o "${BUILTIN_ICONS_OUT}/${base}.png"
        else
            cp "${svg}" "${BUILTIN_ICONS_OUT}/${base}.svg"
        fi
    done
fi
echo "Bundled $(ls -1 "${BUILTIN_ICONS_OUT}" | wc -l | tr -d ' ') built-in Prism instance icons."

ICON_SOURCE="${REPO_ROOT}/program_info/PrismLauncher.icon"
if command -v actool >/dev/null 2>&1 && [[ -d "${ICON_SOURCE}" ]]; then
    actool "${ICON_SOURCE}" \
        --compile "${RESOURCES_DIR}" \
        --output-partial-info-plist /dev/null \
        --app-icon PrismLauncher \
        --enable-on-demand-resources NO \
        --target-device mac \
        --minimum-deployment-target 26.0 \
        --platform macosx >/dev/null
    echo "Compiled Liquid Glass Assets.car successfully."
else
    echo "Warning: actool or PrismLauncher.icon unavailable; skipping Assets.car." >&2
fi

echo "==> Step 5: Generate Info.plist"
cat > "${CONTENTS}/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>NSCameraUsageDescription</key>
    <string>A Minecraft mod wants to access your camera.</string>
    <key>NSMicrophoneUsageDescription</key>
    <string>A Minecraft mod wants to access your microphone.</string>
    <key>NSDownloadsFolderUsageDescription</key>
    <string>Prism Launcher uses access to your Downloads folder to help you add mods that cannot be automatically downloaded to your instance.</string>
    <key>NSLocalNetworkUsageDescription</key>
    <string>Minecraft uses the local network to find and connect to LAN servers.</string>
    <key>NSPrincipalClass</key>
    <string>NSApplication</string>
    <key>NSHighResolutionCapable</key>
    <true/>
    <key>CFBundleDevelopmentRegion</key>
    <string>English</string>
    <key>CFBundleExecutable</key>
    <string>PrismLauncher</string>
    <key>CFBundleGetInfoString</key>
    <string>Prism Launcher: Native macOS Minecraft launcher with Liquid Glass.</string>
    <key>CFBundleIconFile</key>
    <string>PrismLauncher</string>
    <key>CFBundleIconName</key>
    <string>PrismLauncher</string>
    <key>CFBundleIdentifier</key>
    <string>org.prismlauncher.PrismLauncher</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleLongVersionString</key>
    <string>${VERSION}</string>
    <key>CFBundleName</key>
    <string>Prism Launcher</string>
    <key>CFBundleDisplayName</key>
    <string>Prism Launcher</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>${VERSION}</string>
    <key>CFBundleVersion</key>
    <string>${VERSION}</string>
    <key>LSMinimumSystemVersion</key>
    <string>26.0</string>
    <key>LSApplicationCategoryType</key>
    <string>public.app-category.games</string>
    <key>NSHumanReadableCopyright</key>
    <string>© 2022-2026 Prism Launcher Contributors</string>
    <key>SUPublicEDKey</key>
    <string>v55ZWWD6QlPoXGV6VLzOTZxZUggWeE51X8cRQyQh6vA=</string>
    <key>SUFeedURL</key>
    <string>https://prismlauncher.org/feed/appcast.xml</string>
    <key>CFBundleDocumentTypes</key>
    <array>
        <dict>
            <key>CFBundleTypeExtensions</key>
            <array>
                <string>zip</string>
                <string>mrpack</string>
            </array>
            <key>CFBundleTypeName</key>
            <string>Prism Launcher instance</string>
            <key>CFBundleTypeRole</key>
            <string>Viewer</string>
            <key>LSHandlerRank</key>
            <string>Alternate</string>
        </dict>
    </array>
    <key>CFBundleURLTypes</key>
    <array>
        <dict>
            <key>CFBundleURLName</key>
            <string>Curseforge</string>
            <key>CFBundleURLSchemes</key>
            <array>
                <string>curseforge</string>
            </array>
        </dict>
        <dict>
            <key>CFBundleURLName</key>
            <string>Modrinth</string>
            <key>CFBundleURLSchemes</key>
            <array>
                <string>modrinth</string>
            </array>
        </dict>
        <dict>
            <key>CFBundleURLName</key>
            <string>PrismLauncher</string>
            <key>CFBundleURLSchemes</key>
            <array>
                <string>prismlauncher</string>
            </array>
        </dict>
    </array>
</dict>
</plist>
EOF

plutil -lint "${CONTENTS}/Info.plist"

echo "==> Step 6: Code sign (${SIGN_IDENTITY})"
if [[ "${SIGN_IDENTITY}" == "-" ]]; then
    ENTITLEMENTS="${REPO_ROOT}/program_info/AdhocSignedApp.entitlements"
    codesign --force --deep --sign - --entitlements "${ENTITLEMENTS}" "${APP_BUNDLE}"
else
    ENTITLEMENTS="${REPO_ROOT}/program_info/App.entitlements"
    codesign --force --deep --options runtime --sign "${SIGN_IDENTITY}" --entitlements "${ENTITLEMENTS}" "${APP_BUNDLE}"
fi

codesign --verify --deep --strict "${APP_BUNDLE}"
echo "==> Packaged and verified: ${APP_BUNDLE}"

if [[ "${CREATE_DMG}" -eq 1 ]]; then
    DMG_PATH="${DIST_DIR}/PrismLauncher-${VERSION}-macOS.dmg"
    DMG_SRC="$(mktemp -d "${TMPDIR:-/tmp}/prism-dmg.XXXXXX")"
    trap 'rm -rf "${DMG_SRC}"' EXIT
    cp -R "${APP_BUNDLE}" "${DMG_SRC}/"
    ln -s /Applications "${DMG_SRC}/Applications"
    rm -f "${DMG_PATH}"
    hdiutil create \
        -volname "Prism Launcher ${VERSION}" \
        -srcfolder "${DMG_SRC}" \
        -ov -format ULMO \
        "${DMG_PATH}"
    echo "==> Created DMG: ${DMG_PATH}"
fi
