#!/usr/bin/env bash
# capture.sh : captures de diagnostic du bug "scan Wi-Fi vide" sur AYN Thor.
# Tout reste en local, dans captures/. Rien n'est envoyé ailleurs.
#
# Usage :
#   ./capture.sh               bug présent : capture complète "ko" + bugreport
#   ./capture.sh ko            pareil
#   ./capture.sh ok            capture de référence (Wi-Fi qui marche)
#   ./capture.sh boot          suit un redémarrage depuis le tout début :
#                              lance le script, puis redémarre la console câble branché
#   ./capture.sh boot --reboot pareil mais c'est le script qui redémarre la console
#   ./capture.sh hunt 10       enchaîne jusqu'à 10 redémarrages automatiques,
#                              s'arrête dès que le bug apparaît
#   ./capture.sh repro 20      force un scan toutes les 30 s (max 20) jusqu'au blocage ;
#                              la console reste ensuite bloquée jusqu'au redémarrage
#   ./capture.sh prep          active le log Wi-Fi détaillé et agrandit le buffer logcat
#   ./capture.sh status        état rapide (aucune écriture) ; "BLOQUE" = bug présent
#
# Options : --no-bugreport (pas de bugreport), --bugreport (forcer le bugreport)
# Variables : ADB (chemin adb), ANDROID_SERIAL (numéro de série)

set -u

ADB=${ADB:-/usr/local/share/android-commandlinetools/platform-tools/adb}
SERIAL=${ANDROID_SERIAL:-}   # vide : prend l'unique appareil branché
HERE=$(cd "$(dirname "$0")" && pwd)
CAPDIR="$HERE/captures"

# Durée max d'observation après boot (s) et délai Wi-Fi allumé avant verdict (s)
BOOT_WATCH_MAX=${BOOT_WATCH_MAX:-600}
VERDICT_AFTER_WIFI_ON=${VERDICT_AFTER_WIFI_ON:-75}

if ! "$ADB" devices | grep -q "^$SERIAL"; then
  SERIAL=""   # on prendra l'unique appareil branché
fi
A() { if [ -n "$SERIAL" ]; then "$ADB" -s "$SERIAL" "$@"; else "$ADB" "$@"; fi; }
S() { A shell "$@" 2>&1; }

say() { printf '%s\n' "$*"; }
ts() { date +%Y-%m-%d_%H%M%S; }
notify() {
  printf '\a'
  command -v osascript >/dev/null 2>&1 && osascript -e "display notification \"$1\" with title \"Thor Wi-Fi\"" >/dev/null 2>&1
}

online() { A get-state 2>/dev/null | grep -q device; }

newdir() { local d="$CAPDIR/$(ts)-$1"; mkdir -p "$d"; printf '%s' "$d"; }

# ---------- extraction de compteurs (sur fichiers locaux) ----------

# compte les lignes de résultats (qui commencent par une adresse MAC) d'une section de dumpsys wifiscanner
count_section() { # fichier debut fin
  awk -v s="$2" -v e="$3" '
    index($0, s) == 1 { f = 1; next }
    index($0, e) == 1 { f = 0 }
    f && /^  [0-9a-f][0-9a-f]:/ { n++ }
    END { print n + 0 }' "$1" 2>/dev/null
}
count_fw()     { count_section "$1" "Latest scan results:" "Latest native scan results:"; }
count_native() { count_section "$1" "Latest native scan results:" "Latest native pno scan results:"; }
scanner_state() {
  awk '/^WifiSingleScanStateMachine:/ { f = 1 } f && /^curState=/ { sub("curState=", ""); print; exit }' "$1" 2>/dev/null
}
pno_state() {
  awk '/^WifiPnoScanStateMachine:/ { f = 1 } f && /^curState=/ { sub("curState=", ""); print; exit }' "$1" 2>/dev/null
}

# Charge CPU du thread "WifiScanningSer" de system_server, mesurée sur 2 s.
# Signature du bug : ce thread tourne en boucle infinie à ~100 % CPU.
# Affiche "tid pct total_s" (pct en %, total = temps CPU cumulé en s).
scanner_thread() {
  S 'p=$(pidof system_server); for t in /proc/$p/task/*; do if [ "$(cat $t/comm 2>/dev/null)" = WifiScanningSer ]; then a=$(cut -d" " -f14,15 $t/stat); sleep 2; b=$(cut -d" " -f14,15 $t/stat); echo "${t##*/} $a $b"; fi; done' \
    | tr -d '\r' | awk 'NF == 5 { d = ($4 + $5) - ($2 + $3); printf "%s %d %d\n", $1, d / 2, ($4 + $5) / 100 }'
}
is_stuck() { # "tid pct total" -> vrai si pct >= 80
  [ -n "$1" ] && [ "$(printf '%s' "$1" | awk '{print ($2 >= 80) ? 1 : 0}')" = 1 ]
}
dump_timeout() { grep -q 'DUMP TIMEOUT' "$1" 2>/dev/null; }

# ---------- état rapide (sans rien écrire sur la console) ----------

quick_state() { # affiche une ligne d'état ; ne déclenche aucun scan
  local tmp up wifi fw nat st th flag
  tmp=$(mktemp)
  th=$(scanner_thread)
  S dumpsys -t 5 wifiscanner > "$tmp"
  up=$(S cat /proc/uptime | awk '{printf "%d", $1}')
  wifi=$(S cmd wifi status | head -1 | tr -d '\r')
  fw=$(count_fw "$tmp"); nat=$(count_native "$tmp"); st=$(scanner_state "$tmp")
  flag=""
  if is_stuck "$th" || dump_timeout "$tmp"; then flag=" | BLOQUE (bug)"; fi
  rm -f "$tmp"
  printf 'uptime=%ss | %s | scanner=%s | resultats framework=%s natifs=%s | thread scan: %s%% CPU, %ss cumul%s\n' \
    "$up" "$wifi" "${st:-?}" "$fw" "$nat" "$(echo "$th" | awk '{print $2}')" "$(echo "$th" | awk '{print $3}')" "$flag"
}

# ---------- capture complète ----------

snapshot() { # dossier label avec_bugreport(0/1)
  local d=$1 label=$2 br=$3 t0
  say ">> Capture '$label' dans $d"
  date '+%Y-%m-%d %H:%M:%S %Z' > "$d/host_time.txt"
  A devices -l > "$d/adb_devices.txt" 2>&1
  S cat /proc/uptime > "$d/uptime.txt"
  S "date '+%Y-%m-%d %H:%M:%S %Z'" > "$d/device_time.txt"
  scanner_thread > "$d/scanner_thread_pre.txt"
  S 'top -H -b -n 1 -p $(pidof system_server) | head -14' > "$d/top_system_server_pre.txt"
  S getprop > "$d/getprop.txt"
  S settings list global > "$d/settings_global.txt"
  S settings list secure > "$d/settings_secure.txt"
  S cmd location is-location-enabled > "$d/location_enabled.txt"
  S cmd wifi status > "$d/cmd_wifi_status.txt"
  S cmd wifi get-country-code > "$d/cmd_wifi_country.txt"
  S cmd wifi is-verbose-logging > "$d/cmd_wifi_verbose.txt"
  S 'ps -A -o PID,USER,STIME,ETIME,NAME | grep -iE "wifi|wpa|wificond|cnss|hostapd|system_server|wifiresume|setwificc|o2ptweaks"' > "$d/ps_wifi.txt"
  S 'ip addr show wlan0; ip link' > "$d/ip.txt"
  S 'lshal 2>/dev/null | grep -iE "wifi|wlan|supplicant"; service list | grep -iE "wifi|wlan|supplicant"' > "$d/services_wifi.txt"
  S 'pm list packages -3' > "$d/packages_3rdparty.txt"

  # état tel quel, AVANT de déclencher un scan
  S dumpsys wifinl80211 > "$d/dumpsys_wifinl80211.txt"
  S dumpsys wifiscanner > "$d/dumpsys_wifiscanner_pre.txt"
  S dumpsys wifi > "$d/dumpsys_wifi_pre.txt"
  S cmd wifi list-scan-results > "$d/scan_results_pre.txt"
  S dmesg > "$d/dmesg.txt"
  A logcat -b all -d -v threadtime -v uid > "$d/logcat_all_pre.txt" 2>&1
  A logcat -g -b all > "$d/logcat_buffers.txt" 2>&1

  # test : scan forcé
  t0=$(S "date '+%m-%d %H:%M:%S.000'" | tr -d '\r')
  printf '%s\n' "$t0" > "$d/scan_forced_at.txt"
  S cmd wifi start-scan > "$d/cmd_start_scan.txt"
  say "   scan forcé, attente 12 s..."
  sleep 12
  S cmd wifi list-scan-results > "$d/scan_results_post.txt"
  S dumpsys wifiscanner > "$d/dumpsys_wifiscanner_post.txt"
  S dumpsys wifi > "$d/dumpsys_wifi_post.txt"
  A logcat -b all -d -v threadtime -v uid -t "$t0" > "$d/logcat_all_post_scan.txt" 2>&1
  S dmesg > "$d/dmesg_post.txt"
  scanner_thread > "$d/scanner_thread_post.txt"
  S 'top -H -b -n 1 -p $(pidof system_server) | head -14' > "$d/top_system_server_post.txt"

  summarize "$d" "$label"
  cat "$d/summary.txt"

  if [ "$br" = 1 ]; then
    say ">> bugreport (2 à 5 min, ne débranche pas)..."
    A bugreport "$d/bugreport.zip" > "$d/bugreport.log" 2>&1 && say "   bugreport OK" || say "   bugreport en échec, voir bugreport.log"
  fi
  say ">> Terminé : $d"
}

summarize() { # dossier label
  local d=$1 label=$2 fwready cmm nerr
  fwready=$(grep -m1 'FW ready event received' "$d/dmesg.txt" | sed -E 's/.*\]\[0x[0-9a-f]+\]\[([0-9:.]+)\].*/\1/')
  cmm=$(awk '/^WifiClientModeManager:/ { f = 1 } f && /rec\[0\]/ { match($0, /time=[0-9-]+ [0-9:.]+/); print substr($0, RSTART + 5, RLENGTH - 5); exit }' "$d/dumpsys_wifi_pre.txt")
  nerr=$(grep -cE ' E (WifiNative|WifiVendorHal|wificond|WifiScanningService|WificondScannerImpl|HalDevMgr|WifiHAL|SupplicantStaIfaceHal|WifiScanner|WifiNl80211Manager|WifiHalHidl|WifiService)[ :]' "$d/logcat_all_pre.txt" "$d/logcat_all_post_scan.txt" | awk -F: '{s += $NF} END {print s + 0}')
  {
    echo "===== Résumé : $label ($(basename "$d")) ====="
    echo "Heure hôte             : $(cat "$d/host_time.txt")"
    echo "Uptime console         : $(awk '{printf "%d s", $1}' "$d/uptime.txt")"
    echo "Build                  : $(grep -m1 'ro.build.display.id' "$d/getprop.txt" | sed 's/.*: //')"
    echo "Wi-Fi                  : $(head -1 "$d/cmd_wifi_status.txt" | tr -d '\r')"
    echo "Pays (framework)       : $(tr -d '\r' < "$d/cmd_wifi_country.txt")"
    echo "Pays (driver vu fwk)   : $(grep -m1 'mDriverCountryCode:' "$d/dumpsys_wifi_pre.txt" | sed 's/.*: //')"
    echo "Pays (noyau, wificond) : $(grep -m1 'Current country code from kernel' "$d/dumpsys_wifinl80211.txt" | sed 's/.*: //')"
    echo "Log Wi-Fi détaillé     : $(tr -d '\r' < "$d/cmd_wifi_verbose.txt")"
    echo "Scan toujours dispo    : $(grep -m1 '^wifi_scan_always_enabled=' "$d/settings_global.txt" | cut -d= -f2)"
    echo "Localisation activée   : $(tr -d '\r' < "$d/location_enabled.txt")"
    echo "Interfaces wificond    : $(grep -c '^Interface index' "$d/dumpsys_wifinl80211.txt") ; client wlan0 : $(grep -c 'Dump of client interface' "$d/dumpsys_wifinl80211.txt")"
    echo "--- Avant scan forcé"
    echo "Thread WifiScanningSer : $(awk '{printf "tid %s, %s %% CPU, %s s cumulées", $1, $2, $3}' "$d/scanner_thread_pre.txt")$(is_stuck "$(cat "$d/scanner_thread_pre.txt")" && echo '  <== BLOQUE (bug)')"
    echo "Dump wifiscanner       : $(dump_timeout "$d/dumpsys_wifiscanner_pre.txt" && echo 'TIMEOUT (bug)' || echo ok)"
    echo "Scanner                : single=$(scanner_state "$d/dumpsys_wifiscanner_pre.txt") pno=$(pno_state "$d/dumpsys_wifiscanner_pre.txt")"
    echo "Résultats              : framework=$(count_fw "$d/dumpsys_wifiscanner_pre.txt") natifs=$(count_native "$d/dumpsys_wifiscanner_pre.txt") cmd=$(grep -cE '^  [0-9a-f][0-9a-f]:' "$d/scan_results_pre.txt")"
    echo "--- Après scan forcé ($(cat "$d/scan_forced_at.txt"), réponse : $(tr -d '\r' < "$d/cmd_start_scan.txt" | head -1))"
    echo "Thread WifiScanningSer : $(awk '{printf "tid %s, %s %% CPU, %s s cumulées", $1, $2, $3}' "$d/scanner_thread_post.txt")$(is_stuck "$(cat "$d/scanner_thread_post.txt")" && echo '  <== BLOQUE (bug)')"
    echo "Dump wifiscanner       : $(dump_timeout "$d/dumpsys_wifiscanner_post.txt" && echo 'TIMEOUT (bug)' || echo ok)"
    echo "Scanner                : single=$(scanner_state "$d/dumpsys_wifiscanner_post.txt") pno=$(pno_state "$d/dumpsys_wifiscanner_post.txt")"
    echo "Résultats              : framework=$(count_fw "$d/dumpsys_wifiscanner_post.txt") natifs=$(count_native "$d/dumpsys_wifiscanner_post.txt") cmd=$(grep -cE '^  [0-9a-f][0-9a-f]:' "$d/scan_results_post.txt")"
    echo "--- Chronologie boot"
    echo "Firmware Wi-Fi prêt    : ${fwready:-?} (dmesg)"
    echo "ClientModeManager créé : ${cmm:-?} (framework)"
    echo "Processus              :"
    sed 's/^/    /' "$d/ps_wifi.txt"
    echo "--- Derniers événements WifiScanningService"
    grep -E ' - (addSingleScanRequest|singleScanResults|singleScanFailed|registerScanListener|client connected)|[Ff]ail|[Ee]rror' "$d/dumpsys_wifiscanner_post.txt" | tail -8 | cut -c1-150 | sed 's/^/    /'
    echo "--- Erreurs logcat Wi-Fi (E) : $nerr (détail dans summary_errors.txt)"
  } > "$d/summary.txt"
  grep -hE ' E (WifiNative|WifiVendorHal|wificond|WifiScanningService|WificondScannerImpl|HalDevMgr|WifiHAL|SupplicantStaIfaceHal|WifiScanner|WifiNl80211Manager|WifiHalHidl|WifiService)[ :]' \
    "$d/logcat_all_pre.txt" "$d/logcat_all_post_scan.txt" | head -80 > "$d/summary_errors.txt"
}

# ---------- suivi d'un boot ----------

boot_capture() { # reboot_par_script(0/1) bugreport(auto/0/1) ; retourne 0 si bug vu, 1 sinon
  local doreboot=$1 br=$2 d logpid i up wifi tmp fw nat st t_on verdict now
  d=$(newdir "boot")
  if online; then
    if [ "$doreboot" = 1 ]; then
      say ">> Redémarrage de la console par adb..."
      A reboot
    else
      say ">> Console détectée. Redémarre-la maintenant (câble branché). J'attends..."
    fi
    A wait-for-disconnect 2>/dev/null || true
  fi
  say ">> En attente de la console..."
  A wait-for-device
  say ">> Console visible, enregistrement logcat depuis le début du boot"
  A logcat -b all -v threadtime -v uid > "$d/logcat_boot_stream.txt" 2>&1 &
  logpid=$!
  until [ "$(S getprop sys.boot_completed | tr -d '\r')" = 1 ]; do sleep 1; done
  say ">> Boot terminé (uptime $(S cat /proc/uptime | awk '{printf "%d", $1}') s). Suivi du scan, sans en déclencher :"
  : > "$d/timeline.txt"
  t_on=""; verdict=""
  tmp=$(mktemp)
  i=0
  local th nstuck=0
  while [ $i -lt $((BOOT_WATCH_MAX / 5)) ]; do
    th=$(scanner_thread)
    S dumpsys -t 5 wifiscanner > "$tmp"
    up=$(S cat /proc/uptime | awk '{printf "%d", $1}')
    wifi=$(S cmd wifi status | head -1 | tr -d '\r')
    fw=$(count_fw "$tmp"); nat=$(count_native "$tmp"); st=$(scanner_state "$tmp")
    now=$(date +%H:%M:%S)
    printf '%s uptime=%ss | %s | scanner=%s | framework=%s natifs=%s | thread scan %s%% CPU %ss%s\n' \
      "$now" "$up" "$wifi" "${st:-?}" "$fw" "$nat" "$(echo "$th" | awk '{print $2}')" "$(echo "$th" | awk '{print $3}')" \
      "$(dump_timeout "$tmp" && echo ' | DUMP TIMEOUT')" | tee -a "$d/timeline.txt"
    if is_stuck "$th"; then nstuck=$((nstuck + 1)); else nstuck=0; fi
    if [ "$nstuck" -ge 2 ]; then verdict=ko; break; fi
    case "$wifi" in
      *"is enabled"*) [ -z "$t_on" ] && t_on=$i ;;
      *) t_on="" ;;
    esac
    if [ -n "$t_on" ] && [ "$fw" -gt 0 ] && [ "$i" -gt "$t_on" ]; then verdict=ok; fi
    if [ -n "$t_on" ] && [ $(( (i - t_on) * 5 )) -ge "$VERDICT_AFTER_WIFI_ON" ]; then
      [ "$fw" -gt 0 ] && verdict=ok || verdict=ko
      break
    fi
    [ "$verdict" = ok ] && [ $(( (i - t_on) * 5 )) -ge 20 ] && break
    i=$((i + 1)); sleep 5
  done
  rm -f "$tmp"
  [ -z "$verdict" ] && verdict=indetermine
  kill "$logpid" 2>/dev/null; wait "$logpid" 2>/dev/null
  case "$verdict" in
    ko) notify "Bug Wi-Fi détecté, capture en cours"; say ">> BUG DETECTE : aucun résultat de scan $VERDICT_AFTER_WIFI_ON s après l'allumage du Wi-Fi" ;;
    ok) say ">> Boot OK : le scan renvoie des réseaux" ;;
    *)  say ">> Verdict indéterminé (Wi-Fi jamais allumé ?)" ;;
  esac
  local mkbr=0
  if [ "$br" = 1 ] || { [ "$br" = auto ] && [ "$verdict" = ko ]; }; then mkbr=1; fi
  snapshot "$d" "boot-$verdict" "$mkbr"
  mv "$d" "$d-$verdict" && say ">> Dossier : $d-$verdict"
  [ "$verdict" = ko ]
}

# ---------- préparation ----------

prep() {
  say ">> Log Wi-Fi détaillé (verbose logging)"
  S cmd wifi set-verbose-logging enabled
  say "   état : $(S cmd wifi is-verbose-logging | tr -d '\r')"
  say ">> Buffers logcat à 16 Mo (valable jusqu'au prochain redémarrage)"
  A logcat -b all -G 16M 2>&1
  A logcat -g -b main,system,crash,events,radio 2>&1 | sed 's/^/   /'
  say "   Pour que la taille survive au redémarrage : Options pour les développeurs >"
  say "   Taille des tampons de l'enregistreur > 16 M (réglage persistant, réversible)."
}

# ---------- main ----------

mode=${1:-ko}; shift 2>/dev/null || true
BR=auto
args=()
for a in "$@"; do
  case "$a" in
    --no-bugreport) BR=0 ;;
    --bugreport) BR=1 ;;
    --reboot) REBOOT=1 ;;
    *) args+=("$a") ;;
  esac
done
REBOOT=${REBOOT:-0}

case "$mode" in
  ok|ko|snap)
    online || { say "Console non détectée par adb."; exit 1; }
    [ "$mode" = snap ] && mode=ko
    if [ "$BR" = auto ]; then BR=1; fi
    d=$(newdir "$mode")
    snapshot "$d" "$mode" "$BR"
    ;;
  boot)
    boot_capture "$REBOOT" "$BR"
    ;;
  hunt)
    n=${args[0]:-10}
    say ">> Chasse au bug : jusqu'à $n redémarrages automatiques. Ctrl-C pour arrêter."
    k=1
    while [ $k -le "$n" ]; do
      say "===== Redémarrage $k / $n ====="
      if boot_capture 1 "$BR"; then say ">> Bug reproduit au redémarrage $k. Console laissée dans l'état bugué."; exit 0; fi
      k=$((k + 1))
    done
    say ">> Pas de bug en $n redémarrages."
    ;;
  repro)
    n=${args[0]:-20}
    online || { say "Console non détectée par adb."; exit 1; }
    say ">> Reproduction : un scan forcé toutes les 30 s (max $n). Ctrl-C pour arrêter."
    k=1
    while [ $k -le "$n" ]; do
      S cmd wifi start-scan >/dev/null
      sleep 15
      th=$(scanner_thread)
      say "scan $k : thread WifiScanningSer $(echo "$th" | awk '{print $2}') % CPU"
      if is_stuck "$th" && sleep 3 && is_stuck "$(scanner_thread)"; then
        notify "Bug Wi-Fi reproduit"
        say ">> BLOQUE au scan $k. Lance './capture.sh ko' pour capturer, puis redémarre la console."
        exit 0
      fi
      k=$((k + 1)); sleep 15
    done
    say ">> Pas de blocage en $n scans."
    ;;
  prep)
    prep
    ;;
  status)
    quick_state
    ;;
  -h|--help|help)
    sed -n '2,20p' "$0"
    ;;
  *)
    say "Mode inconnu : $mode"; sed -n '2,20p' "$0"; exit 1
    ;;
esac
