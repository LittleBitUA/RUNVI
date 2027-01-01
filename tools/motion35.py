"""Offline pose processor for RUNVI. All vectors are metres, quaternions xyzw.
The motion source contains only model-local transformations and 0.34.6 motions.
No external scene plugin or game log is needed for rebuilding.
"""
from pathlib import Path
import json,csv,sys,hashlib,os
from concurrent.futures import ProcessPoolExecutor
import numpy as np
from scipy.spatial.transform import Rotation as Rot
from scipy.ndimage import gaussian_filter1d as gaussian
import build_native as b
home=Path(__file__).resolve().parents[1]
with np.load(home/'assets/motion_source.npz') as z:src=dict(z)
keys=list(src['keys']);links=src['links'].tolist();hashes=src['hashes'].tolist();models=src['models'].tolist()
parent={i:p for p,i in links}
foot=[4,5,6,7,10,11,12,13]
palm=[list(range(25,45)),list(range(54,74))]
wall=['wallfront','wallside','wallleg','wallgainer','rayden','palmside','palm','palmblansh','doublewall','wallback','wallfull','wall720','wallroll','steep','wallflash','wallpike']
# clip phase, leading approach distance in metres, metres per phase, takeoff vz, supporting hand(s)
rail={'monkey':(.397,-.355,3.1,4.25,'lr'),'monkeygainer':(.267,-.344,4.35,5.68,'lr'),
      'speed':(.405,-.203,3.5,4.1,'r'),'reverse':(.426,.208,3.85,4.7,'l'),'dash':(.519,.156,3.42,4.30,'lr')}
def unit(x):return x/np.maximum(np.linalg.norm(x,axis=-1,keepdims=True),1e-10)
def trans(x):return x.swapaxes(-1,-2)
def rot(q):return Rot.from_quat(q.reshape(-1,4)).as_matrix().reshape(*q.shape[:-1],3,3)
def quat(r):return Rot.from_matrix(r.reshape(-1,3,3)).as_quat().reshape(*r.shape[:-2],4)
def act(R,v):return (R@v[...,None])[...,0]
def hemi(q):
 s=np.where((q[:-1]*q[1:]).sum(axis=-1)<0,-1,1)
 return q*np.concatenate((np.ones_like(s[:1]),np.cumprod(s,axis=0)))[...,None]
def blend(q,r,w):
 r=r*np.where((q*r).sum(axis=-1,keepdims=True)<0,-1,1)
 return unit(q+(r-q)*w)
def mat(v):return Rot.from_rotvec(v).as_matrix()
def xyz(a,b,c):return np.stack(np.broadcast_arrays(a,b,c),axis=-1)
def ease(t,a,b):
 v=np.clip((t-a)/(b-a),0,1);return v*v*(3-2*v)
def window(t,a,b,c,d):return ease(t,a,b)*(1-ease(t,c,d))
def axis(v,d):return mat(unit(v)*np.asarray(d)[...,None]*(np.pi/180))
def aim(a,b):
 a=unit(a);b=unit(b)
 v=np.cross(a,b);w=1+(a*b).sum(-1)
 res=unit(np.column_stack((v,w)));i=w<1e-7
 if np.any(i):
  ax=np.eye(3)[abs(a[i]).argmin(1)];res[i]=np.column_stack((unit(np.cross(a[i],ax)),np.zeros(i.sum())))
 return rot(res)
def at(q,u):
 i=np.clip(u*(len(q)-1),0,len(q)-1);n=i.astype(int)
 return blend(q[n],q[np.minimum(n+1,len(q)-1)],(i-n)[...,None,None])
class Skel:
 def __init__(self,j,c):
  self.j=j;self.c=c;self.key=f'{j}_{c}';self.meta=f'{j}_'
  self.q=hemi(src[self.key]);self.root=src['origin'+self.key].copy()
  self.off=src[self.meta+'offsets'];self.base=src[self.meta+'base'];self.t=np.linspace(0.,1.,len(self.q))
  self.zero=self.root[0].copy();self.update()
 def update(self):
  self.M=rot(self.q);self.P=np.empty((*self.q.shape[:2],3));self.P[:,0]=self.root
  for a,k in links:
   self.M[:,k]=self.M[:,a]@self.M[:,k];self.P[:,k]=self.P[:,a]+self.M[:,a]@self.off[k]
 def world(self,i,m,w):
  r=quat(trans(self.M[:,parent[i]])@m) if i else quat(m)
  self.q[:,i]=blend(self.q[:,i],r,w[:,None]);self.update()
 def twist(self,i,vec,d):
  ref=act(self.M[:,0],self.M[0,0].T@np.array(vec,dtype=float))
  self.world(i,axis(ref,d)@self.M[:,i],np.ones(len(d)))
 def two(self,i,target,pole,w):
  P=self.P;v=target-P[:,i];u=unit(v);a,b0=[np.linalg.norm(self.off[k]) for k in [i+1,i+2]]
  length=np.clip(np.linalg.norm(v,axis=1),abs(a-b0)+.004,a+b0-.002)
  u2=unit(pole-(pole*u).sum(-1)[:,None]*u)
  d=(a*a+length*length-b0*b0)/(2*length)
  mid=u*d[:,None]+u2*np.sqrt(np.maximum(0,a*a-d*d))[:,None]
  m=aim(P[:,i+1]-P[:,i],mid)@self.M[:,i]
  h=aim(P[:,i+2]-P[:,i+1],u*length[:,None]-mid)@self.M[:,i+1]
  self.q[:,i]=blend(self.q[:,i],quat(trans(self.M[:,parent[i]])@m),w[:,None])
  self.q[:,i+1]=blend(self.q[:,i+1],quat(trans(m)@h),w[:,None])
  self.update()
 def flex(self,i,degrees):
  v=self.P[:,i]-self.P[:,i-1];d=self.P[:,i+1]-self.P[:,i]
  ax=unit(np.cross(v,d))
  self.world(i,axis(ax,degrees)@self.M[:,i],np.ones_like(self.t))
 def pose(self):
  t=self.t;c=self.c;j=self.j
  if c in ('cork','gainer','gainerfull','superman','front','back','sideright','sideleft','pike','flash','layout','backfull','back720','doubleback','fullback','blansh','frog','inside','inward','droptuck','front540','overbah','tsuka'):
   # Extend the set, then accelerate the tuck. Complete recovery before the physical handoff.
   drag={'superman':.048,'cork':.027,'front':.017,'back':.022,'gainer':.024,'sideright':.032,'sideleft':.032}.get(c,.012)
   u=t-drag*window(t,.15,.40,.63,.84)
   self.q=at(self.q,u)
   self.root=np.stack([np.interp(u,t,a) for a in self.root.T],1)
   self.update()
   side=-1 if c in ('sideleft','inward','front','flash','backfull') else 1
   lead=window(t,.028,.13,.16,.34);release=window(t,.58,.74,.755,.852)
   self.twist(1,[0,0,1],side*(7*lead-4*release))
   self.twist(17,[0,0,1],side*(-6*lead+4*release))
   if c in ('cork','gainer','frog','gainerfull'):
    # Leading foot attacks first. Trail leg folds before the body opens.
    kick=window(t,.07,.22,.27,.46)
    self.twist(2,[1,0,0],(27 if c=='cork' else 13)*kick)
    self.twist(8,[1,0,0],-13*kick)
    self.twist(17,[0,0,1],-12*window(t,.04,.26,.31,.53))
    if c=='cork':
     self.flex(9,43*window(t,.18,.37,.48,.686))
     self.flex(3,16*window(t,.36,.48,.53,.71))
     self.twist(23,[0,1,0],-13*window(t,.12,.25,.31,.53))
  if c=='bomb':
   # Body-to-water clearance is measured to the bottom of the tucked rig.
   low=self.P[:,1:,2].min(1)
   tuck=window(t,.44,.787,.85,.985)
   self.root[:,2]-=tuck*np.maximum(0,gaussian(low,1.65)-.03)
   self.update()
  if c in ('flick','roundat','doubleback','backroll'):
   # Load, plant and exit share a bent-knee pose. Blend in local space to
   # keep parent-child lengths fixed. Do not skip the first movement frame.
   a=at(src[str(j)+'_flick'],np.array(.85))
   m=at(src[str(j)+'_doubleback'],np.array(.055))
   common=blend(a,m,.43)
   if c in ('roundat','flick'):
    e=window(t,.705,.83,.881,1.)
    self.q=blend(self.q,common,(.91*e)[:,None,None])
   if c in ('flick','doubleback'):
    e=window(t,0,.065,.091,.212)
    self.q=blend(self.q,common,(.90*e)[:,None,None])
   if c=='backroll':
    # The first roll frame already carries the impact.
    a=at(src[str(j)+'_doubleback'],np.array(.885))
    self.q=blend(self.q,a,(.81*(1-ease(t,.008,.137)))[:,None,None])
   self.update()
  if c=='roll':
   w=window(t,.22,.385,.51,.69)
   self.twist(0,[0,1,0],23*w)
   self.twist(17,[0,1,0],-16*w)
   # Tuck the chin across the leading shoulder. Orient toward the pelvis.
   a=47;v=self.P[:,50]-self.P[:,a];toward=unit(self.P[:,1]-self.P[:,a])
   self.world(a,aim(v,unit(v)*.60+toward*.46)@self.M[:,a],w)
  if c=='accuracy':
   self.twist(17,[1,0,0],-6*window(t,.005,.103,.135,.316))
   self.twist(23,[0,1,0],-11*window(t,.57,.71,.765,.92))
   self.twist(52,[0,1,0],11*window(t,.57,.71,.765,.92))
  if c in rail or c in ('handstand','roundat','palmdrop'):self.contacts()
  if c in wall:self.wallstep()
  self.finish()
 def contacts(self):
  t=self.t;c=self.c;j=self.j;n=len(t);o=np.zeros_like(t)
  yaw=o;Y=o;Z=o;bound=0.;targets={}
  if c in rail:
   phase,off,slope,vz,arms=rail[c]
   h=(t-.079)*(2*vz/9.81-.012)/(.866-.079)
   Y=off+slope*(t-phase);Z=vz*h-4.905*h*h;bound=.95
   for side in arms:
    sign=1 if side=='r' else -1
    x=(.19 if c=='reverse' else .205*sign)
    mid=phase+(.004*sign if len(arms)>1 else 0)
    span=.032 if c=='monkeygainer' else .05
    targets[side]=(x,.076,mid-span,mid+span,.121 if c=='monkeygainer' else .164)
   if c=='monkeygainer':
    # Reach forward before the backswing lifts the chest off the bar.
    self.twist(0,[1,0,0],-31*window(t,.04,.225,.29,.427))
  elif c=='roundat':
   yaw=np.pi*ease(t,.27,.64)
   Y=(2.58 if j==1 else 2.36)*(.86*ease(t,.222,.701)+.14*ease(t,.069,.815))
   targets={'l':(-.044,1.16 if j==1 else 1.085,.405,.491,.093),
            'r':(-.173,1.688 if j==1 else 1.54,.46,.54,.108)}
  elif c=='palmdrop':
   targets={'l':(-.202,.338,.188,.265,.10),'r':(.202,.338,.198,.27,.11)}
  else:
   targets={'l':(-.19,.175,.246,.736,.13),'r':(.19,.175,.246,.736,.13)}
  R=mat(xyz(o,o,yaw)); inv=trans(R);D={}
  for side,(x,y,f,g,span) in targets.items():
   i=23 if side=='l' else 52
   D[i]=(act(inv,xyz(x,y-Y,bound+.055-Z)),window(t,f-span,f,g,g+span))
  # Move the pelvis only as far as needed for both analytic chains to reach.
  # Contact is solved in the world frame, then converted back into joint space.
  xy=0
  for i,(p,w) in D.items():
   xy=xy+(p-self.P[:,i])[:,:2]*w[:,None]
  xy=xy/np.maximum(1,sum(v[1] for v in D.values()))[:,None]
  if c=='roundat':self.root[:,:2]+=gaussian(xy*.46,1.45,axis=0)
  if c=='handstand':self.root[:,:2]+=gaussian(xy*.90,2.1,axis=0)
  self.update();steps=[]
  if c=='handstand':
   tilt=self.P[:,52]-self.P[:,23]
   correction=np.arctan2(tilt[:,2],tilt[:,0])
   self.world(0,mat(xyz(o,correction*window(t,.16,.247,.73,.82),o))@self.M[:,0],np.ones_like(t))
  for i,(p,w) in D.items():
   reach=np.linalg.norm(self.off[i+1])+np.linalg.norm(self.off[i+2])-(.003 if c=='handstand' else .012)
   v=p-self.P[:,i];ext=np.sqrt(np.maximum(.03,reach*reach-(v[:,:2]**2).sum(1)))
   # In an inverted hold the load is on near-straight arms.
   error=v[:,2]+ext
   steps.append((error if c=='handstand' else np.minimum(0,error))*w)
  dz=gaussian(np.min(steps,0),1.65 if c not in rail else 2.0)
  self.root[:,2]+=dz
  self.update()
  for i,(p,w) in D.items():
   sign=-1 if i==23 else 1
   direction=xyz(sign*.52,-1.,.05)
   if c=='roundat':direction=act(inv,xyz(sign*.45,-1.,.10))
   if c=='reverse':direction=xyz(.96,-.3,.37)
   self.two(i,p,direction,w)
   # Present the palm rather than stabbing the support with downward fingers.
   v=self.P[:,i+13]-self.P[:,i+2]
   target=act(inv,xyz(.14*sign,1.,-.26))
   if c=='palmdrop':target=xyz(.78*sign,.5,-.25)
   if c=='roundat':target=act(inv,xyz(-1.,sign*-.22,-.28))
   if c=='reverse':target=xyz(1.,-.05,-.29)
   mid=int(round(np.average(np.arange(len(t)),weights=w**3)))
   grip=(R@aim(v,target)@self.M[:,i+2])[mid]
   neutral=self.q[:,i+2].copy()
   self.world(i+2,inv@grip,w)
   if c in ('roundat','reverse'):
    # Transport a single local palm orientation onto the approach and
    # release. Crossing the antipode must not force a 360 degree wrist spin.
    hold=self.q[mid,i+2]
    anchor=neutral[mid]
    target=hold*np.sign(np.dot(anchor,hold))
    mix=window(t,max(0,f-.17),f,g,min(1,g+.16))
    self.q[:,i+2]=unit(neutral*(1-mix[:,None])+target*mix[:,None]);self.update()
  if c in rail:
   # Clear the leading edge before crossing it. Keep the ankle twist in
   # character space and solve the knee in its original plane of flexion.
   for i in (2,8):
    a=self.P[:,i+2].copy()
    edge=self.P[:,i+2:i+6,1]+Y[:,None]
    low=self.P[:,i+2:i+6,2].min(1)+Z
    factor=window(t,.095,.212,.625,.766)
    k=ease(edge.max(1),-.46,-.13)*(1-ease(edge.min(1),.56,.82))
    if c=='monkeygainer':k=np.maximum(k,window(t,.17,.276,.403,.487))
    if c=='reverse':k=np.maximum(k,window(t,.15,.27,.535,.689))
    up=np.maximum(0,(1.298 if c=='monkeygainer' else (1.16 if c=='dash' else 1.095))-low)*k*factor
    up=gaussian(up,1.42)
    side=-1 if i==2 else 1
    a[:,2]+=up
    # Preserve the original knee direction far from the obstacle.
    d=unit(self.P[:,i+2]-self.P[:,i])
    v=self.P[:,i+1]-self.P[:,i]
    pole=unit(v-d*np.sum(d*v,axis=1)[:,None])
    if c=='reverse':
     pole=unit(pole+xyz(.28*side,.05,.48))
    orient=self.M[:,i+2].copy()
    self.two(i,a,pole,ease(up,0,.05))
    self.world(i+2,orient,ease(up,0,.25)*.69)
 def wallstep(self):
  t=self.t;c=self.c
  if c in ('palm','palmblansh','palmside','steep'):return
  # Shift the knee back, rotate each sole toward the wall and limit the toes.
  for i in (2,8):
   k=i+2;v=self.P[:,k+1]-self.P[:,k];side=1 if i==8 else -1
   w=window(t,.013,.087,.206,.326)
   self.world(k,aim(v,xyz(.16*side,.39,1.))@self.M[:,k],.80*w)
   high=np.max(self.P[:,k:k+4,1],axis=1)-self.P[:,k,1]
   target=self.P[:,k].copy()
   a=.124 if i==8 else .187
   wt=window(t,a-.075,a-.021,a+.015,a+.09)
   if c=='wallleg' and i==2:wt*=0
   target[:,1]=np.minimum(.682-high,target[:,1]+(.682-high-target[:,1])*wt)
   self.two(i,target,xyz(.57*side,.93,.38),w)
 def finish(self):
  t=self.t;c=self.c
  # Smooth in the continuous quaternion hemisphere. Quench short 1-frame spikes
  # without integrating rotation through the short path on a full flip.
  sigma=1.05 if c in rail or c in wall or c in ('roundat','handstand','palmdrop','roll','flyroll') else .68
  s=hemi(self.q);q=unit(gaussian(s,sigma,axis=0,mode='nearest'))
  q[:,0]=unit(gaussian(s[:,0],.60,axis=0,mode='nearest'))
  if c in rail or c in ('roundat','handstand','palmdrop'):
   for i in (23,24,25,52,53,54):
    q[:,i]=unit(gaussian(s[:,i],2.48 if i in (25,54) else 1.69,axis=0,mode='nearest'))
  if c in wall:
   for i in [4,10]:q[:,i]=unit(gaussian(s[:,i],1.55,axis=0,mode='nearest'))
  if c=='monkeygainer':
   q[:,2:14]=unit(gaussian(s[:,2:14],1.82,axis=0,mode='nearest'))
  self.q=hemi(q);self.q[[0,-1]]=s[[0,-1]]
  self.root=gaussian(self.root,.75,axis=0,mode='nearest')
  self.update()
  p=self.P
  if c in ('roundat','flick','roll','backroll','handstand'):
   low=p[:,1:,2].min(1)
   if c=='roll':
    low=np.minimum(low,p[:,50,2]-.124)
    low=np.minimum(low,np.min(p[:,[23,52],2],axis=1)-.042)
   if c in ('roundat','handstand'):
    low=np.minimum(low,np.min(p[:,[25,54],2],axis=1)-.046)
    for side in (0,1):
     wait=(.365,.408,.491,.537) if side==0 else (.421,.46,.54,.583)
     if c=='handstand':wait=(.201,.256,.719,.78)
     lift=.099*(1-window(t,*wait))
     low=np.minimum(low,p[:,palm[side],2].min(1)-lift)
   change=-low
   self.root[:,2]+=np.maximum(change-.003,gaussian(change,1.1))
  elif c=='palmdrop':
   self.root[:,2]+=np.maximum(0,.002-p[:,1:,2].min(1))*(1-ease(t,.258,.37))
  elif c!='bomb':
   low=p[:,1:,2].min(1)
   lift=1-ease(t,.108,.20) if c not in wall else 1-ease(t,.018,.054)
   weight=np.maximum(lift,ease(t,.762,.837))
   self.root[:,2]-=weight*np.clip(low,-.065,.115)
  if c in wall:
   depth=p[:,foot,1].max(1)-.685
   excess=np.maximum(0,depth)*window(t,.005,.056,.237,.33)
   self.root[:,1]-=np.maximum(excess-.006,gaussian(excess,1.35))
  if c in rail:
   bound=.95
   phase,off,slope,vz,arms=rail[c]
   h=(t-.079)*(2*vz/9.81-.012)/.787
   Y=off+slope*(t-phase);Z=vz*h-4.905*h*h
   hnd=p[:,palm[0]+palm[1],:]
   under=np.maximum(0,bound-hnd[:,:,2]-Z[:,None])
   overlap=ease(hnd[:,:,1]+Y[:,None],-.09,.005)*(1-ease(hnd[:,:,1]+Y[:,None],.52,.65))
   dy=(under*overlap).max(1)*window(t,.105,.195,.615,.741)
   self.root[:,2]+=np.maximum(dy-.005,gaussian(dy,1.3))
   if c=='monkeygainer':
    # Delay the toe crossing until the hands have released.
    self.root[:,1]-=.098*window(t,.263,.327,.35,.463)
    self.root[:,2]+=.066*window(t,.276,.329,.35,.428)
   if c=='dash':self.root[:,2]+=.044*window(t,.142,.242,.29,.381)
  if c!='backroll':self.root[0]=self.zero
  self.root[-1]=self.zero;self.update()
 def encode(self):
  dic='rv78_'+models[self.j-1]+'_'+self.c
  tracks=[]
  for i,h in enumerate(hashes):
   v=hemi(self.q[:,i]);pos=np.where(v[:,3:]<0,-v,v)
   signed=(i==0 or np.any((pos[:-1]*pos[1:]).sum(1)<0))
   tracks.append({'kind':'boneRotation','bone':int(h,16),'keyframes':v.tolist(),'signed_quaternion':bool(signed)})
  tracks.append({'kind':'boneTranslation','bone':int(hashes[0],16),'keyframes':(self.root+self.base).tolist()})
  spec={'dict':dic,'fps':60,'clips':[{'name':self.c,'root_space':'native','frames':len(self.q),'tracks':tracks}]}
  blob,_,_=b.compile_spec(spec,bucket_count=11)
  poses=b.unpack_anim(blob,allow_translation=True)
  assert len(poses)==len(self.q)
  self.q=hemi(np.array([[v[k] for k in hashes] for v in poses]))
  anim=b.inspect_bytes(blob)['clips'][0]['anims'][0]
  tid,=[i for i,h in enumerate(anim['tracks']) if h['kind']==b.TRACKS['boneTranslation'][0]]
  positions=[]
  for bi,block in enumerate(anim['blocks']):
   vs=[None]*3
   for ch in block['channels']:
    if ch['item']>>2!=tid:continue
    i=ch['item']&3
    if ch['kind']==0:vs=[[v]*block['frames'] for v in ch['xyz']]
    elif ch['kind']==2:vs[i]=[ch['value']]*block['frames']
    elif ch['kind']==4:vs[i]=ch['values']
   for i in range(int(bi>0),block['frames']):positions.append([v[i] for v in vs])
  assert np.max(abs(np.array(positions)-self.base-self.root))<.001
  self.root=np.array(positions)-self.base;self.update()
  assert np.isfinite(self.P).all()
  assert max(np.max(np.abs(np.linalg.norm(self.P[:,a]-self.P[:,i],axis=-1)-np.linalg.norm(self.off[i]))) for a,i in links)<.000001
  path=home/'mods/stream/addon'/(dic+'.zcd')
  path.write_bytes(blob)
  return dict(model=models[self.j-1],clip=self.c,file=path.name,frames=len(self.t),tracks=78,translation_tracks=1,sha256=hashlib.sha256(blob).hexdigest())
def make(k):
 v=Skel(int(k[0]),k[2:]);v.pose();m=v.encode()
 return (m,v.P,v.q)
def build():
 out=home/'reports';out.mkdir(exist_ok=True)
 names=[k for k in src if k[0] in '12' and not k.endswith(('_base','_offsets'))]
 assert len(names)==108
 with ProcessPoolExecutor(max_workers=4) as pool:results=list(pool.map(make,names))
 files=[];joints={};local={};rows=[];fixture=[]
 for k,(m,p,q) in zip(names,results):
  files.append(m);joints[k]=p;local[k]=q
  step=np.rad2deg(2*np.arccos(np.clip(abs((q[:-1]*q[1:]).sum(2)),0,1)))
  for i,x in enumerate(p):
   vals=[m['model'],m['clip'],i,round(i/(len(p)-1),6),round(x[50,2],5),round(x[foot,2].min(),5),round(x[palm[0],2].min(),5),round(x[palm[1],2].min(),5),round(step[i-1].max(),3) if i else 0,keys[step[i-1].argmax()] if i else '-']
   rows.append(vals)
 with open(out/'frames.csv','w') as fp:
  w=csv.writer(fp);w.writerow(['model','clip','frame','phase','head_z','foot_min_z','left_hand_min_z','right_hand_min_z','peak_step_deg','bone']);w.writerows(rows)
 assert len(rows)==8054
 (out/'manifest.json').write_text(json.dumps({'version':'0.35.0','fps':60,'files':files},indent=2))
 with open(home/'tests/decoded_actual_landmarks.lua','w') as fp:
  fp.write('return {\n')
  for j in [1,2]:
   fp.write('[%d]={\n'%j)
   for k,p in joints.items():
    if not k.startswith(str(j)+'_'):continue
    fp.write(k[2:]+'={\n')
    for x in p:
     fp.write('{'+','.join('skel_'+keys[i]+'={%.7f,%.7f,%.7f}'%tuple(x[i]-[0,0,.9]) for i in [1,50,52,53,54,23,24,25,8,9,10,2,3,4,5,11])+'},\n')
    fp.write('},\n')
   fp.write('},\n')
  fp.write('}\n')
 if os.getenv('RUNVI_MEASURE_DIR'):
  md=Path(os.environ['RUNVI_MEASURE_DIR'])
  np.savez_compressed(md/'local.npz',**local);np.savez_compressed(md/'joints.npz',**joints)
 print('Built and decoded',len(files),'clips,',len(rows),'frames')
if __name__=='__main__':build()
