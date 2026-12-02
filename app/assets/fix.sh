#!/system/bin/sh
# Thor Wi-Fi Fix : exécuté en root par le service AYN "PServerBinder".
# Monte un service-wifi.jar corrigé (bug de boucle infinie Multi-Link, Android 13) par-dessus
# l'original. Le correctif ne prend effet qu'au prochain démarrage de system_server :
#  - mode "à la demande" (défaut) : montage au démarrage sans relance ; une surveillance relance
#    Android seulement si le bug apparaît (tout de suite si l'écran est en veille, sinon notification
#    et relance à la prochaine mise en veille) ;
#  - mode "préventif" : relance d'Android à chaque démarrage.
# Rien n'est écrit sur les partitions système : un redémarrage annule tout.
#
# Usage : fix.sh <boot|apply|restart|status|disable|enable|set_lazy|set_eager|diag|cleanup_wifiresume> <dossier_app>

MODE=$1
APP=$2
D=/data/local/thor-wififix
TARGET=/apex/com.android.wifi/javalib/service-wifi.jar
SYSJAR=/system/apex/com.android.wifi/javalib/service-wifi.jar
ORIG=69884bb5f83314f50a5b3fd41bf5119f07969c5a7c48c97b78dde9757f811b90
FIX=1d5f8af698a49857772731acae950e5c00cafa8a3ccfc2c3804b02e5f498a4f9
FP='qti/kalama/kalama:13/TKQ1.231222.001/eng.Thor.20260206.163241:user/release-keys'
BOOTID=$(cat /proc/sys/kernel/random/boot_id)
ACTIVITY=local.thor.wififix/.MainActivity

mkdir -p $D
chmod 755 $D

log() {
  echo "$(date '+%Y-%m-%d %H:%M:%S') [$MODE] $*" >> $D/log.txt
  /system/bin/log -t ThorWifiFixSh "[$MODE] $*"
  if [ "$(wc -l < $D/log.txt)" -gt 300 ]; then
    tail -n 150 $D/log.txt > $D/log.tmp && mv $D/log.tmp $D/log.txt
  fi
}
sha() { sha256sum "$1" 2>/dev/null | cut -d' ' -f1; }
ss_pid() { pidof system_server; }
# Le service AYN partage l'espace de montage d'init, où /apex/com.android.wifi est "shared:1" ;
# zygote et system_server ont chacun le leur, esclave ("master:1"). Un montage fait ici se propage
# donc à eux, et init relance zygote depuis cet espace. On vérifie le résultat vu par zygote.
zpid() { pidof zygote64 | cut -d' ' -f1; }
target_sha() { sha "/proc/$(zpid)/root$TARGET"; }
state() { cat $D/state 2>/dev/null; }
fix_mode() { cat $D/mode 2>/dev/null || echo lazy; }
uptime_ticks() { awk '{printf "%d", $1 * 100}' /proc/uptime; }

# Monté et visible par system_server
mounted() {
  p=$(ss_pid)
  [ -n "$p" ] && grep -q " $TARGET " /proc/$p/mountinfo 2>/dev/null
}
# Effectif : system_server a démarré après le montage, donc il exécute le code corrigé
effective() {
  m=$(cat $D/mounted-$BOOTID 2>/dev/null)
  p=$(ss_pid)
  [ -n "$m" ] && [ -n "$p" ] && mounted || return 1
  [ "$(cut -d' ' -f22 /proc/$p/stat)" -gt "$m" ]
}

# Temps CPU cumulé (ticks) du thread WifiScanningSer de system_server, dans TICKS.
# Sobre : met en cache le pid et le tid (SCAN_PID, SCAN_TID) et n'utilise que des commandes internes
# du shell (aucun processus créé tant que system_server ne change pas).
SCAN_PID=""
SCAN_TID=""
TICKS=0
scan_ticks() {
  if [ -z "$SCAN_PID" ] || [ ! -d /proc/$SCAN_PID ]; then
    SCAN_PID=$(pidof system_server); SCAN_TID=""
  fi
  if [ -z "$SCAN_TID" ] || [ ! -r /proc/$SCAN_PID/task/$SCAN_TID/stat ]; then
    SCAN_TID=""
    for t in /proc/$SCAN_PID/task/*; do
      c=""
      read -r c < $t/comm 2>/dev/null
      if [ "$c" = WifiScanningSer ]; then SCAN_TID=${t##*/}; break; fi
    done
  fi
  TICKS=0
  [ -n "$SCAN_TID" ] || return 0
  line=""
  read -r line < /proc/$SCAN_PID/task/$SCAN_TID/stat 2>/dev/null
  set -- $line
  [ $# -ge 15 ] && TICKS=$(( ${14} + ${15} ))
  return 0
}
screen_awake() { dumpsys power 2>/dev/null | grep -q 'mWakefulness=Awake'; }
# Notification postée par l'appli (récepteur non exporté, appelable par root) : la toucher lance la réparation
notify_bug() {
  am broadcast -n local.thor.wififix/.BugReceiver -a local.thor.wififix.BUG >/dev/null 2>>$D/log.txt
}

status() {
  if [ "$(getprop ro.build.fingerprint)" = "$FP" ]; then echo "Firmware : 377, pris en charge"; else echo "Firmware : non pris en charge (mise à jour AYN ?)"; fi
  if effective; then echo "Correctif : ACTIF"
  elif mounted; then echo "Correctif : prêt (Android sera relancé seulement si le bug apparaît)"
  else echo "Correctif : inactif"; fi
  if [ "$(fix_mode)" = eager ]; then echo "Mode : préventif (relance à chaque démarrage)"; else echo "Mode : à la demande (relance seulement si bug)"; fi
  if [ -f $D/disabled ]; then echo "Au démarrage : désactivé"; else echo "Au démarrage : activé"; fi
  if [ -f $D/bug-$BOOTID ]; then echo "Bug Wi-Fi détecté depuis ce démarrage : oui"; else echo "Bug Wi-Fi détecté depuis ce démarrage : non"; fi
  echo "Dernier état : $(state)"
  echo "--- journal"
  tail -n 12 $D/log.txt 2>/dev/null
}

prepare() {
  if [ "$(getprop ro.build.fingerprint)" != "$FP" ]; then
    log "firmware différent, rien à faire"; echo UNSUPPORTED_FIRMWARE; return 1
  fi
  # Le montage se propage aussi sur /system/apex (même groupe de montage) : on accepte le jar corrigé.
  s=$(sha $SYSJAR)
  if [ "$s" != "$ORIG" ] && [ "$s" != "$FIX" ]; then
    log "service-wifi.jar d'origine différent, rien à faire"; echo UNSUPPORTED_JAR; return 1
  fi
  if [ "$(sha $D/service-wifi.jar)" != "$FIX" ]; then
    if [ "$(sha $APP/service-wifi-fixed.jar)" != "$FIX" ]; then
      log "jar corrigé absent ou invalide"; echo NO_FIXED_JAR; return 1
    fi
    cp $APP/service-wifi-fixed.jar $D/.tmp.jar && mv $D/.tmp.jar $D/service-wifi.jar || {
      log "copie impossible"; echo COPY_FAILED; return 1; }
  fi
  chown 0:0 $D/service-wifi.jar
  chmod 644 $D/service-wifi.jar
  chcon u:object_r:system_file:s0 $D/service-wifi.jar 2>>$D/log.txt || log "chcon refusé"
  return 0
}

do_mount() {
  if [ "$(target_sha)" != "$FIX" ]; then
    if ! mount -o bind $D/service-wifi.jar $TARGET 2>>$D/log.txt; then
      log "bind mount refusé"; return 1
    fi
    uptime_ticks > $D/mounted-$BOOTID
  fi
  [ -f $D/mounted-$BOOTID ] || uptime_ticks > $D/mounted-$BOOTID
  if [ "$(target_sha)" != "$FIX" ]; then
    unmount_all; log "montage incohérent, annulé"; return 1
  fi
  return 0
}

stop_worker() {
  if [ -f $D/worker.pid ]; then
    kill "$(cat $D/worker.pid)" 2>/dev/null
    rm -f $D/worker.pid
  fi
}

unmount_all() {
  # -l : détache même si system_server a le fichier ouvert ; le montage se voit aussi sous /system/apex
  umount -l $TARGET 2>/dev/null
  umount -l $SYSJAR 2>/dev/null
  rm -f $D/mounted-$BOOTID
}

restart_framework() {
  # On relance SurfaceFlinger (son "onrestart" relance zygote, donc system_server) : il repart comme au
  # démarrage avec l'écran du haut (HWC 0) comme écran actif. Relancer zygote seul laisse SurfaceFlinger
  # sur le dernier écran allumé, et system_server peut alors prendre l'écran du bas comme écran principal.
  old=$(ss_pid)
  setprop ctl.restart surfaceflinger 2>>$D/log.txt
  n=0
  while [ $n -lt 15 ] && [ "$(ss_pid)" = "$old" ]; do sleep 1; n=$((n + 1)); done
  if [ "$(ss_pid)" = "$old" ]; then
    log "surfaceflinger relancé sans relance de zygote, ctl.restart zygote"
    setprop ctl.restart zygote 2>>$D/log.txt
  fi
  n=0
  while [ $n -lt 10 ] && [ "$(ss_pid)" = "$old" ]; do sleep 1; n=$((n + 1)); done
  if [ "$(ss_pid)" = "$old" ]; then
    log "relances sans effet, kill de system_server $old"
    kill -9 $old 2>>$D/log.txt
  fi
}

rollback() {
  unmount_all
  echo "failed $BOOTID" > $D/state
  log "ECHEC : $1. Démontage, relance du framework d'origine, correctif suspendu"
  restart_framework
}

# Relance Android avec le jar corrigé, puis vérifie que system_server reste stable.
restart_and_watch() {
  old=$(ss_pid)
  echo "pending $BOOTID" > $D/state
  log "relance d'Android avec le correctif (system_server $old)"
  restart_framework
  first=""
  i=0
  while [ $i -lt 60 ]; do
    sleep 2; i=$((i + 1))
    p=$(ss_pid)
    [ -z "$p" ] || [ "$p" = "$old" ] && continue
    first=$p; break
  done
  [ -n "$first" ] || { rollback "pas de nouveau system_server"; return; }
  i=0
  while [ $i -lt 30 ]; do
    sleep 2; i=$((i + 1))
    if [ "$(ss_pid)" != "$first" ]; then rollback "system_server a planté après la relance"; return; fi
  done
  if ! effective; then rollback "correctif non pris en compte par system_server"; return; fi
  echo "ok $BOOTID" > $D/state
  rm -f $D/retried
  log "correctif ACTIF (system_server $first)"
  # Veille 10 min : si system_server replante, on annule pour éviter une boucle.
  i=0
  while [ $i -lt 120 ]; do
    sleep 5; i=$((i + 1))
    if [ "$(ss_pid)" != "$first" ]; then rollback "system_server a replanté dans les 10 min"; return; fi
  done
  log "stable après 10 min"
}

# Mode préventif ou réparation manuelle
worker() {
  echo $$ > $D/worker.pid
  sleep 2
  do_mount || { rm -f $D/worker.pid; return; }
  restart_and_watch
  rm -f $D/worker.pid
}

# Mode à la demande : montage tout de suite, relance seulement si le thread de scan boucle.
watchdog() {
  echo $$ > $D/worker.pid
  do_mount || { rm -f $D/worker.pid; return; }
  echo "armed $BOOTID" > $D/state
  rm -f $D/retried
  log "prêt : correctif monté, Android sera relancé seulement si le bug apparaît"
  # En veille profonde, "sleep" ne réveille pas la console (horloge monotone) : coût nul.
  scan_ticks
  prev=$TICKS
  lastpid=$SCAN_PID
  hits=0
  notified=0
  while true; do
    sleep 10
    scan_ticks
    if [ "$SCAN_PID" != "$lastpid" ]; then
      # system_server a redémarré (relance manuelle, plantage...) : il a chargé le jar corrigé
      lastpid=$SCAN_PID; prev=$TICKS; hits=0
      if effective; then
        log "correctif devenu effectif (Android relancé), fin de la surveillance"
        break
      fi
      continue
    fi
    pct=$(( (TICKS - prev) / 10 ))
    prev=$TICKS
    if [ $pct -ge 80 ]; then hits=$((hits + 1)); else hits=0; fi
    [ $hits -ge 2 ] || continue
    if [ ! -f $D/bug-$BOOTID ]; then
      touch $D/bug-$BOOTID
      log "bug Wi-Fi détecté (thread de scan à ${pct} % CPU)"
    fi
    if ! screen_awake; then
      log "écran en veille : réparation"
      restart_and_watch
      break
    fi
    if [ $notified = 0 ]; then
      notified=1
      log "écran allumé : notification, réparation à la prochaine mise en veille"
      notify_bug
    fi
  done
  rm -f $D/worker.pid
}

spawn() { # spawn <mode interne>
  setsid /system/bin/sh "$0" "$1" "$APP" </dev/null >/dev/null 2>&1 &
  echo "STARTED"
}

main() {
case "$MODE" in
  status)
    status
    ;;
  diag)
    echo "id: $(id)"
    echo "contexte: $(cat /proc/self/attr/current)"
    echo "selinux: $(getenforce)"
    echo "ns pservice: $(readlink /proc/self/ns/mnt) system_server: $(readlink /proc/$(ss_pid)/ns/mnt) zygote64: $(readlink /proc/$(zpid)/ns/mnt)"
    echo "sha cible (vue zygote): $(target_sha)"
    scan_ticks
    echo "thread scan: pid $SCAN_PID tid $SCAN_TID ticks $TICKS ; écran éveillé: $(screen_awake && echo oui || echo non)"
    wp=$(cat $D/worker.pid 2>/dev/null)
    if [ -n "$wp" ] && [ -d /proc/$wp ]; then
      set -- $(cat /proc/$wp/stat)
      echo "surveillance: pid $wp, CPU propre ${14}+${15} ticks, enfants ${16}+${17} ticks (1 tick = 10 ms), lancée à $(( ${22} / 100 )) s d'uptime"
    fi
    echo "uptime: $(cut -d' ' -f1 /proc/uptime) s"
    echo "mountinfo system_server:"; grep 'com.android.wifi' /proc/$(ss_pid)/mountinfo
    status
    ;;
  boot)
    rm -rf $(ls -d $D/boot-* $D/mounted-* $D/bug-* 2>/dev/null | grep -v "$BOOTID")
    mkdir $D/boot-$BOOTID 2>/dev/null || { echo ALREADY; return 0; }
    if [ -f $D/disabled ]; then log "désactivé, rien à faire"; echo DISABLED; return 0; fi
    case "$(state)" in
      failed*)
        log "échec lors d'un démarrage précédent ($(state)), correctif suspendu"; echo SUSPENDED; return 0 ;;
      pending*)
        # Démarrage précédent interrompu pendant la vérification (console éteinte trop tôt ?) :
        # on réessaie une fois, on suspend si ça se reproduit.
        if [ -f $D/retried ]; then
          log "2e démarrage interrompu de suite ($(state)), correctif suspendu"; echo SUSPENDED; return 0
        fi
        touch $D/retried
        log "démarrage précédent interrompu ($(state)), nouvel essai" ;;
    esac
    effective && { echo ACTIVE; return 0; }
    prepare || return 0
    if [ "$(fix_mode)" = eager ]; then
      log "démarrage, mode préventif : application du correctif"
      spawn worker
    else
      log "démarrage, mode à la demande : surveillance"
      spawn watchdog
    fi
    ;;
  apply)
    stop_worker
    mkdir -p $D/boot-$BOOTID
    rm -f $D/disabled $D/retried
    echo "manual $BOOTID" > $D/state
    effective && { log "déjà actif"; echo ACTIVE; return 0; }
    prepare || return 0
    log "application manuelle"
    spawn worker
    ;;
  restart)
    stop_worker
    log "relance de l'affichage et d'Android demandée"
    spawn restart_bg
    ;;
  set_lazy)
    rm -f $D/mode
    log "mode à la demande (effectif au prochain démarrage)"
    echo LAZY
    ;;
  set_eager)
    echo eager > $D/mode
    log "mode préventif (effectif au prochain démarrage)"
    echo EAGER
    ;;
  disable)
    touch $D/disabled
    log "désactivé (effectif au prochain redémarrage)"
    echo DISABLED
    ;;
  enable)
    stop_worker
    rm -f $D/disabled $D/retried
    echo "enabled $BOOTID" > $D/state
    log "réactivé"
    echo ENABLED
    ;;
  test_notif)
    notify_bug
    echo "NOTIF"
    ;;
  cleanup_wifiresume)
    # Restes de l'ancienne appli local.thor.wifiresume (pouvaient contenir un mot de passe Wi-Fi en clair)
    rm -rf /data/local/thor-wifi /sdcard/Download/supprimer_thor_wifi.sh /sdcard/Download/supprimer_thor_wifi.log
    if [ -e /data/local/thor-wifi ]; then echo "ECHEC"; else log "restes de wifiresume supprimés"; echo "SUPPRIME"; fi
    ;;
  *)
    echo "mode inconnu : $MODE"
    ;;
esac
}

case "$MODE" in
  worker) worker; exit 0 ;;
  watchdog) watchdog; exit 0 ;;
  restart_bg)
    sleep 2
    restart_framework
    n=0
    while [ $n -lt 30 ] && [ -z "$(ss_pid)" ]; do sleep 1; n=$((n + 1)); done
    log "relance terminée (system_server $(ss_pid))"
    exit 0 ;;
esac
# Le service AYN ne renvoie que la 1re ligne : sortie complète dans $APP/out.txt (lu par l'appli)
# et dans logcat (tag ThorWifiFixSh).
OUT=$APP/out.txt
main > $OUT 2>&1
chown "$(stat -c '%u:%g' $APP)" $OUT 2>/dev/null
chmod 644 $OUT
while IFS= read -r l; do /system/bin/log -t ThorWifiFixSh "$l"; done < $OUT
head -n 1 $OUT
