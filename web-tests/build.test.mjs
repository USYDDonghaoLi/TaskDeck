import assert from 'node:assert/strict';
import { execFileSync } from 'node:child_process';
import { mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import test from 'node:test';

test('a clean build and a rebuild package only the standalone app at its public path', t => {
  const output = mkdtempSync(join(tmpdir(), 'taskdeck-web-'));
  t.after(() => rmSync(output, { recursive: true, force: true }));
  const build = () => execFileSync(process.execPath, [join(import.meta.dirname, '../scripts/build_web.mjs')], {
    env: { ...process.env, TASKDECK_OUTPUT_DIR: output },
  });
  const archive = join(output, 'TaskDeck-Web.zip');
  const page = join(output, 'web/index.html');
  build();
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
  assert.equal(execFileSync('unzip', ['-Z1', archive], { encoding: 'utf8' }).trim(), 'taskdeck/app/index.html');
  assert.equal(execFileSync('unzip', ['-p', archive], { encoding: 'utf8' }), html);
});

test('local staging preserves the homepage, product page and unrelated files', t => {
  const root = mkdtempSync(join(tmpdir(), 'taskdeck-trial-'));
  t.after(() => rmSync(root, { recursive: true, force: true }));
  const site = join(root, 'home');
  const entry = join(site, 'taskdeck/app/index.html');
  const stage = () => execFileSync(process.execPath, [
    join(import.meta.dirname, '../scripts/build_web.mjs'), '--site-root', site
  ], { env: { ...process.env, TASKDECK_OUTPUT_DIR: root }, stdio: 'pipe' });
  mkdirSync(join(site,'taskdeck'), { recursive: true });
  writeFileSync(join(site,'index.html'), 'Home');
  writeFileSync(join(site,'taskdeck/index.html'), 'Product');
  stage();
  stage();
  assert.equal(readFileSync(entry, 'utf8'), readFileSync(join(root,'web/index.html'), 'utf8'));
  writeFileSync(entry, 'Unrelated');
  assert.throws(stage, /Refusing to replace/);
  assert.equal(readFileSync(entry, 'utf8'), 'Unrelated');
  assert.equal(readFileSync(join(site,'index.html'), 'utf8'), 'Home');
  assert.equal(readFileSync(join(site,'taskdeck/index.html'), 'utf8'), 'Product');
});
