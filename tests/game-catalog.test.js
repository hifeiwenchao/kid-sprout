import test from 'node:test';
import assert from 'node:assert/strict';
import { GAME_CATALOG } from '../content/game-catalog.js';
import { NUMBER_EXTRA_GAMES, buildNumberExtraRounds } from '../content/games/number-extras.js';
import { PINYIN_EXTRA_GAMES, buildPinyinExtraRounds } from '../content/courses/pinyin-extras.js';
import { ALPHABET_EXTRA_GAMES, buildAlphabetExtraRounds } from '../content/courses/alphabet-extras.js';

test('60 unique games cover exactly 20 per subject and every new entry has playable rounds', () => {
  assert.equal(GAME_CATALOG.length, 60);
  assert.equal(new Set(GAME_CATALOG.map(game => `${game.subject}:${game.type}`)).size, 60);
  for (const subject of ['numbers', 'pinyin', 'alphabet']) assert.equal(GAME_CATALOG.filter(game => game.subject === subject).length, 20);
  for (const [games, build] of [[NUMBER_EXTRA_GAMES, buildNumberExtraRounds], [PINYIN_EXTRA_GAMES, buildPinyinExtraRounds], [ALPHABET_EXTRA_GAMES, buildAlphabetExtraRounds]]) {
    for (const game of games) {
      assert.ok(GAME_CATALOG.includes(game));
      assert.equal(build(game.type).length, 5);
      assert.ok(['recognize', 'listen', 'think', 'build'].includes(game.category));
    }
  }
});
