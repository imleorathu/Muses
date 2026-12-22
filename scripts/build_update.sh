#!/usr/bin/env bash
# Produce all signed GitHub assets in a new directory. Publishing stays manual.
set -euo pipefail
cd "$(dirname "$0")/.."
: "${ANDROID_HOME:?Set ANDROID_HOME to the Android SDK}"
: "${JAVA_HOME:?Set JAVA_HOME to a full JDK 25}"
if [[ ! -x "$JAVA_HOME/bin/jlink" || "$#" -lt 1 ]]; then
  echo "Usage: scripts/build_update.sh OUTPUT_DIRECTORY [--minimum CODE] [--critical]" >&2
  exit 2
fi
export MUSES_DISCORD_SDK=0 MUSES_UPDATE_STAGING=0
export PATH="$JAVA_HOME/bin:$PATH"
export GRADLE_OPTS="${GRADLE_OPTS:-} -Dorg.gradle.daemon=false -Dorg.gradle.java.home=$JAVA_HOME"
fvm flutter pub get
fvm dart scripts/gen_l10n.dart
fvm flutter build apk --release --target-platform android-arm,android-arm64
python3 scripts/prepare_update.py "$@"
