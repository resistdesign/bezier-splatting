import ctypes as C, re, math, numpy as np
from PIL import Image
s=open('Bezier-Splat-Lab.html').read()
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
def source(name):return re.search(r'const '+name+r'=(?:surfaceHeader\+)?`(.*?)`;',s,re.S).group(1)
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
terrain=program(source('terrainVS'),source('surfaceHeader')+source('terrainFS')); shadow=program(source('terrainVS'),source('surfaceHeader')+source('shadowFS')); sky=program(source('fullscreenVS'),source('skyFS')); water=program(source('waterVS'),source('waterFS'))
print('All 4 shader programs compiled and linked.')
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
sf,sd,sc=fbo(768,768,False);rf,rd,rc=fbo(630,455)
ground=tex(128,128,0x8058,0x1908,0x1401,np.random.default_rng(1).integers(60,180,(128,128,4),dtype=np.uint8))
sun=norm(np.array([-.65,.75,-.42]));eye=np.array([math.sin(.8)*math.cos(.57)*37,math.sin(.57)*37+1,math.cos(.8)*math.cos(.57)*37]);vp=persp(900,650)@look(eye,np.array([0,.1,0]))
lightvp=np.array([[.05,0,0,0],[0,.05,0,0],[0,0,-2/64,-66/64],[0,0,0,1]])@look(sun*32,np.zeros(3))
def start(target,w,h,background):
 gl('BindFramebuffer',None,[u,u])(0x8D40,target);gl('Viewport',None,[i,i,i,i])(0,0,w,h);gl('ClearColor',None,[flt]*4)(.63,.74,.76,1);gl('Clear',None,[u])(0x4100)
 if background:
  gl('Disable',None,[u])(0x0B71);use(sky);draw(4,0,3);gl('Enable',None,[u])(0x0B71)
def render(pr,matrix,mode=0,clip=0,res=32):
 use(pr);um(pr,'vp',matrix);um(pr,'lightVP',lightvp);ui(pr,'mode',mode);ui(pr,'clipWater',clip);uf(pr,'waterline',.15);uf(pr,'patchSize',4);uf(pr,'radius',.25 if mode==2 else .95);ui(pr,'n',res)
 if pr==terrain:
  ui(pr,'shadows',1);ui(pr,'wire',0);uv(pr,'sun',sun,3);uv(pr,'eye',eye,3);bind(pr,'shadowMap',sd,0);bind(pr,'groundMap',ground,1)
 for x,z,pts in patches:
  uv(pr,'origin',[x,z],2);uv(pr,'heights[0]',pts,4)
  if mode==1:draw(4,0,res*res*6)
  else:inst(5,0,4,res*res)
 assert geterr()==0,'render GL error'
def snap(name):
 arr=np.empty((650,900,4),dtype=np.uint8);gl('ReadPixels',None,[i,i,i,i,u,u,p])(0,0,900,650,0x1908,0x1401,arr.ctypes.data);Image.fromarray(arr[::-1]).save(name);print(name,'unique colors',len(np.unique(arr.reshape(-1,4),axis=0)))

import time, statistics
finish=gl('Finish',None,[])
reflection=np.diag([1.,-1.,1.,1.]);reflection[1,3]=.3
def render_frame(mode,res,full):
 if full:
  start(rf,630,455,True);render(terrain,vp@reflection,mode,1,res)
 start(0,900,650,True);render(terrain,vp,mode,0,res)
 if full:
  use(water);um(water,'vp',vp);uf(water,'waterline',.15);uv(water,'viewport',[900,650],2);uv(water,'eye',eye,3);uv(water,'sun',sun,3);ui(water,'reflection',1);uf(water,'time',0);bind(water,'reflectionTex',rc,2);draw(4,0,6)
 finish()
 assert geterr()==0
for res in [16,32,64]:
 for full in [False,True]:
  results={0:[],1:[]}
  for mode in [0,1]:
   start(sf,768,768,False);render(shadow,lightvp,mode,0,max(res,24));finish()
   render_frame(mode,res,full)
  for rep in range(6):
   for mode in ([0,1] if rep%2==0 else [1,0]):
    t=time.perf_counter();render_frame(mode,res,full);results[mode].append((time.perf_counter()-t)*1000)
  print(res,'full' if full else 'main-only', {k:round(statistics.median(v),2) for k,v in results.items()},flush=True)
