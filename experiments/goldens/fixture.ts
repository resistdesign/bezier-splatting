import assert from 'node:assert/strict';
import {createHash} from 'node:crypto';
import {runSource} from './source.ts';
import type {FixtureExpected, Framebuffer, Payload, RenderControls, Scene, TerrainSampler} from './types.ts';

const epsilon = 1e-9;
const seamHeightTolerance = 1e-6;
const seamSlopeTolerance = 1e-5;
function close(a: number, b: number, tolerance: number, description: string): void {
  assert.ok(Math.abs(a - b) <= tolerance, `${description}: ${a} vs ${b}`);
}

function verifyTerrain(scene: Scene, payload: Payload, terrain: TerrainSampler) {
  const {size, grid} = scene.terrain;
  const {patches, patchSize, collision, origin} = payload;
  const v8 = scene.exportVersion === 'v8';
  const expectedSettings: Partial<Scene['terrain']> = {...scene.terrain};
  if (v8) delete expectedSettings.size;
  assert.deepEqual(payload.settings, expectedSettings);
  assert.equal(payload.format, 'bezier-terrain-v1');
  assert.equal(Object.hasOwn(payload, 'coordinateSystem'), !v8);
  assert.equal(Object.hasOwn(payload, 'renderer'), !v8);
  assert.equal(payload.worldSize, size);
  assert.equal(patchSize, size / grid);
  assert.deepEqual(origin, [-size / 2, -size / 2]);
  assert.equal(patches.length, grid * grid);
  assert.deepEqual(collision.origin, origin);
  assert.equal(collision.spacing, size === 384 ? 1 : 0.5);
  const count = size / collision.spacing + 1;
  assert.equal(collision.heightRows.length, count);

  let maxSeamHeight = 0, maxSeamSlope = 0;
  function seam(a: number[], b: number[], alongZ: boolean): void {
    const stride = alongZ ? 4 : 1;
    for (let row = 0; row < 4; row++) {
      const index = row * (alongZ ? 1 : 4);
      const end = index + 3 * stride;
      maxSeamHeight = Math.max(maxSeamHeight, Math.abs(a[end] - b[index]));
      const difference = (a[end] - a[end - stride]) - (b[index + stride] - b[index]);
      maxSeamSlope = Math.max(maxSeamSlope, Math.abs(3 * difference / patchSize));
    }
  }
  for (let z = 0; z < grid; z++) for (let x = 0; x < grid; x++) {
    const index = z * grid + x;
    const patch = patches[index];
    assert.deepEqual(patch.origin, [origin[0] + x * patchSize, origin[1] + z * patchSize]);
    assert.equal(patch.heights.length, 16);
    assert(patch.heights.every(Number.isFinite));
    if (x + 1 < grid) seam(patch.heights, patches[index + 1].heights, false);
    if (z + 1 < grid) seam(patch.heights, patches[index + grid].heights, true);
  }
  close(maxSeamHeight, 0, seamHeightTolerance, 'seam height');
  close(maxSeamSlope, 0, seamSlopeTolerance, 'seam slope');

  let maxCollisionError = 0;
  for (const [z, row] of collision.heightRows.entries()) {
    assert.equal(row.length, count);
    for (const [x, height] of row.entries()) {
      const surface = terrain.sampleHeight(origin[0] + x * collision.spacing, origin[1] + z * collision.spacing);
      assert(Number.isFinite(height));
      maxCollisionError = Math.max(maxCollisionError, Math.abs(height - surface));
    }
  }
  close(maxCollisionError, 0, epsilon, 'collision grid height');
  return {maxSeamHeight, maxSeamSlope, maxCollisionError};
}

export function fixture(scene: Scene, controls: RenderControls, framebuffer: Framebuffer): {exported: string; expected: FixtureExpected} {
  const {window, exported} = runSource(scene, controls, framebuffer, scene.exportVersion);
  const payload = JSON.parse(exported) as Payload;
  assert.equal(payload.waterLevel, controls.waterline);
  const terrain = window.labTerrain;
  const errors = verifyTerrain(scene, payload, terrain);
  if (scene.exportVersion === 'v8') {
    const v9 = JSON.parse(runSource(scene, controls, framebuffer, 'v9').exported) as Payload;
    // Verify the renderer uses the same surface as the unmodified v8 export.
    for (const key of ['patches', 'collision', 'origin', 'patchSize', 'waterLevel'] as const) {
      assert.deepEqual(v9[key], payload[key], 'v8/v9 ' + key);
    }
  }

  const samples = scene.probes.map(([x, z]) => ({
    x, z,
    height: terrain.sampleHeight(x, z),
    normal: Array.from(terrain.sampleNormal(x, z)),
  }));
  for (const sample of samples) close(Math.hypot(...sample.normal), 1, epsilon, 'unit normal');
  return {exported, expected: {
    sha256: createHash('sha256').update(exported).digest('hex'),
    patches: payload.patches.length,
    collisionSamplesPerAxis: payload.collision.heightRows.length,
    ...errors, samples,
  }};
}

export function compareFixture(current: FixtureExpected, reference: FixtureExpected): void {
  assert.equal(current.sha256, reference.sha256, 'fixture content hash');
  assert.equal(current.patches, reference.patches);
  assert.equal(current.collisionSamplesPerAxis, reference.collisionSamplesPerAxis);
  assert.equal(current.samples.length, reference.samples.length);
  for (const [index, sample] of current.samples.entries()) {
    const expected = reference.samples[index];
    assert.equal(sample.x, expected.x);
    assert.equal(sample.z, expected.z);
    close(sample.height, expected.height, epsilon, 'probe height');
    for (let i = 0; i < 3; i++) close(sample.normal[i], expected.normal[i], epsilon, 'probe normal');
  }
}
