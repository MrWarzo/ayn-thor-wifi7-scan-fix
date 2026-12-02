import sys
# Simule le parseur Multi-Link d'Android 13 (InformationElementUtil.MultiLink) sur les IE hex
# de "Latest native scan results IEs" (dumpsys wifiscanner). N'affiche ni SSID ni MAC.
def elements(b):
    i = 0
    while i + 2 <= len(b):
        eid, ln = b[i], b[i+1]
        body = b[i+2:i+2+ln]
        yield eid, body
        i += 2 + ln
def common_info_len(x):
    # x = bytes apres Extended ID : Control(2) puis Common Info, dont le 1er octet = longueur
    return x[2] if len(x) > 2 else 0
def sim(x, max_iter=10000):
    ci = common_info_len(x)
    off = 2 + ci
    steps = []
    it = 0
    while len(x) >= off + 5:
        it += 1
        if it > max_iter:
            return "BOUCLE INFINIE", steps
        sid, sl = x[off], x[off+1]
        steps.append((off, sid, sl))
        if len(x) < off + sl:
            return "abandon (longueur invalide)", steps
        if sid != 0:
            off += sl
            continue
        stainfo = x[off+4]
        if sl < 4 + stainfo:
            return "abandon (sta info)", steps
        off += sl
    return "ok", steps
section = False
n = 0
for line in open(sys.argv[1], errors="replace"):
    if line.startswith("Latest native scan results IEs"):
        section = True; continue
    if section:
        s = line.strip()
        if not s or not all(c in "0123456789abcdef" for c in s):
            break
        n += 1
        b = bytes.fromhex(s)
        for eid, body in elements(b):
            if eid == 255 and body and body[0] == 107:
                x = body[1:]
                verdict, steps = sim(x)
                print(f"resultat #{n}: ML ie len={len(x)} type={x[0]&7} commonInfoLen={common_info_len(x)} -> {verdict}")
                print("   ML hex:", x.hex())
                for off, sid, sl in steps[:8]:
                    print(f"   offset {off}: subId={sid} subLen={sl}")
print(f"{n} resultats lus")
