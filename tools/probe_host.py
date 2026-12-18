"""Host side for the NSPanel MG21 UART probe. Each step uses one TCP connection
to the one-shot bridge on the panel (busybox nc <-> /dev/ttyS5)."""
import asyncio, socket, sys, time, threading, logging
from universal_silabs_flasher.flasher import Flasher
from universal_silabs_flasher.const import ApplicationType

logging.basicConfig(level=logging.WARNING)
import os as _os
HOST, PORT = _os.environ["NSPANEL_IP"], 9999
DEV = f"socket://{HOST}:{PORT}"
step = sys.argv[1]


async def enter():
    f = Flasher(device=DEV, probe_methods=[(ApplicationType.EZSP, 115200)])
    async with f._connect_ezsp(115200) as ezsp:
        try:
            print("launchStandaloneBootloader ->", await ezsp.launchStandaloneBootloader(mode=0x01), flush=True)
        except TimeoutError:
            print("no reply (bootloader probably launched)", flush=True)


async def blcheck():
    f = Flasher(device=DEV, probe_methods=[(ApplicationType.GECKO_BOOTLOADER, 115200)])
    async with f._connect_gecko_bootloader(115200) as gecko:
        print("BOOTLOADER OK, version", await gecko.probe(), flush=True)


async def upload(path):
    data = open(path, "rb").read()
    f = Flasher(device=DEV, probe_methods=[(ApplicationType.GECKO_BOOTLOADER, 115200)])
    async with f._connect_gecko_bootloader(115200) as gecko:
        print("bootloader", await gecko.probe(), flush=True)
        last = [0]

        def prog(cur, total):
            pct = cur * 100 // total
            if pct >= last[0] + 10:
                last[0] = pct
                print(f"  upload {pct}%", flush=True)

        await gecko.upload_firmware(data, progress_callback=prog)
        print("upload done, running firmware", flush=True)
        await gecko.run_firmware()
        print("firmware started (menu did not come back)", flush=True)


def listen(seconds=80, run_first=False):
    s = socket.create_connection((HOST, PORT), timeout=5)
    s.settimeout(0.2)
    if run_first:
        s.sendall(b"2")
        time.sleep(0.5)
        try:
            print("after '2':", s.recv(4096), flush=True)
        except socket.timeout:
            print("after '2': (nothing)", flush=True)
    stop = threading.Event()
    ack = threading.Event()

    def writer():
        chunk = b"\x55" * 64
        while not stop.is_set():
            try:
                s.sendall(b"K" * 8 if ack.is_set() else chunk)
            except OSError:
                return
            time.sleep(0.004)

    th = threading.Thread(target=writer, daemon=True)
    th.start()
    buf = b""
    t0 = time.time()
    seen = set()
    result = None
    while time.time() - t0 < seconds:
        try:
            d = s.recv(4096)
            if not d:
                break
            buf += d
        except socket.timeout:
            pass
        while b"\n" in buf:
            line, buf = buf.split(b"\n", 1)
            line = line.strip().decode(errors="replace")
            if line and "NSPROBE" not in line and line not in seen:
                seen.add(line)
                print(f"[{time.time()-t0:5.1f}s] other: {line[:120]!r}", flush=True)
            if "NSPROBE" in line:
                if line not in seen:
                    print(f"[{time.time()-t0:5.1f}s] {line}", flush=True)
                    seen.add(line)
                if "NSPROBE OK" in line:
                    result = line
                else:
                    ack.set()
        if result and time.time() - t0 > 0:
            time.sleep(1.0)
            break
    stop.set()
    s.close()
    print("RESULT:", result, flush=True)


if step == "enter":
    asyncio.run(enter())
elif step == "blcheck":
    asyncio.run(blcheck())
elif step == "upload":
    asyncio.run(upload(sys.argv[2]))
elif step == "listen":
    listen()
elif step == "runlisten":
    listen(run_first=True)
