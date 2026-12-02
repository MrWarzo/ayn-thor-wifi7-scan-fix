#!/usr/bin/env python3
"""Corrige la boucle infinie de MultiLink.parseLinkInfoField dans service-wifi.jar (AYN Thor, firmware 377).

Bug (AOSP Android 13) : un sous-élément Multi-Link de longueur 0 qui n'est pas un profil par lien
fait boucler le parseur à l'infini (startOffset n'avance plus). Android 14 a ajouté
`|| subElementLen == 0` pour renvoyer false dans ce cas.

Patch, même taille de code, reste du fichier inchangé :
  - supprime `and-int/lit16 v0, v0, #255` sur l'ID (inutile pour un test à zéro) ;
  - remonte le calcul de la longueur de 2 unités ;
  - ajoute `mul-int/2addr v0, v1` (id * len) juste avant `if-eqz v0 -> profil par lien`.
  Si len == 0, on part dans la branche "profil par lien" qui renvoie false au contrôle
  `subElementLen < 4 + staInfoLength` (0 < 4 + x toujours vrai), comme le correctif Android 14.

Usage : patch_wifi_jar.py service-wifi.jar sortie.jar
"""
import hashlib
import os
import struct
import sys
import zlib

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import dexdis  # noqa: E402

CLS = 'Lcom/android/server/wifi/util/InformationElementUtil$MultiLink;'
METHOD = 'parseLinkInfoField'

# unités 0x0b..0x21 attendues (firmware Thor 377) et remplacement
ORIG = [0x00d5, 0x00ff, 0x8154, 0x002c, 0x02d8, 0x0109, 0x0148, 0x0201, 0x11d5, 0x00ff, 0x8254, 0x002c,
        0x2221, 0x0390, 0x0109, 0x0412, 0x3235, 0x0003, 0x040f, 0x0038, 0x0004, 0x3901, 0xdf28]
NEW = [0x8154, 0x002c,          # 000b iget-object v1, v8, bytes
       0x02d8, 0x0109,          # 000d add-int/lit8 v2, v9, #1
       0x0148, 0x0201,          # 000f aget-byte v1, v1, v2
       0x11d5, 0x00ff,          # 0011 and-int/lit16 v1, v1, #255      (subElementLen)
       0x8254, 0x002c,          # 0013 iget-object v2, v8, bytes
       0x2221,                  # 0015 array-length v2, v2
       0x0390, 0x0109,          # 0016 add-int v3, v9, v1
       0x0412,                  # 0018 const/4 v4, #0
       0x3235, 0x0003,          # 0019 if-ge v2, v3, -> 001c
       0x040f,                  # 001b return v4                      (false)
       0x10b2,                  # 001c mul-int/2addr v0, v1           (id * len)
       0x0000,                  # 001d nop
       0x0038, 0x0004,          # 001e if-eqz v0, -> 0022             (id == 0 ou len == 0)
       0x3901,                  # 0020 move v9, v3
       0xdf28]                  # 0021 goto 0000
assert len(ORIG) == len(NEW) == 0x21 - 0x0b + 1


def main(src, dst):
    jar = bytearray(open(src, 'rb').read())
    sig, _, _, method, _, _, crc, csize, usize, nlen, xlen = struct.unpack_from('<IHHHHHIIIHH', jar, 0)
    name = jar[30:30 + nlen].decode()
    if sig != 0x04034b50 or name != 'classes.dex' or method != 0 or csize != usize:
        sys.exit('classes.dex doit être la 1re entrée, non compressée')
    start = 30 + nlen + xlen
    dex = bytearray(jar[start:start + usize])
    if zlib.crc32(dex) & 0xffffffff != crc:
        sys.exit('CRC du dex original incorrect')

    dx = dexdis.Dex(bytes(dex))
    code = [co for mi, co in dx.methods() if co and dx.method(mi).startswith(f'{CLS}->{METHOD}(')]
    if len(code) != 1:
        sys.exit('méthode introuvable')
    regs, ins, outs, tries, dbg, n = struct.unpack_from('<HHHHII', dex, code[0])
    insns = code[0] + 16
    cur = list(struct.unpack_from('<23H', dex, insns + 2 * 0x0b))
    if cur == NEW:
        sys.exit('déjà corrigé')
    if (regs, ins, tries, n) != (10, 3, 0, 100) or cur != ORIG:
        sys.exit('bytecode inattendu : firmware différent, patch annulé')
    struct.pack_into('<23H', dex, insns + 2 * 0x0b, *NEW)

    dex[12:32] = hashlib.sha1(dex[32:]).digest()
    struct.pack_into('<I', dex, 8, zlib.adler32(bytes(dex[12:])) & 0xffffffff)

    newcrc = zlib.crc32(dex) & 0xffffffff
    jar[start:start + usize] = dex
    struct.pack_into('<I', jar, 14, newcrc)
    # répertoire central
    eocd = jar.rindex(b'PK\x05\x06')
    cd_off = struct.unpack_from('<I', jar, eocd + 16)[0]
    p = cd_off
    while jar[p:p + 4] == b'PK\x01\x02':
        nl, xl, cl = struct.unpack_from('<HHH', jar, p + 28)
        if jar[p + 46:p + 46 + nl] == b'classes.dex':
            struct.pack_into('<I', jar, p + 16, newcrc)
            break
        p += 46 + nl + xl + cl
    else:
        sys.exit('entrée centrale introuvable')
    open(dst, 'wb').write(jar)
    print('patch OK')
    print('sha256 original', hashlib.sha256(open(src, 'rb').read()).hexdigest())
    print('sha256 corrigé ', hashlib.sha256(jar).hexdigest())


if __name__ == '__main__':
    main(sys.argv[1], sys.argv[2])
