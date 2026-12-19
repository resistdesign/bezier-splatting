const assert=require('node:assert/strict'), vm=require('node:vm'),fs=require('node:fs');
const source=fs.readFileSync('Bezier-Splat-Lab-Projected-Light.html','utf8').split('<script>')[1].split('</script>')[0];
function test(extSupported){
 let now=0,nextId=1,raf=new Map(),tasks=[],finishCount=0,constants={},draws=0,timerInFlight=false;
 const extension={GPU_DISJOINT_EXT:999,TIME_ELAPSED_EXT:1000};
 const gl=new Proxy({
  getExtension:()=>extSupported?extension:null,
  getShaderParameter:()=>true,getProgramParameter:()=>true,getError:()=>0,
  getParameter:()=>false,getQueryParameter:(q,k)=>k===gl.QUERY_RESULT_AVAILABLE?true:3e6,
  checkFramebufferStatus:()=>gl.FRAMEBUFFER_COMPLETE,
  beginQuery:()=>{assert(!timerInFlight);timerInFlight=true},endQuery:()=>{assert(timerInFlight);timerInFlight=false},
  finish:()=>{finishCount++;now+=3},
  drawArrays:()=>draws++,drawArraysInstanced:()=>draws++
 },{get(o,k){if(k in o)return o[k];if(/^[A-Z_0-9]+$/.test(k))return(constants[k]??=Object.keys(constants).length+1);return()=>({})}});
 let nodes={},events={};
 const values={mode:'adaptive',density:'64',footprint:'.95',tileRadius:'.80',pixelError:'.35',waterline:'.15',quality:'1',causticStrength:'.85',lightRays:'192'};
 const checked=new Set(['adaptive','shadow','shadows','water','reflection','fastNormals','cacheReflection','cull','waterFirst','underwater','caustics','waveShadows']);
 function node(id){return nodes[id]??={value:values[id]||'',checked:checked.has(id),style:{},textContent:'',clientWidth:640,clientHeight:480,addEventListener(name,fn){this[name]=fn},getContext:()=>gl}}
 const document={hidden:false,getElementById:node,addEventListener:(name,fn)=>events[name]=fn};
 const context={document,window:{},console,Math,Map,Float32Array,Uint8Array,devicePixelRatio:1,performance:{now:()=>now},
 requestAnimationFrame(fn){const id=nextId++;raf.set(id,fn);return id},cancelAnimationFrame:id=>raf.delete(id),
 MessageChannel:class{constructor(){this.port1={};this.port2={postMessage:()=>tasks.push(()=>this.port1.onmessage())}}}};
 vm.createContext(context);vm.runInContext(source.replace('schedule();\n}catch','window.testMath={inverse,mul,persp,look};schedule();\n}catch'),context);
 function step(){if(tasks.length){now+=2;tasks.shift()()}else if(raf.size){now+=1000/60;let [id,fn]=raf.entries().next().value;raf.delete(id);fn(now)}else throw Error('Scheduler stopped');assert(tasks.length+raf.size===1,'duplicate loops')}
 step();
 assert.equal(context.window.labStats.mode,4);assert(context.window.labStats.reflectionRendered);assert(context.window.labStats.refractionRendered);
 step();assert(!context.window.labStats.reflectionRendered);assert(!context.window.labStats.refractionRendered);
 node('caustics').checked=false;step();assert(!context.window.labStats.reflectionRendered&&!context.window.labStats.refractionRendered);assert(!context.window.labStats.caustics);
 node('caustics').checked=true;node('causticStrength').value='1.5';step();assert(!context.window.labStats.reflectionRendered&&!context.window.labStats.refractionRendered);assert(context.window.labStats.caustics);
 node('underwater').checked=false;step();assert(!context.window.labStats.refractionRendered);
 node('underwater').checked=true;step();assert(context.window.labStats.refractionRendered);assert(!context.window.labStats.reflectionRendered);
 assert.equal(context.window.labStats.lightRays,192*192);
 node('lightRays').value='128';step();
 assert.equal(context.window.labStats.lightRays,128*128);
 assert(!context.window.labStats.reflectionRendered&&!context.window.labStats.refractionRendered);
 node('waveShadows').checked=false;node('caustics').checked=false;step();assert.equal(context.window.labStats.lightRays,0);
 node('caustics').checked=true;node('waveShadows').checked=true;step();assert.equal(context.window.labStats.lightRays,128*128);
 node('inspectLight').checked=true;step();
 assert(context.window.labStats.inspectLight);assert.equal(context.window.labStats.lightRays,128*128);
 assert(!context.window.labStats.reflectionRendered&&!context.window.labStats.refractionRendered);
 node('inspectLight').checked=false;step();assert(context.window.labStats.reflectionRendered&&context.window.labStats.refractionRendered);
 step();assert(!context.window.labStats.reflectionRendered&&!context.window.labStats.refractionRendered);
 const staticDraws=draws;step();assert(!context.window.labStats.reflectionRendered);assert(!context.window.labStats.refractionRendered);
 const singleFrameDraws=draws-staticDraws;
 node('cacheReflection').checked=false;step();assert(context.window.labStats.reflectionRendered);assert(context.window.labStats.refractionRendered);
 const liveDraws=draws;step();assert(context.window.labStats.reflectionRendered);assert(context.window.labStats.refractionRendered);
 assert(draws-liveDraws>singleFrameDraws);
 node('cacheReflection').checked=true;step();assert(!context.window.labStats.reflectionRendered);assert(!context.window.labStats.refractionRendered);
 step();assert(!context.window.labStats.reflectionRendered);assert(!context.window.labStats.refractionRendered);
 node('waterline').value='.45';step();assert(context.window.labStats.reflectionRendered);assert(context.window.labStats.refractionRendered);
 step();assert(!context.window.labStats.reflectionRendered);assert(!context.window.labStats.refractionRendered);
 node('view').wheel({preventDefault(){},deltaY:100});step();assert(context.window.labStats.reflectionRendered);assert(context.window.labStats.refractionRendered);
 step();assert(!context.window.labStats.reflectionRendered);assert(!context.window.labStats.refractionRendered);
 node('view').clientWidth=700;step();assert(context.window.labStats.reflectionRendered);assert(context.window.labStats.refractionRendered);
 step();assert(!context.window.labStats.reflectionRendered);assert(!context.window.labStats.refractionRendered);
 node('mode').value='mesh';step();assert.equal(context.window.labStats.mode,1);assert(context.window.labStats.reflectionRendered);assert(context.window.labStats.refractionRendered);
 node('mode').value='points';step();assert.equal(context.window.labStats.mode,2);
 node('mode').value='splat';step();assert.equal(context.window.labStats.mode,0);
 node('mode').value='optimized';step();assert.equal(context.window.labStats.mode,3);
 const v1count=context.window.labStats.count;
 node('mode').value='adaptive';step();assert.equal(context.window.labStats.mode,4);
 const v2count=context.window.labStats.count;
 assert(v2count<v1count,'curvature adaptive density should reduce unnecessary sample work at this view');
 const scene=context.window.labTerrain;
 for(const p of scene.patches){
  for(const u of [0,.19,.5,.91,1])for(const v of [0,.3,.66,1]){
   const row=[0,1,2,3].map(i=>((p.power[12+i]*v+p.power[8+i])*v+p.power[4+i])*v+p.power[i]);
   const actual=((row[3]*u+row[2])*u+row[1])*u+row[0];
   const expected=scene.sampleHeight(p.origin[0]+u*4,p.origin[1]+v*4);
   assert(Math.abs(actual-expected)<1e-5,'polynomial conversion differs from Bezier surface');
  }
 }
 const {inverse,mul,persp,look}=context.window.testMath;
 const m=mul(persp(.87,1.5,.12,130),look([8,7,12],[0,.1,0]));
 const identity=mul(m,inverse(m));
 for(let i=0;i<16;i++)assert(Math.abs(identity[i]-(i%5===0?1:0))<1e-4);
 console.log('V1 count',v1count,'V2 count',v2count,'visible patches',context.window.labStats.visiblePatches);
 node('cull').checked=false;node('adaptive').checked=false;step();assert.equal(context.window.labStats.count,36*64*64);node('cull').checked=true;
 node('adaptive').checked=true;step();
 node('view').wheel({preventDefault(){},deltaY:-2500});step();assert(context.window.labStats.visiblePatches<36);
 node('cull').checked=false;step();assert.equal(context.window.labStats.visiblePatches,36);

 for(let i=0;i<45;i++)step();
 assert(context.window.labStats.fps>59&&context.window.labStats.fps<61);
 assert.equal(node('gpuFps').textContent,extSupported?'333':'—');
 assert.equal(finishCount,0);assert.equal(tasks.length,0);assert.equal(raf.size,1);assert(draws>0);
 assert.equal(node('error').textContent,'');
 console.log('PASS mock scheduler, GPU query '+(extSupported?'enabled':'unavailable')+': five rendering modes; reflection/refraction cache invalidation; projected light toggles, inspection and independent GPU timer');
}
test(true);test(false);
