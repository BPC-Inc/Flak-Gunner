// Minimal TRS-80 Model I machine: 48K RAM, memory-mapped keyboard and video, cassette-port sound.
(function (root) {
  'use strict';
  const Z80 = root.Z80 || (typeof require !== 'undefined' ? require('./z80.js') : null);
  const CLOCK = 1774080;

  // Key matrix: [row, bit] for 3801h..3880h
  const KEYS = {
    '@': [0, 0], ENTER: [6, 0], CLEAR: [6, 1], BREAK: [6, 2], UP: [6, 3], DOWN: [6, 4], LEFT: [6, 5], RIGHT: [6, 6],
    SPACE: [6, 7], SHIFT: [7, 0],
  };
  'ABCDEFG'.split('').forEach((c, i) => KEYS[c] = [0, i + 1]);
  'HIJKLMNO'.split('').forEach((c, i) => KEYS[c] = [1, i]);
  'PQRSTUVW'.split('').forEach((c, i) => KEYS[c] = [2, i]);
  'XYZ'.split('').forEach((c, i) => KEYS[c] = [3, i]);
  '01234567'.split('').forEach((c, i) => KEYS[c] = [4, i]);
  '89:;,-./'.split('').forEach((c, i) => KEYS[c] = [5, i]);

  class TRS80 {
    constructor() {
      this.mem = new Uint8Array(65536);
      this.kb = new Uint8Array(8);
      this.onSound = null;
      const self = this;
      this.cpu = new Z80({
        read(a) {
          if (a >= 0x3800 && a < 0x3C00) {
            let v = 0;
            for (let i = 0; i < 8; i++) if (a & (1 << i)) v |= self.kb[i];
            return v;
          }
          return self.mem[a];
        },
        write(a, v) { if (a >= 0x3C00) self.mem[a] = v; },
        in() { return 0xFF; },
        out(p, v) {
          if ((p & 255) === 0xFF && self.onSound) self.onSound(self.cpu.cycles, [0, 1, -1, 0][v & 3]);
        },
      });
    }
    static get CLOCK() { return CLOCK; }
    static get KEYS() { return KEYS; }
    load(bin, org, entry) { this.mem.set(bin, org); this.cpu.pc = entry === undefined ? org : entry; }
    // load a /CMD file image
    loadCmd(bytes) {
      let i = 0, entry = null;
      while (i < bytes.length) {
        const type = bytes[i], len0 = bytes[i + 1];
        let len = len0 === 0 ? 256 : len0;
        if (type === 1) {
          if (len0 <= 2) len = len0 + 256;
          const addr = bytes[i + 2] | (bytes[i + 3] << 8);
          this.mem.set(bytes.subarray(i + 4, i + 2 + len), addr);
          i += 2 + len;
        } else if (type === 2) {
          entry = bytes[i + 2] | (bytes[i + 3] << 8);
          break;
        } else i += 2 + len;
      }
      this.cpu.pc = entry;
    }
    key(name, down) {
      const k = KEYS[name];
      if (!k) return;
      if (down) this.kb[k[0]] |= 1 << k[1]; else this.kb[k[0]] &= ~(1 << k[1]);
    }
    run(cycles) {
      const end = this.cpu.cycles + cycles;
      while (this.cpu.cycles < end) this.cpu.step();
    }
    screen() { return this.mem.subarray(0x3C00, 0x4000); }
  }
  root.TRS80 = TRS80;
  if (typeof module !== 'undefined') module.exports = TRS80;
})(typeof window !== 'undefined' ? window : globalThis);
