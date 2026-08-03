#!/usr/bin/env bash
#
# Release.sh — Compila y firma un APK Release de TachiyomiSY
# para la Alcatel OneTouch Pop 7 LTE (Android 6, ARMv7 de 32 bits).
#
# Uso:
#   ./Release.sh                 # usa los valores por defecto
#   KEYSTORE_PASS=... ./Release.sh
#
# Variables configurables (todas con valor por defecto):
#   KEYSTORE_FILE   ruta del keystore (se crea si no existe)
#   KEYSTORE_PASS   password del keystore
#   KEY_ALIAS       alias de la clave
#   KEY_PASS        password de la clave (por defecto = KEYSTORE_PASS)
#   JAVA_HOME       JDK a usar (busca JDK 17/21 si no se define)
#   ANDROID_HOME    raiz del Android SDK (o ANDROID_SDK_ROOT)
#   GRADLE_TASKS    tareas de gradle a ejecutar (default: :app:assembleRelease)

set -euo pipefail

# ---------------------------------------------------------------------------
# 0. Resolución de entorno
# ---------------------------------------------------------------------------

# JDK 17+ requerido por AGP 9.x
if [[ -z "${JAVA_HOME:-}" ]]; then
    for jdk in /usr/lib/jvm/java-21-openjdk-amd64 /usr/lib/jvm/java-17-openjdk-amd64 \
               /usr/lib/jvm/openjdk-21 /usr/lib/jvm/openjdk-17; do
        if [[ -x "$jdk/bin/java" ]]; then
            JAVA_HOME="$jdk"
            break
        fi
    done
fi
if [[ -z "${JAVA_HOME:-}" || ! -x "$JAVA_HOME/bin/java" ]]; then
    echo "[ERROR] No se encontró un JDK 17+. Define JAVA_HOME." >&2
    exit 1
fi
export JAVA_HOME
echo ">> JDK: $JAVA_HOME"

# Android SDK
ANDROID_HOME="${ANDROID_HOME:-${ANDROID_SDK_ROOT:-$HOME/Android/Sdk}}"
if [[ ! -d "$ANDROID_HOME" ]]; then
    echo "[ERROR] No se encontró el Android SDK en '$ANDROID_HOME'. Define ANDROID_HOME." >&2
    exit 1
fi
export ANDROID_HOME ANDROID_SDK_ROOT="$ANDROID_HOME"
echo ">> SDK: $ANDROID_HOME"

# ---------------------------------------------------------------------------
# 1. Parámetros de firma
# ---------------------------------------------------------------------------

KEYSTORE_FILE="${KEYSTORE_FILE:-release.keystore}"
KEYSTORE_PASS="${KEYSTORE_PASS:-tachiyomi}"
KEY_ALIAS="${KEY_ALIAS:-tachiyomisy}"
KEY_PASS="${KEY_PASS:-$KEYSTORE_PASS}"

# Si no existe el keystore, lo generamos con keytool (RSA 2048, 10000 dias).
if [[ ! -f "$KEYSTORE_FILE" ]]; then
    echo ">> Generando keystore '$KEYSTORE_FILE' (primera vez)..."
    keytool -genkeypair \
        -keystore "$KEYSTORE_FILE" \
        -alias "$KEY_ALIAS" \
        -storepass "$KEYSTORE_PASS" \
        -keypass "$KEY_PASS" \
        -dname "CN=TachiyomiSY, OU=Alcatel, O=Fork, L=City, ST=State, C=VE" \
        -keyalg RSA \
        -keysize 2048 \
        -validity 10000
    echo ">> Keystore creado. GUÁRDALO: las actualizaciones se instalan solo con la misma clave."
else
    echo ">> Usando keystore existente '$KEYSTORE_FILE'"
fi
KEYSTORE_ABS="$(cd "$(dirname "$KEYSTORE_FILE")" && pwd)/$(basename "$KEYSTORE_FILE")"

# ---------------------------------------------------------------------------
# 2. Build con Gradle
# ---------------------------------------------------------------------------

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cd "$ROOT"

GRADLE_TASKS="${GRADLE_TASKS:-:app:assembleRelease}"

echo ">> Ejecutando: ./gradlew $GRADLE_TASKS"
./gradlew $GRADLE_TASKS

# ---------------------------------------------------------------------------
# 3. Firmado del APK
# ---------------------------------------------------------------------------

BUILD_TOOLS_DIR=$(ls -d "$ANDROID_HOME"/build-tools/* 2>/dev/null | sort -V | tail -1)
if [[ -z "$BUILD_TOOLS_DIR" ]]; then
    echo "[ERROR] No se encontró build-tools en el SDK." >&2
    exit 1
fi
ZIPALIGN="$BUILD_TOOLS_DIR/zipalign"
APKSIGNER="$BUILD_TOOLS_DIR/apksigner"
echo ">> Build-tools: $BUILD_TOOLS_DIR"

APK_DIR="$ROOT/app/build/outputs/apk/release"
APK_UNSIGNED=$(ls "$APK_DIR"/app-*-release-unsigned.apk 2>/dev/null | head -1)
if [[ -z "$APK_UNSIGNED" ]]; then
    echo "[ERROR] No se encontró el APK sin firmar en $APK_DIR" >&2
    echo "        Buscando artefactos generados:" >&2
    ls "$APK_DIR" >&2 || true
    exit 1
fi

APK_ALIGNED="${APK_UNSIGNED%.apk}-aligned.apk"
APK_SIGNED="$APK_DIR/TachiyomiSY-armeabi-v7a-release.apk"

echo ">> Firmando: $(basename "$APK_UNSIGNED")"
"$ZIPALIGN" -p -f 4 "$APK_UNSIGNED" "$APK_ALIGNED"

# Android 6 requiere esquema v1 (JAR); v2/v3 para Android 7+.
"$APKSIGNER" sign \
    --ks "$KEYSTORE_ABS" \
    --ks-pass "pass:$KEYSTORE_PASS" \
    --ks-key-alias "$KEY_ALIAS" \
    --key-pass "pass:$KEY_PASS" \
    --v1-signing-enabled true \
    --v2-signing-enabled true \
    --v3-signing-enabled true \
    --out "$APK_SIGNED" \
    "$APK_ALIGNED"

rm -f "$APK_ALIGNED"

echo
echo "=================================================="
echo " APK listo: $APK_SIGNED"
echo " Verificación de firma:"
"$APKSIGNER" verify --print-certs "$APK_SIGNED" | head -5
echo "=================================================="
