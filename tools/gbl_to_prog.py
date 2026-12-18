"""Rewrite ERASEPROG tags (0xFD0303FD) to classic PROG (0xFE0101FE) and fix the END CRC.
Gecko Bootloader 1.12 only understands PROG. Usage: gbl_to_prog.py <in.gbl> <out.gbl>"""
import struct, sys, zlib

ERASEPROG, PROG, END = 0xFD0303FD, 0xFE0101FE, 0xFC0404FC
src, dst = sys.argv[1], sys.argv[2]
d = bytearray(open(src, "rb").read())
off = 0
while off < len(d):
    tid, ln = struct.unpack_from("<II", d, off)
    if tid == ERASEPROG:
        struct.pack_into("<I", d, off, PROG)
    if tid == END:
        crc = zlib.crc32(bytes(d[: off + 8])) & 0xFFFFFFFF
        struct.pack_into("<I", d, off + 8, crc)
        d = d[: off + 12]
        break
    off += 8 + ln
open(dst, "wb").write(d)
print("written", dst, len(d))
