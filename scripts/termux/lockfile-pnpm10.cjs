// Convert the pnpm-12-written lockfile to the pnpm-10 dialect, in place.
//
// Why: pnpm 12 (the repo's pinned package manager) writes patchedDependencies
// as "name@version: hash" strings and stamps a pnpmfileChecksum from the
// author's environment. pnpm 10 — the only pnpm that runs on 32-bit Android —
// expects {hash, path} objects and no pnpmfileChecksum when no pnpmfile exists,
// so its --frozen-lockfile check dies with ERR_PNPM_LOCKFILE_CONFIG_MISMATCH.
// A full --no-frozen-lockfile re-resolution instead overflows the 32-bit Node
// heap (~704 MB old-space cap) while resolving 2600+ packages.
//
// Converting just these two sections lets `pnpm install --frozen-lockfile`
// pass in under a second with no resolution at all. Verified to satisfy BOTH
// pnpm 10.34.10 and pnpm 12.18.0 frozen checks. install.sh restores the
// pristine lockfile afterwards so the checkout stays clean.
//
// Usage: node scripts/termux/lockfile-pnpm10.cjs [path/to/pnpm-lock.yaml]
'use strict';
const fs = require('fs');
const path = require('path');

const lockPath = path.resolve(process.cwd(), process.argv[2] || 'pnpm-lock.yaml');
const patchesDir = path.join(path.dirname(lockPath), 'patches');
if (!fs.existsSync(patchesDir)) {
  console.error('lockfile-pnpm10: patches/ directory not found next to ' + lockPath);
  process.exit(1);
}

const lines = fs.readFileSync(lockPath, 'utf8').split('\n');
let inSection = false;
let converted = 0;
const out = [];
for (const line of lines) {
  // pnpm 12-only artifact: hash of a pnpmfile that does not exist in this
  // repo. pnpm 10 computes "no checksum" and rejects the mismatch.
  if (/^pnpmfileChecksum:/.test(line)) continue;
  if (/^patchedDependencies:\s*$/.test(line)) {
    inSection = true;
    out.push(line);
    continue;
  }
  if (inSection && (/^\S/.test(line) || line === '---')) inSection = false;
  if (inSection) {
    // 'name@version': <64-hex>   ->  'name@version':\n  hash: …\n  path: …
    // Key must contain no spaces so already-converted "    hash: …" lines are
    // left untouched on re-runs (idempotent).
    const m = line.match(/^  ('?)([^'\s]+?)('?): ([0-9a-f]{64})\s*$/);
    if (m) {
      const key = m[2];
      const li = key.lastIndexOf('@');
      const name = key.slice(0, li);
      const ver = key.slice(li + 1);
      const patchRel = 'patches/' + name.replace(/\//g, '__') + '@' + ver + '.patch';
      if (!fs.existsSync(path.join(path.dirname(lockPath), patchRel))) {
        console.error('lockfile-pnpm10: missing patch file for ' + key + ': ' + patchRel);
        process.exit(1);
      }
      out.push('  ' + m[1] + key + m[3] + ':');
      out.push('    hash: ' + m[4]);
      out.push('    path: ' + patchRel);
      converted++;
      continue;
    }
  }
  out.push(line);
}
fs.writeFileSync(lockPath, out.join('\n'));
console.log('lockfile-pnpm10: converted ' + converted + ' patchedDependencies entries in ' + path.basename(lockPath));
