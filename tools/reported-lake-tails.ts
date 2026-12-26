import assert from 'node:assert/strict';
import {readFileSync} from 'node:fs';
import {gunzipSync} from 'node:zlib';

type Frame = {
  host_ms: number;
  repeat: number;
  elapsed_usec: number;
  [key: string]: unknown;
};

const fields = [
  'to_process_ms', 'process_through_draw_ms', 'viewport_cpu_ms', 'viewport_gpu_ms', 'video_bytes',
  'terrain.planning_usec', 'terrain.ordered_gpu.draws', 'terrain.ordered_gpu.upload_bytes',
  'reflection.cpu_update_usec', 'reflection.terrain.planning_usec', 'reflection.terrain.ordered_gpu.upload_bytes',
  'water.planning_usec', 'water.gpu_resolve.upload_bytes', 'water.gpu_resolve.gpu_ms.resolve',
  'projected_light.cpu_update_usec', 'projected_light.gpu_ms.trajectory', 'projected_light.shadow_updates',
];

function measure(frames: Frame[]) {
  const times = frames.map(frame => frame.host_ms).sort((a, b) => a - b);
  assert(times.length > 0 && times.every(Number.isFinite));
  const percentile = (p: number) => times[Math.ceil(p * times.length) - 1];
  const total = times.reduce((sum, time) => sum + time, 0);
  return {
    frames: times.length, seconds: total / 1000, completionRate: 1000 * times.length / total,
    p50: percentile(0.5), p95: percentile(0.95), p99: percentile(0.99), p999: percentile(0.999),
    max: times.at(-1), overBudget: times.filter(time => time > 1000 / 60).length,
    over33: times.filter(time => time > 33).length, over50: times.filter(time => time > 50).length,
    over100: times.filter(time => time > 100).length,
  };
}

function measurement(frame: Frame, field: string): number | undefined {
  const value = field.split('.').reduce<unknown>((value, part) =>
    value && typeof value === 'object' ? (value as Record<string, unknown>)[part] : undefined, frame);
  return typeof value === 'number' ? value : undefined;
}

function medianScopes(frames: Frame[]) {
  return Object.fromEntries(fields.flatMap(field => {
    const values = frames.map(frame => measurement(frame, field))
      .filter((value): value is number => value !== undefined).sort((a, b) => a - b);
    return values.length ? [[field, values[Math.ceil(values.length / 2) - 1]]] : [];
  }));
}

function snapshot(frame: Frame) {
  const scopes = fields.map(field => {
    return [field, measurement(frame, field)] as const;
  }).filter(([, value]) => typeof value === 'number');
  return {repeat: frame.repeat, elapsedMs: frame.elapsed_usec / 1000, hostMs: frame.host_ms,
    scopes: Object.fromEntries(scopes)};
}

assert(process.argv.length > 2, 'Usage: node tools/reported-lake-tails.ts REPORT [REPORT ...]');
for (const path of process.argv.slice(2)) {
  const file = readFileSync(path);
  const report = JSON.parse((path.endsWith('.gz') ? gunzipSync(file) : file).toString());
  const workload = report.workloads?.['reported-lake'] ?? report;
  const phases = Object.entries(workload.phases as Record<string, Frame[]>);
  const results = phases.map(([phase, frames]) => {
    const groups = Map.groupBy(frames, frame => frame.repeat);
    const spikes = frames.flatMap((frame, index) => frame.host_ms > 33
      ? [{frame: snapshot(frame), previous: frames[index - 1]?.repeat === frame.repeat
        ? snapshot(frames[index - 1]) : null}] : []);
    return [phase, {all: measure(frames),
      fastMedianScopes: medianScopes(frames.filter(frame => frame.host_ms <= 1000 / 60)),
      spikeMedianScopes: medianScopes(frames.filter(frame => frame.host_ms > 33)),
      repeats: Object.fromEntries([...groups].map(([key, group]) => [key, measure(group)])), spikes}];
  });
  console.log(JSON.stringify({path, adapter: report.adapter, framebuffer: workload.framebuffer,
    phaseStartUnix: report.phase_start_unix, phases: Object.fromEntries(results)}));
}
