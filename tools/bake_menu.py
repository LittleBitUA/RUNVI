"""Bake 26 phase samples per clip into the menu using the decoded two-rig animation set.
python tools/bake_menu.py joints.npz trace.log
No entity, physics or game input calls are needed during preview.
"""
from pathlib import Path
from collections import defaultdict
import numpy as np, csv,sys
root=Path(__file__).resolve().parents[1]
ids=[1,17,47,50,23,24,25,52,53,54,2,3,4,5,8,9,10,11]
def build(joints,trace):
 tracks=defaultdict(list)
 with open(trace) as f:
  for r in csv.reader(f):
   if not r or r[0]!='F' or r[2]!='60' or r[8]!='1':continue
   name=r[6]
   if r[4]!=name and not (name=='backroll' and r[4]=='combo'):continue
   k=r[1]+'_'+name
   if tracks[k] and float(r[9])<=tracks[k][-1][0]:continue
   tracks[k].append(list(map(float,r[9:15])))
 z=np.load(joints)
 out=['-- BEGIN RUNVI FILM','U.film={']
 for k in sorted(z.files):
  name=k[2:];arr=z[k][:,ids]
  path=np.array(tracks[k]);assert len(path)>3,k
  phase=path[:,0];end=phase[-1];u=np.linspace(phase[0],end,26)
  i=u*(len(arr)-1);a=i.astype(int);f=(i-a)[:,None,None]
  p=arr[a]*(1-f)+arr[np.minimum(a+1,len(arr)-1)]*f
  ang=np.interp(u,phase,np.unwrap(np.arctan2(-path[:,4],path[:,5])))
  a=ang[:,None];c=np.cos(a);s=np.sin(a)
  x=c*p[:,:,0]-s*p[:,:,1];y=s*p[:,:,0]+c*p[:,:,1]
  lateral=name in ('sideleft','sideright','inside','wallside','palmside')
  vx,vy=(.98,.20) if lateral else (.27,.96)
  dx=x*vx+y*vy+np.interp(u,phase,path[:,1]*vx+path[:,2]*vy)[:,None]
  dz=p[:,:,2]+np.interp(u,phase,path[:,3])[:,None]
  bottom=min(dz.min(),0);top=max(dz.max(),2)
  scale=min(392/(np.ptp(dx)+.001),194/(top-bottom))
  xx=lambda q:223+q*scale
  yy=lambda q:120+((top+bottom)*.5-q)*scale
  mid=(dx.min()+dx.max())*.5
  coords=np.stack((xx(dx-mid)/446,yy(dz)/240),axis=-1)
  assert coords.min()>=0 and coords.max()<=1
  data=np.rint(coords*255).astype('uint8').tobytes().hex()
  rail=name in ('monkey','monkeygainer','speed','dash','reverse')
  wall=name.startswith('wall') or name in ('rayden','palmside','palm','palmblansh','doublewall','steep')
  edge=name in ('blansh','droptuck','inward','inside','palmdrop')
  plane='rail' if rail else 'wall' if wall else 'water' if name=='bomb' else 'ledge' if edge else ''
  pos=1.6 if rail else 1.12 if wall else .32 if name=='bomb' else .42 if name=='palmdrop' else -.72
  coord=np.clip(xx(pos*vy-mid),4,442)
  dest=path[-1,3]
  attrs=[round(yy(0)),round(scale,2),round(coord),round(np.clip(yy(dest),5,236)),round((len(arr)-1)*(u[-1]-u[0])/60,3)]
  out.append("['%s']={'%s',%s,'%s'},"%(k,plane,','.join(map(str,attrs)),data))
 assert len(z.files)==108
 out+=['}','-- END RUNVI FILM']
 p=root/'scripts/runvi_30.luau'
 src=p.read_text()
 if '-- BEGIN RUNVI FILM' in src:src=src[:src.index('-- BEGIN RUNVI FILM')]+src[src.index('-- END RUNVI FILM')+len('-- END RUNVI FILM\n'):]
 marker='function U.menuDraw(vw,vh)'
 assert src.count(marker)==1
 p.write_text(src.replace(marker,'\n'.join(out)+'\n'+marker))
if __name__=='__main__':build(*sys.argv[1:])
