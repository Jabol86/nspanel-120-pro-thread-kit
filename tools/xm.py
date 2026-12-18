"""Raw Gecko bootloader XMODEM-CRC upload with full logging of what the bootloader says."""
import socket, sys, time

import os as _os
HOST, PORT = _os.environ["NSPANEL_IP"], 9999
SOH, EOT, ACK, NAK, CAN = 0x01, 0x04, 0x06, 0x15, 0x18


def crc16(data):
    crc = 0
    for b in data:
        crc ^= b << 8
        for _ in range(8):
            crc = ((crc << 1) ^ 0x1021) if crc & 0x8000 else (crc << 1)
            crc &= 0xFFFF
    return crc


def read_until_any(s, secs):
    """Return as soon as at least one byte arrived (or after secs)."""
    end = time.time() + secs
    while time.time() < end:
        try:
            d = s.recv(4096)
            if d:
                return d
            return b""
        except socket.timeout:
            pass
    return b""


def read_for(s, secs):
    out = b""
    end = time.time() + secs
    while time.time() < end:
        try:
            d = s.recv(4096)
            if not d:
                break
            out += d
        except socket.timeout:
            pass
    return out


s = socket.create_connection((HOST, PORT), timeout=5)
s.settimeout(0.1)
mode = sys.argv[1]

s.sendall(b"\n")
print("MENU:", read_for(s, 1.5))
if mode == "menu":
    sys.exit()

data = open(sys.argv[2], "rb").read()
pad = (-len(data)) % 128
data += b"\xff" * pad
s.sendall(b"1")
r = read_for(s, 3)
print("AFTER '1':", r)
if b"C" not in r:
    print("no XMODEM C, abort")
    sys.exit(1)

blocks = [data[i : i + 128] for i in range(0, len(data), 128)]
for n, blk in enumerate(blocks, start=1):
    pkt = bytes([SOH, n & 0xFF, 0xFF - (n & 0xFF)]) + blk + crc16(blk).to_bytes(2, "big")
    for attempt in range(4):
        s.sendall(pkt)
        r = read_until_any(s, 3.0)
        if r[:1] == bytes([ACK]):
            break
        print(f"block {n}/{len(blocks)} attempt {attempt}: {r!r}")
        if CAN in r:
            print("CANCELLED by bootloader at block", n)
            print("TRAILING:", read_for(s, 2))
            s.sendall(b"\n")
            print("MENU:", read_for(s, 1.5))
            sys.exit(2)
    else:
        print("giving up at block", n)
        sys.exit(3)
    if n % 250 == 0:
        print(f"  block {n}/{len(blocks)} ok", flush=True)

s.sendall(bytes([EOT]))
print("AFTER EOT:", read_for(s, 3))
s.sendall(b"\n")
print("MENU:", read_for(s, 1.5))
