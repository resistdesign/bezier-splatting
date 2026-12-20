import type {RenderControls, Scene, Terrain, Version} from './types.ts';

// Runs inside the browser or source VM, so all inputs are arguments or globals.
export function configure(scene: Scene, controls: RenderControls, width: number, height: number, version: Version): void {
  const canvas = document.getElementById('view') as HTMLCanvasElement;
  canvas.style.width = width + 'px';
  canvas.style.height = height + 'px';
  const terrainIds: Record<keyof Terrain, string> = {
    preset: 'terrainPreset', seed: 'terrainSeed', relief: 'terrainRelief',
    scale: 'terrainScale', detail: 'terrainDetail', grid: 'terrainGrid', size: 'worldSize',
  };
  const settings: Record<string, boolean | string | number> = {...controls};
  for (const key of Object.keys(terrainIds) as (keyof Terrain)[]) {
    if (version === 'v8' && key === 'size') continue;
    settings[terrainIds[key]] = scene.terrain[key];
  }
  for (const [id, value] of Object.entries(settings)) {
    const input = document.getElementById(id) as HTMLInputElement | HTMLSelectElement;
    if (typeof value === 'boolean') (input as HTMLInputElement).checked = value;
    else {
      input.value = String(value);
      if (input.value !== String(value)) throw Error('Invalid setting ' + id + ': ' + value);
    }
  }
}
