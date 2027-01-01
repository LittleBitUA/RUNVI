"""RUNVI 0.34.0. Build whole-body acrobatics from CMU envelopes and authored controls.
Local hip angles are compensated for spine flex. No BVH root position is applied.
"""
import json
from pathlib import Path

# Signed torso pitch, measured from upright; the shoulders pitch forward during flex.
# Launch and opening are aligned manually to the available flight budget.
SHAPES={
 'droptuck':(1.15,'88_02',[
 (0,0,0,0,0,0,0,0,0,0,0,7),(.12,-9,14,45,44,62,62,-35,-31,18,16,10),
 (.23,34,0,10,10,35,35,138,144,18,16,10),(.37,110,19,115,118,130,129,68,75,45,50,9),
 (.51,196,24,123,121,140,141,48,54,62,67,8),(.63,268,18,107,108,111,112,51,56,53,45,10),
 (.72,310,9,46,45,50,49,57,54,20,24,15),(.81,343,10,58,57,75,74,42,48,21,20,17),
 (.90,356,6,28,27,34,35,20,22,17,16,12),(1,360,0,0,0,0,0,0,0,0,0,6)]),
 'flash':(1.10,'87_03',[
 (0,0,0,0,0,0,0,0,0,0,0,6),(.12,-5,11,41,39,51,51,-28,-26,16,20,12),
 (.23,33,-3,59,6,62,33,101,147,26,19,12),(.34,98,6,113,33,45,99,47,103,23,30,20),
 (.45,153,8,108,92,5,132,25,64,12,47,18),(.55,211,10,72,110,7,135,14,63,12,49,16),
 (.66,278,6,20,78,11,92,2,50,14,32,21),(.77,331,8,32,44,37,52,46,32,15,25,19),
 (.87,351,7,26,28,40,42,30,28,18,20,14),(1,360,0,0,0,0,0,0,0,0,0,6)]),
 'pike':(1.05,None,[
 (0,0,0,0,0,0,0,0,0,0,0,6),(.11,0,12,29,28,46,45,-31,-28,16,16,14),
 (.23,-30,3,13,12,19,19,147,146,10,11,9),(.36,-110,14,93,94,13,12,96,95,13,13,9),
 (.47,-164,23,122,122,5,5,83,83,8,8,6),(.56,-216,22,120,120,6,6,75,75,7,7,6),
 (.68,-295,10,61,60,12,13,44,45,11,11,12),(.79,-339,7,18,17,22,23,25,25,14,14,22),
 (.87,-355,11,29,29,46,46,34,34,13,14,16),(1,-360,0,0,0,0,0,0,0,0,0,6)]),
 'sideright':(1.05,'88_02',[
 (0,0,0,0,0,0,0,0,0,0,0,6),(.12,6,9,24,34,35,50,-16,-10,19,16,24),
 (.23,37,7,52,22,58,36,61,128,25,15,34),(.38,126,19,111,114,132,133,59,75,48,42,15),
 (.54,208,22,123,125,139,142,52,49,61,60,10),(.66,277,12,91,78,111,98,61,45,37,41,18),
 (.79,342,6,29,18,38,28,48,27,18,15,41),(.87,355,9,27,26,44,41,24,23,18,13,22),
 (1,360,0,0,0,0,0,0,0,0,0,6)]),
 'back720':(1.30,'87_03',[
 (0,0,0,0,0,0,0,0,0,0,0,6),(.12,-4,12,36,36,56,55,-24,-28,21,18,15),
 (.22,31,-5,12,9,17,18,139,94,17,32,17),(.34,95,3,13,10,19,17,34,21,92,106,6),
 (.48,174,4,16,13,19,18,14,18,122,114,4),(.60,241,5,19,16,22,20,17,22,109,113,5),
 (.74,313,6,24,21,28,24,31,39,46,37,31),(.84,349,9,29,30,41,44,39,37,28,26,30),
 (1,360,0,0,0,0,0,0,0,0,0,6)])
}

def choreography(curve,ease):
    source=json.loads((Path(__file__).resolve().parents[1]/'assets/cmu_curves.json').read_text())
    out={}
    for clip,(duration,origin,author) in SHAPES.items():
        if not origin:
            out[clip]=(duration,author);continue
        keys=[]
        for frame in range(round(duration*60)+1):
            u=frame/round(duration*60)
            a=curve(author,u)
            m=curve(source[origin]['samples'],u)
            w=ease(.015,.18,u)*(1-ease(.70,.94,u))
            # CMU knees flex relative to upper legs, hip swing relative to torso.
            # Shoulder-plane pitch feeds the root only after spine compensation.
            if clip=='droptuck':
                weights=[.66,0,.70,.70,.77,.77,.20,.20,.43,.43,0]
            elif clip=='sideright':
                weights=[.18,0,.30,.30,.45,.45,.08,.08,.20,.20,0]
            elif clip=='flash':
                weights=[.41,0,.07,.41,.03,.29,.12,.18,.15,.37,0]
            else:
                weights=[.30,0,.05,.05,.09,.09,.10,.12,.08,.08,0]
            flex=a[1]
            targets=[m[0]+flex*.6,flex,m[1]-flex*.6,m[2]-flex*.6,m[3],m[4],m[5],m[6],m[7],m[8],a[10]]
            # Remove projected-arm samples during inversion (near the lateral singularity).
            if .23<=u<=.74:
                weights[6]=weights[7]=0
            else:
                for j in (6,7):weights[j]*=1-ease(.16,.23,u)+ease(.74,.83,u)
            keys.append([u]+[x+(y-x)*w*r for x,y,r in zip(a,targets,weights)])
        out[clip]=(duration,keys)
    dur,keys=out['sideright']
    out['sideleft']=(dur,[[u,-p,s,l,r,kl,kr,al,ar,el,er,d] for u,p,s,r,l,kr,kl,ar,al,er,el,d in keys])
    # Layout is a straight forward somersault. The full is an extended
    # backflip with a slower single twist, one arm opening ahead of the other.
    out['layout']=(1.10,[
      (0,0,0,0,0,0,0,0,0,0,0,6),(.13,-6,13,39,40,59,58,-23,-27,30,25,9),
      (.22,-29,3,18,15,23,20,143,140,16,14,11),(.36,-108,-3,7,5,9,8,142,141,10,8,23),
      (.49,-179,-6,-2,-3,5,6,55,57,12,14,38),(.59,-237,-4,-4,-3,7,6,15,14,8,7,34),
      (.73,-315,4,13,12,19,20,18,19,14,15,28),(.86,-352,12,36,34,51,49,44,42,25,28,14),
      (1,-360,0,0,0,0,0,0,0,0,0,6)])
    full=[]
    for i in range(70):
        u=i/69
        a=curve(out['back720'][1],u)
        sweep=ease(.17,.36,u)*(1-ease(.61,.84,u))
        a[6]+=27*sweep;a[7]-=10*sweep;a[8]-=30*sweep;a[9]-=19*sweep;a[10]+=10*sweep
        full.append([u]+a)
    out['backfull']=(1.15,full)
    # Two alternating feet at the wall, then a single continuous exit.
    # .20 is the push marker. The root never translates or claims contact.
    for name,base in [('wallback','droptuck'),('wallflash','flash'),('wallpike','pike')]:
        keys=[(0,0,0,0,0,0,0,0,0,0,0,6),
              (.055,-6,8,52,12,82,31,21,66,61,71,12),
              (.105,-4,10,101,12,79,45,26,79,61,51,11),
              (.153,2,6,76,71,65,97,69,24,52,64,12),
              (.20,12,3,16,99,40,73,112,56,32,48,12),
              (.245,27,1,18,54,36,40,125,92,27,33,13)]
        for i in range(55):
            u=.29+.71*i/54
            v=.24+.76*i/54
            a=curve(out[base][1],v)
            if base=='pike':a[0]*=-1
            keys.append([u]+a)
        out[name]=(1.35,keys)
    return out
