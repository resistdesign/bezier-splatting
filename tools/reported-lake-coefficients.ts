import assert from 'node:assert/strict';
import {readFileSync} from 'node:fs';
import {runSource, verifyPrototypes} from '../experiments/goldens/source.ts';
import type {Scene} from '../experiments/goldens/types.ts';
import manifest from '../experiments/goldens/scenes.json' with {type: 'json'};
import fixture from '../tests/performance/reported-lake.json' with {type: 'json'};

const [path] = process.argv.slice(2);
assert(path, 'Usage: node tools/reported-lake-coefficients.ts NATIVE_COEFFICIENTS_F64');
verifyPrototypes();
const scene = {...fixture, exportVersion:'v9'} as Scene;
const {exported} = runSource(scene, manifest.renderControls, [2720, 1796], 'v9');
const patches: {heights: number[]}[] = JSON.parse(exported).patches;
const source = patches.flatMap(patch => patch.heights);
const native = readFileSync(path);
assert.equal(native.length, source.length * 8);
let maxAbsoluteDifference = 0;
let float32Mismatches = 0;
for (const [index, coefficient] of source.entries()) {
  const value = native.readDoubleLE(index * 8);
  maxAbsoluteDifference = Math.max(maxAbsoluteDifference, Math.abs(value - coefficient));
  if (Math.fround(value) !== coefficient) float32Mismatches++;
}
console.log(JSON.stringify({patches: patches.length, coefficients: source.length, maxAbsoluteDifference, float32Mismatches}));
assert.equal(float32Mismatches, 0, 'Native and frozen v9 render operands differ');
