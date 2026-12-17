#!/usr/bin/env python3
"""Generates tables.inc (lookup tables, terrain and sprite pixel lists) for flak.asm."""
import math

BUF = 0x6800      # back buffer (page aligned) - must match flak.asm
out = []
emit = out.append


def defb(label, values):
    if label:
        emit(f"{label}:")
    vals = [v & 255 for v in values]
    for i in range(0, len(vals), 16):
        emit("        defb " + ",".join(str(v) for v in vals[i:i + 16]))


def sprite_from_art(art):
    """Art rows use '#' for pixels and 'O' for a pixel at the sprite centre (0,0).
    '+' marks the centre without a pixel."""
    rows = [r for r in art.strip("\n").split("\n")]
    cx = cy = None
    for y, r in enumerate(rows):
        for x, ch in enumerate(r):
            if ch in "O+":
                cx, cy = x, y
    pts = []
    for y, r in enumerate(rows):
        for x, ch in enumerate(r):
            if ch in "#O":
                pts.append((x - cx, y - cy))
    return pts


def emit_sprite(label, pts):
    flat = []
    for dx, dy in pts:
        flat += [dx, dy]
    emit(f"{label}:")
    defb(None, [len(pts)] + flat)


# ---- Y lookup page: +0 left-pixel mask, +64 row address low, +128 row address high
emit("        defs (256 - ($ & 255)) & 255")
emit("tabpage:")
ybit = [(1, 4, 16)[y % 3] for y in range(48)] + [0] * 16
rowaddr = [BUF + (y // 3) * 64 for y in range(48)]
defb(None, ybit)
defb(None, [a & 255 for a in rowaddr] + [0] * 16)
defb(None, [a >> 8 for a in rowaddr] + [0] * 16)
emit("        defs 64")

# ---- Terrain: height (top pixel row) for each world column 0..127
terr = []
for x in range(128):
    h = 44.5 - 1.5 * math.sin(x / 7.0) - 1.0 * math.sin(x / 3.1 + 2) - 9 * math.exp(-((x - 28) / 8.0) ** 2) \
        - 7 * math.exp(-((x - 92) / 6.0) ** 2) - 2.5 * math.exp(-((x - 60) / 12.0) ** 2)
    terr.append(max(36, min(47, int(round(h)))))
defb("terrain", terr)

# ---- Distance -> stage (z high byte 0..255). Far = stage 0 (dot), near = stage 5.
def stage_of(z):
    if z >= 200: return 0
    if z >= 150: return 1
    if z >= 105: return 2
    if z >= 65: return 3
    if z >= 30: return 4
    return 5
defb("zstage", [stage_of(z) for z in range(256)])

# ---- Plane sprites, head-on view of an approaching bomber, 6 sizes (7th used when zoomed)
S = [
    "O",
    "#O#",
    """
..#..
##O##
""",
    """
....#....
###.O.###
#########
..#...#..
""",
    """
.......#.......
....###O###....
###############
...#..###..#...
""",
    """
...........#...........
......#####O#####......
..........###..........
#######################
....##....###....##....
....##.....#.....##....
""",
    """
...............#...............
...............#...............
........#######O#######........
..............###..............
###############################
.....###......###......###.....
.....###.......#.......###.....
......#.................#......
""",
]
# Make sure the bigger sprites have their centre at the wing line, so recentre manually:
sprites = []
for i, art in enumerate(S):
    pts = sprite_from_art(art)
    sprites.append(pts)

# Shift sprites so (0,0) is the wing row for sizes >= 3 (art centre marker is on the tail row)
def recenter(pts):
    xs = [p[0] for p in pts]
    ys = [p[1] for p in pts]
    # wing row = the widest row
    rows = {}
    for x, y in pts:
        rows.setdefault(y, []).append(x)
    wing = max(rows, key=lambda r: len(rows[r]))
    return [(x, y - wing) for x, y in pts]

sprites = [recenter(p) for p in sprites]
for i, pts in enumerate(sprites):
    emit_sprite(f"spr{i}", pts)
emit("sprtab:")
emit("        defw " + ",".join(f"spr{i}" for i in range(len(sprites))))
# hit boxes: half width, top extent (negative dy), bottom extent
defb("sprhw", [max(abs(x) for x, y in p) for p in sprites])
defb("sprtop", [-min(y for x, y in p) for p in sprites])
defb("sprbot", [max(y for x, y in p) for p in sprites])

# ---- Gun sight: ellipse (pixels are taller than wide) + crosshair with a gap in the middle
pts = set()
rx, ry = 10, 7.5
for i in range(720):
    a = i * math.pi / 360
    pts.add((int(round(rx * math.cos(a))), int(round(ry * math.sin(a)))))
for x in list(range(-14, -2)) + list(range(3, 15)):
    pts.add((x, 0))
for y in list(range(-10, -1)) + list(range(2, 11)):
    pts.add((0, y))
for x in (-6, 6):           # range ticks
    pts.add((x, -1)); pts.add((x, 1))
for y in (-4, 4):
    pts.add((-1, y)); pts.add((1, y))
emit_sprite("sight", sorted(pts, key=lambda p: (p[1], p[0])))

# ---- Flak burst frames
emit_sprite("burst1", sprite_from_art("""
#.#
.O.
#.#
"""))
emit_sprite("burst2", sprite_from_art("""
..#.#..
#.....#
...+...
#.....#
..#.#..
"""))

# ---- Points per stage as 6 ASCII digits
pts_val = [200, 100, 50, 25, 10, 5]
emit("ptstab:")
for v in pts_val:
    emit(f'        defb "{v:06d}"')
emit('bonpts: defb "000500"')

# ---- Bonus bomber, side view, flying right (nose on the right); mirrored for flying left
bomber = sprite_from_art("""
##..............
###.....##......
########O#######
.##############.
........##......
""")
emit_sprite("bomr", bomber)
emit_sprite("boml", [(-x, y) for x, y in bomber])

# ---- Your three AA guns on the ground
GUNX = [20, 64, 108]
defb("gunx", GUNX)
defb("guny", [terr[x] - 1 for x in GUNX])
emit_sprite("gunspr", sprite_from_art("""
.....#
....#.
..##..
.####.
##O###
"""))
emit_sprite("wreck", sprite_from_art("""
.#..#.
##O###
"""))
emit_sprite("bombspr", [(0, -1), (0, 0)])

open("tables.inc", "w").write("\n".join(out) + "\n")

# Preview sprites to stdout
for i, p in enumerate(sprites):
    xs = [x for x, y in p]; ys = [y for x, y in p]
    print(f"stage {i}: {len(p)} px")
    for y in range(min(ys), max(ys) + 1):
        print("   " + "".join("#" if (x, y) in p else "." for x in range(min(xs), max(xs) + 1)))
print("terrain", terr)
