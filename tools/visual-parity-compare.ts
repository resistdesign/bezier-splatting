import assert from 'node:assert/strict';
import {spawnSync} from 'node:child_process';
import {join} from 'node:path';

const [browser, native] = process.argv.slice(2);
assert(browser && native, 'Usage: visual:compare BROWSER_CAPTURES NATIVE_COMPATIBILITY_CAPTURES');
const limits = {
  lit: 14, 'lit-next': 14, bed: 16, close: 32, 'close-next': 32,
  geometry: 24, flat: 35, 'no-optics': 32,
};
const results: Record<string, {mae: number; limit: number}> = {};
for (const scene of ['original-basin', 'seeded-lake']) {
  for (const [view, limit] of Object.entries(limits)) {
    const name = scene + '-' + view + '.png';
    const result = spawnSync('magick', ['compare', '-metric', 'MAE',
      join(browser, name), join(native, name), 'null:'], {encoding: 'utf8'});
    assert.ifError(result.error);
    assert(result.status === 0 || result.status === 1, result.stderr);
    const match = result.stderr.trim().match(/^\S+\s+\(([\d.e+-]+)\)$/);
    assert(match, result.stderr);
    results[name] = {mae: Number(match[1]) * 255, limit};
  }
}
console.log(JSON.stringify(results, null, 2));
for (const [name, {mae, limit}] of Object.entries(results)) {
  assert(mae <= limit, name + ' exceeds its cross-backend RGB limit');
}
