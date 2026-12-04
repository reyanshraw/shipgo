#!/usr/bin/env node
// Thin launcher: runs the bundled shipgo.sh with bash (Git for Windows' bash on Windows).
const { spawnSync } = require('child_process');
const fs = require('fs');
const path = require('path');

const script = path.join(__dirname, '..', 'shipgo.sh');
function findBash() {
  if (process.platform !== 'win32') return 'bash';
  const pf = [process.env.ProgramFiles, process.env['ProgramFiles(x86)'], process.env.LOCALAPPDATA && path.join(process.env.LOCALAPPDATA, 'Programs')];
  for (const base of pf) {
    if (!base) continue;
    const p = path.join(base, 'Git', 'bin', 'bash.exe');
    if (fs.existsSync(p)) return p;
  }
  return 'bash';
}
const r = spawnSync(findBash(), [script, ...process.argv.slice(2)], { stdio: 'inherit' });
if (r.error) {
  console.error('shipgo needs bash (on Windows install Git for Windows): ' + r.error.message);
  process.exit(1);
}
process.exit(r.status === null ? 1 : r.status);
