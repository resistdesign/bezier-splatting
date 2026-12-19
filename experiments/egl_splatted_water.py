import ctypes as C, re, math, tempfile, os, numpy as np
from PIL import Image
s=open('Bezier-Splat-Lab-Splatted-Water.html').read()
E=C.CDLL('libEGL.so.1'); G=C.CDLL('libGLESv2.so.2')
def f(lib,name,restype,args):
 fn=getattr(lib,name);fn.restype=restype;fn.argtypes=args;return fn
p=C.c_void_p;i=C.c_int;u=C.c_uint;flt=C.c_float
getplat=f(E,'eglGetPlatformDisplay',p,[u,p,p])
display=getplat(0x31DD,None,None)
major=i();minor=i()
assert f(E,'eglInitialize',u,[p,C.POINTER(i),C.POINTER(i)])(display,C.byref(major),C.byref(minor))
assert f(E,'eglBindAPI',u,[u])(0x30A0)
attrs=(i*15)(0x3024,8,0x3023,8,0x3022,8,0x3025,24,0x3033,1,0x3040,0x40,0x3038,0,0)
config=p(); num=i()
assert f(E,'eglChooseConfig',u,[p,p,p,i,p])(display,attrs,C.byref(config),1,C.byref(num)) and num.value
surf=f(E,'eglCreatePbufferSurface',p,[p,p,p])(display,config,(i*5)(0x3057,900,0x3056,650,0x3038))
ctx=f(E,'eglCreateContext',p,[p,p,p,p])(display,config,None,(i*3)(0x3098,3,0x3038))
assert f(E,'eglMakeCurrent',u,[p,p,p,p])(display,surf,surf,ctx)
def gl(name,r,args):return f(G,'gl'+name,r,args)
print('GLES',gl('GetString',C.c_char_p,[u])(0x1F02),gl('GetString',C.c_char_p,[u])(0x1F01))
def source(name):return re.search(r'const '+name+r'=(?:(?:surfaceHeader|waveField|projectedLighting)\+)*`(.*?)`;',s,re.S).group(1)
def compile(kind,source):
 sh=gl('CreateShader',u,[u])(kind); encoded=('#version 300 es\nprecision highp float;\nprecision highp int;\n'+source).encode(); ptr=C.c_char_p(encoded)
 gl('ShaderSource',None,[u,i,p,p])(sh,1,C.byref(ptr),None);gl('CompileShader',None,[u])(sh)
 status=i();gl('GetShaderiv',None,[u,u,p])(sh,0x8B81,C.byref(status))
 if not status.value:
  b=C.create_string_buffer(4096);gl('GetShaderInfoLog',None,[u,i,p,p])(sh,4096,None,b);raise RuntimeError(b.value)
 return sh
def program(v,f):
 pr=gl('CreateProgram',u,[])()
 for kind,src in [(0x8B31,v),(0x8B30,f)]:gl('AttachShader',None,[u,u])(pr,compile(kind,src))
 gl('LinkProgram',None,[u])(pr);status=i();gl('GetProgramiv',None,[u,u,p])(pr,0x8B82,C.byref(status))
 if not status.value:
  b=C.create_string_buffer(4096);gl('GetProgramInfoLog',None,[u,i,p,p])(pr,4096,None,b);raise RuntimeError(b.value)
 return pr
terrain=program(source('terrainVS'),source('surfaceHeader')+source('waveField')+source('projectedLighting')+source('terrainFS')); shadow=program(source('terrainVS'),source('surfaceHeader')+source('shadowFS')); sky=program(source('fullscreenVS'),source('skyFS')); water=program(source('waterVS'),source('waveField')+source('waterFS'))
tile_src=(source('surfaceHeader')+source('waveField')+source('projectedLighting')+source('terrainFS')).replace("void main(){mask();vec3 N=exactNormal(localUV);","void main(){vec3 N=fastNormals==1?normalize(normal):exactNormal(localUV);").replace("smoothstep(.67,.90,length(foot))","smoothstep(.80,.98,max(abs(foot.x),abs(foot.y)))")
tile_terrain=program(source('terrainVS'),tile_src)
tile_reflect=program(source('terrainVS'),tile_src.replace("void main(){vec3 N=","void main(){if(world.y<waterline)discard;vec3 N="))
tile_depth=program(source('terrainVS'),source('surfaceHeader')+"void main(){}")
fast_vertex=re.sub(r"void surface\(vec2 uv,out vec3 p,out vec3 du,out vec3 dv\) \{[\s\S]*?\n\}",source('fastSurface'),source('terrainVS'),count=1)
adaptive_terrain=program(fast_vertex,tile_src)
adaptive_reflect=program(fast_vertex,tile_src.replace("void main(){vec3 N=","void main(){if(world.y<waterline)discard;vec3 N="))
adaptive_depth=program(fast_vertex,source('surfaceHeader')+"void main(){}")
light=program(source('waveField')+source('lightVS'),source('lightFS'));copyScene=program(source('fullscreenVS'),source('copyFS'));waterSplat=program(source('waveField')+source('waterSplatVS'),source('waveField')+source('waterFS'));print('All 13 shader programs compiled and linked.',flush=True)
def use(pr):gl('UseProgram',None,[u])(pr)
def loc(pr,k):return gl('GetUniformLocation',i,[u,C.c_char_p])(pr,k.encode())
def uf(pr,k,v):gl('Uniform1f',None,[i,flt])(loc(pr,k),v)
def ui(pr,k,v):gl('Uniform1i',None,[i,i])(loc(pr,k),v)
def uv(pr,k,v,n):a=np.ascontiguousarray(v,dtype=np.float32);gl('Uniform'+str(n)+'fv',None,[i,i,p])(loc(pr,k),a.size//n,a.ctypes.data)
def um(pr,k,v):a=np.ascontiguousarray(v.T,dtype=np.float32);gl('UniformMatrix4fv',None,[i,i,C.c_ubyte,p])(loc(pr,k),1,0,a.ctypes.data)
def norm(a):return a/np.linalg.norm(a)
def look(e,t):
 e=np.array(e);z=norm(e-t);x=norm(np.cross([0,1,0],z));y=np.cross(z,x);return np.array([list(x)+[-x@e],list(y)+[-y@e],list(z)+[-z@e],[0,0,0,1]])
def persp(w,h):
 t=1/math.tan(.87/2);n=.12;f=130
 return np.array([[t*h/w,0,0,0],[0,t,0,0],[0,0,(f+n)/(n-f),2*f*n/(n-f)],[0,0,-1,0]])
def tex(w,h,internal,fmt,typ,data=None,filter=0x2601):
 t=u();gl('GenTextures',None,[i,p])(1,C.byref(t));gl('BindTexture',None,[u,u])(0x0DE1,t)
 gl('TexImage2D',None,[u,i,i,i,i,i,u,u,p])(0x0DE1,0,internal,w,h,0,fmt,typ,None if data is None else data.ctypes.data)
 for k,v in [(0x2801,filter),(0x2800,filter),(0x2802,0x812F),(0x2803,0x812F)]:gl('TexParameteri',None,[u,u,i])(0x0DE1,k,v)
 return t.value
def bind(pr,k,texture,unit):
 gl('ActiveTexture',None,[u])(0x84C0+unit);gl('BindTexture',None,[u,u])(0x0DE1,texture);ui(pr,k,unit)
def fbo(w,h,color=True):
 f=u();gl('GenFramebuffers',None,[i,p])(1,C.byref(f));gl('BindFramebuffer',None,[u,u])(0x8D40,f)
 d=tex(w,h,0x81A6,0x1902,0x1405,filter=0x2600)
 gl('FramebufferTexture2D',None,[u,u,u,u,i])(0x8D40,0x8D00,0x0DE1,d,0)
 c=0
 if color:
  c=tex(w,h,0x8058,0x1908,0x1401);gl('FramebufferTexture2D',None,[u,u,u,u,i])(0x8D40,0x8CE0,0x0DE1,c,0)
 else:
  gl('DrawBuffers',None,[i,p])(1,(u*1)(0));gl('ReadBuffer',None,[u])(0)
 assert gl('CheckFramebufferStatus',u,[u])(0x8D40)==0x8CD5
 return f.value,d,c
def height(x,z):
 g=lambda cx,cz,sx,sz,a:a*math.exp(-((x-cx)**2/sx+(z-cz)**2/sz))
 return -1.3+g(-8,-6,20,22,5.5)+g(7,-8,20,35,6.4)+g(-9,7,25,17,4.2)+g(8,7,19,32,4.9)+g(0,-12,33,12,2.6)+.48*math.sin(x*.58+z*.23)*math.cos(z*.6)-g(0,0,28,28,.35)
def conv(a,b,c,d):return [b,b+(c-a)/6,c-(d-b)/6,c]
patches=[]
for j in range(6):
 for k in range(6):
  x=-12+k*4;z=-12+j*4;rows=np.array([conv(*[height(x+l*4,z+t*4) for l in [-1,0,1,2]]) for t in [-1,0,1,2]])
  pts=np.array([conv(*rows[:,col]) for col in range(4)]).T
  patches.append((x,z,pts))
# Assert adjacent patch border heights and first derivatives agree.
for j in range(6):
 for k in range(5):
  a=patches[j*6+k][2];b=patches[j*6+k+1][2];assert np.allclose(a[:,3],b[:,0]);assert np.allclose(a[:,3]-a[:,2],b[:,1]-b[:,0])
for j in range(5):
 for k in range(6):
  a=patches[j*6+k][2];b=patches[(j+1)*6+k][2];assert np.allclose(a[3,:],b[0,:]);assert np.allclose(a[3,:]-a[2,:],b[1,:]-b[0,:])
print('C1 patch seams verified across all 60 neighbor pairs.')
vao=u();gl('GenVertexArrays',None,[i,p])(1,C.byref(vao));gl('BindVertexArray',None,[u])(vao)
gl('Enable',None,[u])(0x0B71);gl('DepthFunc',None,[u])(0x0203)
draw=gl('DrawArrays',None,[u,i,i]); inst=gl('DrawArraysInstanced',None,[u,i,i,i]); geterr=gl('GetError',u,[])
sf,sd,sc=fbo(768,768,False);rf,rd,rc=fbo(630,455);ufbo,ud,uc=fbo(900,650)
ground=tex(128,128,0x8058,0x1908,0x1401,np.random.default_rng(1).integers(60,180,(128,128,4),dtype=np.uint8))
lf,ld,lc=fbo(384,384)
hrange=np.array([min(np.min(p[2]) for p in patches)-.05,max(np.max(p[2]) for p in patches)+.05])
# Vectorize bicubic sampling into the same packed-height texture as the browser.
dim=256
xx,zz=np.meshgrid(np.linspace(-12,12,dim),np.linspace(-12,12,dim))
px=np.clip(np.floor((xx+12)/4).astype(int),0,5);pz=np.clip(np.floor((zz+12)/4).astype(int),0,5)
tu=np.clip((xx+12)/4-px,0,1);tv=np.clip((zz+12)/4-pz,0,1)
def basis(t):return np.stack([(1-t)**3,3*t*(1-t)**2,3*t*t*(1-t),t**3],axis=-1)
coeff=np.array([p[2] for p in patches])[pz*6+px]
hh=np.einsum('...i,...ij,...j->...',basis(tv),coeff,basis(tu))
enc=np.clip(np.rint((hh-hrange[0])/(hrange[1]-hrange[0])*65535),0,65535).astype(np.uint16)
packed=np.zeros((dim,dim,4),dtype=np.uint8);packed[:,:,0]=enc>>8;packed[:,:,1]=enc&255;packed[:,:,3]=255
heighttex=tex(dim,dim,0x8058,0x1908,0x1401,packed)
sun=norm(np.array([-.65,.75,-.42]));eye=np.array([math.sin(.8)*math.cos(.57)*23,math.sin(.57)*23+1,math.cos(.8)*math.cos(.57)*23]);vp=persp(900,650)@look(eye,np.array([0,.1,0]))
lightvp=np.array([[.05,0,0,0],[0,.05,0,0],[0,0,-2/64,-66/64],[0,0,0,1]])@look(sun*32,np.zeros(3))
def start(target,w,h,background):
 gl('BindFramebuffer',None,[u,u])(0x8D40,target);gl('Viewport',None,[i,i,i,i])(0,0,w,h);gl('ClearColor',None,[flt]*4)(.63,.74,.76,1);gl('Clear',None,[u])(0x4100)
 if background:
  gl('Disable',None,[u])(0x0B71);use(sky);draw(4,0,3);gl('Enable',None,[u])(0x0B71)
def render(pr,matrix,mode=0,clip=0,res=32,inspect=0,caustics=1,waves=1,tint=1,curve=1,t=0,amp=1):
 if mode==3:pr=tile_depth if pr==shadow else tile_reflect if clip==1 else tile_terrain
 if mode==4:pr=adaptive_depth if pr==shadow else adaptive_reflect if clip==1 else adaptive_terrain
 use(pr);ui(pr,'fastNormals',1 if pr in [tile_terrain,tile_reflect,adaptive_terrain,adaptive_reflect] else 0);um(pr,'vp',matrix);um(pr,'lightVP',lightvp);ui(pr,'mode',3 if mode==4 else mode);ui(pr,'clipWater',clip);uf(pr,'waterline',.15);uf(pr,'patchSize',4);uf(pr,'radius',.25 if mode==2 else .8 if mode in [3,4] else .73);ui(pr,'n',res)
 if pr in [terrain,tile_terrain,tile_reflect,adaptive_terrain,adaptive_reflect]:
  ui(pr,'shadows',1);ui(pr,'wire',0);uv(pr,'sun',sun,3);uv(pr,'eye',eye,3);bind(pr,'shadowMap',sd,0);bind(pr,'groundMap',ground,1);bind(pr,'causticMap',lc,5);ui(pr,'receiveWaterLight',inspect);ui(pr,'waterTint',tint);ui(pr,'curvedWater',curve);uf(pr,'waveAmplitude',amp);uf(pr,'waterTime',t);ui(pr,'caustics',caustics);ui(pr,'waveShadows',waves);uf(pr,'causticStrength',.85)
 count=0
 for x,z,pts in patches:
  n=res
  if pr not in [shadow,tile_depth,adaptive_depth]:
   ve=eye.copy()
   if clip==1:ve[1]=.3-ve[1]
   dy=height(x+2,z+2)
   d=np.linalg.norm(ve-np.array([x+2,dy,z+2]))
   if mode==4:
    h1=np.max(np.abs(np.diff(pts,n=2,axis=1)))*6
    h2=np.max(np.abs(np.diff(pts,n=2,axis=0)))*6
    h3=np.max(np.abs(np.diff(np.diff(pts,axis=0),axis=1)))*9
    curv=.5*(h1+2*h3+h2)
    halfY=max(np.max(pts)-dy,dy-np.min(pts))
    near=max(1,d-math.hypot(2,halfY,2))
    focal=(455 if clip else 650)/(2*math.tan(.87/2))
    n=max(8,min(res,math.ceil(math.sqrt(curv*.8*.8*focal*1.5/(near*.35))/4)*4))
   elif mode==3:n=max(8,min(res,round(res*24/max(d,1)/4)*4))
  ui(pr,'n',n)
  uv(pr,'origin',[x,z],2);uv(pr,'heights[0]',pts,4)
  if mode==4:
   def coeff(a,b,c,d):return [a,3*(b-a),3*(a-2*b+c),-a+3*b-3*c+d]
   power=np.array([coeff(*row) for row in pts])
   power=np.array([coeff(*power[:,col]) for col in range(4)]).T
   uv(pr,'powerRows[0]',power,4)
  if mode==1:draw(4,0,n*n*6)
  else:inst(5,0,4,n*n)
  count+=n*n
  assert geterr()==0,'render GL error'
 return count
def snap(name):
 arr=np.empty((650,900,4),dtype=np.uint8);gl('ReadPixels',None,[i,i,i,i,u,u,p])(0,0,900,650,0x1908,0x1401,arr.ctypes.data);Image.fromarray(arr[::-1]).save(name);print(name,'unique colors',len(np.unique(arr.reshape(-1,4),axis=0)))

import time, statistics
finish=gl('Finish',None,[])
reflection=np.diag([1.,-1.,1.,1.]);reflection[1,3]=.3
def render_light(t,rays=192,curve=1,amp=1):
 gl('BindFramebuffer',None,[u,u])(0x8D40,lf);gl('Viewport',None,[i,i,i,i])(0,0,384,384)
 gl('ClearColor',None,[flt]*4)(0,0,0,0);gl('Clear',None,[u])(0x4000)
 gl('Disable',None,[u])(0x0B71);gl('Enable',None,[u])(0x0BE2)
 gl('BlendEquation',None,[u])(0x8006);gl('BlendFunc',None,[u,u])(1,1)
 use(light);um(light,'lightVP',lightvp);uv(light,'sun',sun,3);uv(light,'heightRange',hrange,2)
 spacing=384/rays;diameter=max(3.5,2.8*spacing)
 for name,value in [('waterline',.15),('time',t),('pointSize',diameter),('energy',.20*spacing**2/(math.pi*diameter**2/12))]:uf(light,name,value)
 ui(light,'rays',rays);ui(light,'shadows',1);ui(light,'curvedWater',curve);uf(light,'waveAmplitude',amp);bind(light,'terrainHeight',heighttex,6);bind(light,'shadowMap',sd,0)
 draw(0,0,rays*rays)
 gl('Disable',None,[u])(0x0BE2);gl('Enable',None,[u])(0x0B71)
 assert geterr()==0
def water_tiles(pr,amp=1,error=1.25,maximum=40):
 count=0
 curvature=(.027*(5.6**2+2.5**2)+.019*(3.7**2+7.4**2)+.010*(9.8**2+4.3**2)+.008*(4.2**2+10.9**2))*amp*16
 focal=650/(2*math.tan(.87/2))
 uf(pr,'patchSize',4);uf(pr,'radius',.62)
 for x,z,pts in sorted(patches,key=lambda p:np.linalg.norm(np.array([p[0]+2,.15,p[1]+2])-eye)):
  if np.min(pts)>.15+.064*amp+.06:continue
  dist=np.linalg.norm(np.array([x+2,.15,z+2])-eye)
  near=max(1,dist-math.hypot(2,.064*amp,2))
  n=max(8,min(maximum,math.ceil(math.sqrt(curvature*.62**2*focal/(near*error))/4)*4))
  ui(pr,'n',n);uv(pr,'origin',[x,z],2);inst(5,0,4,n*n);count+=n*n
 return count
def render_frame(caustics,underwater=1,t=0,inspect=0,waves=1,tint=1,curve=1,amp=1,only_water=False,reflection_on=1,distortion=.20):
 if caustics or waves:render_light(t,curve=curve,amp=amp)
 if inspect:
  start(0,900,650,True)
  count=render(terrain,vp,4,0,64,1,caustics,waves,tint,curve,t,amp)
  wc=0
 else:
  start(ufbo,900,650,True)
  count=0 if only_water else render(terrain,vp,4,0,64,1,caustics,waves,tint,curve,t,amp)
  start(0,900,650,False)
  gl('Disable',None,[u])(0x0B71)
  use(copyScene);bind(copyScene,'sceneColor',uc,3);draw(4,0,3)
  gl('Enable',None,[u])(0x0B71)
  pr=waterSplat if curve else water
  use(pr);um(pr,'vp',vp);um(pr,'inverseVP',np.linalg.inv(vp))
  uf(pr,'waterline',.15);uv(pr,'viewport',[900,650],2);uv(pr,'eye',eye,3);uv(pr,'sun',sun,3)
  ui(pr,'reflection',reflection_on);ui(pr,'underwater',underwater);ui(pr,'waterTint',tint);ui(pr,'curvedWater',curve)
  uf(pr,'waveAmplitude',amp);uf(pr,'refractionAmount',distortion);uf(pr,'time',t)
  bind(pr,'reflectionTex',rc,2);bind(pr,'sceneColor',uc,3);bind(pr,'sceneDepth',ud,4)
  if curve:wc=water_tiles(pr,amp)
  else:draw(4,0,6);wc=0
 finish()
 assert geterr()==0
 return count,wc
start(sf,768,768,False);render(shadow,lightvp,4,0,64);finish()
start(rf,630,455,True);render(terrain,vp@reflection,4,1,64);finish()




for name,caust,under,t,inspect,waves,tint,curve,amp,only in [
 ('flat',1,1,0,0,1,1,0,1,False),('splatted',1,1,0,0,1,1,1,1,False),
 ('splatted-animated',1,1,1.5,0,1,1,1,1,False),('splatted-big-waves',1,1,0,0,1,1,1,3,False),
 ('ground-lit',1,1,0,1,1,1,1,1,False),
 ('water-only-flat',0,0,0,0,0,0,1,0,True),('water-only-wavy',0,0,0,0,0,0,1,3,True),
 ('water-only-animated',0,0,1.5,0,0,0,1,3,True)]:
 count,wc=render_frame(caust,under,t,inspect,waves,tint,curve,amp,only)
 samples=[]
 for _ in range(3):
  before=time.perf_counter();render_frame(caust,under,t,inspect,waves,tint,curve,amp,only);samples.append((time.perf_counter()-before)*1000)
 print(name,'terrain splats',count,'water splats',wc,'median ms',round(statistics.median(samples),2),flush=True)
 snap(os.path.join(tempfile.gettempdir(),'splatted-'+name+'.png'))
def img(name):
 return np.asarray(Image.open(os.path.join(tempfile.gettempdir(),'splatted-'+name+'.png'))).astype(np.int16)[:,:,:3]
base=img('flat');splatted=img('splatted');animated=img('splatted-animated')
flat=img('water-only-flat');wavy=img('water-only-wavy');wavy2=img('water-only-animated')
counts=tuple(int(np.sum(a>5)) for a in [np.abs(base-splatted).mean(axis=2),np.abs(splatted-animated).mean(axis=2),np.abs(flat-wavy).mean(axis=2),np.abs(wavy-wavy2).mean(axis=2)])
assert min(counts)>1000,counts
print('Different pixels: flat vs splatted, moving scene, flat silhouette vs waves, animated isolated water:',counts)
# Isolate actual geometry: constant-color fragment shader, no reflection or normal lighting.
# Use the identical patch domain and fixed sampling for both wave phases, including amplitude zero.
solid=program(source('waveField')+source('waterSplatVS'),"out vec4 color;void main(){color=vec4(1.,1.,1.,1.);}")
def silhouette(amp,t):
 start(0,900,650,False);use(solid);um(solid,'vp',vp)
 uf(solid,'patchSize',4);uf(solid,'radius',.62);uf(solid,'waterline',.15)
 uf(solid,'waveAmplitude',amp);uf(solid,'time',t);ui(solid,'n',40)
 for x,z,pts in patches:
  uv(solid,'origin',[x,z],2);inst(5,0,4,40*40)
 finish()
 arr=np.empty((650,900,4),dtype=np.uint8)
 gl('ReadPixels',None,[i,i,i,i,u,u,p])(0,0,900,650,0x1908,0x1401,arr.ctypes.data)
 return np.all(arr[:,:,:3]>250,axis=2)
m0=silhouette(0,0);m1=silhouette(3,0);m2=silhouette(3,1.5)
displaced=int(np.sum(m0!=m1));moving=int(np.sum(m1!=m2))
assert displaced>100 and moving>100,(displaced,moving)
print('Geometry-only silhouette pixels changed by wave amplitude and time:',displaced,moving)
