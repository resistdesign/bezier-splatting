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
  'terrain.cull_density_usec', 'terrain.sort_usec', 'terrain.patch_tests', 'terrain.rejected_chunks',
  'terrain.numeric_plan_usec', 'terrain.ordered_publish_usec', 'terrain.redundant_plane_candidates',
  'terrain.instance_upload_bytes', 'terrain.created_batches', 'terrain.removed_batches',
  'water.cells', 'water.total_submissions', 'water.cpu_update_usec', 'water.planning_usec',
  'water.cull_density_usec', 'water.sort_usec', 'water.redundant_plane_candidates',
  'water.submission_usec', 'water.instance_allocation_bytes',
  'water.instance_upload_bytes', 'water.created_batches', 'water.retired_batches', 'water.material_updates',
  'water.gpu_resolve.cpu_usec', 'water.gpu_resolve.upload_bytes', 'water.gpu_resolve.snapshot_draws',
  'water.gpu_resolve.depth_draws', 'water.gpu_resolve.resolve_draws',
  'water.gpu_resolve.gpu_ms.snapshot', 'water.gpu_resolve.gpu_ms.depth', 'water.gpu_resolve.gpu_ms.resolve',
  'reflection.cpu_update_usec', 'reflection.viewport_cpu_ms', 'reflection.viewport_gpu_ms',
  'reflection.draw_calls', 'reflection.primitives', 'projected_light.cpu_update_usec',
  'projected_light.gpu_ms.trajectory', 'projected_light.gpu_ms.deposition',
  'projected_light.trajectories', 'projected_light.shadow_updates',
  'projected_light.moving_shadow_updates', 'projected_light.moving_casters',
  'terrain.ordered_gpu.draws', 'terrain.ordered_gpu.issued_calls', 'terrain.ordered_gpu.cells', 'terrain.ordered_gpu.cpu_usec',
  'terrain.ordered_gpu.gpu_ms', 'terrain.ordered_gpu.upload_bytes', 'terrain.native_visible_batches',
  'terrain.ordered_gpu.chart_upload_bytes', 'terrain.ordered_gpu.command_upload_bytes',
  'reflection.terrain.ordered_gpu.draws', 'reflection.terrain.ordered_gpu.issued_calls', 'reflection.terrain.ordered_gpu.cpu_usec',
  'reflection.terrain.ordered_gpu.gpu_ms', 'reflection.terrain.ordered_gpu.upload_bytes',
  'reflection.terrain.ordered_gpu.chart_upload_bytes', 'reflection.terrain.ordered_gpu.command_upload_bytes',
  'reflection.terrain.planning_usec', 'reflection.terrain.update_usec', 'reflection.terrain.cells',
  'reflection.terrain.cull_density_usec', 'reflection.terrain.sort_usec', 'reflection.terrain.patch_tests',
  'reflection.terrain.rejected_chunks',
  'reflection.terrain.numeric_plan_usec', 'reflection.terrain.ordered_publish_usec',
  'reflection.terrain.redundant_plane_candidates',
  'to_process_ms', 'process_through_draw_ms', 'passes.terrain.planner_ms', 'passes.reflection.planner_ms',
  'passes.terrain.cells', 'passes.reflection.cells', 'passes.terrain.submit_ms', 'passes.reflection.submit_ms',
  'passes.shadow.submit_ms', 'passes.water_depth.submit_ms', 'passes.water_optical.submit_ms', 'passes.projected_light.submit_ms',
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
    const completion = records.map(row => row.host_ms).filter((value): value is number => typeof value === 'number');
    if (completion.length) {
      summary.host_over_60hz_budget = completion.filter(ms => ms > 1000 / 60).length;
      summary.first_host_ms_by_repeat = records.filter((record, index) =>
        index === 0 || record.repeat !== records[index - 1].repeat).map(record => record.host_ms);
    }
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
