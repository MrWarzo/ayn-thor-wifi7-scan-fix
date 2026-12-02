# AYN Thor : liste Wi-Fi vide (notes de diagnostic)

Dernière mise à jour : 2026-12-02.

## Appareil

- AYN Thor, `kalama` (QCS8550 / Snapdragon 8 Gen 2), non rooté.
- Firmware `Thor_V1.0.0.377_20260206_165408_user`, Android 13 (SDK 33), patch sécurité 2024-01-01.
- Module Wi-Fi Android : APEX `com.android.wifi` version `330400000`, d'usine, jamais mis à jour.
- Puce Wi-Fi : Qualcomm KIWI v2 (WCN7851), driver `5.2.1.66C`, firmware `WLAN.HMT.1.1-03262`.
- HAL Wi-Fi HIDL 1.6 (`vendor.wifi_hal_legacy`), `wificond`, `wpa_supplicant`.

## Cause trouvée (confirmée le 2026-12-02)

Le bug a été reproduit en direct par un simple scan forcé (`cmd wifi start-scan`) 7 min après le boot.

- Dans `system_server`, le thread `WifiScanningService` part en **boucle infinie à 100 % CPU** dans
  `InformationElementUtil$MultiLink.parseLinkInfoField` (InformationElementUtil.java:975), appelé par
  `NetworkDetail.<init>` < `WifiNative.convertNativeScanResults` < `WificondScannerImpl.pollLatestScanData`.
- Ce code lit l'élément "Multi-Link" (Wi-Fi 7 / MLO) des réseaux scannés. Dans AOSP Android 13, la boucle
  avance de `subElementLen` sans les 2 octets d'en-tête et n'écarte pas une longueur nulle : si elle tombe sur
  un octet de longueur 0, `startOffset` n'avance plus jamais.
- AOSP a corrigé ça dans Android 14 (`android14-release`) : ajout de `|| subElementLen == 0` dans le test.
  C'est la seule différence de cette fonction entre la dernière branche Android 13 et Android 14.
- Le thread garde le verrou du scanner : plus aucun résultat de scan n'arrive au framework, la liste se vide
  (le cache se périme), `dumpsys wifiscanner` expire (timeout 10 s).
- La connexion manuelle marche quand même parce que `wpa_supplicant` fait son propre scan, hors framework.
- Déclencheur : un point d'accès Wi-Fi 7 MLO qui envoie un élément Multi-Link avec des profils par lien.
  Ici, le seul réseau qui annonce un élément Multi-Link est le réseau "-Plus" de la box du propriétaire (3 BSSID,
  2,4 / 5 / 6 GHz). Intermittent car ça dépend du contenu exact des trames reçues à ce scan-là.
- Le réseau auquel on se connecte ne change rien : le parseur lit **tous** les réseaux vus au scan. Le propriétaire se
  connecte exprès au réseau Wi-Fi 6 (et a essayé Wi-Fi 5 et Wi-Fi 4) : bug quand même, ce qui colle.
- Testé le 2026-12-02 13:38 sur l'état bloqué : Wi-Fi off puis on ne débloque rien (thread toujours à 100 %),
  et la console ne se reconnecte même plus seule à la box (pas de résultats de scan, pas d'auto-connexion).
- `adb shell am restart` (soft reboot) refusé : `SecurityException: Requires permission android.permission.SHUTDOWN`.
  Sans root, seul un vrai redémarrage libère le thread.
- Même pile trouvée dans une trace ANR du 2026-11-03 08:24 (dans le bugreport) : le bug était déjà là.
- La recherche communautaire (Proginji2000) arrive à la même pile sur une autre console.

Preuves :
- `captures/2026-12-02_133101-ko/summary.txt` : thread à 100 % CPU, dump wifiscanner en timeout.
- `captures/2026-12-02_133101-ko/bugreport.zip` : section "VM TRACES JUST NOW", thread "WifiScanningService".
- `captures/2026-12-02_132813-ok/` : référence. Attention, ce dossier contient la capture prise au moment du
  déclenchement : son scan forcé de 13:28:15 est celui qui a bloqué.
- `tools/ml_sim.py` : simule le parseur Android 13 sur les IE hex d'un `dumpsys wifiscanner`. Sur les trames
  de référence (éléments Multi-Link sans profils par lien) : pas de boucle.

## Écarté

- Code pays : `US` côté framework et driver, `00` côté noyau (normal en mode self-managed), identique OK/KO.
- Localisation, "recherche Wi-Fi toujours active", throttling : sans effet sur l'app Paramètres, identiques.
- Driver / radio : le driver et `wpa_supplicant` fonctionnent pendant le bug.
- Course au démarrage driver/framework : pas en cause (le bug arrive aussi bien après 7 min).

## Applis tierces trouvées sur la console

- `com.ayn.setwificc` 1.0 : donnée par le support AYN. Signée plateforme, UID système. Au boot :
  `Package com.ayn.setwificc was user id 0 but is now user ... android.uid.system ... it will probably fail`.
  Jamais lancée (`stopped=true`). Sans rapport avec la cause.
- `com.feralai.o2ptweaks` 0.3 : fix communautaire conseillé par le support. Boot receiver. Sans rapport.
- `local.thor.wifiresume` 2.3 : installée à la main le 2026-11-03 (pas d'usine, signature non AYN, cible SDK 28).
  Compagnon d'un kit de scripts root (lancés via le "Run script as root" d'AYN) : oublie les réseaux, reboot,
  reconnecte avec `cmd wifi connect-network`. Correspond à empy94/ayn-thor-wifi-recovery. Utilisée le
  2026-11-25 (`Download/AYN-Thor-WiFi/reconnect-*`). Le propriétaire ne se souvient pas de l'origine.
  **Désinstallée le 2026-12-02 avec l'accord du propriétaire**, ainsi que `/sdcard/Download/Thor-Scripts/` et
  `/sdcard/Download/AYN-Thor-WiFi/` et, via l'appli Thor Wi-Fi Fix (mode `cleanup_wifiresume`),
  `/data/local/thor-wifi/` (root, pouvait contenir des identifiants Wi-Fi en clair).

## Root : état de la console (2026-12-02)

- **Bootloader déjà déverrouillé** : `ro.boot.flash.locked=0`, `vbmeta.device_state=unlocked`, état `orange`.
  Un root Magisk ne demanderait donc pas d'effacement des données (patch de `init_boot` + flash fastboot).
- Service AYN `pservice` (binder `PServerBinder`) qui tourne en root : c'est lui qui exécute les scripts
  "en root" sans Magisk (utilisé par les kits communautaires).
- Le module Wi-Fi est un APEX "aplati" (`/system/apex/com.android.wifi/javalib/service-wifi.jar`) : un module
  Magisk peut le remplacer par un jar corrigé (approche Proginji2000).
- Pistes de correctif réel, à décider par le propriétaire (je ne flashe rien moi-même) :
  1. Sans flash : jar corrigé (garde `subElementLen == 0` d'Android 14) monté par-dessus l'original à chaque
     boot via le script root AYN, puis redémarrage du framework. Expérimental, non persistant, sans risque
     pour les partitions.
  2. Magisk + module qui remplace `service-wifi.jar`. Persistant ; à refaire après chaque OTA ; certaines
     applis (Play Integrity, banque) peuvent râler.
- **Décision du propriétaire (2026-12-02)** : pas de Magisk ni d'installation compliquée. Il veut un truc qui se
  fait tout seul. Casser à la prochaine OTA lui va (AYN devra corriger de toute façon).
- Cible retenue : une APK (installation en un clic) qui demande au service root AYN de monter le
  `service-wifi.jar` corrigé par-dessus l'original et relance Android quand il le faut. Elle ne fait rien si
  le firmware n'est plus le 377. Le propriétaire a ensuite demandé que la relance n'ait lieu que si le bug
  apparaît (mode à la demande).
- Faits vérifiés :
  - `service-wifi.jar` (4,7 Mo) : `classes.dex` en 1re entrée, non compressé, données à l'octet 44
    (en-tête 30 + nom 11 + extra 3), pas d'odex dans l'APEX aplati, label `system_file`.
  - `pservice` tourne en root, domaine `u:r:pservice:s0`. **SELinux est en mode permissif** sur ce firmware.
  - Protocole `PServerBinder` (décodé dans le dex de wifiresume) : `ServiceManager.getService("PServerBinder")`,
    `data.writeStringArray({commande, "0"})`, `transact(0, data, reply, 0)`, sortie = `reply.createByteArray()`
    (1re ligne seulement). Le shell adb n'y a pas accès ("does not exist"), une appli ordinaire si.
    Conséquence sécurité : **n'importe quelle appli installée peut exécuter du root** sur cette console.
  - Espaces de montage : init, `pservice` et les services natifs partagent le même (`/apex/com.android.wifi`
    y est `shared:1`) ; zygote64 et system_server ont chacun le leur, esclave (`master:1`). Un bind mount
    fait depuis `pservice` se propage donc à zygote/system_server et survit à `setprop ctl.restart zygote`.

## Appli "Thor Wi-Fi Fix" (`app/`, paquet `local.thor.wififix`)

- `app/build.sh` construit `app/build/thor-wifi-fix.apk` sans Gradle (build-tools 36, android-37, JDK 17).
  Clé de signature `app/keystore.jks`, hors git : la garder pour pouvoir mettre l'appli à jour.
- Au démarrage (`LOCKED_BOOT_COMPLETED` / `BOOT_COMPLETED`), l'appli :
  1. fabrique `service-wifi-fixed.jar` à partir du jar d'usine (`Patcher.java`, même patch que
     `tools/patch_wifi_jar.py`, vérifie les SHA-256 avant et après) : aucun fichier AYN dans l'APK ;
  2. lance `assets/fix.sh boot` en root via `PServerBinder`. Le script vérifie l'empreinte du firmware 377 et
     du jar d'origine, copie le jar corrigé dans `/data/local/thor-wififix/` et le monte sur
     `/apex/com.android.wifi/javalib/service-wifi.jar`. Le montage seul ne change rien au system_server en
     cours : il faut le relancer (SurfaceFlinger + zygote) pour que le code corrigé soit chargé.
  3. **Mode à la demande (défaut depuis 1.4)** : pas de relance au boot. Une surveillance root lit toutes les
     10 s le temps CPU du thread `WifiScanningSer`. S'il est à 80 % ou plus deux fois de suite (bug), elle
     relance Android tout de suite si l'écran est en veille (`dumpsys power` : `mWakefulness`), sinon elle
     fait poster par l'appli une notification "touche pour réparer" (`BugReceiver`, non exporté, appelé par
     `am broadcast` en root) et relance à la prochaine mise en veille. Elle s'arrête dès que le correctif
     est effectif (system_server démarré après le montage).
  4. **Mode préventif** (bouton dans l'appli) : relance à chaque démarrage, comme les versions 1.0 à 1.3.
  5. Garde-fous : une seule fois par démarrage (`boot-<boot_id>`) ; après une relance, si system_server ne
     revient pas ou replante (60 s de contrôle, puis veille 10 min), démontage, relance d'origine et état
     `failed` : le correctif reste suspendu jusqu'à "Réactiver". Démarrage interrompu pendant le contrôle
     (`pending`) : un nouvel essai, suspension si ça se répète.
- Coût mesuré de la surveillance (boucle de 5 s) : 150 ms de CPU par minute, soit 0,25 % d'un des 8 cœurs ;
  passée à 10 s depuis 1.6, donc environ moitié moins. Rien en veille profonde (`sleep` sur horloge monotone
  ne réveille pas la console). Pour comparer, le bug lui-même occupe un cœur à 100 % jusqu'au redémarrage.
  Une relance coûte environ 15 s de charge, à peu près comme le lancement d'un gros jeu.
- Journal : `/data/local/thor-wififix/log.txt` (root) et logcat tags `ThorWifiFix` / `ThorWifiFixSh`.
- Pilotage adb : `adb shell am start -S -n local.thor.wififix/.MainActivity --es action <mode>`, modes
  `status|apply|restart|set_lazy|set_eager|disable|enable|diag|test_notif|cleanup_wifiresume`.

### Résultats (2026-12-02)

- Application manuelle à 14:16 sur la console bloquée : correctif ACTIF, scan revenu (16 réseaux, thread 0 %).
- 12 scans forcés (`captures/2026-12-02-fixtest/02_repro.txt`) : 10 contenaient au moins un élément
  Multi-Link qui fait boucler l'ancien parseur (rejoué avec `tools/ml_sim.py`), aucun blocage.
  Trame type : élément de 254 o, profil par lien de longueur 169, le parseur retombe sur `0xC9 0x00` (ID 201,
  longueur 0) et boucle.
- **Effet de bord trouvé** : relancer zygote seul a inversé les écrans (l'écran du bas devenait l'écran
  principal d'Android, le tactile restait sur sa dalle). Cause : SurfaceFlinger garde comme écran "actif"
  le dernier écran interne allumé quand l'actif était éteint ; system_server, en redémarrant, prend celui-là
  comme écran 0. Correctif : relancer SurfaceFlinger (`setprop ctl.restart surfaceflinger`, son `onrestart`
  relance zygote). Écrans revenus dans l'ordre, et bouton "Remettre les écrans dans l'ordre" ajouté.
- Faux échec corrigé : la veille de 10 min prenait une relance volontaire pour un plantage (elle est
  maintenant arrêtée avant `restart`/`apply`/`enable`), et le démontage de secours passe en `umount -l` sur
  les deux chemins (le montage apparaît aussi sous `/system/apex`).
- Vrai redémarrage à 14:29 : `[boot]` à 14:30:13 (~25 s après le boot), relance, **correctif ACTIF à
  14:31:20**, écrans dans le bon ordre (`mCurrentLayout` port 131 = écran 0), scan OK.
- Restes de wifiresume supprimés (`/data/local/thor-wifi` compris).
- Mode à la demande (1.4, redémarrage à 14:43) : surveillance armée à 14:44:02, pas de relance au boot. Bug
  déclenché par un scan forcé, détecté à 14:44:53 (thread à 100 %), écran allumé donc notification ; dès la
  mise en veille de l'écran, relance et correctif ACTIF, scan revenu (15 réseaux), écrans dans l'ordre.
- 1.5 : notification postée par l'appli (celle de `cmd notification` ne peut pas ouvrir une appli :
  "getIntentSender ... not allowed to send as package android"). Vérifiée avec le mode `test_notif`.
- Version installée : **1.6** (versionCode 7), surveillance toutes les 10 s.
- Désinstaller l'appli puis redémarrer remet tout d'origine (`/data/local/thor-wififix/` reste, inerte).
- Hachages : jar d'origine `69884bb5...1b90`, jar corrigé `1d5f8af6...a4f9`.

## Recherche communautaire (2026-12-02)

- JoelMomo/AYN-Thor-WiFi-Recovery : root via AYN, redémarre zygote ou les services Wi-Fi. Marche parfois
  (issues #19, #20 : toujours bloqué).
- empy94/ayn-thor-wifi-recovery : oublie les réseaux + reboot + reconnexion. Contournement, pas un correctif.
- Proginji2000/ayn-thor-wifi-fix : `service-wifi.jar` patché (Magisk, bootloader déverrouillé, SELinux
  permissive). Hors limites ici.
- MatthewGlenn/ayn-thor-wifi-fix : autre bug (WPA2/WPA3 mixtes).
- Reddit r/AynThor : désactiver MLO sur la box aiderait (non vérifié).
- Changelogs AYN : rien sur ce bug après 1.0.0.360. Aucun rapport similaire trouvé pour la famille Odin 2.

## Contournements possibles

1. **Prévention, sans rien installer** : couper le MLO (ou le réseau Wi-Fi 7 "-Plus") sur la box du propriétaire.
   C'est le seul réseau déclencheur vu ici, et le propriétaire ne s'y connecte pas. À tester quelques jours avec
   `./capture.sh status` au boot. Limite : un autre point d'accès Wi-Fi 7 MLO ailleurs peut toujours
   déclencher le bug (seulement si ses trames contiennent des profils par lien, pas systématique).
2. **Récupération** : redémarrer la console (le soft reboot `am restart` est refusé sans root).
3. **Appli sans root** : elle peut détecter le bug (résultats de scan figés) mais ni débloquer le thread
   ni redémarrer sans permission système. Device owner (`DevicePolicyManager.reboot()`) demande une console
   sans compte Google. Shizuku (`am restart`) demande le débogage sans fil, donc une connexion Wi-Fi.
4. **Vrai correctif** : seulement AYN, en reportant le garde-fou AOSP Android 14 dans `com.android.wifi`.
5. **Retenu et en service** : l'appli Thor Wi-Fi Fix (voir plus haut), sans Magisk ni flash.

## Script `capture.sh`

- `./capture.sh status` : état en une ligne, "BLOQUE" si le thread de scan tourne en boucle.
- `./capture.sh ko` : capture complète + bugreport dans `captures/<date>-ko/`, résumé dans `summary.txt`.
- `./capture.sh ok` : capture de référence.
- `./capture.sh boot` : suit un redémarrage depuis le début (logcat dès que adb voit la console).
- `./capture.sh repro 20` : scans forcés jusqu'au blocage (la console reste bloquée ensuite).
- `./capture.sh hunt 10` : redémarrages automatiques jusqu'au bug.
- `./capture.sh prep` : log Wi-Fi détaillé + buffers logcat 16 Mo. Pas encore lancé : inutile pour la cause,
  et activer le log détaillé pendant le blocage pourrait bloquer d'autres threads Wi-Fi.

`captures/` est exclu de git : il contient SSID, adresses MAC et un bugreport complet. Ne pas publier.

## État et prochaines étapes

- 2026-12-02 14:50 : appli Thor Wi-Fi Fix 1.6 installée, mode à la demande, vérifié de bout en bout
  (boot sans relance, bug détecté, réparation à la mise en veille, écrans dans le bon ordre).
- Publié en public sur GitHub (compte MrWarzo) avec un historique neuf, sans numéro de série ni prénom, et
  commits signés avec l'adresse "noreply" GitHub. `captures/` et la clé de signature restent locales.
- À surveiller les prochains jours : la liste Wi-Fi ne doit plus jamais rester vide. Après un démarrage,
  l'appli affiche "prêt" (pas de bug) ou "ACTIF" (bug survenu et réparé). En cas d'écrans inversés : bouton
  "Remettre les écrans dans l'ordre" ou redémarrage. En cas de souci : "Désactiver au démarrage" ou
  désinstaller puis redémarrer.
- Si AYN publie une mise à jour : l'appli ne fait plus rien (empreinte firmware différente). Vérifier si le
  bug est corrigé (`./capture.sh repro 20` près d'une box Wi-Fi 7), sinon adapter le patch au nouveau jar.
- Reste au propriétaire : envoyer `report_AYN_en.md` au support AYN.
- Sécurité à garder en tête : sur ce firmware, toute appli installée peut obtenir le root via `PServerBinder`
  (SELinux permissif). C'est ce qui rend le correctif possible, mais ne pas installer d'APK douteuses.
