"""Print the records of a Gecko bootloader image (.gbl) and check its CRC. Usage: gblinfo.py <file.gbl>"""
import struct, sys, zlib

NAMES = {
    0x03A617EB: "HEADER", 0xF40A0AF4: "APPLICATION", 0xFE0101FE: "PROG",
    0xFD0303FD: "PROG_ERASEPROG", 0xFD0505FD: "PROG_LZ4", 0xFD0707FD: "PROG_LZMA", 0xFC0404FC: "END",
    0xF50909F5: "SE_UPGRADE", 0xF60808F6: "METADATA", 0xF70A0AF7: "SIGNATURE",
    0xFB0202FB: "ENC_INIT", 0xF90707F9: "ENC_DATA", 0xFA0606FA: "VERSION_DEP",
}
d = open(sys.argv[1], "rb").read()
off = 0
while off < len(d):
    tid, ln = struct.unpack_from("<II", d, off)
    body = d[off + 8: off + 8 + ln]
    name = NAMES.get(tid, hex(tid))
    extra = ""
    if name == "HEADER":
        ver, typ = struct.unpack_from("<II", body)
        extra = f"version=0x{ver:08x} type=0x{typ:x}"
    elif name.startswith("PROG"):
        addr = struct.unpack_from("<I", body)[0]
        extra = f"flash_start=0x{addr:08x} data_len={ln-4} end=0x{addr+ln-4:08x}"
        if name == "PROG":
            sp, rv = struct.unpack_from("<II", body, 4)
            if addr in (0x6000, 0x0, 0x4000, 0x8000):
                extra += f" | vector: SP=0x{sp:08x} Reset=0x{rv:08x}"
    elif name == "APPLICATION":
        typ, ver, cap = struct.unpack_from("<III", body)
        extra = f"type=0x{typ:x} version={ver} caps=0x{cap:x}"
    elif name == "METADATA":
        extra = body.decode(errors="replace")
    elif name == "END":
        crc = struct.unpack_from("<I", body)[0]
        calc = zlib.crc32(d[: off + 8]) & 0xFFFFFFFF
        extra = f"crc=0x{crc:08x} calc=0x{calc:08x} {'OK' if crc == calc else 'MISMATCH'}"
    print(f"{off:6d} {name:12s} len={ln:6d} {extra}")
    off += 8 + ln
    if name == "END":
        break
