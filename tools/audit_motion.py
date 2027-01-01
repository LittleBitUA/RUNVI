"""Independent decoded-frame checks on measured calibration. No live engine.
"""
import argparse, csv, math, pathlib, sys
sys.path.insert(0,str(pathlib.Path(__file__).resolve().parent))
import build_native as b
def main():
 p=argparse.ArgumentParser();p.add_argument('--log',type=pathlib.Path,required=True);p.add_argument('--assets',type=pathlib.Path,required=True);p.add_argument('--out',type=pathlib.Path,required=True);a=p.parse_args()
 columns=['model','clip','frame','phase','root_w','root_neighbor_dot','root_subframe_max_deg','flip_plane_deg','shoulder_twist_deg','right_knee_flex_deg','left_knee_flex_deg','right_hand_to_shin_m','left_hand_to_shin_m','right_elbow_flex_deg','left_elbow_flex_deg','endpoint_deviation_deg']
 rows=[]
 for model,frames in b.read_log(a.log).items():
  rig=b.infer(frames)
  for clip in b.MOTIONS:
   seq=b.unpack_anim((a.assets/(b.dict_name(model,clip)+'.zcd')).read_bytes(),allow_translation=True)
   total=0.;prevangle=None;twist=0.;azPrev=None
   for i,q in enumerate(seq):
    P,_=b.fk(rig,q);x=lambda n:P[b.HASH['skel_'+n]]
    body=b.unit(b.sub(x('head'),x('pelvis')));angle=math.degrees(math.atan2(body[0] if clip in ('sideleft','sideright','inside','wallside','palmside','wallroll') else -body[1],body[2]))
    if prevangle is not None:total+=(angle-prevangle+180)%360-180
    prevangle=angle
    if clip in ('back720','backfull','wall720','wallfull','fullback','gainerfull','cork','front540'):
     shoulders=b.unit(b.sub(x('r_upperarm'),x('l_upperarm')))
     right=b.unit(b.sub(b.X,b.mul(body,b.dot(b.X,body))))
     az=math.degrees(math.atan2(b.dot(b.cross(body,right),shoulders),b.dot(right,shoulders)))
     if azPrev is not None:twist+=(az-azPrev+180)%360-180
     azPrev=az
    def bend(n,m,k):return math.degrees(math.acos(max(-1,min(1,b.dot(b.unit(b.sub(x(m),x(n))),b.unit(b.sub(x(k),x(m))))))))
    flex=[bend(f'{s}_thigh',f'{s}_calf',f'{s}_foot') for s in ('r','l')]
    near=[b.norm(b.sub(x(f'{s}_hand'),b.add(x(f'{s}_calf'),b.mul(b.sub(x(f'{s}_foot'),x(f'{s}_calf')),.24)))) for s in ('r','l')]
    elbow=[bend(f'{s}_upperarm',f'{s}_forearm',f'{s}_hand') for s in ('r','l')]
    r=q[b.ROOT_HASH];dot=1;sub=0
    if i:
     last=seq[i-1][b.ROOT_HASH];dot=b.dot(last,r);mid=b.unit(b.add(last,r));sub=max(b.angle(last,mid),b.angle(mid,r))
     assert dot>0 and sub<30, (model,clip,i,dot,sub)
    end=max(b.angle(q[h],rig['local'][h]) for h in q) if i in (0,len(seq)-1) else 0
    assert end<.5,(model,clip,i,end)
    rows.append([model,clip,i,round(i/(len(seq)-1),5),round(r[3],6),round(dot,6),round(sub,3),round(total,3),round(twist,3) if azPrev is not None else "",*map(lambda x:round(x,3),flex+near+elbow),round(end,3)])
   if clip in ('back720','backfull','wall720','wallfull','fullback','gainerfull','cork','front540'):assert abs(twist-(720 if clip in ('back720','wall720') else 360))<5,(model,clip,twist)
   print(model,clip,'rotation',round(total,1),'twist (full/720 only)',round(twist,1))
   if clip in ('doubleback','fullback','doublewall'):assert 708<total<732,(model,clip,total)
   elif clip not in ('roundat','handstand','reverse','turn','flyroll','monkey','speed','dash','bomb','accuracy'):assert 330<total*(-1 if clip in ('superman','palmdrop','superman','palmdrop','superman','palmdrop','front','pike','sideleft','overbah','front540','layout','inward','wallfront') else 1)<390,(model,clip,total)
   else:assert abs(total)<15,(model,clip,total)
 with a.out.open('w',newline='',encoding='utf-8') as f:
  w=csv.writer(f);w.writerow(columns);w.writerows(rows)
 print('PASS',len(rows),'decoded frames, root continuity, measured neutral endpoints and completed flip rotation; engine playback unverified.')
if __name__=='__main__':main()
