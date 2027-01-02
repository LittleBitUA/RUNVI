"""Independent native-asset verification against the exact Preview 13 baseline."""
import argparse, sys, json, hashlib
import numpy as np
from pathlib import Path
ROOT=Path(__file__).resolve().parents[1]
sys.path.insert(0,str(ROOT/'tools'))
import polish14 as p
from sync_polish14 import load
def angular(a,b):
    return np.rad2deg(2*np.arccos(np.clip(abs((a*b).sum(-1)),0,1)))
def main():
    parser=argparse.ArgumentParser();parser.add_argument('--baseline',type=Path,required=True);parser.add_argument('--out',type=Path,required=True);args=parser.parse_args()
    old=load(args.baseline);new=load(ROOT/'mods/stream/addon')
    rows=json.loads((ROOT/'reports/p14_motion_audit.json').read_text())
    assert len(rows)==124 and all(r['changed'] for r in rows)
    assert set(old)==set(new)
    results=[];max_bone=0.;maxroot=0.;maxang=0.
    for r in rows:
        j,name=r['rig'],r['clip'];a,b=old[j,name],new[j,name]
        assert len(a.q)==len(b.q) and np.isfinite(b.P).all()
        assert np.array_equal(a.root,b.root),(j,name)
        err=float(angular(a.q[:,0],b.q[:,0]).max());maxang=max(maxang,err);assert err<.12
        maxroot=max(maxroot,float(np.max(abs(a.root-b.root))))
        delta=np.linalg.norm(b.P-a.P,axis=2)
        assert np.max(delta[[0,1,-2,-1]])<.0025
        bone=max(np.max(abs(np.linalg.norm(b.P[:,v]-b.P[:,u],axis=-1)-np.linalg.norm(b.off[v]))) for u,v in p.m.links)
        max_bone=max(max_bone,bone);assert bone<1e-6
        qstep=p.steps(b.q);jerk=float(np.sqrt(np.mean(np.diff(qstep,n=2,axis=0)**2)))
        assert jerk<r['before']['rmsjerk']*.99 and abs(jerk-r['after']['rmsjerk'])<1e-7
        assert hashlib.sha256((ROOT/'mods/stream/addon'/r['file']).read_bytes()).hexdigest()==r['sha256']
        if name=='handstand':
            t=b.t;hold=(t>=.35)&(t<=.63);support=(t>=.035)&(t<=.2)
            body=p.m.unit(b.P[:,50]-b.P[:,1]);foot=float(np.max(np.linalg.norm(b.P[support,10,:2]-b.P[0,10,:2],axis=1)))
            assert foot<.05 and body[hold,2].max()<-.955 and b.P[:,1:,2].min()>-.012
            results.append(dict(rig=j,clip=name,planted_foot_drift_m=foot,hold_body_z_max=float(body[hold,2].max())))
        if name=='monkeygainer':
            assert r['after']['knee_flex_max_deg']<150 and r['after']['rail_min_m']>=r['before']['rail_min_m']-.003 and r['after']['step']<30
            results.append(dict(rig=j,clip=name,peak_step_deg=r['after']['step'],knee_flex_deg=r['after']['knee_flex_max_deg'],rail_clearance_m=r['after']['rail_min_m']))
    # Connection pose differences before engine blending. Preserve known
    # entry/exit interclip anchors, and inspect the runtime roll-link phase.
    for j in (1,2):
        for left,right,lp,rp in [('roundat','flick',.9,.065),('flick','flick',.9,.065),('flick','doubleback',.9,.065),('doubleback','backroll',.885,0.),('flyroll','roll',.866,.14)]:
            def gap(bank):
                q1=p.m.at(bank[j,left].q,np.array(lp));q2=p.m.at(bank[j,right].q,np.array(rp));return float(angular(q1,q2).max())
            before,after=gap(old),gap(new)
            assert after<=before+4.,(j,left,right,before,after)
            results.append(dict(rig=j,transition=left+' -> '+right,max_local_angle_before=before,max_local_angle_after=after))
    out=dict(clips=len(new),frames=sum(len(v.q) for v in new.values()),max_root_translation_error_m=maxroot,max_root_orientation_error_deg=maxang,max_bone_length_error_m=max_bone,results=results)
    args.out.write_text(json.dumps(out,indent=2)+'\n');print(json.dumps(out,indent=2))
if __name__=='__main__':main()
