import assert from 'node:assert/strict';
import {execFileSync} from 'node:child_process';
import {cpSync, mkdirSync, readFileSync, writeFileSync} from 'node:fs';
import {join,resolve} from 'node:path';
import pins from '../spikes/native-rendering/toolchain.json' with {type:'json'};
import goldens from '../docs/goldens/fixtures.json' with {type:'json'};

type Point = [number,number,number];
type Case = {name:string; controls:Point[]; uv:[number,number]; orientation:string; expected:number[][]; normal:number[]};
const root=join(import.meta.dirname,'..');
const [binary, destination, mode]=process.argv.slice(2);
assert(binary && destination && (!mode || mode==='gpu' || mode==='core'),'Usage: geometry:check GODOT NEW_OUTPUT [gpu|core]');
const engine=resolve(binary), out=resolve(destination);
assert.equal(execFileSync(engine,['--version'],{encoding:'utf8'}).trim(),pins.godot.version);
mkdirSync(out);
const project=join(out,'project');
cpSync(join(root,'tests/geometry'),project,{recursive:true});
cpSync(join(root,'addons'),join(project,'addons'),{recursive:true});
const legacy=join(out,'legacy');
if(mode!=='core') execFileSync(process.execPath,[join(root,'experiments/goldens/run.ts'),'fixtures',legacy],{stdio:'inherit'});
const binomial=[1,3,3,1];
function derivative(net:number[],u:number,v:number,du:number,dv:number):number{
 let width=4,height=4;
 for(let k=0;k<du;k++){
  net=Array.from({length:(width-1)*height},(_,i)=>{
   const x=i%(width-1),y=Math.floor(i/(width-1));
   return (width-1)*(net[y*width+x+1]-net[y*width+x]);
  });
  width--;
 }
 for(let k=0;k<dv;k++){
  net=Array.from({length:width*(height-1)},(_,i)=>(height-1)*(net[i+width]-net[i]));
  height--;
 }
 const weight=(n:number,i:number,t:number)=> (n===3?binomial[i]:n===2?[1,2,1][i]:1)*t**i*(1-t)**(n-i);
 return net.reduce((sum,p,i)=>sum+p*weight(width-1,i%width,u)*weight(height-1,Math.floor(i/width),v),0);
}
const vectors:Case[]=[];
function add(name:string,controls:Point[],uv:[number,number],orientation='uv'){
 const expected=Array.from({length:3},(_,axis)=>[[0,0],[1,0],[0,1],[2,0],[1,1],[0,2]].map(([du,dv])=>derivative(controls.map(p=>p[axis]),...uv,du,dv)));
 const a=expected.map(x=>x[1]),b=expected.map(x=>x[2]);
 const n=[a[1]*b[2]-a[2]*b[1],a[2]*b[0]-a[0]*b[2],a[0]*b[1]-a[1]*b[0]];
 const len=Math.hypot(...n);
 const normal=len<=1e-12*Math.hypot(...a)*Math.hypot(...b)?[]:n.map(x=>x/len*(orientation==='uv'?1:-1));
 vectors.push({name,controls,uv,orientation,expected,normal});
}
const net=(f:(i:number,j:number)=>Point)=>Array.from({length:16},(_,k)=>f(k%4,Math.floor(k/4)));
const plane=net((i,j)=>[i,j,0]);
let seed=314159;
const random=()=>((seed=(Math.imul(seed,1664525)+1013904223)>>>0)/2**32)*2-1;
for(const uv of [[0,0],[1,1],[0.000001,0.999999],[0.31,0.73],[0.5,0.5]] as [number,number][]){
 add('plane',plane,uv);
 add('orientation',plane,uv,'vu');
 add('ramp',net((i,j)=>[i,i+2*j,j]),uv);
 add('polynomial',net((i,j)=>[i,i*(i-1)+i*j+j*(j-1),j]),uv);
 const [u,v]=uv;
 const analytic=[6*u*u+9*u*v+6*v*v,12*u+9*v,9*u+12*v,12,9,12];
 vectors.at(-1)!.expected[1].forEach((value,i)=>assert(Math.abs(value-analytic[i])<1e-10));
 add('overhang',net((i,j)=>[i===2?-1:i,j,i*(3-i)]),uv);
 add('steep',net((i,j)=>[i,50*(i-j)**2,j]),uv);
 add('degenerate',net((i)=>[i,0,0]),uv);
}
for(let k=0;k<96;k++) add('random-'+k,net(()=>[random()*5,random()*5,random()*5]),[(random()+1)/2,(random()+1)/2]);
const fixture={vectors,goldens:mode==='core'?{}:goldens,seam:[net((i,j)=>[i,j,0]),net((i,j)=>[i+3,3-j,0])],ramp:net((i,j)=>[0,i+2*j,0]).map(p=>p[1])};
const manifest=join(out,'vectors.json');
writeFileSync(manifest,JSON.stringify(fixture,null,2)+'\n');
if(mode!=='core') execFileSync(engine,['--headless','--path',project,'--import','--quit'],{stdio:'inherit',timeout:120000});
execFileSync(engine,[...(mode==='gpu'?['--rendering-method','forward_plus','--rendering-driver','vulkan','--audio-driver','Dummy']:['--headless']),'--path',project,'--script','res://check.gd','--',manifest,legacy,join(out,'report.json'),...(mode==='gpu'?['gpu']:[])],{stdio:'inherit',timeout:180000});
const report=JSON.parse(readFileSync(join(out,'report.json'),'utf8'));
assert.deepEqual(report.failures,[]);
if(mode==='gpu') assert.equal(typeof report.gpu_max_error,'number');
