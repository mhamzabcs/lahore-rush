// Build: bundle src/* into a single self-contained index.html
// usage: node build.mjs
import { readFileSync, writeFileSync, readdirSync } from 'node:fs';
import { join, dirname } from 'node:path';
import { fileURLToPath } from 'node:url';

const root = dirname(fileURLToPath(import.meta.url));
const src = join(root, 'src');

const template = readFileSync(join(src, 'index.template.html'), 'utf8');
const css = readFileSync(join(src, 'style.css'), 'utf8');
const three = readFileSync(join(root, 'three.min.js'), 'utf8');
const rapier = readFileSync(join(root, 'rapier.min.js'), 'utf8');
// assets/car.glb becomes the constant CAR_GLB, and so on
const models = readdirSync(join(root, 'assets')).filter(f => f.endsWith('.glb')).sort()
  .map(f => `const ${f.slice(0, -4).toUpperCase()}_GLB = '${readFileSync(join(root, 'assets', f)).toString('base64')}';`).join('\n');
// assets/engine/*.mp3 become ENGINE_MP3 = { name: base64 }
const engine = `const ENGINE_MP3 = {${readdirSync(join(root, 'assets/engine')).filter(f => f.endsWith('.mp3')).sort()
  .map(f => `${f.slice(0, -4)}:'${readFileSync(join(root, 'assets/engine', f)).toString('base64')}'`).join(',\n')}};`;
// assets/voice/*.mp3 become VOICE_MP3 = { name: base64 }
const voice = `const VOICE_MP3 = {${readdirSync(join(root, 'assets/voice')).filter(f => f.endsWith('.mp3')).sort()
  .map(f => `${f.slice(0, -4)}:'${readFileSync(join(root, 'assets/voice', f)).toString('base64')}'`).join(',\n')}};`;
// assets/sfx/*.mp3 become SFX_MP3 = { name: base64 }
const sfx = `const SFX_MP3 = {${readdirSync(join(root, 'assets/sfx')).filter(f => f.endsWith('.mp3')).sort()
  .map(f => `${f.slice(0, -4)}:'${readFileSync(join(root, 'assets/sfx', f)).toString('base64')}'`).join(',\n')}};`;
const gameFiles = readdirSync(src).filter(f => /^\d+_.*\.js$/.test(f)).sort();
const game = gameFiles.map(f => `\n/* ===== ${f} ===== */\n` + readFileSync(join(src, f), 'utf8')).join('\n');

const html = template
  .replace('/*__CSS__*/', () => css)
  .replace('/*__THREE__*/', () => three)
  .replace('/*__RAPIER__*/', () => rapier)
  .replace('/*__GAME__*/', () => `(function(){\n'use strict';\n${models}\n${engine}\n${voice}\n${sfx}\n${game}\n})();`);

writeFileSync(join(root, 'index.html'), html);
console.log('built index.html', (html.length / 1024).toFixed(0) + ' KB from', gameFiles.join(', '));
