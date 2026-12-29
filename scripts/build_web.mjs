import { execFileSync } from 'node:child_process';
import { existsSync, lstatSync, mkdirSync, mkdtempSync, readFileSync, realpathSync, renameSync, rmSync, writeFileSync } from 'node:fs';
import { dirname, join, resolve } from 'node:path';
import { parseArgs } from 'node:util';

const { values } = parseArgs({ options: { 'site-root': { type: 'string' } } });

const root = join(import.meta.dirname, '..');
const read = path => readFileSync(join(root, path), 'utf8');
const project = read('TaskDeck.xcodeproj/project.pbxproj');
const packaging = read('scripts/package_app.sh');

function nativeSetting(key, fallback) {
  const settings = [...project.matchAll(new RegExp(`\\b${key}\\s*=\\s*([^;]+);`, 'g'))];
  if (!fallback || !settings.length || settings.some(match => match[1].trim() !== fallback)) {
    throw new Error(`Check ${key} in the Xcode project and scripts/package_app.sh.`);
  }
  return fallback;
}

const version = nativeSetting('MARKETING_VERSION', packaging.match(/TASKDECK_VERSION:-(\d+\.\d+\.\d+)\}/)?.[1]);
const build = nativeSetting('CURRENT_PROJECT_VERSION', packaging.match(/TASKDECK_BUILD_NUMBER:-([1-9]\d*)\}/)?.[1]);
const example = read('scripts/release.env.example');
if (!example.includes(`TASKDECK_VERSION="${version}"`) || !example.includes(`TASKDECK_BUILD_NUMBER="${build}"`)) {
  throw new Error('Keep the release example in sync with the native and web builds.');
}

// Support just the web app's single named import. Keep private model helpers scoped
// to their own module, even when an app helper has the same name.
const app = read('web/app.mjs');
const model = read('web/model.mjs');
const dependency = app.match(/^\s*import\s*\{([^}]+)\}\s*from\s*['"]\.\/model\.mjs['"]\s*;/);
if (!dependency) throw new Error('Expected a named import from ./model.mjs in web/app.mjs.');
const imports = dependency[1].split(',').map(name => name.trim()).filter(Boolean);
const exports = new Set([...model.matchAll(/^export (?:async )?(?:function|const) (\w+)/gm)].map(match => match[1]));
for (const name of imports) {
  if (!exports.has(name)) throw new Error(`Missing model export: ${name}`);
}
const names = imports.join(', ');
const script = `const { ${names} } = (() => {
${model.replace(/^export /gm, '')}
return { ${names} };
})();
${app.slice(dependency[0].length)}`;
const css = read('web/styles.css');
if (/^\s*import\b/m.test(script) || /<\/script/i.test(script) || /<\/style/i.test(css)) {
  throw new Error('Unexpected module dependency or closing tag in inline content.');
}
execFileSync(process.execPath, ['--input-type=module', '--check'], { input: script });

let html = read('web/index.html');
for (const [token, value] of [['{{VERSION}}', version], ['{{BUILD}}', build]]) {
  if (!html.includes(token)) throw new Error(`Missing template token: ${token}`);
  html = html.replaceAll(token, value);
}
for (const [tag, content] of [
  ['<link rel="stylesheet" href="./styles.css">', `<style>\n${css}\n</style>`],
  ['<script type="module" src="./app.mjs"></script>', `<script type="module">\n${script}\n</script>`],
]) {
  if (html.split(tag).length !== 2) throw new Error(`Expected exactly one tag: ${tag}`);
  html = html.replace(tag, () => content);
}

// Build a fresh archive with just the public file, regardless of older output contents.
const output = process.env.TASKDECK_OUTPUT_DIR || join(root, 'outputs');
const entry = 'taskdeck/app/index.html';
const archive = 'TaskDeck-Web.zip';
mkdirSync(join(output, 'web'), { recursive: true });
const stage = mkdtempSync(join(output, '.web-build-'));
try {
  mkdirSync(join(stage, dirname(entry)), { recursive: true });
  writeFileSync(join(stage, entry), html);
  execFileSync('zip', ['-Xq', archive, entry], { cwd: stage });
  renameSync(join(stage, entry), join(output, 'web/index.html'));
  renameSync(join(stage, archive), join(output, archive));
} finally {
  rmSync(stage, { recursive: true, force: true });
}
console.log(`Built TaskDeck Web ${version} (${build}): web/index.html and ${archive}`);

// Only an explicit local handoff may change an existing site's public tree.
if (values['site-root']) {
  const site = realpathSync(resolve(values['site-root']));
  const folder = join(site, dirname(entry));
  const target = join(site, entry);
  const marker = '<meta name="application-name" content="TaskDeck">';
  if (!existsSync(join(site,'index.html')) || !existsSync(join(site,'taskdeck/index.html'))
      || realpathSync(join(site,'taskdeck')) !== join(site,'taskdeck')) {
    throw new Error('Choose the public site folder containing the TaskDeck product page.');
  }
  if (!existsSync(folder)) mkdirSync(folder);
  if (realpathSync(folder) !== folder || !html.includes(marker)
      || (existsSync(target) && (!lstatSync(target).isFile() || !readFileSync(target,'utf8').includes(marker)))) {
    throw new Error('Refusing to replace an unrelated file or follow a symbolic link.');
  }
  const handoff = mkdtempSync(join(folder,'.handoff-'));
  try {
    writeFileSync(join(handoff,'index.html'),html);
    renameSync(join(handoff,'index.html'),target);
  } finally {
    rmSync(handoff,{recursive:true,force:true});
  }
  console.log('Staged taskdeck/app/index.html in the local site.');
}
