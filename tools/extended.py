"""RUNVI's own interpretation of the remaining v2.25 keyboard slots.
Angles are in the anatomical frame defined in build_native. A half-turn
on landing is performed by the ped in the runtime, never baked then rewound.
"""
SUPPORTED={'handstand','roundat','flick','backroll'}
PALMS={'palmside','palm','palmblansh','wallroll','steep'}
def extended(source,curve,ease):
    out={}
    idle=(0,0,0,0,0,0,0,0,0,0,0,6)
    def relax(deg):return (1,deg,*idle[2:])
    # Stand to hand balance and back. Vertical translation follows the support plane.
    out['handstand']=(2.4,[idle,(.12,-45,16,72,20,53,16,149,144,12,10,10),
        (.21,-102,12,81,10,24,18,171,173,6,6,11),(.32,-166,4,26,-12,9,7,176,177,4,4,9),
        (.4,-178,2,1,1,3,3,178,177,2,3,8),(.60,-181,1,1,-3,3,3,178,177,2,3,8),
        (.71,-164,5,30,-9,9,8,174,174,5,6,10),(.81,-83,12,83,18,26,23,159,165,12,12,13),
        (.90,-27,13,51,21,55,25,63,58,27,28,16),relax(0)])
    out['palmdrop']=(1.2,[idle,(.14,-22,9,44,21,59,26,98,79,17,31,16),
        (.31,-74,14,66,17,71,43,130,92,16,19,12),(.43,-109,18,74,59,105,84,152,162,24,26,15),
        (.57,-128,17,104,116,122,134,152,152,46,42,13),(.69,-66,14,123,124,149,144,57,58,24,27,14),
        (.81,-21,11,89,86,134,129,26,29,27,24,19),relax(0)])
    out['flick']=(1.1,[idle,(.12,2,8,56,49,77,70,-26,-31,16,13,6),
        (.25,52,-6,9,12,24,21,161,165,12,11,10),(.36,120,-18,-18,-21,12,14,177,178,4,3,9),
        (.48,183,-9,-11,6,4,4,179,179,3,3,10),(.59,240,18,37,32,12,11,170,171,9,9,11),
        (.72,301,16,65,61,36,32,119,124,12,14,14),(.84,348,9,36,35,47,51,32,34,9,11,18),relax(360)])
    out['turn']=(.82,[idle,(.15,-11,8,28,25,43,39,66,14,18,24,20),(.34,1,6,60,42,85,62,41,65,68,77,16),
        (.56,5,2,33,42,49,66,17,41,72,57,21),(.76,-6,8,31,32,47,45,30,53,24,27,47),relax(0)])
    out['flyroll']=(.96,[idle,(.15,-24,7,21,30,47,46,152,151,15,15,15),(.34,-67,2,8,5,22,19,168,169,11,12,11),
        (.51,-76,3,0,1,11,12,145,149,17,18,14),(.66,-52,13,78,66,107,97,95,78,30,48,15),
        (.78,-31,17,94,78,120,109,81,84,49,56,17),relax(0)])
    for name,base,dur in [('monkeygainer','gainer',1.2),('reverse','speed',1.0),('overbah','front',1.15),
                           ('front540','layout',1.35),('tsuka','back',1.3),('wallleg','wallback',1.35),
                           ('wallgainer','wallback',1.40),('rayden','wallflash',1.40),('palm','wallback',1.35),
                           ('palmblansh','wallback',1.40),('steep','wallback',1.45),('palmside','wallside',1.35),
                           ('wallroll','wallside',1.35)]:
        n=round(dur*60)
        keys=[]
        for i in range(n+1):
            u=i/n
            a=curve(source[base][1],u)
            def blend(t,w):
                for j,val in enumerate(t):a[j]+=(val-a[j])*w
            flight=ease(.25,.4,u)*(1-ease(.64,.84,u))
            if name=='monkeygainer':
                a=curve(source[base][1],max(0,(u-.19)/.81))
                blend((-43,15,88,88,110,109,42,44,8,8,19),ease(.055,.205,u)*(1-ease(.205,.355,u)))
            if name=='reverse':
                a[2]-=22*flight;a[3]+=54*flight;a[6]+=39*flight;a[7]-=71*flight
            if name=='overbah':
                a[2]+=11*flight;a[3]-=7*flight;a[10]+=13*flight
                a[6]-=41*ease(.05,.20,u)*(1-ease(.20,.36,u))
            if name=='front540':
                a[6]-=29*flight;a[7]+=34*flight;a[8]+=65*flight;a[9]+=68*flight;a[10]-=14*flight
            if name=='tsuka':
                # Cartwheel-like reaching entry followed by a tucked back flip.
                blend((-36,9,84,-10,89,28,148,119,9,15,11),ease(.075,.16,u)*(1-ease(.16,.31,u)))
            if name in ('wallleg','wallgainer','rayden'):
                w=ease(0,.095,u)*(1-ease(.20,.29,u))
                if name=='wallleg':a[3]-=78*w;a[5]-=30*w;a[6]+=19*w;a[2]+=39*ease(.115,.19,u)*(1-ease(.21,.27,u))
                if name=='wallgainer':a[2]+=54*ease(.20,.30,u)*(1-ease(.31,.51,u));a[4]-=31*flight;a[7]+=31*flight
                if name=='rayden':a[6]+=39*flight;a[7]-=28*flight;a[10]+=35*flight;a[2]+=24*flight
            if name in PALMS:
                reach=ease(0,.093,u)*(1-ease(.205,.31,u))
                blend((-14,4,40,8,69,37,76,76,10,10,13),reach)
                if name in ('palmside','wallroll'):a[7]-=47*reach
                if name=='palmblansh':blend((a[0],-3,3,4,7,7,9,10,9,10,68),flight)
                if name=='wallroll':a[10]+=12*flight;a[6]+=17*flight;a[4]-=29*flight
                if name=='steep':a[6]+=42*flight;a[7]+=39*flight;a[2]-=51*flight;a[3]-=52*flight
            keys.append([u]+a)
        out[name]=(dur,keys)
    return out
