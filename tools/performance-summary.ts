import assert from 'node:assert/strict';
import {readFileSync} from 'node:fs';
import {gunzipSync} from 'node:zlib';

type Sample = Record<string, unknown>;
type Phases = Record<string, Sample[]>;
type NativeWork = {framebuffer: [number, number]; phases: Phases};
type Report = Sample & {workloads?: Record<string, NativeWork>; phases?: Phases};

function distribution(values: number[]) {
  if (values.length === 0) return null;
  values.sort((a, b) => a - b);
  const percentile = (fraction: number) => values[Math.ceil(values.length * fraction) - 1];
  return {n: values.length, mean: values.reduce((a, b) => a + b) / values.length,
    p50: percentile(0.5), p95: percentile(0.95), p99: percentile(0.99)};
}

const fields = [
  'host_ms', 'raf_ms', 'submit_ms', 'gpuMs', 'viewport_cpu_ms', 'viewport_gpu_ms',
  'visible_draws', 'shadow_draws', 'draws', 'video_bytes', 'count', 'waterCount',
  'terrain.cells', 'terrain.batch_submissions', 'terrain.update_usec', 'terrain.planning_usec',
  'terrain.instance_upload_bytes', 'terrain.created_batches', 'terrain.removed_batches',
  'water.cells', 'water.total_submissions', 'water.cpu_update_usec', 'water.planning_usec',
  'water.submission_usec', 'water.instance_allocation_bytes',
  'water.instance_upload_bytes', 'water.created_batches', 'water.retired_batches', 'water.material_updates',
  'reflection.cpu_update_usec', 'reflection.viewport_cpu_ms', 'reflection.viewport_gpu_ms',
  'reflection.draw_calls', 'reflection.primitives', 'projected_light.cpu_update_usec',
  'reflection.terrain.planning_usec', 'reflection.terrain.update_usec', 'reflection.terrain.cells',
];

function summarize(phases: Phases) {
  return Object.fromEntries(Object.entries(phases).map(([phase, records]) => {
    const summary = Object.fromEntries(fields.map(field => {
      const values = records.flatMap(record => {
        const value = field.split('.').reduce<unknown>((value, part) =>
          value && typeof value === 'object' ? (value as Sample)[part] : undefined, record);
        return typeof value === 'number' && (!field.includes('gpu') || value > 0) ? [value] : [];
      });
      return [field, distribution(values)];
    }).filter(([, value]) => value !== null));
    return [phase, summary];
  }));
}

const paths = process.argv.slice(2);
assert(paths.length, 'Usage: node tools/performance-summary.ts REPORT [REPORT ...]');
for (const path of paths) {
  const data = readFileSync(path);
  const {workloads, phases, ...metadata} = JSON.parse((path.endsWith('.gz') ? gunzipSync(data) : data).toString()) as Report;
  const runs = workloads ? Object.fromEntries(Object.entries(workloads).map(([name, work]) =>
    [name, {framebuffer: work.framebuffer, phases: summarize(work.phases)}])) : summarize(phases ?? {});
  console.log(JSON.stringify({path, ...metadata, runs}));
}
