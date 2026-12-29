import assert from 'node:assert/strict';
import { execFileSync } from 'node:child_process';
import { mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import test from 'node:test';

test('a clean build and a rebuild package only the standalone app at the subdomain root', t => {
  const output = mkdtempSync(join(tmpdir(), 'taskdeck-web-'));
  t.after(() => rmSync(output, { recursive: true, force: true }));
  const build = () => execFileSync(process.execPath, [join(import.meta.dirname, '../scripts/build_web.mjs')], {
    env: { ...process.env, TASKDECK_OUTPUT_DIR: output },
  });
  const archive = join(output, 'TaskDeck-Web.zip');
  const page = join(output, 'web/index.html');
  const verifyArchive = () => {
    assert.equal(execFileSync('unzip', ['-Z1', archive], { encoding: 'utf8' }), 'index.html\n');
    assert.deepEqual(execFileSync('unzip', ['-p', archive, 'index.html']), readFileSync(page));
  };
  build();
  verifyArchive();
  const html = readFileSync(page, 'utf8');
  assert.doesNotMatch(html, /\{\{(?:VERSION|BUILD)\}\}/);
  assert.doesNotMatch(html, /<script\b[^>]*\bsrc=|<link\b[^>]*\brel=["']stylesheet["']/i);
  assert.match(html, /<style>\s*\S/);
  assert.match(html, /<script type="module">\s*\S/);

  // A previous zip can contain stale entries. Updating it in place would leak them.
  writeFileSync(join(output, 'web/stale.txt'), 'Do not package.');
  execFileSync('zip', ['-q', archive, 'web/stale.txt'], { cwd: output });
  build();
  assert.equal(readFileSync(page, 'utf8'), html);
  verifyArchive();
});

test('a stale deployment command cannot write to a shared site', t => {
  const site = mkdtempSync(join(tmpdir(), 'taskdeck-portal-'));
  t.after(() => rmSync(site, { recursive: true, force: true }));
  const page = join(site, 'index.html');
  writeFileSync(page, 'Home');
  assert.throws(() => execFileSync(process.execPath, [
    join(import.meta.dirname, '../scripts/build_web.mjs'), '--site-root', site
  ], { env: { ...process.env, TASKDECK_OUTPUT_DIR: site }, stdio: 'pipe' }), /accepts no arguments/);
  assert.equal(readFileSync(page, 'utf8'), 'Home');
});
