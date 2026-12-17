#!/usr/bin/env python3
"""Builds FLAK GUNNER: flak.cmd (TRS-DOS/LDOS /CMD), flak.cas (Level II SYSTEM tape) and flak.bin."""
import re
import subprocess
import sys

ORG = 0x5200
NAME = "FLAK"

subprocess.run([sys.executable, "gen.py"], check=True, stdout=subprocess.DEVNULL)
r = subprocess.run(["z80asm", "-L", "-o", "flak.bin", "flak.asm"], capture_output=True, text=True)
if r.returncode:
    sys.exit(r.stderr)
labels = {}
for line in r.stderr.splitlines():          # -L writes "name: equ $XXXX" to stderr
    m = re.match(r"(\w+):\s+equ \$([0-9a-fA-F]+)", line)
    if m:
        labels[m.group(1)] = int(m.group(2), 16)
code = open("flak.bin", "rb").read()
end = ORG + len(code)
print(f"code 5200h-{end - 1:04X}h ({len(code)} bytes)")
assert end <= 0x6800, "program overlaps the screen buffer at 6800h"
assert labels["tabpage"] & 0xFF == 0

# ---- /CMD file: load blocks (01 len addr data) + transfer address (02 02 addr)
cmd = bytearray()
for off in range(0, len(code), 254):
    chunk = code[off:off + 254]
    addr = ORG + off
    cmd += bytes([1, (len(chunk) + 2) & 0xFF, addr & 0xFF, addr >> 8]) + chunk
cmd += bytes([2, 2, ORG & 0xFF, ORG >> 8])
open("flak.cmd", "wb").write(cmd)

# ---- .CAS SYSTEM tape (500 baud): leader, A5, 55, name, data blocks, 78 + entry
cas = bytearray(b"\x00" * 255 + b"\xA5\x55" + NAME.ljust(6).encode())
for off in range(0, len(code), 256):
    chunk = code[off:off + 256]
    addr = ORG + off
    cas += bytes([0x3C, len(chunk) & 0xFF, addr & 0xFF, addr >> 8]) + chunk
    cas.append(((addr & 0xFF) + (addr >> 8) + sum(chunk)) & 0xFF)
cas += bytes([0x78, ORG & 0xFF, ORG >> 8])
open("flak.cas", "wb").write(cas)

# label map for the test harness
with open("flak.sym", "w") as f:
    for k, v in sorted(labels.items(), key=lambda kv: kv[1]):
        f.write(f"{k} {v:04X}\n")
print("wrote flak.cmd, flak.cas, flak.bin, flak.sym")
