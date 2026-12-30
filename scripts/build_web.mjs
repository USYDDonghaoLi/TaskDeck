import { execFileSync } from 'node:child_process';
import { mkdirSync, mkdtempSync, readFileSync, renameSync, rmSync, writeFileSync } from 'node:fs';
import { join } from 'node:path';

if (process.argv.length > 2) throw new Error('The web builder accepts no arguments.');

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

// Inline each named dependency in its own scope, with the same exports as the source modules.
let app = read('web/app.mjs');
const modules = ['model', 'i18n'].map(name => {
  const source = read(`web/${name}.mjs`);
  const dependency = app.match(/^\s*import\s*\{([^}]+)\}\s*from\s*['"]\.\/(\w+)\.mjs['"]\s*;/);
  if (!dependency || dependency[2] !== name) throw new Error(`Expected a named import from ./${name}.mjs in web/app.mjs.`);
  app = app.slice(dependency[0].length);
  const imports = dependency[1].split(',').map(item => item.trim()).filter(Boolean);
  const exports = new Set([...source.matchAll(/^export (?:async )?(?:function|const) (\w+)/gm)].map(match => match[1]));
  for (const item of imports) {
    if (!exports.has(item)) throw new Error(`Missing ${name} export: ${item}`);
  }
  const names = imports.join(', ');
  return `const { ${names} } = (() => {
${source.replace(/^export /gm, '')}
return { ${names} };
})();`;
});
const script = [...modules, app].join('\n');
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
const entry = 'index.html';
const archive = 'TaskDeck-Web.zip';
mkdirSync(join(output, 'web'), { recursive: true });
const stage = mkdtempSync(join(output, '.web-build-'));
try {
  writeFileSync(join(stage, entry), html);
  execFileSync('zip', ['-Xq', archive, entry], { cwd: stage });
  renameSync(join(stage, entry), join(output, 'web/index.html'));
  renameSync(join(stage, archive), join(output, archive));
} finally {
  rmSync(stage, { recursive: true, force: true });
}
console.log(`Built TaskDeck Web ${version} (${build}): web/index.html and ${archive}`);
