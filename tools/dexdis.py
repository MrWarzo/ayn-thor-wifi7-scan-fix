#!/usr/bin/env python3
"""Mini désassembleur dex : trouve une méthode et affiche son bytecode.

Usage :
  dexdis.py classes.dex find <motif>                 liste les méthodes dont le nom complet contient le motif
  dexdis.py classes.dex dis <Lclasse;> <methode>     désassemble (offsets fichier inclus)
  dexdis.py classes.dex callers <motif_methode>      méthodes qui invoquent une méthode contenant le motif
"""
import struct
import sys


def uleb(b, i):
    r = s = 0
    while True:
        x = b[i]; i += 1
        r |= (x & 0x7f) << s
        if x < 0x80:
            return r, i
        s += 7


class Dex:
    def __init__(self, data):
        self.b = b = data
        h = struct.unpack_from('<8sI20sIIIIIIIIIIIIIIIIIIII', b, 0)
        (self.string_ids_size, self.string_ids_off, self.type_ids_size, self.type_ids_off,
         self.proto_ids_size, self.proto_ids_off, self.field_ids_size, self.field_ids_off,
         self.method_ids_size, self.method_ids_off, self.class_defs_size, self.class_defs_off) = h[9:21]
        self._str = {}

    def s(self, i):
        if i not in self._str:
            off = struct.unpack_from('<I', self.b, self.string_ids_off + 4 * i)[0]
            _, p = uleb(self.b, off)
            e = self.b.index(b'\0', p)
            self._str[i] = self.b[p:e].decode('utf-8', 'replace')
        return self._str[i]

    def t(self, i):
        return self.s(struct.unpack_from('<I', self.b, self.type_ids_off + 4 * i)[0])

    def field(self, i):
        c, ty, n = struct.unpack_from('<HHI', self.b, self.field_ids_off + 8 * i)
        return f'{self.t(c)}->{self.s(n)}:{self.t(ty)}'

    def proto(self, i):
        shorty, ret, poff = struct.unpack_from('<III', self.b, self.proto_ids_off + 12 * i)
        params = ''
        if poff:
            n = struct.unpack_from('<I', self.b, poff)[0]
            params = ''.join(self.t(struct.unpack_from('<H', self.b, poff + 4 + 2 * k)[0]) for k in range(n))
        return f'({params}){self.t(ret)}'

    def method(self, i):
        c, p, n = struct.unpack_from('<HHI', self.b, self.method_ids_off + 8 * i)
        return f'{self.t(c)}->{self.s(n)}{self.proto(p)}'

    def methods(self):
        """yield (method_idx, code_off) pour toutes les méthodes avec du code"""
        for k in range(self.class_defs_size):
            cd = struct.unpack_from('<IIIIIIII', self.b, self.class_defs_off + 32 * k)
            cdo = cd[6]
            if not cdo:
                continue
            i = cdo
            sf, i = uleb(self.b, i); inf, i = uleb(self.b, i)
            dm, i = uleb(self.b, i); vm, i = uleb(self.b, i)
            for _ in range(sf + inf):
                _, i = uleb(self.b, i); _, i = uleb(self.b, i)
            for cnt in (dm, vm):
                idx = 0
                for _ in range(cnt):
                    d, i = uleb(self.b, i); _, i = uleb(self.b, i); co, i = uleb(self.b, i)
                    idx += d
                    yield idx, co


FMT = {}
def _set(ops, fmt):
    for o in ops:
        FMT[o] = fmt
_set([0x00, 0x0e] + list(range(0x3e, 0x44)) + [0x73, 0x79, 0x7a] + list(range(0xe3, 0xfa)), '10x')
_set([0x01, 0x04, 0x07, 0x21] + list(range(0x7b, 0x90)) + list(range(0xb0, 0xd0)), '12x')
_set([0x02, 0x05, 0x08], '22x'); _set([0x03, 0x06, 0x09], '32x')
_set([0x0a, 0x0b, 0x0c, 0x0d, 0x0f, 0x10, 0x11, 0x1d, 0x1e, 0x27], '11x')
_set([0x12], '11n'); _set([0x13, 0x16], '21s'); _set([0x14, 0x17], '31i'); _set([0x15, 0x19], '21h')
_set([0x18], '51l'); _set([0x1a, 0x1c, 0x1f, 0x22, 0xfe, 0xff] + list(range(0x60, 0x6e)), '21c')
_set([0x1b], '31c'); _set([0x20, 0x23] + list(range(0x52, 0x60)), '22c')
_set([0x24, 0xfc] + list(range(0x6e, 0x73)), '35c'); _set([0x25, 0xfd] + list(range(0x74, 0x79)), '3rc')
_set([0x26, 0x2b, 0x2c], '31t'); _set([0x28], '10t'); _set([0x29], '20t'); _set([0x2a], '30t')
_set(list(range(0x2d, 0x32)) + list(range(0x44, 0x52)) + list(range(0x90, 0xb0)), '23x')
_set(list(range(0x32, 0x38)), '22t'); _set(list(range(0x38, 0x3e)), '21t')
_set(list(range(0xd0, 0xd8)), '22s'); _set(list(range(0xd8, 0xe3)), '22b')
_set([0xfa], '45cc'); _set([0xfb], '4rcc')
SIZE = {'10x': 1, '12x': 1, '11n': 1, '11x': 1, '10t': 1, '20t': 2, '22x': 2, '21t': 2, '21s': 2, '21h': 2,
        '21c': 2, '23x': 2, '22b': 2, '22t': 2, '22s': 2, '22c': 2, '30t': 3, '32x': 3, '31i': 3, '31t': 3,
        '31c': 3, '35c': 3, '3rc': 3, '45cc': 4, '4rcc': 4, '51l': 5}
NAMES = {0x00: 'nop', 0x01: 'move', 0x02: 'move/from16', 0x07: 'move-object', 0x08: 'move-object/from16',
         0x0a: 'move-result', 0x0b: 'move-result-wide', 0x0c: 'move-result-object', 0x0d: 'move-exception',
         0x0e: 'return-void', 0x0f: 'return', 0x11: 'return-object', 0x12: 'const/4', 0x13: 'const/16',
         0x14: 'const', 0x15: 'const/high16', 0x1a: 'const-string', 0x1c: 'const-class', 0x1f: 'check-cast',
         0x20: 'instance-of', 0x21: 'array-length', 0x22: 'new-instance', 0x23: 'new-array', 0x27: 'throw',
         0x28: 'goto', 0x29: 'goto/16', 0x2a: 'goto/32'}
for k, n in enumerate(['if-eq', 'if-ne', 'if-lt', 'if-ge', 'if-gt', 'if-le']): NAMES[0x32 + k] = n
for k, n in enumerate(['if-eqz', 'if-nez', 'if-ltz', 'if-gez', 'if-gtz', 'if-lez']): NAMES[0x38 + k] = n
for k, n in enumerate(['aget', 'aget-wide', 'aget-object', 'aget-boolean', 'aget-byte', 'aget-char', 'aget-short',
                       'aput', 'aput-wide', 'aput-object', 'aput-boolean', 'aput-byte', 'aput-char', 'aput-short']):
    NAMES[0x44 + k] = n
for k, n in enumerate(['iget', 'iget-wide', 'iget-object', 'iget-boolean', 'iget-byte', 'iget-char', 'iget-short',
                       'iput', 'iput-wide', 'iput-object', 'iput-boolean', 'iput-byte', 'iput-char', 'iput-short']):
    NAMES[0x52 + k] = n; NAMES[0x60 + k] = 's' + n[1:]
for k, n in enumerate(['invoke-virtual', 'invoke-super', 'invoke-direct', 'invoke-static', 'invoke-interface']):
    NAMES[0x6e + k] = n; NAMES[0x74 + k] = n + '/range'
BIN = ['add-int', 'sub-int', 'mul-int', 'div-int', 'rem-int', 'and-int', 'or-int', 'xor-int', 'shl-int', 'shr-int',
       'ushr-int', 'add-long', 'sub-long', 'mul-long', 'div-long', 'rem-long', 'and-long', 'or-long', 'xor-long',
       'shl-long', 'shr-long', 'ushr-long', 'add-float', 'sub-float', 'mul-float', 'div-float', 'rem-float',
       'add-double', 'sub-double', 'mul-double', 'div-double', 'rem-double']
for k, n in enumerate(BIN): NAMES[0x90 + k] = n; NAMES[0xb0 + k] = n + '/2addr'
for k, n in enumerate(['add-int', 'rsub-int', 'mul-int', 'div-int', 'rem-int', 'and-int', 'or-int', 'xor-int']):
    NAMES[0xd0 + k] = n + '/lit16'
for k, n in enumerate(['add-int', 'rsub-int', 'mul-int', 'div-int', 'rem-int', 'and-int', 'or-int', 'xor-int',
                       'shl-int', 'shr-int', 'ushr-int']):
    NAMES[0xd8 + k] = n + '/lit8'


def s8(x): return x - 256 if x > 127 else x
def s16(x): return x - 65536 if x > 32767 else x
def s32(x): return x - (1 << 32) if x > (1 << 31) - 1 else x


def disasm(dx, code_off, out=print):
    b = dx.b
    regs, ins, outs, tries, dbg, n = struct.unpack_from('<HHHHII', b, code_off)
    base = code_off + 16
    u = list(struct.unpack_from('<%dH' % n, b, base))
    out(f'registers={regs} ins={ins} insns={n} code_off=0x{code_off:x} insns_off=0x{base:x}')
    pc = 0
    while pc < n:
        w = u[pc]; op = w & 0xff
        if op == 0 and w in (0x100, 0x200, 0x300):
            if w == 0x100: sz = u[pc + 1] * 2 + 4
            elif w == 0x200: sz = u[pc + 1] * 4 + 2
            else:
                ew = u[pc + 1]; cnt = u[pc + 2] | (u[pc + 3] << 16); sz = (ew * cnt + 1) // 2 + 4
            out(f'{pc:04x}: payload 0x{w:x} ({sz} units)'); pc += sz; continue
        f = FMT[op]; sz = SIZE[f]; name = NAMES.get(op, f'op_{op:02x}')
        A = (w >> 8) & 0xf; B = w >> 12; AA = w >> 8
        if f == '10x': a = ''
        elif f == '12x': a = f'v{A}, v{B}'
        elif f == '11n': a = f'v{A}, #{(B - 16) if B > 7 else B}'
        elif f == '11x': a = f'v{AA}'
        elif f == '10t': a = f'-> {pc + s8(AA):04x}'
        elif f == '20t': a = f'-> {pc + s16(u[pc + 1]):04x}'
        elif f == '22x': a = f'v{AA}, v{u[pc + 1]}'
        elif f == '21t': a = f'v{AA}, -> {pc + s16(u[pc + 1]):04x}'
        elif f == '21s': a = f'v{AA}, #{s16(u[pc + 1])}'
        elif f == '21h': a = f'v{AA}, #high {u[pc + 1]:#x}'
        elif f == '21c':
            ix = u[pc + 1]
            if op in (0x1a,): r = repr(dx.s(ix))
            elif 0x60 <= op <= 0x6d: r = dx.field(ix)
            else: r = dx.t(ix)
            a = f'v{AA}, {r}'
        elif f == '23x': a = f'v{AA}, v{u[pc + 1] & 0xff}, v{u[pc + 1] >> 8}'
        elif f == '22b': a = f'v{AA}, v{u[pc + 1] & 0xff}, #{s8(u[pc + 1] >> 8)}'
        elif f == '22t': a = f'v{A}, v{B}, -> {pc + s16(u[pc + 1]):04x}'
        elif f == '22s': a = f'v{A}, v{B}, #{s16(u[pc + 1])}'
        elif f == '22c':
            ix = u[pc + 1]; r = dx.field(ix) if 0x52 <= op <= 0x5f else dx.t(ix)
            a = f'v{A}, v{B}, {r}'
        elif f in ('30t',): a = f'-> {pc + s32(u[pc + 1] | (u[pc + 2] << 16)):04x}'
        elif f == '31i': a = f'v{AA}, #{s32(u[pc + 1] | (u[pc + 2] << 16))}'
        elif f == '31t': a = f'v{AA}, payload -> {pc + s32(u[pc + 1] | (u[pc + 2] << 16)):04x}'
        elif f == '35c':
            cnt = B; G = A; ix = u[pc + 1]; w2 = u[pc + 2]
            rr = [w2 & 0xf, (w2 >> 4) & 0xf, (w2 >> 8) & 0xf, w2 >> 12, G][:cnt]
            r = dx.method(ix) if op != 0x24 else dx.t(ix)
            a = '{' + ', '.join(f'v{x}' for x in rr) + '}, ' + r
        elif f == '3rc':
            ix = u[pc + 1]; c = u[pc + 2]
            r = dx.method(ix) if op != 0x25 else dx.t(ix)
            a = f'{{v{c} .. v{c + AA - 1}}}, {r}'
        else: a = '(...)'
        raw = ' '.join(f'{x:04x}' for x in u[pc:pc + sz])
        out(f'{pc:04x} [@0x{base + 2 * pc:x}] {raw:<20} {name} {a}')
        pc += sz


def main():
    dx = Dex(open(sys.argv[1], 'rb').read())
    cmd = sys.argv[2]
    if cmd == 'find':
        for mi, co in dx.methods():
            m = dx.method(mi)
            if sys.argv[3] in m:
                print(m, hex(co))
    elif cmd == 'dis':
        cls, name = sys.argv[3], sys.argv[4]
        for mi, co in dx.methods():
            m = dx.method(mi)
            if m.startswith(cls + '->' + name + '(') and co:
                print('###', m); disasm(dx, co)
    elif cmd == 'callers':
        pat = sys.argv[3]
        for mi, co in dx.methods():
            if not co:
                continue
            lines = []
            disasm(dx, co, lines.append)
            if any(pat in l and 'invoke' in l for l in lines):
                print(dx.method(mi), hex(co))


if __name__ == '__main__':
    main()
