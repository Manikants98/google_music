#!/bin/bash
set -e

# ==============================================================================
# 🎵 GOOGLE MUSIC - ALL-IN-ONE RELEASE BUILD PIPELINE
#
# Features:
#   1. Automatic Multi-File Version Bumping (pubspec, update service, Android)
#   2. Release Android APK Compilation (google_music.apk)
#   3. Release macOS DMG Packaging (google_music.dmg)
#   4. Beautiful Colored Metrics & Summary Table
#
# Usage:
#   ./scripts/build_all.sh                 # Builds with current version
#   ./scripts/build_all.sh 1.0.7-beta.4    # Auto-bumps version & builds
#   ./scripts/build_all.sh v1.0.7-beta.4   # Supports leading 'v'
#   ./scripts/build_all.sh 1.0.7-beta.4+14 # Explicit build number
# ==============================================================================

# Ensure Flutter is in PATH
export PATH="$PATH:/c/Users/lenovo/flutter/bin:/Users/mkx/flutter/bin:/usr/local/bin:/opt/homebrew/bin"

# Cross-platform in-place sed helper
sedi() {
  if [[ "$OSTYPE" == "darwin"* ]]; then
    sed -i '' "$@"
  else
    sed -i "$@"
  fi
}

# ANSI Color Codes
BOLD="\033[1m"
DIM="\033[2m"
CYAN="\033[36m"
GREEN="\033[32m"
YELLOW="\033[33m"
BLUE="\033[34m"
RED="\033[31m"
MAGENTA="\033[35m"
RESET="\033[0m"

START_TIME=$(date +%s)

print_banner() {
  echo -e "${CYAN}${BOLD}"
  echo "╔═══════════════════════════════════════════════════════════════╗"
  echo "║                🎵 GOOGLE MUSIC RELEASE BUILD                  ║"
  echo "║                  Automated Release Pipeline                   ║"
  echo "╚═══════════════════════════════════════════════════════════════╝"
  echo -e "${RESET}"
}

print_banner

# ------------------------------------------------------------------------------
# STEP 1: VERSION RESOLUTION & AUTO-UPDATE
# ------------------------------------------------------------------------------
INPUT_VERSION="$1"

if [ -n "$INPUT_VERSION" ]; then
  # Strip leading 'v'
  CLEAN_INPUT="${INPUT_VERSION#v}"

  if [[ "$CLEAN_INPUT" == *"+"* ]]; then
    VERSION_NAME="${CLEAN_INPUT%+*}"
    BUILD_NUMBER="${CLEAN_INPUT#*+}"
  else
    VERSION_NAME="$CLEAN_INPUT"
    # Auto-increment build number from pubspec.yaml
    CURRENT_VERSION=$(grep "^version:" pubspec.yaml | head -n 1 | awk '{print $2}')
    if [[ "$CURRENT_VERSION" == *"+"* ]]; then
      CURRENT_BUILD="${CURRENT_VERSION#*+}"
      BUILD_NUMBER=$((CURRENT_BUILD + 1))
    else
      BUILD_NUMBER=1
    fi
  fi

  FULL_VERSION="${VERSION_NAME}+${BUILD_NUMBER}"

  echo -e "${MAGENTA}${BOLD}⚙️  [1/3] Bumping Project Version to ${FULL_VERSION}...${RESET}"

  # 1. Update pubspec.yaml
  sedi "s/^version: .*/version: ${FULL_VERSION}/" pubspec.yaml
  echo -e "   ${GREEN}✓${RESET} pubspec.yaml -> ${BOLD}${FULL_VERSION}${RESET}"

  # 2. Update lib/core/update/app_update_service.dart
  UPDATE_SERVICE="lib/core/update/app_update_service.dart"
  if [ -f "$UPDATE_SERVICE" ]; then
    sedi "s/static const String currentAppVersion = '[^']*';/static const String currentAppVersion = '${VERSION_NAME}';/" "$UPDATE_SERVICE"
    echo -e "   ${GREEN}✓${RESET} AppUpdateService -> ${BOLD}${VERSION_NAME}${RESET}"
  fi

  # 3. Update android/app/src/main/kotlin/com/mkx/google_music/MainActivity.kt
  MAIN_ACTIVITY="android/app/src/main/kotlin/com/mkx/google_music/MainActivity.kt"
  if [ -f "$MAIN_ACTIVITY" ]; then
    sedi "s/pInfo\.versionName ?: \"[^\"]*\"/pInfo.versionName ?: \"${VERSION_NAME}\"/" "$MAIN_ACTIVITY"
    sedi "s/result\.success(\"[^\"]*\")/result.success(\"${VERSION_NAME}\")/" "$MAIN_ACTIVITY"
    echo -e "   ${GREEN}✓${RESET} MainActivity.kt -> ${BOLD}${VERSION_NAME}${RESET}"
  fi

  # 4. Update android/local.properties
  LOCAL_PROPERTIES="android/local.properties"
  if [ -f "$LOCAL_PROPERTIES" ]; then
    if grep -q "^flutter.versionName=" "$LOCAL_PROPERTIES"; then
      sedi "s/^flutter\.versionName=.*/flutter.versionName=${VERSION_NAME}/" "$LOCAL_PROPERTIES"
    else
      echo "flutter.versionName=${VERSION_NAME}" >> "$LOCAL_PROPERTIES"
    fi
    if grep -q "^flutter.versionCode=" "$LOCAL_PROPERTIES"; then
      sedi "s/^flutter\.versionCode=.*/flutter.versionCode=${BUILD_NUMBER}/" "$LOCAL_PROPERTIES"
    else
      echo "flutter.versionCode=${BUILD_NUMBER}" >> "$LOCAL_PROPERTIES"
    fi
    echo -e "   ${GREEN}✓${RESET} local.properties -> ${BOLD}v${VERSION_NAME} (${BUILD_NUMBER})${RESET}"
  fi
else
  FULL_VERSION=$(grep "^version:" pubspec.yaml | head -n 1 | awk '{print $2}')
  VERSION_NAME="${FULL_VERSION%+*}"
  BUILD_NUMBER="${FULL_VERSION#*+}"
  echo -e "${MAGENTA}${BOLD}ℹ️  [1/3] Using Current Version: ${FULL_VERSION}${RESET}"
  echo -e "   ${DIM}(Tip: Pass version argument to auto-bump, e.g. ./scripts/build_all.sh 1.0.7-beta.4)${RESET}"
fi

echo ""

# ------------------------------------------------------------------------------
# STEP 2: ANDROID RELEASE APK BUILD
# ------------------------------------------------------------------------------
RELEASE_TAG="v${VERSION_NAME}"
RELEASE_DIR="releases/${RELEASE_TAG}"
mkdir -p "$RELEASE_DIR"

APK_OUTPUT="${RELEASE_DIR}/google_music.apk"
DMG_OUTPUT="${RELEASE_DIR}/google_music.dmg"

echo -e "${YELLOW}${BOLD}🤖 [2/3] Building Android Split APKs (arm64-v8a, armeabi-v7a, x86_64)...${RESET}"
flutter build apk --release --split-per-abi --android-skip-build-dependency-validation

APK_DIR="build/app/outputs/flutter-apk"
APK_ARM64="${RELEASE_DIR}/google_music-arm64-v8a.apk"
APK_ARM32="${RELEASE_DIR}/google_music-armeabi-v7a.apk"
APK_X86_64="${RELEASE_DIR}/google_music-x86_64.apk"

if [ -f "${APK_DIR}/app-arm64-v8a-release.apk" ] && [ -f "${APK_DIR}/app-armeabi-v7a-release.apk" ] && [ -f "${APK_DIR}/app-x86_64-release.apk" ]; then
  cp "${APK_DIR}/app-arm64-v8a-release.apk" "$APK_ARM64"
  cp "${APK_DIR}/app-armeabi-v7a-release.apk" "$APK_ARM32"
  cp "${APK_DIR}/app-x86_64-release.apk" "$APK_X86_64"
  SIZE_ARM64=$(ls -lh "$APK_ARM64" | awk '{print $5}')
  SIZE_ARM32=$(ls -lh "$APK_ARM32" | awk '{print $5}')
  SIZE_X86_64=$(ls -lh "$APK_X86_64" | awk '{print $5}')
  echo -e "${GREEN}✓ Android Split APKs built successfully:${RESET}"
  echo -e "  • ${BOLD}${APK_ARM64}${RESET} (${SIZE_ARM64})"
  echo -e "  • ${BOLD}${APK_ARM32}${RESET} (${SIZE_ARM32})"
  echo -e "  • ${BOLD}${APK_X86_64}${RESET} (${SIZE_X86_64})\n"
else
  echo -e "${RED}❌ Android build failed to produce all split APK outputs.${RESET}"
  exit 1
fi

# ------------------------------------------------------------------------------
# STEP 3: macOS RELEASE DMG BUILD
# ------------------------------------------------------------------------------
if [[ "$OSTYPE" == "darwin"* ]]; then
  echo -e "${BLUE}${BOLD}🍏 [3/3] Building macOS Release DMG...${RESET}"
  flutter build macos --release

  MACOS_APP_PATH="build/macos/Build/Products/Release/Google Music.app"
  if [ -d "$MACOS_APP_PATH" ]; then
    rm -f "$DMG_OUTPUT" ./google_music.dmg
    hdiutil create -volname "Google Music" -srcfolder "$MACOS_APP_PATH" -ov -format UDZO "$DMG_OUTPUT" > /dev/null 2>&1
    DMG_SIZE=$(ls -lh "$DMG_OUTPUT" | awk '{print $5}')
    echo -e "${GREEN}✓ macOS DMG packaged successfully: ${BOLD}${DMG_OUTPUT}${RESET} (${DMG_SIZE})\n"
  else
    echo -e "${RED}❌ macOS build failed to produce .app bundle.${RESET}"
    exit 1
  fi
else
  echo -e "${DIM}🍏 [3/3] Skipping macOS DMG build (only available on macOS host)${RESET}\n"
fi

# ------------------------------------------------------------------------------
# BUILD SUMMARY & GITHUB RELEASE INSTRUCTIONS
# ------------------------------------------------------------------------------
END_TIME=$(date +%s)
DURATION=$((END_TIME - START_TIME))
MINUTES=$((DURATION / 60))
SECONDS=$((DURATION % 60))

echo -e "${GREEN}${BOLD}"
echo "================================================================="
echo "🎉 RELEASE BUILD SUCCEEDED IN ${MINUTES}m ${SECONDS}s!"
echo "================================================================="
echo -e "${RESET}"

echo -e "${BOLD}Target Version :${RESET} ${CYAN}${VERSION_NAME} (Build ${BUILD_NUMBER})${RESET}"
echo -e "${BOLD}Release Folder :${RESET} ${CYAN}${RELEASE_DIR}/${RESET}"
echo -e "${BOLD}Git Branch     :${RESET} ${CYAN}$(git branch --show-current)${RESET}"
echo ""
echo -e "${BOLD}Generated Artifacts:${RESET}"
echo -e "  📦 Android ARM64 : ${BOLD}${APK_ARM64}${RESET} (${SIZE_ARM64})"
echo -e "  📦 Android ARM32 : ${BOLD}${APK_ARM32}${RESET} (${SIZE_ARM32})"
echo -e "  📦 Android x86_64: ${BOLD}${APK_X86_64}${RESET} (${SIZE_X86_64})"
if [ -f "$DMG_OUTPUT" ]; then
  echo -e "  💿 macOS DMG     : ${BOLD}${DMG_OUTPUT}${RESET} (${DMG_SIZE})"
fi
echo ""

# Quick GitHub release tip
echo -e "${DIM}To publish this release on GitHub, run:${RESET}"
echo -e "${CYAN}git add . && git commit -m \"chore(release): bump to ${FULL_VERSION}\" && git push origin beta${RESET}"
echo -e "${CYAN}gh release create ${RELEASE_TAG} ${APK_ARM64} ${APK_ARM32} ${APK_X86_64} ${DMG_OUTPUT} --title \"${RELEASE_TAG}\" --prerelease${RESET}"
echo "================================================================="
