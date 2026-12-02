# AYN Thor: fix for the empty Wi-Fi network list

On the AYN Thor (stock firmware `Thor_V1.0.0.377`, Android 13), the Wi-Fi network list sometimes stays
empty, while adding a network by hand still connects. This repository has the root cause, the evidence, and
**Thor Wi-Fi Fix**, an app that fixes it without Magisk, bootloader changes or flashing.

**Report for AYN:** [report_AYN_en.md](report_AYN_en.md)

## The bug

- A Wi-Fi 7 (802.11be) MLO access point in range can send a Basic Multi-Link element that makes Android's
  Wi-Fi scanning thread (`WifiScanningService`, in `system_server`) loop forever in
  `InformationElementUtil$MultiLink.parseLinkInfoField()`.
- The thread then holds the scanner lock at 100% CPU (one full core, so heat and battery drain), no scan
  results ever reach Android again, and the list stays empty until a reboot.
- It does not matter which network you connect to: every network seen in a scan is parsed, so one Wi-Fi 7
  router nearby is enough. Turning Wi-Fi off and on does not help.
- Manual connection still works because `wpa_supplicant` runs its own scan.
- AOSP fixed this in Android 14 with a one-line guard (`|| subElementLen == 0`). The Thor still ships the
  Android 13 Wi-Fi module. Details, stack traces and the captured frame are in the report.

## The fix app

Thor Wi-Fi Fix builds a patched copy of the stock `service-wifi.jar` on the device (the Android 14 guard,
23 Dalvik code units in that one method), bind-mounts it over the original, and restarts the Android
framework when needed. It uses the root script service that ships in AYN's stock firmware (`PServerBinder`),
the same one community Wi-Fi scripts use.

- **On-demand mode (default):** at boot the fix is mounted with no restart. A small watcher checks every 10 s
  whether the Wi-Fi scanning thread is stuck. If the bug shows up, Android restarts (about 15 s) as soon as
  the screen goes to sleep, or right away if you tap the notification. It never interrupts a game.
- **Preventive mode:** restarts Android once at every boot, so the bug can never happen.
- **Safe by design:** it only runs on firmware 377 and checks the SHA-256 of the stock file before and after
  patching. It never writes to system partitions. If Android does not come back cleanly after a restart, it
  undoes everything and suspends itself. Uninstalling the app and rebooting restores the stock state.
- **Battery:** the watcher uses about 75 ms of CPU per minute while the screen is on, and nothing in deep
  sleep. It stops once the fix is active. The bug itself keeps a whole CPU core at 100%.
- **Dual screen:** it restarts SurfaceFlinger together with Android. Restarting only the Android framework
  could swap the top and bottom screens. If the screens are ever swapped, use "Remettre les écrans dans
  l'ordre" in the app, or reboot.

Tested on one Thor (firmware 1.0.0.377). Over 12 forced scans next to a Wi-Fi 7 router, 10 contained a
frame that hangs the stock code. None hung with the fix.

### Install

1. Download `thor-wifi-fix.apk` from [Releases](../../releases) and install it.
2. Open "Thor Wi-Fi Fix" once and allow notifications.
3. That's it. The app screen shows the state ("Correctif : prêt" or "ACTIF") and has buttons to repair now,
   switch modes, or disable it.

The app UI is in French. The app does nothing on other firmware versions. If AYN ships a firmware update,
check whether the bug is fixed before asking for an updated patch.

### Build from source

`app/build.sh` builds the APK without Gradle (Android build-tools 36, platform android-37, JDK 17). It creates
a local signing key on first run.

## Repository contents

| Path | What |
| --- | --- |
| `report_AYN_en.md` | Bug report for AYN: root cause, upstream fix, evidence, reproduction |
| `app/` | Thor Wi-Fi Fix source (Java + root shell script `assets/fix.sh`) |
| `tools/patch_wifi_jar.py` | Same patch, offline, on a `service-wifi.jar` pulled from the device |
| `tools/dexdis.py` | Minimal dex disassembler used to find and check the patch |
| `tools/ml_sim.py` | Replays the Android 13 Multi-Link parser on IEs from `dumpsys wifiscanner` |
| `capture.sh` | adb capture script for this bug (state, logs, bugreport, repro); French messages |
| `NOTES.md` | Full diagnostic notes (French) |

## Disclaimer

Unofficial, provided as is, use at your own risk. On this firmware SELinux is permissive and any installed
app can run root commands through AYN's `PServerBinder` service. That is what makes this fix possible, but
it also means you should only install apps you trust.

## En français

Correctif du bug AYN Thor « liste Wi-Fi vide » (firmware 377) : un réseau Wi-Fi 7 à proximité fait
boucler à l'infini le scan Wi-Fi d'Android 13. L'appli Thor Wi-Fi Fix monte une version corrigée du fichier
Wi-Fi au démarrage et relance Android seulement si le bug apparaît (à la mise en veille ou via la
notification). Pas de Magisk, pas de flash. Désinstaller puis redémarrer remet tout d'origine. Les notes
complètes du diagnostic sont dans `NOTES.md`.
