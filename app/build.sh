#!/usr/bin/env bash
# Construit app/build/thor-wifi-fix.apk sans Gradle (SDK Android + JDK 17 locaux).
set -euo pipefail
cd "$(dirname "$0")"

SDK=${ANDROID_SDK:-/usr/local/share/android-commandlinetools}
BT=$SDK/build-tools/36.0.0
PLAT=$SDK/platforms/android-37.0/android.jar
VERSION_CODE=${VERSION_CODE:-1}
VERSION_NAME=${VERSION_NAME:-1.0}
KS=keystore.jks            # clé de signature perso, hors git
KS_PASS=thorwififix

rm -rf build
mkdir -p build/classes

"$BT/aapt2" link -o build/base.apk --manifest AndroidManifest.xml -I "$PLAT" -A assets \
  --min-sdk-version 26 --target-sdk-version 28 \
  --version-code "$VERSION_CODE" --version-name "$VERSION_NAME"

javac -source 8 -target 8 -bootclasspath "$PLAT" -Xlint:-options -encoding UTF-8 \
  -d build/classes $(find src -name '*.java')

"$BT/d8" --min-api 26 --release --lib "$PLAT" --output build $(find build/classes -name '*.class')

(cd build && zip -q -X base.apk classes.dex)
"$BT/zipalign" -f -p 4 build/base.apk build/aligned.apk

if [ ! -f "$KS" ]; then
  keytool -genkeypair -keystore "$KS" -storepass "$KS_PASS" -keypass "$KS_PASS" -alias thor \
    -keyalg RSA -keysize 2048 -validity 10000 -dname "CN=Thor Wi-Fi Fix" >/dev/null 2>&1
fi
"$BT/apksigner" sign --ks "$KS" --ks-pass "pass:$KS_PASS" --out build/thor-wifi-fix.apk build/aligned.apk
"$BT/apksigner" verify build/thor-wifi-fix.apk
ls -la build/thor-wifi-fix.apk
