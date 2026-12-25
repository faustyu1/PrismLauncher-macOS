# Prism Launcher — Native macOS Edition (Swift 6 + SwiftUI Liquid Glass)

A fully native macOS 26+ SwiftUI implementation of Prism Launcher with Apple's **Liquid Glass** design language, zero Qt dependency, full Swift 6 strict concurrency, and **100% on-disk compatibility** with existing Prism Launcher data (`~/Library/Application Support/PrismLauncher`).

## Highlights
- **Native macOS 26+ Liquid Glass UI**: `NavigationSplitView`, `.inspector`, `GlassEffectContainer`, `.glassEffect(_:in:)`, `.buttonStyle(.glass)` / `.glassProminent`, `.scrollEdgeEffectStyle`, `.backgroundExtensionEffect`, full support for Light/Dark mode, `Reduce Transparency`, and `Reduce Motion`.
- **100% Launch Parity**: Reuses Prism Launcher's Java bootstrap helpers (`NewLaunch.jar`, `NewLaunchLegacy.jar`, `JavaCheck.jar`) directly from `libraries/launcher` and `libraries/javacheck`, with macOS-specific JVM handling (`-XstartOnFirstThread`, `-Xdock:icon`, `-Xdock:name`, Apple Silicon `osx-arm64` / Rosetta rules).
- **100% Disk Format Compatibility**: Compatible with `prismlauncher.cfg` (`QSettings::IniFormat`), `accounts.json` v3 (`0600`), `instgroups.json`, `instance.cfg`, `mmc-pack.json`, `meta/`, `libraries/`, `assets/`, `icons/`, and `java/`. Automatic `.bak` backup before first write.
- **Complete Feature Suite**:
  - Microsoft OAuth (Device Code + native CoreImage QR) + Xbox Live / XSTS / Minecraft Services + Offline profiles
  - Native Metal-backed **SceneKit 3D Skin & Cape Studio** (Classic/Slim, 2nd layer, walk animation, skin upload, cape switcher)
  - Vanilla, Fabric, Quilt, Forge, NeoForge, LiteLoader installation & management
  - Modrinth & CurseForge browsers (mods, modpacks, resource packs, shaders, data packs), Murmur2 fingerprints, bulk Modrinth SHA-512 update checks, `.mrpack` / CurseForge `.zip` / Prism `.zip` import & export, Blocked Mods assistant
  - Full Instance Workspace: streaming Console Log (`mclo.gs` upload with token redaction), Versions, Mods, Packs, NBT Worlds (`level.dat` + `.zip` backup + Quick Play), Servers (`servers.dat` + live `Network.framework` SLP ping), Screenshots Gallery, Notes, Instance Settings, Other Logs (`.log.gz`)
  - Native macOS `Settings` (`⌘,`), `MenuBarExtra` quick launcher, Appcast updater, Deep Links (`prismlauncher://`, `modrinth://`, `curseforge://`), Drag & Drop `.mrpack`/`.zip`

## Requirements
- macOS 26.0+ (Tahoe or newer)
- Xcode 26.0+ / Swift 6.2+
- OpenJDK 17+ (to compile `NewLaunch.jar` and `JavaCheck.jar`)

## Build, Test & Package

```bash
# 1. Compile Java launcher helpers
./macos/scripts/build_jars.sh

# 2. Build release binary
swift build --package-path macos -c release

# 3. Run full Swift Testing suite
swift test --package-path macos

# 4. Package signed Prism Launcher.app (and optional --dmg)
./macos/scripts/package_app.sh --adhoc --release --dmg

# 5. Verify code signature
codesign --verify --deep --strict "macos/dist/Prism Launcher.app"
```

## Safe Testing with an Isolated Data Directory

Pass `--dir <path>` (or set `PRISMLAUNCHER_DATA_DIR`) to run without touching `~/Library/Application Support/PrismLauncher`:

```bash
"macos/dist/Prism Launcher.app/Contents/MacOS/PrismLauncher" --dir /tmp/prism-swift-dev
```
