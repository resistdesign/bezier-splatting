import assert from 'node:assert/strict';
import {execFileSync, spawnSync} from 'node:child_process';
import {cpSync, mkdirSync, readFileSync, utimesSync, writeFileSync} from 'node:fs';
import {join, resolve} from 'node:path';
import {browser} from '../experiments/goldens/browser.ts';
import {writePng} from '../experiments/goldens/png.ts';
import scenes from '../experiments/goldens/scenes.json' with {type:'json'};
import type {Scene, RenderControls} from '../experiments/goldens/types.ts';
import pins from '../spikes/native-rendering/toolchain.json' with {type:'json'};
const root=join(import.meta.dirname,'..');
const [binary,destination,mode]=process.argv.slice(2);
const modes = ['seams', 'lighting', 'lighting-compat', 'lighting-profile', 'materials',
 'materials-compat', 'materials-core', 'batching', 'batching-compat'];
assert(binary && destination && (!mode || modes.includes(mode)),
 'Usage: terrain:check GODOT NEW_OUTPUT [' + modes.join('|') + ']');
const engine=resolve(binary),out=resolve(destination);
assert.equal(execFileSync(engine,['--version'],{encoding:'utf8'}).trim(),pins.godot.version);
mkdirSync(out);
function nativeRun(name: string, args: string[]): void {
 const result=spawnSync(engine,args,{encoding:'utf8',timeout:120000,maxBuffer:8*1024*1024});
 const log=(result.stdout??'')+(result.stderr??'');
 writeFileSync(join(out,name+'.log'),log);
 assert(!result.error,result.error?.message);
 assert.equal(result.status,0,log);
 assert.doesNotMatch(log,/^(?:SCRIPT |USER )?ERROR:/m);
}
const project=join(out,'project');
const materials = mode === 'materials' || mode === 'materials-compat' || mode === 'materials-core';
const terrainTests = join(root, 'tests/terrain');
if (materials) {
 // Material tests load these fixtures and the addon. The other terrain suites
 // have independent GLSL imports and their own shader test paths.
 mkdirSync(project);
 for (const fixture of ['project.godot', 'materials.tscn', 'materials.gd']) {
  cpSync(join(terrainTests, fixture), join(project, fixture));
 }
} else {
 cpSync(terrainTests, project, {recursive:true});
}
cpSync(join(root,'addons'),join(project,'addons'),{recursive:true});
if (!mode) {
 const legacy=join(out,'legacy');
 execFileSync(process.execPath,[join(root,'experiments/goldens/run.ts'),'fixtures',legacy],{stdio:'inherit'});
 cpSync(join(legacy,'original-basin.json'),join(project,'original-basin.json'));
}
nativeRun('import',['--headless','--path',project,'--import','--quit']);
if (materials) {
 const config = join(project, 'project.godot');
 writeFileSync(config, readFileSync(config, 'utf8')
  .replace('[application]', '[application]\nrun/main_scene="res://materials.tscn"')
  .replace('renderer/rendering_method="forward_plus"',
   'renderer/rendering_method="gl_compatibility"\ntextures/vram_compression/import_etc2_astc=true'));
 nativeRun('prepare-materials', ['--headless', '--path', project, '--scene', 'res://materials.tscn', '--', 'prepare']);
 nativeRun('import-materials', ['--headless', '--path', project, '--import', '--quit']);
 for (const name of ['fiber', 'normal', 'paint']) {
  const source = join(project, 'material-fixtures', name + '.png');
  const settings = source + '.import';
  writeFileSync(settings, readFileSync(settings, 'utf8')
   .replace('mipmaps/generate=false', 'mipmaps/generate=true')
   .replace('detect_3d/compress_to=1', 'detect_3d/compress_to=0'));
  const rescan = new Date(Date.now() + 2000);
  utimesSync(source, rescan, rescan);
 }
 nativeRun('import-material-mipmaps', ['--headless', '--path', project, '--import', '--quit']);
}
if (mode === 'materials-core') process.exit(0);
const batching = mode === 'batching' || mode === 'batching-compat';
const script = batching ? 'res://batching.gd' : mode === 'seams' ? 'res://seams.gd' : mode ? 'res://lighting.gd' : 'res://check.gd';
const compatibility = mode?.endsWith('-compat');
const profiling = mode === 'lighting-profile';
nativeRun('render', ['--path', project, '--rendering-method', compatibility ? 'gl_compatibility' : 'forward_plus',
 '--rendering-driver', compatibility ? 'opengl3' : 'vulkan', '--audio-driver', 'Dummy',
 ...(profiling ? ['--gpu-profile'] : []),
 ...(materials ? ['--scene', 'res://materials.tscn', '--', 'verify', out]
  : ['--script', script, '--', out, ...(profiling ? ['profile'] : [])])]);
const report=JSON.parse(readFileSync(join(out,'report.json'),'utf8'));
assert.deepEqual(report.failures,[]);
if (profiling) {
 const profile = readFileSync(join(out, 'render.log'), 'utf8');
 assert.match(profile, /BEGIN LIGHTING PROFILE shadowed[\s\S]+Render Directional\/SpotLight Shadows:/);
}
if(!mode&&process.env.CHROME){
 const scene=scenes.scenes[0] as unknown as Scene;
 const controls:RenderControls={...scenes.renderControls,mode:'adaptive',adaptive:false,cull:false,water:false,reflection:false,shadows:false,caustics:false,waveShadows:false,underwater:false,waterTint:false,fastNormals:false};
 const result=browser(scene,controls,[480,320],false);
 writePng(join(out,'v9-dry.png'),[480,320],result.rgba);
 writeFileSync(join(out,'v9-report.json'),JSON.stringify(result.metrics,null,2));
 nativeRun('compare',['--headless','--path',project,'--script','res://compare.gd','--',out]);
}
