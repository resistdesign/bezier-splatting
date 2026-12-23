import assert from 'node:assert/strict';
import {readFileSync} from 'node:fs';

type Draw = [number, number];
type Replay = Record<string, Record<string, Draw[]>>;
const [browserPath, nativePath] = process.argv.slice(2);
assert(browserPath && nativePath, 'Usage: node tools/compare-v9-plans.ts BROWSER_JSON NATIVE_JSON');
const browser = JSON.parse(readFileSync(browserPath, 'utf8')) as {settings: {name: string}, replay: Replay};
const native = JSON.parse(readFileSync(nativePath, 'utf8')) as {workloads: Record<string, {replay: Replay}>};
const nativeReplay = native.workloads[browser.settings.name]?.replay;
assert(nativeReplay, 'Missing native workload replay');
const results = [];
for (const [phase, passes] of Object.entries(browser.replay)) {
  for (const [pass, expected] of Object.entries(passes)) {
    const actual = nativeReplay[phase]?.[pass];
    assert(actual, `Missing native ${phase} ${pass} replay`);
    const original = new Map(expected);
    const translated = new Map(actual);
    const missing = [...original.keys()].filter(id => !translated.has(id));
    const extra = [...translated.keys()].filter(id => !original.has(id));
    const density = expected.flatMap(([id, n]) => {
      const selected = translated.get(id);
      return selected === undefined || selected === n ? [] : [[id, n, selected]];
    });
    const commonOriginal = expected.filter(([id]) => translated.has(id));
    const commonNative = actual.filter(([id]) => original.has(id));
    const orderChanges = commonOriginal.filter(([id], index) => commonNative[index]?.[0] !== id).length;
    results.push({phase, pass, browserCharts: expected.length, nativeCharts: actual.length,
      missing, extra, density, orderChanges});
  }
}
assert(results.length, 'Missing browser replay');
console.log(JSON.stringify(results, null, 2));
