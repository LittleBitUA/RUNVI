"""RUNVI 0.34.5. Anatomical control points for approach, push, flight and load."""
# phase, root, spine, R/L hip, R/L knee, R/L shoulder, R/L elbow, spread
rest=(0,0,0,0,0,0,0,0,0,0,0,6)
def author(m):
    m['accuracy']=(.9,[rest,
        (.083,-11,13,41,40,54,53,-38,-35,16,15,12),
        (.145,-6,7,20,20,20,21,30,35,18,17,10),
        (.220,-9,4,17,15,19,18,99,101,10,10,11),
        (.335,-14,6,55,51,65,60,115,120,9,9,12),
        (.47,-15,12,104,102,118,116,82,85,14,13,14),
        (.565,-12,9,98,96,99,98,63,67,16,15,16),
        (.696,-6,5,61,60,48,46,38,42,22,22,24),
        (.797,-4,6,34,35,30,29,51,55,18,17,23),
        (.88,-7,9,32,33,47,46,56,60,21,22,18),(1,*rest[1:])])
    m['superman']=(1.,[rest,
        (.096,-7,12,37,30,51,44,-35,-26,21,18,13),
        (.174,-19,4,26,13,36,21,55,71,19,14,17),
        (.26,-48,0,9,-3,17,13,129,139,15,11,16),
        (.37,-79,-5,-2,-8,10,8,159,164,8,7,10),
        (.46,-88,-7,-6,-8,5,6,175,171,4,6,5),
        (.54,-86,-4,-5,-3,7,7,172,168,6,8,7),
        (.63,-69,2,19,14,25,19,137,146,12,11,16),
        (.706,-44,9,49,40,50,46,98,102,20,18,24),
        (.776,-21,13,57,49,63,60,63,67,23,24,26),
        (.854,-9,11,36,32,44,43,38,44,22,20,19),(1,*rest[1:])])
    for clip,sign in [('sideleft',-1),('sideright',1)]:
        keys=[rest,(.095,3,10,34,29,46,38,-23,21,23,28,20),
            (.181,16,5,32,11,29,16,53,132,27,13,44),
            (.27,63,10,71,47,85,57,72,102,28,15,29),
            (.37,118,19,111,112,129,127,59,71,47,43,14),
            (.49,187,23,129,126,144,141,56,51,63,64,9),
            (.591,252,18,110,107,126,117,55,53,53,46,15),
            (.699,308,11,69,56,78,63,42,53,33,31,34),
            (.765,337,9,37,29,46,40,29,33,23,20,44),
            (.842,354,7,20,21,28,31,12,21,22,21,38),
            (.905,359,10,29,32,40,43,18,25,25,28,29),(1,360,*rest[2:])]
        out=[]
        for u,a,s,h,l,k,j,r,w,e,f,b in keys:
            if sign<0:h,l,k,j,r,w,e,f=l,h,j,k,w,r,f,e
            out.append((u,a*sign,s,h,l,k,j,r,w,e,f,b))
        m[clip]=(1.05,out)

# load (degrees of knee flex), balance reach, arm opening, lead leg, takeoff depth
styles={
 'accuracy':(68,49,19,0,58),'front':(61,39,21,1,48),'back':(63,51,24,-1,56),
 'gainer':(54,30,25,1,35),'superman':(66,56,22,1,49),'blansh':(65,40,35,-1,48),
 'droptuck':(66,35,28,-1,43),'flash':(57,32,29,1,38),'pike':(61,41,24,0,49),
 'sideright':(57,22,40,1,43),'sideleft':(57,22,40,-1,43),'back720':(68,33,34,1,55),
 'layout':(56,46,17,0,45),'backfull':(64,47,29,-1,45),'frog':(66,29,33,1,39),
 'gainerfull':(57,38,29,1,41),'cork':(59,24,39,-1,43),'inward':(65,37,21,-1,48),
 'inside':(59,22,33,1,47),'doubleback':(73,54,27,0,61),'fullback':(72,45,31,1,59),
 'monkey':(49,16,24,1,41),'dash':(48,12,29,-1,36),'speed':(42,17,31,1,31),
 'bomb':(68,53,23,0,52),'turn':(54,18,41,-1,48),'flyroll':(68,72,15,1,38),
 'monkeygainer':(64,38,28,1,41),'reverse':(48,17,36,-1,33),'overbah':(61,33,26,-1,48),
 'front540':(67,33,32,1,52),'tsuka':(64,41,30,1,51),
 'wallback':(62,49,22,1,24),'wallflash':(54,31,33,1,26),'wallpike':(60,45,23,-1,27),
 'wallfront':(60,32,22,1,25),'wallside':(59,25,37,1,24),'wallfull':(64,33,31,-1,28),
 'wall720':(69,36,31,1,29),'doublewall':(74,56,24,0,28),'wallleg':(58,34,25,1,22),
 'wallgainer':(57,32,32,1,24),'rayden':(56,21,34,-1,21),'palm':(59,36,30,1,25),
 'palmblansh':(62,29,36,-1,26),'steep':(61,46,26,1,27),'palmside':(56,22,38,-1,27),
 'wallroll':(68,63,18,1,30)}
def phase(c,t,e):
    if c in ('cork','superman','flick','bomb','palmdrop','roundat','backroll'):return t
    if c=='roll':return t+.023*e(.07,.41,t)*(1-e(.61,.94,t))
    if c in ('flick','handstand','palmdrop'):return t+.022*e(.51,.86,t)*(1-e(.86,1,t))
    shift=.043 if c in ('fullback','doubleback','doublewall') else (.065 if c not in ('accuracy','superman') else .045)
    return t+shift*e(.42,.79,t)*(1-e(.79,1,t))
def control(c,t,v,e,wall):
    if c in ('cork','superman','flick','bomb','palmdrop','roundat','backroll'):return v
    if c not in styles:
        # Let the trunk absorb weight after the hands/shoulder leave support.
        w=e(.66,.81,t)*(1-e(.81,.96,t));k={'roll':13,'flick':12,'handstand':6,'palmdrop':9}[c]*w
        for j,d in enumerate((0,.31,.65,.71,1,.95,.53,.39,.34,.41,.13)):v[j]+=d*k
        return v
    load,reach,width,lead,push=styles[c]
    def fade(row,w):
        for j,a in enumerate(row):
            if a!=None:v[j]+=(a-v[j])*w
    if not wall and c not in ('tsuka','fullback','flyroll'):
        step=c in ('gainer','frog','gainerfull','flash','speed','dash','monkey','monkeygainer','flyroll','cork')
        h=lead*(10 if step else 2)
        sweep=lead*(25 if step else 4)
        wind=e(.005,.077,t)*(1-e(.085,.166,t))
        if c in ("accuracy","bomb","frog","turn"):sweep*=.55;wind*=.72
        fade([None,11,push*.725+h,push*.725-h,push+h,push-h,-27-sweep,-27+sweep,22,17,11],wind)
        drive=e(.078,.148,t)*(1-e(.151,.232,t))
        fade([None,4,13+max(0,h*2),13+max(0,-h*2),16+max(0,h),16+max(0,-h),None,None,17,15,None],drive*.82)
    # Unfold the legs before loading them. Pitch is eased out on the original
    # continuous branch, so twists and double rotations cannot unwind.
    balance=e(.662,.818,t)*(1-e(.881,.991,t))
    flex=e(.788,.873,t)
    if c in ('doublewall','fullback','doubleback'): balance=e(.732,.846,t)*(1-e(.892,.996,t))
    d=lead*(2.6 if c!='accuracy' else 0)
    bend=24+(load-24)*flex
    hip=(.61*bend+4)+(4 if c=='accuracy' else 0)*(1-flex)
    catch=[None,6+10*flex,hip+d,hip-d,bend+d,bend-d,reach+3*d-7*(1-flex),reach-3*d-7*(1-flex),19+6*flex,21+5*flex,width+6*(1-flex)]
    fade(catch,balance)
    return v
