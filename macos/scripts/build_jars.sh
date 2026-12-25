#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
MACOS_DIR="$(cd "${SCRIPT_DIR}/.." && pwd)"
REPO_ROOT="$(cd "${MACOS_DIR}/.." && pwd)"
OUT_DIR="${MACOS_DIR}/Resources/jars"
BUILD_TMP="$(mktemp -d "${TMPDIR:-/tmp}/prism-jars.XXXXXX")"
trap 'rm -rf "${BUILD_TMP}"' EXIT

find_jdk_bin() {
    if [[ -n "${JAVA_HOME:-}" && -x "${JAVA_HOME}/bin/javac" ]]; then
        echo "${JAVA_HOME}/bin"
        return 0
    fi
    for candidate in \
        /opt/homebrew/opt/openjdk@21/bin \
        /opt/homebrew/opt/openjdk@17/bin \
        /opt/homebrew/opt/openjdk@25/bin \
        /opt/homebrew/opt/openjdk/bin \
        /usr/local/opt/openjdk@21/bin \
        /usr/local/opt/openjdk@17/bin; do
        if [[ -x "${candidate}/javac" && -x "${candidate}/jar" ]]; then
            echo "${candidate}"
            return 0
        fi
    done
    if command -v javac >/dev/null 2>&1 && command -v jar >/dev/null 2>&1; then
        dirname "$(command -v javac)"
        return 0
    fi
    echo "Error: Could not find javac/jar. Install OpenJDK (e.g. brew install openjdk@21)." >&2
    return 1
}

JDK_BIN="$(find_jdk_bin)"
JAVAC="${JDK_BIN}/javac"
JAR="${JDK_BIN}/jar"

echo "Using JDK: ${JDK_BIN}"
mkdir -p "${OUT_DIR}"

LAUNCHER_DIR="${REPO_ROOT}/libraries/launcher"
JAVACHECK_DIR="${REPO_ROOT}/libraries/javacheck"

# 1. Build NewLaunch.jar
echo "Building NewLaunch.jar..."
NEWLAUNCH_CLASSES="${BUILD_TMP}/newlaunch"
mkdir -p "${NEWLAUNCH_CLASSES}"
NEWLAUNCH_SRCS=(
    "${LAUNCHER_DIR}/org/prismlauncher/EntryPoint.java"
    "${LAUNCHER_DIR}/org/prismlauncher/launcher/Launcher.java"
    "${LAUNCHER_DIR}/org/prismlauncher/launcher/impl/AbstractLauncher.java"
    "${LAUNCHER_DIR}/org/prismlauncher/launcher/impl/StandardLauncher.java"
    "${LAUNCHER_DIR}/org/prismlauncher/exception/ParameterNotFoundException.java"
    "${LAUNCHER_DIR}/org/prismlauncher/exception/ParseException.java"
    "${LAUNCHER_DIR}/org/prismlauncher/utils/Parameters.java"
    "${LAUNCHER_DIR}/org/prismlauncher/utils/ReflectionUtils.java"
    "${LAUNCHER_DIR}/org/prismlauncher/utils/logging/Level.java"
    "${LAUNCHER_DIR}/org/prismlauncher/utils/logging/Log.java"
    "${LAUNCHER_DIR}/org/prismlauncher/legacy/LegacyProxy.java"
)
# Also include any additional helper java files referenced by EntryPoint (e.g. SystemProperties.java)
if [[ -f "${LAUNCHER_DIR}/org/prismlauncher/SystemProperties.java" ]]; then
    NEWLAUNCH_SRCS+=("${LAUNCHER_DIR}/org/prismlauncher/SystemProperties.java")
fi

"${JAVAC}" --release 8 -encoding UTF-8 -sourcepath "${LAUNCHER_DIR}" -d "${NEWLAUNCH_CLASSES}" "${NEWLAUNCH_SRCS[@]}"
"${JAR}" cfe "${OUT_DIR}/NewLaunch.jar" org.prismlauncher.EntryPoint -C "${NEWLAUNCH_CLASSES}" .

# 2. Build NewLaunchLegacy.jar
echo "Building NewLaunchLegacy.jar..."
LEGACY_CLASSES="${BUILD_TMP}/newlaunch-legacy"
mkdir -p "${LEGACY_CLASSES}"
LEGACY_SRCS=(
    "${LAUNCHER_DIR}/legacy/org/prismlauncher/legacy/LegacyFrame.java"
    "${LAUNCHER_DIR}/legacy/org/prismlauncher/legacy/LegacyLauncher.java"
    "${LAUNCHER_DIR}/legacy/org/prismlauncher/legacy/fix/online/Handler.java"
    "${LAUNCHER_DIR}/legacy/org/prismlauncher/legacy/fix/online/OnlineFixes.java"
    "${LAUNCHER_DIR}/legacy/org/prismlauncher/legacy/fix/online/OnlineModeFix.java"
    "${LAUNCHER_DIR}/legacy/org/prismlauncher/legacy/fix/online/SkinFix.java"
    "${LAUNCHER_DIR}/legacy/org/prismlauncher/legacy/utils/Base64.java"
    "${LAUNCHER_DIR}/legacy/org/prismlauncher/legacy/utils/api/MojangApi.java"
    "${LAUNCHER_DIR}/legacy/org/prismlauncher/legacy/utils/api/Texture.java"
    "${LAUNCHER_DIR}/legacy/org/prismlauncher/legacy/utils/json/JsonParseException.java"
    "${LAUNCHER_DIR}/legacy/org/prismlauncher/legacy/utils/json/JsonParser.java"
    "${LAUNCHER_DIR}/legacy/org/prismlauncher/legacy/utils/url/ByteArrayUrlConnection.java"
    "${LAUNCHER_DIR}/legacy/org/prismlauncher/legacy/utils/url/UrlUtils.java"
    "${LAUNCHER_DIR}/legacy/net/minecraft/Launcher.java"
    "${LAUNCHER_DIR}/legacy/org/prismlauncher/legacy/LegacyProxy.java"
)

"${JAVAC}" --release 8 -encoding UTF-8 -cp "${OUT_DIR}/NewLaunch.jar" -sourcepath "${LAUNCHER_DIR}/legacy" -d "${LEGACY_CLASSES}" "${LEGACY_SRCS[@]}"
"${JAR}" cf "${OUT_DIR}/NewLaunchLegacy.jar" -C "${LEGACY_CLASSES}" .

# 3. Build JavaCheck.jar
echo "Building JavaCheck.jar..."
JAVACHECK_CLASSES="${BUILD_TMP}/javacheck"
mkdir -p "${JAVACHECK_CLASSES}"
"${JAVAC}" --release 8 -encoding UTF-8 -d "${JAVACHECK_CLASSES}" "${JAVACHECK_DIR}/JavaCheck.java"
"${JAR}" cfe "${OUT_DIR}/JavaCheck.jar" JavaCheck -C "${JAVACHECK_CLASSES}" .

echo "Built JARs in ${OUT_DIR}:"
ls -lh "${OUT_DIR}/NewLaunch.jar" "${OUT_DIR}/NewLaunchLegacy.jar" "${OUT_DIR}/JavaCheck.jar"
