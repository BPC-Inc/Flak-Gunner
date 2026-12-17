// Compact Z80 CPU emulator. Documented instructions plus IXh/IXl and DDCB register copies.
// Usage: const cpu = new Z80({read(a), write(a,v), in(p), out(p,v)}); cpu.step() -> T-states.
(function (root) {
  'use strict';
  const FS = 0x80, FZ = 0x40, FY = 0x20, FH = 0x10, FX = 0x08, FP = 0x04, FN = 0x02, FC = 0x01;
  const SZ = new Uint8Array(256), SZP = new Uint8Array(256);
  for (let i = 0; i < 256; i++) {
    SZ[i] = (i & (FS | FY | FX)) | (i === 0 ? FZ : 0);
    let p = i; p ^= p >> 4; p ^= p >> 2; p ^= p >> 1;
    SZP[i] = SZ[i] | ((p & 1) ? 0 : FP);
  }
  const CYC = [
    4, 10, 7, 6, 4, 4, 7, 4, 4, 11, 7, 6, 4, 4, 7, 4,
    8, 10, 7, 6, 4, 4, 7, 4, 12, 11, 7, 6, 4, 4, 7, 4,
    7, 10, 16, 6, 4, 4, 7, 4, 7, 11, 16, 6, 4, 4, 7, 4,
    7, 10, 13, 6, 11, 11, 10, 4, 7, 11, 13, 6, 4, 4, 7, 4,
    4, 4, 4, 4, 4, 4, 7, 4, 4, 4, 4, 4, 4, 4, 7, 4,
    4, 4, 4, 4, 4, 4, 7, 4, 4, 4, 4, 4, 4, 4, 7, 4,
    4, 4, 4, 4, 4, 4, 7, 4, 4, 4, 4, 4, 4, 4, 7, 4,
    7, 7, 7, 7, 7, 7, 4, 7, 4, 4, 4, 4, 4, 4, 7, 4,
    4, 4, 4, 4, 4, 4, 7, 4, 4, 4, 4, 4, 4, 4, 7, 4,
    4, 4, 4, 4, 4, 4, 7, 4, 4, 4, 4, 4, 4, 4, 7, 4,
    4, 4, 4, 4, 4, 4, 7, 4, 4, 4, 4, 4, 4, 4, 7, 4,
    4, 4, 4, 4, 4, 4, 7, 4, 4, 4, 4, 4, 4, 4, 7, 4,
    5, 10, 10, 10, 10, 11, 7, 11, 5, 10, 10, 0, 10, 17, 7, 11,
    5, 10, 10, 11, 10, 11, 7, 11, 5, 4, 10, 11, 10, 0, 7, 11,
    5, 10, 10, 19, 10, 11, 7, 11, 5, 4, 10, 4, 10, 0, 7, 11,
    5, 10, 10, 4, 10, 11, 7, 11, 5, 6, 10, 4, 10, 0, 7, 11];

  class Z80 {
    constructor(bus) {
      this.bus = bus;
      this.reset();
    }
    reset() {
      this.r = new Uint8Array(8); // B C D E H L F A  (index 6 = F)
      this.a_ = this.f_ = 0; this.alt = new Uint8Array(6);
      this.ix = this.iy = 0xFFFF; this.sp = 0xFFFF; this.pc = 0;
      this.iff1 = this.iff2 = 0; this.im = 0; this.i = 0; this.rr = 0; this.halted = false;
      this.cycles = 0;
    }
    get a() { return this.r[7]; } set a(v) { this.r[7] = v; }
    get f() { return this.r[6]; } set f(v) { this.r[6] = v; }
    rb(a) { return this.bus.read(a & 0xFFFF); }
    wb(a, v) { this.bus.write(a & 0xFFFF, v & 0xFF); }
    rw(a) { return this.rb(a) | (this.rb(a + 1) << 8); }
    ww(a, v) { this.wb(a, v); this.wb(a + 1, v >> 8); }
    fetch() { const v = this.rb(this.pc); this.pc = (this.pc + 1) & 0xFFFF; return v; }
    fetchw() { const v = this.rw(this.pc); this.pc = (this.pc + 2) & 0xFFFF; return v; }
    fetchd() { const d = this.fetch(); return d < 128 ? d : d - 256; }
    push(v) { this.sp = (this.sp - 2) & 0xFFFF; this.ww(this.sp, v); }
    pop() { const v = this.rw(this.sp); this.sp = (this.sp + 2) & 0xFFFF; return v; }

    get bc() { return (this.r[0] << 8) | this.r[1]; } set bc(v) { this.r[0] = v >> 8; this.r[1] = v; }
    get de() { return (this.r[2] << 8) | this.r[3]; } set de(v) { this.r[2] = v >> 8; this.r[3] = v; }
    get hlr() { return (this.r[4] << 8) | this.r[5]; } set hlr(v) { this.r[4] = v >> 8; this.r[5] = v; }
    get af() { return (this.r[7] << 8) | this.r[6]; } set af(v) { this.r[7] = v >> 8; this.r[6] = v; }
    // HL or IX/IY depending on prefix
    get hl() { return this.p === 0 ? this.hlr : this.p === 1 ? this.ix : this.iy; }
    set hl(v) { v &= 0xFFFF; if (this.p === 0) this.hlr = v; else if (this.p === 1) this.ix = v; else this.iy = v; }
    getrp(i) { return i === 0 ? this.bc : i === 1 ? this.de : i === 2 ? this.hl : this.sp; }
    setrp(i, v) { v &= 0xFFFF; if (i === 0) this.bc = v; else if (i === 1) this.de = v; else if (i === 2) this.hl = v; else this.sp = v; }
    getrp2(i) { return i === 3 ? this.af : this.getrp(i); }
    setrp2(i, v) { if (i === 3) this.af = v & 0xFFFF; else this.setrp(i, v); }
    // memory operand address for (HL)/(IX+d); d fetched once per instruction
    maddr() {
      if (this.p === 0) return this.hlr;
      if (this.dis === null) { this.dis = this.fetchd(); this.cyc += 8; }
      return ((this.p === 1 ? this.ix : this.iy) + this.dis) & 0xFFFF;
    }
    // 8 bit register get/set; idx=false forces real H/L (when other operand is (IX+d))
    g8(i, idx = true) {
      if (i === 6) return this.rb(this.maddr());
      if ((i === 4 || i === 5) && this.p && idx) { const x = this.p === 1 ? this.ix : this.iy; return i === 4 ? x >> 8 : x & 255; }
      return this.r[i];
    }
    s8(i, v, idx = true) {
      v &= 255;
      if (i === 6) { this.wb(this.maddr(), v); return; }
      if ((i === 4 || i === 5) && this.p && idx) {
        let x = this.p === 1 ? this.ix : this.iy;
        x = i === 4 ? (x & 255) | (v << 8) : (x & 0xFF00) | v;
        if (this.p === 1) this.ix = x; else this.iy = x;
        return;
      }
      this.r[i] = v;
    }
    cond(c) {
      const f = this.f;
      switch (c) {
        case 0: return !(f & FZ); case 1: return !!(f & FZ); case 2: return !(f & FC); case 3: return !!(f & FC);
        case 4: return !(f & FP); case 5: return !!(f & FP); case 6: return !(f & FS); default: return !!(f & FS);
      }
    }
    // ---- ALU
    add8(v, c) {
      const a = this.a, r = a + v + c;
      this.f = SZ[r & 255] | ((r >> 8) & FC) | ((a ^ v ^ r) & FH) | (((a ^ ~v) & (a ^ r) & 0x80) ? FP : 0);
      this.a = r;
    }
    sub8(v, c, store = true) {
      const a = this.a, r = a - v - c;
      this.f = (SZ[r & 255] & ~(FY | FX)) | (store ? (r & (FY | FX)) : (v & (FY | FX))) | FN | ((r >> 8) & FC) |
        ((a ^ v ^ r) & FH) | (((a ^ v) & (a ^ r) & 0x80) ? FP : 0);
      if (store) this.a = r;
    }
    alu(op, v) {
      switch (op) {
        case 0: this.add8(v, 0); break;
        case 1: this.add8(v, this.f & FC); break;
        case 2: this.sub8(v, 0); break;
        case 3: this.sub8(v, this.f & FC); break;
        case 4: this.a &= v; this.f = SZP[this.a] | FH; break;
        case 5: this.a ^= v; this.f = SZP[this.a]; break;
        case 6: this.a |= v; this.f = SZP[this.a]; break;
        case 7: this.sub8(v, 0, false); break;
      }
    }
    inc8(v) { const r = (v + 1) & 255; this.f = (this.f & FC) | SZ[r] | ((r & 15) === 0 ? FH : 0) | (r === 0x80 ? FP : 0); return r; }
    dec8(v) { const r = (v - 1) & 255; this.f = (this.f & FC) | SZ[r] | FN | ((r & 15) === 15 ? FH : 0) | (r === 0x7F ? FP : 0); return r; }
    add16(a, b) {
      const r = a + b;
      this.f = (this.f & (FS | FZ | FP)) | ((r >> 16) & FC) | (((a ^ b ^ r) >> 8) & FH) | ((r >> 8) & (FY | FX));
      return r & 0xFFFF;
    }
    adc16(b) {
      const a = this.hlr, r = a + b + (this.f & FC);
      this.f = ((r >> 16) & FC) | (((a ^ b ^ r) >> 8) & FH) | (((a ^ ~b) & (a ^ r) & 0x8000) ? FP : 0) |
        ((r >> 8) & (FS | FY | FX)) | ((r & 0xFFFF) ? 0 : FZ);
      this.hlr = r & 0xFFFF;
    }
    sbc16(b) {
      const a = this.hlr, r = a - b - (this.f & FC);
      this.f = FN | ((r >> 16) & FC) | (((a ^ b ^ r) >> 8) & FH) | (((a ^ b) & (a ^ r) & 0x8000) ? FP : 0) |
        ((r >> 8) & (FS | FY | FX)) | ((r & 0xFFFF) ? 0 : FZ);
      this.hlr = r & 0xFFFF;
    }
    rot(op, v) {
      let c;
      switch (op) {
        case 0: c = v >> 7; v = (v << 1) | c; break;                      // RLC
        case 1: c = v & 1; v = (v >> 1) | (c << 7); break;                // RRC
        case 2: c = v >> 7; v = (v << 1) | (this.f & FC); break;          // RL
        case 3: c = v & 1; v = (v >> 1) | ((this.f & FC) << 7); break;    // RR
        case 4: c = v >> 7; v = v << 1; break;                            // SLA
        case 5: c = v & 1; v = (v >> 1) | (v & 0x80); break;              // SRA
        case 6: c = v >> 7; v = (v << 1) | 1; break;                      // SLL
        default: c = v & 1; v = v >> 1; break;                            // SRL
      }
      v &= 255; this.f = SZP[v] | c; return v;
    }

    step() {
      this.cyc = 0; this.p = 0; this.dis = null;
      if (this.halted) { this.cycles += 4; return 4; }
      let op = this.fetch();
      while (op === 0xDD || op === 0xFD) { this.p = op === 0xDD ? 1 : 2; this.cyc += 4; op = this.fetch(); }
      this.rr = (this.rr + 1) & 0x7F;
      if (op === 0xCB) { if (this.p) this.ddcb(); else this.cb(); }
      else if (op === 0xED) { this.p = 0; this.ed(); }
      else { this.cyc += CYC[op]; this.main(op); }
      this.cycles += this.cyc;
      return this.cyc;
    }

    main(op) {
      const x = op >> 6, y = (op >> 3) & 7, z = op & 7, pp = y >> 1, q = y & 1;
      if (x === 1) {
        if (op === 0x76) { this.halted = true; return; }
        if (y === 6) this.s8(6, this.g8(z, false));
        else if (z === 6) this.s8(y, this.g8(6), false);
        else this.s8(y, this.g8(z));
        return;
      }
      if (x === 2) { this.alu(y, this.g8(z)); return; }
      if (x === 0) {
        switch (z) {
          case 0:
            if (y === 0) return;
            if (y === 1) { const a = this.a_, f = this.f_; this.a_ = this.a; this.f_ = this.f; this.a = a; this.f = f; return; }
            if (y === 2) { const d = this.fetchd(); this.r[0] = (this.r[0] - 1) & 255; if (this.r[0]) { this.pc = (this.pc + d) & 0xFFFF; this.cyc += 5; } return; }
            if (y === 3) { const d = this.fetchd(); this.pc = (this.pc + d) & 0xFFFF; return; }
            { const d = this.fetchd(); if (this.cond(y - 4)) { this.pc = (this.pc + d) & 0xFFFF; this.cyc += 5; } return; }
          case 1:
            if (q === 0) this.setrp(pp, this.fetchw()); else this.hl = this.add16(this.hl, this.getrp(pp));
            return;
          case 2:
            if (q === 0) {
              if (pp === 0) this.wb(this.bc, this.a); else if (pp === 1) this.wb(this.de, this.a);
              else if (pp === 2) this.ww(this.fetchw(), this.hl); else this.wb(this.fetchw(), this.a);
            } else {
              if (pp === 0) this.a = this.rb(this.bc); else if (pp === 1) this.a = this.rb(this.de);
              else if (pp === 2) this.hl = this.rw(this.fetchw()); else this.a = this.rb(this.fetchw());
            }
            return;
          case 3: this.setrp(pp, this.getrp(pp) + (q ? -1 : 1)); return;
          case 4: { const ad = y === 6 ? this.maddr() : 0; if (y === 6) this.wb(ad, this.inc8(this.rb(ad))); else this.s8(y, this.inc8(this.g8(y))); return; }
          case 5: { const ad = y === 6 ? this.maddr() : 0; if (y === 6) this.wb(ad, this.dec8(this.rb(ad))); else this.s8(y, this.dec8(this.g8(y))); return; }
          case 6: { if (y === 6) { const ad = this.maddr(); this.wb(ad, this.fetch()); } else this.s8(y, this.fetch()); return; }
          case 7: {
            const a = this.a, f = this.f;
            switch (y) {
              case 0: { const c = a >> 7; this.a = (a << 1) | c; this.f = (f & (FS | FZ | FP)) | c | (this.a & (FY | FX)); return; }
              case 1: { const c = a & 1; this.a = (a >> 1) | (c << 7); this.f = (f & (FS | FZ | FP)) | c | (this.a & (FY | FX)); return; }
              case 2: { const c = a >> 7; this.a = (a << 1) | (f & FC); this.f = (f & (FS | FZ | FP)) | c | (this.a & (FY | FX)); return; }
              case 3: { const c = a & 1; this.a = (a >> 1) | ((f & FC) << 7); this.f = (f & (FS | FZ | FP)) | c | (this.a & (FY | FX)); return; }
              case 4: { // DAA
                let corr = 0, c = f & FC;
                if ((f & FH) || (a & 15) > 9) corr |= 6;
                if (c || a > 0x99) { corr |= 0x60; c = FC; }
                const r = (f & FN) ? a - corr : a + corr;
                this.a = r;
                this.f = SZP[this.a] | c | (f & FN) | ((a ^ this.a) & FH);
                return;
              }
              case 5: this.a = ~a; this.f = (f & (FS | FZ | FP | FC)) | FH | FN | (this.a & (FY | FX)); return;
              case 6: this.f = (f & (FS | FZ | FP)) | FC | (a & (FY | FX)); return;
              default: this.f = ((f & (FS | FZ | FP | FC)) | ((f & FC) ? FH : 0) | (a & (FY | FX))) ^ FC; return;
            }
          }
        }
      }
      // x === 3
      switch (z) {
        case 0: if (this.cond(y)) { this.pc = this.pop(); this.cyc += 6; } return;
        case 1:
          if (q === 0) { this.setrp2(pp, this.pop()); return; }
          if (pp === 0) { this.pc = this.pop(); return; }
          if (pp === 1) { // EXX
            const t = [this.r[0], this.r[1], this.r[2], this.r[3], this.r[4], this.r[5]];
            for (let i = 0; i < 6; i++) { this.r[i] = this.alt[i]; this.alt[i] = t[i]; }
            return;
          }
          if (pp === 2) { this.pc = this.hl; return; }
          this.sp = this.hl; return;
        case 2: { const a = this.fetchw(); if (this.cond(y)) this.pc = a; return; }
        case 3:
          switch (y) {
            case 0: this.pc = this.fetchw(); return;
            case 2: this.bus.out(this.fetch(), this.a); return;
            case 3: this.a = this.bus.in(this.fetch()); return;
            case 4: { const v = this.rw(this.sp); this.ww(this.sp, this.hl); this.hl = v; return; }
            case 5: { const v = this.de; this.de = this.hlr; this.hlr = v; return; }
            case 6: this.iff1 = this.iff2 = 0; return;
            case 7: this.iff1 = this.iff2 = 1; return;
          }
          return;
        case 4: { const a = this.fetchw(); if (this.cond(y)) { this.push(this.pc); this.pc = a; this.cyc += 7; } return; }
        case 5:
          if (q === 0) { this.push(this.getrp2(pp)); return; }
          { const a = this.fetchw(); this.push(this.pc); this.pc = a; return; }
        case 6: this.alu(y, this.fetch()); return;
        case 7: this.push(this.pc); this.pc = y * 8; return;
      }
    }

    cb() {
      const op = this.fetch(), x = op >> 6, y = (op >> 3) & 7, z = op & 7;
      this.cyc += z === 6 ? (x === 1 ? 12 : 15) : 8;
      const v = this.g8(z);
      if (x === 0) this.s8(z, this.rot(y, v));
      else if (x === 1) this.bit(y, v);
      else if (x === 2) this.s8(z, v & ~(1 << y));
      else this.s8(z, v | (1 << y));
    }
    bit(y, v) {
      const b = v & (1 << y);
      this.f = (this.f & FC) | FH | (b ? 0 : FZ | FP) | (b & FS) | (v & (FY | FX));
    }
    ddcb() {
      this.dis = this.fetchd();
      const op = this.fetch(), x = op >> 6, y = (op >> 3) & 7, z = op & 7;
      const ad = ((this.p === 1 ? this.ix : this.iy) + this.dis) & 0xFFFF;
      this.cyc += x === 1 ? 16 : 19;
      let v = this.rb(ad);
      if (x === 1) { this.bit(y, v); return; }
      if (x === 0) v = this.rot(y, v); else if (x === 2) v &= ~(1 << y); else v |= 1 << y;
      this.wb(ad, v);
      if (z !== 6) this.r[z] = v & 255;
    }

    ed() {
      const op = this.fetch(), x = op >> 6, y = (op >> 3) & 7, z = op & 7, pp = y >> 1, q = y & 1;
      this.cyc += 8;
      if (x === 1) {
        switch (z) {
          case 0: { const v = this.bus.in(this.r[1]); if (y !== 6) this.r[y] = v; this.f = (this.f & FC) | SZP[v]; this.cyc += 4; return; }
          case 1: this.bus.out(this.r[1], y === 6 ? 0 : this.r[y]); this.cyc += 4; return;
          case 2: this.p = 0; if (q === 0) this.sbc16(this.getrp(pp)); else this.adc16(this.getrp(pp)); this.cyc += 7; return;
          case 3: { const a = this.fetchw(); if (q === 0) this.ww(a, this.getrp(pp)); else this.setrp(pp, this.rw(a)); this.cyc += 12; return; }
          case 4: { const v = this.a; this.a = 0; this.sub8(v, 0); return; }
          case 5: this.pc = this.pop(); this.iff1 = this.iff2; this.cyc += 6; return;
          case 6: this.im = [0, 0, 1, 2][y & 3]; return;
          case 7:
            switch (y) {
              case 0: this.i = this.a; this.cyc++; return;
              case 1: this.rr = this.a; this.cyc++; return;
              case 2: this.a = this.i; this.f = (this.f & FC) | SZ[this.a] | (this.iff2 ? FP : 0); this.cyc++; return;
              case 3: this.a = (this.rr & 0x7F); this.f = (this.f & FC) | SZ[this.a] | (this.iff2 ? FP : 0); this.cyc++; return;
              case 4: { const ad = this.hlr, m = this.rb(ad); this.wb(ad, (this.a << 4) | (m >> 4)); this.a = (this.a & 0xF0) | (m & 15); this.f = (this.f & FC) | SZP[this.a]; this.cyc += 10; return; }
              case 5: { const ad = this.hlr, m = this.rb(ad); this.wb(ad, (m << 4) | (this.a & 15)); this.a = (this.a & 0xF0) | (m >> 4); this.f = (this.f & FC) | SZP[this.a]; this.cyc += 10; return; }
            }
            return;
        }
      }
      if (x === 2 && z <= 3 && y >= 4) {
        const dir = (y & 1) ? -1 : 1, rep = y >= 6;
        if (z === 0) { // LDI/LDD/LDIR/LDDR
          this.wb(this.de, this.rb(this.hlr));
          this.hlr = this.hlr + dir; this.de = this.de + dir; this.bc = this.bc - 1;
          this.f = (this.f & (FS | FZ | FC)) | (this.bc ? FP : 0);
          this.cyc += 8;
          if (rep && this.bc) { this.pc = (this.pc - 2) & 0xFFFF; this.cyc += 5; }
        } else if (z === 1) { // CPI/CPD/CPIR/CPDR
          const v = this.rb(this.hlr), r = (this.a - v) & 255;
          this.hlr = this.hlr + dir; this.bc = this.bc - 1;
          this.f = (this.f & FC) | FN | SZ[r] & ~(FY | FX) | ((this.a ^ v ^ r) & FH) | (this.bc ? FP : 0);
          this.cyc += 8;
          if (rep && this.bc && r !== 0) { this.pc = (this.pc - 2) & 0xFFFF; this.cyc += 5; }
        } else if (z === 2) { // INI...
          this.wb(this.hlr, this.bus.in(this.r[1])); this.hlr = this.hlr + dir; this.r[0] = (this.r[0] - 1) & 255;
          this.f = FN | (this.r[0] ? 0 : FZ); this.cyc += 8;
          if (rep && this.r[0]) { this.pc = (this.pc - 2) & 0xFFFF; this.cyc += 5; }
        } else { // OUTI...
          this.r[0] = (this.r[0] - 1) & 255; this.bus.out(this.r[1], this.rb(this.hlr)); this.hlr = this.hlr + dir;
          this.f = FN | (this.r[0] ? 0 : FZ); this.cyc += 8;
          if (rep && this.r[0]) { this.pc = (this.pc - 2) & 0xFFFF; this.cyc += 5; }
        }
      }
    }
  }
  root.Z80 = Z80;
  if (typeof module !== 'undefined') module.exports = Z80;
})(typeof window !== 'undefined' ? window : globalThis);
