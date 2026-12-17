# Flak-Gunner
Flak Gunner is an original game idea, played from the perspective of someone manning an anti-aircraft gun during an attack.

This version is written in Z80 machine language for the **TRS-80 Model I** (16K, no ROM calls).

## Running it

| File | How to use it |
|------|---------------|
| `flak.cmd` | trs80gp: `trs80gp -m1 flak.cmd`, or copy to a DOS disk as `FLAK/CMD` and type `FLAK` |
| `flak.cas` | Level II tape: `SYSTEM`, then `FLAK`, then `/` at the `*?` prompt |

Some browsers block downloads ending in `.cmd` (it is also a Windows script extension). Download it zipped, or rename it after downloading.

## How to play

You look through a circular gunsight. Planes appear as dots on the horizon and grow as they close in.

- **Arrow keys** move the sight (hold to speed up)
- **Space** fires a flak burst at the crosshair centre
- **Z** toggles the 2X zoom scope (easier long shots, but you see less of the sky)
- **P** pauses; press P again to resume

Scoring by range: dot 200, tiny 100, small 50, medium 25, large 10, close 5.

Your three guns sit on the hills. A plane that reaches you knocks one out. Every 12–23 seconds a bonus
bomber crosses the top of the sky (listen for its engine) and drops a bomb on one of your guns: shoot the
bomber for 500, or the falling bomb for 50. Lose all three guns and the game is over. Every 10 kills
starts a faster level with more planes. Sound goes out the cassette port.

## Building

Needs Python 3 and [z80asm](https://www.nongnu.org/z80asm/) (`apt install z80asm`).

```bash
python3 build.py
```

This runs `gen.py` (sprite, terrain and lookup tables into `tables.inc`), assembles `flak.asm` at 5200H and
writes `flak.cmd` and `flak.cas`.

## Testing

`test/` holds a small Z80 / TRS-80 Model I emulator in JavaScript and a scripted runner that prints the
screen as text, for checking changes without a real machine:

```bash
node test/run.js "cyc:2000000,down:SPACE,cyc:200000,up:SPACE,wait:100,stats,vars,show"
```

Steps: `wait:N` frames, `cyc:N` CPU cycles, `down:KEY` / `up:KEY`, `show` (screen), `stats` (frame rate), `vars` (game state).
