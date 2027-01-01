#!/usr/bin/env python3
"""RUNVI native 78-track compiler (observed Tequila basis). Selected clips use derived CMU curves.
Input: read-only calibration captured on user's ped. Output: model-scoped ZCDs.
No game assets or Surfnida pose/curve data are embedded. Stdlib + MIT VISE writer.
"""
import argparse, collections, csv, hashlib, json, math, pathlib, re, sys, statistics
ROOT=pathlib.Path(__file__).resolve().parents[1]
sys.path.insert(0,str(ROOT/'sdk'))
from zcd_write import compile_spec, joaat, TRACKS
from zcd_inspect import inspect_bytes
MAP=json.loads((ROOT/'assets/bone_map.json').read_text())
HASH={r['name']:r['hash'] for r in MAP}
NAME={r['hash']:r['name'] for r in MAP}
ROOT_HASH=HASH['skel_root']
IDENT=(0.,0.,0.,1.)
def add(a,b):return tuple(x+y for x,y in zip(a,b))
def sub(a,b):return tuple(x-y for x,y in zip(a,b))
def mul(a,s):return tuple(x*s for x in a)
def dot(a,b):return sum(x*y for x,y in zip(a,b))
def norm(a):return math.sqrt(dot(a,a))
def unit(a):
 n=norm(a)
 if n<1e-9:raise ValueError('degenerate vector')
 return mul(a,1/n)
def cross(a,b):return (a[1]*b[2]-a[2]*b[1],a[2]*b[0]-a[0]*b[2],a[0]*b[1]-a[1]*b[0])
def qmul(a,b):
 x,y,z,w=a;X,Y,Z,W=b
 return (w*X+x*W+y*Z-z*Y,w*Y-x*Z+y*W+z*X,w*Z+x*Y-y*X+z*W,w*W-x*X-y*Y-z*Z)
def inv(q):return (-q[0],-q[1],-q[2],q[3])
def rot(q,v):return qmul(qmul(q,(*v,0)),inv(q))[:3]
def ax(v,d):
 v=unit(v); t=math.radians(d)/2
 return (*mul(v,math.sin(t)),math.cos(t))
X=(1.,0.,0.);Y=(0.,1.,0.);Z=(0.,0.,1.);DOWN=(0.,0.,-1.)
def euler(v):
 x,y,z=map(math.degrees,v)
 return qmul(qmul(ax(Z,z),ax(X,x)),ax(Y,y))
def alignment(a,b):
 a,b=unit(a),unit(b);d=max(-1,min(1,dot(a,b)))
 if d<-.999999:
  v=cross(a,X if abs(a[0])<.8 else Y)
  return ax(v,180)
 return unit((*cross(a,b),1+d))
def blend(a,b,t):
 if dot(a,b)<0:b=mul(b,-1)
 return unit(add(mul(a,1-t),mul(b,t)))
def ease(a,b,x):
 t=max(0,min(1,(x-a)/(b-a)));return t*t*(3-2*t)
def angle(a,b):return math.degrees(2*math.acos(min(1,max(0,abs(dot(unit(a),unit(b)))))))
def vec(s):
 a=tuple(float(x) for x in s.split(','))
 if len(a)!=3 or any(not math.isfinite(x) for x in a): raise ValueError('invalid vector')
 return a
def read_log(path):
 # A complete snapshot has 78 unique hashes, complete BEGIN and END and index mapping.
 frames={};ended=set()
 for line in path.read_text(encoding='utf-8-sig',errors='replace').splitlines():
  if 'RUNVI78|' not in line:continue
  t=line.split('RUNVI78|',1)[1].split('|')
  if t[0]=='BEGIN' and len(t)==6:
   _,sid,n,mod,stage,ent=t; key=(sid,n)
   if not re.fullmatch('[0-9a-f]{16}',mod):continue
   frames[key]={'model':mod,'stage':stage,'ent':euler(vec(ent)),'bones':{},'bad':False}
  elif t[0]=='B' and len(t)==7:
   _,sid,n,h,i,p,r=t; f=frames.get((sid,n))
   if not f:continue
   try:
    i=int(i);p=vec(p);r=vec(r)
    if h not in NAME or h in f['bones'] or i<0 or max(map(abs,r))>6.4 or norm(p)>5:raise ValueError('invalid bone')
    f['bones'][h]={'index':i,'p':rot(inv(f['ent']),p),'q':unit(qmul(inv(f['ent']),euler(r)))}
   except ValueError:f['bad']=True
  elif t[0]=='END' and len(t)==4 and t[3]=='78':ended.add((t[1],t[2]))
 grouped=collections.defaultdict(list)
 for key,f in frames.items():
  if key in ended and not f['bad'] and set(f['bones'])==set(NAME) and len({b['index'] for b in f['bones'].values()})==78:
   grouped[f['model']].append(f)
 return grouped
def preferred(name):
 if name=='skel_root':return []
 if name=='skel_pelvis':return ['skel_root']
 # Both candidates are co-located in the actual rigs. Live 0.30.2
 # pose measurements favor the independent root parent by ~6x torso RMSE.
 if name=='skel_spine_root':return ['skel_root','skel_pelvis']
 m=re.fullmatch(r'skel_spine(\d+)',name)
 if m:return ['skel_spine_root','skel_pelvis'] if int(m[1])==0 else [f'skel_spine{int(m[1])-1}']
 m=re.fullmatch(r'skel_neck(\d+)',name)
 if m:return [f'skel_neck{int(m[1])-1}'] if int(m[1]) else [f'skel_spine{i}' for i in (6,5,4,3)]
 if name=='skel_head':return ['skel_neck2','skel_neck1','skel_neck0']
 m=re.fullmatch(r'skel_([lr])_(\w+)',name)
 if m:
  side,w=m.groups();pre='skel_'+side+'_'
  targets={'clavicle':[f'skel_spine{i}' for i in (6,5,4,3,2)],'scapula':[pre+'clavicle']+[f'skel_spine{i}' for i in (5,6,4,3)],
    'upperarm':[pre+'clavicle',pre+'scapula'],'forearm':[pre+'upperarm'],'hand':[pre+'forearm'],
    'thigh':['skel_pelvis'],'calf':[pre+'thigh'],'foot':[pre+'calf'],'toe0':[pre+'foot'],'toe10':[pre+'foot',pre+'toe0'],'toe20':[pre+'foot',pre+'toe0']}
  if w in targets:return targets[w]
  f=re.fullmatch(r'finger(\d)(\d)',w)
  if f:return [pre+f'finger{f[1]}{int(f[2])-1}'] if int(f[2]) else [pre+'hand']
 return []
def infer(frames):
 if len(frames)<8:raise ValueError('need >=8 complete snapshots, including movement')
 neutral=[f for f in frames if f['stage']=='STAND']
 if len(neutral)<2:raise ValueError('need 2 complete standing snapshots')
 ref=neutral[0]['bones'];ordered=sorted(ref,key=lambda b:ref[b]['index'])
 if ordered[0]!=ROOT_HASH:raise ValueError('root must be first; unsupported layout')
 for f in frames:
  if any(f['bones'][h]['index']!=ref[h]['index'] for h in ordered):raise ValueError('bone indices changed during capture')
 # Position invariance in candidate parent frame, not guessed bone-local Euler axes.
 # Prior candidate order is supplied by actual ped indices. A known anatomical
 # predecessor only breaks ties inside the residual tolerance. Unknown/helper
 # assignments are flagged when the observed data do not uniquely separate them.
 parent={ROOT_HASH:None};report=[]
 for k,h in enumerate(ordered[1:],1):
  opts=[]
  for p in ordered[:k]:
   offsets=[rot(inv(f['bones'][p]['q']),sub(f['bones'][h]['p'],f['bones'][p]['p'])) for f in frames]
   mean=tuple(statistics.mean(v[i] for v in offsets) for i in range(3))
   error=math.sqrt(statistics.mean(dot(sub(v,mean),sub(v,mean)) for v in offsets))
   length=norm(mean)
   if length<=.85:opts.append((error,length,p))
  if not opts:raise ValueError('no plausible parent '+NAME[h])
  opts.sort()
  best=opts[0]
  if best[0]>.012:raise ValueError(f'inconsistent hierarchy {NAME[h]}: {best[0]*1000:.1f} mm')
  # Bone placement ambiguity: prefer a physically compatible, named parent.
  plausible=[o for o in opts if o[0]<=min(.012,best[0]+.0015)]
  prefs=[HASH[n] for n in preferred(NAME[h]) if n in HASH]
  picked=next((o for p in prefs for o in plausible if o[2]==p),None)
  if not picked:
   picked=min(plausible,key=lambda o:(o[0],o[1],-ref[o[2]]['index']))
  parent[h]=picked[2]
  report.append({'bone':NAME[h],'parent':NAME[picked[2]],'rms_mm':round(picked[0]*1000,3),'candidate_count':len(plausible),'named_prior':picked[2] in prefs})
 # Confirm actual diversity in upper and lower chains, because all-idle samples
 # cannot separate plausible parents. Parent order alone isn't a proof.
 def motion(n):
  h=HASH[n];q=ref[h]['q'];return max(angle(q,f['bones'][h]['q']) for f in frames)
 for n in ['skel_r_upperarm','skel_l_upperarm','skel_r_thigh','skel_l_thigh']:
  if motion(n)<12:raise ValueError('not enough motion in '+n+'; repeat capture walking and turning')
 # Require each core limb downstream path (helper bones may be between).
 def desc(child,anc):
  h=HASH[child];target=HASH[anc]
  while h is not None:
   if h==target:return True
   h=parent[h]
  return False
 for s in ['l','r']:
  pre='skel_'+s+'_'
  for a,b in [('hand','forearm'),('forearm','upperarm'),('foot','calf'),('calf','thigh')]:
   if not desc(pre+a,pre+b):raise ValueError('invalid limb hierarchy '+pre+a+' -> '+pre+b)
 if not desc('skel_head','skel_spine_root') or not desc('skel_spine_root','skel_root'):raise ValueError('invalid torso hierarchy')
 for side in ('l','r'):
  if not desc('skel_'+side+'_thigh','skel_pelvis'):raise ValueError('invalid hip hierarchy')
 # Local reference transforms include every bone; don't fill missing tracks with identity.
 local={};offset={}
 for h in ordered:
  p=parent[h];q=ref[h]['q'];v=ref[h]['p']
  local[h]=unit(qmul(inv(ref[p]['q']),q)) if p else q
  offset[h]=rot(inv(ref[p]['q']),sub(v,ref[p]['p'])) if p else v
 return {'order':ordered,'parent':parent,'local':local,'offset':offset,'ref':ref,'report':report}
# Original choreography: fraction, body pitch (positive backward), spine
# flex, right/left hip flex, knee flex, arm reach, elbow flex, side spread.
# Root turn is separate from articulation. RUNVI 0.34.3.
MOTIONS={
# Compression, extension, tighter tuck, sustained rotation and controlled opening.
'front':(1.0,[(0,0,0,0,0,0,0,0,0,0,0,6),(.12,0,10,30,30,48,48,-20,-20,15,15,9),(.23,-32,8,45,45,40,40,125,125,18,18,8),(.37,-132,22,126,126,143,143,68,68,65,65,10),(.56,-221,25,135,135,148,148,55,55,68,68,8),(.71,-302,12,82,82,105,105,48,48,28,28,8),(.87,-353,10,24,24,38,38,28,28,18,18,8),(1,-360,0,0,0,0,0,0,0,0,0,6)]),
'back':(1.0,[(0,0,0,0,0,0,0,0,0,0,0,6),(.12,0,8,28,28,45,45,-22,-22,15,15,9),(.23,38,-7,35,35,33,33,158,158,12,12,7),(.38,140,19,123,123,141,141,73,73,60,60,9),(.57,228,25,134,134,148,148,55,55,70,70,9),(.73,315,9,72,72,95,95,60,60,28,28,8),(.88,355,9,25,25,38,38,26,26,16,16,8),(1,360,0,0,0,0,0,0,0,0,0,6)]),
'gainer':(1.1,[(0,0,0,0,0,0,0,0,0,0,0,6),(.12,0,8,25,17,40,33,-20,-15,12,12,9),(.23,38,-5,89,12,44,18,68,156,20,17,10),(.37,132,16,124,85,134,105,62,93,57,42,10),(.56,220,24,132,126,146,143,55,62,65,61,8),(.73,310,10,58,75,79,98,65,47,23,28,8),(.88,355,7,22,26,34,38,30,27,14,17,8),(1,360,0,0,0,0,0,0,0,0,0,6)]),
'superman':(1.0,[(0,0,0,0,0,0,0,0,0,0,0,6),(.12,-3,9,30,30,47,47,-22,-22,18,18,12),(.24,-30,3,18,18,18,18,92,92,22,22,16),(.39,-83,-3,-5,-5,7,7,169,169,5,5,6),(.49,-92,-6,-7,-7,5,5,176,176,3,3,3),(.62,-89,-5,-5,-5,5,5,173,173,4,4,4),(.74,-62,4,16,16,25,25,125,125,16,16,11),(.87,-8,12,27,27,44,44,35,35,23,23,14),(1,0,0,0,0,0,0,0,0,0,0,6)]),
'blansh':(1.1,[(0,0,0,0,0,0,0,0,0,0,0,6),(.12,0,8,26,26,42,42,-20,-20,12,12,8),(.24,-48,0,2,2,12,12,105,105,12,12,23),(.37,-135,-3,-4,-4,4,4,18,18,5,5,70),(.53,-205,-4,-5,-5,4,4,5,5,4,4,76),(.70,-283,-1,1,1,7,7,14,14,6,6,68),(.87,-353,9,24,24,39,39,34,34,18,18,26),(1,-360,0,0,0,0,0,0,0,0,0,6)])
}
def curve(keys,u):
 # Cubic monotone Hermite with bounded central tangents; unwrapped root angle.
 for i in range(len(keys)-1):
  a,b=keys[i],keys[i+1]
  if u<=b[0]+1e-9:
   t=max(0,min(1,(u-a[0])/(b[0]-a[0])));h=b[0]-a[0]
   def tangent(i,j):
    if i==0 or i==len(keys)-1:return 0
    l=(keys[i][j]-keys[i-1][j])/(keys[i][0]-keys[i-1][0])
    r=(keys[i+1][j]-keys[i][j])/(keys[i+1][0]-keys[i][0])
    return 0 if l*r<=0 else 2*l*r/(l+r)
   out=[]
   for j in range(1,len(a)):
    v=(2*t**3-3*t*t+1)*a[j]+(t**3-2*t*t+t)*h*tangent(i,j)+(-2*t**3+3*t*t)*b[j]+(t**3-t*t)*h*tangent(i+1,j)
    out.append(max(min(a[j],b[j]),min(max(a[j],b[j]),v)))
   return out
 raise ValueError('phase out of range')
from acro import choreography
from flow import expand
MOTIONS.update(expand(choreography(curve,ease),MOTIONS,curve,ease))
from extended import extended,SUPPORTED
MOTIONS.update(extended(MOTIONS,curve,ease))
# The speed of an authored flip is uneven by design. Smooth orientation on
# the unit sphere without moving a single joint centre independently.
import contacts
contacts.author(MOTIONS)
import sequence
sequence.take(MOTIONS)
contacts.styles['palmdrop']=(68,59,24,0,59)
assert set(contacts.styles)==set(MOTIONS)-SUPPORTED
def smooth_track(rig,clip,n):
 # Per-joint unit-quaternion smoothing. Lift each path to S3 before
 # filtering, so a 360 / 720 spin never takes the shortcut to rest.
 import numpy as np
 from scipy.ndimage import gaussian_filter1d
 rows=[pose(rig,clip,i/(n-1)) for i in range(n)]
 out=[{} for _ in rows]
 u=np.arange(n)/(n-1)
 for h in rig['order']:
  name=NAME[h]
  keys=np.asarray([r[h] for r in rows],dtype=float)
  if np.max(np.abs(keys[1:]-keys[0]))<1e-7:
   for i in range(n):out[i][h]=rows[i][h]
   continue
  keys[1:]*=np.cumprod(np.where((keys[1:]*keys[:-1]).sum(1)<0,-1.,1.))[:,None]
  # Arms lead the swing by several frames. The pelvis follows the
  # somersault itself. Limit filtering near the two foot load events.
  arm='arm' in name or 'clav' in name
  leg='calf' in name or 'thigh' in name
  sigma=(3.1 if arm else 2.06 if leg else 2.3)
  if h==ROOT_HASH:sigma=2.15 if clip not in SUPPORTED else 3.05
  if clip=='fullback':sigma=max(sigma,3.65)
  if clip=='flyroll' and arm:sigma=3.72
  if clip=='roll':sigma=2.36 if arm else 1.98
  if clip in ('flash','wallflash','rayden') and leg:sigma=1.85
  correction={'accuracy':1.61,'superman':1.20,'bomb':1.36,'doubleback':1.44,'frog':1.31,
    'back720':1.10,'fullback':1.15,'monkey':1.10,'turn':1.23}.get(clip,1)
  if h!=ROOT_HASH:sigma*=correction
  elif clip in ('fullback','doubleback','back720'):sigma*=1.1
  # Odd reflection around the rest value imposes exact endpoints.
  # Continuous time dilation rounds the boundary velocities without
  # forcing an early rest frame during the catch.
  width=math.ceil(4*sigma)
  pad=np.pad(keys,((width,width),(0,0)),mode='reflect',reflect_type='odd')
  v=gaussian_filter1d(pad,sigma,axis=0,mode="nearest")[width:width+n]
  t=np.arange(n,dtype=float)
  zone=min(6.0,n*.080)
  for j in range(math.ceil(zone)):
   vj=j*j*(2*zone-j)/(zone*zone)
   t[j]=vj;t[n-1-j]=n-1-vj
  k=np.minimum(n-2,t.astype(int));w=t[:,None]-k[:,None]
  q=v[k]*(1-w)+v[k+1]*w
  q/=np.linalg.norm(q,axis=1)[:,None]
  q[0]=keys[0];q[-1]=keys[-1]
  for i,qq in enumerate(q.tolist()):out[i][h]=tuple(qq)
 return out
def pose(rig,clip,u):
 t=u
 u=contacts.phase(clip,t,ease)
 _,keys=MOTIONS[clip]; pitch,spine,rh,lh,rk,lk,ra,la,re,le,spread=curve(keys,u)
 airborne=clip not in SUPPORTED and clip!='roll'
 wall=clip.startswith(('wall','palm')) or clip in ('steep','doublewall','rayden')
 pitch,spine,rh,lh,rk,lk,ra,la,re,le,spread=contacts.control(clip,t,[pitch,spine,rh,lh,rk,lk,ra,la,re,le,spread],ease,wall)
 order,parent,local,ref=rig['order'],rig['parent'],rig['local'],rig['ref']
 if clip=='blansh':pitch=-pitch
 body=ax(Y if clip in ('sideleft','sideright','inside','wallside','palmside','wallroll') else X,pitch)
 if clip in ('back720','backfull','gainerfull','fullback','wallfull','wall720','front540'):
  twist=720 if clip in ('back720','wall720') else 360
  body=qmul(body,ax(Z,twist*(ease(.122,.484,u) if clip=='fullback' else ease(.245 if clip.startswith('wall') else .16,.82,u))))
 if clip=='cork':
  # Oblique set, leading leg scissors before shoulder wrap.
  tilt=42*ease(.06,.292,u)*(1-ease(.57,.823,u))
  body=qmul(ax(Y,tilt),qmul(body,ax(Z,360*ease(.202,.78,u))))
 if clip=='roundat':body=qmul(ax(Y,-32*ease(.09,.31,u)*(1-ease(.36,.61,u))),body)
 if clip=='tsuka':body=qmul(ax(Y,64*ease(.045,.16,u)*(1-ease(.16,.345,u))),body)
 if clip=='rayden':body=qmul(ax(Y,32*ease(.26,.42,u)*(1-ease(.62,.80,u))),body)
 if clip=='reverse':body=qmul(ax(Z,360*ease(.13,.78,u)),qmul(ax(Y,-49*ease(.15,.38,u)*(1-ease(.65,.83,u))),body))
 if clip=='speed':body=qmul(ax(Y,57*ease(.18,.40,u)*(1-ease(.61,.80,u))),body)
 # Aim limb segments in root-space; use measured neutral axes, not assumed
 # native local Y/Z hinge convention. Pitch arm forward, knee backward.
 goals={}
 for s,sign,hip,knee,arm,elbow in [('r',1,rh,rk,ra,re),('l',-1,lh,lk,la,le)]:
  pre='skel_'+s+'_'
  for a,b,deg,side in [('upperarm','forearm',arm,-sign*spread),('forearm','hand',arm+elbow,-sign*spread),
                       ('thigh','calf',hip,0),('calf','foot',hip-knee,0)]:
   h,c=HASH[pre+a],HASH[pre+b]
   # Fixed anatomical swing plane. Shortest-arc aiming alone can spin a
   # shoulder about its axis as the arm passes directly overhead.
   straight=qmul(alignment(sub(ref[c]['p'],ref[h]['p']),DOWN),ref[h]['q'])
   goals[h]=qmul(body,qmul(ax(X,deg),qmul(ax(Y,side),straight)))
 W={}; L={}
 for h in order:
  p=parent[h];q=qmul(W[p],local[h]) if p else qmul(body,local[h])
  n=NAME[h]
  if n in ('skel_spine1','skel_spine3','skel_spine5'):
   q=qmul(ax(rot(body,X),-spine/3),q)
  if h in goals:
   q=goals[h]
  if n in ('skel_r_clavicle','skel_l_clavicle'):
   r=n=='skel_r_clavicle';lift=ease(45,163,ra if r else la)
   q=qmul(ax(rot(body,Y),(-1 if r else 1)*8*lift),q)
  if n in ('skel_neck0','skel_neck1'):q=qmul(ax(rot(body,X),spine*.115),q)
  if n in ('skel_r_foot','skel_l_foot') and airborne:
   point=ease(.17,.35,u)*(1-ease(.62,.795,u))
   q=qmul(ax(rot(body,X),-9*point),q)
   # Orient the ankle against the captured floor at approach and landing.
   plant=1-ease(.095,.189,t) if not wall else 0
   w=max(plant,ease(.725,.846,t))
   if w>0:q=blend(q,ref[h]['q'],w)
  q=unit(q)
  W[h]=q;L[h]=unit(qmul(inv(W[p]),q)) if p else q
 # During the tuck, put hands near the ipsilateral shins rather than waving
 # independently. Solve the two-bone geometry from actual shoulder/segment lengths.
 tuck=(ease(.25,.39,u)*(1-ease(.63,.79,u))) if clip in ('front','back','gainer','droptuck','sideleft','sideright') else 0
 if clip=='bomb':tuck=ease(.262,.416,u)*(1-ease(.878,.968,u))
 if clip=='superman':tuck=ease(.442,.555,u)*(1-ease(.642,.758,u))
 if clip in ('inside','tsuka','overbah','inward','doubleback'):tuck=ease(.27,.395,u)*(1-ease(.63,.79,u))
 if clip in ('wallback','wallleg','wallgainer','palm','palmside','wallroll','monkeygainer','wallfront','wallside','doublewall'):tuck=ease(.35,.46,u)*(1-ease(.66,.79,u))
 if clip=='fullback':tuck=ease(.46,.592,u)*(1-ease(.694,.811,u))
 if tuck>0:
  P,W=fk(rig,L)
  for side,sg in [('r',1),('l',-1)]:
   pre='skel_'+side+'_'
   upper,fore,hand,knee,foot=(HASH[pre+x] for x in ('upperarm','forearm','hand','calf','foot'))
   if parent[fore]!=upper or parent[hand]!=fore:continue
   shoulder=P[upper];target=add(P[knee],mul(sub(P[foot],P[knee]),.24))
   target=add(target,rot(body,(sg*.055,.035,.015)))
   a=norm(rig['offset'][fore]);c=norm(rig['offset'][hand])
   delta=sub(target,shoulder);d=min(a+c-.012,max(abs(a-c)+.012,norm(delta)));D=unit(delta)
   pole=rot(body,(sg,0,-.35));perp=sub(pole,mul(D,dot(pole,D)))
   if norm(perp)<.05:perp=cross(D,rot(body,Y))
   along=(a*a+d*d-c*c)/(2*d);height=math.sqrt(max(0,a*a-along*along))
   elbow=add(shoulder,add(mul(D,along),mul(unit(perp),height)))
   wrist=add(shoulder,mul(D,d))
   q=unit(qmul(alignment(rot(W[upper],rig['offset'][fore]),sub(elbow,shoulder)),W[upper]))
   solve_upper=unit(qmul(inv(W[parent[upper]]),q))
   qf=qmul(q,L[fore])
   qf=unit(qmul(alignment(rot(qf,rig['offset'][hand]),sub(wrist,elbow)),qf))
   L[upper]=blend(L[upper],solve_upper,tuck)
   L[fore]=blend(L[fore],unit(qmul(inv(q),qf)),tuck)
 # Orient supporting fingers along the platform, keeping wrists fixed.
 if clip in ('roundat','flick','palmdrop'):
  x,y=(.12,.37) if clip=='palmdrop' else (.316,.59)
  support=ease(x,x+.10,u)*(1-ease(y,y+.10,u))
  if support>0:
   P,W=fk(rig,L)
   for side,sign in [('r',1),('l',-1)]:
    h=HASH['skel_'+side+'_hand'];tip=HASH.get('skel_'+side+'_finger23')
    if not tip or tip not in P:continue
    axis=sub(P[tip],P[h])
    if norm(axis)<.02:continue
    target=(sign*.18,1 if clip!='roundat' else -1,-.22)
    orient=qmul(alignment(axis,target),W[h])
    L[h]=blend(L[h],unit(qmul(inv(W[parent[h]]),orient)),support)
 # Exact measured neutral at either endpoint. Blend local joints, not world
 # positions; the root follows its authored unwrapped trajectory.
 envelope=ease(0,.058,t)*(1-ease(.902,1,t))
 for h in order:
  if h!=ROOT_HASH:L[h]=blend(local[h],L[h],envelope)
 if t<=1e-9 or t>=1-1e-9:L[ROOT_HASH]=local[ROOT_HASH]
 return L
def fk(rig,loc):
 W={};P={}
 for h in rig['order']:
  par=rig['parent'][h]
  W[h]=unit(qmul(W[par],loc[h])) if par else loc[h]
  P[h]=add(P[par],rot(W[par],rig['offset'][h])) if par else rig['offset'][h]
 return P,W
def unpack_anim(blob,root_space="native",allow_translation=False):
 rep=inspect_bytes(blob)
 if not rep['valid']:raise ValueError(str(rep['errors']))
 if len(rep['clips'])!=1:raise ValueError('unexpected clip count')
 a=rep['clips'][0]['anims'][0]; tracks=a['tracks']
 rotation=[t for t in tracks if t['kind']==TRACKS['boneRotation'][0]]
 extra=[t for t in tracks if t['kind']!=TRACKS['boneRotation'][0]]
 if {f'{t["bone"]:08x}' for t in rotation}!=set(NAME) or len(rotation)!=78 or (extra and (not allow_translation or len(extra)!=1 or extra[0]['kind']!=TRACKS['boneTranslation'][0] or extra[0]['bone']!=int(ROOT_HASH,16))):raise ValueError('wrong channels')
 out=[]
 for bi,block in enumerate(a['blocks']):
  cells=[[None]*4 for _ in tracks]
  for ch in block['channels']:
   tid,slot=ch['item']>>2,ch['item']&3
   if ch['kind']==0:cells[tid][:3]=[[x]*block['frames'] for x in ch['xyz']]
   elif ch['kind']==2:cells[tid][slot]=[ch['value']]*block['frames']
   elif ch['kind']==4:cells[tid][slot]=ch['values']
  for f in range(1 if bi else 0,block['frames']):
   row={}
   for i,t in enumerate(tracks):
    if t["kind"]!=TRACKS["boneRotation"][0]:continue
    xyz=tuple(cells[i][j][f] for j in range(3))
    q=unit((*xyz,cells[i][3][f] if cells[i][3] is not None else math.sqrt(max(0,1-dot(xyz,xyz)))))
    h=f'{t["bone"]:08x}'
    if h==ROOT_HASH and root_space=="relative":q=unit(qmul((0,0,1,0),q))
    row[h]=q
   out.append(row)
 if len(out)!=a['frames']:raise ValueError('decoded frame count mismatch')
 return out
def measure(rig,row):
 p,w=fk(rig,row);at=lambda n:p[HASH['skel_'+n]]
 body=unit(sub(at('head'),at('pelvis')))
 a=[]
 for s in ['r','l']:
  pre=s+'_'
  upper,fore=unit(sub(at(pre+'forearm'),at(pre+'upperarm'))),unit(sub(at(pre+'hand'),at(pre+'forearm')))
  thigh,calf=unit(sub(at(pre+'calf'),at(pre+'thigh'))),unit(sub(at(pre+'foot'),at(pre+'calf')))
  a.append((dot(upper,body),dot(upper,fore),dot(thigh,body),dot(thigh,calf),abs(dot(upper,X))))
 return body,a
def dict_name(model,clip):return 'rv78_'+model+'_'+clip
def build_model(rig,model,out):
 out.mkdir(parents=True,exist_ok=True);results=[];rows=[]
 for clip,(duration,keys) in MOTIONS.items():
  fps=60;n=round(duration*fps)+1;dictn=dict_name(model,clip)
  poses=smooth_track(rig,clip,n)
  tracks=[];signed_tracks=[]
  for h in rig['order']:
   keys=[r[h] for r in poses]
   # Derived W uses the positive hemisphere. If that choice would introduce
   # a sign jump for *any* rotation track, store its four scalar channels.
   canonical=[q if q[3]>=0 else mul(q,-1) for q in keys]
   signed=(h==ROOT_HASH) or any(dot(a,b)<0 for a,b in zip(canonical,canonical[1:]))
   if signed:signed_tracks.append(NAME[h])
   tracks.append({'bone':int(h,16),'kind':'boneRotation','keyframes':keys,**({'signed_quaternion':True} if signed else {})})
  if clip in MOTIONS:
   origin=rig['offset'][ROOT_HASH]
   base=min(v[2] for v in fk(rig,rig['local'])[0].values())
   trans=[]
   wall=clip.startswith(('wall','palm')) or clip in ('steep','doublewall','rayden')
   for i,q in enumerate(poses):
    u=i/(n-1)
    pts=fk(rig,q)[0]
    dz=base-min(v[2] for v in pts.values())
    if clip not in SUPPORTED:
     weight=max(0 if wall else 1-ease(.124,.195,u),ease(.757,.836,u))
     if clip=='bomb':weight=1-ease(.112,.204,u)
     if clip=='palmdrop':weight=max(1-ease(.277,.49,u),ease(.772,.84,u))
     dz=max(-.73 if clip=='palmdrop' else -.25,min(.08,dz))*weight
    assert abs(dz)<1.1
    trans.append((origin[0],origin[1],origin[2]+dz))
   if clip in ('flick','roundat','palmdrop','backroll'):
    zs=sequence.contact_path(clip,[t[2]-origin[2] for t in trans])
    trans=[(origin[0],origin[1],origin[2]+float(z)) for z in zs]
   tracks.append({'bone':int(ROOT_HASH,16),'kind':'boneTranslation','keyframes':trans})
  spec={'dict':dictn,'fps':fps,'clips':[{'name':clip,'root_space':'native','frames':n,'tracks':tracks}]}
  blob,_,_=compile_spec(spec,bucket_count=11)
  decoded=unpack_anim(blob,allow_translation=True);maxerr=0.;maxstep=0.;shape=0;min_dot=1.;min_all_dot=1.;max_midstep=0.;min_knee=180.;closest_hands=2.;tail_error=0.
  for i,r in enumerate(decoded):
   err=max(angle(r[h],poses[i][h]) for h in r);maxerr=max(maxerr,err)
   step=max(angle(r[h],decoded[i-1][h]) for h in r) if i else 0;maxstep=max(maxstep,step)
   P,W=fk(rig,r)
   if i==n-1:tail_error=max(tail_error,max(angle(r[h],rig['local'][h]) for h in r))
   if i:
    min_all_dot=min(min_all_dot,min(dot(decoded[i-1][h],r[h]) for h in r))
    prev=decoded[i-1][ROOT_HASH];cur=r[ROOT_HASH];min_dot=min(min_dot,dot(prev,cur))
    mid=unit(add(prev,cur))
    max_midstep=max(max_midstep,angle(prev,mid),angle(mid,cur))
   if .40<=i/(n-1)<=.62 and clip in ('front','back','gainer'):
    ds=[]
    for side in ('r','l'):
     a,k,f=(P[HASH['skel_'+side+'_'+x]] for x in ('thigh','calf','foot'))
     bend=math.degrees(math.acos(max(-1,min(1,dot(unit(sub(k,a)),unit(sub(f,k)))))))
     min_knee=min(min_knee,bend)
     hand=P[HASH['skel_'+side+'_hand']]
     ds.append(norm(sub(hand,add(k,mul(sub(f,k),.24)))))
    closest_hands=min(closest_hands,max(ds))
   if any(not all(math.isfinite(x) for x in (*P[h],*W[h])) for h in P):raise ValueError('non-finite FK')
   if any(abs(norm(sub(P[h],P[rig['parent'][h]]))-norm(rig['offset'][h]))>1e-6 for h in P if rig['parent'][h]):raise ValueError('link length changed')
   body,a=measure(rig,r);phase=i/(n-1)
   if clip=='backroll':good=body[2]<-.35 and all(x[3]<-.15 for x in a)
   elif clip=='handstand':good=body[2]<-.91 and all(x[0]>.85 and x[1]>.91 for x in a)
   elif clip=='palmdrop':good=body[2]<-.25 and all(x[0]>.55 for x in a)
   elif clip in ('flick','roundat'):good=body[2]<-.65 and all(x[0]>.83 and x[1]>.91 for x in a)
   elif clip=='flyroll':good=body[1]>.70 and all(x[0]>.6 for x in a)
   elif clip=='reverse':good=abs(body[0])>.38 and .25<phase<.67
   elif clip=='turn':good=body[2]>.75 and all(x[3]<.67 for x in a)
   elif clip=='rayden':good=body[2]<-.4 and a[0][3]>.84 and a[1][3]<-.12
   elif clip=='superman':
    good=abs(body[2])<.30 and body[1]>.70 and all(x[0]>.80 and x[1]>.90 and x[2]<-.80 and x[3]>.90 for x in a)
   elif clip in ('monkey','bomb','accuracy'):good=all(x[3]<.02 for x in a) and .33<phase<.68
   elif clip=='dash':good=all(x[2]>.05 and x[3]>.87 for x in a) and .37<phase<.65
   elif clip=='speed':good=abs(body[0])>.48 and .33<phase<.68
   elif clip in ('blansh','palmblansh'):good=body[2]<-.55 and all(x[2]<-.85 and x[3]>.92 and x[4]>.65 for x in a)
   elif clip in ('flash','wallflash'):good=body[2]<-.50 and a[0][3]>.90 and a[1][3]<-.20
   elif clip in ('pike','wallpike'):good=body[2]<-.50 and all(x[2]>.2 and x[3]>.91 for x in a)
   elif clip in ('back720','backfull','layout','front540','gainerfull','wallfull','wall720'):good=body[2]<-.50 and all(x[2]<-.64 and x[3]>.76 for x in a)
   elif clip in ('sideleft','sideright','droptuck','wallback'):good=body[2]<-.50 and all(x[3]<-.35 for x in a)
   elif clip=='cork':good=body[2]<-.40 and all(x[3]>.45 for x in a)
   else:good=body[2]<-.50 and all(x[3]<.45 for x in a)
   if good:shape+=1
   rows.append([model,clip,i,round(phase,4),round(err,3),round(step,3),*(round(x,3) for x in body),int(good)])
  if min_all_dot<=0 or tail_error>.5:raise ValueError(f'{model} {clip}: sign/tail QA failed {min_all_dot:.4f} {tail_error:.3f}')
  if min_dot<=0 or max_midstep>30:raise ValueError(f'{model} {clip}: signed root continuity failed {min_dot:.3f} {max_midstep:.2f}')
  if clip in ('front','back','gainer') and (min_knee<100 or closest_hands>.20):raise ValueError(f'{model} {clip}: tuck QA failed knee={min_knee:.1f}, hands={closest_hands:.3f}')
  if maxerr>3 or maxstep>55 or shape<2:raise ValueError(f'{model} {clip}: QA failed err {maxerr:.2f}, step {maxstep:.2f}, shape {shape}')
  if measure(rig,decoded[0])[0][2]<.8 or measure(rig,decoded[-1])[0][2]<.8:raise ValueError('not upright at endpoints')
  p=out/(dictn+'.zcd');p.write_bytes(blob)
  (out/(dictn+'.vanim.json')).write_text(json.dumps(spec,separators=(',',':')))
  results.append({'model':model,'clip':clip,'file':p.name,'sha256':hashlib.sha256(blob).hexdigest(),'frames':n,'tracks':78,'translation_tracks':1,'shape_frames':shape,'max_quant_error_deg':round(maxerr,3),'max_step_deg':round(maxstep,3),'min_adjacent_root_dot':round(min_dot,6),'min_adjacent_all_bones_dot':round(min_all_dot,6),'neutral_tail_max_deg':round(tail_error,3),'signed_tracks':signed_tracks,'max_root_subframe_deg':round(max_midstep,3),'min_tuck_knee_deg':round(min_knee,2) if min_knee<180 else None,'best_bilateral_shin_distance_m':round(closest_hands,3) if closest_hands<2 else None})
 return results,rows
def main():
 p=argparse.ArgumentParser();p.add_argument('--log',required=True,type=pathlib.Path);p.add_argument('--out',required=True,type=pathlib.Path);a=p.parse_args()
 grouped=read_log(a.log);print('complete snapshots:',{m:len(f) for m,f in grouped.items()})
 if not grouped:raise SystemExit('No full 78-bone captures. Use End in RUNVI.')
 a.out.mkdir(parents=True,exist_ok=True)
 if (a.out/'manifest.json').exists():raise SystemExit('Use a NEW output folder; never mix builds.')
 allresults=[];allrows=[];rigreports={}
 for model,frames in grouped.items():
  rig=infer(frames);rigreports[model]=rig['report']
  result,rows=build_model(rig,model,a.out);allresults+=result;allrows+=rows
 (a.out/'hierarchy_audit.json').write_text(json.dumps(rigreports,indent=2))
 with (a.out/'frame_audit.csv').open('w',newline='') as f:
  w=csv.writer(f);w.writerow(['model','clip','frame','phase','quant_error_deg','max_step_deg','body_x','body_y','body_z','shape']);w.writerows(allrows)
 (a.out/'manifest.json').write_text(json.dumps({'schema':'runvi78-native-v1','capture_sha256':hashlib.sha256(a.log.read_bytes()).hexdigest(),'files':allresults,'models':list(grouped),'root_space':'native','note':'Native basis retained; explicit signed W on full flip root tracks is an experimental encoding extension; observed preview on one live model in 0.30.4; 0.34.6 includes CMU-derived and authored clips, checked offline at 60 fps, segmented wall entry, tuck IK and root height correction at contact'},indent=2))
 print(f'PASS {len(allresults)} clips, {len(allrows)} decoded frames; manifest.json written last')
if __name__=='__main__':main()
