import test from 'node:test';
import assert from 'node:assert/strict';
import { NUMBER_VALUES, numberName } from '../content/courses/number-data.js';

test('number lessons include zero and retain the familiar one to ten names', () => {
  assert.deepEqual(NUMBER_VALUES, [0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10]);
  assert.equal(numberName(0), '零');
  assert.equal(numberName(1), '一');
  assert.equal(numberName(10), '十');
});
