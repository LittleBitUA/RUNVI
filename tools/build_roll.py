#!/usr/bin/env python3
"""Original asymmetric shoulder-roll pilot from captured neutral skeletons.
Adds one root translation track to keep the reconstructed model's lowest bone
at the measured standing foot plane. Live skin/contact semantics unverified.
"""
import argparse, csv, hashlib, json, math, pathlib
import build_native as b
# fraction, unwrapped pitch, spine tuck, hip and knee flex, hand reach, elbow, spread
ROLL=(.86,[(0,0,0,0,0,0,0,0,0,0,0,6),
(.12,-10,18,54,47,65,64,77,52,20,35,11),
(.25,-68,37,91,105,112,128,112,80,58,80,14),
(.39,-145,40,126,110,145,134,73,47,94,85,15),
(.56,-235,37,118,128,140,145,48,59,88,77,11),
(.70,-305,24,77,86,103,110,58,53,40,41,8),
(.85,-352,10,27,32,48,45,28,30,21,22,7),
(1,-360,0,0,0,0,0,0,0,0,0,6)])
def build_one(rig,model,dest,rows,manifest):
    n=53;norm=rig['offset'][b.ROOT_HASH];base=min(v[2] for v in b.fk(rig,rig['local'])[0].values())
    old=b.MOTIONS.get('roll')
    b.MOTIONS['roll']=ROLL
    try:
        poses=b.smooth_track(rig,'roll',n)
    finally:
        if old is None: b.MOTIONS.pop('roll')
        else: b.MOTIONS['roll']=old
    trans=[]
    for i,pose in enumerate(poses):
        pts,_=b.fk(rig,pose);low=min(v[2] for v in pts.values());delta=base-low
        if abs(delta)>1.15:raise RuntimeError(f'{model} excessive correction {delta}')
        if i in (0,n-1):delta=0.
        trans.append((norm[0],norm[1],norm[2]+delta))
        rows.append([model,i,round(i/(n-1),4),round(delta,5),round(low+delta-base,5)])
    tracks=[]
    for h in rig['order']:
        keys=[r[h] for r in poses];can=[q if q[3]>=0 else b.mul(q,-1) for q in keys]
        signed=h==b.ROOT_HASH or any(b.dot(x,y)<0 for x,y in zip(can,can[1:]))
        tracks.append({'bone':int(h,16),'kind':'boneRotation','keyframes':keys,**({'signed_quaternion':True} if signed else {})})
    tracks.append({'bone':int(b.ROOT_HASH,16),'kind':'boneTranslation','keyframes':trans})
    name=b.dict_name(model,'roll')
    spec={'dict':name,'fps':60,'clips':[{'name':'roll','root_space':'native','frames':n,'tracks':tracks}]}
    blob,_,_=b.compile_spec(spec,bucket_count=11);report=b.inspect_bytes(blob)
    assert report['valid'],report['errors']
    anim=report['clips'][0]['anims'][0];ts=anim['tracks'];idx=next(i for i,t in enumerate(ts) if t['kind']==b.TRACKS['boneTranslation'][0]);assert len(ts)==79 and ts[idx]['bone']==int(b.ROOT_HASH,16)
    decoded=[]
    for bi,block in enumerate(anim['blocks']):
        cells=[None]*3
        for ch in block['channels']:
            if ch['item']>>2!=idx:continue
            c=ch['item']&3
            if ch['kind']==0:cells=[[x]*block['frames'] for x in ch['xyz']]
            elif ch['kind']==2:cells[c]=[ch['value']]*block['frames']
            elif ch['kind']==4:cells[c]=ch['values']
        for i in range(1 if bi else 0,block['frames']):decoded.append(tuple(c[i] for c in cells))
    assert len(decoded)==n
    terr=max(b.norm(b.sub(x,y)) for x,y in zip(decoded,trans));assert terr<.003
    assert b.norm(b.sub(decoded[0],norm))<.003 and b.norm(b.sub(decoded[-1],norm))<.003
    # Validate encoded rotations, rather than only authored keyframes.
    recovered=b.unpack_anim(blob,allow_translation=True)
    maxerr=max(b.angle(x[h],y[h]) for x,y in zip(poses,recovered) for h in x)
    maxstep=max(b.angle(recovered[i][h],recovered[i-1][h]) for i in range(1,n) for h in recovered[i])
    assert maxerr<3 and maxstep<55
    floorerr=0.
    for pose,t in zip(recovered,decoded):
        test=dict(rig);test['offset']=dict(rig['offset']);test['offset'][b.ROOT_HASH]=t
        pts,_=b.fk(test,pose)
        floorerr=max(floorerr,abs(min(v[2] for v in pts.values())-base))
    assert floorerr<.025, floorerr
    (dest/(name+'.zcd')).write_bytes(blob);(dest/(name+'.vanim.json')).write_text(json.dumps(spec,separators=(',',':')))
    manifest.append({'model':model,'file':name+'.zcd','frames':n,'rotations':78,'translation_tracks':1,'translation_error_m':terr,'max_step_deg':maxstep,'max_quant_error_deg':maxerr,'max_floor_error_m':floorerr,'sha256':hashlib.sha256(blob).hexdigest()})

if __name__=='__main__':
    P=argparse.ArgumentParser();P.add_argument('--log',type=pathlib.Path,required=True);P.add_argument('--out',type=pathlib.Path,required=True);a=P.parse_args();a.out.mkdir(parents=True,exist_ok=True)
    rows=[];manifest=[]
    for model,frames in b.read_log(a.log).items():
        build_one(b.infer(frames),model,a.out,rows,manifest)
    with (a.out/'roll_frame_audit.csv').open('w',newline='') as f:
        w=csv.writer(f);w.writerow(['model','frame','phase','root_z_delta','lowest_bone_error']);w.writerows(rows)
    (a.out/'roll_manifest.json').write_text(json.dumps(manifest,indent=2))
    print('PASS',len(manifest),'original roll pilots;',len(rows),'frames; 78 rotation + 1 translation track each; decoded root translation checked; live ground contact unverified')
