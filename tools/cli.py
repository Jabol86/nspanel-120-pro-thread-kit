"""Talk to the OpenThread CLI on the NSPanel radio through the TCP bridge.
Usage: cli.py [--run] cmd1 cmd2 ...   (--run first selects '2. run' in the bootloader menu)"""
import socket, sys, time

import os as _os
HOST, PORT = _os.environ["NSPANEL_IP"], 9999
args = sys.argv[1:]
run = False
if args and args[0] == "--run":
    run, args = True, args[1:]


def drain(s, secs):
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
if run:
    s.sendall(b"2")
    print("after run:", drain(s, 3.0))
s.sendall(b"\r\n")
print("prompt:", drain(s, 1.0))
import re as _re
mask = lambda t: _re.sub(r"[0-9a-fA-F]{48,}", "<TLV-HIDDEN>", t)
mask2 = lambda t: _re.sub(r"(Network Key: )[0-9a-fA-F]+", r"\1<HIDDEN>", t)
for c in args:
    wait = 2.5
    if "@" in c:
        c, w = c.rsplit("@", 1)
        wait = float(w)
    # The stock Sonoff zgateway daemon keeps sending Zigbee (ASH) frames to the
    # radio every few minutes; the Thread CLI sees them as junk glued to the
    # next command. Flush the line first and retry once if that still happens.
    # "$NSP_TLV" in a command is replaced with the value of the NSP_TLV environment variable
    # (the Thread dataset does not end up in the process list or in any history).
    if "$NSP_TLV" in c:
        c = c.replace("$NSP_TLV", _os.environ["NSP_TLV"])
    for attempt in (1, 2):
        s.sendall(b"\r\n")
        drain(s, 0.3)
        s.sendall(c.encode() + b"\r\n")
        out = drain(s, wait)
        text = out.decode("ascii", errors="replace").replace("\ufffd", "?").strip()
        if "InvalidCommand" not in text or attempt == 2:
            break
    print(f"> {mask(c)}\n{mask2(mask(text))}\n", flush=True)
s.close()
