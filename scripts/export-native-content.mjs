import { readFile, mkdir, writeFile } from 'node:fs/promises';
import { pathToFileURL } from 'node:url';
import { NUMBER_VALUES, numberName } from '../content/courses/number-data.js';
import { PINYIN_ITEMS, PINYIN_LESSONS, PINYIN_SOURCES, PINYIN_TONES } from '../content/courses/pinyin-data.js';
import { ALPHABET, ALPHABET_GROUPS } from '../content/courses/alphabet-data.js';
import { NUMBER_MEMORY_SCENES } from '../content/courses/number-memory.js';
import { ALPHABET_MEMORY_SCENES } from '../content/courses/alphabet-memory.js';
import { getPinyinMemory, getToneMemory } from '../content/courses/pinyin-memory.js';
import { TRACING_GROUPS, getTracingTemplate } from '../content/drawing-tracing.js';
import { NUMBER_COUNTING_ITEMS, EMPTY_BASKET_SVG } from '../content/courses/number-illustrations.js';
import { trainEngine, rabbit, bear, cookie } from '../content/games/number-game-art.js';
import { buildActivities } from './native-activities.mjs';

export { buildActivities } from './native-activities.mjs';

const safeSymbol = symbol => [...symbol].map(character => character.codePointAt(0).toString(16)).join('_');
const memorySources = () => [
  ...NUMBER_MEMORY_SCENES.map(scene => ({ subject: 'numbers', ...scene })),
  ...Object.keys(PINYIN_ITEMS).map(symbol => ({ subject: 'pinyin', ...getPinyinMemory(symbol) })),
  ...PINYIN_TONES.map(tone => ({ subject: 'pinyin', ...getToneMemory(tone.number) })),
  ...ALPHABET_MEMORY_SCENES.map(scene => ({ subject: 'alphabet', ...scene })),
];
const frameNames = scene => [0, 1, 2].map(stage => `memory_${scene.subject}_${safeSymbol(scene.symbol)}_${stage}`);
const tracingTemplates = () => TRACING_GROUPS.flatMap(group => group.characters.map(character => ({ id: `${group.id}:${character}`, group: group.id, label: character, asset: `guide_${group.id}_${safeSymbol(character)}` })));

// Native clients read a versioned, offline snapshot.
export function buildCurriculum() {
  return structuredClone({
    schemaVersion: 1,
    brand: '萌呀启蒙',
    numbers: NUMBER_VALUES.map(value => {
      const { fruit, unit } = NUMBER_COUNTING_ITEMS[Math.max(0, value - 1)];
      const motifAsset = value === 0 ? 'empty_basket' : `number_motif_${value - 1}`;
      return { value, name: numberName(value), motifAsset, fruit, unit };
    }),
    pinyin: {
      edition: '2024 新版人教版一年级上册',
      sources: PINYIN_SOURCES,
      lessons: PINYIN_LESSONS,
      items: Object.values(PINYIN_ITEMS),
      tones: PINYIN_TONES,
    },
    alphabet: { letters: ALPHABET, groups: ALPHABET_GROUPS },
    memoryScenes: memorySources().map(scene => ({ subject: scene.subject, symbol: scene.symbol, title: scene.title, description: scene.description, frames: frameNames(scene) })),
    tracingTemplates: tracingTemplates(),
  });
}

function memoryFrame(scene, stage) {
  const svg = scene.frames ? scene.frames[stage] : scene.art;
  const styles = `<style>.memory-art-object{opacity:${[1, .85, .65][stage]}}.memory-art-shape{opacity:${[.12, .6, 1][stage]}}.memory-art-accent{opacity:${[.6, 1, .8][stage]}}</style>`;
  return svg.replace(/(<svg\b[^>]*>)/, `$1${styles}`);
}

function tracingSVG(template) {
  const width = 1000, height = 700;
  const scale = Math.min(width * .8 / template.width, height * .63 / 120);
  const left = (width - template.width * scale) / 2;
  const top = (height - 120 * scale) / 2 - 20 * scale;
  const glyphs = template.glyphs.map(glyph => `<g transform="translate(${glyph.x} 0)">${glyph.paths.map(path => `<path d="${path}" fill="none" stroke="#e9eee4" stroke-width="6"/><path d="${path}" fill="none" stroke="#b6c5a8" stroke-width=".75" stroke-dasharray="1.6 2.2"/>`).join('')}</g>`).join('');
  return `<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 ${width} ${height}"><g transform="translate(${left} ${top}) scale(${scale})" stroke-linecap="round" stroke-linejoin="round">${glyphs}</g></svg>`;
}

export async function buildIllustrations() {
  const { Resvg } = await import('@resvg/resvg-js');
  const assets = new Map();
  const add = (name, svg, width) => {
    const source = svg.includes('xmlns=') ? svg : svg.replace('<svg', '<svg xmlns="http://www.w3.org/2000/svg"');
    assets.set(name, Buffer.from(new Resvg(source, { fitTo: { mode: 'width', value: width }, font: { loadSystemFonts: false } }).render().asPng()));
  };
  add('number_garden', await readFile(new URL('../content/number-garden.svg', import.meta.url), 'utf8'), 1200);
  NUMBER_COUNTING_ITEMS.forEach(({ motif }, index) => add(`number_motif_${index}`, `<svg viewBox="0 0 34 36">${motif}</svg>`, 204));
  add('empty_basket', EMPTY_BASKET_SVG, 336);
  add('train_engine', trainEngine, 400);
  add('rabbit', rabbit, 400);
  add('bear', bear, 400);
  add('cookie', cookie, 400);
  for (const scene of memorySources()) frameNames(scene).forEach((name, stage) => add(name, memoryFrame(scene, stage), 960));
  for (const template of tracingTemplates()) add(template.asset, tracingSVG(getTracingTemplate(template.group, template.label)), 1000);
  return assets;
}

if (process.argv[1] && pathToFileURL(process.argv[1]).href === import.meta.url) {
  const directory = new URL('../native/shared/', import.meta.url);
  const files = new Map([
    ['curriculum.json', Buffer.from(`${JSON.stringify(buildCurriculum(), null, 2)}\n`)],
    ['activities.json', Buffer.from(`${JSON.stringify(buildActivities(), null, 2)}\n`)],
    ...[...await buildIllustrations()].map(([name, png]) => [`illustrations/${name}.png`, png]),
  ]);
  if (process.argv.includes('--check')) {
    const stale = [];
    for (const [name, content] of files) {
      const existing = await readFile(new URL(name, directory)).catch(() => Buffer.alloc(0));
      if (!existing.equals(content)) stale.push(name);
    }
    if (stale.length) {
      console.error(`原生资源已过期（${stale.length} 个），请运行 npm run native:content。`);
      process.exitCode = 1;
    } else {
      console.log(`原生课程、60 款游戏和 ${files.size - 2} 张插画与源文件一致。`);
    }
  } else {
    await mkdir(new URL('illustrations/', directory), { recursive: true });
    for (const [name, content] of files) await writeFile(new URL(name, directory), content);
    console.log(`已生成离线课程、60 款游戏和 ${files.size - 2} 张 PNG 插画。`);
  }
}
