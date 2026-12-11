#!/usr/bin/env python3
"""List the words of a selfie (macOS) image that point into the dyld shared
cache of the process that wrote it.

Such pointers are only valid until the next reboot (the shared cache moves),
except in __data, where restore merges them with fresh values. Run this on
the same boot as the snapshot so that the addresses can be named:

    tools/cacheptrs.py image.img [--names]
"""
import ctypes
import ctypes.util
import struct
import sys
from collections import Counter

PAGE = 0x4000
NSIG = 32
# layout of Header in selfie_macos.c
HDR_FMT = "<8sII16s" + "Q" * 9
CTX_SIZE = 21 * 8
SIGSET = 4
SIGACTION = 16  # handler, mask (4), flags (4)
STACK_T = 24
PATH_MAX = 1024


def main():
    path = sys.argv[1]
    names = "--names" in sys.argv
    f = open(path, "rb")
    fixed = struct.calcsize(HDR_FMT)
    (magic, version, nsect, uuid, exebase, cachebase, cachesize, zonenext,
     munge, guard, tlvsize, tlvbase, nregion) = struct.unpack(
         HDR_FMT, f.read(fixed))
    assert magic == b"SELFIEM1", magic
    rest = CTX_SIZE + SIGSET + 4 + NSIG * SIGACTION + STACK_T + PATH_MAX
    hdrsize = (fixed + rest + 7) & ~7
    f.read(hdrsize - fixed)
    lo, hi = cachebase, cachebase + cachesize
    hits = []

    def scan(data, base, where):
        n = len(data) // 8
        for i, v in enumerate(struct.unpack_from("<%dQ" % n, data)):
            if lo <= v < hi:
                hits.append((where, base + 8 * i, v))

    for _ in range(nsect):
        addr, size, merge, _pad = struct.unpack("<QQII", f.read(24))
        init = f.read(size) if merge else None
        saved = f.read(size)
        if merge:
            # unchanged words are replaced by fresh values at restore
            changed = bytearray(saved)
            for i in range(0, size - size % 8, 8):
                if saved[i:i + 8] == init[i:i + 8]:
                    changed[i:i + 8] = b"\0" * 8
            saved = bytes(changed)
        scan(saved, addr, "section@%x" % addr)
    for _ in range(nregion):
        addr, size, prot, maxprot = struct.unpack("<QQii", f.read(24))
        while True:
            off, ln = struct.unpack("<QQ", f.read(16))
            if off == 2**64 - 1:
                break
            scan(f.read(ln), addr + off, "zone")
    print("cache %x-%x; %d words point into it" % (lo, hi, len(hits)))
    if not hits:
        return
    libc = ctypes.CDLL(None)

    class DlInfo(ctypes.Structure):
        _fields_ = [("fname", ctypes.c_char_p), ("fbase", ctypes.c_void_p),
                    ("sname", ctypes.c_char_p), ("saddr", ctypes.c_void_p)]

    def name(v):
        info = DlInfo()
        if libc.dladdr(ctypes.c_void_p(v), ctypes.byref(info)) == 0:
            return "?"
        lib = (info.fname or b"?").decode().rsplit("/", 1)[-1]
        sym = (info.sname or b"").decode()
        return "%s %s" % (lib, sym)

    per = Counter()
    for where, at, v in hits:
        n = name(v)
        per[(where.split("@")[0], n.split(" ")[0])] += 1
        if names:
            print("  %-18s %x -> %x %s" % (where, at, v, n))
    for (where, lib), c in per.most_common():
        print("  %6d in %-8s -> %s" % (c, where, lib))


if __name__ == "__main__":
    main()
