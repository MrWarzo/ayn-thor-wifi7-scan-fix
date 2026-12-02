# AYN Thor: Wi-Fi network list empty, root cause found (infinite loop in Wi-Fi 7 Multi-Link parser)

## Device

- AYN Thor, firmware `Thor_V1.0.0.377_20260206_165408_user` (Android 13, build TKQ1.231222.001)
- Wi-Fi module APEX `com.android.wifi` versionCode `330400000` (factory, never updated)
- WLAN: KIWI v2, host driver `5.2.1.66C`, firmware `WLAN.HMT.1.1-03262`
- Not rooted, bootloader locked.

## Symptom

Intermittently, the Wi-Fi settings page shows no networks at all. Adding a network manually by SSID still
connects. Toggling Wi-Fi off/on does not help; only a reboot does. Turning Wi-Fi off before shutdown does not
prevent it.

## Root cause

When the bug is present, the `WifiScanningService` thread of `system_server` is stuck in an infinite loop at
100% CPU (one full core, so extra heat and battery drain). Java stack from `adb bugreport` ("VM TRACES JUST NOW"):

```
"WifiScanningService" prio=5 tid=93 Runnable
  | state=R schedstat=( 201196908524 119695886 343 ) utm=20119 stm=0 core=3 HZ=100
  at com.android.server.wifi.util.InformationElementUtil$MultiLink.parseLinkInfoField(InformationElementUtil.java:975)
  at com.android.server.wifi.util.InformationElementUtil$MultiLink.from(InformationElementUtil.java:1096)
  at com.android.server.wifi.hotspot2.NetworkDetail.<init>(NetworkDetail.java:261)
  at com.android.server.wifi.WifiNative.convertNativeScanResults(WifiNative.java:1837)
  at com.android.server.wifi.WifiNative.getScanResults(WifiNative.java:1750)
  at com.android.server.wifi.scanner.WificondScannerImpl.pollLatestScanData(WificondScannerImpl.java:396)
  - locked <0x031346e7> (a java.lang.Object)
  at com.android.server.wifi.scanner.WificondScannerImpl.handleMessage(WificondScannerImpl.java:303)
```

The same stack also appears in the device's older ANR trace `/data/anr/anr_2026-11-03-08-24-48-507`.

The thread holds the scanner lock and never returns. No more scan results reach the framework, so the list
in Settings becomes empty, and `dumpsys wifiscanner` times out. The driver and `wpa_supplicant` keep working, so
a manual connection still succeeds because wpa_supplicant runs its own scan.

It does not matter which network the user connects to: every scanned network is parsed, so one Wi-Fi 7 MLO
access point in range is enough, even when the user connects to a Wi-Fi 6, 5 or 4 network.

Tested in the stuck state: Wi-Fi off/on does not help (the thread stays at 100% CPU) and the console then no
longer auto-connects to saved networks, since auto-connect needs scan results. `am restart` is not allowed from
adb shell. Only a full reboot clears it.

## Code defect and upstream fix

Line 975 is the `while` loop of `MultiLink.parseLinkInfoField()` in AOSP Android 13
(`packages/modules/Wifi`, branches `android13-release` to `android13-qpr3-s9-release`):

```java
while (ie.bytes.length >= startOffset + PER_STA_SUB_ELEMENT_MIN_LEN) {
    int subElementId = ie.bytes[startOffset] & Constants.BYTE_MASK;
    int subElementLen = ie.bytes[startOffset + 1] & Constants.BYTE_MASK;
    if (ie.bytes.length < startOffset + subElementLen) { return false; }
    if (subElementId != PER_STA_SUB_ELEMENT_ID) {
        startOffset += subElementLen;   // no progress when subElementLen == 0
        continue;
    }
    ...
    startOffset += subElementLen;
}
```

When the parser reads a sub-element length of 0, `startOffset` never advances, so the loop never ends. The
offset also seems to skip `subElementLen` bytes without the 2-byte sub-element header, so after a per-STA
profile the parser lands inside the previous profile's data. A zero byte there is enough to trigger the loop.

AOSP fixed the hang in Android 14 (`android14-release` and later):

```java
// Expectation here is IE has enough length to parse and non-zero sub-element length.
if (ie.bytes.length < startOffset + subElementLen || subElementLen == 0) {
```

This is the only change to this function between the last Android 13 branch and `android14-release`.

**Requested fix:** backport this guard to the Thor `com.android.wifi` module, along with any related
Multi-Link parsing fixes. The Odin 2 family may share the same Android 13 Wi-Fi module and should be checked.

**Verified on the device:** a `service-wifi.jar` with the equivalent guard (a sub-element length of 0 makes
`parseLinkInfoField()` return false, 23 Dalvik code units changed in that single method, nothing else) was
bind-mounted over the stock file, then the framework was restarted. The hang stopped, and repeated forced
scans next to the same Wi-Fi 7 router no longer froze the scanner. Over 12 forced scans (6 minutes), 10 scans
returned at least one Multi-Link element that makes the stock Android 13 parser loop forever when replayed
offline. With the fixed parser, every scan returned 12 to 16 networks and the `WifiScanningService` thread
stayed idle (0% CPU).

## Trigger and reproduction

- The trigger is a Wi-Fi 7 (802.11be) MLO access point whose beacons or probe responses carry a Basic
  Multi-Link element with Link Info (per-STA profile) sub-elements. Here it is an ISP Wi-Fi 7 router with a
  3-link MLO network (2.4 / 5 / 6 GHz).
- The bug is intermittent because it depends on the exact content of the frames received during a scan.
- Captured example (MAC addresses removed): a 254-byte Basic Multi-Link element whose Common Info is 13
  bytes, followed by a per-STA profile sub-element (ID 0, length 169). The parser skips 169 bytes instead of
  171 (it ignores the 2-byte sub-element header), so it lands on the last two bytes of that profile,
  `0xC9 0x00`. It reads them as sub-element ID 201 with length 0, and `startOffset` never advances again.
  Replaying the Android 13 parser offline on this element loops forever; the other ML elements from the
  same router (Common Info only, no Link Info) parse fine.
- To reproduce near such an access point, force scans with `adb shell cmd wifi start-scan` every 30 s, then
  check `adb shell top -H -b -n 1 -p $(pidof system_server)`. The `WifiScanningSer` thread goes to 100% CPU
  and stays there. Here it reproduced on a forced scan 7 minutes after boot.

## Workarounds available to users today

- Reboot the console. The bug can come back at the next scan.
- Disable MLO (or the Wi-Fi 7 network) on the router. This only helps where that router is the trigger.

## Data available on request

Full `adb bugreport` taken while the bug was present, plus a reference capture taken while Wi-Fi was working.
They contain personal network data and can be shared privately with AYN on request.
