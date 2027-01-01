"""Scene-aware RUNVI variants. Parameters describe the intent of a move,
not frame data from the SA mod. The compiler supplies the measured limb lengths.
"""
def expand(out,legacy,curve,ease):
    src={**legacy,**out}
    def make(name,base,duration):
        keys=[]
        for i in range(round(duration*60)+1):
            u=i/round(duration*60)
            a=curve(src[base][1],u)
            w=ease(.13,.38,u)*(1-ease(.63,.87,u))
            if name=='frog':
                a[2]+=17*w;a[3]+=8*w;a[4]=a[4]*(1-w)+145*w;a[5]=a[5]*(1-w)+143*w
                a[6]+=24*w;a[7]+=22*w;a[10]+=23*w
            if name=='gainerfull':
                a[2]+=38*ease(.08,.21,u)*(1-ease(.22,.41,u));a[6]-=19*w
            if name=='cork':
                a[2]+=32*w;a[5]+=24*w;a[6]+=9*w;a[7]-=12*w;a[10]+=23*w
            if name in ('inward','inside'):
                a[0]*=-1;a[1]+=4*w;a[10]+=7*w
            if name=='wallfront':
                a[0]*=1-2*ease(.20,.28,u)
            if name=='wallside':
                a[10]+=10*w
            if name in ('doubleback','doublewall'):
                phase=ease(.23 if name=='doublewall' else .12,.88,u)
                enter=ease(.20 if name=='doublewall' else .11,.35,u)
                exit=ease(.70,.88,u)
                a[0]=a[0]*(1-enter)+720*phase*enter
                for j,y in enumerate((19,116,117,135,136,56,54,56,57,10),1):
                    a[j]+= (y-a[j])*enter*(1-exit)
            if name in ('wallfull','wall720'):
                for j,y in enumerate((5,12,14,18,24,22,19,106,108,7),1):
                    a[j]+=(y-a[j])*w
            keys.append([u]+a)
        out[name]=(duration,keys)
    for name,base,duration in [
        ('frog','gainer',1.15),('gainerfull','backfull',1.20),('cork','backfull',1.20),
        ('inward','droptuck',1.15),('inside','sideleft',1.10),
        ('doubleback','back',1.50),
        ('wallfront','wallback',1.35),('wallside','wallback',1.35),
        ('wallfull','wallback',1.40),('wall720','wallback',1.55),
        ('doublewall','wallback',1.60)]:
        make(name,base,duration)
    # Two distinct rotations in one flight. The shoulders turn in the layout.
    # Keep unwrapped pitch continuous while drawing the knees in for flip 2.
    out['fullback']=(1.6,[
        (0,0,0,0,0,0,0,0,0,0,0,6),
        (.080,1,9,29,27,45,43,-21,-18,17,14,9),
        (.154,24,-4,10,9,17,16,114,120,17,15,13),
        (.221,89,-5,3,4,9,10,102,84,36,50,13),
        (.304,171,-1,7,8,11,12,32,23,78,88,6),
        (.388,249,2,11,12,15,16,25,24,84,82,5),
        (.491,350,8,52,51,65,63,53,54,53,54,9),
        (.563,435,17,113,111,131,130,68,69,56,54,9),
        (.647,541,23,134,132,146,146,57,59,68,66,9),
        (.711,619,18,113,111,131,130,62,63,55,55,9),
        (.781,685,8,55,56,62,64,59,57,26,25,14),
        (.848,712,10,24,26,36,37,37,35,16,17,12),
        (.905,719,8,21,22,32,34,20,20,14,14,9),
        (1,720,0,0,0,0,0,0,0,0,0,6)])
    # Short non-inverting vaults. Symmetric support, feet-first and single-hand
    # layouts have different reaches, centre-of-mass inclinations and recoveries.
    neutral=(0,0,0,0,0,0,0,0,0,0,0,6)
    opening=(.14,-14,9,32,27,47,45,67,64,17,15,11)
    landing=(.82,-9,8,36,25,40,45,36,40,16,14,18)
    for name,mid in {
      'monkey':[(.31,-55,6,27,24,64,61,79,79,10,10,14),(.44,-66,13,87,89,106,110,53,53,9,9,19),(.56,-42,17,126,126,140,140,4,4,20,20,29),(.68,-20,13,92,89,95,97,-24,-24,13,13,22)],
      'dash':[(.32,14,6,92,67,66,34,26,28,16,12,23),(.46,32,12,109,108,9,11,-30,-32,6,6,15),(.59,19,12,92,90,12,15,-46,-43,7,7,13),(.69,5,10,66,70,48,45,-19,-15,14,10,20)],
      'speed':[(.31,-28,6,74,29,66,50,68,105,10,20,18),(.44,-39,6,99,41,65,37,42,106,9,22,15),(.56,-33,10,89,50,62,31,21,93,17,25,17),(.69,-15,8,56,32,48,58,5,63,15,27,23)],
      'accuracy':[(.30,-10,6,41,40,49,48,139,139,10,12,12),(.50,-15,12,98,96,111,109,86,87,17,14,12),(.65,-7,7,72,70,75,72,31,26,18,15,16)],
      'bomb':[(.31,-11,11,89,87,110,108,77,78,26,27,14),(.44,17,18,121,123,148,147,53,55,62,60,8),(.63,26,18,122,121,146,144,49,53,56,55,9),(.73,12,13,106,104,125,121,45,50,41,38,10)]}.items():
        out[name]=(.90 if name!='bomb' else 1.1,[neutral,opening,*mid,landing,(1,*neutral[1:])])
    return out
