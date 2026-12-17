// Headless test harness: runs flak.cmd in the emulator with scripted keys and prints the screen.
// node test/run.js "script"   script: comma separated steps: wait:N (frames), down:KEY, up:KEY, show
const fs = require('fs');
const path = require('path');
global.Z80 = require('./z80.js');
const TRS80 = require('./trs80.js');

const dir = path.join(__dirname, '..');
const sym = {};
for (const line of fs.readFileSync(path.join(dir, 'flak.sym'), 'utf8').trim().split('\n')) {
  const [k, v] = line.split(' ');
  sym[k] = parseInt(v, 16);
}
const m = new TRS80();
m.loadCmd(new Uint8Array(fs.readFileSync(path.join(dir, 'flak.cmd'))));

// count frames: each time PC reaches 'main'
let frames = 0, lastMainCyc = 0;
const frameCycles = [];
function runFrames(n) {
  const target = frames + n;
  let guard = 0;
  while (frames < target) {
    const pc = m.cpu.pc;
    m.cpu.step();
    if (m.cpu.pc === sym.main && pc !== sym.main) {
      frames++; guard = 0;
      frameCycles.push(m.cpu.cycles - lastMainCyc);
      lastMainCyc = m.cpu.cycles;
    }
    if (++guard > 2e6) { console.log('[left game loop at frame ' + frames + ' pc=' + m.cpu.pc.toString(16) + ' sp=' + m.cpu.sp.toString(16) + ']'); return; }
  }
}
function runCycles(n) { m.run(n); }

function show() {
  const s = m.screen();
  const out = [];
  for (let row = 0; row < 16; row++) {
    const lines = ['', '', ''];
    for (let col = 0; col < 64; col++) {
      const c = s[row * 64 + col];
      if (c >= 128) {
        const g = c & 63;
        for (let r = 0; r < 3; r++) lines[r] += ((g >> (r * 2)) & 1 ? '#' : '.') + ((g >> (r * 2 + 1)) & 1 ? '#' : '.');
      } else {
        let ch = c & 0x7F;
        if (ch < 32) ch += 64;
        if (ch >= 96) ch -= 32;
        lines[0] += String.fromCharCode(ch) + ' ';
        lines[1] += '  ';
        lines[2] += '  ';
      }
    }
    out.push(...(row === 0 ? [lines[0]] : lines));
  }
  console.log(out.join('\n'));
}
function mem(name) { return m.mem[sym[name]]; }

const script = (process.argv[2] || 'wait:1,show').split(',');
for (const step of script) {
  const [cmd, arg] = step.split(':');
  if (cmd === 'cyc') runCycles(+arg);
  else if (cmd === 'wait') runFrames(+arg);
  else if (cmd === 'down') m.key(arg, true);
  else if (cmd === 'up') m.key(arg, false);
  else if (cmd === 'show') show();
  else if (cmd === 'aim') {   // put the sight on plane N
    const b = sym.planes + (+arg) * 16;
    m.mem[sym.aimx] = m.mem[b + 2] - 64; m.mem[sym.aimy] = m.mem[b + 4] - 64;
  } else if (cmd === 'aimb') { m.mem[sym.aimx] = m.mem[sym.bomber + 2] - 64; m.mem[sym.aimy] = m.mem[sym.bomber + 4] - 64;
  } else if (cmd === 'aimbomb') { m.mem[sym.aimx] = m.mem[sym.bombx]; m.mem[sym.aimy] = m.mem[sym.bomby + 1];
  } else if (cmd === 'set') { const [k, v] = arg.split('='); m.mem[sym[k]] = +v; }
  else if (cmd === 'stats') {
    const fc = frameCycles.slice(-50);
    const avg = fc.reduce((a, b) => a + b, 0) / fc.length;
    console.log(`frames=${frames} avg cycles/frame=${avg.toFixed(0)} (${(1774080 / avg).toFixed(1)} fps) min=${Math.min(...fc)} max=${Math.max(...fc)}`);
  } else if (cmd === 'vars') {
    console.log('bomber st=' + m.mem[sym.bomber] + ' x=' + (m.mem[sym.bomber+2]-64) + ' y=' + (m.mem[sym.bomber+4]-64) + ' bontim=' + (m.mem[sym.bontim] + 256*m.mem[sym.bontim+1]));
    console.log('guns=' + m.mem[sym.guns] + ' bdrop=' + m.mem[sym.bdrop] + ' bombst=' + m.mem[sym.bombst] + ' bombx=' + m.mem[sym.bombx] + ' bomby=' + m.mem[sym.bomby+1] + ' target=' + m.mem[sym.btarget]);
    console.log(['aimx', 'aimy', 'zoom', 'lives', 'level', 'kills', 'spawnt', 'gover'].map(k => `${k}=${mem(k)}`).join(' '),
      'score=' + String.fromCharCode(...m.mem.subarray(sym.score, sym.score + 6)));
    for (let i = 0; i < 4; i++) {
      const b = sym.planes + i * 16, p = m.mem;
      if (p[b]) console.log(`  plane${i} st=${p[b]} x=${p[b + 2] - 64} y=${p[b + 4] - 64} z=${p[b + 10]} stg=${p[b + 11]}`);
    }
  }
}
module.exports = {};
