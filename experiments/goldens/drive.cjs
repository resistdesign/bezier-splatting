// Shared scene setup for the real browser and the source runner.
function configure(scene, controls, width, height, version) {
  const canvas = document.getElementById('view');
  canvas.style.width = width + 'px';
  canvas.style.height = height + 'px';
  const terrainIds = {
    preset: 'terrainPreset', seed: 'terrainSeed', relief: 'terrainRelief',
    scale: 'terrainScale', detail: 'terrainDetail', grid: 'terrainGrid', size: 'worldSize',
  };
  const settings = {...controls};
  for (const [key, id] of Object.entries(terrainIds)) {
    if (version === 'v8' && key === 'size') continue;
    settings[id] = scene.terrain[key];
  }
  for (const [id, value] of Object.entries(settings)) {
    const input = document.getElementById(id);
    if (typeof value === 'boolean') input.checked = value;
    else {
      input.value = String(value);
      if (input.value !== String(value)) throw Error('Invalid setting ' + id + ': ' + value);
    }
  }
}
module.exports = {configure};
