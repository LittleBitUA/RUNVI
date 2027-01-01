-- RUNVI 0.35.1 — terrain-aware arcade traversal / Flow HUD.
-- Direct ground takeoff uses a primary clip and time-driven, checked movement.
local TAG = 'RUNVI '
-- RUNVI diagnostics: read-only. VISE log is capped at 256 bytes per call.
-- One delimited row per sampled game frame, plus optional pose landmarks.
local VERSION='0.35.1'
local LOGO='runvi/logo.png'
local diagMode='POSE'
local diag={boneModel=nil,active=false,tick=0,seq=0,sessionNo=0,sid='-',attempt=0,samples=0,pose=0,skips=0,dropped=0,missed=0,failed={},raw='',lastCause='',limit=12000}
local function short(value,max)
    if value==nil then return '-' end
    return tostring(value):gsub('[%c|]',' '):sub(1,max or 48)
end
local function emit(kind,...)
    if not diag.active then return end
    local t={'RUNVI',kind,diag.sid}
    for i=1,select('#',...) do t[#t+1]=short(select(i,...),80) end
    local line=table.concat(t,'|')
    if #line>245 then diag.dropped=diag.dropped+1;return end
    pcall(vise.log,line)
end
local function diagEvent(kind,a,info)
    if not diag.active then return end
    diag.seq=diag.seq+1
    emit('E',diag.seq,diag.tick,kind,a and a.traceId or '-',a and a.kind or '-',a and a.clip or '-',info or '-')
end
local function cycleDiagnostics()
    diagMode=diagMode=='FRAME' and 'POSE' or (diagMode=='POSE' and 'EVENTS' or 'FRAME')
    diagEvent('DIAGNOSTICS',nil,diagMode)
    return diagMode
end

local enabled, padEnabled, padWasConnected = false, true, false
local clipPreview, landingMonitor = false, false
local physicsProbe=false -- Num6: explicit no-animation control, never scores
local pedId, action, landing, arm = nil, nil, nil, nil
local cooldown, comboTime, comboCount = 0, 0, 0
local restoreRequested = false
local flow, totalScore, lastTrick = true, 0, nil
local queue,pendingMode={},nil
local QUEUE_LIMIT,QUEUE_TTL=3,2.4
local function clearQueue() queue={} end
local modeIndex = 2
local function entry(clip,label,ms,points,opts)
    local t={clip=clip,label=label,ms=ms,points=points}
    for k,v in pairs(opts or {}) do t[k]=v end
    return t
end
-- An original motion is not a renamed stock animation. No legacy or uncalibrated ZCD assets are loaded.
local ground={entry('real_jump','Jump',1000,0,{key='1',pad='CROSS',kind='jump'})}
local freestyle={
    entry('fk_front','Front Flip',1000,180,{key='1',pad='CROSS',kind='fk',minimum=.60}),
    entry('fk_back','Backflip',1000,200,{key='2',pad='SQUARE',kind='fk',minimum=.60}),
    entry('fk_gainer','Gainer',1100,240,{key='3',pad='TRIANGLE',kind='fk',minimum=.60}),
    entry('fk_superman','Superman',1250,220,{key='4',pad='CIRCLE',kind='fk',minimum=.49}),
    entry('fk_blansh','Blansh',1100,260,{key='5',pad='DPAD_UP',kind='fk',minimum=.62,ledge=true}),
    entry('fk_sideleft','Side Flip L',1050,215,{key='7',pad='DPAD_LEFT',kind='fk',minimum=.59,added32=true}),
    entry('fk_sideright','Side Flip R',1050,215,{key='8',pad='DPAD_RIGHT',kind='fk',minimum=.59,added32=true}),
    entry('fk_pike','Front Pike',1050,240,{key='9',pad='R1+CROSS',kind='fk',minimum=.61,added32=true}),
    entry('fk_flash','Flash Kick',1100,280,{key='0',pad='R1+SQUARE',kind='fk',minimum=.64,added32=true}),
    entry('fk_back720','Backflip 720',1300,420,{key='U',pad='R1+TRIANGLE',kind='fk',minimum=.79,added32=true,runup=2.6,twist=720}),
    entry('fk_droptuck','Drop Tuck',1150,310,{key='I',pad='R1+CIRCLE',kind='fk',minimum=.65,added32=true,ledge=true}),
}
-- Independent banks. IDs are stable across renaming and bindings never
-- change while an action is in flight. User Mode starts with the full bank.
local function slot(t,key,pad)
    local r={};for k,v in pairs(t) do r[k]=v end
    r.key=key;r.pad=pad;r.added33=true
    return r
end
local wallBank={
    entry('fk_wallback','Wall Backflip',1350,330,{key='1',pad='CROSS',kind='fk',wall=true,added33=true}),
    entry('fk_wallflash','Wall Flash Kick',1350,390,{key='2',pad='SQUARE',kind='fk',wall=true,added33=true}),
    entry('fk_wallpike','Wall Pike',1350,365,{key='3',pad='TRIANGLE',kind='fk',wall=true,added33=true})}
local tricking={
    entry('fk_backfull','Back Full',1150,310,{key='1',pad='CROSS',kind='fk',twist=360,added33=true}),
    slot(freestyle[9],'2','SQUARE'),
    slot(freestyle[10],'3','TRIANGLE'),
    entry('fk_layout','Front Layout',1100,250,{key='4',pad='CIRCLE',kind='fk',added33=true}),
    slot(freestyle[8],'5','DPAD_UP'),
    slot(freestyle[6],'7','DPAD_LEFT'),slot(freestyle[7],'8','DPAD_RIGHT'),
    slot(freestyle[3],'9','R1+TRIANGLE'),slot(freestyle[2],'0','R1+SQUARE')}
ground[2]=slot(wallBank[1],'2','SQUARE')
ground[3]=slot(wallBank[2],'3','TRIANGLE')
ground[4]=slot(freestyle[1],'4','CIRCLE')
ground[5]=slot(wallBank[3],'5','R1+CIRCLE')
local allMoves={}
for _,tr in ipairs(freestyle) do allMoves[#allMoves+1]=tr end
allMoves[#allMoves+1]=slot(tricking[1],'O','R1+DPAD_LEFT')
allMoves[#allMoves+1]=slot(tricking[4],'P','R1+DPAD_RIGHT')
allMoves[#allMoves+1]=slot(wallBank[1],'J','R1+DPAD_UP')
allMoves[#allMoves+1]=slot(wallBank[2],'K','R1+DPAD_DOWN')
allMoves[#allMoves+1]=slot(wallBank[3],'L','R1+L1')
-- Keyboard positions from the user's FRS v2.25 menu/GXT. Never assign a
-- placeholder to a slot whose original action is not implemented.
local banks={
 [1]={['@roll']='C',fk_accuracy='1',fk_monkey='Q',fk_dash='2',fk_speed='R',real_jump='SPACE',fk_wallback='V',fk_wallflash='B',fk_wallpike='N',fk_front='Z'},
 [2]={fk_back='1',fk_cork='6',fk_front='8',fk_sideright='Q',fk_backfull='Y',fk_back720='U',fk_frog='I',
      fk_gainerfull='P',fk_gainer='L',fk_inward='H',fk_inside='J',fk_blansh='M',fk_superman='N',fk_bomb='5',
      fk_sideleft='Z',fk_layout='V',fk_pike='B',fk_flash='O',fk_droptuck='K',fk_doubleback='0',['@roll']='C'},
 [3]={fk_doubleback='2',fk_backfull='3',fk_back720='4',fk_blansh='5',fk_fullback='6',fk_sideright='8',fk_sideleft='7',fk_gainer='9',fk_back='0',fk_flash='O',fk_pike='B',fk_layout='V',['@roll']='C'},
 [5]={fk_wallfront='1',fk_wallside='2',fk_doublewall='9',fk_wallback='0',fk_wallfull='Q',fk_wall720='E',fk_wallflash='V',fk_wallpike='B',['@roll']='C'}
}
-- Keep ordinary jump on numpad +. Space belongs to the game.
banks[1].real_jump=''
local function addFlow(group,name,label,ms,points,runviKey,pad,flags)
    local t=entry('fk_'..name,label,ms,points,flags)
    t.kind='fk';t.key=runviKey;t.pad=pad;t.added34=true
    group[#group+1]=t
    allMoves[#allMoves+1]=slot(t,'','')
    return t
end
addFlow(ground,'monkey','Monkey',900,185,'Q','DPAD_LEFT',{vault=true,nonflip=true})
addFlow(ground,'dash','Dash',900,185,'E','DPAD_RIGHT',{vault=true,nonflip=true})
addFlow(ground,'speed','Speed Vault',900,165,'R','R1+CROSS',{vault=true,nonflip=true})
addFlow(ground,'accuracy','Accuracy',900,110,'Z','R1+SQUARE',{nonflip=true})
addFlow(freestyle,'cork','Cork',1200,315,'Z','R1+DPAD_LEFT',{twist=360,runup=1.8})
addFlow(freestyle,'frog','Frog Gainer',1150,275,'','R1+DPAD_RIGHT')
addFlow(freestyle,'gainerfull','Gainer 360',1200,340,'G','R1+DPAD_UP',{twist=360})
addFlow(freestyle,'inward','Inward Front',1150,295,'H','R1+DPAD_DOWN',{ledge=true})
addFlow(freestyle,'inside','Inward Side',1100,305,'J','R1+L1',{ledge=true})
addFlow(freestyle,'bomb','Lazy Bomb',1400,190,'B','',{nonflip=true,waterOnly=true})
local dbl=addFlow(tricking,'doubleback','Double Backflip',1500,420,'B','R1+CROSS',{turns=2})
addFlow(tricking,'fullback','Back Full + Back',1600,475,'N','R1+CIRCLE',{turns=2,twist=360})
addFlow(wallBank,'wallfront','Wall Front',1350,340,'4','CIRCLE',{wall=true})
addFlow(wallBank,'wallside','Wall Sideflip',1350,360,'5','DPAD_LEFT',{wall=true})
addFlow(wallBank,'wallfull','WallFlip 360',1400,405,'Q','DPAD_UP',{wall=true,twist=360})
addFlow(wallBank,'wall720','WallFlip 720',1550,495,'E','DPAD_RIGHT',{wall=true,twist=720})
addFlow(wallBank,'doublewall','Double WallFlip',1600,510,'9','R1+CROSS',{wall=true,turns=2})
freestyle[#freestyle+1]=slot(tricking[1],'Y','')
freestyle[#freestyle+1]=slot(tricking[4],'V','')
freestyle[#freestyle+1]=slot(dbl,'','')
tricking[#tricking+1]=slot(freestyle[5],'M','R1+DPAD_UP')
local function extend(i,group,clip,label,ms,pts,key,flags,pad)
    addFlow(group,clip,label,ms,pts,'',pad or '',flags)
    banks[i]['fk_'..clip]=key
end
extend(1,ground,'handstand','Handstand',2400,135,'4',{support=true,nonflip=true},'R1+TRIANGLE')
extend(1,ground,'turn','Rotate 180',820,80,'X',{pivot=true,nonflip=true},'R1+DPAD_RIGHT')
extend(1,ground,'monkeygainer','Monkey Gainer',1200,325,'E',{vault=true},'R1+DPAD_UP')
extend(1,ground,'reverse','Reverse Vault',1000,245,'3',{vault=true,nonflip=true},'R1+DPAD_LEFT')
extend(2,freestyle,'overbah','Overbah',1150,240,'2',{})
extend(2,freestyle,'front540','Frontflip 540',1350,405,'E',{pivot=true,twist=360,runup=1.8})
extend(2,freestyle,'flyroll','Flyroll',960,195,'3',{nonflip=true,intoRoll=true,runup=1.8})
extend(2,freestyle,'tsuka','Tsukahara',1300,350,'4',{pivot=true,runup=1.8})
extend(2,freestyle,'palmdrop','Palm Drop',1700,135,'7',{ledge=true,lip=true})
extend(3,tricking,'flick','Flick',950,180,'1',{support=true},'R1+DPAD_LEFT')
extend(3,tricking,'roundat','RoundAt',1000,170,'T',{support=true,nonflip=true,round=true},'R1+DPAD_RIGHT')
tricking[#tricking].key='T'
extend(5,wallBank,'wallleg','Wall Flip 1 Leg',1350,300,'3',{wall=true,oneLeg=true},'R1+SQUARE')
extend(5,wallBank,'wallgainer','Wall Gainer',1400,355,'4',{wall=true},'R1+TRIANGLE')
extend(5,wallBank,'rayden','Rayden',1400,390,'5',{wall=true},'R1+CIRCLE')
extend(5,wallBank,'palmside','Side Palmflip',1350,350,'6',{wall=true,palm=true,single=true},'R1+DPAD_LEFT')
extend(5,wallBank,'palm','Palmflip',1350,355,'7',{wall=true,palm=true},'R1+DPAD_UP')
extend(5,wallBank,'palmblansh','Palmflip Blansh',1400,410,'8',{wall=true,palm=true},'R1+DPAD_RIGHT')
extend(5,wallBank,'wallroll','Roll on Wall',1350,305,'R',{wall=true,palm=true,single=true},'R1+DPAD_DOWN')
extend(5,wallBank,'steep','Steep Palmflip',1450,380,'T',{wall=true,palm=true},'R1+L1')

local modes={
    {name='PARKOUR',tricks=ground},
    {name='FREERUNNING',tricks=freestyle},
    {name='TRICKING',tricks=tricking},
    {name='WATERSPLASH',tricks={}},
    {name='WALL FLIPS',tricks=wallBank},
    {name='USER MODE',tricks=allMoves}}
local function currentMode() return modes[modeIndex] end

local hud={visible=false}
-- One renderer-independent presentation model. Only the tick mutates game state.
local U={assist=false,backend=nil,captureKey=nil,device=nil,drawError=nil,drawErrorLogged=false,
    errorLogged=false,exitHeld=nil,fontCount=0,fontRetry=nil,forceNative=false,locking=false,logoReported=false,
    settings={scale=100,position=1,logo=true,mode=true,trick=true,combo=true,next=true,background=false,native=true,rumble=true,rumbleScale=70,frs=false,splash=true,spring=true,rollAssist=true,directLaunch=true,l1Assist=true,motion=true,uk=false},
    lastDraw=-1000,rendered=false,tab=1,row=1,profile=2,open=false,pick=nil,message='',age=0,
    nativeAge=0,nativeKey=nil,logoKey=nil,logoTried=false,award=0,awardAge=0,noticePending=nil,fonts={}}
U.positions={'Top right','Top left','Top center','Bottom right'}
U.colors={{.56,.86,.52},{1,.34,.60},{1,.68,.24},{.25,.85,1},{.71,.61,1},{.31,.96,.83}}
U.modeDesc={'Jump, vault, ledge, wall exits.','Free flips and roof gaps.','RoundAt, Flick and connected flips.','Under development; disabled.','Run at a wall, step up, flip.','All tricks on your own keys.'}
U.trickDesc={fk_wallback='Wall steps into a back tuck',fk_wallflash='Wall steps into a flash kick',
    fk_wallpike='Wall steps into a back pike',fk_backfull='Backflip with one twist',fk_layout='Straight front somersault',fk_front='Forward rotation and travel',fk_back='Backward rotation and travel',fk_gainer='Backward rotation, forward travel',fk_superman='Long reach, tuck, front flip',fk_blansh='Backward launch from a drop',fk_sideleft='Left rotation and takeoff',fk_sideright='Right rotation and takeoff',
    fk_pike='Forward fold with straight legs',fk_flash='Backflip with a single kick',fk_back720='Backflip with two twists',
    fk_droptuck='Tuck off a ledge behind you',real_jump='Native jump'}

-- Controller output uses only the game's documented finite-duration shake.
-- Adaptive-trigger effect IDs/semantics are unverified; no raw HID output,
-- SDL handle takeover, or guessed PAD::_SET_PAD_TRIGGER_EFFECT call.
local H={held={},axes={},edges={},blocked={},remaining=0,fault=false,menuBlocked=false}
H.push={fk_monkey={66,87},fk_dash={64,75},fk_speed={55,74},fk_accuracy={58,67},fk_doubleback={108,122},fk_fullback={110,125},fk_cork={82,103},fk_frog={86,98},fk_gainerfull={96,111},fk_wallback={88,108},fk_wallflash={95,114},fk_wallpike={88,111},fk_layout={76,90},fk_backfull={99,110},fk_front={65,78},fk_back={78,94},fk_gainer={88,108},fk_superman={98,100},fk_blansh={92,118},
    fk_sideleft={70,86},fk_sideright={70,86},fk_flash={86,106},fk_pike={74,88},fk_back720={110,125},fk_droptuck={81,98}}
local fontAtlas, fontFace, glyphIndex, atlasAge=nil,nil,nil,0
for id,text in pairs({
    fk_monkey='Run at a rail 0.64-1.18 m high',fk_monkeygainer='Vault then flip over a low rail',
    fk_dash='Feet-first over a low rail',fk_speed='One-hand vault over a low rail',fk_reverse='Spin across a low rail',
    fk_turn='Half turn during a jump',fk_accuracy='Short precision jump',
    fk_handstand='Stand still on level ground',fk_flick='Back handspring / clear 3 m behind',fk_palmdrop='Face the edge / drop 1.35-5.2 m',fk_roundat='Forward handspring with half turn',
    fk_bomb='Hold tuck into deep water',fk_overbah='Front tuck travelling backward',fk_flyroll='Run, dive, roll on touchdown',
    fk_front540='Twist and land reversed',fk_tsuka='Run, turn and tuck',fk_cork='Standing or running corkscrew',
    fk_inside='Face away from a drop',fk_inward='Face away from a drop',fk_wallleg='Single foot push from a wall',
    fk_palm='Approach a wall hands first',fk_steep='Palm push and a high exit',
    ['@roll']='Press just before ground contact'}) do U.trickDesc[id]=text end
local statusText,statusTime='READY',0
local noticeId=nil
local function feedback(text)
    statusText,statusTime=tostring(text),2.5
    U.noticePending=statusText
end
-- Direct bindings. Each mode is a separate profile; menus edit profiles, never select a trick for play.
local modeIds={'ground','freestyle','tricking','watersplash','wallflips','user'}
local traversal={
    {id='@jump',label='Native Jump',key='F9',keyboard='ADD',pad='L1'},
    {id='@vault',label='Vault / Climb',key='F10',keyboard='SUBTRACT',pad='R1'},
    {id='@ledge',label='Ledge / Mantle',key='F5',keyboard='NUMPAD1'},
    {id='@roll',label='Landing Roll',key='@ROLL',keyboard='6',pad='DPAD_DOWN'}
}
-- Internal command IDs remain stable; physical keys are separately configurable.
-- No function key is bound by default (Tequila launcher and many mods use them).
local reservedKeys={'F6','NUMPAD0','NUMPAD5','F1','F3','F2','NUMPAD2','@MODIFIER','NUMPAD4','NUMPAD7','NUMPAD9','F8','NUMPAD6','@MENU'}
local systemDefaults={F6='HOME',F3='END',F1='PAGEUP',F2='PAGEDOWN',F8='PAUSE',
    NUMPAD0='NUMPAD0',NUMPAD2='NUMPAD2',NUMPAD4='NUMPAD4',NUMPAD5='NUMPAD5',
    NUMPAD7='NUMPAD7',NUMPAD9='NUMPAD9',NUMPAD6='NUMPAD6',['@MENU']='NUMPAD8',['@MODIFIER']='DELETE'}
local systemLabels={F6='Enable / Disable RUNVI',F3='Capture 78-bone rig / Mark',F1='Telemetry',F2='Ray diagnostic',F8='Arm manual',
    NUMPAD0='Cancel',NUMPAD2='Controller enable',NUMPAD4='Stationary clip preview (no jump)',NUMPAD5='Next mode',
    NUMPAD7='Landing monitor',NUMPAD9='Flow toggle',NUMPAD6='Physics-only A/B diagnostic',['@MENU']='RUNVI menu',['@MODIFIER']='Touchpad / Create modifier'}
local systemMap,fixedSet={},{}
for k,v in pairs(systemDefaults) do systemMap[k]=v;fixedSet[v]=true end
local padModifier='SHARE'
local padFault=false
local function rebuildFixed()
    fixedSet={}
    for _,v in pairs(systemMap) do fixedSet[v]=true end
end
local padOptions={'CROSS','SQUARE','TRIANGLE','CIRCLE','DPAD_UP','DPAD_LEFT','DPAD_RIGHT','DPAD_DOWN','L2','R2','L1','R1','OPTIONS','SHARE'}
local basePadCount=#padOptions
local padButtons={}
for i=1,basePadCount do padButtons[i]=padOptions[i] end
-- R1 is a momentary second layer, not a new mode. R1 tap still performs its base binding.
for _,key in ipairs(padButtons) do if key~='R1' then padOptions[#padOptions+1]='R1+'..key end end
local padSet={}
for _,k in ipairs(padOptions) do padSet[k]=true end
local keyboardOptions={}
for i=1,10 do keyboardOptions[#keyboardOptions+1]=tostring(i%10) end
for i=65,90 do keyboardOptions[#keyboardOptions+1]=string.char(i) end
for _,k in ipairs({'F1','F2','F3','F4','F5','F6','F7','F8','F9','F10','F11','F12','DELETE','PAUSE','NUMPAD0','NUMPAD2','NUMPAD4','NUMPAD5','NUMPAD7','NUMPAD9','NUMPAD1','NUMPAD3','NUMPAD6','NUMPAD8','MULTIPLY','ADD','SUBTRACT','DECIMAL','DIVIDE','HOME','END','PAGEUP','PAGEDOWN','SEMICOLON','COMMA','PERIOD','SLASH','LBRACKET','RBRACKET','APOSTROPHE','GRAVE'}) do keyboardOptions[#keyboardOptions+1]=k end
local keyboardSet={}
for _,k in ipairs(keyboardOptions) do keyboardSet[k]=true end
local labelOf={}
local rows={}
for i,m in ipairs(modes) do
    local r={}
    for _,tr in ipairs(m.tricks) do
        r[#r+1]={id=tr.clip,label=tr.label,tr=tr}
        labelOf[tr.clip]=tr.label
    end
    for _,t in ipairs(traversal) do r[#r+1]=t;labelOf[t.id]=t.label end
    local function extra(tr,pad)
        local id='@trigger_'..tr.clip:sub(4)
        r[#r+1]={id=id,label=tr.label..' (extra)',tr=tr,keyboard='',pad=pad,alias=true}
        labelOf[id]=tr.label..' (extra)'
    end
    if i==2 or i==6 then
        extra(freestyle[2],'L2');extra(freestyle[1],'R2')
        extra(freestyle[3],'R1+L2');extra(freestyle[4],'R1+R2')
    elseif i==5 then
        extra(wallBank[2],'L2');extra(wallBank[1],'R2');extra(wallBank[3],'R1+R2')
    elseif i==3 then
        extra(tricking[1],'L2');extra(tricking[4],'R2');extra(tricking[2],'R1+L2');extra(tricking[3],'R1+R2')
    elseif i==1 then
        extra(ground[2],'L2');extra(ground[4],'R2')
    end
    rows[modeIds[i]]=r
end
for k,v in pairs(systemLabels) do labelOf[k]=v end
local function defaultProfile(i)
    local result={}
    for j,tr in ipairs(modes[i].tricks) do result[tr.clip]={keyboard=tr.key or tostring(j%10),pad=tr.pad or padOptions[j]} end
    for _,t in ipairs(traversal) do result[t.id]={keyboard=t.keyboard,pad=t.pad or ''} end
    for _,r in ipairs(rows[modeIds[i]]) do
        if r.alias then result[r.id]={keyboard='',pad=r.pad} end
    end
    if i==1 then
        result['@ledge'].pad='DPAD_UP'
    elseif i==4 then
        result['@roll'].pad='';result['@roll'].keyboard=''
    end
    for _,b in pairs(result) do if fixedSet[b.keyboard] then b.keyboard='' end end
    return result
end
local function defaults()
    local p={}
    for i,id in ipairs(modeIds) do p[id]=defaultProfile(i) end
    return p
end
local profiles=defaults()
local suppressNative=true
local function validInput(device,key)
    return type(key)=='string' and (key=='' or (device=='keyboard' and keyboardSet[key] and not fixedSet[key]) or (device=='pad' and padSet[key]))==true
end
local function loadProfiles()
    if not vise.storage or not vise.storage.get then return end
    local ok,data=pcall(vise.storage.get,'native_bindings_v1')
    if not ok or type(data)~='table' or (data.version~=1 and data.version~=2 and data.version~=3) or type(data.profiles)~='table' then return end
    if data.version==3 and type(data.system)=='table' then
        local candidate,seen,good={},{},true
        for _,id in ipairs(reservedKeys) do
            local k=data.system[id]
            if (id=='NUMPAD6' or id=='@MENU') and k==nil then
                local occupied={}
                for _,old in pairs(data.system) do occupied[old]=true end
                for _,pr in pairs(data.profiles) do if type(pr)=='table' then for _,b in pairs(pr) do if type(b)=='table' and b.keyboard then occupied[b.keyboard]=true end end end end
                local candidates=id=='@MENU' and {'NUMPAD8','DECIMAL','DIVIDE','COMMA','PERIOD','SLASH','GRAVE','F4'} or {'NUMPAD6','NUMPAD8','DECIMAL','DIVIDE','COMMA','PERIOD','SLASH','GRAVE'}
                for _,candidateKey in ipairs(candidates) do
                    if not occupied[candidateKey] and not seen[candidateKey] then k=candidateKey;break end
                end
            end
            if type(k)~='string' or not keyboardSet[k] or seen[k] then good=false;break end
            candidate[id]=k;seen[k]=true
        end
        if good then systemMap=candidate;rebuildFixed();profiles=defaults() end
    end
    for i,id in ipairs(modeIds) do
        local src=data.profiles[id] or (id=='user' and data.profiles.rooftop)
        if type(src)=='table' then
            local candidate,seenK,seenP={}, {}, {}
            local good=true
            local missing={}
            for _,row in ipairs(rows[id]) do
                local b=src[row.id]
                if b==nil and ((row.tr and (row.tr.added32 or row.tr.added33 or row.tr.added34)) or row.id=='@roll' or row.alias or (data.version==1 and row.tr and row.tr.dict)) then missing[#missing+1]=row
                elseif type(b)~='table' or type(b.keyboard)~='string' or (b.keyboard~='' and not keyboardSet[b.keyboard]) or not validInput('pad',b.pad) then good=false;break
                else
                    local key=b.keyboard
                    -- Old unedited traversal defaults used physical F keys. Retain deliberate custom values.
                    if data.version~=3 and row.keyboard and key==row.key then
                        local taken=false
                        for other,bind in pairs(src) do if other~=row.id and type(bind)=='table' and bind.keyboard==row.keyboard then taken=true end end
                        key=taken and '' or row.keyboard
                    end
                    if fixedSet[key] then key='' end
                    if (key~='' and seenK[key]) or (b.pad~='' and seenP[b.pad]) then good=false;break end
                    if key~='' then seenK[key]=true end
                    if b.pad~='' then seenP[b.pad]=true end
                    candidate[row.id]={keyboard=key,pad=b.pad,otherKey=type(b.otherKey)=='string' and (b.otherKey=='' or keyboardSet[b.otherKey]) and b.otherKey or nil}
                end
            end
            if good then
                local defaultsForMode=defaultProfile(i)
                for _,row in ipairs(missing) do
                    local b=defaultsForMode[row.id]
                    local k,p=b.keyboard,b.pad
                    if fixedSet[k] or seenK[k] then k='' elseif k~='' then seenK[k]=true end
                    if seenP[p] then p='' elseif p~='' then seenP[p]=true end
                    candidate[row.id]={keyboard=k,pad=p}
                end
                profiles[id]=candidate
            end
        end
    end
    if type(data.display)=='table' then
        U.savedLayout=type(data.display.frs)=='boolean'
        for k,v in pairs(U.settings) do
            local d=data.display[k]
            if type(v)=='boolean' and type(d)=='boolean' then U.settings[k]=d
            elseif k=='scale' and type(d)=='number' and d==math.floor(d) and d>=70 and d<=130 then U.settings[k]=d
            elseif k=='rumbleScale' and type(d)=='number' and d==math.floor(d) and d>=10 and d<=100 then U.settings[k]=d
            elseif k=='position' and type(d)=='number' and d==math.floor(d) and d>=1 and d<=#U.positions then U.settings[k]=d end
        end
    end
    if type(data.suppressNative)=='boolean' then suppressNative=data.suppressNative end
    if data.padModifier=='SHARE' then
        local conflict=false
        for _,pr in pairs(profiles) do for _,b in pairs(pr) do if b.pad=='SHARE' or b.pad=='R1+SHARE' then conflict=true end end end
        if not conflict then padModifier='SHARE' else padModifier='TOUCHPAD' end
    elseif data.padModifier=='TOUCHPAD' then padModifier='TOUCHPAD'
    end
    if padModifier=='SHARE' then
        for _,pr in pairs(profiles) do for _,b in pairs(pr) do if b.pad=='SHARE' or b.pad=='R1+SHARE' then padModifier='TOUCHPAD' end end end
    end
end
loadProfiles()
function U.swapKeys(i,on)
    if not banks[i] then return end
    local pr=profiles[modeIds[i]]
    local legacy=defaultProfile(i)
    local used={}
    for _,r in ipairs(rows[modeIds[i]]) do
        local b=pr[r.id]
        local k=b.otherKey
        if k==nil then
            k=legacy[r.id].keyboard
            if on then k=banks[i][r.id] or (not r.tr and k or '') end
        end
        if fixedSet[k] or used[k] then k='' end
        if k~='' then used[k]=true end
        b.otherKey,b.keyboard=b.keyboard,k
    end
end
function U.layout(on)
    if U.settings.frs==on then return end
    for i in pairs(banks) do U.swapKeys(i,on) end
    U.settings.frs=on
end
if not U.savedLayout then U.layout(true) end
local function saveProfiles()
    if not vise.storage or not vise.storage.set then return false end
    local ok,result=pcall(vise.storage.set,'native_bindings_v1',{version=3,profiles=profiles,suppressNative=suppressNative,system=systemMap,padModifier=padModifier,display=U.settings})
    return ok and result==true
end
local menuProfile,menuPicker,menuIntent,menuHeartbeat,menuGrace,menuMessage=2,nil,nil,false,0,''
local function setBinding(id,row,device,key)
    local profile=profiles[id]
    if not profile or not profile[row] or (device~='keyboard' and device~='pad') or not validInput(device,key) then return false,'Invalid binding' end
    if device=='pad' and padModifier=='SHARE' and (key=='SHARE' or key=='R1+SHARE') then return false,'Create is the current modifier' end
    local old=profile[row][device]
    local conflict=nil
    if key~='' then
        for _,r in ipairs(rows[id]) do
            if r.id~=row and profile[r.id][device]==key then conflict=r.id;break end
        end
    end
    -- Atomic swap rather than silently losing the other binding; empty remains unbound.
    local copy={}
    for k,b in pairs(profile) do copy[k]={keyboard=b.keyboard,pad=b.pad,otherKey=b.otherKey} end
    copy[row][device]=key
    if conflict then copy[conflict][device]=old end
    profiles[id]=copy
    local saved=saveProfiles()
    local msg=conflict and ('Swapped with '..labelOf[conflict]) or ('Bound '..labelOf[row]..' to '..(key~='' and key or 'Unbound'))
    return true,msg..(saved and ' | Saved' or ' | Session only (save failed)')
end
local function setSystem(id,key,checkOnly)
    if not systemMap[id] or type(key)~='string' or not keyboardSet[key] then return false,'Invalid system key' end
    if systemMap[id]==key then return true,'Unchanged' end
    for i,profile in pairs(profiles) do
        for row,b in pairs(profile) do if b.keyboard==key or b.otherKey==key then return false,'Used by '..labelOf[row]..' ('..i..')' end end
    end
    for i=1,#modes do for _,b in pairs(defaultProfile(i)) do if b.keyboard==key or b.otherKey==key then return false,'Reserved by a default trick / traversal' end end end
    if checkOnly then return true end
    local old=systemMap[id]
    for other,k in pairs(systemMap) do if other~=id and k==key then systemMap[other]=old;break end end
    systemMap[id]=key;rebuildFixed()
    local saved=saveProfiles()
    return true,systemLabels[id]..': '..key..(saved and ' | Saved' or ' | Session only')
end
local function setModifier(value)
    if value~='TOUCHPAD' and value~='SHARE' then return false,'Unknown modifier' end
    if value=='SHARE' then
        for _,profile in pairs(profiles) do for _,b in pairs(profile) do
            if b.pad=='SHARE' or b.pad=='R1+SHARE' then return false,'Unbind Create / SHARE from tricks first' end
        end end
    end
    padModifier=value
    local saved=saveProfiles()
    diagEvent('MODIFIER_SETTING',nil,padModifier)
    return true,'Controller modifier: '..padModifier..(saved and ' | Saved' or ' | Session only')
end
local function applyMenu()
    local req=menuIntent;menuIntent=nil
    if not req then return false end
    U.rowCache=nil
    if req.kind=='bind' then local _,msg=setBinding(req.profile,req.row,req.device,req.key);menuMessage=msg
    elseif req.kind=='system' then local _,msg=setSystem(req.row,req.key);menuMessage=msg
    elseif req.kind=='modifier' then local _,msg=setModifier(req.value);menuMessage=msg
    elseif req.kind=='reset' and modeIds[req.index] then
        profiles[modeIds[req.index]]=defaultProfile(req.index)
        if U.settings.frs then U.swapKeys(req.index,true) end
        menuMessage=saveProfiles() and 'Profile reset | Saved' or 'Profile reset | Session only'
    elseif req.kind=='mode' and modeIds[req.index] then
        if req.index==4 then menuMessage='Watersplash is in development'
        else U.modeRequest=req.index;menuMessage='Mode: '..modes[req.index].name end
    elseif req.kind=='display' and U.settings[req.field]~=nil then
        local v=U.settings[req.field]
        if req.field=='frs' and type(req.value)=='boolean' then U.layout(req.value)
        elseif type(v)=='boolean' and type(req.value)=='boolean' then U.settings[req.field]=req.value
        elseif req.field=='scale' and type(req.value)=='number' then U.settings.scale=math.max(70,math.min(130,math.floor(req.value)))
        elseif req.field=='rumbleScale' and type(req.value)=='number' then U.settings.rumbleScale=math.max(10,math.min(100,math.floor(req.value)))
        elseif req.field=='position' and type(req.value)=='number' then U.settings.position=math.max(1,math.min(#U.positions,math.floor(req.value))) end
        menuMessage=saveProfiles() and 'Display saved' or 'Display changed | Session only'
    elseif req.kind=='diag' then menuMessage='Telemetry: '..cycleDiagnostics()
    elseif req.kind=='mark' then diagEvent('MARK',nil,'menu test marker');menuMessage='Test marker written'
    elseif req.kind=='suppress' then
        suppressNative=req.value==true
        menuMessage=saveProfiles() and 'Input setting saved' or 'Input setting changed | Session only'
    end
    return true
end
local function drawBindingMenu()
    menuHeartbeat=true
    local ui=vise.ui
    local vw,vh=ui.viewport_size()
    local opts={w=670,h=620}
    if type(vw)=='number' and type(vh)=='number' and vw>=480 and vh>=300 and ui.available() then
        local w=math.min(670,vw-32);local x=math.max(16,vw-w-24);local y=16
        local height=math.min(80,math.max(48,vh*.12))
        ui.draw_rect(x,y,w,height,.048,.032,.075,.96,10)
        local logoW=math.min(w*.62,3*height)
        if not (ui.draw_image and ui.draw_image(LOGO,x+10,y,logoW,logoW/3,1,1,1,1)) then
            ui.draw_text(x+24,y+height*.32,'RUNVI',1,.42,.65,1)
        end
        ui.draw_text(x+logoW+14,y+height*.38,'PLAYTEST  '..VERSION,1,.83,.87,1)
        opts={x=x,y=y+height+6,w=w,h=math.max(160,math.min(690,vh-y-height-22)),no_move=true,no_resize=true}
    end
    vise.ui.window('RUNVI - Controls',function()
        local ui=vise.ui
        ui.text('Direct bindings - no selection required')
        for i,m in ipairs(modes) do if i~=4 then
            if i>1 then ui.same_line() end
            if ui.button((menuProfile==i and '> ' or '')..m.name..'##profile'..i) then menuProfile=i;menuPicker=nil end end
        end
        if ui.button((menuProfile==0 and '> ' or '')..'SYSTEM##system') then menuProfile=0;menuPicker=nil end
        ui.separator()
        ui.text('DualSense: hold '..padModifier..'; hold R1 for the extra layer. Tap R1 for base binding.')
        ui.text('L2 and R2 are configurable per mode.')
        ui.text('Wall Flips: L2 Flash Kick / R2 Backflip / R1 + R2 Pike')
        for _,field in ipairs({'frs','splash','spring','rollAssist','directLaunch'}) do
            if ui.button(field..' '..(U.settings[field] and 'ON' or 'OFF')) then menuIntent={kind='display',field=field,value=not U.settings[field]} end
        end
        if ui.button('Vibration: '..(U.settings.rumble and 'ON' or 'OFF')..'##rumble') then menuIntent={kind='display',field='rumble',value=not U.settings.rumble} end
        ui.same_line()
        if ui.button('Strength: '..U.settings.rumbleScale..'%##rumbleScale') then menuIntent={kind='display',field='rumbleScale',value=U.settings.rumbleScale>=100 and 10 or U.settings.rumbleScale+10} end
        ui.text(padModifier..' + L3: next mode | '..padModifier..' + R3: cancel')
        if ui.button('Modifier: '..padModifier..'##modifier') then menuIntent={kind='modifier',value=padModifier=='TOUCHPAD' and 'SHARE' or 'TOUCHPAD'} end
        if ui.button('Telemetry: '..diagMode..'##diag') then menuIntent={kind='diag'} end
        ui.same_line()
        if ui.button('Mark test##mark') then menuIntent={kind='mark'} end
        ui.text(systemMap.F6..' enable | '..systemMap.F1..' telemetry | '..systemMap.F3..' rig capture')
        if ui.checkbox then
            local value,changed=ui.checkbox('Suppress native chord conflicts',suppressNative)
            if changed then menuIntent={kind='suppress',value=value} end
        end
        local id=modeIds[menuProfile]
        if menuPicker then
            local p=menuPicker
            ui.text('Bind '..labelOf[p.row]..' - '..(p.device=='pad' and 'DualSense' or 'Keyboard'))
            local options=p.device=='pad' and padOptions or keyboardOptions
            for i,key in ipairs(options) do
                if i>1 and (i-1)%6~=0 then ui.same_line() end
                if ui.button(key..'##pick'..i) then
                    menuIntent=p.device=='sys' and {kind='system',row=p.row,key=key} or {kind='bind',profile=p.profile,row=p.row,device=p.device,key=key};menuPicker=nil
                end
            end
            if p.device~='sys' and ui.button('Unbind##clear') then menuIntent={kind='bind',profile=p.profile,row=p.row,device=p.device,key=''};menuPicker=nil end
            ui.same_line();if ui.button('Back##picker') then menuPicker=nil end
        elseif menuProfile==0 then
            for _,cmd in ipairs(reservedKeys) do
                ui.text(systemLabels[cmd]);ui.same_line()
                if ui.button('KB: '..systemMap[cmd]..'##sys'..cmd) then menuPicker={row=cmd,device='sys'} end
            end
        else
            for _,r in ipairs(rows[id]) do
                local b=profiles[id][r.id]
                ui.text(r.label)
                ui.same_line()
                if ui.button('KB: '..(b.keyboard~='' and b.keyboard or '---')..'##kb'..r.id) then menuPicker={profile=id,row=r.id,device='keyboard'} end
                ui.same_line()
                if ui.button('DS: '..(b.pad~='' and b.pad or '---')..'##ds'..r.id) then menuPicker={profile=id,row=r.id,device='pad'} end
            end
            ui.separator()
            if ui.button('Reset this profile##reset') then menuIntent={kind='reset',index=menuProfile} end
        end
        if menuMessage~='' then ui.text(menuMessage) end
    end,opts)
end

-- Secondary settings surface for runners where vise-menu.asi owns Insert.
-- One small dynamic page; each published row has a new generation so a stale click
-- cannot apply a choice to another profile. Uses only SDK menu JSON bridge.
local extId='runvi_controls'
local extActive,extLeft,extView,extPick=false,0,2,nil
U.extTab=1
local extGeneration,extLastRaw,extSession,extSeq=0,nil,nil,0
local extHandlers,extDirty={},true
local function jsonString(s)
    return '"'..s:gsub('\\','\\\\'):gsub('"','\\"'):gsub('[%z\1-\31]',' ')..'"'
end
local function publishExt()
    if not (vise.menu and vise.menu.sync and vise.menu.poll_cmd) then return false end
    local items,handlers={},{}
    local gen=extGeneration+1
    local function row(label,fn,desc)
        local id='g'..gen..'r'..(#items+1)
        items[#items+1]='{"id":'..jsonString(id)..',"label":'..jsonString(label)..',"description":'..jsonString(desc or '')..',"type":"action"}'
        handlers[id]=fn
    end
    if not extActive then
        row('Open RUNVI settings',function() extActive=true;extLeft=30;extPick=nil;U.extTab=1 end,'Modes, Controls and Display. Finish editing to resume RUNVI commands.')
    elseif extPick then
        local p=extPick
        local options=p.device=='pad' and padOptions or keyboardOptions
        row('Back to bindings',function() extPick=nil end)
        if p.device~='sys' then row('Unbind '..labelOf[p.row],function() menuIntent={kind='bind',profile=p.profile,row=p.row,device=p.device,key=''};extPick=nil end) end
        for _,k in ipairs(options) do
            local key=k
            row('Bind '..key,function() menuIntent=p.device=='sys' and {kind='system',row=p.row,key=key} or {kind='bind',profile=p.profile,row=p.row,device=p.device,key=key};extPick=nil end,labelOf[p.row])
        end
    else
        row('Finish editing',function() extActive=false;extPick=nil end,'Gameplay commands resume after closing menu.')
        for i,name in ipairs({'MODES','CONTROLS','DISPLAY','SYSTEM'}) do
            local tab=i
            row((U.extTab==tab and '> ' or '')..name,function() U.extTab=tab end)
        end
        if U.extTab==1 then
            for i,m in ipairs(modes) do if i~=4 then
                local index=i
                row((i==modeIndex and '> ' or '')..m.name..(i==4 and ' [IN DEVELOPMENT]' or ''),
                    function() menuIntent={kind='mode',index=index} end,U.modeDesc[i]) end
            end
        elseif U.extTab==2 then
            for i,m in ipairs(modes) do if i~=4 then
                local index=i;row((i==extView and '> ' or '')..m.name..' bindings',function() extView=index end) end
            end
            row('Modifier: '..padModifier,function() menuIntent={kind='modifier',value=padModifier=='TOUCHPAD' and 'SHARE' or 'TOUCHPAD'} end)
            local id=modeIds[extView]
            for _,r in ipairs(rows[id]) do
                local rowId=r.id
                local b=profiles[id][rowId]
                row(r.label..' | KB: '..(b.keyboard~='' and b.keyboard or '---'),function() extPick={profile=id,row=rowId,device='keyboard'} end)
                row(r.label..' | DS: '..(b.pad~='' and b.pad or '---'),function() extPick={profile=id,row=rowId,device='pad'} end)
            end
            row('Reset this profile',function() menuIntent={kind='reset',index=extView} end)
        elseif U.extTab==3 then
            row('HUD position: '..U.positions[U.settings.position],function() menuIntent={kind='display',field='position',value=U.settings.position%#U.positions+1} end)
            row('HUD scale: '..U.settings.scale..'%',function() menuIntent={kind='display',field='scale',value=U.settings.scale>=130 and 70 or U.settings.scale+10} end)
            for _,f in ipairs({'logo','mode','trick','combo','next','background','native','frs','splash','spring','rollAssist','directLaunch'}) do
                local field=f;row(field..': '..(U.settings[field] and 'ON' or 'OFF'),function() menuIntent={kind='display',field=field,value=not U.settings[field]} end)
            end
        else
            for _,cmd in ipairs(reservedKeys) do
                local rowId=cmd
                row(systemLabels[cmd]..' | KB: '..systemMap[cmd],function() extPick={row=rowId,device='sys'} end)
            end
            row('Vibration: '..(U.settings.rumble and 'ON' or 'OFF'),function() menuIntent={kind='display',field='rumble',value=not U.settings.rumble} end)
            row('Vibration strength: '..U.settings.rumbleScale..'%',function() menuIntent={kind='display',field='rumbleScale',value=U.settings.rumbleScale>=100 and 10 or U.settings.rumbleScale+10} end)
            row('Telemetry: '..diagMode,function() menuIntent={kind='diag'} end)
            row('Mark test',function() menuIntent={kind='mark'} end)
            row('Suppress native chords: '..(suppressNative and 'ON' or 'OFF'),function() menuIntent={kind='suppress',value=not suppressNative} end)
        end
    end
    local desc=menuMessage~='' and menuMessage or (padModifier..' + button; hold R1 for extra layer. Tap R1 for base action. Finish editing when done.')
    local raw='{"menus":[{"id":"'..extId..'","title":"RUNVI - Modes / Controls / Display","description":'..jsonString(desc)..',"items":['..table.concat(items,',')..'] }]}'
    local ok,result=pcall(vise.menu.sync,raw)
    if ok and result==true then extGeneration=gen;extHandlers=handlers;extDirty=false;return true end
    return false
end
local function finiteExtDt(dt) return type(dt)=="number" and dt==dt and dt>0 and dt<=.25 end
local extRetry=0
local function pollExt(dt)
    if not (vise.menu and vise.menu.poll_cmd and vise.menu.sync) then return end
    if finiteExtDt(dt) then
        extRetry=math.max(0,extRetry-dt)
        extLeft=math.max(0,extLeft-dt)
        if extActive and extLeft==0 then extActive=false;extPick=nil;extDirty=true end
    end
    local ok,raw=pcall(vise.menu.poll_cmd)
    if ok and type(raw)=='string' and #raw<=32768 and raw~=extLastRaw then
        extLastRaw=raw
        local session=raw:match('"session"%s*:%s*"([^"]*)"') or ''
        local seq=tonumber(raw:match('"seq"%s*:%s*(%d+)'))
        local page=raw:match('"menu_id"%s*:%s*"([^"]+)"')
        local item=raw:match('"item_id"%s*:%s*"([^"]+)"')
        local kind=raw:match('"type"%s*:%s*"([^"]+)"')
        if page==extId and kind=='action' and seq and seq>0 and seq<=9007199254740991 and (session~=extSession or seq>extSeq) then
            extSession,extSeq=session,seq
            local handler=extHandlers[item]
            if handler then
                extHandlers={};handler();extLeft=extActive and 30 or 0;menuHeartbeat=true;extDirty=true
            end
        end
    end
end

local function findRow(mode,id)
    for _,r in ipairs(rows[modeIds[mode]]) do if r.id==id then return r end end
    return nil
end
local function bindingCommand(mode,id)
    local r=findRow(mode,id)
    if not r then return nil end
    return {mode=mode,id=r.tr and r.tr.clip or id,key=r.key,tr=r.tr,label=r.tr and r.tr.label or r.label}
end
local padChord=false
local lastModifier=padModifier
local padConsumed={}
local r1Tap=nil
local blockWarned=false
-- SDK ui_kit_game documented action hashes. No stick-axis blocking or global disable.
local blockByButton={
    CROSS={0x8FFC75D6}, SQUARE={0xD9D0E1C0,0xB73BCA77}, TRIANGLE={0xCEFD9220}, CIRCLE={0xB2F377E8,0xE30CD707},
    DPAD_UP={0x4CF871D0},DPAD_DOWN={0x0F39B3D4,0x972F8D1E},DPAD_LEFT={0xD0842EDF,0xF78D7337},DPAD_RIGHT={0xB73BCA77,0xF19BE385},
    L2={0xF84FA74F},R2={0x07CE1E61},L1={0xAC4BD4F1},R1={0xDE794E3E},L3={0xDB096B85},R3={0x9959A6F0},
    OPTIONS={0xD82E0BD2,0x4A903C11},SHARE={0x7F8D09B8}
}
-- Trigger hysteresis applies to ALL L2/R2 bindings, including custom
-- R1-layer bindings. A squeeze before the modifier cannot start a move.
function H.triggerSample(fresh)
    H.edges={};H.blocked={}
    for _,b in ipairs({'L2','R2'}) do
        local digital=vise.input.pad_is_down(b)==true
        local v=0
        if type(vise.input.pad_axis)=='function' then
            local ok,x=pcall(vise.input.pad_axis,b=='L2' and 'LT' or 'RT')
            if ok and type(x)=='number' and x==x and x>=0 and x<=1 then v=x end
        end
        -- Digital-only backends can still supply a trigger press.
        if digital then v=1 end
        local was=H.held[b]==true
        local down=was and v>.28 or v>=.60
        H.axes[b]=v;H.held[b]=down
        H.edges[b]=not fresh and down and not was
        if H.edges[b] then diagEvent('TRIGGER_EDGE',action,b..' level='..string.format('%.2f',v))
        elseif was and not down then diagEvent('TRIGGER_RELEASE',action,b..' level='..string.format('%.2f',v)) end
    end
end
function H.gameInput()
    if not U.settings.l1Assist or type(vise.input.pad_backend)~='function' then return false end
    local ok,backend=pcall(vise.input.pad_backend)
    return ok and backend=='gameinput'
end
function H.triggerClear()
    H.stick=nil;H.dual=false
    H.altL1=false
    H.held={};H.axes={};H.edges={};H.blocked={}
end
local function suppressChord()
    if not suppressNative then return end
    local blocked={}
    if padChord and not H.altL1 and padModifier=='TOUCHPAD' then blocked[0x7F8D09B8]=true end -- next camera
    for b in pairs(H.blocked) do for _,hash in ipairs(blockByButton[b] or {}) do blocked[hash]=true end end
    for b in pairs(padConsumed) do
        for _,hash in ipairs(blockByButton[b] or {}) do blocked[hash]=true end
    end
    for hash in pairs(blocked) do
        for _,g in ipairs({0,2}) do
            local ok,res=pcall(vise.native.call,'PAD::DISABLE_CONTROL_ACTION','i32,u32,b->',g,hash,true)
            if (not ok or res==false) and not blockWarned then blockWarned=true;vise.log('RUNVI native chord suppression unavailable') end
        end
    end
end
-- Edge-triggered, Touchpad may be pressed in the same tick as the trick button.
-- Holding a trick button before the modifier never emits an action; no repeat while held.
local function sampleInput(dt)
    local hits,emergency={},nil
    diag.raw=''
    if padModifier~=lastModifier then H.stick=nil;H.dual=false;lastModifier=padModifier;padConsumed={};padChord=false;r1Tap=nil end
    for _,k in ipairs(reservedKeys) do
        if vise.input.just_pressed(systemMap[k]) then
            if k=='F6' then emergency='F6'
            elseif k=='NUMPAD0' and emergency~='F6' then emergency='NUMPAD0'
            else hits[#hits+1]={key=k} end
        end
    end
    local profile=profiles[modeIds[modeIndex]]
    for _,r in ipairs(rows[modeIds[modeIndex]]) do
        local k=profile[r.id].keyboard
        if k~='' and vise.input.just_pressed(k) then local c=bindingCommand(modeIndex,r.id);c.source='KB:'..k;hits[#hits+1]=c end
    end
    local connected,disconnected=false,false
    local before=#hits
    local padOK,padErr=pcall(function()
    connected=padEnabled and type(vise.input.pad_connected)=='function' and type(vise.input.pad_is_down)=='function' and type(vise.input.pad_just_pressed)=='function' and vise.input.pad_connected()
    disconnected=padWasConnected and not connected
    local fresh=connected and not padWasConnected
    padWasConnected=connected
    if not connected then padConsumed={};padChord=false;r1Tap=nil;H.triggerClear()
    else
        if fresh then H.fault=false end
        H.triggerSample(fresh)
        local primary=vise.input.pad_is_down(padModifier)==true
        local alt=enabled and not U.open and not H.menuBlocked and not primary
            and H.gameInput() and vise.input.pad_is_down('L1')==true
        if (alt==true)~=(H.altL1==true) then r1Tap=nil end
        if alt then
            H.blocked.L1=true
            if not H.altL1 then diagEvent('MODIFIER_CONFIRMED',nil,'L1 gameinput') end
        end
        H.altL1=alt
        padChord=primary or alt
        for b in pairs(padConsumed) do
            if b=='L2' or b=='R2' then
                if not H.held[b] then padConsumed[b]=nil end
            elseif not vise.input.pad_is_down(b) then padConsumed[b]=nil end
        end
        -- Defer one stick click only while a second click is possible.
        -- A quick single tap fires on release. Modifier changes, menu entry
        -- and disconnect cancel any incomplete chord.
        local left=vise.input.pad_is_down('L3')==true
        local right=vise.input.pad_is_down('R3')==true
        local pending=H.stick
        if not left and not right then H.dual=false end
        local delay=type(dt)=='number' and dt==dt and math.min(.15,math.max(.001,dt)) or .016
        local lc,rc=vise.input.pad_just_pressed('L3'),vise.input.pad_just_pressed('R3')
        local wantMenu=padChord and left and right and (lc or rc) and not H.dual
        if pending and not wantMenu then
            pending.age=pending.age+delay
            if pending.age>=.100 or not padChord or not (pending.left and left or not pending.left and right) then
                H.stick=nil
                if pending.left then hits[#hits+1]={key='NUMPAD5'}
                else emergency=emergency or 'NUMPAD0' end
                if left or right then H.dual=true end
            end
        end
        if not padChord then
            r1Tap=nil
            if diag.active then
                local raw={}
                for _,b in ipairs(padButtons) do if vise.input.pad_just_pressed(b) then raw[#raw+1]=b end end
                diag.raw=table.concat(raw,',')
            end
        else
            local heldR1=vise.input.pad_is_down('R1')==true
            local edgeR1=vise.input.pad_just_pressed('R1')
            local edges,otherEdge={},false
            local raw={}
            for _,b in ipairs(padButtons) do
                if b~='R1' and b~=padModifier and not (alt and b=='L1') then
                    local edge
                    if b=='L2' or b=='R2' then edge=H.edges[b] else edge=vise.input.pad_just_pressed(b) end
                    if edge then edges[b]=true;otherEdge=true;raw[#raw+1]=b end
                end
            end
            local cancelEdge,modeEdge=rc,lc
            if wantMenu then
                H.stick=nil;H.dual=true
                padConsumed.L3=true;padConsumed.R3=true
                table.insert(hits,1,{key='@MENU'});otherEdge=true
            elseif (lc or rc) and not H.dual then
                H.stick={left=lc==true,age=0};padConsumed[lc and 'L3' or 'R3']=true;otherEdge=true
            end
            if edgeR1 then raw[#raw+1]='R1' end
            if modeEdge then raw[#raw+1]='L3' end
            if cancelEdge then raw[#raw+1]='R3' end
            diag.raw=table.concat(raw,',')
            if edgeR1 and enabled then r1Tap={mode=modeIndex,left=.40} end
            if r1Tap and type(dt)=='number' and dt==dt and dt>0 then r1Tap.left=r1Tap.left-dt end
            if otherEdge or emergency or #hits>0 or (r1Tap and r1Tap.left<=0) then r1Tap=nil end
            if heldR1 then padConsumed.R1=true end
            local tap=not heldR1 and r1Tap and r1Tap.mode==modeIndex
            if not heldR1 then r1Tap=nil end
            for _,r in ipairs(rows[modeIds[modeIndex]]) do
                local b=profile[r.id].pad
                if b=='R1' and tap then
                    local c=bindingCommand(modeIndex,r.id);c.source='DS:R1-tap';hits[#hits+1]=c
                elseif b~='' and b~='R1' then
                    local physical=b:match('^R1%+(.+)$')
                    local actual=physical or b
                    if (actual=='L2' or actual=='R2') and ((heldR1 and physical) or (not heldR1 and not physical)) then
                        H.blocked[actual]=true
                    end
                    if (heldR1 and physical and edges[physical]) or (not heldR1 and not physical and edges[b]) then
                        padConsumed[physical or b]=true
                        local c=bindingCommand(modeIndex,r.id);c.source='DS:'..b;hits[#hits+1]=c
                    end
                end
            end
        end
    end
    if diag.active and connected then
        local rawExtra={}
        for _,b in ipairs({'TOUCHPAD','SHARE','L3','R3'}) do
            local ok,edge=pcall(vise.input.pad_just_pressed,b)
            if ok and edge==true then rawExtra[#rawExtra+1]=b end
        end
        if #rawExtra>0 then diagEvent('PAD_PROBE',nil,table.concat(rawExtra,',')..' selected='..padModifier) end
    end
    end)
    if not padOK then
        while #hits>before do table.remove(hits) end
        if emergency=='NUMPAD0' and not vise.input.just_pressed(systemMap.NUMPAD0) then emergency=nil end
        disconnected=padWasConnected;padWasConnected=false;padEnabled=false;padConsumed={};padChord=false;r1Tap=nil;H.triggerClear()
        if not padFault then diagEvent('PAD_API_ERROR',nil,short(padErr,55));padFault=true;feedback('CONTROLLER DISABLED - KEYBOARD READY') end
    end
    if diag.active and diag.raw~='' then diagEvent('RAW_PAD',nil,'touch='..tostring(not H.altL1 and padModifier=='TOUCHPAD' and padChord)..' '..diag.raw..(H.altL1 and ' modifier=L1' or (padModifier=='SHARE' and ' modifier=SHARE' or ''))) end
    if #hits>1 then diagEvent('INPUT_CONFLICT',nil,'actions='..#hits..' deterministic priority') end
    if emergency then return emergency,disconnected,nil end
    if #hits==0 then return nil,disconnected,nil end
    local h=hits[1]
    if #hits>1 then
        for _,q in ipairs(hits) do if not q.tr and not q.id then h=q;break end end
        -- A roll pressed on the same tick as another command belongs
        -- to the current descent. It must not displace the next trick.
        local roll
        for _,q in ipairs(hits) do if q.id=='@roll' then roll=q;break end end
        if h==roll and roll then
            for _,q in ipairs(hits) do if q.tr then h=q;break end end
        end
        if h.tr then
            h.rollInput=roll
            h.extras={}
            for _,q in ipairs(hits) do if q~=h and q.tr and #h.extras<QUEUE_LIMIT-1 then h.extras[#h.extras+1]=q end end
        end
    end
    if h.tr or h.id then return h.key,disconnected,h end
    return h.key,disconnected,nil
end
local function log(s) vise.log(TAG..s) end
local function finite(x) return type(x)=='number' and x==x and math.abs(x)<100000 end
local function vector(x,y,z)
    if finite(x) and finite(y) and finite(z) then return {x=x,y=y,z=z} end
    return nil
end
local function distance2(a,b) return (a.x-b.x)^2+(a.y-b.y)^2+(a.z-b.z)^2 end
local function position(ped) return vector(vise.native.call('ENTITY::GET_ENTITY_COORDS','h,b->v3',ped,true)) end
local function velocity(ped) return vector(vise.native.call('ENTITY::GET_ENTITY_VELOCITY','h,i32->v3',ped,-1)) end
local function forward(ped)
    local v=vector(vise.native.call('ENTITY::GET_ENTITY_FORWARD_VECTOR','h->v3',ped))
    if not v then return nil end
    local n=math.sqrt(v.x*v.x+v.y*v.y)
    if n<.5 or n>1.5 then return nil end
    return {x=v.x/n,y=v.y/n,z=0}
end
local function horizontal(v) return math.sqrt(v.x*v.x+v.y*v.y) end
local function exists(ped)
    return vise.native.available() and vise.native.handle_valid(ped) and vise.native.call('ENTITY::DOES_ENTITY_EXIST','h->b',ped)
end
local function air(ped) return vise.native.call('ENTITY::IS_ENTITY_IN_AIR','h->b',ped) end
local function climbing(ped) return vise.native.call('PED::IS_PED_CLIMBING','h->b',ped) end
local function safe(ped, allowClimbing, allowAir, allowOwnedClip)
    return not vise.native.call('PED::IS_PED_IN_ANY_VEHICLE','h,b,b,b->b',ped,false,false,false)
        and not vise.native.call('PED::IS_PED_DEAD_OR_DYING','h,b->b',ped,true)
        and not vise.native.call('PED::IS_PED_RAGDOLL','h->b',ped)
        and not vise.native.call('ENTITY::IS_ENTITY_IN_WATER','h->b',ped)
        and not vise.native.call('ENTITY::_ENTITY_IS_IN_ANY_SCRIPTED_SCENE','h->b',ped)
        and (allowClimbing or not climbing(ped))
        and not vise.native.call('PED::IS_PED_SWIMMING','h->b',ped)
        and (allowOwnedClip or vise.native.call('PED::IS_PED_ON_FOOT','h->b',ped) or (allowClimbing and climbing(ped)) or (allowAir and air(ped) and not vise.native.call('PED::IS_PED_IN_PARACHUTE_FREE_FALL','h->b',ped)))
end
local function impulse(ped,x,y,z,maxSpeed)
    local cap=maxSpeed or 6
    if not (finite(x) and finite(y) and finite(z) and x*x+y*y<=cap*cap+.001 and math.abs(z)<=6.2) then return false end
    local ok,res=pcall(vise.native.call,'ENTITY::SET_ENTITY_VELOCITY','h,v3->',ped,x,y,z)
    return ok and res~=false
end

-- All calls below are observational and isolated from the gameplay state machine.
-- Failed optional reads are quarantined per session. No pose writes or memory edits.
local function obs(name,sig,...)
    if not diag.active or diag.failed[name] then return nil end
    local ok,a,b,c=pcall(vise.native.call,name,sig,...)
    if not ok then
        diag.failed[name]=true
        diagEvent('READ_UNAVAILABLE',nil,name)
        return nil
    end
    return a,b,c
end
local function optional(fn,...)
    if type(fn)~='function' then return nil end
    local ok,a,b,c=pcall(fn,...)
    if ok then return a,b,c end
    return nil
end
local function num(v,dec)
    if type(v)~='number' or v~=v or math.abs(v)>1e12 then return '-' end
    return string.format('%.'..(dec or 0)..'f',v)
end
local function bool(v) if type(v)=='boolean' then return v and '1' or '0' end;return '-' end
local function triple(x,y,z,base)
    if not finite(x) or not finite(y) or not finite(z) then return '-' end
    if base then x,y,z=x-base.x,y-base.y,z-base.z end
    return num(x,2)..','..num(y,2)..','..num(z,2)
end
local function diagAction(a)
    if not diag.active or not a then return end
    if not a.traceId then
        diag.attempt=diag.attempt+1
        a.traceId=diag.attempt
        diagEvent('BEGIN',a,currentMode().name..' '..(a.routeType or a.context or a.stage or ''))
    end
end
local function diagPlay(a,dictName,clip,result,sourceMs,playMs,rate)
    if not diag.active then return end
    diagAction(a)
    a.traceSrcMs=sourceMs;a.tracePlayMs=playMs;a.traceRate=rate
    a.traceDictHash=optional(vise.anim.hash,dictName) or optional(vise.joaat,dictName)
    a.traceClipHash=optional(vise.anim.hash,clip) or optional(vise.joaat,clip)
    diagEvent('PLAY',a,dictName..'/'..clip..' '..short(type(result)=='table' and result.status or 'invalid',12))
    diagEvent('PLAY_PARAMS',a,'src='..sourceMs..' play='..playMs..' rate='..num(rate,2)..' physical='..bool(a.physical==true)..' secondary='..bool(not a.primary))
end
local function diagFinish(a,reason,completed,follow)
    if not diag.active or not a then return end
    diagAction(a)
    diagEvent('END',a,'ok='..bool(completed==true)..' follow='..bool(follow==true)..' observed='..bool(a.observed==true)..' '..short(reason,40))
end
local function runtimeCheck()
    local missing={}
    for group,names in pairs({
        input={'just_pressed'},
        native={'available','handle_valid','call'},
        anim={'dict_exists','has_dict_loaded','request_dict','play','is_playing','stop'},
    }) do
        local api=vise[group]
        for _,name in ipairs(names) do
            if type(api)~='table' or type(api[name])~='function' then missing[#missing+1]=group..'.'..name end
        end
    end
    if type(buffer)~='table' or type(buffer.create)~='function' then missing[#missing+1]='buffer.create' end
    table.sort(missing)
    for _,name in ipairs(missing) do diagEvent('API_MISSING',nil,name) end
    return #missing==0
end
local function diagStart()
    diag.sessionNo=diag.sessionNo+1
    local timestamp=optional(vise.time and vise.time.now) or 0
    local clock=optional(vise.time and vise.time.clock) or 0
    diag.sid=num(timestamp,0)..'-'..num((clock%10000)*1000,0)..'-'..diag.sessionNo
    diag.active=true;diag.seq=0;diag.attempt=0;diag.samples=0;diag.pose=0;diag.skips=0;diag.dropped=0
    diag.missed=0;diag.failed={};diag.lastCause='';diag.lastFrame=nil;diag.lastAttempt=nil;diag.lastGameFrame=nil
    diag.frameTick=nil;diag.frameValue=nil;diag.bonePed=nil;diag.bones=nil;diag.hearts=0;diag.limitNotice=false
    diag.lastPad=nil;diag.raw='';diag.startTick=diag.tick;diag.touchSeen=false;diag.padNotice=nil;diag.packChecked=false;diag.warmLeft=0;diag.warmState=nil;diag.modSeen=nil;diag.hudFrames=0;diag.hudReported=nil;diag.noticeReported=false
    local v=optional(vise.version)
    diagEvent('SESSION_START',nil,'RUNVI '..VERSION..' diag='..diagMode..' vise='..short(type(v)=='table' and v.version or '-',18))
    local platform=optional(vise.platform)
    diagEvent('PLATFORM',nil,short(platform,24))
    diagEvent('SCHEMA',nil,'F/P/K/A/E/H/Jv2/Lv1/Rv1/Tv1/Mv1; F uses root velocity -1')
    diagEvent('MODIFIER_SETTING',nil,padModifier)
end
local function diagEnd(reason)
    if not diag.active then return end
    diagEvent('SESSION_END',nil,'samples='..diag.samples..' pose='..diag.pose..' gaps='..diag.missed..' dropped='..diag.dropped..' '..short(reason,25))
    diag.active=false
end
local function diagCause(reason)
    if not diag.active or diag.lastCause==reason then return end
    diag.lastCause=reason
    diagEvent('STATE',action,reason)
end
local function diagUnsafe(ped)
    if not diag.active or diag.lastCause=='unsafe character state' then return end
    local checks={
        {'veh','PED::IS_PED_IN_ANY_VEHICLE','h,b,b,b->b',false,false,false},
        {'dead','PED::IS_PED_DEAD_OR_DYING','h,b->b',true},
        {'rag','PED::IS_PED_RAGDOLL','h->b'},
        {'water','ENTITY::IS_ENTITY_IN_WATER','h->b'},
        {'scene','ENTITY::_ENTITY_IS_IN_ANY_SCRIPTED_SCENE','h->b'},
        {'climb','PED::IS_PED_CLIMBING','h->b'},
        {'foot','PED::IS_PED_ON_FOOT','h->b'},
        {'air','ENTITY::IS_ENTITY_IN_AIR','h->b'},
        {'chute','PED::IS_PED_IN_PARACHUTE_FREE_FALL','h->b'}
    }
    local flags={}
    for _,c in ipairs(checks) do flags[#flags+1]=c[1]..'='..bool(obs(c[2],c[3],ped,table.unpack(c,4))) end
    diagEvent('BLOCK_STATE',action,table.concat(flags,','))
end
local function diagController()
    if not diag.active then return end
    local connected=optional(vise.input.pad_connected)
    local backend=optional(vise.input.pad_backend)
    local family=optional(vise.input.pad_type)
    local rawTouch=connected and optional(vise.input.pad_is_down,'TOUCHPAD')
    local rawR1=connected and optional(vise.input.pad_is_down,'R1')
    local state=bool(connected)..','..short(family,16)..','..short(backend,16)..','..bool(rawTouch)..','..bool(rawR1)
    if rawTouch==true and not diag.touchSeen then
        diag.touchSeen=true;diagEvent('TOUCHPAD_CONFIRMED',nil,short(family,16)..'/'..short(backend,16))
    end
    local modDown=connected and optional(vise.input.pad_is_down,padModifier)
    if modDown==true and diag.modSeen~=padModifier then
        diag.modSeen=padModifier;diagEvent('MODIFIER_CONFIRMED',nil,padModifier..' '..short(family,16)..'/'..short(backend,16))
    end
    if connected and (backend=='xinput' or backend=='gameinput') and diag.padNotice~=backend then
        diag.padNotice=backend
        if H.gameInput() then diagEvent('PAD_SHORTCUT',nil,'L1 + button, L1 + R1 + button / SYSTEM') end
        diagEvent('PAD_BACKEND_WARNING',nil,backend..': Touchpad may be unavailable; USB/HID/SDL3 or explicit SHARE modifier')
    end
    if state~=diag.lastPad then
        diag.lastPad=state
        diagEvent('PAD',nil,state)
    end
end
local function frameInfo()
    -- Cache once per script tick even when one action ends and the next starts.
    if diag.frameTick~=diag.tick then
        diag.frameTick=diag.tick
        diag.frameValue=obs('MISC::GET_FRAME_COUNT','->i32')
        diag.timerValue=obs('MISC::GET_GAME_TIMER','->i32')
        diag.frameTime=obs('MISC::GET_FRAME_TIME','->f32')
    end
    return diag.frameValue,diag.timerValue,diag.frameTime
end
local boneNames={'skel_pelvis','skel_head','skel_l_hand','skel_r_hand','skel_l_foot','skel_r_foot','skel_root','skel_spine3','skel_r_forearm','skel_l_forearm','skel_r_calf','skel_l_calf','skel_r_upperarm','skel_l_upperarm','skel_r_thigh','skel_l_thigh','skel_spine_root','skel_spine0'}
local function sampleBones(ped,a,frame,p)
    if diagMode~='POSE' or not p or (not a.fk and (not a.started or a.stopped)) then return end
    if diag.bonePed~=ped or diag.boneModel~=a.model then
        diag.bonePed=ped;diag.boneModel=a.model;diag.bones={}
        for i,name in ipairs(boneNames) do
            local hash=optional(vise.joaat,name) or optional(vise.anim.hash,name)
            local idx=hash and obs('ENTITY::GET_ENTITY_BONE_INDEX_BY_NAME','h,u32->i32',ped,hash)
            if type(idx)=='number' and idx>=0 and idx<1024 and idx==math.floor(idx) then diag.bones[i]=idx
            else diag.bones[i]=false;diagEvent('BONE_UNAVAILABLE',a,name) end
        end
    end
    local values={}
    for i=1,#boneNames do
        local idx=diag.bones[i]
        if idx~=false and idx~=nil then
            local x,y,z=obs('ENTITY::GET_WORLD_POSITION_OF_ENTITY_BONE','h,i32->v3',ped,idx)
            values[i]=triple(x,y,z,p)
        else values[i]='-' end
    end
    emit('P',a.traceId,diag.tick,num(frame),table.unpack(values,1,6))
    emit('K',a.traceId,diag.tick,num(frame),table.unpack(values,7,12))
    emit('A',a.traceId,diag.tick,num(frame),table.unpack(values,13,16))
    local rotations={}
    -- Rv1: world-axis radians from root, pelvis, spine_root, spine0, spine3.
    -- T: the two extra torso landmark positions, relative to entity.
    for _,k in ipairs({7,1,17,18,8}) do
        local idx=diag.bones[k]
        local x,y,z=nil,nil,nil
        if idx~=false and idx~=nil then x,y,z=obs('ENTITY::_GET_WORLD_ROTATION_OF_ENTITY_BONE','h,i32,b,i32->v3',ped,idx,false,2) end
        if finite(x) and finite(y) and finite(z) then rotations[#rotations+1]=num(x,4)..','..num(y,4)..','..num(z,4)
        else rotations[#rotations+1]='-' end
    end
    emit('R',a.traceId,diag.tick,num(frame),table.unpack(rotations))
    emit('T',a.traceId,diag.tick,num(frame),values[17],values[18])
    diag.pose=diag.pose+1
end
local function diagSample(a,ped,dt)
    if not diag.active or diagMode=='EVENTS' or not a or not ped or a.ped~=ped then return end
    diagAction(a)
    if diag.samples>=diag.limit then
        if not diag.limitNotice then diag.limitNotice=true;diagEvent('FRAME_LIMIT',a,'12000 samples; toggle RUNVI for fresh session') end
        return
    end
    local frame,timer,frameTime=frameInfo()
    -- If a game frame counter isn't available, deduplicate by script tick instead.
    local token=type(frame)=='number' and ('g'..num(frame)) or ('t'..diag.tick)
    if token==diag.lastFrame and a.traceId==diag.lastAttempt then return end
    if type(frame)=='number' and type(diag.lastGameFrame)=='number' and frame>diag.lastGameFrame+1 and diag.lastAttempt==a.traceId then
        diag.missed=diag.missed+frame-diag.lastGameFrame-1
    end
    diag.lastFrame=token;diag.lastAttempt=a.traceId;diag.lastGameFrame=frame
    local playing,phase=nil,nil
    if a.submitted and not a.stopped then
        playing=optional(vise.anim.is_playing,ped,a.dict,a.animName)
        if playing==true then phase=optional(vise.native.call,'ENTITY::GET_ENTITY_ANIM_CURRENT_TIME','h,u32,u32->f32',ped,vise.joaat(a.dict),vise.joaat(a.animName)) end
    end
    local age=a.age or 0
    local actualIdx,estimatedIdx='-','-'
    if finite(phase) and phase>=0 and phase<=1 then actualIdx=num(math.floor(phase*math.floor(a.tr.ms*.06+.5)+.5)) end
    local px,py,pz=obs('ENTITY::GET_ENTITY_COORDS','h,b->v3',ped,true)
    local vx,vy,vz=obs('ENTITY::GET_ENTITY_VELOCITY','h,i32->v3',ped,-1)
    local rx,ry,rz=obs('ENTITY::GET_ENTITY_ROTATION','h,i32->v3',ped,2)
    local airborne=obs('ENTITY::IS_ENTITY_IN_AIR','h->b',ped)
    local wet=obs('ENTITY::IS_ENTITY_IN_WATER','h->b',ped)
    local stage=a.stage or (a.started and (a.stopped and 'stopped' or 'playing') or (a.kind=='trick' and 'preload' or 'active'))
    emit('F',a.traceId,diag.tick,num(frame),num(timer),modeIndex,a.kind,short(stage,21),a.clip or '-',bool(playing),
        num(phase,4),actualIdx,estimatedIdx,num(age*1000),num((dt or 0)*1000,1),
        type(frameTime)=='number' and num(frameTime*1000,1) or '-',bool(airborne),bool(wet),
        triple(px,py,pz),triple(vx,vy,vz),triple(rx,ry,rz),#queue,bool(a.physical==true))
    if a.rig and not a.preview and finite(px) and finite(py) and finite(pz) then
        local o=a.travelOrigin or a.o
        local f=a.rig.f
        local travel=o and f and (px-o.x)*f.x+(py-o.y)*f.y or nil
        local gap=a.floor and a.offset and pz-a.floor-a.offset or nil
        emit('M',a.traceId,diag.tick,num(frame),a.stage or '-',num(gap,3),num(a.floor,3),num(a.groundAge,3),
            num(travel,3),bool(a.seenAir==true),bool(a.flightVerified==true),bool(a.descending==true),num(a.landN or 0),
            num(a.plan and a.plan.time,3),num(a.rate,3),bool(a.probe==true))
    end
    diag.samples=diag.samples+1
    sampleBones(ped,a,frame,vector(px,py,pz))
end
local function diagHeartbeat(dt,ped)
    if not diag.active then return end
    if type(dt)=='number' and dt==dt and dt>0 and dt<1 then diag.hearts=diag.hearts+dt end
    if diag.hearts<1 then return end
    diag.hearts=diag.hearts%1
    local seen=(diag.hudFrames or 0)>0
    if diag.hudReported~=seen then
        diag.hudReported=seen
        diagEvent('HUD_OBS',nil,'draw_callback='..bool(seen)..' overlay_api='..bool(optional(vise.ui and vise.ui.available)==true))
    end
    local stats=optional(vise.stats)
    -- No player names or account identifiers. Model hash identifies rig (Jason/Lucia).
    local model='-'
    if ped and ped==pedId then
        local raw=obs('ENTITY::GET_ENTITY_MODEL','h->u64',ped)
        if type(raw)=='string' or type(raw)=='number' then model=short(raw,25) end
    end
    emit('H',diag.tick,modeIndex,diagMode,diag.samples,diag.pose,diag.missed,diag.dropped,
        diag.lastCause,diag.lastPad or '-',model,#queue,bool(clipPreview),type(stats)=='table' and num(stats.last_tick_us) or '-')
end

-- Every accepted scan owns exactly one authorization; no re-arming during a scan.
local function takeArm(ped)
    local granted=cooldown<=0 and (flow or (arm and arm.ped==ped and arm.left>0))
    arm=nil
    return granted==true
end
-- Native PAD::SET_CONTROL_SHAKE(i32 padIndex, i32 durationMs, i32 frequency).
-- Short finite pulses, not per-frame writes; native accepts commands but the hardware
-- response must still be verified on the user's Tequila backend.
function H.pulse(a,event,ms,strength)
    if not enabled or not padEnabled or not U.settings.rumble or H.fault or H.menuBlocked
        or not a or a.preview or a.probe or not a.source or a.source:sub(1,3)~='DS:'
        or optional(vise.input.pad_connected)~=true or optional(vise.native.available)~=true then return end
    a.haptics=a.haptics or {}
    if a.haptics[event] then return end
    a.haptics[event]=true
    ms=math.max(25,math.min(160,math.floor(ms)))
    strength=math.max(1,math.min(180,math.floor(strength*U.settings.rumbleScale/100+.5)))
    local ok,result=pcall(vise.native.call,'PAD::SET_CONTROL_SHAKE','i32,i32,i32->',0,ms,strength)
    if not ok or result==false then
        H.fault=true;H.remaining=0;diagEvent('HAPTIC_UNAVAILABLE',a,'native shake rejected; gameplay unchanged')
        log('controller vibration native unavailable');return
    end
    H.remaining=ms/1000
    diagEvent('HAPTIC_REQUEST',a,event..' ms='..ms..' frequency='..strength..' backend='..short(optional(vise.input.pad_backend),12))
end
function H.stop(reason)
    if H.remaining<=0 then return end
    H.remaining=0
    if optional(vise.input.pad_connected)==true and vise.native and optional(vise.native.available)==true then
        local ok,result=pcall(vise.native.call,'PAD::STOP_CONTROL_SHAKE','i32->',0)
        diagEvent('HAPTIC_STOP',action,reason..' accepted='..tostring(ok and result~=false))
    end
end
function H.tick(dt)
    if finite(dt) and dt>0 then H.remaining=math.max(0,H.remaining-dt) end
    if not U.settings.rumble or not padEnabled or not enabled then H.stop('disabled') end
end
local fk={activeModel=nil,gaps=nil,impact=nil,probedLabels=nil,rigModel=nil,rigPed=nil,rollArm=nil}
fk.backAxis={fk_monkeygainer=true,fk_flick=true,fk_tsuka=true,fk_droptuck=true,
    fk_blansh=true,fk_back=true,fk_gainer=true,fk_flash=true,fk_frog=true,fk_sideleft=true}
fk.wallExcept={fk_wallfront=true,fk_wallside=true,fk_palmside=true,fk_wallroll=true}
local function finish(reason, completed, follow)
    local a=action; action=nil
    if not a then return end
    if a.fk then
        if fk.release then fk.release(a) end
        if a.releaseFailed then completed=false;follow=false;cooldown=math.max(cooldown,.25) end
        diagEvent('ZCD_RESULT',a,'observations='..num(a.writes)..' air='..bool(a.seenAir==true)..' shape='..bool(a.shapeSeen==true)..' landing='..bool(a.landed==true)..' direction='..bool(a.turnDirectionSeen==true)..' upright='..bool(a.recovered==true)..' root='..bool(a.rootSeen==true))
    end
    diagFinish(a,reason,completed,follow)
    if not completed and not follow then clearQueue();if fk.rollArm and fk.rollArm.parent==a then fk.rollArm=nil end end
    if (a.direct or a.kind=='flight') and (completed or follow) and flow then cooldown=0 end
    if a.kind=='fk-trick' then
        if a.guided and not completed and not follow then feedback(reason) end
        if a.preview then
            feedback(completed and 'CLIP PREVIEW CONFIRMED' or reason)
        elseif a.probe then
            feedback(reason)
        elseif completed and a.rig then
            comboCount=comboTime>0 and comboCount+1 or 1
            comboTime=6
            if a.label then
                local base=a.points or 100
                local award=math.floor(base*(lastTrick==(a.trickId or a.clip) and .5 or 1)*math.min(3,1+(comboCount-1)*.25))
                totalScore=totalScore+award; lastTrick=a.trickId or a.clip;U.award=award;U.awardAge=2.5
                feedback(a.label..'  +'..award)
            else feedback('TRICK COMPLETE') end
            log('completed verified chain='..tostring(comboCount))
        elseif not completed and not follow then comboCount,comboTime=0,0 end
    end
    if a.kind=='landing-roll' and completed then
        comboCount=comboTime>0 and comboCount+1 or 1;comboTime=6
        totalScore=totalScore+80;lastTrick=a.clip;labelOf[a.clip]=a.label;U.award=80;U.awardAge=2.5
        H.pulse(a,'roll-recover',45,54)
        feedback('LANDING ROLL +80')
    end
    if a.releaseFailed then reason='native clip stop unconfirmed' end
    if not completed then feedback(reason) end
    log(a.kind..' ended: '..reason)
end
local function reset(reason)
    fk.impact=nil
    H.stop(reason)
    if fk.cancelCapture then fk.cancelCapture() end
    fk.rollArm=nil;fk.boardRun=nil
    diagCause(reason)
    arm,landing=nil,nil
    r1Tap=nil;clearQueue();pendingMode=nil
    comboCount,comboTime=0,0; lastTrick=nil;U.award=0;U.awardAge=0
    finish(reason,false)
    if fk.post and fk.post.pending and fk.retryRelease then fk.retryRelease(fk.post) end
end

-- Single outstanding ray; hits must be finite and close to the submitted segment.
-- SDK 1.0.2.1: u64 pointer slots use Luau buf; vec3 and entity outputs occupy 16 bytes.
local function startRay(a,p,q,radius)
    if not p or not q then return false end
    local id
    if radius then
        id=vise.native.call('SHAPETEST::START_SHAPE_TEST_CAPSULE','v3,v3,f32,i32,h,i32->i32',p.x,p.y,p.z,q.x,q.y,q.z,radius,-1,a.ped,4)
    else
        id=vise.native.call('SHAPETEST::START_SHAPE_TEST_LOS_PROBE','v3,v3,i32,h,i32->i32',p.x,p.y,p.z,q.x,q.y,q.z,-1,a.ped,4)
    end
    if type(id)~='number' or id~=id or id<=0 or id>2147483647 or id%1~=0 then return false end
    a.ray={id=id,p=p,q=q,age=0,radius=radius or 0}
    return true
end
local function pollRay(a,dt)
    local r=a.ray
    if not r then return 'invalid' end
    r.age=r.age+dt
    if r.age>.35 then return 'timeout' end
    local hit,pos,normal,entity=buffer.create(4),buffer.create(16),buffer.create(16),buffer.create(16)
    local status=vise.native.call('SHAPETEST::GET_SHAPE_TEST_RESULT','i32,buf,buf,buf,buf,b->u32',r.id,hit,pos,normal,entity,false)
    if status==1 then return 'pending' end
    a.ray=nil
    if status~=2 then return 'invalid' end
    local h=buffer.readi32(hit,0)
    if h==0 then return 'done',{hit=false} end
    if h~=1 then return 'invalid hit flag' end
    local p=vector(buffer.readf32(pos,0),buffer.readf32(pos,4),buffer.readf32(pos,8))
    local n=vector(buffer.readf32(normal,0),buffer.readf32(normal,4),buffer.readf32(normal,8))
    if not p or not n then return 'nonfinite hit' end
    for _,k in ipairs({'x','y','z'}) do
        if p[k]<math.min(r.p[k],r.q[k])-.15-r.radius or p[k]>math.max(r.p[k],r.q[k])+.15+r.radius then return 'off-segment hit' end
    end
    local len=math.sqrt(n.x*n.x+n.y*n.y+n.z*n.z)
    if len<.75 or len>1.25 then return 'invalid normal' end
    n.x,n.y,n.z=n.x/len,n.y/len,n.z/len
    return 'done',{hit=true,p=p,n=n}
end
local function at(o,f,d,h) return {x=o.x+f.x*d,y=o.y+f.y*d,z=o.z+h} end
local function wallNormal(n,f)
    if math.abs(n.z)>.25 or n.x*f.x+n.y*f.y>-.5 then return nil end
    local len=horizontal(n)
    if len<.8 then return nil end
    return n.x/len,n.y/len
end
local function requestClimb(ped)
    -- The supplied SDK marks the trailing boolean as unused in 1.0.2.1.
    vise.native.call('TASK::TASK_CLIMB','h,b->',ped,false)
    cooldown=3
    action={kind='climb-observation',ped=ped,age=0,seen=false,frames=0}
    log('native climb requested; not a forced ledge grab')
end
local function scan(ped,kind)
    local o,f=position(ped),forward(ped)
    if not o or not f then arm=nil; return end
    local a={kind=kind,ped=ped,o=o,f=f,stage=1,age=0,frames=0,authorized=kind~='ray' and takeArm(ped)}
    local h,d=.5,2
    if kind=='vault' then h,d=.35,1.3
    elseif kind=='ledge' then h,d=.7,1.1
    end
    if kind=='ray' then arm=nil end
    if startRay(a,at(o,f,kind=='ledge' and 0 or .15,h),at(o,f,d,h)) then action=a
    else log('ray submission rejected') end
end
local function scanTick(a,dt)
    local ped=a.ped
    local p,f=position(ped),forward(ped)
    local tolerance=a.kind=='ledge' and .6 or (a.kind=='vault' and .4 or .5)
    if not p or not f or distance2(p,a.o)>tolerance^2 or a.f.x*f.x+a.f.y*f.y<.94 then finish('moved or turned'); return end
    local status,r=pollRay(a,dt)
    if status=='pending' then return end
    if status~='done' then finish(status); return end
    if a.kind=='ray' then
        if r.hit then log(string.format('ray hit point=%.3f,%.3f,%.3f normal=%.3f,%.3f,%.3f',r.p.x,r.p.y,r.p.z,r.n.x,r.n.y,r.n.z))
        else log('ray clear') end
        finish('diagnostic'); return
    end
    local o,dir=a.o,a.f
    if a.kind=='vault' then
        if a.stage==1 and r.hit and wallNormal(r.n,dir) then
            a.stage=2
            if startRay(a,at(o,dir,.15,1.25),at(o,dir,1.3,1.25)) then return end
        elseif a.stage==2 and not r.hit then
            a.stage=3
            if startRay(a,at(o,dir,1.8,1.25),at(o,dir,1.8,-1)) then return end
        elseif a.stage==3 and r.hit and r.n.z>.7 and math.abs(r.p.z-o.z)<.6 then
            log('vault candidate: low obstacle, upper ray clear, landing sample found')
            local v=velocity(ped)
            if a.authorized and not air(ped) and v and horizontal(v)<=2 and math.abs(v.z)<=.5 then diagFinish(a,'climb geometry verified',true,true);requestClimb(ped); return end
            finish('diagnostic or movement rejected'); return
        end
    elseif a.kind=='ledge' then
        if a.stage==1 and r.hit and wallNormal(r.n,dir) then
            a.wall=r.p; a.stage=2
            local base={x=r.p.x,y=r.p.y,z=o.z}
            if startRay(a,at(base,dir,.25,2.1),at(base,dir,.25,.65)) then return end
        elseif a.stage==2 and r.hit and r.n.z>=.8 and r.p.z-o.z>=.75 and r.p.z-o.z<=1.9 then
            a.top=r.p.z; a.stage=3
            local base={x=a.wall.x,y=a.wall.y,z=a.top}
            if startRay(a,at(base,dir,-.2,.35),at(base,dir,.65,.35)) then return end
        elseif a.stage==3 and not r.hit then
            a.stage=4
            local base={x=a.wall.x,y=a.wall.y,z=a.top}
            if startRay(a,at(base,dir,.45,.1),at(base,dir,.45,1.8)) then return end
        elseif a.stage==4 and not r.hit then
            log(string.format('ledge candidate height=%.2f',a.top-o.z))
            local v=velocity(ped)
            if a.authorized and not air(ped) and v and horizontal(v)<=1.5 and math.abs(v.z)<=.5 then diagFinish(a,'climb geometry verified',true,true);requestClimb(ped); return end
            finish('diagnostic or movement rejected'); return
        end
    end
    finish('geometry rejected or next ray failed')
end
-- 78-track ZCD pipeline. Only hash-scoped, locally calibrated packs are used.
-- No pose.set or pose.clear. Derived CMU data is credited in the package.
function fk.model(ped)
    local m=optional(vise.native.call,'ENTITY::GET_ENTITY_MODEL','h->u64',ped)
    if type(m)~='string' then return nil end
    m=m:lower():gsub('^0x','')
    if #m~=16 or not m:match('^[0-9a-f]+$') then return nil end
    return m
end
function fk.indexHash(ped,h)
    local i=optional(vise.native.call,'ENTITY::GET_ENTITY_BONE_INDEX_BY_NAME','h,u32->i32',ped,h)
    return type(i)=='number' and i>=0 and i<1024 and i%1==0 and i or nil
end
function fk.index(ped,n) return fk.indexHash(ped,vise.joaat(n)) end
function fk.pos(ped,i) return i and vector(optional(vise.native.call,'ENTITY::GET_WORLD_POSITION_OF_ENTITY_BONE','h,i32->v3',ped,i)) or nil end
function fk.dot(a,b) return a.x*b.x+a.y*b.y+a.z*b.z end
function fk.unit(a,b)
    if not a or not b then return nil end
    local n=math.sqrt(distance2(a,b))
    if not finite(n) or n<.08 or n>1.2 then return nil end
    return vector((b.x-a.x)/n,(b.y-a.y)/n,(b.z-a.z)/n)
end
fk.hashes={0x0295d8f8, 0x05280537, 0x052ea8fa, 0x089a8c20, 0x0e4a4ee7, 0x19e22eab, 0x1ab4c1e2, 0x20103c31, 0x216b0232, 0x229f14a7, 0x297a4ebb, 0x2b3fa955, 0x3314f242, 0x3363e579, 0x34c53e77, 0x364e7f26, 0x3684e7f0, 0x369b6551, 0x3ab77135, 0x3d8f0672, 0x3ec3bb37, 0x3ed3400b, 0x3f3e7de1, 0x41e5d6a1, 0x48509005, 0x4a5811e6, 0x4f97de8b, 0x523be7fc, 0x5f057d66, 0x664f4c02, 0x6686685c, 0x68824e3a, 0x74a5e8af, 0x7562ddb9, 0x7a213f00, 0x7e92b994, 0x8133de19, 0x866389fc, 0x8a010d97, 0x8b5518cd, 0x8babe5a3, 0x8ea496e2, 0x9643261b, 0x98072d43, 0x9869aa6c, 0x998a3537, 0x9e0fb7af, 0xa49bbd43, 0xa54d1d66, 0xa78f21ea, 0xaf6f89c0, 0xafce3373, 0xb13045dc, 0xb35aba83, 0xb409b89d, 0xb5a06cff, 0xbd22fc68, 0xbfa6810b, 0xc4540470, 0xc5ae0503, 0xc8638cd9, 0xcb058e27, 0xd1bd2d01, 0xd21b25f4, 0xd2b32788, 0xd69a28fc, 0xd70d3104, 0xd9922f36, 0xdcdeb1d9, 0xe07293b0, 0xe1974618, 0xf242374f, 0xf3d56a94, 0xf60d682c, 0xf7b787d4, 0xfa0cc6e4, 0xfb61fbb5, 0xfc3c7a36}
fk.captureState=nil
fk.logRows={}
fk.logRead=1
function fk.captureDrain()
    local rows=fk.logRows
    for _=1,7 do
        local s=rows[fk.logRead]
        if not s then fk.logRows={};fk.logRead=1;break end
        vise.log(s);fk.logRead=fk.logRead+1
    end
end
function fk.captureStart(ped)
    if fk.captureState or #fk.logRows>0 then feedback('CALIBRATION STILL ACTIVE');return false end
    local m=fk.model(ped)
    if not m then feedback('MODEL ID UNAVAILABLE');return false end
    local ids,seen={},{}
    for _,h in ipairs(fk.hashes) do
        local i=fk.indexHash(ped,h)
        if not i or seen[i] then feedback('78-BONE MAPPING INCOMPLETE');diagEvent('RIG_MISSING',nil,string.format('%08x',h));return false end
        ids[h]=i;seen[i]=true
    end
    fk.captureState={ped=ped,model=m,ids=ids,age=0,n=0,next=.30,sid=tostring(math.floor(optional(vise.time and vise.time.now) or 0))..'-'..diag.tick}
    feedback('CALIBRATION: STAND STILL FOR 3 SECONDS')
    diagEvent('RIG78_START',nil,m..' 78 unique indices')
    return true
end
function fk.captureTick(ped,dt)
    local c=fk.captureState
    if not c then return false end
    if c.ped~=ped or fk.model(ped)~=c.model then fk.captureState=nil;feedback('CALIBRATION ABORTED: MODEL');return true end
    c.age=c.age+dt
    if c.age>=3 and not c.move then c.move=true;feedback('CALIBRATION: WALK, TURN, AND JUMP NORMALLY') end
    if c.age<c.next or #fk.logRows>0 then return true end
    if c.n>=14 then
        fk.captureState=nil
        feedback('CALIBRATION COMPLETE - COLLECT LOG')
        diagEvent('RIG78_COMPLETE',nil,c.model..' 14 snapshots')
        return true
    end
    c.next=c.age+.75;c.n=c.n+1
    local p=position(ped)
    local rx,ry,rz=optional(vise.native.call,'ENTITY::GET_ENTITY_ROTATION','h,i32->v3',ped,2)
    if not p or not finite(rx) or not finite(ry) or not finite(rz) or math.max(math.abs(rx),math.abs(ry),math.abs(rz))>6.4 then fk.captureState=nil;feedback('CALIBRATION ROTATION UNAVAILABLE');return true end
    local v=velocity(ped)
    local stage=not c.move and v and horizontal(v)<.20 and math.abs(v.z)<.20 and not air(ped) and 'STAND' or 'MOVE'
    local rows={string.format('RUNVI78|BEGIN|%s|%d|%s|%s|%.6f,%.6f,%.6f',c.sid,c.n,c.model,stage,rx,ry,rz)}
    local good=0
    for _,h in ipairs(fk.hashes) do
        local i=c.ids[h]
        local xyz=fk.pos(ped,i)
        local x,y,z=optional(vise.native.call,'ENTITY::_GET_WORLD_ROTATION_OF_ENTITY_BONE','h,i32,b,i32->v3',ped,i,false,2)
        if xyz and finite(x) and finite(y) and finite(z) and math.max(math.abs(x),math.abs(y),math.abs(z))<=6.4 then
            good=good+1
            rows[#rows+1]=string.format('RUNVI78|B|%s|%d|%08x|%d|%.6f,%.6f,%.6f|%.6f,%.6f,%.6f',c.sid,c.n,h,i,xyz.x-p.x,xyz.y-p.y,xyz.z-p.z,x,y,z)
        end
    end
    rows[#rows+1]=string.format('RUNVI78|END|%s|%d|%d',c.sid,c.n,good)
    fk.logRows=rows;fk.logRead=1
    return true
end
function fk.cancelCapture()
    if fk.captureState then fk.captureState=nil;diagEvent('RIG78_ABORT',nil,'capture cancelled') end
end
function fk.dictName(ped,tr)
    local model=fk.model(ped)
    if not model then return nil end
    return 'rv78_'..model..'_'..tr.clip:sub(4)
end
-- Candidate labels from the NotHGM community index. Existence is not
-- evidence of a playable clip. Never stream or play these unverified names.
fk.referenceLabels={
    'gameplay@traversal@female_generic@land@normal@stand@flat_jump',
    'gameplay@traversal@generic@climb_over@grab@normal@stand@flip_a@200_275@enter',
    'gameplay@traversal@generic@climb_over@grab@normal@stand@flip_a@200_275@land',
    'gameplay@traversal@generic@jump@swim@normal@vault@back_flip',
    'gameplay@traversal@generic@jump@swim@normal@vault@cannonball',
    'gameplay@traversal@generic@jump@swim@normal@vault@front_flip',
    'gameplay@traversal@generic@jump@swim@normal@vault@head_first',
    'gameplay@traversal@generic@land@normal@stand@flat_jump',
}
function fk.probeLabel()
    if diagMode~='POSE' or action or not diag.active then return end
    local i=(fk.probedLabels or 0)+1
    local name=fk.referenceLabels[i]
    if not name then return end
    fk.probedLabels=i
    local known=optional(vise.anim.dict_exists,name)
    diagEvent('DICT_PROBE',nil,'exists='..(known==true and '1' or known==false and '0' or '?')..' '..name)
end
function fk.warm(ped,dt)
    fk.warmAge=(fk.warmAge or 0)+dt
    if fk.warmAge<.12 then return end
    fk.probeLabel()
    fk.warmAge=0;fk.warmIndex=((fk.warmIndex or 0)%(#allMoves+2))+1
    local d=fk.dictName(ped,allMoves[fk.warmIndex] or {clip=fk.warmIndex==#allMoves+1 and 'fk_roll' or 'fk_backroll'})
    if d then
        local present=optional(vise.anim.dict_exists,d)==true
        local loaded=present and optional(vise.anim.has_dict_loaded,d)==true
        fk.packStates=fk.packStates or {}
        local state=present and (loaded and 'loaded' or 'registered') or 'missing'
        if fk.packStates[d]~=state then
            fk.packStates[d]=state;diagEvent('ZCD_PACK',nil,d..' '..state)
        end
        if present and not loaded then optional(vise.anim.request_dict,d) end
    end
end
function fk.verifyRig(ped,model)
    if fk.rigPed==ped and fk.rigModel==model then return true end
    local ids={}
    for _,h in ipairs(fk.hashes) do
        local i=fk.indexHash(ped,h)
        if not i or ids[i] then return false end
        ids[i]=true
    end
    fk.rigPed=ped;fk.rigModel=model
    diagEvent('RIG_VERIFIED',nil,tostring(model)..' 78 unique bone IDs')
    return true
end
function fk.captureLandmarks(ped)
    local names={'skel_pelvis','skel_head','skel_r_upperarm','skel_r_forearm','skel_r_hand','skel_l_upperarm','skel_l_forearm','skel_l_hand',
     'skel_r_thigh','skel_r_calf','skel_r_foot','skel_l_thigh','skel_l_calf','skel_l_foot'}
    local r={id={},f=forward(ped)}
    if not r.f then return nil end
    r.right={x=r.f.y,y=-r.f.x,z=0}
    local seen={}
    for i,n in ipairs(names) do r.id[i]=fk.index(ped,n);if not r.id[i] or seen[r.id[i]] then return nil end;seen[r.id[i]]=true end
    return r
end
function fk.release(a)
    if not a.submitted or a.stopped then return end
    a.stopped=true
    local playing=optional(vise.anim.is_playing,a.ped,a.dict,a.animName)
    if playing==false and a.observed and not a.requestRejected then
        a.released=true;diagEvent('RELEASE_CONFIRMED',a,'natural: named task absent')
        fk.post={ped=a.ped,model=a.model,dict=a.dict,animName=a.animName,rig=a.rig,a=a,age=0,index=1,pending=false,retries=0}
        return
    end
    -- Clean landings blend back into locomotion. Preserve the short cancel
    -- for buffered tricks, rolls, interrupted clips and midair hand-offs.
    local easeOut=a.guided and a.guided.flat and a.guided.ended and a.recovered
        and a.curveComplete and not fk.rollArm and #queue==0
    local speed=easeOut and 6.0 or 8.0
    if a.guided then diagEvent('PLANT',a,'u='..num(a.lastU,3)..' delay='..num(a.guided.delay,3)..' stop='..num(speed,1)..' queued='..#queue) end
    local ok=optional(vise.anim.stop,a.ped,a.dict,a.animName,speed)
    diagEvent('ZCD_STOP',a,tostring(ok))
    fk.post={ped=a.ped,model=a.model,dict=a.dict,animName=a.animName,rig=a.rig,a=a,age=0,index=1,pending=true,retries=0,lastRetry=0}
    if ok~=true then diagEvent('STOP_REQUEST_UNCONFIRMED',a,tostring(ok)) end
end
function fk.retryRelease(r)
    if not r or not r.pending or not exists(r.ped) or fk.model(r.ped)~=r.model then return end
    local playing=optional(vise.anim.is_playing,r.ped,r.dict,r.animName)
    if playing==false then r.pending=false;r.a.released=true;return end
    if r.lastRetry and r.age-r.lastRetry<.20 then return end
    r.lastRetry=r.age;r.retries=r.retries+1
    optional(vise.anim.stop,r.ped,r.dict,r.animName,8)
    diagEvent('RELEASE_RETRY',r.a,'named clip only')
end
function fk.observeRelease(ped,dt)
    local r=fk.post
    if not r then return end
    if r.ped~=ped or (r.model and fk.model(ped)~=r.model) then fk.post=nil;return end
    r.age=r.age+dt
    local playing=optional(vise.anim.is_playing,ped,r.dict,r.animName)
    if r.pending then
        if playing==false then
            -- Ownership is released even if normal engine recovery is crouched.
            -- Readiness of the next move is checked separately; no indefinite
            -- lock based on torso alone and no clearing other tasks.
            r.pending=false;r.a.released=true
            diagEvent('RELEASE_CONFIRMED',r.a,'t='..num(r.age,3))
        elseif r.age>=.20 and r.retries<2 then fk.retryRelease(r)
        elseif r.age>=1.2 and not r.warned then
            r.warned=true;r.a.releaseFailed=true;clearQueue()
            feedback('CLIP STILL ACTIVE - CANCEL OR SWITCH CHARACTER')
            diagEvent('RELEASE_TIMEOUT',r.a,'named task remains active')
        end
    end
    local at=({.15,.50,1.0})[r.index]
    if at and r.age>=at and r.rig then
        local hip,head=fk.pos(ped,r.rig.id[1]),fk.pos(ped,r.rig.id[2])
        local torso=hip and head and fk.unit(hip,head)
        diagEvent('RELEASE_OBS',r.a,'t='..num(r.age,2)..' playing='..bool(playing)..' upright='..num(torso and torso.z,2))
        r.index=r.index+1
    end
    if not r.pending and (not r.rig or r.index>3) then fk.post=nil end
end
function fk.ground(p)
    if not p then return nil end
    local z,n=buffer.create(4),buffer.create(16)
    local hit=optional(vise.native.call,'MISC::GET_GROUND_Z_AND_NORMAL_FOR_3D_COORD','v3,buf,buf->b',p.x,p.y,p.z+.35,z,n)
    if hit~=true then return nil end
    local g,nz=buffer.readf32(z,0),buffer.readf32(n,8)
    if not finite(g) or not finite(nz) or nz<.72 or g>p.z+.36 or g<p.z-25 then return nil end
    return g
end
-- Physical profiles in local forward/right space; values are playtest targets,
-- not a promised engine velocity. Native and direct launches share these limits.
fk.profiles={
    fk_palmdrop={min=2.38,max=3.2,carry=.82,boost=.14,z=2.38,travel=.83,sign=1},
    fk_cork={min=2.3,max=7.9,carry=.96,boost=.35,z=5.88,travel=.8,sign=1},
    fk_frog={min=2.12,max=7.4,carry=.93,boost=.46,z=5.7,travel=.63,sign=1},
    fk_gainerfull={min=2.38,max=7.7,carry=.95,boost=.50,z=5.96,travel=.77,sign=1},
    fk_inward={min=2.14,max=3.7,carry=.8,boost=.3,z=4.4,travel=.6,sign=-1},
    fk_inside={min=1.89,max=3.8,carry=.81,boost=.31,z=4.27,travel=.55,sign=-1},
    fk_doubleback={min=1.65,max=3.2,carry=.82,boost=.37,z=6.06,travel=.5,sign=-1},
    fk_fullback={min=1.71,max=3.1,carry=.8,boost=.35,z=6.18,travel=.5,sign=-1},
    fk_wallfront={min=2.6,travel=.8,sign=-1,z=5.25,exit=3.05},
    fk_wallside={min=2.7,travel=.8,sign=-1,z=5.36,exit=3.10},
    fk_wallfull={min=2.8,travel=.9,sign=-1,z=5.62,exit=3.22},
    fk_wall720={min=2.9,travel=.9,sign=-1,z=5.88,exit=3.28},
    fk_doublewall={min=2.9,travel=.86,sign=-1,z=6.03,exit=3.15},
    fk_accuracy={min=1.55,max=3.8,carry=.79,boost=.2,z=4.65,travel=.41,sign=1},
    fk_monkey={min=2.85,max=4.5,carry=.9,boost=.23,z=4.25,travel=.82,sign=1},
    fk_speed={min=3.55,max=5.8,carry=.98,boost=.40,z=4.10,travel=.82,sign=1},
    fk_dash={min=3.15,max=4.9,carry=.96,boost=.38,z=4.3,travel=.82,sign=1},
    fk_bomb={min=1.85,max=5.5,carry=.83,boost=.21,z=4.75,travel=.5,sign=1},
    fk_turn={min=1.48,max=4.3,carry=.85,boost=.20,z=4.05,travel=.34,sign=1},
    fk_monkeygainer={min=3.45,max=4.8,carry=.93,boost=.45,z=5.68,travel=1.1,sign=1},
    fk_reverse={min=3.25,max=5.1,carry=.98,boost=.26,z=4.7,travel=.9,sign=1},
    fk_overbah={min=1.85,max=3.2,carry=.80,boost=.27,z=5.65,travel=.5,sign=-1},
    fk_front540={min=2.30,max=7.65,carry=.98,boost=.45,z=6.03,travel=.85,sign=1},
    fk_flyroll={min=3.30,max=6.75,carry=.98,boost=.54,z=4.7,travel=1,sign=1},
    fk_tsuka={min=2.30,max=6.85,carry=.92,boost=.45,z=6.05,travel=.74,sign=1},
    fk_wallleg={min=2.4,travel=.83,sign=-1,z=5.28,exit=2.90},
    fk_wallgainer={min=2.6,travel=.9,sign=-1,z=5.64,exit=3.55},
    fk_rayden={min=2.65,travel=.9,sign=-1,z=5.67,exit=3.38},
    fk_palmside={min=2.4,travel=.76,sign=-1,z=5.35,exit=2.97},
    fk_palm={min=2.4,travel=.74,sign=-1,z=5.32,exit=3.0},
    fk_palmblansh={min=2.65,travel=.85,sign=-1,z=5.63,exit=3.25},
    fk_wallroll={min=2.4,travel=.73,sign=-1,z=5.20,exit=2.85},
    fk_steep={min=2.5,travel=.70,sign=-1,z=5.91,exit=2.88},

    fk_front={min=1.65,max=8.6,carry=.97,boost=.55,z=5.35,travel=.50,sign=1},
    fk_back={min=1.45,max=3.4,carry=.86,boost=.35,z=5.45,travel=.40,sign=-1},
    fk_gainer={min=2.05,max=8.8,carry=.98,boost=.8,z=5.70,travel=.60,sign=1},
    fk_superman={min=3.36,max=8.8,carry=1,boost=.9,z=5.45,travel=.80,sign=1},
    fk_wallback={min=2.70,travel=.85,sign=-1,z=5.25,exit=2.95},
    fk_wallflash={min=2.90,travel=.90,sign=-1,z=5.45,exit=3.25},
    fk_wallpike={min=2.60,travel=.80,sign=-1,z=5.35,exit=2.85},
    fk_backfull={min=1.72,max=3.5,carry=.90,boost=.42,z=5.85,travel=.53,sign=-1},
    fk_layout={min=2.35,max=8.65,carry=.97,boost=.65,z=5.68,travel=.65,sign=1},
    fk_sideleft={min=2.10,max=4.1,carry=.91,boost=.40,z=5.45,travel=.62,sign=-1,side=true},
    fk_sideright={min=2.10,max=4.1,carry=.91,boost=.40,z=5.45,travel=.62,sign=1,side=true},
    fk_pike={min=2.15,max=8.5,carry=.96,boost=.65,z=5.55,travel=.64,sign=1},
    fk_flash={min=1.80,max=3.7,carry=.88,boost=.42,z=5.72,travel=.53,sign=-1},
    fk_back720={min=2.60,max=8.7,carry=.99,boost=.35,z=6.10,travel=.92,sign=1},
    fk_droptuck={min=2.00,max=3.6,carry=.82,boost=.32,z=4.18,travel=.68,sign=-1},
    fk_blansh={min=1.8,max=3.3,carry=.8,boost=.25,z=3.95,travel=.60,sign=-1},
}
function fk.clamp(x,l,h) return math.max(l,math.min(h,x)) end
-- Travel and somersault are independent. A running 720 keeps forward speed.
function fk.axis(tr,r)
    local spec=fk.profiles[tr.clip]
    return spec and spec.side and r.right or r.f
end
function fk.airCompatible(tr,r,v)
    local pr=fk.profiles[tr.clip]
    return pr and not tr.support and not tr.vault and not tr.wall and not tr.ledge and horizontal(v)>=.65 and fk.dot(v,fk.axis(tr,r))*pr.sign >= .35
end
function fk.profileVector(tr,v,f)
    local pr=fk.profiles[tr.clip]
    if not pr or tr.wall or not f or horizontal(v)>9 then return nil end
    if pr.side then f={x=f.y,y=-f.x,z=0} end
    local along=v.x*f.x+v.y*f.y
    local right=v.x*f.y-v.y*f.x
    local speed=fk.clamp(math.max(pr.min,math.max(0,along*pr.sign)*pr.carry+pr.boost),pr.min,pr.max)
    local side=pr.side and fk.clamp(right*.87,-6.6,6.6) or fk.clamp(right*.65,-1.1,1.1)
    return {x=f.x*speed*pr.sign+f.y*side,y=f.y*speed*pr.sign-f.x*side,z=pr.z}
end
-- Match a physical airtime to each short ground trick. Vault, ledge,
-- springboard and rooftop routes retain the clearance they were checked for.
function fk.groundVector(a,v,f)
    local w=fk.profileVector(a.tr,v,f)
    if not w or not a.useDirect or a.spring or a.tr.vault or a.tr.ledge then return w end
    if a.lowArc then
        w.z=a.lowArc
        if a.wetScale then
            w.x=w.x*a.wetScale;w.y=w.y*a.wetScale
        end
        if a.compact then
            local base=a.tr.clip=='fk_cork' and 1.93 or (a.tr.intoRoll and 2.45 or 1.05)
            local speed=math.max(base,math.min(a.tr.runup,a.approach)+.22)
            w.x=f.x*speed;w.y=f.y*speed
        end
    end
    return w
end
-- The launch needs a dry handhold below the wrists and a drop ahead,
-- including both sides of the shoulder line. No launch on a missing ray.
function fk.frontLip(p,f,g)
    if not g then return false end
    local r={x=f.y,y=-f.x,z=0}
    local first
    for _,side in ipairs({-.19,.19}) do
        local q=at(p,r,side,.15)
        local here,wet=fk.surface(at(q,f,.28,0))
        if wet or not here or math.abs(here-g)>.09 then return false end
        for _,n in ipairs({.76,1.29}) do
            local z=fk.surface(at(q,f,n,0))
            if not z or g-z<1.35 or g-z>5.20 then return false end
        end
        -- Locate the last solid point along both palm lines.
        local lo,hi=.28,.76
        for _=1,5 do
            local mid=(lo+hi)*.5
            local z,liquid=fk.surface(at(q,f,mid,0))
            if not z then return false end
            if not liquid and math.abs(z-g)<.09 then lo=mid
            elseif g-z>=1.35 then hi=mid else return false end
        end
        if lo<.35 or lo>.57 or (first and math.abs(first-lo)>.088) then return false end
        first=lo
    end
    return true
end
function fk.edgeOK(tr,p,f,g)
    if tr.lip then return fk.frontLip(p,f,g) end
    return fk.behindDrop(p,f,g)
end
function fk.behindDrop(p,f,g)
    if not p or not f or not g then return nil end
    -- Confirm both probes behind the facing direction are lower, not missing.
    local d1=fk.ground({x=p.x-f.x*.90,y=p.y-f.y*.90,z=p.z+.1})
    local d2=fk.ground({x=p.x-f.x*1.55,y=p.y-f.y*1.55,z=p.z+.1})
    if not d1 or not d2 or g-d1<1.35 or g-d2<1.35 or g-d1>5.2 or g-d2>5.2 then return nil end
    return math.min(g-d1,g-d2)
end
function fk.flightTime(p,v,dest,offset)
    local dz=p.z-dest-offset
    local disc=v.z*v.z+2*9.81*dz
    if not finite(disc) or disc<0 then return nil end
    local t=(v.z+math.sqrt(disc))/9.81
    if not finite(t) or t<.10 or t>3.2 then return nil end
    return t
end
-- GET_WATER_HEIGHT_NO_WAVES accepts one packed vector and an output float.
-- A zero-height sea is valid; reject an untouched output even on success.
function fk.waterAt(p)
    local out=buffer.create(4)
    buffer.writef32(out,0,999999)
    if optional(vise.native.call,'WATER::GET_WATER_HEIGHT_NO_WAVES','v3,buf->b',p.x,p.y,p.z,out)~=true then return nil end
    local z=buffer.readf32(out,0)
    return finite(z) and z<=p.z+.35 and z>=p.z-24 and z or nil
end
function fk.surface(p)
    local z=fk.ground(p)
    if not z then return nil end
    local w=fk.waterAt(p)
    if w and w>z+.18 then
        if not U.settings.splash or w-z<1.35 then return nil end
        return w,true
    end
    return z,false
end
-- The VISE object ABI requires a 64-bit model key, never a joaat32 label.
function fk.boardModel(p)
    if not vise.mm3_64 or not vise.native.handle_valid then return false end
    local model=optional(vise.mm3_64,'prop_am_pool_divingboard_01a')
    if type(model)~='string' or #model~=18 then return false end
    local h=optional(vise.native.call,'OBJECT::GET_CLOSEST_OBJECT_OF_TYPE','v3,f32,u64,b,b->h',p.x,p.y,p.z,3.6,model,false,false)
    if not h or optional(vise.native.handle_valid,h)~=true then return false end
    local hModel=fk.model(h)
    return hModel~=nil and hModel==model:sub(3):lower()
end
function fk.board(p,f,g)
    if not (U.settings.spring and U.settings.splash and g) then return false end
    -- A narrow raised tongue with a dry centreline and deep water on three sides.
    local side={x=f.y,y=-f.x,z=0}
    local w,wet=fk.surface(at(p,f,.85,.3))
    if not wet or g-w<.45 or g-w>3.8 then return false end
    for _,d in ipairs({-.48,-.15,.05}) do
        local floor,liquid=fk.surface(at(p,f,d,.2))
        if not floor or liquid or math.abs(floor-g)>.13 then return false end
    end
    -- A verified board only relaxes lateral clearance near a narrow deck.
    -- Dry centre, forward depth, runout and swept headroom are still required.
    local verified=fk.boardModel(p)
    local sides=verified and .94 or .80
    for _,d in ipairs({-sides,sides}) do
        local floor,liquid=fk.surface(at(p,side,d,.15))
        if not liquid or math.abs(floor-w)>.18 then return false end
    end
    return true,verified
end
function fk.springTick(ped,dt)
    if not U.settings.spring or not U.settings.splash or clipPreview or physicsProbe or fk.rollArm
        or (action and (not action.tr or action.tr.kind~='jump')) then fk.boardRun=nil;return end
    local b=fk.boardRun
    if not air(ped) then
        fk.boardAge=(fk.boardAge or .1)+dt
        if b and not b.pending then b.age=b.age+dt end
        if b and (b.pending or b.age>.18) then fk.boardRun=nil end
        if fk.boardAge<.095 then return end
        fk.boardAge=0
        local p,f=position(ped),forward(ped)
        if not p or not f then fk.boardRun=nil;return end
        -- Cheap first test keeps ordinary dry runs off the full geometry path.
        local ahead=fk.waterAt(at(p,f,.85,.3))
        if not ahead or p.z-ahead>5.4 then fk.boardRun=nil;return end
        local g=fk.ground(p)
        if fk.board(p,f,g) and p.z-g>.35 and p.z-g<1.45 then
            fk.boardRun={ped=ped,rig={f=f},offset=p.z-g,o=p,age=0,takeoffFloor=g,spring=true}
        else fk.boardRun=nil end
        return
    end
    if not b or b.ped~=ped then return end
    local p,v=position(ped),velocity(ped)
    b.age=b.age+dt
    if not p or not v or b.age>.38 or v.z<.9 or v.z>=6.12 or horizontal(v)>6 or distance2(p,b.o)>1.5^2 then fk.boardRun=nil;return end
    if not b.pending then
        if p.z-b.o.z<.07 then return end
        local f=b.rig.f
        if fk.dot(v,f)<-.15 then fk.boardRun=nil;return end
        local extra=math.max(0,1.55-fk.dot(v,f))
        local target={x=v.x+f.x*extra,y=v.y+f.y*extra,z=math.min(6.18,v.z+2.3)}
        local path=fk.plan(b,p,target,true)
        if not path or not path.water or not fk.startPath(b,path) then fk.boardRun=nil;return end
        b.pending=true;return
    end
    local result=fk.pollPath(b,dt)
    if result=='pending' then return end
    fk.boardRun=nil
    if result~='clear' or distance2(p,b.plan.origin)>.46^2 then return end
    local t=b.plan.v
    local check=fk.plan(b,p,t,true)
    if not check or not check.water or distance2(check.target,b.plan.target)>.45^2 then return end
    if impulse(ped,t.x,t.y,t.z,7) then diagEvent('BOARD_LAUNCH',action,'native jump vz='..num(v.z,2)..' target='..num(t.z,2));feedback('SPRINGBOARD') end
end
function fk.waterContact(ped)
    local a=action
    if not a or not a.plan or not a.plan.water or not a.flightVerified then return false end
    if optional(vise.native.call,'ENTITY::IS_ENTITY_IN_WATER','h->b',ped)~=true then return false end
    local p,v=position(ped),velocity(ped)
    local w=p and fk.waterAt(at(p,a.rig.f,0,.70))
    local confirmed=w and v and math.abs(w-a.plan.dest)<.4 and math.abs(p.z-w)<1.6 and v.z<=.8
        and a.seenAir and a.descending and not a.probe and a.shapeSeen and a.recovered and a.turnDirectionSeen
        and not a.unstable and (a.lastU or 0)>(a.tr.waterOnly and .58 or .83) and fk.motionValid(a,p)
    if a.tr.waterOnly then diagEvent('SPLASH_TUCK',a,'last='..num(a.lastU,3)..' folded='..num(a.tuckedAt,3)) end
    fk.rollArm=nil;fk.boardRun=nil;clearQueue()
    a.landed=confirmed==true
    diagEvent('WATER_ENTRY',a,'confirmed='..bool(confirmed==true))
    if confirmed then H.pulse(a,'splash',110,105);a.label=a.label..' / Splash' end
    finish(confirmed and 'water entry confirmed' or 'unverified water entry',confirmed==true,false)
    return true
end
-- Impact assistance only for a timed manual command. It changes downward
-- velocity once; damage remains the game's decision. Never touch health.
-- Observe real damage for A/B playtests. Healing, invulnerability and damage
-- multipliers are deliberately outside this module. Compare like-for-like falls.
function fk.impactTick(ped,dt)
    local m=fk.impact
    if m and m.ped~=ped then fk.impact=nil;m=nil end
    if not m and not fk.rollArm and not air(ped) then return end
    local v=velocity(ped)
    if not v then return end
    if air(ped) then
        if not m and v.z<-1 then
            m={ped=ped,peak=0,age=0,hp=optional(vise.native.call,'ENTITY::GET_ENTITY_HEALTH','h->i32',ped)}
            fk.impact=m
        end
        if m then
            m.peak=math.max(m.peak,-v.z);m.last=-v.z;m.wait=0;m.age=m.age+dt
            if fk.rollArm and fk.rollArm.timed then m.pressed=true end
            if m.age>8 then fk.impact=nil end
        end
    elseif m then
        m.wait=(m.wait or 0)+dt
        if m.wait>=.16 then
            fk.impact=nil
            local hp=optional(vise.native.call,'ENTITY::GET_ENTITY_HEALTH','h->i32',ped)
            if m.peak>=3 then
                diagEvent('FALL_OBS',action,'peak='..num(m.peak,2)..' final='..num(m.last,2)..' C='..bool(m.pressed==true)..' brake='..bool(m.braked==true)..' hp0='..tostring(m.hp)..' hp1='..tostring(hp)..' delta='..((finite(hp) and finite(m.hp)) and tostring(m.hp-hp) or 'NA'))
            end
        end
    end
end
function fk.rollBrake(r,p,v,dt)
    if (fk.impact and fk.impact.braked) or r.braked or not r.timed or not U.settings.rollAssist or r.peak>12.5 or v.z> -5.0 or v.z< -12.5 then return end
    if action and (action.probe or action.preview or not action.recovered) then return end
    local f=forward(r.ped);local speed=horizontal(v)
    if not f or speed<1.65 or speed>8 or fk.dot(f,v)<speed*.7 then return end
    local floor,wet=fk.surface(p)
    if not floor or wet then return end
    local gap=p.z-floor-(fk.gaps and fk.gaps[r.model] or .90)
    if gap<.04 or gap>1.65 then return end
    local atLand=at(p,f,speed*gap/(-v.z),0)
    if not r.brakeRay then
        local dict='rv78_'..r.model..'_roll'
        if optional(vise.anim.has_dict_loaded,dict)~=true or not fk.verifyRig(r.ped,r.model) then return end
        for _,d in ipairs({0,.55,1.1,1.8}) do
            local z,liquid=fk.surface(at(atLand,f,d,0))
            if not z or liquid or math.abs(floor-z)>.22 then return end
        end
        local origin={x=atLand.x,y=atLand.y,z=floor+.65}
        local ray={ped=r.ped}
        if not startRay(ray,origin,at(origin,f,1.8,0),.36) then return end
        r.brakeRay=ray;r.brakeLand=atLand;r.brakeFloor=floor
        return
    end
    if not r.brakeClear then
        local state,h=pollRay(r.brakeRay,dt)
        if state=='pending' then return end
        if state~='done' or h.hit then r.timed=false;return end
        r.brakeClear=true
    end
    if math.abs(floor-r.brakeFloor)>.12 or (atLand.x-r.brakeLand.x)^2+(atLand.y-r.brakeLand.y)^2>.25 or gap>.78 then return end
    local vz=math.max(-5.25,v.z*.48)
    if impulse(r.ped,v.x,v.y,vz,8) then r.braked=true;if fk.impact then fk.impact.braked=true end;diagEvent('ROLL_BRAKE',action,'before='..num(v.z,2)..' target='..num(vz,2)..' gap='..num(gap,2)) end
end
-- Detect a low, shallow, broad obstacle, not a model hash. Both rails and
-- parapets may qualify. Three independent face samples require a near-flat front.
-- Matching phase windows and local approach slopes in tools/motion35.py.
fk.catches={
 fk_monkey={.397,-.355,3.10,'both'},fk_monkeygainer={.267,-.344,4.35,'both'},
 fk_speed={.405,-.203,3.50,'right'},fk_reverse={.426,.208,3.85,'left'},fk_dash={.519,.156,3.42,'both'}}
function fk.checkCatch(a,u,pts)
    local k=fk.catches[a.tr.clip]
    if not k or not a.railPoint or not a.top or math.abs(u-k[1])>.095 then return end
    local function hand(q)
        local d=fk.dot(q,a.rig.f)-fk.dot(a.railPoint,a.rig.f)
        local h=q.z-a.top
        local x=math.abs(fk.dot(q,a.rig.right)-fk.dot(a.railPoint,a.rig.right))
        return d>=-.10 and d<=.34 and h>=-.055 and h<=.17 and x<.43
    end
    local good=(k[4]=='left' or hand(pts[5])) and (k[4]=='right' or hand(pts[8]))
    if good and not a.vaultSeen then
        a.vaultSeen=true
        diagEvent('VAULT_HAND',a,'phase='..num(u,3)..' right='..num(pts[5].z-a.top,3)..' left='..num(pts[8].z-a.top,3))
    end
end
function fk.vaultBegin(a,p,v,g,airborne)
    local f=a.rig.f
    if airborne or fk.dot(f,v)<1.5 or math.abs(fk.dot(a.rig.right,v))>1.75 or horizontal(v)>6.5 then feedback('RUN TOWARD A LOW RAIL');return false end
    a.rail={};a.floor=g;a.floorPos=p
    for _,dx in ipairs({0,-.26,.26}) do
        local r={ped=a.ped};local b=at(p,a.rig.right,dx,0);b.z=g+.61
        if not startRay(r,b,at(b,f,2.55,0)) then return false end
        a.rail[#a.rail+1]=r
    end
    a.stage='rail-face';a.stageAge=0;action=a;diagAction(a)
    return true
end
function fk.vaultTick(a,p,v,dt)
    local f=a.rig.f;local now=forward(a.ped)
    local function abort(why)diagEvent('VAULT_REJECT',a,why);finish(why)end
    if not now or fk.dot(now,f)<.94 or air(a.ped) or a.age>.38 then abort('VAULT / APPROACH CHANGED');return end
    local pending=false
    for i,r in ipairs(a.rail) do
        if not r.done then
            local status,result=pollRay(r,dt)
            if status=='pending' then pending=true
            elseif status~='done' then abort('VAULT / PROBE FAILURE');return
            else r.done=result end
        end
    end
    if pending then return end
    local g=a.floor
    if a.stage=='rail-face' then
        local c=a.rail[1].done
        if not c.hit then abort('NO LOW BARRIER');return end
        for _,r in ipairs(a.rail) do
            local h=r.done
            if not h.hit or math.abs(h.n.z)>.25 or fk.dot(h.n,f)>-.85
                or math.abs(fk.dot(h.p,f)-fk.dot(c.p,f))>.1 then abort('RAIL TOO NARROW OR ANGLED');return end
        end
        a.railPoint=c.p;a.rail={}
        local b=at(c.p,f,.045,0);b.z=g+1.55
        for i,d in ipairs({0,.85}) do
            local r={ped=a.ped};local start=at(b,f,d,0)
            if not startRay(r,start,at(start,f,0,-1.9)) then abort('NO RAIL TOP');return end
            a.rail[i]=r
        end
        local r={ped=a.ped};local head={x=p.x,y=p.y,z=g+1.68}
        if not startRay(r,head,at(head,f,3.1,0),.30) then abort('NO CLEARANCE');return end
        a.rail[3]=r;a.stage='rail-top';return
    end
    local top,far,head=a.rail[1].done,a.rail[2].done,a.rail[3].done
    local dist=fk.dot(a.railPoint,f)-fk.dot(p,f)
    if not top.hit or top.n.z<.73 or top.p.z-g<.64 or top.p.z-g>1.18 or not far.hit or far.n.z<.77 or math.abs(far.p.z-g)>.26 or head.hit or dist<.93 or dist>2.5 then abort('VAULT / BAD TOP OR RUNOUT');return end
    a.top=top.p.z;a.targetV=fk.profileVector(a.tr,v,f)
    if not a.targetV then abort('VAULT / SPEED');return end
    local plan=fk.plan(a,p,a.targetV,true)
    if not plan or plan.water or fk.dot(plan.target,f)-fk.dot(a.railPoint,f)<.94 or not fk.startPath(a,plan) then abort('VAULT / LANDING BLOCKED');return end
    diagEvent('VAULT_TOP',a,'h='..num(a.top-g,2)..' ahead='..num(dist,2))
    a.rail=nil;a.stage='clearance';a.stageAge=0
end

function fk.plan(a,p,v,grounded)
    local g=fk.ground(p)
    if not g then return nil,'ground probe unavailable' end
    local horizon=fk.flightTime(p,v,g,a.offset)
    if not horizon then return nil,'flight budget unavailable' end
    local dest,target,wet
    -- Recompute the projected contact using measured surfaces, never clamp
    -- a rooftop descent to the press height. Reject nonconvergent edges.
    for i=1,3 do
        target={x=p.x+v.x*horizon,y=p.y+v.y*horizon,z=p.z+math.max(.5,math.max(0,v.z)^2/19.62+.50)}
        dest,wet=fk.surface(target)
        if not dest then return nil,'landing surface unconfirmed' end
        local source=a.takeoffFloor or g
        if grounded and (dest-source>1.15 or source-dest>5.2) then return nil,'landing elevation outside checked range' end
        if a.tr and a.tr.ledge and source-dest<1.35 then return nil,a.tr.lip and 'NEEDS A DROP AHEAD' or 'NEEDS A DROP BEHIND' end
        local t=fk.flightTime(p,v,dest,a.offset)
        if not t then return nil,'landing budget unavailable' end
        if math.abs(t-horizon)<.10 then horizon=t;break end
        if i==3 then return nil,'landing prediction unstable' end
        horizon=t
    end
    -- Already-falling actors receive no custom lift. They may finish an airborne
    -- trick at a higher descent speed, but the game retains damage and ragdoll.
    if v.z-9.81*horizon < -(grounded and 13.2 or 15.7) then return nil,'landing speed outside limits' end
    target={x=p.x+v.x*horizon,y=p.y+v.y*horizon,z=dest+a.offset}
    local endFloor,endWet=fk.surface({x=target.x,y=target.y,z=target.z+.5})
    if wet and a.tr and (a.tr.wall or a.tr.vault or a.tr.intoRoll or a.tr.pivot) then return nil,'NEEDS DRY LANDING' end
    if not wet and (a.spring or (a.tr and a.tr.waterOnly)) then return nil,'NEEDS DEEP WATER' end
    if wet~=endWet or not endFloor or math.abs(endFloor-dest)>.22 then return nil,'landing edge unstable' end
    -- Check the footprint around planned contact (avoid a ledge cliff).
    local f=a.rig.f
    for _,side in ipairs({-.28,.28}) do
        local q={x=target.x+f.y*side,y=target.y-f.x*side,z=target.z+.5}
        local z,isWater=fk.surface(q)
        if isWater~=wet or not z or math.abs(z-dest)>.25 then return nil,'landing width insufficient' end
    end
    for _,along in ipairs({-.22,.22}) do
        local z,isWater=fk.surface({x=target.x+f.x*along,y=target.y+f.y*along,z=target.z+.5})
        if isWater~=wet or not z or math.abs(z-dest)>.25 then return nil,'landing footprint unstable' end
    end
    local plan={water=wet,origin=p,v=v,ground=g,dest=dest,target=target,time=horizon,drop=(a.takeoffFloor or g)-dest}
    if a.useDirect and a.railPoint and a.top then
        local k=fk.catches[a.tr.clip]
        local dist=fk.dot(a.railPoint,f)-fk.dot(p,f)
        if not k or dist<.74 or math.abs(dest-g)>.28 then return nil,'VAULT / PLANT MOVED' end
        local centre=dist+k[2]
        local total=fk.dot(v,f)*horizon
        if centre<.30 or total-centre<.64 or total-dist<.92 then return nil,'VAULT / SHORT RUNOUT' end
        local phase=(k[1]-.079)/.787
        if centre/(phase*horizon)>8.25 or (total-centre)/((1-phase)*horizon)>8.25 then return nil,'VAULT / OUT OF REACH' end
        plan.catch={k=k,dist=dist,f=f,top=a.top-g,total=total,centre=centre}
    end
    return plan,nil
end
function fk.startPath(a,plan)
    local pts={}
    -- Three concurrent swept capsules along the approximate parabola, both
    -- ends above the local floor; this is a bounded forecast, not a teleport.
    for i=0,3 do
        local t=plan.time*i/3
        pts[i+1]=fk.directPoint(plan,t);pts[i+1].z=pts[i+1].z+.42
    end
    a.path={}
    for i=1,3 do
        local r={ped=a.ped}
        local ok,res=pcall(startRay,r,pts[i],pts[i+1],.30)
        if not ok or not res then return false end
        a.path[i]=r
    end
    if a.useDirect and a.fromGround then
        for i=1,3 do
            local r={ped=a.ped}
            local p,q=pts[i],pts[i+1]
            local ok,res=pcall(startRay,r,{x=p.x,y=p.y,z=p.z+.48},{x=q.x,y=q.y,z=q.z+.48},.30)
            if not ok or not res then return false end
            a.path[#a.path+1]=r
        end
    end
    a.plan=plan
    return true
end
function fk.pollPath(a,dt)
    local pending=false
    for _,r in ipairs(a.path or {}) do
        if not r.clear then
            local ok,status,hit=pcall(pollRay,r,dt)
            if not ok or (status~='done' and status~='pending') then return 'invalid' end
            if status=='pending' then pending=true
            elseif hit.hit then return 'blocked'
            else r.clear=true end
        end
    end
    return pending and 'pending' or 'clear'
end
-- Wall Flips. Verify the wall and exit, then start the primary climb or the diagnostic native approach.
-- Plane proximity is measured geometry, not a native contact event.
function fk.wallProbes(a,p,reach,initial)
    local f=a.rig.f
    a.planeRays={}
    for _,q in ipairs(initial and {{0,-.22},{-.27,.50},{.27,.50},{0,1.47}} or {{-.16,-.36},{.16,.32}}) do
        local r={ped=a.ped}
        local from=at(p,a.rig.right,q[1],q[2])
        if not startRay(r,from,at(from,f,reach,0)) then return false end
        a.planeRays[#a.planeRays+1]=r
    end
    return true
end
function fk.planeDistance(a,p)
    local w=a.plane
    return (p.x-w.p.x)*w.x+(p.y-w.p.y)*w.y
end
function fk.wallPoll(a,dt)
    local f=a.rig.f
    local pending=false
    for _,r in ipairs(a.planeRays) do
        if not r.clear then
            local status,h=pollRay(r,dt)
            if status=='pending' then pending=true
            elseif status~='done' or not h.hit then return 'missing'
            else
                local x,y=wallNormal(h.n,f)
                if not x or math.abs(h.n.z)>.16 or x*f.x+y*f.y>-.94 then return 'oblique' end
                if not a.plane then a.plane={x=x,y=y,p=h.p} end
                if a.plane.x*x+a.plane.y*y<.97 or math.abs(fk.planeDistance(a,h.p))>.11 then return 'uneven' end
                r.clear=true
            end
        end
    end
    return pending and 'pending' or 'ready'
end
function fk.wallBegin(a,p,v,g,inAir)
    local speed=fk.dot(v,a.rig.f)
    if inAir or speed<2.1 or horizontal(v)>7 or math.abs(fk.dot(v,a.rig.right))>1.6 then
        diagEvent('WALL_REJECT',nil,'run-up');feedback('RUN STRAIGHT AT A WALL');return false
    end
    if not fk.wallProbes(a,p,1.95,true) then feedback('WALL PROBES UNAVAILABLE');return false end
    a.floor=g;a.floorPos=p;a.wallState='face';a.stage='wall-face';a.stageAge=0
    action=a;diagAction(a)
    diagEvent('WALL_SCAN',a,'approach='..num(speed,2))
    return true
end
function fk.wallFail(a,why)
    diagEvent('WALL_REJECT',a,why);finish(why);feedback(why)
end
function fk.wallExit(a,p,g)
    local pr=fk.profiles[a.tr.clip]
    local v={x=a.plane.x*pr.exit,y=a.plane.y*pr.exit,z=a.useDirect and (pr.z*.76) or pr.z}
    local plan=fk.plan(a,p,v,true)
    if not plan or math.abs(plan.dest-g)>.62 or not fk.startPath(a,plan) then return false end
    a.targetV=v
    return true
end
function fk.wallTick(a,p,v,dt)
    local f=forward(a.ped)
    local fail=function(why)fk.wallFail(a,why)end
    if not f or fk.dot(f,a.rig.f)<.93 or horizontal(v)>8 then fail('WALL / APPROACH CHANGED');return end
    local state=a.wallState
    if state=='face' then
        local result=fk.wallPoll(a,dt)
        if result=='pending' then return end
        if result~='ready' or air(a.ped) then fail('NEED A TALL FLAT WALL');return end
        local d=fk.planeDistance(a,p)
        if d<.46 or d>1.85 then fail('WALL / CHECK YOUR DISTANCE');return end
        a.head={ped=a.ped}
        local near=at(p,a.rig.f,d-.70,0)
        if not startRay(a.head,at(near,f,0,.40),at(near,f,0,2.08),.30)
            or not fk.wallExit(a,at(near,f,0,.86),a.floor) then fail('WALL / EXIT BLOCKED');return end
        a.wallState='clear';a.stage='wall-clear';a.stageAge=0
        return
    end
    local d=fk.planeDistance(a,p)
    if d<.35 or d>1.94 then fail('WALL / LOST RANGE');return end
    if state=='clear' then
        if not a.head.clear then
            local status,hit=pollRay(a.head,dt)
            if status=='pending' then return end
            if status~='done' or hit.hit then fail('WALL / NO HEADROOM');return end
            a.head.clear=true
        end
        local result=fk.pollPath(a,dt)
        if result=='pending' then return end
        if result~='clear' or air(a.ped) then fail('WALL / EXIT BLOCKED');return end
        if d>1.23 then
            if a.stageAge>.36 or fk.dot(v,f)<.35 then fail('WALL / CLOSER RUN-UP') end
            return
        end
        local g=fk.ground(p)
        if not g or math.abs(g-a.floor)>.16 or math.abs(v.z)>.65 or d<.45 then fail('WALL / UNSTABLE START');return end
        a.o=p;a.floor=g;a.offset=p.z-g;a.takeoffFloor=g
        if a.useDirect then
            if a.offset<.35 or a.offset>1.45 or distance2(a.plan.origin,p)>1.08^2 then fail('WALL / START MOVED');return end
            a.guided={t=0,n=0,last=p,stalled=0}
            a.wallTarget=a.plan.origin;a.stepStart=p
            a.wallState='steps'
            diagEvent('DIRECT_START',a,'primary wall d='..num(d,3))
            local src=a.tr.ms/1000
            local span=fk.clamp((a.plan.time-.012)/.67,src/1.50,src/.81)
            if not fk.submit(a,span,false,0) then return end
            a.stage='wall-steps'
            return
        end
        local ok,jumped=pcall(vise.native.call,'TASK::TASK_JUMP','h,b->',a.ped,false)
        if not ok or jumped==false then fail('WALL / JUMP UNAVAILABLE');return end
        a.wallState='jump';a.stage='native-takeoff';a.stageAge=0
        diagEvent('JUMP_SUBMIT',a,'wall d='..num(d,3))
        return
    end
    if state=='jump' then
        if a.stageAge>.46 then fail('WALL / NO NATIVE ASCENT');return end
        if not air(a.ped) or p.z-a.o.z<.085 or v.z<.55 or d>.98 then return end
        if d<.44 or not fk.wallProbes(a,p,1.2,false) then fail('WALL / STEP OUT OF RANGE');return end
        a.wallState='reach';a.stage='wall-reach';a.stageAge=0
        return
    end
    if not a.guided and not air(a.ped) then fail('WALL / CONTACT INTERRUPTED');return end
    if state=='reach' then
        local status=fk.wallPoll(a,dt)
        if status=='pending' then return end
        if status~='ready' or v.z<.3 or d<.42 or d>.98 then fail('WALL / FOOTING LOST');return end
        local inward=fk.clamp((d-.69)/.22,-1.05,1.05)
        local w=a.plane
        if not impulse(a.ped,-w.x*inward,-w.y*inward,3.75) then fail('WALL / LIFT REJECTED');return end
        a.stepStart=p;a.seenAir=true;a.wallState='steps';a.stageAge=0
        if not a.probe and not fk.submit(a,a.tr.ms/1000,false,0) then return end
        a.stage='wall-steps'
        diagEvent('WALL_RISE',a,'range='..num(d,3))
        return
    end
    if state~='steps' or a.stageAge>.46 then fail('WALL / STEP TIMEOUT');return end
    local u=a.stageAge/(a.tr.ms/1000)
    if not a.probe then
        a.clipAge=a.clipAge+dt
        if optional(vise.anim.is_playing,a.ped,a.dict,a.animName)~=true then
            if a.stageAge>.095 then fail('WALL / CLIP NOT PLAYING') end
            return
        end
        u=optional(vise.native.call,'ENTITY::GET_ENTITY_ANIM_CURRENT_TIME','h,u32,u32->f32',a.ped,vise.joaat(a.dict),vise.joaat(a.animName))
        if not finite(u) or u<0 or u>.31 or (a.lastU and u<a.lastU-.02) then fail('WALL / STEP PHASE');return end
        if not a.observed then a.observed=true;a.observedAge=a.clipAge;a.observedU=u;diagEvent('PLAY_CONFIRMED',a,'wall entry') end
        a.lastU=u;a.actualPhase=u
        local prevFrame=a.shapeFrame
        if not fk.shape(a,u) or a.unstable then fail('WALL / INVALID POSE');return end
        if a.guided then
            if a.shapeFrame==prevFrame then return end
            a.writes=a.writes+1
            local g=a.guided
            if distance2(p,g.last)>.55^2 then fail('WALL / EXTERNAL MOTION');return end
            if p.z-a.stepStart.z>.20 then a.seenAir=true end
            if u<.2 then
                local start,last=a.stepStart,a.wallTarget
                local h,side=math.min(1,u/.19),math.min(1,u/.098)
                local q={x=start.x+(last.x-start.x)*side,y=start.y+(last.y-start.y)*side,z=start.z+(last.z-start.z)*h}
                if distance2(p,q)>.49^2 or fk.planeDistance(a,q)<.42 then fail('WALL / STEP EXCESS');return end
                local ok,out=pcall(vise.native.call,'ENTITY::_SET_ENTITY_COORDS_NO_OFFSET_DEFERRED','h,v3,b,b,b,f32->',a.ped,q.x,q.y,q.z,true,false,false,0.0)
                if not ok or out==false or not impulse(a.ped,0,0,0) then fail('WALL / STEP UNAVAILABLE');return end
                g.last=p
            end
        end
        if a.tr.palm and u>=.075 and u<=.23 then
            local right=fk.pos(a.ped,a.rig.id[5]);local left=fk.pos(a.ped,a.rig.id[8])
            if not right or not left then fail('WALL / HAND UNKNOWN');return end
            local gr,gl=fk.planeDistance(a,right),fk.planeDistance(a,left)
            if gr>=-.18 and gr<=.27 and (a.tr.single or (gl>=-.18 and gl<=.27)) and not a.palmSeen then
                a.palmSeen=true;H.pulse(a,'wall-palm',40,65);diagEvent('WALL_PALM',a,'gap='..num(gr,3))
            end
        elseif not a.tr.palm and u>=.075 and u<=.25 then
            local k=(u<.16 or a.tr.oneLeg) and 11 or 14
            local foot=fk.pos(a.ped,a.rig.id[k])
            if not foot then fail('WALL / FOOT UNKNOWN');return end
            local gap=fk.planeDistance(a,foot)
            if gap>=-.22 and gap<=.28 then
                if k==11 and not a.plantR then
                    a.plantR=true;H.pulse(a,'wall-step',38,55);diagEvent('WALL_STEP_R',a,'gap='..num(gap,3))
                elseif k==14 and a.plantR and not a.plantL then
                    a.plantL=true;diagEvent('WALL_STEP_L',a,'gap='..num(gap,3))
                end
            end
        end
    end
    if u>=.12 and not a.exitCheck then
        local exit=a.wallTarget or at(p,f,0,math.max(0,.21-u)*1.35*math.max(v.z,0))
        if not fk.wallProbes(a,p,1.15,false) or not fk.wallExit(a,exit,a.floor) then fail('WALL / EXIT UNKNOWN');return end
        a.exitCheck=true
        return
    end
    if not a.exitCheck then return end
    local face,path=fk.wallPoll(a,dt),fk.pollPath(a,dt)
    if face=='pending' or path=='pending' then return end
    if face~='ready' or path~='clear' then fail('WALL / PATH CHANGED');return end
    if u<.20 then return end
    if u>.27 or d<.45 or d>.94 or p.z-a.stepStart.z<.29 or distance2(p,a.plan.origin)>.34^2 then fail('WALL / STEP NOT CONFIRMED');return end
    if not a.probe and not (a.palmSeen or (a.plantR and (a.tr.oneLeg or a.plantL))) then
        if u>=.24 then fail(a.tr.palm and 'WALL / MISSED PALM PLANT' or 'WALL / MISSED FOOT PLANT') end
        return
    end
    local v0=a.targetV
    if a.guided then
        if not a.seenAir or not a.wallTarget or distance2(p,a.wallTarget)>.25^2 then fail('WALL / RISE UNCONFIRMED');return end
        a.wallState=nil;a.wallExit=true;a.flightOrigin=p;a.travelOrigin=p;a.overlayOrigin=p
        a.guided=fk.clockFor(a,p);a.guided.start=u;a.stage='air';a.stageAge=0
        diagEvent('WALL_PUSH',a,'primary rise='..num(p.z-a.stepStart.z,3)..' phase='..num(u,3))
        return
    end
    if not impulse(a.ped,v0.x,v0.y,v0.z) then fail('WALL / PUSH REJECTED');return end
    a.wallState=nil;a.wallExit=true;a.flightOrigin=p;a.travelOrigin=p;a.overlayOrigin=p
    a.stage='impulse-check';a.stageAge=0
    diagEvent('WALL_PUSH',a,'rise='..num(p.z-a.stepStart.z,3)..' phase='..num(u,3))
end

function fk.canStart(ped,tr,p,v,preview)
    if cooldown>0 or (fk.post and fk.post.pending) then return false,'WAIT FOR ANIMATION RELEASE',true end
    if horizontal(v)>9 or math.abs(v.z)>15 then return false,'MOTION OUTSIDE LIMITS',true end
    local airborne=air(ped)
    if not airborne and math.abs(v.z)>.65 then return false,'WAIT FOR GROUND CONTACT',true end
    if preview and (airborne or horizontal(v)>.40 or math.abs(v.z)>.35) then return false,'STAND STILL FOR CLIP PREVIEW',true end
    return true
end
function fk.begin(ped,tr,p,v,source,linked)
    local alreadyAir=air(ped)
    local preview=clipPreview and modeIndex~=4 and tr.kind=='fk'
    local ok,msg,retry=fk.canStart(ped,tr,p,v,preview)
    if not ok then feedback(msg);return false,retry end
    local rig,d,model
    model=fk.model(ped)
    if tr.kind=='fk' then
        d=fk.dictName(ped,tr)
        if not d or optional(vise.anim.dict_exists,d)~=true then
            feedback('END: CALIBRATE THIS CHARACTER FIRST');diagEvent('ZCD_NOT_CALIBRATED',nil,tostring(d));return false
        end
        if optional(vise.anim.has_dict_loaded,d)~=true then
            optional(vise.anim.request_dict,d);feedback('ANIMATION LOADING - INPUT BUFFERED');return false,true
        end
        if not fk.verifyRig(ped,model) then feedback('78-BONE MAPPING INCOMPLETE');return false end
        rig=fk.captureLandmarks(ped)
        if not rig then feedback('LANDMARKS UNAVAILABLE');return false end
        local count=optional(vise.native.call,'VISE::_PED_BONE_OVERRIDE_COUNT','h->i32',ped)
        if count~=0 then feedback('ANOTHER MOD CONTROLS POSE');return false end
        -- A release acknowledgement is not permission to start out of a
        -- crouched/falling pose on the ground.
        if not alreadyAir then
            local hip,head=fk.pos(ped,rig.id[1]),fk.pos(ped,rig.id[2])
            local torso=hip and head and fk.unit(hip,head)
            if not torso or torso.z<.70 then feedback('WAIT FOR UPRIGHT RECOVERY');return false,true end
        end
    end
    local a={kind='fk-trick',linked=linked==true,fk=true,ped=ped,model=model,source=source,tr=tr,rig=rig,direct=true,clip=tr.clip,trickId=tr.clip,label=tr.label,
        dict=d,animName=tr.clip:sub(4),points=tr.points,age=0,frames=0,stage='takeoff',o=p,last=p,writes=0,seenAir=false,shapeSeen=false,
        fromGround=not alreadyAir,preview=preview,probe=physicsProbe and not preview and rig~=nil}
    if fk.post and not fk.post.pending then fk.post=nil end
    if a.preview then
        action=a;diagAction(a);diagEvent('ZCD_RIG',a,d..' tracks=78')
        diagEvent('PREVIEW_START',a,'primary; no velocity, no score')
        return fk.submit(a,tr.ms/1000,true,0)
    end
    if not rig then
        action=a;diagAction(a)
        if not alreadyAir then
            local yes,jumped=pcall(vise.native.call,'TASK::TASK_JUMP','h,b->',ped,false)
            if not yes or jumped==false then finish('native jump unavailable');return false end
            diagEvent('JUMP_SUBMIT',a,'ordinary jump only')
        end
        return true
    end
    local g=fk.ground(p)
    if not g then feedback('ground probe unavailable');return false,true end
    a.offset=alreadyAir and (fk.gaps and fk.gaps[model] or (model=='fbf1dae41545b75d' and .96 or .88)) or p.z-g
    if a.offset<.35 or a.offset>1.45 then feedback('ground clearance not calibrated');return false,not U.settings.directLaunch end
    if not alreadyAir then fk.gaps=fk.gaps or {};fk.gaps[model]=a.offset;a.takeoffFloor=g end
    if tr.round then
        a.heading=optional(vise.native.call,'ENTITY::GET_ENTITY_HEADING','h->f32',ped)
        if not finite(a.heading) then feedback('HEADING UNAVAILABLE');return false end
    end
    if tr.support then
        if alreadyAir or horizontal(v)>.42 or physicsProbe then feedback('STAND STILL / CLEAR SPACE');return false end
        local direction=tr.clip=='fk_flick' and -1 or 1
        for _,n in ipairs({-.42,.5,.95}) do
            local floor,wet=fk.surface(at(p,rig.f,n*direction,0))
            if not floor or wet or math.abs(floor-g)>.10 then feedback('NEED FLAT GROUND');return false end
        end
        a.path={}
        for _,n in ipairs({0,.60*direction,-.35*direction}) do
            local r={ped=ped};local from=at(p,rig.f,n,0);from.z=g+.48
            if not startRay(r,from,at(from,rig.f,0,1.8),.38) then return false end
            a.path[#a.path+1]=r
        end
        if tr.clip=='fk_flick' or tr.round then
            local length=model=='fbf1dae41545b75d' and 2.58 or 2.36
            a.flick={sign=direction,length=length,last=p,check=.1,travel=0}
            -- The support clip already supplies floor-relative height.
            -- Only the horizontal path belongs to the controller.
            for i=1,10 do
                local center=at(p,rig.f,direction*(length+.30)*i/10,0)
                for _,lane in ipairs({-.28,0,.28}) do
                    local h,wet=fk.surface(at(center,rig.right,lane,0))
                    if not h or wet or math.abs(h-g)>.07 then feedback('FLICK / NEED FLAT RUNOUT');return false end
                end
            end
            for _,h in ipairs({.46,1.10,1.74,2.22}) do
                local r={ped=ped};local from=at(p,rig.f,0,0);from.z=g+h
                if not startRay(r,from,at(from,rig.f,direction*(length+.20),0),.38) then return false end
                a.path[#a.path+1]=r
            end
        end
        a.support=true;a.floor=g;a.stage='support-check';a.stageAge=0
        action=a;diagAction(a);return true
    end
    if tr.pivot and not physicsProbe then
        a.heading=optional(vise.native.call,'ENTITY::GET_ENTITY_HEADING','h->f32',ped)
        if not finite(a.heading) then feedback('HEADING UNAVAILABLE');return false end
    end
    a.useDirect=U.settings.directLaunch and not a.probe
    local pr0=fk.profiles[tr.clip]
    a.approach=pr0 and math.max(0,fk.dot(v,fk.axis(tr,rig))*pr0.sign) or 0
    a.compact=not alreadyAir and tr.runup~=nil and a.approach<tr.runup
    if tr.lip and not a.probe then a.useDirect=true end
    if tr.wall then return fk.wallBegin(a,p,v,g,alreadyAir) end
    if tr.vault then return fk.vaultBegin(a,p,v,g,alreadyAir) end
    if tr.ledge then
        if alreadyAir or horizontal(v)>1.8 or not fk.edgeOK(tr,p,rig.f,g) then feedback(tr.label..(tr.lip and ' / FACE THE EDGE' or ' / FACE AWAY AT A DROP'));diagEvent('CONTEXT_REJECT',nil,tr.clip..(tr.lip and ' requires forward drop' or ' requires a back-facing ledge'));return false end

    elseif (tr.clip=='fk_back' or tr.clip=='fk_flash' or tr.clip=='fk_backfull') and not alreadyAir and fk.dot(v,rig.f)>3.2 then
        feedback('BACKFLIP: SLOW DOWN OR TURN');return false
    elseif alreadyAir then
        if horizontal(v)<.65 then feedback('AIR TRICK NEEDS HORIZONTAL MOMENTUM');return false,true end
        if not fk.airCompatible(tr,rig,v) then feedback('AIR TRICK DIRECTION MISMATCH');return false end
    end
    a.floor=g;a.floorPos=p
    a.targetV=alreadyAir and v or fk.profileVector(tr,v,rig.f)
    if not a.targetV then feedback('launch profile unavailable');return false,true end
    local pr=fk.profiles[tr.clip]
    if not tr.lip and not alreadyAir and pr.sign==1 and not pr.side and fk.board(p,rig.f,g) then
        a.spring=true;a.targetV.z=math.min(6.18,a.targetV.z+.88)
        diagEvent('BOARD_ARM',a,'target vz='..num(a.targetV.z,2)..' object='..bool(fk.boardModel(p)))
    end
    if a.useDirect and not alreadyAir and not tr.ledge and not a.spring and not tr.waterOnly then
        local w=a.targetV
        local hint=at(p,w,w.z/4.905,1.2);local z,wet=fk.surface(hint)
        if a.compact or (z and not wet and math.abs(z-g)<=.32) then
            local desired=({fk_cork=4.04,fk_superman=4.29,fk_gainer=4.06,fk_back=3.82,fk_front=3.82,
                fk_sideleft=3.67,fk_sideright=3.67,fk_accuracy=3.25,fk_flyroll=3.7,fk_turn=3.25,
                fk_doubleback=4.59,fk_fullback=5.18,fk_back720=4.10,fk_front540=4.12,fk_tsuka=4.02})[tr.clip] or 3.94
            a.lowArc=math.max(desired,(tr.ms/1500*.90-.02)*4.905)
            a.targetV=fk.groundVector(a,v,rig.f)
        end
    end
    local plan,why=fk.plan(a,p,a.targetV,not alreadyAir)
    if not plan then feedback(why);diagEvent('PATH_REJECT',nil,why);return false,alreadyAir end
    -- Pool edge. Shorten the flight only after confirming deep water.
    -- Keep the old landing point, then check every probe on the new route.
    if plan.water and a.useDirect and not alreadyAir and not a.spring and not a.compact
        and (tr.clip=='fk_front' or tr.clip=='fk_back' or pr.side or tr.clip=='fk_cork' or tr.clip=='fk_superman') and plan.drop>=0 and plan.drop<=1.75 then
        local vz=tr.clip=='fk_superman' and 4.32 or 3.76
        local t=fk.flightTime(p,{z=vz},plan.dest,a.offset)
        if t and t<plan.time and horizontal(a.targetV)*plan.time/t<=(pr.side and 8.95 or pr.max) then
            a.lowArc=vz;a.wetScale=plan.time/t
            local wetV=fk.groundVector(a,v,rig.f)
            local candidate=wetV and fk.plan(a,p,wetV,true)
            if candidate and candidate.water and distance2(candidate.target,plan.target)<.10^2 then
                a.targetV=wetV;plan=candidate
                diagEvent('WATER_ARC',a,'time='..num(plan.time,3)..' vz='..num(vz,2))
            else
                a.lowArc=nil;a.wetScale=nil
            end
        end
    end
    -- A high rooftop descent keeps its *existing* momentum and cannot obtain
    -- a second vertical kick. Short descents wait for real ground contact.
    if alreadyAir and plan.time<(tr.ms/1000)*.90/1.55+.04 then feedback('NOT ENOUGH AIR TIME');return false,true end
    action=a;diagAction(a)
    diagEvent('ZCD_RIG',a,d..' tracks=78')
    diagEvent('PROFILE',a,'target='..triple(a.targetV.x,a.targetV.y,a.targetV.z)..' time='..num(plan.time,3)..' drop='..num(plan.drop,2))
    if a.probe then diagEvent('PHYSICS_PROBE',a,'native takeoff + directional velocity; NO animation') end
    if not fk.startPath(a,plan) then finish('takeoff clearance unavailable');return false end
    a.stage=alreadyAir and 'air-clearance' or 'clearance';a.stageAge=0
    feedback(tr.label..' - CHECKING PATH');return true
end
-- Landing Roll: explicit buffered input, actual descent/contact, checked runway.
-- No health writes: attribution must be verified in the live game first.
function fk.armRoll(ped,source)
    if fk.rollArm and fk.rollArm.braked then return end
    if U.settings.frs and modeIndex==1 and not action and not air(ped) and not clipPreview and not physicsProbe and cooldown<=0 and not (fk.post and fk.post.pending) then
        local v=velocity(ped);local rig=fk.model(ped)
        if rig and v and horizontal(v)>=1.65 and horizontal(v)<=6.5 and math.abs(v.z)<.4 then
            fk.rollArm={ped=ped,model=rig,source=source,left=.4,peak=0,v=v,airborne=true,running=true}
            return
        end
    end
    if clipPreview or physicsProbe or modeIndex==4 or (not air(ped) and not action) then
        feedback('ROLL: PRESS DURING DESCENT');return
    end
    if not fk.model(ped) then feedback('ROLL RIG UNSUPPORTED');return end
    local v=velocity(ped)
    local backward=action and action.tr and action.tr.clip=='fk_doubleback' and action.guided~=nil
    if backward then
        local d='rv78_'..fk.model(ped)..'_backroll'
        if optional(vise.anim.has_dict_loaded,d)~=true then optional(vise.anim.request_dict,d) end
    end
    local down=action and action.guided and action.descending and action.flightVerified and not action.guided.disabled
    fk.rollArm={backward=backward,timed=down or (v and v.z<-.5),ped=ped,model=fk.model(ped),source=source,left=3.5,peak=0,airborne=false}
    feedback('LANDING ROLL BUFFERED');diagEvent('ROLL_ARM',action,'await actual descent/contact')
end
function fk.rollTrack(ped,dt)
    local r=fk.rollArm
    if not r then return end
    r.left=r.left-dt
    if r.left<=0 or r.ped~=ped or r.model~=fk.model(ped) or clipPreview or physicsProbe or modeIndex==4 then fk.rollArm=nil;return end
    local p,v=position(ped),velocity(ped)
    if not p or not v then fk.rollArm=nil;return end
    if action and action.guided and action.flightVerified and not action.guided.ended then
        -- A held primary pose can report a zero vertical velocity until release.
        r.airborne=true;return
    end
    if air(ped) then
        r.airborne=true
        if v.z<-.5 then r.peak=math.max(r.peak,-v.z);r.v=v;r.lastAir=p end
        if r.left>=3.05 then fk.rollBrake(r,p,v,dt) end
        return
    end
    if not r.airborne then if r.left<2.75 and not action then fk.rollArm=nil end;return end
    r.contact=(r.contact or 0)+dt
    if r.contact>.40 then fk.rollArm=nil;feedback('ROLL WINDOW MISSED');return end
    if action or (fk.post and fk.post.pending) then return end
    fk.rollArm=nil;fk.boardRun=nil
    if not r.v or (not r.running and r.peak<3.0) or r.peak>12.5 or horizontal(r.v)<(r.backward and 1.30 or 1.65) or math.abs(v.z)>.65 then feedback('ROLL: LANDING OUTSIDE LIMITS');return end
    local f=forward(ped);local speed=horizontal(r.v)
    if f and r.backward then f={x=-f.x,y=-f.y,z=0} end
    if not f or (r.v.x*f.x+r.v.y*f.y)/speed<.65 then feedback('ROLL: LAND FORWARD');return end
    local g=fk.ground(p)
    if not g or p.z-g<.35 or p.z-g>1.45 then feedback('ROLL: FLOOR NOT CONFIRMED');return end
    local distance=1.8
    for _,d in ipairs({.55,1.1,1.8}) do
        local q={x=p.x+f.x*d,y=p.y+f.y*d,z=p.z+.2}
        local z,wet=fk.surface(q)
        if not z or wet or math.abs(z-g)>.28 then feedback('ROLL: UNEVEN RUNOUT');return end
    end
    local rollName=r.backward and 'backroll' or 'roll'
    local dict='rv78_'..r.model..'_'..rollName
    if optional(vise.anim.dict_exists,dict)~=true or optional(vise.anim.has_dict_loaded,dict)~=true then
        optional(vise.anim.request_dict,dict);feedback('ROLL ANIMATION NOT READY');return
    end
    if not fk.verifyRig(ped,r.model) then feedback('ROLL RIG UNSUPPORTED');return end
    local a={kind='landing-roll',fk=true,direct=true,ped=ped,model=r.model,source=r.source,label=r.backward and 'Back Roll' or 'Landing Roll',
        clip='fk_'..rollName,tr={clip='fk_'..rollName,ms=867,points=80},dict=dict,animName=rollName,rig=fk.captureLandmarks(ped),
        age=0,frames=0,stage='roll-clear',stageAge=0,o=p,floor=g,offset=p.z-g,rollDir=f,rollSpeed=fk.clamp(speed*.90,1.5,4.2),fallSpeed=r.peak,writes=0}
    if not a.rig then return end
    local ray={ped=ped}
    if not startRay(ray,{x=p.x,y=p.y,z=g+.63},{x=p.x+f.x*distance,y=p.y+f.y*distance,z=g+.63},.36) then feedback('ROLL PATH UNKNOWN');return end
    a.path={ray};action=a;diagAction(a);diagEvent('ROLL_CONTEXT',a,'impact='..num(r.peak,2)..' incoming='..num(speed,2))
end
function fk.rollTick(a,dt)
    local p,v=position(a.ped),velocity(a.ped)
    if not p or not v or air(a.ped) or math.abs(v.z)>1.2 then finish('roll lost ground contact');return end
    local g=fk.ground(p)
    if not g or math.abs(g-a.floor)>.33 then finish('roll surface changed');return end
    a.stageAge=a.stageAge+dt
    if a.stage=='roll-clear' then
        local rs=fk.pollPath(a,dt)
        if rs=='pending' then return end
        if rs~='clear' or distance2(a.o,p)>.45^2 then finish('roll path obstructed or changed');return end
        a.o=p;a.travelOrigin=p;a.clipAge=0
        local ok,result=pcall(vise.anim.play,a.ped,a.dict,a.animName,{loop=false,upper_body=false,secondary=true,movable=true,blend_in=.08,blend_out=.13,
            ik_flags=15,hold_last_frame=false,duration_ms=1000,rate=1,start_phase=0,auto_request=false})
        if not ok or type(result)~='table' or result.status~='playing' then a.submitted=true;a.requestRejected=true;finish('roll clip rejected');return end
        a.submitted=true;a.started=true;a.stage='roll';a.stageAge=0
        -- Transfer only a bounded fraction of observed incoming speed. Never
        -- reposition the ped, add vertical lift or keep pushing after contact.
        if not impulse(a.ped,a.rollDir.x*a.rollSpeed,a.rollDir.y*a.rollSpeed,0) then finish('roll momentum rejected');return end
        a.physical=true;diagPlay(a,a.dict,a.animName,result,867,867,1);diagEvent('ROLL_IMPULSE',a,num(a.rollSpeed,2))
        H.pulse(a,'roll-contact',85,72)
        feedback(a.label);return
    end
    a.clipAge=a.clipAge+dt
    local travel=(p.x-a.o.x)*a.rollDir.x+(p.y-a.o.y)*a.rollDir.y
    local alive=optional(vise.anim.is_playing,a.ped,a.dict,a.animName)==true
    local u=alive and optional(vise.native.call,'ENTITY::GET_ENTITY_ANIM_CURRENT_TIME','h,u32,u32->f32',a.ped,vise.joaat(a.dict),vise.joaat(a.animName)) or nil
    local frame=frameInfo();local token=finite(frame) and frame or diag.tick
    if finite(u) and (not a.lastU or u>a.lastU+.0001) and a.rollFrame~=token then
        a.rollFrame=token;a.lastU=u
        local hip,head=fk.pos(a.ped,a.rig.id[1]),fk.pos(a.ped,a.rig.id[2])
        local body=hip and head and fk.unit(hip,head)
        if body and u>.22 and u<.76 and body.z<.15 then a.fold=true end
        if body and u>.83 and body.z>.65 and a.fold then a.rollRecovered=true end
    end
    -- Ground friction can swallow a single impulse. Resume only an
    -- observed fold on the checked flat runout, never after the roll.
    if a.clipAge>.335 and travel<.10 and not a.assist then
        if not alive or not finite(u) or u>.55 or travel<-.055 or horizontal(v)>.50 or not a.fold then
            finish('roll movement not observed');return
        end
        a.assist=true;a.rollBase=p;a.rollStart=u;a.rollExpected=p
        diagEvent('ROLL_ASSIST',a,'friction travel='..num(travel,3))
    end
    if a.assist and alive and finite(u) and u<.9 then
        local t=fk.clamp((u-a.rollStart)/(.84-a.rollStart),0,1)
        local q=at(a.rollBase,a.rollDir,1.05*t*t*(3-2*t),0)
        local h,wet=fk.surface(q)
        if not h or wet or math.abs(h-a.floor)>.09 or distance2(p,a.rollExpected)>.19^2 or distance2(p,q)>.38^2 then
            finish('roll runout changed');return
        end
        if not a.assistRay then
            local ray={ped=a.ped};local from={x=p.x,y=p.y,z=h+.6}
            if not startRay(ray,from,at(from,a.rollDir,1.20,0),.38) then finish('roll sweep unavailable');return end
            a.assistRay={path={ray}};return
        end
        local status=fk.pollPath(a.assistRay,dt)
        if status=='pending' then return end
        if status~='clear' then finish('roll path blocked');return end
        local ok,res=pcall(vise.native.call,'ENTITY::_SET_ENTITY_COORDS_NO_OFFSET_DEFERRED','h,v3,b,b,b,f32->',a.ped,q.x,q.y,q.z,true,false,false,0)
        if not ok or res==false then finish('roll motion rejected');return end
        a.rollExpected=q
    end
    if (not alive and a.clipAge>.12) or (finite(u) and u>=.985) then
        local good=a.fold and a.rollRecovered and (a.lastU or 0)>=.86 and travel>=math.min(.35,a.rollSpeed*.10)
        a.observed=good==true;a.landed=true;a.shapeSeen=a.fold==true;a.recovered=a.rollRecovered==true;diagEvent('ROLL_RESULT',a,'travel='..num(travel,2)..' pose='..bool(a.fold==true)..' impact='..num(a.fallSpeed,2))
        finish(good and 'landing roll confirmed' or 'landing roll not confirmed',good==true,good==true)
    elseif a.clipAge>1.15 then finish('roll timeout') end
end
function fk.shape(a,u)
    local frame=frameInfo()
    local token=finite(frame) and ('g'..num(frame)) or ('t'..diag.tick)
    if a.shapeFrame==token then return true end
    if a.shapeU and u<=a.shapeU+.0001 then return true end
    a.shapeFrame=token;a.shapeU=u
    local r=a.rig;local pts={}
    for i,id in ipairs(r.id) do pts[i]=fk.pos(a.ped,id);if not pts[i] then return false end end
    if a.useDirect and a.railPoint then fk.checkCatch(a,u,pts) end
    local body=fk.unit(pts[1],pts[2])
    if not body then return false end
    local id=a.tr.clip
    local axis=r
    if a.heading then
        local now=forward(a.ped)
        if not now then return false end
        axis={f=now,right={x=now.y,y=-now.x,z=0}}
        if u>=(a.tr.round and .72 or .879) and fk.dot(now,r.f)<-.99 then a.turned=true end
    end
    local fwd=fk.dot(body,(id=='fk_inside' or id=='fk_wallside' or id=='fk_palmside' or id=='fk_wallroll') and r.right or fk.axis(a.tr,axis))
    local backward=(a.tr.wall and not fk.wallExcept[id]) or (a.tr.twist and id~='fk_front540')
        or a.tr.turns or fk.backAxis[id]==true
    if a.tr.twist then
        -- Project the takeoff right axis onto the plane normal to the torso.
        -- Shoulder azimuth then measures twist independently of the backflip.
        local shoulder=fk.unit(pts[6],pts[3])
        local d=fk.dot(axis.right,body)
        local x,y,z=axis.right.x-d*body.x,axis.right.y-d*body.y,axis.right.z-d*body.z
        if not shoulder or x*x+y*y+z*z<.30 then a.unstable=true;return false end
        local sin=(body.y*z-body.z*y)*shoulder.x+(body.z*x-body.x*z)*shoulder.y+(body.x*y-body.y*x)*shoulder.z
        local cos=x*shoulder.x+y*shoulder.y+z*shoulder.z
        if sin*sin+cos*cos<.18 then a.unstable=true;return false end
        local az=math.deg(math.atan2(sin,cos))
        local delta=(az-(a.lastAz or az)+180)%360-180
        if math.abs(delta)>125 then a.unstable=true end
        a.lastAz=az;a.twist=(a.twist or 0)+delta
        if u>=.82 and not a.twistLogged then a.twistLogged=true;diagEvent('TWIST',a,'degrees='..num(a.twist,1)) end
    end
    local ang=math.deg(math.atan2(-fwd,body.z))
    local step=(ang-(a.prevAngle or 0)+180)%360-180
    a.prevAngle=ang;a.rotation=(a.rotation or 0)+(backward and 1 or -1)*step
    if math.abs(step)>100 then a.unstable=true end
    if u>.08 and u<(id=='fk_monkeygainer' and .46 or .39) and (backward and -fwd or fwd)>.25 then a.turnDirectionSeen=true end
    local arms,legs,metrics={}, {}, {}
    for j=1,4 do
        local i=3+(j-1)*3
        local x,y=fk.unit(pts[i],pts[i+1]),fk.unit(pts[i+1],pts[i+2])
        if not x or not y then return false end
        local m={axis=fk.dot(x,body),bend=fk.dot(x,y),side=math.abs(fk.dot(x,r.right))}
        if j<=2 then arms[#arms+1]=m else legs[#legs+1]=m end
        metrics[j]=num(m.axis,2)..','..num(m.bend,2)..','..num(m.side,2)
    end
    local both=function(t,pred)return pred(t[1]) and pred(t[2]) end
    local good=false
    if u>=.27 and u<=.73 then
        if a.tr.clip=='fk_superman' then good=math.abs(body.z)<.32 and fwd>.70 and both(arms,function(m)return m.axis>.78 and m.bend>.87 end) and both(legs,function(m)return m.axis<-.79 and m.bend>.88 end)
        elseif id=='fk_flash' or id=='fk_wallflash' then good=body.z<-.50 and legs[1].bend>.90 and legs[2].bend<-.20 and legs[1].axis>-.42
        elseif id=='fk_pike' or id=='fk_wallpike' then good=body.z<-.50 and both(legs,function(m)return m.axis>.2 and m.bend>.91 end)
        elseif id=='fk_accuracy' then
            good=body.z>.68 and both(legs,function(m)return m.bend<.02 end)
                and math.abs(pts[11].z-pts[14].z)<.14
        elseif a.tr.nonflip then
            if id=='fk_handstand' then good=body.z<-.90 and both(arms,function(m)return m.axis>.84 and m.bend>.9 end)
            elseif id=='fk_roundat' then good=body.z<-.64 and both(arms,function(m)return m.axis>.76 and m.bend>.85 end)
            elseif id=='fk_flyroll' then good=fwd>.70 and both(arms,function(m)return m.axis>.6 end)
            elseif id=='fk_turn' then good=body.z>.75 and both(legs,function(m)return m.bend<.69 end)
            elseif id=='fk_reverse' then good=math.abs(fk.dot(body,r.right))>.38
            elseif id=='fk_speed' then good=math.abs(fk.dot(body,r.right))>.48
            elseif id=='fk_dash' then good=both(legs,function(m)return m.axis>.05 and m.bend>.87 end)
            else good=both(legs,function(m)return m.bend<.02 end) end
            if good then a.turnDirectionSeen=true end
        elseif id=='fk_palmdrop' then good=body.z<-.42 and both(arms,function(m)return m.axis>.50 end)
        elseif id=='fk_flick' then good=body.z<-.65 and both(arms,function(m)return m.axis>.80 and m.bend>.88 end)
        elseif id=='fk_palmblansh' then good=body.z<-.55 and both(arms,function(m)return m.side>.60 end) and both(legs,function(m)return m.axis<-.8 and m.bend>.9 end)
        elseif id=='fk_steep' or id=='fk_wallgainer' or id=='fk_wallroll' then good=body.z<-.52 and both(legs,function(m)return m.bend<.42 end)
        elseif id=='fk_rayden' then good=body.z<-.4 and legs[1].bend>.84 and legs[2].bend<-.12
        elseif a.tr.turns then good=body.z<-.45 and both(legs,function(m)return m.bend<-.22 end)
        elseif id=='fk_frog' then good=body.z<-.48 and both(legs,function(m)return m.bend<-.25 end)
        elseif id=='fk_cork' then good=body.z<-.45 and both(legs,function(m)return m.bend>.45 end)
        elseif a.tr.twist or id=='fk_layout' then good=body.z<-.50 and both(legs,function(m)return m.axis<-.64 and m.bend>.76 end)
        elseif a.tr.clip=='fk_blansh' then good=body.z<-.53 and both(arms,function(m)return m.side>.60 and m.bend>.82 end) and both(legs,function(m)return m.axis<-.80 and m.bend>.90 end)
        else
            local rightShin={x=pts[10].x+.24*(pts[11].x-pts[10].x),y=pts[10].y+.24*(pts[11].y-pts[10].y),z=pts[10].z+.24*(pts[11].z-pts[10].z)}
            local leftShin={x=pts[13].x+.24*(pts[14].x-pts[13].x),y=pts[13].y+.24*(pts[14].y-pts[13].y),z=pts[13].z+.24*(pts[14].z-pts[13].z)}
            good=body.z<-.50 and both(legs,function(m)return m.bend<-.40 end) and distance2(pts[5],rightShin)<.34^2 and distance2(pts[8],leftShin)<.34^2
        end
    end
    if id=='fk_superman' and body.z<-.47 and both(legs,function(m)return m.bend<-.22 end) then a.superTuck=true end
    if id=='fk_bomb' and u>.53 and both(legs,function(m)return m.bend<-.22 end) then a.tuckedAt=u end
    if good and id=='fk_accuracy' then a.turnDirectionSeen=true end
    if good then a.hold=(a.hold or 0)+1;if a.hold>=2 then a.shapeSeen=true end else a.hold=0 end
    if id=='fk_bomb' and not a.preview then
        a.recovered=a.shapeSeen and a.tuckedAt and u-a.tuckedAt<.073 and u>.58
    elseif u>.83 and body.z>.70 and a.shapeSeen then
        local twisted=(not a.heading or a.turned) and (not a.tr.twist or (a.twist and math.abs(a.twist-a.tr.twist)<=80))
        a.recovered=twisted and (id~='fk_superman' or a.superTuck) and (a.tr.nonflip or (a.rotation and math.abs(a.rotation-360*(a.tr.turns or 1))<85))

    end
    a.rootSeen=a.rootSeen or good
    if diagMode~='EVENTS' and diag.samples<diag.limit then
        emit('J',a.traceId,diag.tick,num(u,3),num(body.z,2),bool(a.shapeSeen),num(a.writes),num(a.peak,2),num(fwd,2),bool(a.turnDirectionSeen==true),num(a.rotation,1),bool(a.recovered==true))
        if diagMode=='POSE' then emit('L',a.traceId,diag.tick,table.unpack(metrics)) end
    end
    return true
end
function fk.submit(a,duration,preview,startPhase)
    local src=a.tr.ms/1000
    startPhase=startPhase or 0
    a.startPhase=startPhase;a.duration=duration;a.rate=src*(1-startPhase)/duration
    a.clipAge=0;a.observedAge=nil;a.lastU=nil;a.phaseStall=0
    if not finite(a.rate) or a.rate>1.551 or a.rate<.79 then finish('airtime outside clip range');return false end
    -- VISE movable=true maps to secondary, not root-motion physics.
    local primary=preview or a.guided~=nil
    a.primary=primary
    local opts={loop=false,upper_body=false,secondary=not primary,movable=not primary,
      blend_in=primary and (a.guided and a.guided.flat and .078 or .060) or .08,blend_out=.135,
      ik_flags=15,hold_last_frame=false,duration_ms=math.ceil(duration*1000+140),rate=a.rate,start_phase=startPhase,auto_request=false}
    diagEvent('PLAY_REQUEST',a,a.dict..'/'..a.animName..(primary and ' primary' or ' secondary')..' rate='..num(a.rate,2))
    local ok,result,why=pcall(vise.anim.play,a.ped,a.dict,a.animName,opts)
    diagEvent('PLAY_RESPONSE',a,ok and (type(result)=='table' and tostring(result.status) or tostring(result)..' '..short(why,25)) or 'exception '..short(result,55))
    if not ok or type(result)~='table' or result.status~='playing' then
        a.submitted=true;a.requestRejected=true;finish('native animation rejected');return false
    end
    a.submitted=true;a.started=true;a.stage=preview and 'preview' or 'air';a.stageAge=0;a.phase='PREPARE'
    if not preview then a.overlayOrigin=position(a.ped) end
    diagPlay(a,a.dict,a.animName,result,a.tr.ms,math.ceil(a.duration*1000),a.rate)
    feedback((preview and 'PREVIEW: ' or '')..a.label)
    return true
end
function fk.sampleGround(a,p,v,dt)
    a.groundAge=(a.groundAge or .2)+dt
    local near=a.floor and p.z-a.floor-a.offset<.35
    if a.groundAge>=.07 or not a.floor or not a.floorPos or distance2(p,a.floorPos)>.16^2 or near then
        a.floor=fk.ground(p);a.floorPos=p;a.groundAge=0
    end
    if not a.floor then return nil end
    local gap=p.z-a.floor-a.offset
    a.peak=math.max(a.peak or 0,p.z-a.o.z)
    return gap
end
function fk.landing(a,p,v,dt)
    local gap=fk.sampleGround(a,p,v,dt)
    if not gap then a.landN=0;a.planted=false;return false,nil end
    local airborne=air(a.ped)
    local frame=frameInfo();local token=finite(frame) and frame or diag.tick
    if a.contactFrame==token then return a.planted==true or (a.landN or 0)>=2,gap end
    a.contactFrame=token;a.planted=false
    -- Geometry plus real departure. Native air alone is not enough and a
    -- short spike like 0.30.4 cannot earn a landing.
    if gap>.20 and (airborne or (a.flightOrigin and p.z-a.flightOrigin.z>.14)) then
        a.seenAir=true
    end
    if a.seenAir and v.z<-.30 then a.descending=true;a.impactSpeed=math.max(a.impactSpeed or 0,-v.z) end
    local settled=math.abs(v.z)<=.55 and gap<=.15 and gap>=-.18 and not airborne
    if a.guided then
        -- A planted crouch can lower the origin for several hundred ms.
        -- Never widen the tolerance above the ground or over water.
        local compressed=a.guided.flat and a.guided.ended and gap<-.085 and gap>=-.18
            and a.released and a.descending and a.flightVerified and a.floor
            and math.abs(a.floor-a.plan.dest)<.065 and settled
            and optional(vise.native.call,'PED::IS_PED_ON_FOOT','h->b',a.ped)==true
        if not a.guided.ended or (math.abs(gap)>.085 and not compressed) then settled=false end
        if compressed and not a.compressionLogged then
            a.compressionLogged=true;diagEvent('CONTACT_FLEX',a,'gap='..num(gap,3))
        end
    end
    if a.guided and a.guided.ended and not airborne and math.abs(gap)<.075 and math.abs(v.z)<=.55 then
        local grounded=optional(vise.native.call,'PED::IS_PED_ON_FOOT','h->b',a.ped)
        if grounded==true and a.released and a.seenAir and a.descending and a.flightVerified then
            a.planted=settled==true
        end
    end
    if a.seenAir and a.descending and settled then
        a.landN=(a.landN or 0)+1
    else a.landN=0 end
    if (a.planted or (a.landN or 0)>=2) and not a.preview and not a.probe and a.flightVerified then
        local impact=math.min(13,math.max(0,a.impactSpeed or 0))
        H.pulse(a,'landing',math.floor(55+impact*6),math.floor(48+impact*9))
    end
    return a.planted==true or (a.landN or 0)>=2,gap
end
function fk.projectedTravel(a,p)
    local origin=a.travelOrigin or a.o
    local axis=fk.axis(a.tr,a.rig)
    return (p.x-origin.x)*axis.x+(p.y-origin.y)*axis.y
end
function fk.motionValid(a,p)
    if not a.seenAir or not a.flightVerified then return false end
    if a.fromGround then
        local pr=fk.profiles[a.tr.clip]
        return pr and fk.projectedTravel(a,p)*pr.sign>=(a.compact and .15 or pr.travel) and (a.peak or 0)>=.22
    end
    -- When already in air, do not turn the trajectory or add height; require
    -- measured displacement, not an arbitrary sign for the trick name.
    local o=a.travelOrigin or a.o
    return (p.x-o.x)^2+(p.y-o.y)^2>=.30^2
end
function fk.geometryValid(a)
    return (not a.tr.vault or a.preview or a.vaultSeen) and a.curveComplete and a.shapeSeen and a.turnDirectionSeen and a.recovered and not a.unstable and not a.releaseFailed
end
function fk.result(a,p,v)
    a.landed=true
    if a.guided then diagEvent('ARC_CONTACT',a,'tail_ms='..num(1000*(a.age-(a.guided.endAge or a.age)),0)..' queue='..#queue..' speed='..num(horizontal(v),2)) end
    local travel=fk.projectedTravel(a,p)
    local physical=fk.motionValid(a,p)
    diagEvent('LAND_VELOCITY',a,triple(v.x,v.y,v.z)..' peak='..num(a.peak,2)..' travel='..num(travel,2))
    if a.probe then
        diagEvent('PHYSICS_RESULT',a,'direction='..bool(physical==true)..' travel='..num(travel,2))
        finish(physical and 'PHYSICS CONTROL PASSED' or 'PHYSICS CONTROL FAILED',physical==true,false);return
    end
    local good=fk.geometryValid(a) and physical
    a.observed=good==true
    finish(good and 'native landing confirmed' or 'ZCD motion not confirmed',good,good)
end
function fk.openFlight(a,p,v,remaining)
    -- Keep a real native takeoff visible; enter the authored rotation at its
    -- push-off phase, then fit clip recovery to predicted contact.
    if a.probe then a.stage='probe-flight';a.stageAge=0;diagEvent('AIR_BUDGET',a,'control remaining='..num(remaining,3));return true end
    if a.wallExit then
        if remaining<.82 then finish('wall landing too close');return false end
        a.stage='air';a.stageAge=0
        local h=H.push[a.tr.clip] or {96,114};H.pulse(a,'push-off',h[1],h[2]);return true
    end
    local start=a.fromGround and .10 or .065
    local src=a.tr.ms/1000
    local usable=math.min(src*(1-start)/.90,remaining-.05)
    if not a.fromGround and a.tr.clip=='fk_superman' and remaining>=1.61 then
        -- Leave air time for a second buffered trick without changing velocity.
        usable=math.min(usable,math.max(.83,remaining-.85))
    end
    if a.tr.waterOnly then usable=fk.clamp(remaining*(1-start)/(.78-start),src*(1-start)/1.5,src*(1-start)/.81) end
    if usable<src*(1-start)/1.55 then finish('NOT ENOUGH VERIFIED AIR TIME');return false end
    diagEvent('AIR_BUDGET',a,'remaining='..num(remaining,3)..' clip='..num(usable,3))
    local ok=fk.submit(a,usable,false,start)
    if ok and a.fromGround then
        local push=H.push[a.tr.clip] or {65,78};H.pulse(a,'push-off',push[1],push[2])
    elseif ok then H.pulse(a,'air-trick',45,55) end
    return ok
end
function fk.airHandoff(a,p,v)
    if a.fromGround or not a.released or not fk.geometryValid(a) or not fk.motionValid(a,p) then return false end
    local c=queue[1]
    if not c or not c.tr or c.tr.kind~='fk' or c.preview or c.probe then return false end
    if not air(a.ped) or horizontal(v)>9 or not fk.airCompatible(c.tr,a.rig,v) then return false end
    local plan=fk.plan(a,p,v,false)
    if not plan or plan.time<c.tr.ms/1000*.94/1.55+.10 then return false end
    c.airOnly=true
    diagEvent('AIR_HANDOFF',a,'remaining='..num(plan.time,2)..'; no extra lift/score')
    finish('airborne follow-through',false,true);return true
end
-- Primary full-body takeoff. Move only when VISE has produced a new, measured
-- animation frame. Never ask TASK_JUMP to own the same character first.
function fk.directPoint(plan,t)
    local o,v=plan.origin,plan.v
    local q={x=o.x+v.x*t,y=o.y+v.y*t,z=o.z+v.z*t-4.905*t*t}
    local h=plan.catch
    if h then
        local k=h.k
        local u=.079+.787*t/(plan.time-.012)
        local d=u-k[1]
        local function smooth(x)
            x=fk.clamp(x,0,1)
            return x*x*(3-2*x)
        end
        local w=smooth((u-.079)/(k[1]-.148))*(1-smooth((d-.069)/(.866-k[1]-.069)))
        local dist=h.centre+d*k[3]
        q.x=q.x+(o.x+dist*h.f.x-q.x)*w
        q.y=q.y+(o.y+dist*h.f.y-q.y)*w
        local vz=v.z
        local t0=(u-.079)*(2*vz/9.81-.012)/.787
        q.z=q.z+(o.z+h.top-.95+vz*t0-4.905*t0*t0-q.z)*w
        q.catchWeight=w
    end
    return q
end
-- Time is measured in seconds of simulation, independently of clip phase.
-- A small final clearance lets the engine resolve contact. On real drops
-- return control earlier so the fall and timed roll can still be observed.
function fk.clockFor(a,p)
    local plan=a.plan
    local short=not plan.water and plan.drop<.55
    local tail=short and .012 or (plan.water and .009 or .062)
    local d={t=0,n=0,last=p,stalled=0,clock=0,delay=a.wallExit and 0 or .042,
        stopT=plan.time-tail,flat=short,clearTo=math.min(.10,plan.time),lastPos=p}
    return d
end
function fk.directStart(a,p,v)
    local plan,why=fk.plan(a,p,v,true)
    if not plan or plan.water~=a.plan.water or distance2(plan.target,a.plan.target)>.52^2
        or horizontal(v)>9 or math.abs(a.plan.dest-plan.dest)>.16 then
        finish(why or 'DIRECT / LANDING CHANGED');return false
    end
    a.plan=plan;a.targetV=v;a.flightOrigin=p;a.travelOrigin=p
    local d=fk.clockFor(a,p);a.guided=d
    local src=a.tr.ms/1000
    -- Start from a loaded foot. The clip takes the load before release.
    -- The measured arc is always advanced by simulation time, never by pose.
    local phaseAtContact=a.tr.waterOnly and .776 or (a.tr.pivot and .894 or (plan.water and .862 or .866))
    if a.tr.lip then d.delay=d.stopT*.268/(phaseAtContact-.268) end
    if d.flat and not a.wallExit then
        local entry=a.tr.vault and .079 or ((a.approach or 0)>2.8 and .085 or .111)
        d.delay=fk.clamp(d.stopT*entry/(phaseAtContact-entry),.067,.130)
    end
    local link=a.linked and d.flat and not a.tr.vault and .061 or 0
    if link>0 then d.delay=math.max(.024,d.delay-link*src) end
    local duration=fk.clamp((d.stopT+d.delay)/(phaseAtContact-link),src/1.50,src/(plan.water and .79 or .81))*(1-link)
    diagEvent('DIRECT_START',a,'primary t='..num(plan.time,3)..' v='..triple(v.x,v.y,v.z))
    diagEvent('ARC_PLAN',a,'stop='..num(d.stopT,3)..' duration='..num(duration,3)..' approach='..num(a.approach,2)..' compact='..bool(a.compact==true))
    return fk.submit(a,duration,false,link)
end
function fk.directLost(a,why)
    a.guided.disabled=true;a.flightVerified=false
    diagEvent('DIRECT_NO_TRAVEL',a,why)
    finish('DIRECT / '..why);return false
end
function fk.directTransfer(a,p,v,landed)
    local d=a.guided
    if not d or not d.pending then return end
    if not a.released and optional(vise.anim.is_playing,a.ped,a.dict,a.animName)~=false then return end
    d.pending=false
    if landed or a.stageAge>.14 or not a.descending or not a.flightVerified or v.z>.65
        or (fk.rollArm and fk.rollArm.braked) or (fk.impact and fk.impact.braked) then return end
    local g=fk.ground(p)
    if not g then return end
    local height=p.z-math.max(a.plan.dest,g)-a.offset
    if height<.018 or distance2(p,d.last)>.84^2 then return end
    local v0=a.plan.v
    local z=math.min(0,v0.z-9.81*d.t)
    -- No horizontal kick for a planted finish. Keep actual run-in on
    -- forward moves. Never write velocity after the contact sample.
    local carry=1
    if d.flat and not a.wallExit then
        carry=math.min(1,(a.approach or 0)/math.max(.1,horizontal(v0)))
        if a.tr.intoRoll or fk.rollArm then carry=1 end
        if a.tr.pivot then carry=math.min(carry,.32) end
    end
    if z< -13.2 or horizontal(v0)>9 then return end
    local ok,out=pcall(vise.native.call,'ENTITY::SET_ENTITY_VELOCITY','h,v3->',a.ped,v0.x*carry,v0.y*carry,z)
    ok=ok and out~=false
    d.handoffZ=ok and z or nil
    diagEvent('DIRECT_HANDOFF',a,'ok='..bool(ok)..' vz='..num(z,2)..' gap='..num(height,3)..' speed='..num(horizontal(v0)*carry,2))
end
function fk.directEnd(a,p,landed)
    local d=a.guided
    if not d or d.ended then return end
    d.ended=true;d.endAge=a.age
    diagEvent('DIRECT_END',a,'steps='..d.n..' travel='..num(fk.projectedTravel(a,p),3)..' peak='..num(a.peak,3)..' gap='..num(p.z-a.plan.target.z,3))
    if d.disabled or not a.flightVerified then finish('DIRECT / TRAVEL UNCONFIRMED');return end
    a.stage='landing';a.stageAge=0
    fk.release(a)
    if not landed and a.descending and p.z>a.plan.target.z+.018 then
        d.pending=true
        local v=velocity(a.ped)
        if v then fk.directTransfer(a,p,v,landed) end
    end
end
function fk.directStep(a,p,v,u,dt,landed)
    local d,plan=a.guided,a.plan
    if d.ended or d.disabled then return true end
    local fr=frameInfo()
    local token=finite(fr) and fr or diag.tick
    if d.frame==token then return true end
    d.frame=token
    d.clock=d.clock+dt
    if d.n>0 then
        if distance2(p,d.last)>1.05^2 then finish('DIRECT / POSITION CHANGED');return false end
        local moved=math.sqrt(distance2(p,d.last))
        if moved<.002 and d.requested and distance2(p,d.requested)>.018^2 then
            d.stalled=d.stalled+dt
        else d.stalled=0 end
        if d.stalled>.066 then return fk.directLost(a,'NO DISPLACEMENT') end
        local elapsed=d.interval or dt
        local down=(d.last.z-p.z)/elapsed
        if a.seenAir and down>.15 then
            a.descending=true
            if not d.apex then d.apex=true;diagEvent('ARC_DESCENT',a,'t='..num(d.t,3)..' u='..num(u,3)) end
        end
        local travel=fk.projectedTravel(a,p)*fk.profiles[a.tr.clip].sign
        if not a.flightVerified and a.seenAir and travel>.04 and p.z-a.o.z>.15 then
            a.flightVerified=true;a.physical=true
            local h=H.push[a.tr.clip] or {65,78};H.pulse(a,'push-off',h[1],h[2])
            diagEvent('DIRECT_MOVING',a,'travel='..num(travel,3)..' rise='..num(p.z-a.o.z,3))
        end
        if d.requested and distance2(p,d.requested)>.58^2 then finish('DIRECT / PATH DIVERGED');return false end
        if a.descending and a.flightVerified then
            if a.tr.intoRoll and not a.autoRoll and not fk.rollArm then
                a.autoRoll=true;fk.armRoll(a.ped,a.source)
                if fk.rollArm then fk.rollArm.timed=false;fk.rollArm.parent=a end
            end
            local r=fk.rollArm
            if r and r.ped==a.ped and down>.5 and (elapsed>=.008 or not r.v) then
                -- The game can report zero during a primary task. Use observed
                -- motion only for roll eligibility. Braking still needs real vz.
                r.airborne=true;r.peak=math.max(r.peak,down)
                r.v={x=(p.x-d.last.x)/elapsed,y=(p.y-d.last.y)/elapsed,z=-down}
            end
        end
        local near=a.descending and a.floor and p.z-a.floor-a.offset<.03
        if d.final or landed or near then
            if d.final and d.requested and distance2(p,d.requested)>.27^2 then finish('DIRECT / FINAL STEP LOST');return false end
            d.last=p
            a.curveComplete=(u>=(a.tr.waterOnly and .58 or .83) and a.recovered and a.shapeSeen and a.turnDirectionSeen and not a.unstable and (not a.missing or a.missing==0 or a.tailUntil~=nil)) or false
            if not a.curveComplete then diagEvent('ARC_POSE_LATE',a,'phase='..num(u,3)) end
            fk.directEnd(a,p,landed);return false
        end
    elseif distance2(p,plan.origin)>.50^2 then finish('DIRECT / START MOVED');return false end
    d.last=p
    -- Advance on each distinct game frame, even if two phase reads match.
    -- A late scene query may use only the preceding, still-cleared corridor.
    local pathTime=d.clock-d.delay
    if plan.catch then
        -- A deferred position appears on the next frame. Compensate for
        -- that interval through the plant, easing back before landing.
        d.plantLead=d.plantLead or math.min(.05,dt)
        local endPlant=(plan.catch.k[1]+.065-.079)/.787*d.stopT
        local fade=fk.clamp((pathTime-endPlant)/(d.stopT-endPlant),0,1)
        pathTime=pathTime+d.plantLead*(1-fade*fade*(3-2*fade))
    end
    local t=math.min(d.stopT,math.max(0,pathTime))
    if d.path then
        local status=fk.pollPath(d,dt)
        if status=='clear' then d.clearTo=d.untilT;d.path=nil
        elseif status~='pending' then finish('DIRECT / CORRIDOR BLOCKED');return false end
    end
    if not d.path and t>=d.clearTo-.093 and d.clearTo<d.stopT then
        d.untilT=math.min(plan.time,math.max(t,d.t)+.155)
        local q=fk.directPoint(plan,d.untilT)
        d.path={}
        for i,height in ipairs({0,.78}) do
            local r={ped=a.ped}
            local ok,res=pcall(startRay,r,{x=p.x,y=p.y,z=p.z+height},{x=q.x,y=q.y,z=q.z+height},.30)
            if not ok or not res then finish('DIRECT / SWEEP UNAVAILABLE');return false end
            d.path[i]=r
        end
    end
    if t<=d.t+.00001 then return true end
    if t>d.clearTo+.005 then finish('DIRECT / CLEARANCE LATE');return false end
    t=math.min(t,d.clearTo)
    if d.n==0 and not a.wallExit then
        if air(a.ped) or math.abs(v.z)>.90 then finish('DIRECT / GROUND LOST');return false end
        -- Preserve the step already taken during the initial blend.
        d.lx=p.x-plan.origin.x;d.ly=p.y-plan.origin.y
    end
    local q=fk.directPoint(plan,t)
    local fade=(1-t/plan.time)*(1-(q.catchWeight or 0))
    q.x=q.x+(d.lx or 0)*fade;q.y=q.y+(d.ly or 0)*fade
    local dist=math.sqrt(distance2(p,q))
    if not finite(dist) or dist>.86 then finish('DIRECT / STEP TOO LARGE');return false end
    if dist>.49 then
        local fraction=.49/dist
        q={x=p.x+(q.x-p.x)*fraction,y=p.y+(q.y-p.y)*fraction,z=p.z+(q.z-p.z)*fraction}
        t=d.t+(t-d.t)*fraction
    end
    if q.z<plan.target.z and t>plan.time*.65 and a.descending then finish('DIRECT / TARGET CHANGED');return false end
    local ok,result=pcall(vise.native.call,'ENTITY::_SET_ENTITY_COORDS_NO_OFFSET_DEFERRED','h,v3,b,b,b,f32->',
        a.ped,q.x,q.y,q.z,true,false,false,0.0)
    if not ok or result==false then return fk.directLost(a,'DEFERRED STEP REJECTED') end
    -- A shortened last step covers only part of a tick. Preserve the
    -- preceding velocity sample when the interval is too small to resolve.
    d.interval=math.max(t-d.t,.001)
    d.requested=q;d.t=t;d.n=d.n+1
    d.final=t>=d.stopT-.00001
    -- Do not feed a zero-speed request to the engine on the last step.
    if not d.final and not a.tailUntil and not impulse(a.ped,0,0,0) then finish('DIRECT / DRIFT CONTROL LOST');return false end
    if diagMode=='POSE' and diag.samples<diag.limit then
        emit('D',a.traceId,diag.tick,num(u,3),num(t,3),triple(p.x,p.y,p.z),triple(q.x,q.y,q.z),num(dist,3))
    end
    return true
end

-- Normalized displacement follows the backwards wrist swing during
-- contact (source frames 22..40), with slower entry and exit.
function fk.flickDistance(u)
    local t=fk.clamp((u-.222)/.479,0,1)
    local w=fk.clamp((u-.069)/.746,0,1)
    return .86*t*t*(3-2*t)+.14*w*w*(3-2*w)
end
function fk.flickStep(a,p,u,dt)
    local f=a.flick
    local amount=f.length*fk.flickDistance(u)
    if amount<=f.travel+.0001 then return true end
    local q=at(a.o,a.rig.f,f.sign*amount,0)
    local h,wet=fk.surface(q)
    if not h or wet or math.abs(h-a.floor)>.07 or distance2(p,q)>.49^2 then
        finish('FLICK / RUNOUT CHANGED');return false
    end
    -- Periodic sweeps catch new obstructions along the prechecked corridor.
    f.check=f.check+dt
    if f.path then
        local status=fk.pollPath(f,dt)
        if status=='clear' then f.path=nil
        elseif status~='pending' or f.check>.085 then finish('FLICK / REAR PATH LOST');return false end
    end
    if not f.path and f.check>=.085 then
        f.path={};f.check=0
        for _,height in ipairs({.48,1.14,1.8}) do
            local start=at(p,a.rig.f,0,0);start.z=a.floor+height
            local r={ped=a.ped}
            if not startRay(r,start,at(start,a.rig.f,f.sign*math.min(f.length-f.travel+.2,1.20),0),.38) then
                finish('FLICK / REAR SWEEP FAILED');return false
            end
            f.path[#f.path+1]=r
        end
    end
    local ok,result=pcall(vise.native.call,'ENTITY::_SET_ENTITY_COORDS_NO_OFFSET_DEFERRED',
        'h,v3,b,b,b,f32->',a.ped,q.x,q.y,q.z,true,false,false,0.0)
    if not ok or result==false then finish('FLICK / STEP REJECTED');return false end
    f.travel=amount;f.last=q
    if diagMode=='POSE' and diag.samples<diag.limit then
        emit('D',a.traceId,diag.tick,num(u,3),num(a.clipAge,3),triple(p.x,p.y,p.z),triple(q.x,q.y,q.z),num(math.sqrt(distance2(p,q)),3))
    end
    return true
end
function fk.supportEnd(a,p)
    local good=fk.geometryValid(a)==true
    if a.flick then
        local travel=a.flick.sign*fk.projectedTravel(a,p)
        local g,wet=fk.surface(p)
        good=good and travel>=a.flick.length-.10 and g~=nil and not wet and math.abs(g-a.floor)<.075
        diagEvent(a.tr.round and 'ROUNDAT_TRAVEL' or 'FLICK_TRAVEL',a,'actual='..num(travel,3)..' expected='..num(a.flick.length,3)..' ok='..bool(good))
    end
    if good and a.flick and queue[1] and queue[1].tr then queue[1].linked=true end
    a.landed=good
    finish(good and 'ground support confirmed' or 'ground support unconfirmed',good,good)
end
function fk.tick(a,dt)
    local p,v=position(a.ped),velocity(a.ped)
    if not p or not v then finish('motion observation unavailable');return end
    if a.model~=fk.model(a.ped) then finish('character model changed');return end
    if horizontal(v)>12 or math.abs(v.z)>16 or dt>.12 then finish('motion outside limits');return end
    if not a.rig then
        if air(a.ped) then a.seenAir=true
        elseif a.seenAir then finish('native landing confirmed',true,true)
        elseif a.age>.70 then finish('native takeoff not observed') end
        return
    end
    a.stageAge=(a.stageAge or 0)+dt
    if a.wallState then fk.wallTick(a,p,v,dt);return end
    if a.support then
        local anchor=a.flick and a.flick.last or a.o
        if air(a.ped) or horizontal(v)>.76 or math.abs(v.z)>.55 or distance2(p,anchor)>(a.flick and .115 or .38)^2 then finish('support interrupted');return end
        if a.stage=='support-check' then
            local state=fk.pollPath(a,dt)
            if state=='pending' then return end
            if state~='clear' then finish('support area obstructed');return end
            local entry=a.linked and a.flick and .074 or 0
            if fk.submit(a,a.tr.ms/1000*(1-entry),true,entry) then a.stage='support';feedback(a.label) end
            return
        end
    end
    if a.rail then fk.vaultTick(a,p,v,dt);return end
    if a.railPoint and not a.useDirect and a.seenAir and math.abs(fk.dot(p,a.rig.f)-fk.dot(a.railPoint,a.rig.f))<=.5 and p.z>a.top+.20 then a.vaultSeen=true end
    if a.stage=='clearance' or a.stage=='air-clearance' or a.stage=='lift-clearance' then
        local stage=a.stage
        local status=fk.pollPath(a,dt)
        if status=='blocked' then finish('takeoff path obstructed');return end
        if status=='invalid' then finish('takeoff clearance unavailable');return end
        if horizontal(v)>9 then finish('launch speed outside limits');return end
        if status=='pending' then return end
        local f=forward(a.ped)
        if not f or fk.dot(f,a.rig.f)<.86 then finish('heading changed before launch');return end
        if stage=='clearance' then
            if air(a.ped) then
                -- A runner crossed the real roof edge during asynchronous clearance.
                -- Do not create a second jump: preserve measured existing flight.
                if not fk.airCompatible(a.tr,a.rig,v) then finish('takeoff moved before check');return end
                a.fromGround=false;a.targetV=v
                local plan=fk.plan(a,p,v,false)
                if not plan or not fk.startPath(a,plan) then finish('edge step-off corridor unavailable');return end
                a.stage='air-clearance';a.stageAge=0;diagEvent('EDGE_HANDOFF',a,'real step-off, no extra lift');return
            end
            if math.abs(v.z)>.65 then finish('takeoff moved before check');return end
            local fresh=fk.groundVector(a,v,f)
            if a.spring and fresh then
                if not fk.board(p,f,fk.ground(p)) then finish('BOARD LOST');return end
                fresh.z=a.targetV.z
            end
            if a.railPoint and (fk.dot(a.railPoint,f)-fk.dot(p,f)<.74 or fk.dot(a.plan.target,f)-fk.dot(a.railPoint,f)<.94) then finish('VAULT / RUNOUT CHANGED');return end
            if fresh and a.age<.24 and horizontal(v)>1.0 and fk.dot(f,a.rig.f)>.97 and horizontal(a.targetV)>horizontal(fresh) then fresh=a.targetV end
            if not fresh then finish('launch speed outside limits');return end
            if distance2(a.plan.origin,p)>.38^2 or distance2(fresh,a.plan.v)>.65^2 or fk.dot(f,a.rig.f)<.99 then
                if a.replanned then finish('takeoff path changed');return end
                a.replanned=true;a.rig.f=f;a.rig.right={x=f.y,y=-f.x,z=0}
                a.targetV=fresh
                local plan=fk.plan(a,p,fresh,true)
                if not plan or not fk.startPath(a,plan) then finish('takeoff recheck failed');return end
                return
            end
            a.o=p;a.floor=fk.ground(p);a.floorPos=p
            if not a.floor then finish('takeoff floor unavailable');return end
            a.takeoffFloor=a.floor
            if a.tr.ledge and (horizontal(v)>1.8 or not fk.edgeOK(a.tr,p,f,a.floor)) then finish('LEDGE LOST');return end
            a.offset=p.z-a.floor
            if a.offset<.35 or a.offset>1.45 then finish('takeoff floor outside range');return end
            if a.useDirect then return fk.directStart(a,p,fresh) end
            local ok,jumped=pcall(vise.native.call,'TASK::TASK_JUMP','h,b->',a.ped,false)
            if not ok or jumped==false then finish('native jump unavailable');return end
            a.stage='native-takeoff';a.stageAge=0;a.targetV=fresh
            diagEvent('JUMP_SUBMIT',a,'native takeoff first; no primary clip')
            feedback(a.label..' - PUSH OFF');return
        elseif stage=='air-clearance' then
            if not fk.airCompatible(a.tr,a.rig,v) then finish('air trick lost required momentum');return end
            if not air(a.ped) or distance2(a.plan.origin,p)>.85^2 or distance2(a.plan.v,v)>3^2 then finish('air corridor changed');return end
            a.seenAir=true;a.flightVerified=true;a.flightOrigin=p;a.travelOrigin=p
            a.descending=v.z<-.30
            local remaining=fk.flightTime(p,v,a.plan.dest,a.offset)
            if not remaining then finish('NOT ENOUGH VERIFIED AIR TIME');return end
            return fk.openFlight(a,p,v,remaining)
        else
            local gap=fk.sampleGround(a,p,v,dt)
            if not gap or gap<.065 or v.z<.25 or (not air(a.ped) and gap<.19) then finish('native takeoff lost before impulse');return end
            if distance2(a.plan.origin,p)>.65^2 then finish('airborne launch corridor changed');return end
            -- This is the only custom velocity write. No additional kick if
            -- the game consumes it; failure remains ordinary native flight.
            if not impulse(a.ped,a.targetV.x,a.targetV.y,a.targetV.z,9) then finish('directional impulse rejected');return end
            a.physical=true;a.stage='impulse-check';a.stageAge=0;a.flightOrigin=p;a.travelOrigin=p
            diagEvent('CLIP_LAUNCH',a,'airborne target='..triple(a.targetV.x,a.targetV.y,a.targetV.z))
            return
        end
    end
    if a.stage=='native-takeoff' then
        local gap=fk.sampleGround(a,p,v,dt)
        if horizontal(v)>9 then finish('launch speed outside limits');return end
        local frame=frameInfo();local token=finite(frame) and frame or diag.tick
        if gap and gap>.08 and v.z>.55 and (air(a.ped) or (gap>.19 and p.z-a.o.z>.17)) then
            if a.takeoffFrame~=token then a.takeoffFrame=token;a.takeoffN=(a.takeoffN or 0)+1 end
            if (a.takeoffN or 0)>=2 then
                a.seenAir=true
                diagEvent('NATIVE_TAKEOFF',a,'gap='..num(gap,3)..' v='..triple(v.x,v.y,v.z))
                local plan,why=fk.plan(a,p,a.targetV,true)
                if not plan or not fk.startPath(a,plan) then finish(why or 'airborne recheck failed');return end
                a.stage='lift-clearance';a.stageAge=0;return
            end
        else a.takeoffN=0 end
        if a.stageAge>.75 then finish('native takeoff not observed') end
        return
    end
    if a.stage=='impulse-check' then
        local gap=fk.sampleGround(a,p,v,dt)
        local pr=fk.profiles[a.tr.clip]
        local along=fk.dot(v,fk.axis(a.tr,a.rig))*pr.sign
        local travel=fk.projectedTravel(a,p)*pr.sign
        if gap and gap>.16 and v.z>.9 and along>=pr.min*.45 and travel>=.025 then
            a.flightVerified=true
            diagEvent('IMPULSE_OBSERVED',a,'v='..triple(v.x,v.y,v.z)..' gap='..num(gap,3))
            local remaining=fk.flightTime(p,v,a.plan.dest,a.offset)
            if not remaining then finish('NOT ENOUGH VERIFIED AIR TIME');return end
            return fk.openFlight(a,p,v,remaining)
        end
        if a.stageAge>.16 or (gap and gap<.06) then
            diagEvent('IMPULSE_SUPPRESSED',a,'v='..triple(v.x,v.y,v.z)..' travel='..num(travel,3))
            finish('directional flight not observed')
        end
        return
    end
    if not a.guided and not a.preview and not a.probe and a.started and a.stage=='air' and a.clipAge and a.clipAge<.26 then
        -- Detect the exact 0.30.4 failure *after* secondary is installed too,
        -- not just whether play() reported success.
        if a.fromGround and a.clipAge>.08 and a.clipAge<.25 and a.flightOrigin then
            local pr=fk.profiles[a.tr.clip]
            local along=fk.dot(v,fk.axis(a.tr,a.rig))*pr.sign
            local axis=fk.axis(a.tr,a.rig)
            local d=a.overlayOrigin and (p.x-a.overlayOrigin.x)*axis.x+(p.y-a.overlayOrigin.y)*axis.y or 0
            if along<.20 and d*pr.sign<.07 then
                finish('secondary task suppressed flight');return
            end
        end
    end
    local landed=false
    if not a.preview and not a.support then landed=fk.landing(a,p,v,dt) end
    if a.stage=='probe-flight' then
        if landed then fk.result(a,p,v)
        elseif a.stageAge>3.2 then finish('physics control landing timeout') end
        return
    end
    if a.stage=='landing' then
        if a.guided and a.guided.handoffZ then
            diagEvent('HANDOFF_OBS',a,'requested='..num(a.guided.handoffZ,2)..' measured='..num(v.z,2)..' landed='..bool(landed))
            a.guided.handoffZ=nil
        end
        if a.guided then fk.directTransfer(a,p,v,landed) end
        if landed and a.released then fk.result(a,p,v)
        elseif fk.airHandoff(a,p,v) then return
        elseif a.stageAge>2.4 then finish('landing/release timeout') end
        return
    end
    -- A verified natural end can arrive one or two frames before the
    -- checked trajectory ends. Do not restart falling from zero on that tick.
    if a.tailUntil then
        if a.age>a.tailUntil then fk.directEnd(a,p,landed);return end
        fk.directStep(a,p,v,a.lastU,dt,landed)
        return
    end
    a.clipAge=(a.clipAge or 0)+dt
    if a.preview and (air(a.ped) or horizontal(v)>.75 or math.abs(v.z)>.5) then finish('preview interrupted by movement');return end
    local playing=optional(vise.anim.is_playing,a.ped,a.dict,a.animName)
    if playing~=true then
        if not a.missing or a.missing==0 then
            a.lossPhase=a.lastU;a.gapPhase=nil
            -- At first disappearance only; waiting must not turn a premature
            -- interruption into a successful natural end.
            local expected=a.observedAge and a.observedU+(a.clipAge-a.observedAge)*a.rate/(a.tr.ms/1000) or 0
            a.lossExpected=expected
            a.lossProjected=(a.lastU or 0)+dt*a.rate/(a.tr.ms/1000)
        end
        a.missing=(a.missing or 0)+dt
        local close=a.guided and a.flightVerified and a.descending and a.guided.stopT-a.guided.t<=.115
        local natural=playing==false and a.observed and a.lossPhase and a.lossPhase>=(close and .835 or .875)
            and a.lossExpected>=(close and .866 or .90) and a.lossProjected>=(close and .866 or .90) and a.recovered and a.shapeSeen and a.turnDirectionSeen and not a.unstable
        if natural then
            a.curveComplete=true
            diagEvent('NATURAL_END',a,'last='..num(a.lossPhase,3)..' expected='..num(a.lossExpected,3))
            if a.support then fk.supportEnd(a,p)
            elseif a.preview then diagEvent('PREVIEW_RESULT',a,'natural end: valid geometry');finish('preview motion confirmed',true,false)
            elseif a.guided then
                local d=a.guided
                if not landed and not d.disabled and not d.final and a.flightVerified and a.descending
                    and d.stopT>d.t and d.stopT-d.t<=.145 then
                    a.tailUntil=a.age+.17
                    diagEvent('ARC_TAIL',a,'remaining='..num(d.stopT-d.t,3))
                    fk.directStep(a,p,v,a.lastU,dt,landed)
                else fk.directEnd(a,p,landed) end
            else a.stage='landing';a.stageAge=0;fk.release(a);if landed and a.released then fk.result(a,p,v) end end
        elseif a.guided and a.observed and a.missing<=.055 and a.flightVerified and not landed and not a.guided.final and a.guided.stopT-a.guided.t>.115 then
            local measured=optional(vise.native.call,'ENTITY::GET_ENTITY_ANIM_CURRENT_TIME','h,u32,u32->f32',a.ped,vise.joaat(a.dict),vise.joaat(a.animName))
            local prior=a.gapPhase or a.lastU
            if prior and a.lossPhase and finite(measured) and measured>prior+.0001 and measured<1 and measured-prior<.1 and math.abs(measured-a.lossPhase-a.missing*a.rate/(a.tr.ms/1000))<.025 then
                if not a.gapPhase then diagEvent("PHASE_BRIDGE",a,"short gap, native time advancing") end
                a.gapPhase=measured
                fk.directStep(a,p,v,measured,dt,false)
            end
        elseif close and a.observed and a.recovered and a.missing<=.055 and a.flightVerified and not landed then
            -- Continue swept motion while probing a lost task. A vanished
            -- pose never pauses the arc and never authorizes a trick score.
            fk.directStep(a,p,v,a.lastU or 0,dt,false)
        elseif (a.guided and a.observed and a.missing>.055) or a.missing>.18 or landed then
            if a.tr.twist and a.twistLogged and math.abs((a.twist or 0)-a.tr.twist)>80 then
                diagEvent('TWIST_REJECT',a,'degrees='..num(a.twist,1));finish('twist not confirmed')
            else finish('animation lost before recovery') end
        end
        return
    end
    a.missing=0
    local u=optional(vise.native.call,'ENTITY::GET_ENTITY_ANIM_CURRENT_TIME','h,u32,u32->f32',a.ped,vise.joaat(a.dict),vise.joaat(a.animName))
    if not finite(u) or u<0 or u>1 then finish('native phase unavailable');return end
    if (not a.lastU and (u>a.startPhase+.25 or u<a.startPhase-.05)) or (a.lastU and (u<a.lastU-.025 or u-a.lastU>.28)) then finish('native phase discontinuity');return end
    if not a.observed then
        a.observed=true;a.observedAge=a.clipAge;a.observedU=u
        diagEvent('PLAY_CONFIRMED',a,'native is_playing; phase='..num(u,3))
    end
    if a.lastU and u<=a.lastU+.0001 then
        a.phaseStall=a.phaseStall+dt
        if a.phaseStall>(a.guided and .12 or .24) then finish('animation phase stalled');return end
    else
        a.phaseStall=0;a.actualPhase=u;a.lastU=u
        if a.heading and not a.turned then
            local early=a.tr.clip=='fk_turn'
            local t=fk.clamp((u-(a.tr.round and .27 or early and .14 or .655))/(a.tr.round and .37 or early and .61 or .225),0,1)
            if t>0 then
                local goal=(a.heading+180*t*t*(3-2*t))%360
                local turnOK,turned=pcall(vise.native.call,'ENTITY::SET_ENTITY_HEADING','h,f32->',a.ped,goal)
                if not turnOK or turned==false then finish('heading change rejected');return end
            end
        end
        local before=a.shapeFrame
        if not fk.shape(a,u) or a.unstable then finish('invalid bone observation');return end
        if a.shapeFrame~=before then
            a.writes=a.writes+1
            if a.flick and not fk.flickStep(a,p,u,dt) then return end
        end
        if a.shapeSeen and a.flightVerified and not a.preview and not a.probe then H.pulse(a,'rotation',40,46) end
    end
    if a.flick and u>=.849 and a.recovered and not a.unstable and queue[1] and queue[1].tr and not pendingMode then
        local nextClip=fk.dictName(a.ped,queue[1].tr)
        if nextClip and optional(vise.anim.has_dict_loaded,nextClip)==true then
            a.curveComplete=true
            diagEvent('LINK_PLANT',a,'phase='..num(u,3)..' next='..queue[1].id)
            fk.supportEnd(a,p);return
        end
    end
    if a.guided and not fk.directStep(a,p,v,u,dt,landed) then return end
    if not a.preview and landed and not a.recovered then finish('landed before animation recovery');return end
    a.phase=u<.30 and 'PREPARE' or (u<.75 and 'TRICK' or 'RECOVER')
    if u>=.985 then
        a.curveComplete=true
        local good=fk.geometryValid(a)
        if a.support then fk.supportEnd(a,p)
        elseif a.preview then
            diagEvent('PREVIEW_RESULT',a,'shape='..bool(a.shapeSeen==true)..' recovered='..bool(a.recovered==true)..' valid='..bool(good==true))
            finish(good and 'preview motion confirmed' or 'preview geometry not confirmed',good==true,false)
        elseif a.guided then fk.directEnd(a,p,landed)
        else a.stage='landing';a.stageAge=0;fk.release(a) end
        return
    end
    if a.clipAge>a.duration+.32 then finish('animation phase timeout') end
    return nil
end

local function beginDirect(ped,cmd)
    if cmd.mode~=modeIndex or not cmd.tr then return false end
    if not flow and not takeArm(ped) then feedback('ARM OR ENABLE DIRECT CONTROL');return false end
    if modeIndex==4 then feedback('WATERSPLASH UNDER REWORK');return false end
    local p,v=position(ped),velocity(ped)
    if not p or not v then feedback('INVALID CHARACTER MOTION');return false end
    if vise.native.call('PED::IS_PED_IN_PARACHUTE_FREE_FALL','h->b',ped) then return false end
    -- Rooftop accepts a measured grounded run-up as well as existing flight.
    return fk.begin(ped,cmd.tr,p,v,cmd.source,cmd.linked)
end

-- Read the game's existing font atlas through the supported SDK. No font binary is shipped.
-- Cached data is produced on tick, rendered on HUD thread; fallback is an overlay typeface.
local function refreshFont()
    if fontAtlas or atlasAge<1 then return end
    atlasAge=0
    if not (vise.gameui and vise.gameui.game_atlas and vise.ui and vise.ui.draw_game_atlas) then return end
    local ok,a=pcall(vise.gameui.game_atlas)
    if not ok or type(a)~='table' or type(a.fonts)~='table' or not finite(a.width) or not finite(a.height) or a.width<=0 or a.height<=0 then return end
    local chosen=nil
    for _,f in ipairs(a.fonts) do
        if type(f.glyphs)=='table' and finite(f.size) and f.size>0 and finite(f.pad) then
            chosen=chosen or f
            if tostring(f.face):lower():find('art_deco',1,true) then chosen=f; break end
        end
    end
    if not chosen then return end
    local index={}
    for i=1,#chosen.glyphs-6,7 do index[chosen.glyphs[i]]=i end
    fontAtlas,fontFace,glyphIndex=a,chosen,index
    log('game font atlas ready: '..tostring(chosen.face))
end
-- The display is always derived from real action/score state. No simulated score.
local function updateHUD()
    local a=action
    local title=a and a.label or (U.awardAge>0 and lastTrick and labelOf[lastTrick] or nil)
    local state=statusTime>0 and statusText or ''
    if a and a.preview then state='CLIP PREVIEW'
    elseif a and a.probe then state='PHYSICS CONTROL'
    elseif a and a.kind=='landing-roll' then state='ROLLING'
    elseif a and a.fk then
        if a.guided and not a.flightVerified then state=a.guided.disabled and 'CLIP ONLY' or 'PUSH OFF'
        elseif a.stage=='air' then state='AIRBORNE'
        elseif a.stage=='landing' then state='LANDING'
        else state='TAKEOFF' end
    end
    hud={visible=enabled,diagnostic=physicsProbe and 'NO ANIMATION / PHYSICS TEST' or (clipPreview and 'CLIP PREVIEW / NO TRAVEL' or nil),mode=currentMode().name,title=title,state=state,score=totalScore,combo=comboCount,
        phase=a and math.max(0,math.min(1,a.actualPhase or a.lastU or 0)) or 0,
        award=not a and U.awardAge>0 and U.award or 0,comboTime=comboTime,modeIndex=modeIndex,active=a~=nil,
        next=queue[1] and queue[1].label or nil,menu=U.open,ext=menuGrace>0}
end
function U.rendererLive()
    return diag.tick-U.lastDraw<=42 and U.rendered
end
function U.nativeCancel()
    if noticeId and vise.gameui and type(vise.gameui.cancel)=='function' then pcall(vise.gameui.cancel,noticeId) end
    noticeId=nil
end
function U.nativeNotice(kind,title,body,picture,seconds)
    if not vise.gameui or type(vise.gameui.notice)~='function' then return false end
    U.nativeCancel()
    local ok,id=pcall(vise.gameui.notice,kind,title,body,picture,seconds or 2.4)
    if not ok or type(id)~='number' or id<=0 then
        ok,id=pcall(vise.gameui.notice,'tip','',title..' | '..body,nil,seconds or 2.4)
    end
    local good=ok and type(id)=='number' and id>0
    if good then noticeId=id end
    diagEvent('UI_NATIVE_NOTICE',nil,kind..' accepted='..tostring(good))
    return good
end
function U.nativeTick(dt)
    U.nativeAge=math.max(0,U.nativeAge-dt)
    local live=U.rendererLive()
    local backend=live and 'OVERLAY_FLOW' or 'NATIVE_NOTICE'
    if U.backend~=backend then
        U.backend=backend;U.nativeKey=nil
        diagEvent('UI_BACKEND',nil,backend);log('UI backend '..backend)
        if live then U.nativeCancel() end
    end
    if live or not U.settings.native or U.open or hud.ext then return end
    if not enabled and not U.forceNative then if U.nativeKey then U.nativeCancel() end;U.nativeKey=nil;return end
    local h=hud
    local title=U.settings.mode and h.mode or 'RUNVI'
    local body=''
    if U.forceNative then
        body=U.forceNative
    elseif h.title and U.settings.trick then
        title=h.title:upper()
        body=U.settings.mode and h.mode or ''
        if U.settings.combo and h.award>0 and not h.active then body=body..'  +'..h.award..'  x'..h.combo..' COMBO | TOTAL '..h.score end
        if h.active and h.state:find('PREVIEW',1,true) then body=body..' | PREVIEW' end
    elseif not U.settings.mode and not U.settings.logo then return
    else body='RUNVI | '..systemMap['@MENU']..' menu' end
    local key=title..'|'..body
    if key==U.nativeKey or U.nativeAge>0 then return end
    U.nativeKey=key;U.nativeAge=.75
    if U.forceNative then U.forceNative=nil;U.nativeNotice('tip','RUNVI',body,nil,4);return end
    if not h.title and U.settings.logo then
        if not U.logoTried and vise.gameui and type(vise.gameui.picture_load)=='function' then
            U.logoTried=true
            local ok,k=pcall(vise.gameui.picture_load,LOGO,'runvi_flow_logo')
            if ok and type(k)=='string' then U.logoKey=k end
            diagEvent('UI_NATIVE_LOGO',nil,'loaded='..tostring(U.logoKey~=nil))
        end
        if U.logoKey then U.nativeNotice('card','RUNVI',h.mode,U.logoKey,3);return end
    end
    U.nativeNotice(h.title and 'big' or 'tip',title,body,nil,h.active and 2 or 3)
end
function U.drawText(x,y,txt,size,r,g,b,weight,alpha)
    if not txt or txt=='' then return end
    local ui=vise.ui
    local a,f,map=fontAtlas,fontFace,glyphIndex
    alpha=alpha or 1
    -- The title's own static atlas when actually available; no extracted font packaged.
    if a and f and map and type(ui.draw_game_atlas)=='function' then
        local good=true
        for i=1,#txt do if not map[txt:byte(i)] then good=false;break end end
        if good then
            local sc=size/f.size;local pen=x
            for i=1,#txt do
                local code=txt:byte(i);local j=map[code];local g0=f.glyphs
                local gx,gy,gw,gh,xoff,adv=g0[j+1],g0[j+2],g0[j+3],g0[j+4],g0[j+5],g0[j+6]
                if code~=32 and gw>0 and gh>0 and not ui.draw_game_atlas(pen+xoff*sc,y-f.pad*sc,gw*sc,gh*sc,gx/a.width,gy/a.height,(gx+gw)/a.width,(gy+gh)/a.height,r,g,b,alpha) then good=false;break end
                pen=pen+adv*sc
            end
            if good then return end
        end
    end
    if weight==2 and ui.load_font and ui.draw_text then
        local sz=math.max(8,math.min(100,math.floor(size+.5)))
        local font=U.typeface(sz)
        if font then ui.draw_text(x,y,txt,r,g,b,alpha,font);return end
    end
    if ui.draw_text_px and ui.draw_text_px(x,y,txt,size,r,g,b,alpha,weight or 0,0) then return end
    ui.draw_text(x,y,txt,r,g,b,alpha)
end
function U.rect(x,y,w,h,r,g,b,a)
    if w>0 and h>0 then vise.ui.draw_rect(x,y,w,h,r,g,b,a,0) end
end
function U.logo(x,y,w,h)
    local ui=vise.ui
    if ui.draw_image and ui.draw_image(LOGO,x,y,w,h,1,1,1,1) then
        U.logoDrawn=true;return
    end
    U.drawText(x+4,y+h*.18,'RUNVI',h*.58,1,.35,.60,2)
end
function U.typeface(size)
    local ui=vise.ui
    if not ui.load_font then return nil end
    if U.fonts[size] then return U.fonts[size] end
    if U.fontCount>=8 or (U.fontRetry and diag.tick<U.fontRetry) then return nil end
    local ok,id=pcall(ui.load_font,'runvi/flow-bold-italic.ttf',size)
    if ok and type(id)=='number' and id>0 then
        U.fonts[size]=id;U.fontCount=U.fontCount+1;return id
    end
    U.fontRetry=diag.tick+100
    return nil
end
function U.scoreStrip(x,y,sc,h,sample)
    local q=U.settings;local ui=vise.ui
    local color=U.colors[h.modeIndex] or U.colors[2]
    local white={1,.99,.96};local gold={1,.74,.36};local ink={.056,.043,.101};local mute={.91,.88,.98}
    local function rect(a,b,w,d,c,opacity)
        U.rect(x+a*sc,y+b*sc,w*sc,d*sc,c[1],c[2],c[3],opacity or 1)
    end
    local function label(a,b,s,z,c,w,big,align)
        local weight=big and 2 or 1
        local size=z*sc
        local wide=ui.measure_text_px and ui.measure_text_px(s,size,weight) or 0
        if not finite(wide) or wide<=0 then wide=U.len(s)*size*.68 end
        if wide>w*sc then size=size*w*sc/wide;wide=w*sc end
        local px=x+a*sc;local py=y+(b+.5*z)*sc-.5*size
        if big and not sample and not align and not s:find('[^%z\1-\127]') then
            if fontFace and glyphIndex and fontAtlas then
                local width=0
                for i=1,#s do
                    local code=glyphIndex[s:byte(i)]
                    if not code then width=0;break end
                    width=width+fontFace.glyphs[code+6]
                end
                if width>0 then size=math.min(size,w*sc*fontFace.size/width) end
            end
            U.drawText(px+1.5*sc,py+2*sc,s,size,.02,.016,.04,2,.78)
            U.drawText(px,py,s,size,c[1],c[2],c[3],2);return
        end
        if ui.draw_text_px and ui.draw_text_px(px,py,s,size,c[1],c[2],c[3],1,weight,align or 0) then return end
        if ui.draw_text then ui.draw_text(align and px-wide or px,py,s,c[1],c[2],c[3],1) end
    end
    local hasTitle=q.trick and h.title
    local hasScore=q.combo and (h.combo>0 or h.award>0)
    local nextLine=h.diagnostic or (q.next and h.next and (U.t('NEXT   /   ','ДАЛІ   /   ')..h.next:upper()))
    local status=not h.active and not hasTitle and not h.diagnostic and statusTime>0 and h.state~='' and h.state or nil
    local head=q.mode or q.logo or q.combo and h.score>0
    local top=head and 51 or 8
    local ht=top+(hasTitle and 57 or status and 33 or 0)+(hasScore and 44 or 0)+(nextLine and 32 or 0)+6
    if not (head or hasTitle or status or hasScore or nextLine) then return end
    local opacity=q.background and .93 or .57
    if not (ui.draw_rect_gradient and ui.draw_rect_gradient(x,y,450*sc,ht*sc,ink[1],ink[2],ink[3],opacity,ink[1],ink[2],ink[3],q.background and .78 or .27,0)) then
        rect(0,0,450,ht,ink,opacity)
    end
    rect(0,0,4,ht,color,1)
    if head then
        if q.logo then U.logo(x+16*sc,y+3*sc,129*sc,43*sc) end
        if q.mode then label(q.logo and 153 or 18,16,h.mode,17,white,q.logo and 153 or 263) end
        if q.combo and h.score>0 then label(432,15,tostring(h.score)..U.t(' PTS',' ОЧ.'),17,gold,117,false,2) end
    end
    if hasTitle then
        local s=h.title:upper()
        local award=q.combo and h.award>0 and not h.active
        label(17,top-3,s,40,white,award and 310 or 407,true)
        if award then label(432,top+6,'+'..h.award,27,gold,93,true,2) end
        rect(18,top+45,412,2,white,.14)
        rect(18,top+45,412*(h.active and h.phase or 1),2,color,.98)
        top=top+57
    elseif status then label(18,top,status,18,white,414);top=top+33 end
    if hasScore then
        label(18,top+2,'x'..h.combo..U.t('  COMBO','  СЕРІЯ'),19,gold,145)
        local time=math.max(0,math.min(1,h.comboTime/6))
        for i=0,11 do
            rect(165+i*22,top+9,18,6,white,.16)
            rect(165+i*22,top+9,18*math.min(1,math.max(0,time*12-i)),6,time<.25 and color or gold,1)
        end
        top=top+39
    end
    if nextLine then label(18,top,nextLine,17,h.diagnostic and gold or mute,410) end
end
function U.hudDraw(vw,vh,h)
    local q=U.settings
    local sc=math.min(vh/1080,vw/1440,1.65)*q.scale/100
    local w=450*sc
    local x=vw-w-40*sc;local y=37*sc
    if q.position==2 then x=40*sc
    elseif q.position==3 then x=(vw-w)/2
    elseif q.position==4 then y=vh-239*sc end
    U.scoreStrip(x,y,sc,h,false)
end
U.tabs={'MODES','CONTROLS','DISPLAY','SYSTEM'}
U.displayRows={{'HUD POSITION','position'},{'HUD SCALE','scale'},{'LOGO','logo'},{'MODE LABEL','mode'},
    {'TRICK NAME','trick'},{'COMBO','combo'},{'NEXT TRICK','next'},{'DARKER PANEL','background'},{'NATIVE FALLBACK','native'},
    {'FRS KEYS','frs'},{'WATERSPLASH','splash'},{'SPRINGBOARDS','spring'},{'ROLL ASSIST','rollAssist'},{'DIRECT LAUNCH','directLaunch'},
    {'LANGUAGE / МОВА','uk'},{'MENU MOTION','motion'}}
function U.padName(key)
    if key=='' then return 'UNBOUND' end
    local names={CROSS='Cross',SQUARE='Square',TRIANGLE='Triangle',CIRCLE='Circle',DPAD_UP='D-pad Up',DPAD_DOWN='D-pad Down',DPAD_LEFT='D-pad Left',DPAD_RIGHT='D-pad Right'}
    local prefix=padModifier=='SHARE' and 'Create' or 'Touchpad'
    if U.assist and key~='L1' and key~='R1+L1' then prefix=prefix..'/L1' end
    local second=key:match('^R1%+(.+)$')
    return prefix..' + '..(second and ('R1 + '..(names[second] or second)) or (names[key] or key))
end
function U.menuRows()
    -- Rechecking reserved bindings for every draw costs a full scan of all profiles.
    local cached=U.rowCache
    if cached and cached.pick==U.pick and cached.tab==U.tab and cached.profile==U.profile
        and cached.assist==U.assist and cached.mode==modeIndex and cached.modifier==padModifier
        and cached.diag==diagMode and cached.suppress==suppressNative then return cached.list end
    local list={}
    if U.pick then
        local p=U.pick;local opts=p.device=='pad' and padOptions or keyboardOptions
        if p.device~='sys' then list[#list+1]={label='UNBIND',value='',key=''} end
        for _,k in ipairs(opts) do
            if (p.device=='sys' and setSystem(p.row,k,true)) or (p.device~='sys' and validInput(p.device,k) and not (p.device=='pad' and padModifier=='SHARE' and (k=='SHARE' or k=='R1+SHARE'))) then
                list[#list+1]={label=k,key=k}
            end
        end
    elseif U.tab==1 then
        for i,m in ipairs(modes) do if i~=4 then list[#list+1]={label=m.name,value=i==modeIndex and 'ACTIVE' or '',index=i,info=U.modeDesc[i]} end end
    elseif U.tab==2 then
        local pr=modeIds[U.profile]
        list[#list+1]={label='PROFILE',value=modes[U.profile].name,field='profile'}
        list[#list+1]={label='MODIFIER',value=(padModifier=='SHARE' and 'CREATE' or 'TOUCHPAD')..(U.assist and ' / L1' or ''),field='modifier'}
        for _,r in ipairs(rows[pr]) do
            local b=profiles[pr][r.id]
            list[#list+1]={label=r.label,kb=b.keyboard~='' and b.keyboard or 'UNBOUND',pad=U.padName(b.pad),rawKey=b.keyboard,rawPad=b.pad,bind=r.id,move=r.tr,profile=pr,info=U.trickDesc[r.id] or (r.tr and U.trickDesc[r.tr.clip])}
        end
        list[#list+1]={label='RESET PROFILE',field='reset'}
    elseif U.tab==3 then
        for _,r in ipairs(U.displayRows) do
            local v=U.settings[r[2]]
            list[#list+1]={label=r[1],field=r[2],value=r[2]=='position' and U.positions[v] or (r[2]=='scale' and (v..'%') or (v and 'ON' or 'OFF'))}
        end
    else
        for _,id in ipairs(reservedKeys) do list[#list+1]={label=systemLabels[id],value=systemMap[id],sys=id} end
        list[#list+1]={label='TELEMETRY',value=diagMode,field='diag'}
        list[#list+1]={label='SUPPRESS NATIVE CHORDS',value=suppressNative and 'ON' or 'OFF',field='suppress'}
        list[#list+1]={label='VIBRATION',value=U.settings.rumble and 'ON' or 'OFF',field='rumble'}
        list[#list+1]={label='VIBRATION STRENGTH',value=U.settings.rumbleScale..'%',field='rumbleScale'}
        list[#list+1]={label='L1 GAMEINPUT',value=U.settings.l1Assist and 'ON' or 'OFF',field='l1Assist'}
    end
    U.rowCache={pick=U.pick,tab=U.tab,profile=U.profile,assist=U.assist,mode=modeIndex,modifier=padModifier,diag=diagMode,suppress=suppressNative,list=list}
    return list
end
function U.pickBinding(p)
    U.pick=p;U.beforeRow=U.row;U.row=1;U.msgAge=0;U.holdKey=nil
    local current=p.device=='sys' and systemMap[p.row] or profiles[p.profile][p.row][p.device]
    for i,r in ipairs(U.menuRows()) do if r.key==current then U.row=i;break end end
end
function U.changeRow(row,dir,confirm)
    if not row then return end
    if U.pick then
        if not confirm then return end
        local p=U.pick
        menuIntent=p.device=='sys' and {kind='system',row=p.row,key=row.key} or {kind='bind',profile=p.profile,row=p.row,device=p.device,key=row.key}
        U.pick=nil;U.row=U.beforeRow or 1;U.filmAge=0
    elseif U.tab==1 and confirm then menuIntent={kind='mode',index=row.index}
    elseif U.tab==2 then
        if row.field=='profile' then U.profile=(U.profile-1+dir)%#modes+1;if U.profile==4 then U.profile=4+dir end
        elseif row.field=='modifier' then menuIntent={kind='modifier',value=padModifier=='SHARE' and 'TOUCHPAD' or 'SHARE'}
        elseif row.field=='reset' and confirm then menuIntent={kind='reset',index=U.profile}
        elseif row.bind then
            if confirm then U.pickBinding({profile=row.profile,row=row.bind,device=U.device or 'keyboard'})
            else U.device=U.device=='pad' and 'keyboard' or 'pad' end
        end
    elseif U.tab==3 and row.field then
        local f=row.field;local v=U.settings[f]
        if f=='scale' then v=math.max(70,math.min(130,v+dir*10))
        elseif f=='position' then v=(v-1+dir)%#U.positions+1
        else v=not v end
        menuIntent={kind='display',field=f,value=v}
    elseif U.tab==4 and row.field=='rumbleScale' then
        menuIntent={kind='display',field='rumbleScale',value=math.max(10,math.min(100,U.settings.rumbleScale+dir*10))}
    elseif U.tab==4 and (row.field=='rumble' or row.field=='l1Assist') then
        menuIntent={kind='display',field=row.field,value=not U.settings[row.field]}
    elseif U.tab==4 and confirm then
        if row.sys then U.pickBinding({row=row.sys,device='sys'})
        elseif row.field=='diag' then menuIntent={kind='diag'}
        elseif row.field=='suppress' then menuIntent={kind='suppress',value=not suppressNative} end
    end
end
-- All game mappings here are frame-local. The raw VISE readers remain available.
-- Group 0 + 2, from the supplied VISE Menu action names and UI Kit BLOCK table.
function U.kp(k) return optional(vise.input.just_pressed,k)==true end
function U.kd(k) return optional(vise.input.is_down,k)==true end
function U.pc() return padEnabled and optional(vise.input.pad_connected)==true end
-- Some GameInput devices report triggers as axes only. Debounce separately
-- so a trigger already held on entry cannot jump a page or rebind itself.
function U.menuAxes(fresh)
    U.padAxes=U.padAxes or {};U.padEdges={}
    for _,k in ipairs({'L2','R2'}) do
        local v=optional(vise.input.pad_axis,k=='L2' and 'LT' or 'RT')
        if not finite(v) then v=0 end
        local was=U.padAxes[k]
        local down=v>=.60 or (was and v>.28) or optional(vise.input.pad_is_down,k)==true or optional(vise.input.pad_just_pressed,k)==true
        U.padEdges[k]=down and not was and not fresh
        U.padAxes[k]=down
    end
end
function U.dp(k)
    if k=='L2' or k=='R2' then return U.padEdges and U.padEdges[k] end
    return optional(vise.input.pad_just_pressed,k)==true
end
function U.dd(k) return optional(vise.input.pad_is_down,k)==true end
function U.snapshot()
    local held={}
    if U.captureKey and U.kd(U.captureKey) then held[U.captureKey]='key' end
    for _,k in ipairs({'ESCAPE','ENTER','SPACE','UP','DOWN','RIGHT','LEFT','TAB','PAGEUP','PAGEDOWN','BACKSPACE',systemMap['@MENU'],systemMap.F6,systemMap.NUMPAD0}) do
        if U.kd(k) then held[k]='key' end
    end
    if U.pc() then
        for _,k in ipairs({'LT','RT'}) do
            local x=optional(vise.input.pad_axis,k)
            if finite(x) and x>.28 then held['axis/'..k]='axis' end
        end
        for _,k in ipairs({'L1','R1','L2','R2','CROSS','CIRCLE','TRIANGLE','SQUARE','DPAD_UP','DPAD_DOWN','DPAD_LEFT','DPAD_RIGHT','L3','R3','SHARE','OPTIONS',padModifier}) do
            if U.dd(k) then held['pad/'..k]='pad' end
        end
    end
    return held
end
function U.held()
    if not U.exitHeld then return false end
    local pc=U.pc()
    for k,kind in pairs(U.exitHeld) do
        local still=false
        if kind=='key' then still=U.kd(k)
        elseif pc and kind=='axis' then
            local x=optional(vise.input.pad_axis,k:sub(6));still=finite(x) and x>.28
        elseif pc then still=U.dd(k:sub(5)) end
        if not still then U.exitHeld[k]=nil end
    end
    return next(U.exitHeld)~=nil
end
function U.lock(dt,own)
    if own then
        H.stick=nil;H.dual=false
        U.releaseAge=0
        if not U.open then U.exitHeld=U.snapshot() end
    elseif U.releaseAge~=nil then
        U.releaseAge=U.releaseAge+math.min(.1,math.max(.001,finite(dt) and dt or .016))
        local held=U.held()
        if U.releaseAge>1.6 or (U.releaseAge>.040 and not held) then U.releaseAge=nil;U.exitHeld=nil end
    end
    local want=own or U.releaseAge~=nil
    if want~=U.locking then
        U.locking=want
        diagEvent('UI_INPUT',nil,want and 'block groups=0,2' or 'released')
    end
    if not want then return false end
    local native=vise.native
    if not native or type(native.call)~='function' or optional(native.available)==false then
        if not U.lockWarn then diagEvent('UI_INPUT_FAIL',nil,'native unavailable') end
        U.lockWarn=true;return true
    end
    local errors=0
    for _,group in ipairs({0,2}) do
        for _,hash in ipairs(U.actions) do
            local ok,res=pcall(native.call,'PAD::DISABLE_CONTROL_ACTION','i32,u32,b->',group,hash,true)
            if not ok or res==false then errors=errors+1 end
        end
    end
    if errors==0 then U.lockWarn=false end
    if errors>0 and not U.lockWarn then
        U.lockWarn=true;diagEvent('UI_INPUT_FAIL',nil,'failed calls='..errors)
        log('Menu action blocking incomplete. Check VISE native support.')
    end
    return true
end
function U.close()
    H.stick=nil;H.dual=false;U.exitHeld=U.snapshot()
    U.open=false;U.pick=nil;U.rowCache=nil;U.row=1;clearQueue();r1Tap=nil;menuGrace=.040
    U.holdKey=nil;U.confirmReset=nil;U.releaseAge=0;U.listen=false;padConsumed={};padChord=false
    diagEvent('UI_MENU',nil,'closed')
end
function U.toggleMenu()
    if U.open then U.close();return end
    if U.rendererLive() then
        U.open=true;U.rowCache=nil;U.filmAge=0;U.captureKey=nil;U.tab=1;U.row=modeIndex>4 and modeIndex-1 or modeIndex;U.profile=modeIndex;U.pick=nil
        U.padUI=U.pc() and (U.dd('L3') or U.dd('R3'))
        U.device=U.padUI and 'pad' or 'keyboard'
        U.scroll={};U.holdKey=nil;U.listen=false;U.lockWarn=false;U.confirmReset=nil
        U.assist=U.pc() and H.gameInput();menuMessage='';U.msgAge=0;U.online=U.pc()
        if U.online then U.menuAxes(true) end
        clearQueue();r1Tap=nil
        diagEvent('UI_MENU',nil,'custom open')
    else
        U.forceNative='Open VISE Menu > Controls / Extensions > RUNVI. HUD renderer inactive.'
        U.nativeKey=nil;U.nativeAge=0
        if vise.events and type(vise.events.emit)=='function' then pcall(vise.events.emit,'vise.menu.open','') end
        extActive=false;extDirty=true;diagEvent('UI_MENU',nil,'native extension fallback')
    end
end
function U.openInput()
    local pc=U.pc()
    if U.listen and not U.kp(systemMap['@MENU']) then return nil,false,nil end
    if U.kp(systemMap['@MENU']) or (pc and (U.dd(padModifier) or (U.assist and U.dd('L1')))
            and U.dd('L3') and U.dd('R3') and (U.dp('L3') or U.dp('R3'))) then return '@MENU',false,nil end
    if not U.pick and U.kp(systemMap.F6) then return 'F6',false,nil end
    if not U.pick and U.kp(systemMap.NUMPAD0) then return 'NUMPAD0',false,nil end
    return nil,false,nil
end
function U.findKey(list,key)
    for i,row in ipairs(list) do
        if row.key==key then U.row=i;U.listen=false;U.msgAge=2;menuMessage='Selected '..U.prettyButton(key)..'  /  Confirm to save';return end
    end
    U.listen=false;U.listenR=false;U.msgAge=2;menuMessage='Reserved input. Choose another button.'
end
function U.listenPad(list,dt)
    if U.kp('ESCAPE') or not U.online then U.listen=false;return end
    U.listen=U.listen-dt
    if U.listen<=0 then U.listen=false;return end
    if U.dp('R1') then U.listenR=true end
    for _,k in ipairs(padButtons) do
        if k~='R1' and U.dp(k) then
            U.findKey(list,(U.dd('R1') and 'R1+' or '')..k);U.listenR=false;return
        end
    end
    if U.listenR and not U.dd('R1') then U.findKey(list,'R1');U.listenR=false end
end
function U.nav(dt)
    if U.captureKey and not U.kd(U.captureKey) then U.captureKey=nil end
    if not U.open then return false end
    if not U.rendererLive() then U.close();U.forceNative='HUD unavailable. Use VISE Controls / Extensions.';return true end
    dt=finite(dt) and math.min(.12,math.max(.001,dt)) or .016
    local present=U.pc()
    if present then U.menuAxes(not U.online) else U.padUI=false end
    U.online=present;U.assist=present and H.gameInput()
    local prevTab,prevRow,prevProfile=U.tab,U.row,U.profile
    if U.tab==2 and not U.pick then U.filmAge=(U.filmAge or 0)+dt end
    local function kp(k) if U.kp(k) then U.padUI=false;return true end;return false end
    local function dp(k) if U.online and U.dp(k) then U.padUI=true;return true end;return false end
    local list=U.menuRows()
    U.row=math.min(#list,math.max(1,U.row))
    U.msgAge=math.max(0,(U.msgAge or 0)-dt)
    if U.confirmReset then U.confirmReset=U.confirmReset-dt;if U.confirmReset<=0 then U.confirmReset=nil end end
    if U.listen then U.listenPad(list,dt);return true end
    if kp('ESCAPE') or dp('CIRCLE') or kp('BACKSPACE') then
        if U.pick then U.pick=nil;U.row=U.beforeRow or 1;U.filmAge=0;U.msgAge=0
        elseif U.confirmReset then U.confirmReset=nil
        else U.close() end
        return true
    end
    if U.pick then
        if U.pick.device=='pad' then
            if kp('SPACE') or dp('SQUARE') then U.listen=5;U.listenR=false;U.msgAge=0;return true end
        else
            for _,k in ipairs(keyboardOptions) do
                if U.kp(k) and k~=systemMap['@MENU'] then U.captureKey=k;U.findKey(list,k);U.padUI=false;return true end
            end
        end
    end
    local dir=0
    if kp('UP') or dp('DPAD_UP') then dir=-1
    elseif kp('DOWN') or dp('DPAD_DOWN') then dir=1 end
    if dir~=0 then U.holdKey=dir;U.holdTime=.32
    elseif U.holdKey then
        local up=U.holdKey<0
        if U.kd(up and 'UP' or 'DOWN') or (U.online and U.dd(up and 'DPAD_UP' or 'DPAD_DOWN')) then
            U.holdTime=U.holdTime-dt
            if U.holdTime<=0 then dir=U.holdKey;U.holdTime=.092 end
        else U.holdKey=nil end
    end
    if not U.pick and (kp('TAB') or dp('R1') or dp('L1')) then
        local back=(U.padUI and U.dp('L1')) or (not U.padUI and U.kd('SHIFT'))
        U.scroll[U.tab]=U.row
        U.tab=(U.tab-1+(back and -1 or 1))%#U.tabs+1
        U.row=U.scroll[U.tab] or 1;U.holdKey=nil;U.msgAge=0;U.confirmReset=nil
    elseif dir~=0 then U.row=(U.row-1+dir)%#list+1;U.confirmReset=nil;U.msgAge=0
    elseif (not U.pick and kp('PAGEUP')) or dp('L2') then U.row=math.max(1,U.row-8);U.confirmReset=nil
    elseif (not U.pick and kp('PAGEDOWN')) or dp('R2') then U.row=math.min(#list,U.row+8);U.confirmReset=nil
    elseif kp('LEFT') or dp('DPAD_LEFT') then
        if U.pick then U.row=math.max(1,U.row-8) else U.changeRow(list[U.row],-1,false) end
    elseif kp('RIGHT') or dp('DPAD_RIGHT') then
        if U.pick then U.row=math.min(#list,U.row+8) else U.changeRow(list[U.row],1,false) end
    elseif kp('ENTER') or dp('CROSS') then
        if list[U.row].field=='reset' and not U.confirmReset then U.confirmReset=3
        else U.confirmReset=nil;U.changeRow(list[U.row],1,true) end
        U.holdKey=nil
    elseif not U.pick and U.tab==1 and (kp('SPACE') or dp('SQUARE')) then
        U.profile=list[U.row].index;U.scroll[1]=U.row;U.tab=2;U.row=3;U.device=U.padUI and 'pad' or 'keyboard'
    end
    if U.tab~=prevTab or U.row~=prevRow or prevProfile~=U.profile then U.filmAge=0 end
    U.row=math.max(1,math.min(U.row,#U.menuRows()))
    return true
end
U.actions={
    0x4CF871D0,0x0F39B3D4,0x972F8D1E,0xE8342FF2,0x580C4473,0xF1301666,0xAC4BD4F1,0xD9D0E1C0,
    0x8FFC75D6,0xCEFD9220,0x07CE1E61,0xF84FA74F,0xB2F377E8,0xE30CD707,0xDE794E3E,0xDB096B85,
    0x06052D11,0x7DCA9C75,0xB73BCA77,0xF19BE385,0x9469BE68,0xCEE12B50,0xD0842EDF,0xF78D7337,
    0x7F8D09B8,0x9959A6F0,0xF8982F00,0xF63A17F9,0x26A18F47,0x09A92B8B,0xF6BB7378,0x424BD2D2,
    0xFEFAB9B4,0x63A0D258,0x65D24C98,0x22E0F7E7,0x9785CE13,0x889A626F,0x4D8FB4C1,0xFDA83190,
    0x911CB09E,0x4403F97F,0xAD7FCC5B,0x65F9EC5B,0x43DBF61F,0x308588E6,0xFBD7B3E6,0xCBD5B26E,
    0x110AD1D2,0x6319DB71,0x05CA7C52,0xA65EBAB4,0xDEB34313,0xC7B5340A,0x156F7119,0x6DB8C62F,
    0x7C0162C0,0xDD833287,0x215BD5F2,0x72C288E6,0xD51B784F,0xF4330038,0xD7CAFCEF,0x8FD015D8,
    0xD27782E3,0x7065027D,0xB4E465B4,0xA987235F,0xD2047988,0xF1E2852C,0x8A81C00C,0x9DF54706,
    0x97A8FD98,0x5B9FD4E2,0x6E1F639B,0xF1C341BA,0x27AD4433,0xEE2804D0,0x080B8809,0xDD1F39CD,
    0xD14898A0,0xC70843F0,0x8601EC91,0x0283C582,0xB5EEEFB7,0x1BFC061D,0x0C97BAC7,0xD82E0BD2,
    0x4A903C11,
}

function U.prettyButton(name)
    if not name or name=='' then return 'Unbound' end
    local v=name:gsub('DPAD_', 'D-pad '):gsub('SHARE','Create'):gsub('%+', ' + ')
    return v
end
U.captions={
    'Vault rails, catch ledges and roll on impact.',
    'Link flips across rooftops and open ground.',
    'Chain kicks, twists and aerial rotations.',
    '', 'Run straight at a wall and kick off into a flip.',
    'Mix moves from every mode on your own keys.'
}
U.explain={
    profile='Choose which set of bindings to edit. Your active mode stays the same.',
    modifier='Hold this button with a trick button. Create is also called Share.',
    reset='Restore both devices to their defaults for this profile only.',
    position='Move the trick feed to another area of the screen.',
    scale='Adjust the size of the in-game trick feed.',
    logo='Show the RUNVI logo above the trick feed.',
    mode='Show the current mode above the trick name.',
    trick='Show the name of the current trick.',
    combo='Show your chain, points and remaining combo time.',
    next='Show the next trick in the queue.',
    background='Darken the trick panel for better contrast in daylight.',
    native='Use game notifications when the custom HUD is unavailable.',
    frs='Switch between FreeRunning Story and RUNVI keyboard layouts.',
    splash='Enable water entries over deep water.',
    spring='Requires WaterSplash and a narrow board above water.',
    rollAssist='Press roll in the last 0.45 s before landing.',
    directLaunch='Play the trick immediately. Turn off to test the game jump first.',
    diag='Change the amount of diagnostic data recorded in vise.log.',
    suppress='Suppress game actions for trick combinations during play. Menu capture stays on.',
    rumble='Use short vibration pulses for takeoff and landing.',
    rumbleScale='Adjust the intensity of controller vibration.',
    l1Assist='Allow L1 as an extra modifier on GameInput controllers.'
}
function U.t(en,ua) if U.settings.uk then return ua or en end;return en end
U.fieldsUA={
    profile='ПРОФІЛЬ',modifier='МОДИФІКАТОР',reset='СКИНУТИ ПРОФІЛЬ',position='РОЗТАШУВАННЯ',scale='МАСШТАБ',
    logo='ЛОГОТИП',mode='НАЗВА РЕЖИМУ',trick='НАЗВА ТРЮКУ',combo='СЕРІЯ Й ОЧКИ',next='НАСТУПНИЙ ТРЮК',
    background='ТЕМНІШЕ ТЛО',native='СПОВІЩЕННЯ ГРИ',frs='КЛАВІШІ FRS',splash='СТРИБКИ У ВОДУ',spring='ТРАМПЛІНИ',
    rollAssist='ДОПОМОГА З ПЕРЕКАТОМ',directLaunch='ПРЯМИЙ СТАРТ',diag='ТЕЛЕМЕТРІЯ',suppress='БЛОКУВАННЯ ДІЙ ГРИ',
    rumble='ВІБРАЦІЯ',rumbleScale='СИЛА ВІБРАЦІЇ',l1Assist='L1 У GAMEINPUT',motion='АНІМАЦІЇ В МЕНЮ',uk='МОВА / LANGUAGE',
    F6='Увімкнення RUNVI',F3='Запис скелета',F1='Телеметрія',F2='Перевірка поверхні',F8='Ручний запуск',
    NUMPAD0='Скасування',NUMPAD2='Ґеймпад',NUMPAD4='Анімація на місці',NUMPAD5='Наступний режим',
    NUMPAD7='Аналіз приземлення',NUMPAD9='Керування трюками',NUMPAD6='Перевірка фізики',['@MENU']='Меню RUNVI',['@MODIFIER']='Тачпад або Create'
}
U.uaNotes={
    profile='Вибери профіль для редагування. Режим у грі залишиться тим самим.',
    modifier='Тримай цю кнопку й натискай кнопки трюків. Create також має назву Share.',
    reset='Відновити початкові кнопки клавіатури й ґеймпада лише для цього профілю.',
    position='Вибери, де на екрані з’являтимуться назви трюків.',scale='Зміни розмір написів у грі.',
    logo='Показувати логотип RUNVI над назвою трюку.',mode='Показувати поточний режим.',trick='Показувати назву трюку.',
    combo='Показувати очки та час для продовження серії.',next='Показувати наступний трюк у черзі.',
    background='Затемнити панель трюків для кращої читабельності на сонці.',
    native='Якщо оверлей недоступний, показувати сповіщення гри.',
    frs='Перемикайся між розкладками FreeRunning Story та RUNVI. Кожна зберігає свої зміни.',
    splash='Дозволити трюки зі стрибком у глибоку воду.',spring='Потрібні вузька дошка, глибока вода й увімкнені стрибки у воду.',
    rollAssist='Натисни кнопку перекату протягом останніх 0,45 с перед приземленням.',
    directLaunch='Запускати трюк одразу. Вимкни, щоб спершу виконувався звичайний стрибок.',
    diag='Зміни обсяг даних для запису у vise.log.',suppress='Блокувати дії гри під час комбінацій. У меню блокування діє завжди.',
    rumble='Коротка вібрація під час відштовхування та приземлення.',rumbleScale='Зміни силу вібрації ґеймпада.',
    l1Assist='Використовуй L1 як додатковий модифікатор на ґеймпадах із GameInput.',
    motion='Показувати рух у розділі керування. Вимкни, щоб залишити одну позу.',
    uk='Зміни мову меню RUNVI. Назви трюків і діагностика залишаються англійською.'
}
U.hintsUA={
    fk_blansh='Стань спиною до краю. Для стрибка назад потрібен перепад висоти.',
    fk_droptuck='Стрибок із групуванням спиною до краю.',fk_pike='Нахилися до випрямлених ніг під час сальто вперед.',
    fk_wallback='Відштовхнися ногою від стіни й згрупуйся для сальто назад.',
    fk_wallflash='Відштовхнися від стіни та випрями одну ногу під час сальто.',
    fk_wallpike='Сальто назад від стіни зі складкою.',fk_layout='Сальто вперед із випрямленим тілом.',
    fk_sideleft='Залиш вільне місце ліворуч для бокового сальто.',fk_sideright='Залиш вільне місце праворуч для бокового сальто.',
    fk_backfull='Сальто назад із повним обертом навколо осі тіла.',fk_flash='Сальто назад із махом однією ногою.',
    fk_back720='Сальто назад із двома обертами навколо осі тіла.',
    fk_superman='Витягни руки вперед, згрупуйся й виконай переднє сальто.',fk_back='Залиш місце позаду для відштовхування.',
    fk_front='Під час розбігу стрибок буде довшим.',fk_gainer='Сальто назад із переміщенням уперед.',
    fk_monkey='Біжи прямо до невисокого парапету.',fk_dash='Перелети через перешкоду ногами вперед.',
    fk_flick='Для фляка потрібно 3 м вільного простору позаду.',fk_roundat='Рондат із розворотом на 180 градусів.',
    fk_bomb='Згрупуйся над глибокою водою.',fk_palmdrop='Стань обличчям до краю. Потрібен перепад від 1,35 до 5,2 м.',
    fk_handstand='Зупинися на рівній поверхні.',fk_cork='Можна виконати з місця або з розбігу.',fk_accuracy='Короткий стрибок із точним приземленням.',
    ['@roll']='Натисни перед самим приземленням.', ['@jump']='Звичайний стрибок гри.',real_jump='Звичайний стрибок гри.'
}
U.explain.motion='Play a moving silhouette in Controls. Turn it off for a still pose.'
U.explain.uk='Switch the RUNVI menu language. Trick names and diagnostics stay in English.'
function U.caption(i)
    return U.t(U.captions[i],({'Долай перешкоди й приземляйся з перекатом.','Поєднуй сальто та стрибки між дахами.',
        'Збирай серії з фляків, гвинтів і сальто.','','Біжи до стіни й відштовхнися для сальто.','Поєднуй трюки з усіх режимів.'})[i])
end
function U.note(r)
    local f=r.field
    if r.bind and U.settings.uk then
        local id=r.bind:gsub('^@trigger_', 'fk_')
        local t=r.move
        return U.hintsUA[id] or (t and t.wall and 'Розбіжися в напрямку рівної стіни.' or t and t.vault and 'Біжи просто на невисоку перешкоду.' or 'Вибери пристрій і признач кнопку.')
    end
    return U.t(r.info or U.explain[f],U.uaNotes[f]) or U.t('Choose a device and assign an input.','Вибери пристрій і признач кнопку.')
end
function U.fieldText(r) return U.t(r.label,U.fieldsUA[r.field or r.sys]) end
function U.valueText(r)
    if r.field=='uk' then return U.t('English','Українська') end
    if r.field=='position' and U.settings.uk then return ({'Угорі праворуч','Угорі ліворуч','Угорі по центру','Внизу праворуч'})[U.settings.position] end
    if r.value=='ON' then return U.t('ON','УВІМК.') elseif r.value=='OFF' then return U.t('OFF','ВИМК.') end
    return r.value or ''
end
function U.modName(k)
    if U.assist and k~='L1' and k~='R1+L1' then return 'L1' end
    return padModifier=='SHARE' and 'Create' or 'Touchpad'
end
function U.controlName(k)
    if not k or k=='' then return U.t('Unbound','Не задано') end
    return ({DPAD_UP='D-pad Up',DPAD_DOWN='D-pad Down',DPAD_LEFT='D-pad Left',DPAD_RIGHT='D-pad Right',TRIANGLE='Triangle',CIRCLE='Circle',CROSS='Cross',SQUARE='Square',SHARE='Create',OPTIONS='Options',ADD='Num +',SUBTRACT='Num -',DECIMAL='Num .',MULTIPLY='Num *',DIVIDE='Num /',PAGEDOWN='PgDn',PAGEUP='PgUp',SEMICOLON=';',PERIOD='.',COMMA=',',SLASH='/',LBRACKET='[',RBRACKET=']',GRAVE='`',APOSTROPHE="'"})[k] or k:gsub('^NUMPAD','Num ')
end
function U.chord(k,hold)
    if not k or k=='' then return U.controlName('') end
    local alt=k:match('^R1%+(.+)$')
    return (hold and U.modName(k)..' + ' or '')..(alt and 'R1 + ' or '')..U.controlName(alt or k)
end
function U.len(s) return #(s:gsub('[\128-\191]','')) end
function U.localMessage(s)
    if not U.settings.uk then return s end
    if s:find('Session only',1,true) then return 'Зміни діють лише в цьому сеансі. Не вдалося зберегти.' end
    if s:find('Saved',1,true) or s:find('saved',1,true) then return 'Зміни збережено' end
    if s:find('Selected ',1,true) then return 'Кнопку вибрано. Підтвердь, щоб зберегти.' end
    if s:find('Reserved',1,true) then return 'Кнопка зайнята. Вибери іншу.' end
    if s:find('Mode: ',1,true) then return 'Режим  /  '..s:sub(7) end
    if s:find('Telemetry:',1,true) then return 'Телеметрія  /  '..diagMode end
    return s
end
function U.posePanel(row,left,top,w,c,box,line,grad)
    local clip=row.move and row.move.clip:match('^fk_(.+)$') or row.bind=='@roll' and 'roll'
    if not clip or not vise.ui.draw_line then return false end
    local id=(fk.activeModel=='6b13b6b43f959856' and '2_' or '1_')..clip
    local film=U.film[id]
    if not film then return false end
    local elapsed=U.filmAge or 0
    local duration=film[6]*1.24
    local phase=U.settings.motion and math.min(1,elapsed%(duration+.32)/duration) or .44
    local white={.997,.993,.967};local dune={.175,.142,.246};local shade={.074,.065,.142}
    local cyan={.32,.853,.885};local sun={1,.704,.396}
    grad(left,top,w,240,dune,shade,1,1,1)
    for i=1,8 do box(left+i*w/9,top,1,239,white,.038) end
    for i=1,4 do box(left,top+i*48,w,1,white,.038) end
    local ground=top+film[2];local marker=film[1];local scale=film[3];local edge=left+w*film[4]/446
    if marker=='rail' then
        local rw=math.min(scale*.46,left+w-edge)
        box(edge,ground-.95*scale,rw,.95*scale,sun,.17)
        box(edge,ground-.95*scale,rw,2,sun)
    elseif marker=='wall' then
        box(edge,top+17,2,ground-top-17,sun,.87)
    end
    if marker=='water' or marker=='ledge' then
        local start=clip=='palmdrop' or clip=='bomb'
        local floor=top+film[5];local hue=marker=='water' and cyan or sun
        line(start and left or left+w,ground,edge,ground,white,1.4,.5)
        line(edge,ground,edge,floor,white,1.4,.5)
        line(edge,floor,start and left+w or left,floor,hue,2,.85)
    else box(left,ground,w,1.2,white,.34) end
    local data=film[7];local norm=phase*25;local lo=math.floor(norm);local f=norm-lo
    local function read(i)
        local offset=lo*72+i
        local n=tonumber(data:sub(offset,offset+1),16)
        if f==0 then return n end
        local nextVal=tonumber(data:sub(offset+72,offset+73),16)
        return n+f*(nextVal-n)
    end
    local xs,ys={},{}
    for i=1,18 do
        xs[i]=left+read(i*4-3)*w/255;ys[i]=top+read(i*4-1)*240/255
    end
    local function bone(i,j,width,tint)
        local d=width*scale
        line(xs[i],ys[i],xs[j],ys[j],tint,d)
        for _,n in ipairs({i,j}) do box(xs[n]-d/2,ys[n]-d/2,d,d,tint,1,d/2) end
    end
    local far={c[1]*.70,c[2]*.72,c[3]*.83}
    bone(8,9,.085,far);bone(9,10,.068,far)
    bone(15,16,.126,far);bone(16,17,.092,far);bone(17,18,.063,far)
    bone(1,2,.189,white);bone(2,3,.181,white);bone(3,4,.083,white)
    local d=.19*scale
    box(xs[4]-d/2,ys[4]-d/2,d,d,white,1,d/2)
    bone(11,12,.12,white);bone(12,13,.088,white);bone(13,14,.064,c)
    bone(5,6,.084,c);bone(6,7,.066,c)
    box(left,top+239,w,3,dune);box(left,top+239,w*phase,3,c)
    return true
end
-- BEGIN RUNVI FILM
U.film={
['1_accuracy']={'',217,89.43,104,210,0.783,'5f815e755e5361475b5b5b78618f605a6077668d5f8a5db559de5fe4618a60b55ede66e45f815e75605363485d5b5c77608f615a6176668e5f8a5fb65bde60e4618a62b55fde66e45f825f756355674a5f5c5e796191645b637767905f8b62b65cde62e4618b65b560dd67e45f825f766456694c605d61796591655c66786c8f5f8b64b65ede64e4618b66b561dd68e4607f607365536949615a65756c8965596b7473885f8964b35fdb65e2618867b362db69e26276626a674a6b4063516b667575674f71667c75618066aa62d367d9647f69aa64d26cd9646e646269426d37654971577c5f6a4777588360647869a264cb69d266776ba267ca6ed26667675b6b3b703167417549814b6c407b4a884d66716c9b66c36ccb68716f9a69c270cb696169556e35722b6a3b783e843b6f3a7e3f8c3e686b70936abb6fc46a6a74926db973c36b5c6c50713075266d367a368632713581378e346a66768b6eb173bb6c65798972af78ba6d586e4b742c78226f327d32892d7431843391306c617c8173a778b16f617f7e77a47caf7054704876287b1f722e80308b2d772d8631942f6f5e8176789b7ca6715d84737b9980a47251734579267e1c742c82308e2f792b89319631715b866b7c91809c735a88697f8e849a744f75437b24801b772a84328f337c298a339835735989648089849475588b6182878792764e77427d2382197929853491387e288c35993a75588c5f8386879078578e5d86838b8e794e79427f2284197b298637913d80288d379a3e78588e5f87868c907a57905d8a84908e7b4f7b42812285187c298739914181288e399a427a5890618c8a91937d5893608e8895917d507d44822386197e2b883c9245832a8f3c9b467d5a9267909096987f599566928f9997805280468325871b7f2d8840924a842c8f409b4b7f5c936f9399999f815b966e95979d9e825582498528891d81308a44934f862f90449c50825f947994a29aa7845e967896a19ea78459844d872c8a2183348b499555883392499e558463938294ac9ab08662968296ab9eb0865e865289318d2685398d4e975a8a37944e9f5b8668938b93b499b98967968b95b49cb9896488588b378f2c883f8f5599628c3e9655a162886e949491bd98c28b6d969394bc9bc28b6e8b628e4192368a4992609b6d8f48985fa36d8b77959e91c797cc8d77979e93c69acc8d778d6b914a953f8d5193699c7892509a69a5788d8097a791cf97d58f8099a793ce9bd4907f8f73935297478f5a95729d8294589b72a6828f8899af92d798dd92889baf94d69cdc'},
['1_back']={'',217,82.01,182,209,0.87,'888a877f875f8a54856785818a9689668a808f95899286ba83df89e48b9289b988df8ee4888a877f88608b55856783818698896689808d9689928bba88df8de48b928eb98bdf92e4888d888289638c59866b8284839b8a6a88838a9a889692b98ede93e48b9593ba90df97e4888f878488658b5a866c8586869c896b89858d9b889793b990de95e38b9795ba92df99e4888b86808661885684688980919086688d7f968e889392b592db98df8b9394b694dc9be0857f83757f57804b7e5d8b639662815d8e639a61868793a597ca9dcb898696a599caa1cc83717f68784d77417752824389317a5386448d328578968c9faea5ac8777998ca1aea9ad81687c62714c6e41715075377520745179387a22836d9771a58caa87866c9a70a78cae877e61795d6b4e67456b516b3768206f5270386e2282629451a563a95b84629651a763ad5c7c5a765a6754614e6756663c62266b576c3d68277f5888349b3d9e3282598a359d3ea2337a547459655c5f59665d6443602e6a5e6a44652e7c50762a89288b1b7f50782b8c298f1d7750735865655f65666363495f366a646a4b6437794968347a267a187b4a6a347c267e19754d7356676b616f686863505e406c696a51624175446143702b6d1e78456344722b721e734a72556a7065776a6a62555d4a6f6b6b56614b71415e5069306425744261516b306925714971546e726a7b6d6b635a5d54726c6c5b61556e415f5c63375d2e7141615c6637622e6e49715372716f7c706a635e5e5e756b6d5f625e6a4261655f3f583b6d426365623f5c3a6c4a7051766d7679736665625f6778676e6264676745646c5b4a544a6a45666c5e4a58496a4c6f507a657d70765f686463707b5f70646770644a67725957515c674a69715b57565b674f6d4e7c57815f76536b6368767c5373636c76625168775669517264506b765968557065536a4e7a48804b73486d5f6d767948745f72766058697d557d528a63576b7c577c55886358664f733e793b6d406c5a70707341735b77715f606885559355a0615e69835792589f605e63546c3b713566406a5770686c407159786c5f67658d57a75ab36066668c58a65cb25e655f5a653e6a35604466586d6466436d5a766a5d6e63955ab65ebf5f6e64945ab660bf5c6f5c646046643d5c4d635e6b67614c6961736e5b78639d5cc162c85d77639e5cc163c8597b59705d5260495959606a69715e58666d7079598463a75dcb63d15b8464a85ecc64d25788577d5a5f5e5556665e7867805b65637a6d87579163b25cd562db599064b35dd764dc'},
['1_back720']={'',217,64.74,25,210,1.13,'2e9d2e942e7c30732b822c9630a72f812f9533a62fa42dc32ae12fe530a42fc32ee133e52e9d2e952e7c31742c822b972da830812e9531a72ea430c32de131e530a433c330e036e52ea02e97307f33772e852a9829aa31842d972da92ea734c430e034e530a637c333e038e4309e2f95327d357630832c972ba932822f952fa72fa535c230df34e331a538c133de39e23694368b37733a6b3578358d389e38773a8b3f9b359a3ab836d63ada389a3db83ad540d93d8a3c823b693c60396f3f7e47863c6e46774f793c9142ae42cc46cf3f9046ad46cb4cce4381417a3c633c5a3a6a436d4a663f664a5d505044884ca250c053c24786519f55bc5bbd4a7a47743f613d593d6a4368435b44614a514a3f4b8156975eb161b24f7c5b9163aa69a951744d7043623f5b416e45704167495c4c504840527c5f8c6ca06da35673648270957492586f546c4863436048714d7a467a4d594f5948525a776883778d79935c6b6a7679807c7f5f6b5a694d6848695171597c5286505d56664e6c62717278827884806267716f816f837266676168546e5073586d64716082566a60705c806a697a6a895f8e676867796988608c676c6568685d765a7d5e6b6864677361796c756b856f5f7f558c4390447166815d8e4c93517363706a687d668465716b6067686f817772747c735a7c42862a86247862824b8b338f317a62796b7682738a737973656a6d7a807b6d7476785a783c7d1f78187c5e7b407f237d1e8162826b8482828a877982657d6f81817c6e7679815a7a3e7821741b7e5e764374266e2288648a6b917d93839573916094628a80836f8572895a803f7828781f83617b46722e6f298e66926b9c76a1779d759864a05c97749064965a8e618548783a79308b6182477638752e9568996aa56eaa6ca3789d75a471a2639a57a04c936b8861795d795a92618755795178489c6ca06aac65b164aa72a480a98aa95aa259a6579a748f7d8083808a99688f7180778076a371a66bb15fb65dae68ab7caf8dae5aaa65ae6da1799a918ca18eaba0729a8a8d9a8e9faa77ac6fb45db959b162af75b184b35eb46eb97aa87ea59d9bb39ebca97ba69a9cb09fb8b17db275b75fbb59b464b275b482b863bb73c27fb084b0a4a8beacc5b183b2a3aabdafc4b785b87cbc65bf5eb86ab87bba87bc6ac279c983b78cbaabb4c7b8ccb88cbcaab7c6bccbbe90be88c170c569be76bf86c292c275c884d08dbe97c4b4bfd0c3d5c097c7b3c1cfc7d3c59dc594c87ccb75c582c693c99fc881ce90d69ac5a3cebec7d9ccdec7a3d0bccad8d0dc'},
['1_backfull']={'',217,66.15,213,212,1.006,'949c9393937995719180919495a5947f959499a594a292c28fe094e596a295c293e099e5949c9393947a967191808f9591a7957f949497a694a295c292e097e595a297c295e09ae5949d9394957c987492828d958ca79681949595a794a49ac296e09ae595a49ac396e09ce5949e9495967c997493828e958ca79781969697a894a59ac396e09ae595a49ac395e09be5939992909477976f917d909291a3967c9a909f9f93a099be96dd9ae194a099bf95dd9be1918f8f878e6e90658b749184978c91729b7aa57b919698b398d29dd5929699b399d29ed58e868c7e8767875e846e8d72936d8a6b94609b52908c99a69dc4a2c5918b9ba59fc3a5c48c7f887980657e5c7e6d856b885f85668a548b418d849a99a2b4a6b390829d96a5b0abae8a7886747b66785e7a6f806e7f6280638350813d8b7d9a8ba5a1a9a08f789d85a99aaf95877283707768726277737e767b6d7c617e507a408978997ea88caa8b8c6f9c74aa81af7b856e816e736c6e6976797e7c7b7a77617a54734988739872a876aa7789679866a869ab62836a7e6c72726d74767e817e7e837364765b6f59876e9667a660a8628562945aa353a54d80677d6c727a6e807881837a8485706c74656f6c8669935ba149a44b815f8f519c3f9e3c7e657b6c7481738a7a818373897e7177776e767b83638f4d97339d347e5e8a49932f962d7c647a6d79857a8e7b81806e8974767e7d71837d7f5f874289248f217c5d854187238c1f7a647a6d7e84818c7b827a6f836f7d7d836a8c71795f7b4077237b1d7a5c7d3d79207d1877657a6c827f86857c8276757c76837485618e6274636f496532662e785b7342692a6c217567796b8477897b7e80747d77848569825d8a5c7169665c584d574f745e6a515c425d3d7369776a846e89717f787580768f83617f5f84616f6f6172526e50767164646855645465706d756a816586667d6d767e77917f5d7c647f6b6d746186528d52986e6c637f5487548d6e72716b7c5e815c79657679788a7a5c796a7d756c79649457a558b06d75669158a25aab6c776e6f765c7b57736173757783755e766e7c7a6a7e679e5db560be6c7d699d5eb462bd6a7d6b75705e74586d647074757f706274737a7f688469a562c066c66a846ba463c068c76786687d6c656f5e696b6d7973816c6a717a7885678d6bac65c86acd698d6cac66c96bce6591658868706b6865766a83708a69756f85778f65986db467d16bd566986db567d26dd6639c6293657b68736281678f6e9666806c91749c63a36cbd66da6bde64a36dbf67db6cdf'},
['1_backroll']={'',217,97.0,4,217,0.817,'79817a74785074447c5875706b7e77576d70607e798b6cb374dd6de4778b69b271dd69e37c817d747b5077437f5878716d7f79577070637e7c8b6eb275dd6fe3798a6bb172dc6ae37e897f7c7e587a4c82617a796e837d60727864827d936bb270dd6ae47a9267b06ddc65e37fa2819682727f65857a7a8e6e8b8079738d648c7dab65b169de62e47bab63af66dc5ee280c084b5879285848a9b7ca47393859a75a569967dc768b268df61e37bc865b265df5ce481d785ce8cad8b9f8eb580b47f9b89b578b6729e7ddc71b46be063e07bdd6cb767e25ee481e387dd91bf92b193c887ba8da38ec77ebd7ea57de67bb76fdc68d77be675b869de61db81e588e396cc99bf96d38fbc9bac91d385bf8bad7de585b872d26dc97be67fb76dd466cc82e488e599d79ecc99dd98c1a6bb94dd8cc397bb7ee08ebc77c674b97be188b972c96cbd82dc88e29adea0d699e29fc7adcc94e294c69ecc7fd594bd7db77da87cd68fb978ba74ab82cb87d598dd9fd997dea4caafd992df99c8a1d881c398b884a386947ec395b47fa67e9782ae85ba94ce9bd093cca3c4abda8ecd99c39dd982a49ba58a878f797fa598a6858a877c8292839f8dbc94c38db89dbda0d687b994be93d784889c94906d9662818898998c7390678281818e85b08abb85aa93bc92d580ab8abe85d786789c8d96629e5a8378969591699761827d7f887cab7eb87ea487be82d678a57dc075d788769b939c66a5638476939b976e9e6b82847d8c74ab74ba77a47ac273d771a56fc365d7898098a5a27caa7e858091aa9c82a38582947c986eaf6bbc72a96fc666d86ca965c559d5899494bda59eada586938ec09fa2a5aa82a67ca56ab165ba70ac69c75fd56aac5fc452d189a88fd6a4c4aacf86a889d69fc6a3d282a27c9d6a9c63a1709a68b25dbe6a995dae50b988a789d7a0d3a3e285a783d69ad39ce182917d896c7c647d737d6a945f9f6d7c6090529a879982c899d29ae284997dc593d093e082877f7c7066696277696e81638c7168647d578886907cbc90d38fe2839077b98bd089df8281807575586e527b5e72766782755c6a735c80848b79b589d586e2828b74b184d180df827f8172795173487e5877716c7f79576f70637f848977b183d87ee3818872ae7ed478e0827d82707d4d784281557b6f70807c53746f6981838777b07fda79e4808773ae7bd873e2827a836d80497c3d84517e6e75827e50796e6f8382847ab07fdc79e4808476af7bdb73e38278836b82477e3a854f826d7b84804e7d6d758482827fb183dd7ce480827cb17edd76e4'},
['1_blansh']={'ledge',146,43.69,235,218,0.966,'986a97649753984d965796659970985798659b70986e97839597989a996e988397979b9a986a97649753994e965795659671985798659a70986e998397979a9a996e9a8399979d9a9665965f964f984995539360926d97529560966c966a9b7d99919c94976a9c7d9a919d94945e945994489642934c915a9166944c9459956594639976988a9b8c96639a76998a9c8d925891539142923c90469153945e91469353975d925d976f97849a86945c987098849c8690528f4d8d3d8d378c409149974e8d4194499a4e91569668987c9b7d92569868997c9d7d8e4c8c48883a8733883d8e3b9338893d913c97398f5096609b729e72914f985f9c72a0728c498946833b8136833e87368a2d853e8b378f2f8e4b96579d67a0648f4b98579f67a2648a4787467f407c3c7f428138822e8242863989308c47964e9f58a2538d47974ea158a453884585477c4879467d487d3f7d378048834085388a4495439f45a03f8b449644a046a340864583487c5079507c4e7c477b417f4f824884418742913a9b349b2d8842933a9d349e2e8446824a7c5779597d547b4e7a497f55824f844a84418d339527942086428e34962796218247814d7e5c7b607d587c547a50805982548450824287308d208b1a834389318f208e1a804a80507f607d667e5c7c587a55815d835984557f458231851d821880458331871e85187e4d7f5380637f6a7f5f7c5c7a598160835c84597c497c347d20791c7e497e347e207b1c7c527e578166826c7f627c5f7a5c8262835f845c7a4e763a73276f257b4e783a752772257a577c5b8267846d80647c61795f83648361845f775570456a346635795572446c346934785e7b608367856b80657b647863826582638263755d6b5363475f4b765d6d526447624a766679658167846a7e667a667667816680678068736768645e5f5b65746669635f5e5d64746e776c7f6882687c68776b736e7e687e6c7d70717167775c7a5b81737068765e795d7f727874737b6a7e69786c747271787b6c7a737b7a707c688a5f945f9b717b69896093619a7082717d7670796c7372717b71837672777c79846f876b9b65aa66b070866c9a65a967af6e8e6e88727974746f7c6f86718d727c7486788e6d926ea869ba6cbe6e926ea76ab96dbe6c9b6c956e8570806c896e9270986f887293769a6ca06fb46cc76fca6d9f6fb46cc76fcb6aab6aa56c956e906a986ca26fa76c9870a274aa6aaf6fc16cd46fd76baf70c26cd570d868ba68b469a46b9f67a86ab26eb86aa86db372ba68bf6ed06ae36de669bf6fd16be46fe7'},
['1_bomb']={'water',181,48.39,174,220,1.095,'5b8a5a835a715c6a597559855c915b755c845f915b8f5aa658bc5bc05c8f5ca65abc5fbf5b8a5b835b715d6a5a7558845a925c755c845e915b8f5ca659bc5dbf5c8e5ea65cbc60bf5d7e5d775f6561605d6a5b795b865f695f7860855d8361995eaf61b25e8363995fae63b26071606a62596453605d606c6178625c636b66786076648c61a164a56176668b63a167a46364625e644c66466250665c6a65654f695c6f6562696780649667996469697f66956a98655965536641683a64456a4b704d67446e4b764d655e6a74688a6b8d665e6c736a8a6e8d6850674968376a31663b6d3b7337693a713b783868556e696d7f7182695570676f7e73816a486a416a2f6c2968336f2f73286b32732f79286b4d745b737177756c4d7659757079736d426c3b6c296d226a2d7128751f6d2c75287b1f6d46794d78637c666f467b4b79617d65703d6f366e246f1e6c287325771c6f2877257d1c70417c407c567f5a71417d3e7c548058723971337021711a6e2576247b1d71257924801d733e7e367e4c814f743e7f347f4a834e75377331721f7319712478267e2173237b258221763c802e80458348773c812d8144854777377631741f751873247a27812575237d278425793b812a824085437a3b8229824087437a3878327621771a75257c29832877257f2985287b3c8228843f87417c3c8328853e89417d3a7b357823791c77287e2c852b7927822c862b7e3e8429863f8a417f3e8529873f8b417f3f7d3a7a297b22792d803187307c2d843188308142852d88428c448242862c89428d44824780427d317d2a7c35823989377e3586398a37834a87348b4a8e4b854a88348b49904b8552824d7f3c7f357e4184448b42814089448c4286558a3f8d54915587558b3f8e5492568760855b824a8243814f87528d50834e8b528f5089638c4c906293638a638d4c906295638a70886b845a8453835f89629060865e8e6191608b738f5c927196728d73905c937197738c828a7d876c876586718c7392718870907394718e85916e958399848f85926e96839a848f958d90897f897888848e8695848b83938696849198948198969b969298958198969d9792a98fa48c938c8c8b98919a97988d97959a999893ab96959aaa9eaa94ac97959baa9fab94bd92b88ea78ea08dac94ae9aac90ab98ae9cac96c099a99dbea0be97c09aa99ebea2bf97d095cb91bb91b490bf96c29dc093bf9bc29ec098d39cbd9fd2a3d29ad39dbda0d2a5d39ae397de94cd94c693d299d5a0d395d19dd4a1d39be69fcfa2e5a6e69ce6a0cfa3e5a7e7'},
['1_cork']={'',217,71.81,109,210,1.042,'5b955a8b5a705c665777588d5ca05b765c8d609f5b9c59bf56e05be55d9c5bbf5ae060e55b955a8b5c705e675977598d5d9f5d765a8b5c9f5a9c5bbf56df5be45c9c5cbf59e05fe55b955b8c5e7162695b775d8b62995e77598758995a9d5fbe57dc5ce15c9d5fbf5be061e55b995b8f5f75626d5c7a6287698c5e7b5a8d5b9e5aa05fc059df5de35ca164bf64e06ae45c985b8e5e74616b5d7765776d725d7c5e9163a05b9e60bd5ede63e05ea06ab56fd376d55e8a5d815e68605f5d68665c6c4e5d7264836c8b5e8e66ab68ca6dc96193719a7dae83ab617d5f755c5f5d565c5c634966365c6b66736d73627f6c9773b178ad6485768085888a816474616f5a5c5a545b575f41602d5b6964696964667572877b9c8096687c796e89718e6a676d6369595c575559565c3f5a2b5c686261625a696c7877848888806c727b608b64905d6a666565585e555859595c42582f5d67605a5d526c657d6b8b788f706f697d538d5b92546d6168625961555d5b5f5e4a59395e655e5258496f5f8161916d956571607f488f52944a6f5d6b605c6557635f6765555f495f625d4c5541735c865997629b5b735780409146953c72596e5e616a5b6b676f6f616c5b6060604a57407759884f97539d4e7451823a9139952e7557715d676d63716e7379687b676460674c63457b5788468f40953c754d83368c2e8f237856755d6e6f6d7574757e6a866e6b61724e754b7d56853f84318a2c784b83338226841b7b56795c786f797579757f6b897176617c4e864c7d56803e782b7c277c4b8034762378187e577e5c826d85737e747e6d8676835e854d904c7c5879436e306f2e7f4d7b386d256f1c8158835c8c68906e85717f71837f8e5a8b4d934f7d5c7450663d643f81507641682d6828835b875c946399678d6a8374838695578f5092587f60716262545e5b8256734f63416241865f8b5d995c9e5f94618b718a85985590589164826575786374607f845e726461625f6889648d5f9b54a054975791679176985593619470866b7d8a6c926b9e8668777d678866928c6a8f62994f9e4c9551915d9168985498659b738a71889479a67ab18a71829075a777b18f72906897509b4993548f5f8f6997569b66a1728e79909b85b588be8f798d9c84b989c2927a92709656994e925b916a9275965c9d6ba574918197a290c094c7938196a491c397c99486947c97629a5993689579998597679f77a87f948e9eac98cb9dd0968d9ead9acea0d397939789996f9c66967599879e929a74a185aa8f979ba3b69ed6a3db999aa3b79fd8a5dd'},
['1_dash']={'rail',217,80.86,218,212,0.792,'418b4080406142563d693d82429741684281479641933fba3bdf41e4439342ba40df46e4418b4080416144573e693c823e99426843814996419342ba3edf44e4439343ba40df47e4418b40804362475840693c823c99446846824b96409446b941de46e3429344bb3fdf46e44581457649584d4f455f4279438f4a5e4d77548a44894bae46d24cd8468948b042d449da4a744a694f4c53434b524b6c4f814f5155695e7a497d51a14dc652cb4b7c4fa349c750cd4f68505d533f57365046545e5a6f54455d5a66684f70599255b75bbd51705a9355b75bbe555b555057325b2854395a4e625c5838624b6c575564657b61a066a557636879649e6aa45a5259475b295d1e57305f43674f5c2f6641714c5a5a6e646e89748c5d5a715f72847988604d5e425d2360185b2b623d6a4a5f2a693c73486054745a7c7d827c625477527f748674654f63456126621b5e2e65416c50632d6c41764e66567a5a88748e6f68567c4d896990656a5c685264346529623c68516f61663b6e5077606c63805e926b96626e6380529262985b706d6d646847683b664e6c6473766a4d7264797571738464976399577373845c975e9b53757a72716c556c496b5c707377856f5b76737d85778087699a5c9a4f798088659a599c4d7a807777715b714f7062747a7b8d74627a7a808d7c868b6b9c599b4c7e868d6a9d579e4a80807c77775a774f7562777b7d8f7a617d7b828f8286916ca25ba14e8486936ba358a44b857f82757e587e4c7c5f7a797e8f805f8079838f87859870aa65ab5889859a6fac62ad558a7e88748557864b835e7e777e8e875d8477848d8c859f78b278b46c8e85a177b475b86a907d8e738c548e498a5c8474818a8e5b897386899184a581b78fbb869384a781b98fbf879577936c934e964391558b6d88839554906c8d82967eaa86b7a2bc9d987eac87b8a3bfa09a6c99619b439e38974a936292789c49986198779a74ac88b2abb8ab9d74ae88b4acbbad9f629f57a139a52f9e409c599d6da23fa157a36d9f6bac89adaeb2b2a16aaf88afaeb6b2a460a455a737ab2da43ea355a668a83da955ad69a468ad8ca9b0afb6a668af8bacb0b3b6a965a95aad3cb132a943a95aad6cae42af59b36ca96db092abb7b0bdab6db192adb7b4bdaf6faf64b246b63dae4daf64b375b34cb463b976ae78b59db0c1b5c6b077b69db1c1b8c7b47cb471b753bb4ab45ab471b882b859b970be83b484bca8b6ccbcd2b684bca9b7cdbed3b989b97ebc60c057b867b97fbd91bd66be7ec392b991c1b5bcd9c1dfbb91c2b6bddac4df'},
['1_doubleback']={'',217,71.64,208,212,1.315,'9395928c927095679077908e95a09476948d999f939d92bf8fe093e5959c94bf93e099e59397938d947297699178928f95a29578968e9ba1939e99bf94df99e5959e9bbf97df9de49399938f9574986b927b949198a3967a98909ea293a09cbf96de9be595a09ebe99de9ee49399938f9574986b927b949198a3957a98909ea293a09cbf96de9be595a09ebe99de9ee492919188926d9563907393899999937297889e9892999ab797d79bdd94989db699d79fdc8f848d7a8c5f8d558a6594729d778d659772a1778f8a9ca39dc4a1c7928a9ea39fc4a6c78c74896c8353834983588e539646855991549a478e799f7da59baa9b9079a27ca89bae9b896985647c507a467c54844587327f5588468b338c6c9956a470a96c8e6c9c56a770ad6c875f825e7554714c76577b437a2f79587f447e308a5f8b3d9a4c9e458c5f8d3d9d4ca24584577f5c725f6d5c735f74486f3677607949743786537b388c378e2c88537d388e37912c81517f59756c706f766871536a457a6976546e4681496f447d307b25834a72447f307f257e4b80557e6f7c787d69735c6a58826a785d6e587c456d5870386b317e456f5872386e317c48804c89618a6b855b795f71668a5b7e5f7466774574676a4c644e794576676c4c674d79457e428b42904786417f547c668b4085547f65744980646f606b6a7748826371606e697644783b802685217c2a7f4084508029843f8850754b864a7b627c6d764b884a7c627f6d7344703c6c236d186b29752f80316e297a2f833275497f2c824c874f7749812c844d8a5071456c465f3e5b375f4168326f2463416d32722473446c247c31802975446f247e31832a6e486b5060605b62615d5f475d35655e644761356e415d3a6b286a1d70425f3a6e286e1d6b4c6d566c706a796b6a605e58596f6b665f5b5968465a5c5c3b56356a465c5b5e3b5a3468526d567768797173626769607777636c6b647863516273575a515e66506472595a545d65596a5678557d5a72546c686d7c77547269727d615d6b7b5a775782635c6c7a5b76598063616659714a76476b4c6c627271704c7363797260686d815e905f9c62676f80608f619a606c6162674b6c44635067636f6c684f6f63786c5f746b8e61a965b260736c8d63a867b15d7b5d726057644f5d5d636d6b73615d6a6c74735d83679f61be66c45f83699f63be69c45a8b5a815c665f5e596d607b68815d6c667a71805a9266ad60cd65d25c9267ad62cc68d1589a579159765c6d567c5c8c64935a7b638b6d9258a264bb5eda62df5aa166bb5fda65df'},
['1_doublewall']={'wall',217,55.11,332,208,1.403,'a2a8a1a1a18ca3849f919fa2a3b0a290a2a2a6b0a2aea0c89ee1a2e5a3ada2c8a1e1a6e5a3a3a39ba487a67fa28ca59baca2a58ba69caca8a3a9a3c39fdca3dda5a8a9c2a5daaadca698a691a77caa76a581ac8cb387a880ab91b397a69ea6b8a1cfa4cba79eb3abb2c4b6bfa88fa887aa73ac6ca778ae81b57baa77af86b887a895abaea5c3a7bda994b898baafbda8a886a87ea969ab62a76ead7ab475a96eb277ba71a98bb29ab2b3b3abaa8bb891baa8bda2a87ca775a760a859a565ac70b36ba864b163b758a982b484b89bba94aa82b592b7abbaa3a776a66fa35aa452a25faa63b05ba55ead56b148a87bb375b88bbb86a97bb38fb2a8b5a1a26aa0639d4f9e479c54a451a9459f53a749a93ba36eaf6cb384b680a56eb17cb095b5909e5d9b579843983b97489f43a2359947a240a5319f61ac5bad74b174a061af5fae78b3799952964d913b90339040983a9a2b933f9c399f2a9b55a441a759ab5a9c55a541a95aae5b94499047873b8534883f8f348f258a3f923493259649962f9f40a33d974a972fa140a63d8e428b4580457c42814684368227844788368527903f872b942c9624923f882b962c9925893c874380527d56814f7d3f7834845081407b3489377b368525831c8a377d368625861c8439853f8753865b864e7d487647894f81497946813478497730722d83347a497930752c7e3782378c3f8f44883c80477c518c3c85467f517a387f5173466f4c7c3881517546724b79377a31822386207e267f378344822584368544773d85407a4f7b58793d86407c4f7d58733971346d206e186c2574297d2a6f2578297f2a753d7c267f3e8340763d7d26813f85416e3d6a3f603e5c3a613f65316924634069316c24703a682574297722713b6925762979226943684a635c5f6063585e495a3e665962495c3e683d5a42622d5f26693d5c42642d6225634a664f6b626b6a685d5f5c58616c5d635d5b6160475a605548504862475c60574853485e5462536c576f5c6855616360726b55666265725a555f6f52684f6f5c55606e5467516e585f5b5a6450684f60516063646f64516462696e566460775482548a576361775581568a536d546659545d50565859675f6f59575e67656e52735c86549a57a153735d86559a59a14e804d785064535e4e695275587a516857745f7a4d85569b51b355b74f85579b52b357b74893488b4a774c70477c4d8653894a7b52855a89489851ad4dc550c94a9853ad4ec553c943a842a0448c47854291479b4e9f45904c9b549e43ad4dc048d84bdb44ad4ec049d74edb'},
['1_droptuck']={'ledge',145,45.39,238,218,1.007,'9a669960994f9b49985398619b6d9a539b619d6c9a6b998197969a999b6b9b8199969d989a669a609a4f9c4999539761986e9b539a619c6d9a6b9b8199969c999b6b9c819a969e989860985a9a499c44984d955a93679a4d985a986698659b7a988e9b9199659c7a998e9d919658965298419b3c97459352925f98449652965e955d987295859889975d9a7296869a899350934a953a9734943d944c9658953d964b99569355966a937e96819455986a947e9882914a90449033912d8f37953e9c409037973f9e40914f976294769779934f98629676997a8f448d3f892f8a2989328f2b92218b33922d96238f489758956c987091489958976c9a708c418a3d8430832a84328625851885338a27891a8e43984d97629a658f43994d98629c658a3e873b7f327e2c7f3481267f1a82348527831a8b3f973d98529c548d3f983e9a539e55873c843b7c347a307c367f297e1c7f378229821d893c912d973e9b3d8a3c932e99409d40853b823c793976357a3a7d2d7d207c3b802e8121873a8824922f942a883a8a259330972c833c803e7740743e78407a337b267a417d337e2784397f2589278b21853981258b278e21803d7e427649734977487739772d79497a3a7a2e8139772e81278120823a792e8326841f7e407d46775274557750754273377a50784275377d3b723b7a2c78257f3b743a7b2b7a247b447c4a795a775f7956734b6f447c57774c72447a3f70487334702f7b3f71487434722f79487b4e7c5e7b657b5a74556e527e5a7755705277456f556d40693e784570556d416a3f774e79527e5f7f657c5b745c6f5e7f5b785c715e744d6f6168526454754c706068536556745577567f5d81627c5b756270697f5b796173697156706c6568626e7355706b6669646f725d755c7e5c815f7a5b756672717d5b796675716f607076657c6584705f7075667d66846f6672637a5d7e5e775e746b73787a5e786b77786d6a6f80668c67936e69707f678b68926d716f6c76627a6173647172737e76647672777e6b756f8a6798689f6c746f8a6797689e6b7c6c77726a75676f6c6e797184726c737a768569816d9666a668ac6a806d9666a568ab688969836d73706f6a776b836e8b6d766f84738e688e6ba365b568ba688d6ba365b568ba6697669169816b7c668468906c9769846c90709a669c69b165c468c8679c6ab165c469c863a863a16691688c639566a06aa6669469a16ea963ac69bf65d368d664ac69c065d469d761b961b363a2659d61a663b167b863a566b26bbb61be68cf64e367e662bd68d064e468e7'},
['1_flash']={'',217,71.67,211,212,0.962,'9595948c947096679277928e96a09576968d9b9f959d93bf90e095e5979c96bf94e09ae59595948b957098679377928e95a19676948c96a0959c95bf92e097e5979c99bf97e09de49596958c97719a699477928e93a298779289909c959d98c093e098e5969d9ebd9adda0e29596958c98729c699577938e94a29a779489919d959d98c093e098e5969d9ebc9adca0e194929488966d9965937395899a9898739789999d949999bb95dc9ae195999eb79cd8a2dc9188907e9063925a8d6996739f7492699a7ba386928f9aaf98d09dd4938fa0a8a1c9a7cc8f7e8c76885c885186628e5793478b619764a15d91849ba09ac1a0c59284a390a8b0aeb18c76896f805a7e507f5f824a7f37835e8f5496458f7a9c919db2a2b5907ba275ad8eb38b8a6f856a7a5a77517a5e794872377e5e884f8c3d8c719d7ca19da69f8e729c5bac63b05b87698267755c7155755f73496b3b7a608350863d8a699c62a281a8818c699148a03ca23084647f6471606d5b72626f4c673f76627f5283408762944aa063a55f896286408f248d1a825f7d636f666a6370666d51644574677c557f43845c883a97479b3f865c7d3f7d1e78187f5c7b626f6e696f706c6b57614f746d7a597b46815779378a338b28835775416c2567267d5a7a6371776c7b71736a605f5d7574785e774b7d536d427a2c78217f546e485f375b3d7a597a63757c728475776a69606e797778617451795267546c35672d7b526950584a5553775979627b7d798779766d71647c7d77796472577453666662465c437753655854585262755a7861807881827c727075698581727964715d705667735d59565c7356615e50614f6c725c775f826f85787e6a72746f87826a796370636d5a697c596f5477705a5e654d694c74705f755f8264876a7d627472728582617863706b6b606a83598657916d605d704c784c836d63725f7f5a855c7a5b736e73817e597665727469676c895d995da56b675e804f8e509a6a686e617a537f517556706b717e795475677579676e6c8f60a862b2696e628e55a358ae686e6a657351784c6f566d6b6f7d735473687779657569975fb363bb687565975bb15ebb6575676b6d54724d6a59686e6b7e6d57706b777a647c659f5ebd62c4667c679f5ebc63c4637d6374685a6c53656064746883685f6e72757e628565a75ec663cc648568a761c567cb6089607f6465685d616b617f658d656a6b7c7388609066b15fd064d5629069b063ce69d45d945d8b617164685d775e8b63996176688870945d9c65bb5fda64df5f9c69b962d868dd'},
['1_flick']={'',217,92.77,256,217,0.9,'b77db671b64db941b356b373b98bb855b972be8ab787b5b3b1deb7e4ba86b8b3b6debee4b77eb672b84fbc43b557b674bb8cba56bb73c18bb788beb3b8dcbee4ba87c1b2bcdcc3e3b781b775b952bd46b55ab877be8dba59be76c58db78bc2b2bbdbc1e3ba8ac5b2bedac5e3b783b676b854bc48b55cb878bf8dba5bbe77c68db78cc3b3bcdcc2e4ba8cc6b2bfdbc6e4b787b57bb358b64bb160bb73c77db65fc173ce7eb890c6b3c3dec9e4ba90c9b3c5ddcde4b693b289aa6aa95da971b562bd50ad71bb63c653b99acab9cee3d5e4bb9acdb8d1e2d9e4b5a4b09da1879e7ca18ca06e9c55a68ca76ea555b9a8ccc2d8e7dee2bba8cec2dae6e3e3b4b5adb29ba896a09caa91948685a1ab97958d84b7b6cccbdde7e3debab6cfcbdfe6e7dfaec6a7c795cb8fc896ca86c378bf9bcb8cc480c0b2c3c8cfdce0e1d5b4c4cbd0dfe2e5d7a5b69fbc8fcc88ce8fc97fd072d894cb86d17ad9a8b1bfafd5b4d7a6abb1c2b2d8b7dcaa9a95959f89b983bf88b47bc571d68eb582c778d89b8db17dc672c6639e8eb480ca77cc688d848a9083b07eba81ab78c472db87ac7fc57adc8d7b9d5caf41ab338f7ba15fb447b3387e7d7e8a7cad78b97aa775c473de7fa87dc57cdf7c7484498e2287187f74894b9426901a707f718b74ae72bb71a872c574df77a879c67ce06c76684a661f5d1c6f766c496c1e661a618865926cb26cc069ac6dc873df6fad75c87cdf5c814b623e4036455f81505f443c3d3f5497599e65b867c560b269cb71de67b270cb79df4d93368f22821c8e51933a8b257d2188489e4ea05eb162bc58ac63c16dd15fac6ac175d1419e2eb619c218d1449d30b41bc11ccf3e894487568b5c9250885b9b66a75688639b6fa9388d2fb720d623e33b8c32b624d628e3387f3d784e6f5571486f53805e8b4e6e5b80678d338635b32cda32e4358538b230da37e43580397647604e5d40644b755680466253755f8232893bb237dc3de334883eb13adb42e3348236753e56434e395d41734b823e5b48735383338c3fb239dc3fe3358b42b13ddb44e33482347538533c48345b39764189395a3f754889348c3fb338db3ee4368b42b23bdb42e33482337536533a47325b36773d8c375a3c76448c348b3fb337db3de4368b42b23adb41e33481337536523a47325a35773c8d37593c76438c348b3fb337db3de4368b42b23adb41e33480337436513945325935763c8c37583b75438b348a3eb237db3ce3368a41b23ada41e3347e3371344e3842315733733a8a36553973408934873ab334dc3ae436873db238dc3fe4'},
['1_flyroll']={'',208,85.18,4,202,0.842,'197c187118501a45155815731b891a571a722088198517ae13d519da1b841aae18d51fda197c187019501c4516571b7023821b5720702982198518ae14d51ada1b841bae17d41eda197c19711c511f46185823672e6f1d572967356f18851aaf14d419da1b851bae14d31bd91a7d1a711f5224491b58285c345a20572f5b3c5819861baf12d217d91b851baf0fd016d7227323682b4b30432650334a3d412b4f3a49453f207c22a516c51ace237b21a513c118cb2a682c5e36433b3c31473d3d462f3646443c4e2e2871279b18b61cc22a71269916b11abd335e3654413d47373c4048355026413f4e33592530672a8f1aa61cb332662b8d19a01bad3b573f4e4c395236473c52315b234b3b59306422375f2d831b951ba33a5e2f811c901d9e4350484856375c3551395d3067245638642f6f233f5731761e831d914257337520801f8e4c4a5143603566355a37673071265f366e307a264751366a227320804a50396a2572247f5446594069346f34633570317b286934773083284f4c3d6028662673524b3f602b662a735c42623c723278336c337931842a713280318d2b58484458305d2d6a5a474759325d316a653f6a3a7a318133753282338d2e7a318933962f60454c533756346362444e533a5638636d3e7339833189337d328a369534833091369e35684354503f523c5f6b42564f4252405e763d7b388b3192338631923b9d3a8b309939a63b70425c504853455f73415f504b52485e7e3d833893309a328e31993fa4419330a03cad3f79426758525a4f667b426958555a5366863e8b389b2fa23095309f41aa459b2ea73eb4428244746560675d7484447866646862758f419339a32da92d9d2ea542b047a22dae3eba438a47867071736e808d478b707774758197449b3caa2cb02aa42eab43b647a92db43fc143934b9774837b8088964b9d71897a88879f48a33fb02cb729aa2fb244bc48b02ebb40c7449c50a477918290909f50ab71987f988da84dab43b72dbd28b131b846c349b630c141ce45a556ae7b9c8e9d9ca755b576a38aa698b053b249bc2fc229b734bf48ca4cbc33c844d547ae5cb683a69da9a9b05cbb7fad9ab1a6b95bba50c234c72cbd3ac64cd051c238cf48dc4ab764bc8cb0acb4b6b963c18ab6aabbb4c165c259c83ccd33c442cd55d75ac941d64fe251c06ec596bbb9c0c0c26dc994c0b7c6bfc971ca65cf47d43ecb4ed460de67d04cdc5ae95ec97ad0a1c7c4cccacb79d49fcbc2d2c8d27dd271d652db49d259da6de577d758e368f06ed186dbabd2ced8d4d385dfa9d6ccddd2'},
['1_frog']={'',217,82.48,104,211,1.006,'5c895b7e5b5f5d53586659805e955d655d7f62945c915ab957df5ce45e915db95bdf62e45c895b7e5c5e5e53596658805c965d655c7f5f955c915cb959df5fe45e9161b95edf65e45c895b7e5c5f5f545a6659815c975d665a7f5b965c9260b95ddf62e45e9166b764dd6be25c8b5b805c605f565a685c8261965c675a815c985c9362b960df65e45f9369b667dc6ee15d885c7d5b5e5e535a6563796d865b655d7f63945d9166b566db6cdf60906db06dd674da617c5e715b535c475b59695a74555b5b646f6e7c62836fa271c877cb6583759979be81c0646e6165594a583e5a4e633b68275a52685a73586675778a7baf81b269747d7585978d966865635e5749553e594a5930561a5a51674b703d6b697f6f829488976d697d518a6e916a6b5d665a574c5343584c523449245b54654468316f5e814d87728d73715e7638864e8d476f5669575954544e5a52503e44375e596345603672537b30874f8d4c74546d2f8039852f72506d555e5c585a5e59524b454b6460644c5e44754a70238136862f774b66357a2f7d23764b725365645f65646057564b5c6b6467536054774368287c2a7e1e7a446542752d7520794877526d69676e6c645e5f546a73676c5a6562793f6535772677187c3f694f732e71237d457c50756c7173756667665e757b6872606d6d7b3c67457428701c7e3d6f5873336f2a8044824f7f6d7b777e67706b697c83677a6676777d3c6d5472306c27803c775f74396f358444874d896c877787657a6e76818c66836b827e803d7660733b6c37833d7f657742714187458c4c936794739060856e838295608e6d90818241806876476e48854087687a4c744f8b47914a9d5da06798578f6a907e9e57996b9e7e8546896e7a54735988468e6c7e56795c8f4a9449a44ea9559e4c98629b74a34ba363aa74894d90737f61796a8c4d937282617d69924f9749a641ac43a0419d59a16aa641a959b2698e55967a83727f7d905497798470817a9655994ca639ac36a03c9f53a364a53cac53b562925d9b8287888696945b9a8287878693995b9b51a437a9319f3c9f53a364a43cac52b66097649e8b8ea190ae99639e8a8ea090ac9d649d59a33ca8339f429f58a368a441ac56b6639c6da19397b49bbd9d6ca39399b39ebda06ea063a445a83ca04ca162a572a54bad5fb76ca077a79da0c1a5c8a277aa9ca3c0a9c6a47ca371a752aa49a359a470a880a858af6db97aa485ada8a6cdacd2a684b0a7aacbb1d0a789a77eaa5fad56a667a77dab8eab65b17bbb89a792b2b4abd8b0dea991b5b2aed6b5dc'},
['1_front']={'',217,84.21,101,209,0.87,'5b875a7c5a5c5d505763587e5d945c635c7d62935b9059b856df5be45d8f5cb85adf61e45b875a7c5b5c5d515863567e5a955c635b7d5f945b905db85adf5fe45d8f60b85edf65e45b895a7e5c5e5f545866558156985d655a7f5c965b9263b85fdf65e45d9266b762de69e35b8a5a7f5c5f5f545866568157985e655d805f975c9364b860df66e45d9267b763dd6ae35c845c795e59624f5a605c7b608f605f637a698f5c8d63b45fda65e05d8c65b362d968df5f785f6c644e68455f54666a6f7865546e6a78785e8164a95ece64d6608066a760cd67d4616e63636b477040664c705c7a636c4c775c83646077659f5cc361cc6176679e5fc164cb6465675b734579416d487758825f73487e598a5f616e669659b55dc0636c68945cb360bf675d6b567a498149744a7b61856d7a4a82618c6d6364668c55a156af6563688b58a059ad69566f537f5485597952796d7e827f52806c8581645a678353875094675a6982558654926c5172528060846a7b5c72717087805c797076876651677a556a4f7369506a79576953726f4c74527e6a7f767a646c6b667a7f64746b6b7a694967725a5353576c4969715d535755714875517a6f797b7768696362697d68726366696d4366695f4458426f43686962445c42744676517670737b7469685c625a7a6a715c665a703e646064395d34733f67606739623377457750726e6e7671676855634f77687156674f743c64576a316428773c67576d3269287a4578506e68696e6f63694d65437465724e6943793c654c702b6c207b3c684c732c71207c45794f6b5f65616c5d6b456936715e73466d367d3d683e7827761a7f3e6a3e7b287b1b7f477a4d6a5464516c546f3c70297055773e742a81416f2d822683188442712e8526881a824b7c4c6c4767406d4976377b23714b7c38802485477d22902c942287487f23922d9823844f7f4c713c6d3371417d378728754283388c29884f8e299e42a33c8a4f9129a042a73c8754824e7736762a773c853c90367b3d8a3d96358a589c45a667ac658c579f44a966b0648a5a86527f357f297e3c8a469647823c90459c448c61a06aa68fac908e60a368a88db08e8c638a588639882d85418e5198598841954ea1528e6a9d86a0ada6af906aa184a3aaabad8f708d668c468e3a8a4d91619a6c8e4d995da56390789c9a9cc1a1c69278a0989fbfa7c4927b9070915094458e58946d9c7a92579d69a97192849ea59ccca1d19583a2a39fcaa6cf9487937b955c98519263967a9e889662a076ac80958fa1b09dd7a3dc978fa5aea1d4a8da'},
['1_front540']={'',217,64.55,38,210,1.209,'359d3595357c36733282339637a7368136963aa635a434c331e135e537a436c335e13ae5359e3595357c37743382329733a93682359637a735a437c335e139e537a43ac338e03de535a13598378039783485309930ab3785339733a935a73cc438e13ce537a73fc33be041e4379e3795397d3c753783339632a83982359535a736a43cc138de3ce339a440c03cdd41e23d923d894072436a3e773e8c419d4076418a459b3d9940b73bd43fd93f9943b73fd444d94489458049694d62466e4e7c5585496d527a5b81438f43af3dca40d0469046af41cb45d14b814d795364575e4f67596a616753675f696866498745a63dbf3fc64c8849a741c044c9527a55735d61615d5861615f69585e65696573604f7f469a3bae3bb652814a9d3fb241bc59745c6e67626c60625e6b5b72536969736e7c6c557647893a97389e587c4b903d9e3ea9606f646c716775686d5e755d7e547171787c817e5b6c4b753c79397d5d764d7f3e843c8d676a6b6b786f7c7276628064895f757a7886808e6364535f435a40596370526c43663f6c6d67716b7d77807c7e6a876f9072778076867d926c5e5e4e503f4e3969695a5a4d4b484b7464776b7f7e838583748c7892837882777d7b89755b6a43602d60247063654a5b3458307b637c6b8083838a847b8e7d928d7a817c73807b7d5b773d7023731a785e73406c256d1e8262816b8083818c817d8c7d8e8d7e7f826e8a73845b843c821e8718825c823d811f851a89628669807f7f887f758872887f837e897093758a5b913f95239a1f8c5f924397289d2690638c6882777f7d816988608564877d9077987b915b9d48a835ac309465a052ab3fb04097659267866c826d875f8f528b4a8a77947b9b7b995ea958b754ba4d9b6aaa65b861bd619d6899678d608a5b8f59994f993e906b9977a174a164b16bbe76c36fa16eb175be80c37fa46ca1689857964f9858a256a7479a60a36eac6ca76cb57cbf91c48da872b681c096c594ab71a96aa555a54ba159a461a85caa5bb368bc69ab74b489b8a4bba3af76b98abda5c2a5b276b26fb257b24eab5da56aa16eb95cbe69c36daf7cb094b0b2aeb3b67cb793b7b1bab3b980ba77ba5fb956b565ad74a57cc064c071bf77b586b0a1afbfaac2bb86b59fb4bdb3c1c08ac181c169bf60c06fba7eb387c36ebe7bb881bd90b4aab6c8b1ccbf90b5a8b7c6b2cac795c78cc674c46cc87ac58ac094c679bf87b68ec69bbbb3bfd0bbd4c59bb9b1bdceb8d2cd9dce95cd7dca74cf82cd94c89fcc82c591bd9acda4c3bdc8d9c3ddcca4c1bbc5d7bfdc'},
['1_fullback']={'',217,60.09,213,211,1.397,'92a2919a9183937b8f898f9c93ab9288929b96ab92a990c68ee192e593a892c591e196e592a2919a9184937c8f898f9c92ac9288929c95ab92a993c690e195e593a895c593e198e592a4919c9185927d8f8b919d94ac928a949d98ac92aa96c694e198e594aa99c597e19ce491a5909e8e87907f8d8c94999ba1908c97999fa192ab98c598e19ce494ab9bc49be0a0e38f9d8d968881887887879086967f8a8495839d7c90a399ba9dd5a0d793a19cb8a0d3a5d38c8c898780787e707f808476856984778a698d598e929aa4a4b9a6b9918c9d9ea7b3acb08a7b86797a7476707b7f7d7978727d6c7f5e7b518c819c88aa90ac918e769d7dab86ae80877083727779737a7c8381837d87786c7a6674648b749a6da865ac6889699961a759a9558467816c797c76827e80877c898877717e6c7e74896794539e3fa341855f914b9a379d34825e80667d7b7e837f7a866d8e777c7285668c6e845b8a418c2791268357883d8a238f1e7f58805f837286797f748066886b85688759905d7e567c3d77257923804f7e37791f7d187c537f5787638b68826a7d64826c8956864e8c53795570476638653a7d4b743d692e6a2a7a4f7d4e884f8d5183577d5f826b8845824a885376546c5b5e595d61784b6e51604f6051774c7a47833c883a80437e5584608238804888527553716c64796583764e72676573667b744b75437a2f7d2977357b46844b79317e42874674527d6a7683798b75507e6877817a88724b70456c2f6d266b34743b7d366e34783a80357350824c8567896a7550834b86668b696f4d6b4b61405e3961446a3b6f2e64446e3b722e724d74318041843c734e75318141863d6c5069555e5c5a5b5f5b6149613b625c664a633c6e4c613b6f34702b704c633d7135722c6a556a5d65716277656d5f5e5a57686e645f5d58684f5b5a60415d396a4f5d5b6241603a675b6a607074707c6d6e636d5c72716f686e607363585d72575a525b66576072595a555a646269617466786b70646870647f73646d72698160646282547a51826263648056795481626b65656f5b745a6a5c686e697f6f5d6e7070805f71638d569857a2616f658b589759a05f75616e675b6b57635f6471687e675f6c70727d5e7c63985aad5db55f7b64975bad5fb45c835d7b6165645f5e6a607a65856169687870815c8962a45bbd5fc35d8964a35dbd62c25a925a8a5d745f6d5a795d8861915d7864856c8c5a9861b25ccc5fd05b9863b15ecb63cf57a2579a59845c7d568959985fa15a886195699b57a85fc15adb5edf59a862bf5dd962dd'},
['1_gainer']={'',217,74.29,102,213,0.967,'58925788576c59625573558a599d5972598a5e9c589a56be53e058e55a9a59be57e05de458925788586c5a625573558a589e59725789599d589a58be56e05be55a995dbd5bdf61e458935789586d5b635673568b589f59725387529c589a5bbe59e05ee55a9a62bb60dd66e25894578a586e5b645674588c5d9f58745389529e589b5dbe5ce060e55a9b64ba63dc69e159925888576c5a6257725e8567915772578a5a9e599961ba63dc68df5c9967b668d86edc5c855a7c57615856576663676e6357685e7c67895d8c69a86fc974c9608c6ea174c17bc160785c705558554d565b5f4a6538565f63686e68617e70937aaf80ac647e7681829a8895636f5f695455524c5557583f582a565d635a6d506573777d8593898d67737762886f8d67666761645457514f5557553f522b585e6352694269697b618b6f8f676b69744a864e894369616461565c5156565b5642532e5a626350663c6c5f79458a4a8d406e606d3c7f39822e6c5b675f596354605a605a4858345f666552643d6f577033822f83247158663a78317a266f576c5e5f6a596a5f665f4e5e3a656b67546341715068317824781873516241723173257353705c666f6173666b635361406b6e6b586448734c633a71256f19754c624c6f346e297651755b6e7369796d6e67586348726f6f5c6750754962486c2c6921774a66576e396c2f7950795a7675727d756f6c5d65527a7074606b59774966576b36662e79496b606f3f6b377c507e597f757d7f7d6e72636a5e826f7a647062794a6c656c43663e7b4a726970476b427f5183588872887d866b7967716a8a6c8168776b7b4d756f6e4f684e7d4d797072516c5082548757926a94748d65816a7a739265886a7f747d527d76715d6a6180528076735e6e6186578b57985f9d66935b89698379985b8f6a897a8159847c746e6f768358857c756f7177895b8d579c52a15496518f668d7a9b529667947c85618b837982768d875f89837783768e8c618f599b49a147964c926393779b4c9b649e7889688f8a7f977fa38b678d8b7d997ea48f68915e99479e42944c936396769a4c9e62a4748e70929386ab89b68f6f929386ac89b692709366984b9c4494519467987899519f65a7749278969b8eba92c29377979a8fba95c1967a966f99549d4c955b96709a7f9a5aa16daa7a95819aa495c59acb97819da398c49eca9986987c9c619f589867997c9e8b9c66a379ac85998ea0af9bd0a0d59b8da3ad9ecea4d39c929b889e6da2649b739d89a1989f72a686ae939c9aa4ba9fdba4e09e9aa8b9a2d9a8de'},
['1_gainerfull']={'',217,66.12,107,212,1.05,'579c5793577a59715480559459a5587f58945da558a256c253e057e559a258c257e05ce5579b5793577a5a71557f559557a6597f569358a557a258c255e059e559a25cc259e05fe4579c5793597b5c735781559656a85a80549151a257a35ac356e05be559a360c05dde62e2579d57945a7b5d745881569657a85a80549252a357a45ac357e15be559a361c05dde63e2599958915a785d70597e5a935ea35a7c5a915ea258a05dbf5bdd60e15aa062bd60db66df5c905a87596e5b655974608369895a74637d6d805c9764b266d06bd25e9668b06ace70d05f865c7e5767575e576c626e6a67596c63636a575f8c6ba272be76be638b6f9d77b87db6627f5f795666545c566b5f666357596960586347638471947bab7fa96781758c81a0869b657861745666535e566d5e685e5a5b6661546141677d7686839785946a78797d878c8b856872647058685462587160715e655d63625361416a78797a88848a826d6f7c708b7a8e736c6e676e5a6c55695c77657961735e62645560466e737d718d738e736f677e658e6790606f6a6a6c5d725873627d6c7d697f5f6465596052736f81679160936271627f5a8f53904d72676e6c637a5f7f6a81747b7584616c676063637769845b9249954c735f80518d3f8f3c7565726c6b81698a71817a74807e67776d686e717a63864d8e339434755e81498a2f8c2d7864776d7585768e78817c6e8674727e776c7e747b5f834285248b21785d81428423881f7b647c6d7f85838c7d827c6f856f7f7d81688b697b5f7d3f78237c1d7c5c7f3d7a207f187f65816c897f8d8583827d7583768a748960915b7b6376496c326d2e7f5b7a42702a73218267856b9177957b8a80817d838491698d5b92587d69725c654d634f815e76516942693d8569896a966e9b7191778780888f95618f5d9160816f7472646e63768364766767646664886d8c6a99659e66956c8d7d8e90975e9164936d857479866a8d6a98866c7b7f6b866b8c8b728e6b995e9e5d956391769287985d966c99798979819474a576b08975839175a177aa8e77906f995c9d57946092739481985f9a709f7e8d7e8a9e7fb582be8e7d8c9c81b485bc927d9275985e9c5894639375968298639d74a480918591a58ac08ec7928493a48cbf91c69585957c99659c5d956a967b99889969a079a883948c97ac92c996ce968c9aab95c89acd989098879b6f9e6798759a869e929c74a383ab8c98979eb598d29dd69997a1b39bd0a1d59b9b9b929e7aa1729b7f9d91a19d9e7fa58eae989ba2a3be9ddba2e09da2a6bda0d9a6de'},
['1_handstand']={'',217,91.52,174,217,2.283,'887f877287508943845884758a8d895789748f8b888886b482de88e48a8889b487de8fe4887e88718b4f8f4487578d7294878c5693719c85878785b481dd87e48a878cb389dd90e4887e8a729354984c8e5a9b67a76e9358a263af68868782b37adb80e4888791b08cd993e188828b789964a0619466a266ae629965a963b65c848b7bb46dd571e1878b91b388d98ee38482897c9a73a1759473a27bae7f9a72a979b77c7f896ea85abb5bca818886b47bd880e37e878486958b9b92908896a29eb796879da2a5b7778a61954b9248a07a8a77b669d76de37f92859694a898b38fa38cc190d995a393c096d978916283516b4a747b916db45ac95dd88389889192ad94ba8ea78cc58edf94a792c593df7d846f60663a5e3c80836a8a5485529288818b8c91ad90bb8ea88cc58edf93a892c593df847a7f4e7e247620877a746064425e488b7f8e8b90ad8eba8da88cc58edf93a892c593df8877874a8920811b8b76804f792772278d7f8f8b90ad8dba8da88cc68edf93a892c693df8a768949891f811a8d758a49881f811b8e7e8f8b8fad8dba8da88cc68edf93a892c693df8b758a498a1e821a8e758d498d1e87198e7e8f8b8fad8dba8da88cc68edf93a892c693df8b758b498b1e831a8e758e498e1e88198f7e908b8fad8dba8da88cc68edf93a892c693df8c758c498d1e85198f758e488f1e89198f7e908b8fad8dba8da88cc68edf93a892c693df8c758c498e1e86198f758f488f1e89198f7e908b8fad8dba8da88cc68edf93a892c693df8c758d498f1e87198f758f48901e8a188e7e8f8b8fad8dba8da88cc68edf93a892c693df8c758d498f1f87198f758d498d1e87198d7f8f8b90ad8dba8da88cc58edf93a892c593df8a768a498d1f85198d76874b82217c1f8a808d8b90ad8fba8da88cc58edf93a892c593df8678844b84217c1c89777b556f3169338585898e92ad92ba8ea78cc48ede94a792c493de7f7f735a6c316332827f6c78586753727f91859394a498af8fa08dbd92d595a094bd98d57890628a4f74487e7b8f6db35ac85cd67f83857f967d9d82907c9894a1a6967b9f94a8a7798866a250a64eb57c877eb474d97ae485828a799968a067936a9e7ca9829869a67ab381818b77b365cb67d9848a8db383d989e3887f8a7395599c53905e9775a280955da072ad7c858883b576d87ae3888892b086d48ce0887d8971905195488b588f74968790579772a084878786b37edb84e4898690b186d78ce2887d88718b4f8e43875788748d8b8c568e73948a878785b380dd86e48a878ab385dc8ce4'},
['1_inside']={'ledge',140,47.92,219,218,0.985,'815e81588146813f7c4a7a597b66864a885989657f637d7a7c907c938463857a85908893815e8158814682407c4a7a597a66864a885989667f637e7a7d907c938463857a8590879381588152814082397c447952786086448752885f7e5d7e727e887d8b835d84728488868b80508049813782317c3b79497656863b874a89577e547e697d7f7c8283558369827f848280478040812e83287c31783f7549863389428c4c7d4b7c607a767978824c81617f76817a7f3f8039832885227e2979337639872e8c38903d7c427955766a746d81457e597a6d7c727f3980348524881f80237b277827892c8e3194327b3b774a715d6e5f80407a52746375697e35813088248b2183207e207c1c8a2d903296337b35763f6d4d6b4f7e3c77496f566e5d7e32812f89278d258520811d80188a318e38943c7a3077346d3d6a3d7d38763f6c476a4d7d30802f8a2d8d2c8724831f831b89378a3e8c427a2c7a2c6f2f6c2d7b3579366e396b3d7d2f803089348c36882a85238321863d844084417b297e2a732571217a337c33712e6e307c2f7f33873c8a3f88328529832783437e417e3c7c29812c7721761b79317e35742971297c317e3683448548863b8530822d7e477a417b397c2a81317a207a1b78307d38762774247b347c3a7f4a804f834484388233794a77407a387d2e81387d237e1e78317c3b782776237b387a3e7a4f7a547f4c8342813a754b743f79397e337f3e8029822478337a3e7a297a237a3d7843755174567a537f4b8041714a733e783a7e3b7d448331862e7936793f7e2d7e277a43774770516e5474577b527f4a6e47733e793c7d447d48863c893c7a3c7a408334842f794b764c6d4f6b50705877597c556e4575407b417c4f7e4f894b8c4d7b457d4589418b3d795375526d4e6a4c6d58735f79626f4577447d477b597f5a8a5f8c637c5082518d579055785d75596e4f6c4b6d597065736d73497a4c804f7964806a89788a7c7c5c84648c7190717868766371546f4f6d5d6d6b6d7576527d57835b776f7e7d848f85937b6a8278888b8b8c7775766f735e72586f656c736a7d785e7f66856b767b7b8e7ea37ea77b78808b839f86a27783767c746b746570706c7e69887a6d8076867c7588789d79b379b67a867d9b7fb181b37693768c757a757470806c8d69967a7d8088858f749876ad77c276c679977bab7cc07fc476a4759e758c758670916c9e69a87a8f7f9a84a273a975bd75d275d678a87bbb7bd17dd475b575ae759d759770a16caf6ab97aa07eac83b573ba74ce74e373e778b97acd7ae27ce5'},
['1_inward']={'ledge',141,48.52,242,218,1.005,'9d5e9d589d459e3f9b4a9b599e669e499e59a1659d639c7b9a919d949f639e7b9d91a1949d5f9d589d469e3f9b4a9a5a9c679e4a9d59a0669e649f7b9e91a1949f63a17ba091a4949b599a539a409b3a9845965496629b449a549c619c5ea271a288a58b9d5ea372a288a68b9851974b96399732943e934d945a983d984c9b599956a267a27ea5819a56a268a27fa68295479441942f952892339442974d953299419e4b964c9e5f9e75a178974c9e5f9e76a279933d92369424951e912896329c3695289b32a23693429858936d967293429858936d9772903791309520981b922399279f2595239d29a4278f3c8f54855f8567903b8f53855e86668d328f2d9620991d932299269f2296229e28a5258b37874d7b4c79538c36874c7c4b7a518a2f8d2b952399229224982d9e2d95239b2ea330883383487840754689328347793f7644872d8a2a9428972a90279236973e932796369b3f842f8146773d7342862f8245783b7540852c882b912f94338e2d8a3b8b49912d8e3b8e48812d8045763a723e832d80447738743c822c852d8d378f3d8a34833d7f488d34873c82467e2c7c4374347038802b7d43753471367f2d823187408747853c7c3d7641883c803d79417c2b7842722e6d2f7d2b7941732e6f2e7c307e367f477e4e7e43763d703b81437a3e733b7a2c723f71286c267b2c733e71286e2679347a3b774b74517648713c6c357948743d6f35782f6d3970246d1e792f6e3971236f1e7639753f6f4c6b4f6f4a6d3b6b2f724a703b6d2f76346a327222701a78346c327220711974407144684a654a694a6b3a6c2d6c4a6e3b6e2e743b6b2d7522741a763c6c2d7620761871476e4964486145654a6a3d6d31684a6d3e703272456f2e7a287a217445702e7b277c1f6e506b5062496044624b69436e3a654c6c44713b704f73397f39803271507539813883316b5a6858614d5f476150684c6e4563516b4d72466d5b754a8052834c6e5b774b8253854d686666625f545e4d5f5767576d5262586a5971556a68755e7e6d81696b68775f7f6f836b6672636d5f5d5e565e6165646c6160626867706667767376788a7c88687574777a8b7e8a6381617b5e6a5f635e6e64746a75606e66776d7b64856e9171a774a865856f9272a876a960945f8e5e7b5f755d806288678b5f7f648b6b91619869a969c06dc262986aab6ac16ec45da45c9e5d8c5e855b905f9a659f5d90629c68a35ea966bb64d167d45fa966bc65d269d55ab75ab05b9e5c9859a25dae62b35ba25faf65b75bbb63cc60e263e55cbb64ce61e365e7'},
['1_layout']={'',217,66.57,119,212,0.962,'5e9b5e925e7960705b7f5c9460a55f7e5f9364a45fa25dc25ae05fe560a25fc25ee063e55e9b5e925e7961705c7f5a945da65f7e5e9361a55fa260c25de062e560a262c260e066e55e9d5e94607b62735d81599559a860805d945ea75ea464c260e065e560a466c263e068e55e9d5e94617b63735e815b965ba861805e955fa75ea464c260e064e560a466c262e068e56097608e6376666e607c619164a2637a648f69a05f9e62be5edc62e1619e65be60db66e1638e6385686d6b6665726c83738d67716f807889619462b55cd15fd8649565b55fd163d86685677d6e6772616b6b75727e746d69796f836e648c61ac59c65bce668c64ac5bc75fcf697e6b767463795f71677b69846774657f66896266845fa154b756c1698462a257b859c26c7770717a637f617766806a896a7a6486679066697d5d934fa34fad6b7c5f9452a453ae6f72746e806785687c6884718c7780678b7094746b755c824c884b936d755e834f894e94726d776c846e8972806d867c8c87846c8c7b95866e6e5d6f4d6b4a74706e5f70506c4d7576697a6b86758a7c82738386859586728a858f957168615d534e4e547368635d554f515579667d6b867c898583787e8a7b9a8778858a859a7563684d5e36583877636a4e60375b397c647f6c8582868b827d7885708f867d80857b8e785f71426c2466237b5f73426e2569247f63806c8285818e807f767a6c7884807e7a78777d5d7c3c7d1e78187f5d7e3d7f1e7b188263826c7e857b8c7d7f776f716381807f707d64815c873e8f238b1a835c8a3e91238e1a8564836c7a7f76837b7b7b697a5a7e7c836a855b865e92479f349d2a885e9448a135a12b8966856a7874747579727f66825a7d7386678c5b8a619a56aa50aa458c629c57ac51ae478c6987697a6876637b698364895e7f698a64935e8e679f68ae6fb1669068a169b070b4688f6c8a697f5d7c55806188648f6383608f629861926da179ae8bb285936ea379b08bb58692718e6b8657854e865d8d6594678a5c94639e669474a286aba0b09d9675a487ada0b39e9576926f8e578e4e8c5e93699a6d905c9a67a46c977ba392a8afadaf987ca492a9afafb0987e9675945d955392639970a0759662a06ea9749a84a49ea5bcabbf9b84a59ea7bcadbf9b899a809a679b5e976d9e7ba5809b6ca47aae809c8fa5aaa5c9aacd9e8fa7aaa7c9accd9f929e8a9e71a0689c77a285aa8b9f76a884b18b9f99a9b3a7d2abd6a199aab3a8d2aed6a29ca193a27aa5729f80a690ad98a380ab8fb497a2a3acbda9dbaddfa4a3aebdaadbb0df'},
['1_monkey']={'rail',217,83.15,226,210,0.787,'4488437d435d45524065407f45954464457e4a94449142b93edf44e4469045b943df4ae44488437d445d47534165427f47954564447e4894449144b940df45e4469049b846df4de44488437d465e49544265448049954764457e4895439146b941df46e445914cb748dd4fe2477e47734b544f4b485b4b7550894c5a4c75508b478749af43d448da498651ac4cd152d74c714d66534957404e4f53675a79534e56685c7d4b7a4ca344c548cd4d7a54a04dc453cc5169535e5a425f3b56485c5f646f5a476060687250724f9b43b947c4527255994bba50c45668595e6244673e5d49645f6c6f6248695f72705471519941b143bd5670569948b24bbe5b6c5f636a4c704865516c677478695071667a775975539c41ab40b85b74579c45ac46b96172646a715777546c5a72717a837059787080825d7a55a042a640b45f7959a045a745b466746a6c785c7e5b725f78777f8a775e7d768589627b59a046a142ae647a5da049a247ae6b706f697e5c845c785e7b78828c7d5d8177878c6677609e4c9c49a86976639d4f9c4da86f6c7466835b8a5b7d5c7c77828c825b8376878c6b736a9b569a52a66d726c9a589a56a5746a7964895a8f5b825b7f75828c875a8675878c7070759761975da3726f7797639861a379697e628d58945987598273828a8c5889728889756f80916d8f699b776e83906f906d9c7e64835d915098508b52856b838290518c6a89817a6b8c817881758e7d6b8e817a82798e835b875295429b408f45875c847294438e5b8c718062946b817780848262966b84778484884f8b4597319d2e9135894b85609634914a8e5f85579a5c8a738b8087579c5c8c738e808d468f3c99249f1f94298b3e87539928933d91528a4f9f57927394808d4fa156957498809144933a9b1fa11896258f3b8b509b24973a964f904da45898779b83924da6589c79a1849648973d9e21a3199927933e91549e269b3d9c539551a7639c829f8d9750a963a186a7909a4e9b43a126a51d9c2c9845975aa12ba144a3599957a9739d93a19d9c57aa73a497aaa09f569f4ba42da823a0349d4c9e61a432a64bab5f9e5fa8829fa5a3aea05eab81a6a6acaea35fa454a735ab2ca43ca255a469a83bac54b267a368a98ea3b3a8baa567ad8da9b2afb9a86aa85fac40af36a847a660a974ac46b15eb870a873ae9aa8bfaec5aa72b298adbdb4c3ad77ad6cb04db443ac54ab6dae81b153b56bbd7dad7fb4a6aecbb4d1af7fb8a4b3c9bacfb284b179b45ab850b161b07ab38fb560b979c18bb28db9b3b4d8baddb48cbdb1b8d6bfdc'},
['1_monkeygainer']={'rail',217,55.34,181,210,1.044,'3ea83ea03e8b3f843c903ca240b03f903fa143af3fad3dc83be13fe540ad3fc83ee143e53ea83ea03e8b40843c903ca23fb13f903ea13fb03fad3fc83de241e540ad42c841e145e53ea83ea0408c43853e903da23eb141903d9f3cae3eae40c83ce140e540ad44c741e046e4439c449549834c7d4687449844a74986449441a242a241bd3bd33ed943a247bc41d345d84a934c8d547f587c50824e934ea2548150904e9f489944b33ac33ccb49984ab340c543cc5093548e5d866285598759995ba85d865c985da74e9749b13cb53cbe4f964eb141b741c05591598d6388678a5f89619a64a96388649a67a952954dae42a140aa549450ae45a243aa5a945d8f68896c8a638a649c67aa6789689b6baa57984eac4b93479959974fa94f914c935e9761926a876e866689659b68aa6988699a6baa5c9c4e9a5b95588d5d9c55875d9b61966192628b687a6c76657d668f689e687d688f6a9e5f9852935e9c5f936197677f6498689e657f64786463665b626768756e7e656769786d8565856c9c60935e9c67857174778b7c8b6a64675f614e6046605268506f4b63526c59745b6c687a6b7b847f856d687754835d875770516c4f62485f426249683d6d31664a6e42743772517f468a548e50745175368233842b7649724b674d634b684d6c3e6f306b4e703f713077467c2c892e8b26794671317d277e1e7a47784d6f586b596f56704471357357744571387b42732c80217f187d43703b7a2b7a237f487e4f78607564785d754c723f7c5e7a4e74457f42713d7a2977218143734a7a34782c844b85528366806d82627b55764d856281577a52824576517938753284457a577c3e7939894e8c558e698d718c64835e7d5d9064895e815f864a7f617d477845884a83637f4a7c488f54925799679a6f96638c65876b9a6392658b6d8b52896c81587c5a8d528b6c83597f5b945a985aa261a5679e5f96699376a25e9c699877905b9276866b8272925b9376866c84729a629d5fa75bac5ca35b9e6a9d7aa75aa46ba57a966699818b828a8a986699808b828b8b9f6ca266aa5aae58a65ca46da57baa5bab6caf7a9d719e8c939893a09e709f8b939895a0a577a670ac5eb05aa962a873ab7fac61b071b57ca37ca5979cab9fb2a57ca6979eaba1b2aa84ab7caf69b263ac6dad7db088af6db47bbb84aa8aada4a7bbaac0ab89afa3a9baadbfb094b08cb378b672b07db28cb596b37cb989c091b099b5b2b0cab3ceb199b7b1b2c9b7cdb5a5b59db889ba82b58eb79dbba7b88dbe9ac5a2b5aabcc2b7dabbdeb7aabec1bad9bedc'},
['1_overbah']={'',217,82.52,207,211,1.006,'9789967e965e99539466948099959865987f9e94979195b992df97e49a9198b996df9de49789967e975f9a549466928095979865977f9b9697929ab996df9ce49a919cb99adfa0e4978c968198629b5795699083909a9968958296999795a0b99cdea1e49a94a2b99edfa5e4978c968198629c5896699283929a9969958295999795a0b89ddea2e39a94a2b99edfa5e49685967a985b9c519663977d9b929861967c9992958e9cb399d99edf998e9fb49bd9a2e09378936d984f9c4695569d6ba77998559a6fa083928197a892cd97d4958199a894cd9ad4906e926399489f41964ea15cad60994ca064a9748e77929e8ac18ec99177959e8dc192ca8d65905b9c46a242974aa257ae5a9b48a35fad6c8a6d8d9481b284bd8c6d909484b389be8a5d8e569d4ba44b984c9f61aa6c9c4ba164aa758563888b779e77ab88638c8a7b9e7dac87568c539c56a25c9654956e9a839c539a6c9d82815983816f806c8c845888807483728f8450895297639a6d925e87718487975e8f6e8b847e4f7d786d626668814f847771676d6f814b85528e6b8f778a647c6974758f6585687d767b47766e6d4c654d7e477e6f71536b567d478151846f837a826774606c6287687e61746679416f646c3e653a7c4177696f4669457a457c507b6e787979676e5867547e68785b6f5b773d685a6c34662d7a3d71616e3c68377744774f716b6c73716568516348766673546a51753b634f6c2d6723783b6a596d34692c7444724e6865626a69616349603c6d626d4d6546743b5f436d286a1c763b64506d2e6a2371456d4d5f5c595c61596041602f655b69456239723d5e3570266f18753e60426f296e1c6e47694c594f534c5b50603963255f51673c632a704162267527781b73426031732675196b4a654b5643513c5746613768255b4767366a236e486c207d33822a714969247c2c8122684f624b553a522f563f62396c2d5a3e6837712a6b50772f834d89496d51752c85438b3d6555604e57355529563c623f6d3b5b3b693e753968587c4d83718a706a597d4a876b8e69625b5e525836582a563d61486b4a5c3c6848754c6461786f7c9482956662796f7f9386955f655c5a593c5b3057445f5368595c426654725e606c6f8871ae77b1626c708a72b079b35c725a6759485c3d56505d6165695b4f64636e705d7a699a69c06fc55e7a6a9c69c270c7597e577358545b4a555c5b6e6477595b61706b7e598667a564cb69d05b8667a764cd6bd2568b5480566159575368597c618757675e7e678d569364b15fd665dc589364b360d867de'},
['1_palm']={'wall',217,57.61,325,212,1.191,'9ca59c9d9c889e809a8d9a9f9eae9d8c9d9ea1ad9dab9bc799e19de59eab9dc79ce1a1e59e9e9e969f81a1799d86a096a6a2a085a397a9a39ea49dc098d99cdfa0a4a2c09dd9a1dea195a18da478a671a17da889af8fa47cab8ab392a09b9fb797cc99d4a29ba8b49fc9a3d1a38ba483a76eaa68a473ac7cb381a772b07db882a391a1ad98c19ac9a491abaaa1bea4c6a481a479a765aa5ea469ac72b377a868b171b976a387a1a398b79abfa487aba0a1b4a4bca477a470a75baa54a45fac68b46ca75fb166b96aa37ea29a99ad9bb5a47dab97a2aaa4b2a471a469a653a84ca358ac5eb45ea757b05cb95ca377a4939ca89eb0a576ab8fa3a4a6ac9f669e5e9d489f409c4da449ab419f4ca848b03f9f6ba585a09ea3a4a16ba982a39aa7a19a5b97559242913a91469637962794469a379b279c5fa771a48ca8909d5fa970a68aaa909552914f8941863a8844893285248b448e328b249754a655a770ab739954a756a871ad74904b8c4a82417f3b824382317d24854487328424934a9d37a44da94c944b9f39a650ab4f8b4587467c43793f7d457e327b238045833381248d438e279a339d2d8f4390289c34a12f864183457849744779497a3678277c497e377d27883d7f278d258e1d8a3d82268f25921d813e7f4576517252774f753d732e7a50793d762e8239743080237f1a84397630822282187d3e7c457758735d775471446d397a55764570397b376d3e7427711f7d386f3d7526731e783e7946795b786378566f4c69477c56744d6c4775396a4b6a31652d77396c4b6a31672d734176467b587c6079536f5268547d5373526b546f3e685760425b43713e6a5761435d456e4572467b507e57784d6e55685e7b4d73556c5d6a4567615a5a57616c4569605b5c5963694a6d4878497c4d73486d566964774871556d63654d66695971587b674d67695a725a7b6452674d724676466d476958696871466e576e68615663725881598a6256647259815a8a5f5b62556b486f46674b645c666c6a4a6a5b6d6b5c605f7b558d57965e60617b568c58955a655c5e634e674a5f515e626070635065616a6e586b5b87529b54a25a6b5d86539a56a15571566a5b575f51585b586b5a775b5a5f6a6574547856934faa52b05577589351aa55b0508050785464575e51685278558354685a76607f508653a24eba51bf518656a150b955be4b924b8a4e75516f4b7a4d8950944e7954875c8f4b9851b14cca50ce4c9854b04fc953cd46a4469c49874b80468c479c4ba6498b4f9956a246aa4dc248db4cdf48aa50c14bda50de'},
['1_palmblansh']={'wall',217,49.37,319,210,1.231,'9daf9da89d959e8e9b9a9ba99eb69e999ea9a1b59db49ccb9ae29de59fb39ecb9de2a1e59fa89ea29f8fa1899e93a0a2a5aca093a3a2a8ad9fae9ec699db9ce0a0ada2c59edaa1dfa1a0a19aa388a682a18ca796ad9ba48baa97b09da0a69fbe98d09ad6a2a5a7bba0cda2d4a398a391a67fa87aa483aa8cb090a683ae8cb590a29da1b599c69bcda49da9b3a1c4a4caa390a389a677a972a47bab83b187a77aae82b586a395a1ad99be9bc5a495a9aaa1bba4c2a387a381a66fa969a473ab7ab17ea772ae79b67da38da2a59ab69bbca48ca9a2a1b3a4baa381a37ba568a763a36caa72b173a66cae70b671a387a39f9db19fb8a486aa9ca3aea5b49f789e719e5f9f589c63a462aa5d9f62a861ae5ba07da493a0a9a3aea17da891a3a5a6ab9a6e986993589351935c98559b4a955c9d54a14a9c71a582a499a89c9d71a681a598a99c956592628a5788518b5a8e5290478d5a945297489767a36fa884ac849967a470a984ad85915e8e5d84588154855a8754894c875a8e55924e935e9f5fa96bac67945ea160aa6dae698c58895a7f5b7c58805b81578253835b88588d548e579a52a654a84d8f579c53a755aa4f875485587c6078607c5e7d5a7d567f5f845b8857895194469f3e9f368a519546a03fa237835281577b6677697b637a5d79587e63825e8559834d8b3a93299122854d8c3a952a94237e517e577c6a7a707b65795f775a7e668160825b7d4b7f34821e7f187f4c8134841e821979517b577e697d707c64785f755b7f65805f805b774d733670206c1e794d753672206f1d745377577e63806a7b60775d725b7f607e5c7e5a7150684160305c3273506a40622f5e31705673577c5c7f60795a735a6e5b7c5a7b597a5a6c566052554a52506e5662515749544e6b5b6e5978567b5874576e5a6a5f77567559745e685d5c6650684f70695d5e655267516e6661695d725575556e57695f666871566f5e6f6764655c785283528b65655d7853815389616964646b596f57685b646764716b5a6a666b705f6e5d865494559b616d5e855593569a5d735e6d655f685b6162606f61796461646e67795b785c9054a056a75c775d8f55a057a7587e59775d6760625b6a5a775c805d6a5f7762815783599b53ae56b358835a9b53ae57b3538b53845673596d54775583588a577659835d8c539056a752bc55c0549057a752bd56c14e9b4e945182537d4f875092539951865493589c4ea054b550ca53ce4fa055b650cb54ce4aac49a54c934e8d49974ba34fab4c974fa454ad4ab151c44dda50dd4bb151c54ddb51de'},
['1_palmdrop']={'ledge',126,43.97,202,219,1.483,'6954694e693d6a376741684f6a5a6a416a4f6d5a6a58686e678269856b586a6d69826d846953694d6a3d6c376941694e6b5a6b406c4e6f5969586b6d67816a846a586c6d6a806d8469566a506d41703d6b446b526d5d6d446f51735c695b6e6e687e6a846a5a706d6a7e6d8369596b54704873456d4a6e586f63704a72577562685e6e70667d6784695e706f687c6a82695d6b587350765070516f60706c7251735f746b68616c74627c638369606e73657b658269626c5f745b785d715c706a7076745b736973756765687a5e7c5d8368656b79607c6083696a6c687569786c72686f757081746872757381676c6380597b5681686b66815c7c5b8269666c66756a776e72696f76708274687276738266675e745569526d68666278586e56726a606d62746a766f71686f75718274677375738267605c635454515668605e69575a545c6d576f5a7665776b73627371747d76627671777d6a565f4e5a3d563e6b5560545b425842704f725377607867755e766c7777785e796c7a786d4d653f602c5c2c6f4d654361305e2f7349754e795d7963775a776878747a5a7a687c74714669366623622272466a38672463237646784c7a5c79627859776778737b597b677c7374426d326a1f661d76426f316d1d6a1b79467a4c7a5d7963795a766674727c5a7a677973784270336f1e6b1c79427330731c70187d487d4e7b5e79647a5b74636f6c7d5c7864756d7b4473367422711e7d4476337820761b804b7f517b6079647b5d735c6d5f7e5e775d72617f46763b7b297824814778397e287d22835081557b6078627b5e76546f507e5e79557453834b7a408234812d844b7c3e8433842c865584597c5e785e7c5e7b5077477f5e7e517b4887527e4489408939885280438b3f8c38895d865e7e5d7b5a7f5e81528046815e855284468b5b85488f4c91478c5b8748914c94468c658964825d805882608759894e84608b588d4d8e658e50975a99568f658f50985a9c56906f8d6c8761865b87648d62915b8964916195599171975e9e6da16b9271985f9f6da36b937a91768d678c618c6b916e966b8e6b966d9c69947d9f76a488a787957da076a588a987968794829272936c9176967b9a7b94769a7aa17a978ba194a4a7a7a8988ba292a5a6a9a7999898929882997c96869a8b9f8d99859f8ba58c9a9ca1aca1c0a5c39b9ca3aba3bfa7c19caa9ca49d949e8e9b979f9ea4a09d97a49daa9e9caea4bfa2d3a5d69eaea5bea3d2a7d59fbb9fb5a1a5a3a09fa9a4b0a9b3a1a8a8afaeb2a0c0a7d0a4e4a6e7a1c0a8cfa5e2a9e5'},
['1_palmside']={'wall',217,60.09,239,210,1.186,'82a2829a8283827b7c89799c7bab88888b9b8cab7fa97ec67ce17be586a887c587e18ae5839b8293817c81747b827a957ba287808b918e9d80a181bf80d980df86a089bc8ad78ddc839182898073806b7a7b7b8c7c9886758c808f84819984b585ce85d587968cad8dc690cb8487837f80697f627a717b827c8f866b8b708f72828f86ab87c387ca888b8da18eb992bf847d8375805f7f577a677b787c8686618b648f65828486a187b887c088818d978eaf92b58473836b80557f4d7a5d7b6e7c7b86568b598f59827a869687ae87b688778d8d8ea592ab846b8364814d81457b547b637b6d874f8c50904e8173858f86a785af88708c878c9f90a683608358844185397d457c4c7b4c8a468f44933d80667f817d9a7ba1866686808497869f8255844e8a3a8c338338833385288e4494419b387e57776f70816c87835d7d747686758f814b84478e39923588328b29901d904696469f427c4a735969636465805477636d6d6a75804484418f3b94398b308e2a94218f47934d9b4e7c4077446a4a66497e4b78506c56685c7f3e833e8f3e933f8c328c2c91298c4a8b4f8f537c387d386f376c337b447c446e436a477d39813c8d4590488c388a308a2f884e834e834c7c318234742a7224793d7f3f71356e357c377f3d874d8a528a418935863281527d4a7c417d2e84367923791b78367f3e742a71287b367c3e80528159854b873c84357951774479397e2e823a7e21801978317c3d7823761d7a36793e775376597d5182458239714c733d78347e32803d8324861e782f7a3a7d1f7c187939763f6f4e6d5275537d4b803f6c43713678327e397e3f872b8c2a793079368322851c783d743f6a4667486e50774e7d476a3972327a327c417e428c3a8f3c7a357c368a2e8d2977437342683f643e694c725179506b3474327b357a497f4a8e4d90517b3d803e8f41923e764a7247683d6539674a6e55745a6d3476367c3978527f578c638e677a47824c905993567554724e6940663a674c6b5b6e646f3a783e7f40765c7e6589778a7c7a53825d8d6f916e745e71586a46694067516862686d71437a49824c74677c76848d85927960817089868d88736c71656c506b49685a666b6476734f7c59845e7174788a7ea37da8776f7e86839f87a2727c71746e5e6e5769666576618175607d6c85747083749c77b776bb76817a9b7db580b9718e70866f706f6869766486608f75737d80848a6e9572ad73c872cc759378ad79c87ccb70a16f986f826f7b6888649860a275867c9582a06da770be70d96fdd73a676bf76da79de'},
['1_pike']={'',217,71.73,99,212,0.918,'5595548c547057675277528d57a05676568d5b9f559d54bf51e055e5579c56bf55e05be55595548c557157675377518e54a15676558d58a0559d57bf54e059e5579c5abf58e05ee55598558e5673596a537a509051a45779548f56a3559f5cbf59e05de5579f5ebf5be061e45598558e5673596a547a529054a45779568f58a3559f5cbf59e05de5589f5fbf5be061e456915688596d5c64567359895e9a59725c88629856995abb56db5ae058995dbb59db5fe159875a7d5e63615b5b6964776d805e676775717e588e59b153d057d75b8e5cb156d05cd75d7e5e74645c685561616c677667645f70647b645b8558a850c553cd5d855ba853c558ce6076626d6b597054675d73607d5e6b5b775d825b5d7d589e4eba51c35f7d5a9e51ba55c4636f6668725a78596e5c79658268725b7e6388665f7559964fb152ba62745b9551b055ba66696b6578617e6373617b72837e78608170897c626d5c8e52aa55b3646c5e8d54a958b369636e637b6a80707767787e7c917b677e7e839064655f8656a359ad6664618658a25bac6c5f71627c727f7b786e748472987d6e79847998675e617f599c5ba66a5e637f5a9b5ea56f5c73627b787c8378736f8469947c7375846f956b5963795a945c9e6d5965785c945f9e725a7562787c778676766b7f628a7b777080688b6e556471598a5a95715566715b8a5d9475597762757d7286747767775d7978786d78637a735264685679568575526768587a5a857959786371796c7f7175666a5c6275766b6b62637751665a555f536a7a52685a575f566a7c5a79626d7168736e6e685a624a726f6d5b674b7c536b485c3a57417e536d495e3b5a417f5c7a606d6467616e646f4e6e3a7265744e743b81577939731a6c1983587b3a751b701a825f7d5f70576b50705a784a7d3a745a7d4a833a855d8b3d95229118875e8d3e962294198563805f754e73457653804f88477952864e904688649958aa55ab4a8a659a58ab54ae49886884617d4a7c407c5185578e57804f8c5597558b6c9c77a98bae848c6c9d77ab8ab1848b6e8965844c844182528a5e91648751925d9c628d739a8ba1aaa6a98e749c8ca3aaa9a98e768c6c8a528c4888588e67956f8d579666a06d907c9a999cbaa1bc917c9b999dbaa4bd91819078905d92538d6393739a7b91629a72a47a92889ca69bc7a0cb94889da69cc7a3cb948c93839568975e926e977e9e87966d9e7ea88695939fb09cd0a1d59793a1af9ed0a4d59897978d98739b6a95799a8ba2959978a18aaa94989ea3ba9fdaa3df9a9ea5baa1daa7df'},
['1_rayden']={'wall',217,54.39,333,213,1.24,'a3a9a2a2a28da486a092a1a3a4b1a391a4a2a7b0a3aea2c99fe2a3e5a4aea3c9a2e2a7e5a4a4a49da588a781a38da69dada4a68ca79eada9a4aaa4c4a1dda5dda6a9aac3a6dbabdda799a792a87eab77a682ad8db48aa982ac92b498a79fa7b9a2d0a5cba89fb4acb3c5b7c0a990a989ab74ad6ea879af83b67dab78b187b987a996acaea7c4a9bdab95b999bbb0bea9a987a97faa6bab64a770ae7bb576aa6fb377ba72aa8cb39bb4b3b4abab8cb992bbaabea3a97da876a762a95aa667ad70b36aa866b264b859aa83b584b99bbb94ab83b694b8acbaa4a877a670a35da455a261ab62b059a560ad57b049a97cb377b88dbc88aa7cb391b3aab6a3a26c9f669b539a4b9a57a14ea2409d57a349a43ba370af74b38cb789a470b07fb198b6939b60995b924b9144924e953f9330944f9a419b339d63a871ab8aaf899f64ad63b278b775995795538d478b408d488e388a2a904c944095359b58a761a979ad7a9c5aa546b24ab544944f904e874684418745873484278a4c8e458e3e964da448a85eac5d97519739a229a1228e498b4a80487d45814481347f26834e864a874891459b33a342a73e924a8b388d228a20894485477a4b774a7c457c3579277e51804f804e8b3f8d28992d9c258c45813a7b29772b834280467750735278497738732c7a557b547a55853a7d2a8a228a188641793f6d376a3e7e407c477656735a764d743c6e3379597859765c7e3971367923761b7f3f724564486350784179477758755f774e72406b3a7a5a775e7364773a6a446b2f662b78406c4b5f545e5d734375487957785e774e70436a407a5976607369703e6750613f5c3e72436651595c59656d47714a78547a5a754c6e45684579567560726b6a44645a5a5155556b4960585463546c684d6c4d76507954724a6a49654d7552725e706a644c62655567536e66505b62506f507962556651704d744e6c4b655162596f4f6d5d6d6a5f576170557d558561595a704f8051895d5e5f58684d6c4b644e5f5a5e66684f675e696b5a625d7c548f56965c63587c4f8e5296576859626052634e5c5559645a705f5560636270566e5888519d53a4576e55884d9c51a35275536e575c5b575460536e557a575f586d5b7a517b52954dac50b1527b52954cab50b14c844d7d506a53644d6e4d7c5086506d527c55874c8a4fa44abb4ebf4d8a4fa44abb4fbf4796478f4a7b4d754780488e4b974a7f4c8e5099469c4db348cb4bce489c4db448cb4ccf41a941a1448d4687419242a046aa449146a04aac41ae48c544dc47e042ae49c644dd48e1'},
['1_reverse']={'rail',217,80.53,204,210,0.873,'398b388038623a57356936833b973a683a823f96399337ba34df39e43b933aba38df3fe4398b388039623c573669358338993b683a823f9739933aba36df3ce43b933cba39df40e4398c39813b633f59386a3683389a3c693c82409839943cbb38df3de43b943ebb39df40e43e803e754257464e3e5e3e78418d425d4477498b3d8841af3bd241d83f8842af3dd243d8457045654a484e3f464f49674f794b4d506657774479479f40c145c946784a9e43c149c84c644d59523c56344d4454585c6453415c5565644b6d509246ad49b84e6b578e4cad52b6545b545058355c2d523d5b4d63565b376648705352645c874f9451a0566167795a94609e5c5a5b505c365f2f56415e52645c61366d43784b5a656a7d5d825f8f5f5f74676a83708b6364615b5e435f3c585060646673653f71497a4e626f7672707c728968677b627a7f80866a72676a5f555d505a6463776b88674f705576586a7e7772817e838971737e6786818c86717b6d7460635c5e5d7268827290685a6c5f6e617187737686808688777b7e6d8c8391877778727264625f5e64726f8278916b59695e666078846f727c7e78857c777a6c8b818c857d6f79696d5a67576f6a75807b9071506a5662597e7b6f6a6e7c6881806e7469837e8181836b8165795774537d667c807b8f7a4d6f54645884777168657d5f81836a706a787d7380896e8a688a5987568e69867e7f8d865079586d5d897a786d68826585856d716f708169858f6b92659a559b519e6594778b86934c87547d5a8e76856f78847987896a78706f846887945b9854a544a940a7539e6797789d3b94438f49936795688e7e93818e5a8568767f728399499d42aa30af2baa40a356a169a3289f319f369855a45ea275a8799449935f8476837a9d40a038a924af1ea833a54ba760a51da627ab2d9d4cad59ae74b4799b40a05b94739678a240a337a920ad18a72ea648aa5da71bab29b232a24cb261b280b887a243aa61a27ea683a747a73dab22af19a82da947ad5caa21b032b73fa752b46fb192b699a84cb06eaa8fb095ab50ab45af28b21fab31ac4ab05caf2bb43fbb4eab5ab47dafa0b4a8ad57b37caf9fb5a5b05bb050b332b729b03ab150b460b437b84cbe5daf63b689b1acb6b3b262b788b2acb9b3b568b55db83fbc36b446b55bb96ab945bc5ac26bb570bb95b6b9bcbfb770bc95b7babebfba77ba6cbd4ec145b955ba6abe79be54c16ac67bba7fc2a3bdc7c2ccbc7fc3a4bec8c4cdc087bf7cc35ec655bf65c07bc48bc364c67acb8cc08fc9b2c4d6c9dcc28fc9b3c4d7cbdd'},
['1_roll']={'',217,97.0,106,217,0.817,'6778666b66476939634f636e6987684e696d6f86678265b161de67e46a8268b166de6ee46d786c6b6d4671396a4f6c6d74846f4e746c7c826d826eb16add70e46f8272b070dd78e4717a706c7549793d7051766d807f755080688c78708478b072db78e473837daf78db7fe3747f74727c50814777587f718b7b7c568a68986e738980b175d97ae3758884af7bd882e276847878845c8b567d61867b937d835f926ea16d748e84b274d378e1768e86b278d67de3778c7b818b70936f84728b8d988d8a709981a77d749584b870cd71dd779485bb71d374e2789a7e9390909796898f8bad98b0908d9ba4aaa173a282c86bcd69dd76a181cb6ad36ae279a780a591b096bc8bab86c992d391ab98c7a6ca73ab7cd766cb61d876ab7dd866ce62db7a99819c8eb48ec18aac7ec386d78fac8dca9bd4749a75c962ad5bb7759878c764ae5eb67a91809888b883c285b075bb78d58aaf80c48ad775906ebc6296599b768b73b965955d987b947f9e80c079c57fba6eb76ad184b775be7ad6769068b5638b5b8b778a6db367895f867ba37daf78d070cf78cb69bd60d37dc86fbf6dd8779e64b8678f5f8b799769b66b8d64847bb77bc370df6ad971dc65c659d677d96cc365d678b263bf6c9c65937caa67bb70976b8a7bc279cd6ae065d66be063c455cc72dd6cc061c979bc63bd71a36c977eb668b5779c758c7bce77d766df62d367e164c355bf6edf6fc062bd7bc865ba77ac749e80c46cb17ea57f957bdc76e164de62d165e267c45bb56ce172c467b67cd76bb97fb87faa82d673b287b58ca67be575e664d862cb65de6cc365ac6bde75c56fae7ee175b689c58db882e27eb491c698bb7be575e366cd64bf66d472c072a66cd479c179a67fe582b793d399ca82e689b99ad8a2d17bdd76d76abb68ad69c378b87da06ec27eb6839d7fe08db99adfa1da82e093bf9ee5a7e37bc376ba6e9a6e8c6ca37ca1868f71a2829e8d8b7fc894b19bdca3db81c998b89ee3a7e47baa789f727d746f70857f8d8b827585868a937e7eb196ac99d8a0db81b199b29adfa2e47b96798b766778597370817e8e7d786f877c967a7d9f95ab95d89cdc809f96b093dd9be47c89797c79587c4b756181768e7d7a608774957c7d9291ac8fd996de7f9292b08ddb94e47c807a737a4e7d4176577f718a807c568570917f7c898cae89da90e07f898db087db8fe47c7a7a6d7a497d3c77517d6e85837c50836e8c837c8485af83dc8ae27f8487b083dc8be47c787a6b7a467d39774f7a6e81867c4e806d87857c827fb17cdd83e37e8281b17fdd87e4'},
['1_roundat']={'',213,93.01,55,213,0.95,'4479436d4349463d4052406f46874551466e4c86448342b03eda44e0478245af43da4be04478446b4648493d42504a685478474f50685c76448241af3bd841e046814aae46d94edf447a456d4b4c50424753535f5f624c515b5b695c43843eb032d436e046834fac49d650de447f46735056564f4b5c595c6456505861576e4e428937b025cb28d9458751ae48d54edf4583487856625d5f51685e64695b5561655d7253418d2ea619b018c044894fb242d347df45894a815b756275557a63786e725a706a6e786641922a97138e0f9d438d49b839d23dde46964c925e9065945996679873975d876e8a7c87419d2a8f16781083439641c02dd230de48a44fa561ac67b35cb26abc77c160a170a97eac42aa2f8e206f187644a138c123cb24d54e95559865a96ab260ae6dbf79cb669c75a882b1489839752d5325564b8e389f229d21a65a7e5f856e9c72a767a170b97aca718e7e9f8aad537f47593d3435365875447430672e6e68786c81789d7ba86fa170bf7ad17e8f88a692b86177564f4e294628686d575e4746474b7480778a7fa982b575ac6ec778d9879c8db894ce6d7c63545a2e552a76746c59623a643c7e80808b85ac88b87bad71c579db8da08ebf91d7797b7051662a652482747f517b2c802c897d89898bab8eb883aa79c27bdc91a18ebf91d88677814b7b227e1d8d72904b912399219679948591a793b48da486bf82d8949f90bb92d596729b479d1da31c9a70a348aa21b321a47ba08599a599b299a093bc8dd3999d95ba93d4a875b954c631cd36a873ba56ca36d13cb382ad89a1a39eafa49e9eb897cea09c9ab994d1b97ed075e566ea72b67ece77e36be777be8eb790a7a0a3aaac9ba5b49dc6a79b9eb595c9c48ed9a2efacf0bbc18ed5a3eab1eac0c485be82ac84a68ab282a997a0a7ac81a29898aaca8ad6b1e5d0e2ddc889d2b2e0d2dcdfc77ac271b263ab63b865ae79a588b363a87a9c8acb82cbafd4d7cee0c981c7aecfd6c8e0c77bc66fbc52b64bc158b86eae7dbc56b16ea67ec985c0aec6d8c0e0c784bdadc2d7bbdfc87dc871c34fbf44c857c170b983c355bb70b183c887bdafc3d8bde0c687baaec0d7b9dfc87ec871c64fc243c957c572be87c455bf72b787c887bdafc4d8bee0c687baaec1d7bae0c87dc971c64ec242ca56c672bf88c555c072b888c887bdafc4d8bfe0c687baaec1d7badfc87cc96fc64cc340ca54c771c087c553c170b987c885beafc5d8bfe0c685bbaec2d7bbdfc879c96dc84ac43dcb52c96fc286c651c36ebc85c883c3afc8d9c2e0c583c0afc5d9bde0'},
['1_sideleft']={'',217,89.26,269,210,0.915,'a181a175a153a247985b9478968faa5bae77b08e9d8a9bb699de97e4a78aa8b5a9deaee4a181a175a154a248975c94789491aa5aae77b08e9d8b9db69bde9ae4a78aa9b5a9deaee4a184a178a057a14b975f937b9194aa5dae79b2909d8ea0b5a0de9fe4a78daab5aadeafe4a185a1799f589f4c9661927d8f95a95db076b6889e8fa3b5a3dea3e4a78dabb5acdeb1e3a0809f759c549c48935e8f7a8b8fa657b064b86a9d8ba4b1a7daa7e0a688acb0afd9b4de9d749b699549943e8d56896e847f9f49aa46b23e9a7fa4a4aacbaad1a37aaba2b1c9b7cd9969965e8e418b37875084668074973da031a6229875a592afb6b0bda06cac8fb6b4bcb696609157853f8236815081657f718e3795289818966ca47fb29db4a59d60ad7bbb99c19a92588c527e417a3a7c548066807285348b288d1b9464a16db282b58a9955aa64bb7ac2798e52884e784573427959816784707d36842b8724925c9b5eae6ab371944ba350b65cbd588b4c844c744d6f4c775e82678969763b7f31842e90559455a754ad5990439843ac42b23c8747814b72566d58786485658c5f71437b3782358e4d8d509f44a6468a3c8b3e9e32a32984447f4b725f6e657a6987638c566e4d763c7f3a8b46885097389e36853782429229951f80427d4c7567726f7e6a8a5e8a4f6e5872437c3f873f85518f30952b7f357d478726881b7d407b4c796c797583688c56884a70626f4d794482398452862b8b2279367a4d7d267c1c79407a4c7f6b817587608c4a854475696f5776497d35844e7e27801d733a7a51742a71227541794a8563896b8952883d823c7b6a735e754e763582467327731c6f407a506b31672d7243774888558d5a884281337b3680637760735370377b3e672d65256c48764d623c5e3e6e46744686468d468234782e72338358795f725b6a3d713d5b3d58386a4f6f4f594f56556b4a704581388734792b6e2c6834814b7a5d74656546654851594d576956665b516c5074674f6b47772e7d266e2863305c387c3f7b59796c61505b604c7f4980685c6071518f52986456664b6d2c7122632c58395042743979547e695e5a587a4fa04ca36661608457a959b2605d6151653067255b355044484e6d3b75537e665b64588a53b351b76468618f5cb760be5c675d5b5f3a602e55404b52435d674271597b69586f589655bf53c4617161995ec262c8597459685a465b3b504e47613f6d634e6d647775547c56a154ca53cf5e7d5fa35dcc62d255805574565357484c5b44703d7d5f5a69717282518953ad52d450da5a895caf5bd65fdc'},
['1_sideright']={'',217,89.48,139,210,0.915,'57815775565357474d5b4a774b8f605a6477658d538a50b54ede4de45c8a5eb55ede63e457815775575358474d5b4a784a90605b6377658f528a51b550de4ee45c8a5eb55ede62e4578457785856594b4e5d4a794891615e63796692528d52b551de4fe45c8d5db55cde60e45785577959575b4c4f5e4a77478a6260657c6994528d51b54fde4de45c8e5bb559de5de4588059745c535e4852574d65496b645d6978708d538850b04cd949de5c8a5ab156da5ae05c745d686348663d59495446503e6a54716d797d567a50a249c947cd5f7f5aa354cb57d15f68625e6b406f36613e5d315c23714f77657f72596c508f45b442b662745a9250b652bd63606757733e78366a3768286918774f7c6482705c60517b42993e9a636c5d7f4e9d4ea666586c517b40813a73347227751a7d527d65827060555565427b3f7a6564616d4e824d8b6a51704e814488427b357a2b7c2380577d667f6f644b5e51495c4559675d685e526a50726e4c744c864c8c4c823a7f307f2d825e7c667a6969436a435442513d69556f555855545a7147774b88558e5887428335803582647965775f6e3c773e61325f2a6b4d755060445b4775447a4b885e8d658a4c873b823a7f697763765674377f416d296c1f6e467a506838633778417c4b8666896f8b578b41853e7c6b745f784f7a3584477825781b723f7c5270306b2b7c407d4c816b837589618e4b884377697157794a8035864d8125841b76397d52782b75227f407e4c7b6b7b7485688e568b487261714b7b44853986508a298f217c357d4e8027801c83417f4a7563736b7f698b5d8c4d6f53753d7f3c8a3f874f94309a2c82347f458b268d1b8743814872566e5a7963875f8e5271437b3386358d478c4c9e3ba53c8937863d982c9c238a46844673466e467758845e8f5a7634842d8e338f4f944ea94eae538f3c913ca53cab368e4a884578387433784b825d8c657f2a8e2c983391569d5bb06cb37394459d47b058b656914f8d46812e7e267d40815a856c8a27992fa337925ca071ae8fb097984fa660b37eba7f9555924a8b2c8a21843a81557e6a952ba337ae4093619e84a6a9a6b19b5aa679ae9fb4a3985d9751943093258b3b83547d669e33aa43b64d95679c8f9fb89fbe9e64a58aa9b2aeb79c679b5b9a399a2e91438859806aa43fb050bb5c98719c999dc29cc8a26fa696a7beacc4a0739f679f46a03b954e8c658575a84cb45fbe6c9b7d9ea39ecc9dd2a57ca8a0a8c9adcfa380a374a353a448995b91728a83ac59b76ec17c9f89a2aea1d69fdca889acacabd4afda'},
['1_speed']={'rail',217,86.28,206,211,0.788,'358534793458374d3260327b3792365f377b3c90368d33b730df36e4388d37b735df3ce4358435793658394d3360337b3892375f367a3991358d35b731df37e4388d3ab737de3ee43584357938593c4e3460367b3b91395f377a3992358d36b731de37e4378d3db639dd40e33a7b3a6f3e4f43453a573e7144853f563e71428839843bae34d43ada3c8343ab3ed245d8406e416346444a3a424a48625072474a4965507a3f7740a138c63ece4177499e44c54bcc4665475a4d3c5233494152545c5f4e42545b5d6d456e46983cbb40c5476f509549bb4fc34c634d57553a5a31503e5b4b665055415e5868684a6b4b943fb542bf4d6c56914eb654bf5266545b5c3f6237584063486e495c48665e6f6e506d509541b243bd52705f8f54b159bd576b5a6164486a415f456b4a764664546c6a757a5570549643af44b9577768885aa35eb05d6d60646c4e7248674873497e446b5c727379855a6f579046a646ae5c796f79608a64966367665f734d7a496e447a44853e725d75777b8960675c844a974a9c6273746e67776b8269606d5a7a4a8147763f813e8c39785b77767c89655f61784f89508d676c79676e71727b6f5c7356814887457c3c873c93367f597b737c886b5a6870568058836d687f6575717a7a745a795487478d45823b8d3b983685587f717d8771586f6d5f7d607f726684667b73807c7a587e538c459343883992399d348a56836e7f847756766b687d6b7f78648a668175867e8053844d923f983c8d339734a22f90508868847d7d517d67717b747c7e5f8f6487768c7f864b8a4596369d32922b9b2ca52795468e5e8b73834a856178767c78855894628c76917f8c458f3e9b2ba12796229e25a821993c9455936a8a448c5e7e7481778b529962927b97849243943b9e24a41d991ea124aa239d339b4e9c65904595618577867d92509e6798869e8f98479a3ca221a7189d1fa32cab30a12da149a461974b9e6c8d838e8c9952a4719e94a59d9f4da041a623aa1aa126a539ad43a62da848ad5e9e54a579969699a0a057aa7ba5a1aba9a554a648aa29ae1fa62fa945ae54ab31af4ab55ea55caa85a0a8a4b1a75eaf84aaabb1b2ac5dac51b031b427ac38ac50b161b038b550bd62ab66b08fa9b4aebcad66b58db0b4b7bbb267b25bb63cba31b243b15bb56db642bc59c46bb270b799b1bfb7c6b470bb97b7bebec4b873b867bc48c03eb84fb767ba7bbd4ec266ca77b87cbfa4bacbbfd1bb7cc3a3becac5cfbf80be74c254c54abe5cbd75c089c25bc773cf85bf89c6b1c1d8c6ddc189c9afc5d6ccdc'},
['1_steep']={'wall',217,54.3,321,208,1.276,'9ca99ba29b8d9d8699929aa39db19c919da3a0b09cae9bc998e29ce59dae9dc99be2a0e59ea29d9b9f86a17f9c8ba09ba5a59f8aa29ba8a69da89cc298da9bdf9fa8a1c29dd9a1dfa099a092a37ea578a083a78ead93a382aa8fb196a09f9eb997ce99d5a19fa7b79fcba2d2a290a389a675a86fa379aa82b187a679ae82b687a296a0b098c39acaa396a9ada1c0a3c7a387a380a66ca966a370ab78b27da670af78b77ca28da1a798b99ac1a38ca9a4a1b7a3bea37ea376a663a95da367ab6fb273a666af6eb772a284a19e98b19ab8a383a99ba1aea3b5a377a370a55ca755a360aa66b267a660af64b765a27da3989bac9db3a47daa94a2a8a5af9f6d9e669e519f4a9c56a452aa4a9f55a851ae489f72a48b9fa2a2a8a172a888a29fa5a59a61985b92499241924d953e942f944d993d992f9c64a479a091a3969d65a678a28fa595955692538a46883f89498738802f8c498b38862e9758a464a07ca3829958a564a17ca482914d8d4c8344803e83467e377633864783377c32934da04b9f64a368944ea24da066a46a8c4688477e447a407e467838703781467c3775358e4498349c4ca04d8f459a359d4da25087418445794875467a49733c6b407d49773c703e883d8c24943798358a3e8e2596389b36823e8044774f7350784e6f45694e7b4e73456d4c83387e208a298d24843980208c2990237d3c7d437855745a78526e506a5e7b5372506e5c7c3672267f23801b7e37742680218219783c7a437a57785e795370596f687c5374597368763769327323721a78386b3274217318743e77437c547c5c7a50735d766b7d50775d7a6b703c634067286322723b6540672764226f4273437c4d7e54784a765b7b667c4a7a5b7f676b425f4f5a3855386d42614e5a3857396a476e4578467c4a744575577b5f78457956805f674a5d5d52514e5768495e5c53525057654f684a724476446e447055765e724475547c5c62535d6b506c4e7464525e6a516b5074605863526c467045684869596e636b486f5875615e5d5d775181518a605c5e76528053895c625d5c644d684961506160656b644f685e6e695a685b825293539b5b685d825392559a576f58685d5660515a5a5b695e745d59626768705675578f51a554aa57745a8e53a457aa527e52775663585e53685576598056675c74637b5284559e50b553b95384579d52b456b94d914d895076536f4d7a50885590507957855e8b4d9653ae4ec652ca4e9655ad50c455c848a4489d4b894d83488d4b9c50a44b8d5299599f48aa4fc04bd84edb4aa952bf4dd652da'},
['1_superman']={'',217,78.68,58,211,1.094,'408d40834065425a3d6c3d854299416b4284479841953fbb3bdf41e4439541bb40df46e4408d40834165445b3e6c3d85419a426b41844599409541bc3ddf42e4439544bb41df48e4408f41844467485e416e4187439c456d4385469a409743bd3cdf41e4429748bc41de48e3408f418547694b60436f48864e97466e498650983f973fbe37de3be4429845bd3dde43e44389447f4b64505d486a52795c814b6854795f8341913bb630d334dc449242b838d63dde497d4b73545b595550605d656765535d61656c6746843aa32cbb2ec5498541a833c137cc4e6f52665d51634d5956655670525c536a5576534b753b8c2b9e2baa4e76409331a633b25464585d654c6b49614f6d4d7848654d724c7e49506a3e7a2c852c91536a4280318d329a5a5b5f556c477246684a74477f436c487a4786435660436a30702e7d5860466f337733836053654e734479446e457b438640734481438d405b58485d355f326b5e574a6038643670664c6b497a418043754282418d3f7a418741933f61504d523a51375c63504f543d543a5f6b477144804086437b418842934180408e419941664a534940453c50694a554a42473f527143774286418c4681418d48984c864093479f4b6c455842463a41456e455b43483d454677407d418c47914d8745905599618c449655a06172415e3e4c31473a7441603f4f334b3c7d3f8242905094598b4d8c658f79904c93659779773e643f542a4e307a3e6642572d5233833f8745915c93678d5783697e7c92578a68867c7e3b6a4560265928803b6e48632a5d2b89408b4a8f668d728c607e5f74649160865f7a65853a72487023691f873a754b73276d238e438e4e8a69867289637f5276488e6486537c4a8c3b794480237b198f3b7c478326801c94479150866380668760844881358b618b498437943f813a90258e18973f833e9228921c9a4c95518655805288568c408f2b8b569240922c9c468e2da12ca3209f488f30a22ea623a0539a518d44893c8d49973ea02f91489e3da52ea352a52cb440b939a553a52db541bb3ba65aa154983c97309743a244ad3f9c41aa43b53da85ebb4fc36fc96daa5fbc4dc56ecc6dab65a95ba53ea633a346ac4eb64fa845b54ec04fad6bbf7dc1a1c7a4af6bc17cc4a0cba3b175b06ab04db242ad54b55fbe63b153bd5fc963b27cbe9bbcbfc2c4b47cc199bfbec6c2b781b676b859bb4fb560bd6ec674b95fc46dd073b789c2a9bdccc2d1b988c5a7c0cac6cfbd8dbc82bf65c25bbb6cc37dcc86c06bc97dd485bd95c7b6c1d9c6debf95cab4c4d7cbdc'},
['1_tsuka']={'',217,79.1,25,210,1.172,'358d348234643659326b32843799366b36833b98359533bb30df35e4379536bb34df3be4358c348235643759326b32843599366b36843a99359435bb32df37e4379538bb36df3ce4358f358538683b5e356b3583379738723a8b3ea0349536ba2fdc34e137993bbc36df3ce4379c3893407c44753c78408945953f89459d4dac359e30bc22d526da37a73fbf34db3ae13e9641904d81527e4977527e5c804b8f5798629e3b942ea81cb61eba3ea147ad39c03ec84679497455665a63515c5e5b6957537560766c7543773589229423984584518e439f47a74e6c4f6456515b4b5349603f6a33555f61586a4f4c6b468438993a9c4e775d81549959a05663545c5145533c4f40572c5c1853525a415d315664627961976696596d6b6f6e8b758d5d5c59584d494a404c474e2e4c195152533b5029605c724d7f63845c6361734b815e885a6556605851564b515155503c4b28565a5642502e68526a2d7c327f266b556b2f7e33832a6d5169575a6154605b60594754345f615f4959356f4b61307327731b714c63327528771c754d72566668606b6765634d5e3d6b666a4f633e75456240712b6f1f78466441742c741f7d4a7b55736d6e7373686c536847786974546c477c42694d742f70247e426b4d7630742584488553806f7c78806976577151846a7f587551824072587835732c854075587b35772c8c488e528e6f8c798d68815c7c5a92698a5c805a89417e617e3d77388b418161803d7b37944898509c6c9c779a658d5f88639f6596608c638f438b6984477d4692438e68874681459c49a14eab64ad6fa75e9961946cac5ea261986b9647996e8c53855799479b6d8e528956a44ca94cb756bc5eb252a761a372b752ae60a7719e4ea57293638e6ca14da7719662926aab4fb04bbf46c549b945b35cb272be45ba5cb772a755af789c779983a954b2779f769c81b354b74cc23bc839bc3eba57bc6cc33ec457c76caf5bb77fa68ca699b35abb7daa8aab97bb5abc50c238c532b93cb754b867c73ccc54d266b762bc87b39fb3abbe61c285b99ebda9c360c356c23ac232ba40b356ae66cb40cf55d363bf69bf8fbfafbdb8c768c88dc8adcbb6cb68ca5ec741c538c347bb5cb16ace47ce59cb64c771c496c8b9c2c0cd70c995ceb8ccbed275d36acf4dcb44cf54c968c174d253cb64c36dd17dc9a0cfc3c8c9d27dc99ecfc1c9c7da82da78d75bd351da61d776d183d760ce72c47bda8bcfabd6cdd1d3d88acca9d3cbccd0e28ce281e064dc5be36be081da90df6ad77ecd8ae294d8b6ded8d9dee094d5b4dbd7d4dc'},
['1_turn']={'',217,87.56,126,211,0.74,'6b836a776a566c4a675e677a6d906c5d6c79728f6b8c69b665de6be46d8c6cb66ade71e46b836a776b566e4b685e677a6b916d5d6e79748f6b8c6cb767de6de46d8c6eb66bde72e46b846a786d57704c695f677a6a926e5e7179778e6b8d6fb76ade6fe46d8c71b76cde73e46b846b786e58724d6a5f687b6b926f5e74797c8c6a8d70b76ade70e46d8d71b66bdd72e46c806c747054744a6c5c6b77708c715b787382836b8a71b36ada70e16d8973b26cd973e16e786e6c724c76416d536f6e767f73527c6888726d8174aa6dd072d8708177a970ce76d770707064734477396e4b72647b6e754a805f8d636f7977a070c675cf72797d9e75c37bcd7269725d743d77326e44735b7c5b78438357905771737a9774bd77c7757282927ab780c1746374587537782c6e3e7351794a7b3d8551914e726d7c8f76b579bf786c85877eac84b7765e7653763278266e397149743d7e38874d914773677c8878ae78b87b67867f81a486af785a784e782d79226f356f446f3581348849904475637a8278a977b27d63847a819f86aa7b577a4b7a2a7b1e71326d406a31843189478e417660777e77a475ae805f8177809d84a87d547d487d277d1b742f6d3e6730862e89458b41785d757b76a172ab815d7e777f9e81a87f527f4780267f1a772d6d3d6531882d8a4488407a5b7279769f71a9835b7b787d9f7ea881518246822581197c2d703d64338a2c894385417c5a7178769e70a8845a79797ca07baa8351844685248318802c733d67378a2b894381437f5a7178779e71a8845a787b7ca279ab8552864686258419842d783e6b3b8a2c87437e46825b737a7aa074aa865a797d7ea579ae875388488727841b872e7d3f7140892d86447c4a855c777e7fa479ae875c7b8081a77bb18a568a4a8829851e8a3182427846893085457b4f885f7c8383a97eb2885e7e8484ab7eb48c598c4d892c86218c348746804c893384487b548b62818888ae82b78a62818988af81b88e5d8e518b3088268f388c4a86538a37854b7d598e66858d8bb485bc8c66848e8ab584bd906290568d358a2b913d8f4f8a5a8c3c8850805f906b88928dba87c18e6b87938cba85c29269925d903c8c32934492578d648f438a588368927289998ec088c79071899a8ec187c89471956592448e3a964c9461906f914b8d618772947a8aa08fc78acd927a8aa18fc888cf9678976d944c91419854976a927a9353906a8a7c96828ca892cf8cd594818ca991d089d6987f9974975393489b5b9a739585965a93728d86988890b095d78fdd96888fb194d88cde'},
['1_wall720']={'wall',217,48.49,320,210,1.369,'9eb09ea99e979f909c9b9caa9fb79f9b9faaa2b69eb49dcc9be29ee5a0b49fcc9ee2a2e5a0aba0a4a092a28c9f96a2a4a8aba196a2a5a7afa0b09fc89cdda0dea1b0a5c6a1dca6dea2a2a29ba489a683a18da797ae93a48da79cada0a2a7a2be9ed2a0cea3a6aeb2adc8b0c4a499a493a581a77ba385aa8db088a684ab92b292a49ea7b4a2c7a4c2a59eb2a1b4b6b6b0a491a48ba478a672a37da887ae83a57cac84b37fa496ada3adb9aeb2a696b29cb4b0b7aaa489a382a370a469a175a77fad7aa474ac75b16ca58eaf92b2a7b4a1a68daf9db1b3b4aca383a27d9f6ba0649e70a576aa6da16fa96cad60a488ae8ab29fb59aa587ad9badb1b0ab9f7a9d759864985d98699f6aa25e9a68a364a457a07eaa86ad9cb198a17eaa8faca5b0a09a6f976b915d9056906297629754945f9c5c9c4e9b72a57daa92ad919d71a77eab93b091966693638b5989538a6091618e568f5797559448976aa271ab81ad819a65a56dad7db17a925e8f5d8557825486628c6587618950904f8b4894639f67aa6fab71955aa05fac66ae628d588a5880597c5a83618a65856b825088508353905d9b5ea75ca9618f549b55a753a852885385557c5d7a637f5d885c866a7d59845782648c549850a243a5488a51964ca041a344835081557b6379697a5b8052805d7e64855c8669844b8e3d952a9829874f9040972e9c307e4f7e557b677a6d7760775173598166825880617c497e33821d8018814c83358720881c7a4f7b557d667c6d7d607852745c7d6578597364784a723571206d1c784c733871226d20755177557d617f6580587a4b7c4d7966725c7360744a6c39642c63257151684061325d30705473577c5a7f597c5a76517b48785a715176486f5165465a44593d6c5262475744553c6b596e5877557b52765e7160765c734d6d4b7243695e605e5463546368555e56535a51556660695c71547552705d6d69726e6e4e6a556f5665665f75557f5686635f5d6d53785379616863636b586e56695d676c6c76695668636d6a606e5f8455925799606a5e80558e57945c715e6c645e675a61616070637b635f646d69765b775c8e549f56a65c765d8d559e57a4577d58765c665f625a6a59775b815c695f76657f5682589a52ad55b258825a9954ac57b2528b53845573586e53775384568d56765a826089529055a751bc54bf539057a653bb57be4e9c4d965084527f4e884f95529d508755935b994da153b64fca52ce4fa155b551c955cc49ae48a74b964d90489a4aa74daf4b9950a556ab49b350c64bdb4ede4ab352c54dd951dc'},
['1_wallback']={'wall',217,57.96,322,209,1.186,'9ba59a9d9a879c7f988c999f9cae9b8c9c9ea0ad9bab9ac797e19be59dab9cc79ae19fe59da09c989d829f7b9b879e98a5a19e879f99a5a59da69cc299dc9ddd9ea6a2c19fdba4dc9f949f8da177a3709f7ca588ad85a27ba58dad939f9aa0b69ace9ecaa19aadaaacc4b0bfa28ba183a36da666a172a87daf77a471aa81b281a291a5aba0c2a2bba390b296b4aeb7a7a281a179a263a45ca068a774ae6fa367ac71b46ba287ac97adb0aea9a486b28eb5a7b89fa277a16fa05aa1529e5fa668ad63a15eab5db151a27daf80b398b591a47cb08eb2a8b5a0a1709f699c539d4b9b58a45aa9509e57a64da93ea275ad71b289b683a375ac8baca6b09f9b669960944c934493509a469c3796509b409b309d6aaa6ead87b2839e6aa97fa99aad95985b95578d468c3e8d4a90388c29904992378f299a5ea769a983ad839b5fa86ea789ad899453904f8743853b8746873381278a468b3387269654a554a76fab719854a657a871ad74904b8c4a81417e3b824482317c25854486328224924b9d38a44fa84e944b9f3aa651ab518b4587477c43783f7c457e327a247f45823380248d438e279a349d2e8f4490289c35a13086418245774973477849793677277b4a7e377c27883d7f268d268e1d893e81268f26921e813f7f4575517152764f753d732e7a50793d762e8239743080237f1a833a762f822282187c3e7c467658735d765471446d397a55754570397b386d3d7527721f7d386f3d7626741e783f7946795b776378566f4c69467b57744d6c4675396a4b6a30652c77396b4b6b30672c734176467b587c6179536f5267537d5473536b536f3e685760415b42713e6a5661425d446e4572467b517e58784e6e55685d7c4e73556b5d6a4567605a5957606c4469605b5a5961694a6d4878497c4d74486d566964784872566d63654d66695970577a674c67685a715a7a6451684d724677466e476a58696872466f576e68615563715881598a6355647159805b895f5a62546b477046674a665c676b6b496b5b6e6a5d5f607b568c57955f5f617a578b59945b645d5d644d684960506062636f644f67616c6d596a5b86529954a15a695d85549857a0567057685c55605059595a6a5e765c58616868725576579250a953af5676599152a856ae517e51765562585b52665576598055665c73647a508454a04eb952bd5284569f51b856bc4c8f4c884f73526c4c775086558f507757835f894c9652af4dc851cc4d9555ae4fc754cb47a2479a4a854c7e478a4b9950a24a8952965a9c47a84fc04ad94edd49a851be4cd751db'},
['1_wallflash']={'wall',217,53.19,324,212,1.185,'9eaa9ea39e8f9f889c949ca5a0b29f939fa4a3b29fb09dc99be29fe5a0af9fc99ee2a2e5a0a6a09ea08aa2839e8fa29fa8a6a18fa39fa8aaa0aba0c59cdda0dea1aba5c4a2dca6dda29ba294a480a67aa285a890af8da584a794af9aa2a1a3ba9ed0a1cca4a0afaeaec6b2c2a592a48ba677a871a47caa85b180a77bac89b48aa598a8b0a3c5a4bfa697b49cb5b2b8aba589a482a56ea767a373a97db079a672ae7ab675a58fae9daeb5afaea68eb495b6abb9a5a580a479a365a45ea16aa873af6da469ad68b35da585b088b49eb697a785b195b3adb6a6a37aa2739f60a0589e64a666ac5ca164a95bac4da47faf7ab490b78aa67fae93aeabb1a59d6e9b689656964e965a9c519e43985a9f4da13f9f72aa76ae8db28aa072ab82ac9ab0969864955f8f4f8e488e5391438f359153974699379a67a575a78dab8c9b68a969ad80b27d955c92588a4c8845894e893e84328c4f93429534975ea367a67faa81985ea34faf59b25391558d53844b8146844d823d7c33874e8e4290349355a050a567a9689555983da434a52b8c4f88507e4e7b4a7f4f7c3e7635824f88438b358e4e973ba04da44a904e8c3592209019874b844e795276517a527842713a7d52834585378948892e9635982f8a498234811b7d1882497f4e7759735a775773486c437a587e487f3a83447b308728871f8545793771256d277d487c4f77607365775d705068517a5d7b4d793f7d43703d772974217e43713e6536633c784979507864776b775f6f5967607b607850744676446a4e6a35653278446b465e455c4c734b75517a637a6b775e6e5f696a7b5f7653704d7047685c62475d487247654e585057576e4f7152795f7b66765b6e626a6f7a5b73546c546a4d67665c5a585f6c4d5f555358525f69546d5477597a5e73586c626a7176576f58695d6555656f5870567867555b604e654e6d645b6858725576576e556863687171556b5d6768615e63785883588c625e59704d7a4e835f64625f6b556f546756636563736a56676467715d685f815793589b5e6859804f8f51975a6e5c67635867555f5c5d6b5d77625b636a667758735a8d53a155a85a73588c509f52a6557956725b615e5c58655673587f5b645e72627d547f55994faf52b4557e56984fae53b350875180546d57675271517f538a5470587e5e874f8c51a64cbd50c1518c53a54ebc53c04b974b904e7d51774c814c8f4e994f80538d59954b9c4fb54acc4ed04c9c52b44dcb51ce46a846a1498e4b88469247a14aab49914e9f54a746ae4cc547dc4be047ad4ec44adb4ede'},
['1_wallfront']={'wall',217,56.66,324,209,1.186,'9da69c9f9c899e819a8e9aa09eaf9d8e9ea0a1ae9dac9bc799e19de59eac9dc79ce1a1e59ea19e9a9f84a17d9d89a09aa7a2a089a19ba7a79ea79ec39adc9edda0a7a4c2a0dba5dda196a18fa379a573a07ea78aae88a37ea68fae95a19ca1b79ccf9fcba29cafabadc5b1c0a38da385a570a769a275a97fb17aa574ab83b484a393a7aca1c3a3bca592b397b5b0b8a8a483a37ba466a65fa26ba876b072a56aad73b56ea489ae99aeb2afaaa589b490b6a8b9a1a479a372a25da455a062a86baf66a361ad60b355a47fb083b49bb694a57fb190b3aab5a2a373a26ba156a34ea05ba85fae57a259ac52b044a478b07bb492b78ca578ac90a9aaada3a069a061a24ca445a050a852ae49a34fac49b13c9f6fa883a79dab99a16fa28a999f9e9d9b5f9d58a347a743a04aa94daf45a449ad49b4409964967f8a888a8f9a64957c8782888896569951a246a7459f48a750ae4ca247ab50b34c935b8d73806c7c73955a8e72816a7e6f914f954c9f48a44a9c48a058a75d9f47a358ab5f8e528a6d7e627a688f528b6c7f607b658c4990489b4d9e52974b945d976c9a4b985c9a6b884b87667b59775e8a4a88667c57795c87458b479454965b9050885b856894508d5a886783458160774d72508544825f784c744f824385488a5b8a6388567e5677598c5682557a587f3f795874406e3f813f7a587540713f7e427f497e5e7c657d59754f6f49815a795071497b3c704e71336d2f7d3d724d72336f2e7942784a725c6f6072586e486a3b765972486d3b783c6a3f712a6e227a3d6b3f722870217445714a685564556953694169326c546d426c32743f68327323721a76406a32742174186f486b4b604c5c4a614d663e6a30644e6a3e6d3071456b2c7824781b72456d2c7a227b196a4e664d5c4759415c49643f6a345f4968406d356c4c70327d317e296e4d72337f318228655461525846563f59496145683d5c4965456c3c675572427e4b814469567443804c8445605d5d5956495441554d5e4e6549584d624d6a47625f70567a677e62645f71577b6880645b675961534f524752545a5a615955535f5867555d6a6b6e728476835f6a6d6d738478835775556e515a5251505f566a5c6e535e5c6764695879638967a26ba45979658869a16ea35285507e4f6950614d6e517c5783506e5879607d538b5ba05cbb60bd548a5e9f5eb963bc4d944c8c4c774e6f4a7c4d8b52944d7b54885c8e4d9956af54c958cd4f9958ad57c75bcb48a4479d48874a80468c499c4ea6498c4f9a57a148aa51c04ed952dd4aaa53be50d855db'},
['1_wallfull']={'wall',217,49.36,318,210,1.232,'9daf9ca89c959e8f9a9a9ba99eb69d999da9a0b59db49bcb99e29de59eb39dcb9ce2a0e59eaa9ea49f91a08b9d95a0a4a6ab9f95a0a4a5af9eaf9ec79bdd9ede9fafa3c6a0dca4dea0a0a09aa287a481a08ca596ac93a28ba59aac9fa0a6a1bd9cd29fcea1a5acb2abc8afc4a298a291a47fa679a283a88cae87a483a990b190a29da5b3a1c7a2c1a49db0a1b2b6b5b0a390a289a376a570a17ba785ad81a47aab83b27ea395aba3acb9acb2a495b09bb3b0b5aaa387a281a16ea2679f73a57dab77a272ab74b06ba38cad92b1a7b2a1a48cae9cb0b2b2aba281a07b9e699e629d6ea474a96b9f6da86bab5ea286ad89b09eb399a486ab99acb0afaa9d789b739662965b96669d68a05c9866a162a2549e7ca984ac9aaf969f7ca88daaa4ae9f986e956a8f5b8e558f60965f9652925e9a5b9a4d9a71a47ca991ac8f9b70a67eaa93ae91956592638a588752895d905c8e508d58955593489668a26faa80ad7f9866a46eac7eb07b915e8d5d84578153845e8b5e875488548f508c4492619e62a96dab6a945ca05eab67ae628c5989597f597b5881628860825b8152884c83458e5c9a57a659a7588f539a50a651a84a875484577b5f77607f66866181647b54814c7b4c8a57954da044a244884e93449e3b9f36835280577a65786a7f68865f8468775c7c51795886518f419630992f824b8b3b932993257e517d577b697b707f678359876377637b557d5f814d863787218b1e7d4b8235841f861b795179587d697f6e7c677d57845c7b647b5482597a4d7a357521771b794b7834741f7618745376587d6581677a67765c7d5e7d5d7a4f824f72526c3f6331632d744c6d3a642b6624705673587c5e805f7866726378677b53754d7c4d6d5a6353574d564e6e50644a5943583f6b5b6e5a78587c5875616f68756f764f7053765669615f69536b527169585f60536253636662695e725776566f5d6b6a717370536c5d726364685f7a5483548c64625e75547e5484626a64656b596f58695e676d6c776a5968676e70606f5e865594569c606d5e84559256985d735e6d655f685c62626171657b6461646f687a5b785c9054a156a85d775d9055a057a7587e59785d6760635b6b5b785e815d6a5f7863825783599b53af56b458835a9b54af57b4538b54855773596e54775683598b577759845e8e539157a852bd56c1549057a853bd57c14f9c4f955183547e4f875193559a52875594599d4fa155b650cb54ce50a155b651cc55cf4aad4aa64c944e8e4a984ca450ab4c9750a555ae4ab251c54dda50dd4bb252c64ddb52de'},
['1_wallgainer']={'wall',217,53.95,335,209,1.229,'a4a9a4a2a48ea586a293a2a4a5b1a592a5a3a9b1a4afa3c9a1e2a4e5a6afa5c9a4e2a8e5a6a5a69da689a882a48ea89daea5a78da89eaeaaa6aaa5c4a2dda6dea7aaabc3a8dbacdda89aa893aa7fac78a883ae8eb58baa83ad93b599a8a0a9baa4d0a7ccaa9fb5aeb4c6b8c1ab91aa8aac75ae6faa7ab184b77ead79b288ba88ab96aeafa9c4aabeac96ba9bbcb2bfabab88aa80ab6cad65a971af7cb677ac70b479bc73ab8db59cb5b4b6adac8dba94bcabbfa4ab7faa78a963aa5ca768ae71b56caa67b366b95bab84b687ba9dbc97ad84b894baacbca4a978a871a55ea656a462ac64b25aa761af57b249aa7db579ba8fbd8aac7db68fb7a8baa1a36ea1689c569c4e9b5aa250a3419e59a34aa33ba572b075b48cb889a672b37bb692ba8e9c639a5e934f91479252944190349552974194349e65aa6fac88b088a066ad60b474b9719a5996568e4a8c448e4d8b3c8533904d913c8d309c5ba95bab74af769d5ba748b352b64c9551915088488542884a853a7e318b4b8c39882d9751a140a855ac5499529a38a734a92c8f4b8c4c81497e45824a80397b2e854b873a842c9249922f9e3ba135934a8d339725971c8a47864a7c4d784b7d4e7c3c792e804e813d7f2e8b43832e902d92258d438234892088188444824a795475567a53784275347d537c427835853e7836832a8221863f793a7d227b1c7e427e4a795b766079587449703e7c58774a723f7d3d7042772d74267f3d7243712a6e2779437a4a7a5e7865795971506b4a7c5975516d4c763e6c4e6c356831783e6e4e663a623a7345764a7b5b7b6379576f5569567c5774576b587042695962445d4671426b595f505c566d49714a7a547c5b77516e5868607a5172596b616a4967625b5b58626b4868625c6a5c72684e6b4c764d7951724c6c5a6867754c70596c666450656b5872577a6650666a5d7c5f84625565516f4a734b6b4b685b686b6e4a6c5b6b6a5f5961735781578a615862735b875e8e5c5d5f58684c6c4b644f625f646d674e675e696d5a625d7c538d55955c625e7c568f5996576859616052634f5c555b655d725f5461646571556d57874f9951a1566d5986519954a15174526c575b5a56545f536e5579575e5a6c5f77507952934ba94eaf517954934da851ae4b824c7a4f6752614c6c4c7a4f854f6b54785a814b874ea149b84cbd4c8750a04bb850bc4693468b48784b72467c468b4995497c4e89549045984bb146c84acc47984db049c74dcb40a5409e428a4584408e419d44a7438e489b4ea340ab46c242d946dd41aa49c044d849db'},
['1_wallleg']={'wall',217,57.81,320,208,1.182,'9aa5999d99879b7f978c989f9bae9a8c9b9e9ead9aab99c796e19ae59cab9bc799e19ee59ca09b999c839e7b9a889d99a4a19d879f99a5a49ca697c190d994db9da6a1c19edba3dd9e959e8da077a2709d7ca489ac86a07ca68cae8f9e9b92ac87bb89b7a09aacaaabc4afbfa18ba083a26ea466a073a77dae77a372aa7eb379a091939d87a888a0a291b194b3adb6a6a081a079a164a35c9e69a574ad6fa168ab6cb261a187979d8da98ea3a287b186b39eb798a0779f709e5aa0529c5fa469ab639f5ea957ad49a07da1989aad9ba6a27db17fb397b792a0709e699b549c4b9a59a35ba9509d58a44aa53aa175a78ea6a8a8a1a275b17db396b7919c669a60954c944494519b479d3797509a3f992f9e6ba780a99aac959f6bac78ae92b38e985c95578d468c3e8d4a90398d2a904a92378e299a5fa66ea689ab899b5fa86da988ae889353904f8743843b86468733812789468a3386279654a456a671aa739755a657a772ac758f4b8b4a81417e3b814481317b25844486328124914b9c39a350a84f934c9e3ba552aa528a4686477b43783e7c457d3279237f4582337f248c448e289a349d2f8e4490289c36a13185418245774873467848793677267b497d377c27873d7f268d268e1e893e81268f26921e813f7e4575507151764f743c722d794f793d762d8139742f80237f19833a762e822282187c3e7b457658725d765471446c38795575446f387b386d3c7527721e7d386f3c7625741d773e7946785b766377566f4c68457b57734c6b457539694a6a2f652b77396b4a6b2f672b734176467b597b6178546e5267527c5473526a526f3e6856613f5b40713d695561405d426e4472467b527d59774e6e55685d7b4e73556b5c6a4467605a57565e6c44685f5b59585f694a6d48784a7c4e74496d566964784871556c63654c6668586f5778674c6768597059796451684c724677476e476a58696872466f576e67615563715880588963546470597f5a88605962536c477046684a655b666b6b496b5b6d6a5d5e607a568b57945f5e6179578a59935b635d5c654c694961505f616170644f66606a6e59695c85529854a05b695e845497579f566f57675d54604f5a59596a5b775d58606866745575579150a853ae5775599052a756ad517d52755661595a53655376568256645b74617e5183549f4eb752bc5283569e51b656bb4d8e4d865071536a4d764e865291507556845d8c4d9452ae4dc751cb4e9455ad50c654ca48a048984b834d7c488849984ea34b875196589f48a64fbe4ad84edb49a652bd4dd651da'},
['1_wallpike']={'wall',217,53.0,313,211,1.186,'98aa97a3978f9988969496a599b2999399a49cb298b097c995e298e59ab099c998e29ce59aa6999f9a8b9c84988f9b9fa2a79b8f9ca0a1ab9aab99c596dd9ade9bab9fc49bdca0dd9c9b9c949e80a07a9b85a190a88e9e84a195a89a9ca19cba98d19acc9da1a9afa7c7abc29e929e8ba078a2719d7ca486ab81a07ba58aad8a9e98a1b09dc59ebfa098ad9dafb3b2ac9f899e829f6ea1689d73a37eaa79a072a87baf759f8fa89ea8b5a9aea08fad96b0acb3a59e819d7a9d669e5e9b6aa273a86e9e69a768ad5e9f86aa89ae9faf98a086ab96adadb0a69d7a9c7399609a589864a066a55d9a64a25aa54c9e7fa87bad91b08c9f7fa893a8ababa59770956a91589150905c97539a45935b974c983d9974a476a98dad8a9a74a387a59fa99a936691618b508a488a548d448e368d538f438f349569a173a788ab859669a178a68eab8b915e8e5a864d84468650863f84308850893f87309360a062ac6cae669460a263ad6db1688e578a56804f7e4981517e407b32835182407f3390579a46a53ba53391579b46a73ca734895286547c5478507c54784574387f557c4578398b4f8b358e1e8a188d4f8d36901e8d19854e8252785874587958744a6e407c59774b724186497e3677217222884a7f3679217521814b7f51765d735f775b705069487a5c74516d498146743f6934653a8347763f6b3468397c4b7c5276627366765f6e576653796071586a547c456f4a624c60547d45704a644c6354784b79527766756c76616d6065607a6271606a6176466c556162616b78466d556262636b744d76537965796d78616f66686c7b6173666c6c714a6a606374647b734a6c606474677b705173537b607d66785c71676b717b5c756770716c506969648067866e506b69668069866b566f5579567d5a755570646d71785574637271685866726289658f695868726489688f675d6a58735077506f526c626c7072517161716f6461637b5e9261976661647a609264976365645f6c506f4d6853676468716b536c636d71616a5f845a9a5da0626a61835c9a5fa05e6f5f6864566751615a62696575645966696a765d745d8e58a45baa5f745e8e59a45daa5a7a5a725e5f605a5b645e71627a5e636172667d597f5c9957b05bb55b7f5c9958b05cb556875680586d5a6656715a7d5f8458705d7e6388558d5aa556bd5ac0578d5aa557bd5bc151985190537d56775182568d5b925481598f5f97519d58b354cb58ce539d58b454cb59cf4da94da14f8e51884c93519e57a44f9254a05ba94dae55c351da54de4eae55c451db55df'},
['1_wallroll']={'wall',217,61.32,329,211,1.194,'9da19c999c819e799a879b9a9eaa9e869e9aa2a99da79cc599e19de59fa79ec59ce1a2e59f9b9e939e7ca0749c839f96a4a39f80a491aa9d9fa29fc09cdba1dda1a1a5bda1d9a7daa290a187a171a2699f79a38aaa96a273ab7eb482a297a4b49fcda3c9a394aeaaadc6b0bfa485a37da367a55fa16fa680ac8da468af6eb86fa58da7aaa2c2a5baa689b19fb8b8b8afa57ba473a35ca554a164a676ac83a55eaf61b862a582ac9daeb8aeaea67fb294b9aeb8a4a570a468a352a54aa15aa76bad78a553af56b855a578ae90b6a8b49fa675b287b2a4b49ba569a461a44aa642a251a860af6aa54cb04db94aa570ad89b4a3b399a66eb084ab9eae98a05fa056a13fa3379e43a74aaf49a245ac42b53aa164a57fa39ba696a265a980a198a6969c549c4d9e39a0329b36a430ab249e43a83faf379b569d6c938095829d5ca0759586998d974a97469a399e349831a127a7199a45a447aa4496499b578e618e6397539c61906e927592439240973a9a3895309e27a51c9647a04ea752923f9d4290489147924a9d4f9456965c8d3d8d3d933e973f91329a2aa324914a9a52a3588d369c36923594318d439b4396419a458839883c8e4592488d38942e9c2c8c4f93509b50883098338f289222873c973e953299348336833c884d8c5388428f35953085528b4b9343842d93368c228f1a8235923d922896287e357e3d82538559824c893d8f347e5185448c3a802e8e3a88208c187e308c3c8f21931f7936783e7b527d597b5283458939784b7f3d87347b32893d86238a1e792e87398d1f911c7438733e744d765174537d4b844071417a3582327639843e852c8a2a753083358c2391206f3d6e3f6d446f466d4f764e7e486c3775317d3171418042853b8a3d713580358b30902c6a426941683d693c674a705178516732703079336c4a7c4a824f87536c3d7c3e88428d3e654a6446623b643762486a54725a63336c347535675277577c6581696747774d8059865660535f4e5e3e5f395d4b64596c615f38683b713a625c7066737a787e6353715d76707b6f5c5e5a5759455b3e58505f5e67665a4164466d455c6769786a906e955e606a716b887189576c5664554f574753585a66626d564f60546a545774608c60a664ab596f628662a167a4527c5174525d54564f6556725d78525f5c66666652835a9d58b85cbd54805c995ab560b84d8f4c864e7050684b76528359884e73587a617a4d9556ae52c956cd4f9459ab55c65aca48a1479949834b7b46894d96549d4a8653905c9248a852c04dda51df4aa754bd50d855dc'},
['1_wallside']={'wall',217,60.05,239,210,1.184,'82a2829a8284827b7c89799c7bab88888b9b8cab7fa97ec67ce17be586a887c587e18ae5839d8295827e82767b847a957c9e88838b958ea180a37fc17fdc7edd86a389be89da8ddb839183898273826b7c797c857c8188778c888f8d809880b582ce81ca87978ea58bc08fbb8487837f836983617c6f7c797c72896d8d7c907b818e7fa982c180ba878d90908caa8fa3847d8475845e85577d647d707d6b8a638e6d926781837f9483af80a787838e8b8ba58d9d8473846b8654874d7f587d647d5f8c5a905c945280787e7e82998091877a8a8e86a989a0846c8564884e8a4681507f55804d8d559351984580707d747f8e7d878673868e7fa6829f836085598a458d3e8343833f85328f4e96479c3c7f637a70768b758584687f82779779948255844f8c3e90388639882f8c20904997449f3c7d5574676c7a687a825d797370816f87814b84478e3b923789338d29931c90479747a0437c4a735769616462805476626c6b69737f4483418f3b93398b318e2995218f47934c9b4e7c4077446a4a65497e4b78506b56685c7e3e823e8f3e933f8c328c2c91298c4a8b4f8f537b387d386f376b337b447c446e436a477d39813c8c4490478c388a308a2f884e834e834c7c318234742a7224793d7f3f71356d367c377f3d874c8a528a418835863281527c4a7c417c2e83367923791b78367e3e742a71287b367c3d7f528159854b863c83357851774479397d2e823a7e217f1977317c3d7723751d7a36793e775376597d5182448239714c733d78347e327f3d8223851e782f793a7c1f7c187939763f6f4e6d5375537c4a803f6b43713678327d387d3f872b8b29793079368322841c783d743f694666486d50774e7d476939713279327c417d428b398f3b7a357c368a2d8c2977437242673f643e694c725179506a3473327a357a497e4a8d4d8f517a3d803e8e41913d754a7247673d6439674a6e55745a6c3475367c3977527e568c628d667a47824c8f5892567453714e6840663a664c6b5b6e646e39773d7e3e755c7d658977897c7952825c8d6e906d735e71586a46683f66516863696f70427948814973677b77848d8492785f806f89858d86726b70646c4f6b486759656b6478724f7c57835a7173788a7da37da8776e7d84839d86a0717b70736d5d6d56686564766083745f7d69846f6f82739c76b775bb757f7a987cb380b6708d6f856e6e6e67687563855f9174717c7d84846d9371ad72c771cb749277aa78c47bc86fa06e986e816e7a688763985fa474857b93829b6ca66fbe6fd96edd72a575bc75d779db'},
['2_accuracy']={'',217,97.0,98,209,0.783,'5f8b5e7f5c605f535d625a7b5c935e665f7f66945e915eb957df5de45f915eba57e05ee55f8b5f7f5e5f62545f625c7b5d945f65607e66955e9160b959df5ee55f9160ba59e05fe55f8b5f7f6160665561635f7c60956265627f67965e9262b95bdf60e55f9163b95cdf62e45f8b5f7f626067566263627d65956365647f6a965e9263b95ddf62e55f9164b95edf64e45f89607c635d6853636066796d8d6362687a718f5e8f63b65edd63e2608e65b660dd66e1627f627365546a4965576d6a767a66596e6d797c618565ad61d466d9628567ac62d469d86477656b674c6c41674e725c7d646850745f8167637d68a563cc68d1657d6aa465cb6bd0676f68636a446f396a47764e824f6b497851865466766b9d66c46bca67756d9c68c36ec869696a5d6d3e72336d40794285406d427b468945686f70956abb6ec2696f72936cba72bf6c636d577038752e703b7c3b8836703c7e3e8c3b6a69758c6eb173b96c69788a70b076b66e5e70527333782973367f368b32733881398f366d647b8273a778af6e647d7f75a47aac715a724f76307b26763382348e317634843792356f618177789c7ca4716083757a997fa07357754c782d7e23783084349032793187379437725e856d7c91809a735d876b7e8f83967555774a7b2b80217b2e873592367b2f8938963a745c8966808a8493765b8a638188868f78547a487d2a83207d2d8837943a7e2e8a39983e775a8b618386888f785a8d5f85848a8c7a547c487f29841f7f2c8939953f802e8c3b9943795a8e6187878c8e7b5a8f5f89858f8b7d557e498129861f812d8a3b9543812e8d3e9a477c5b90638c8b91917d5a92628d89938e7f56804a832b8720832e8b3e964783308e419a4b7e5c926990919596805c9467929098948259834c842d892284308c41964b85328f449b50815f94719399999d825e957095989b9b845c855086308a2586338e459851873690499c558462947a95a29ba68562967996a29da48760875488348c298837904a9956893a924e9e5b8666958495ac9baf8766968396ac9dad89658a598a3a8e2e8a3c92509b5d8b3f9453a061896c958d94b59ab88a6b968c95b59cb78c6c8c608d4091358d4394589e658e46975aa2688b72959593bd99c18c72979594bd9bc08e758f69904a943f904d9762a070914f9964a4728d7b979f93c798cb8f7b989f94c79aca917e9172935397489356996ca17b94589b6ea67d90849aa893cf99d491849ba895cf9bd39387947b955c9a51955f9a75a28696619d77a887928d9cb194d79add948d9db296d79cdc'},
['2_back']={'',217,94.08,180,208,0.87,'8c8e8c828a648d588a66887e8a968b698c8294968c948cba85df8ae58d948bbb85e08be58c8e8c828a648e588b66887e88968c698b8291988c9490ba8adf8fe48d948fbb8ae090e58c918c858b678f5b8c69888187998c6c8a858d9c8b9795b990df95e48d9795bb91e197e58c928c868b688e5c8c6a8a838c9b8b6d8b87909e8b9896ba93e098e58d9897bb94e19ae58b8f8b8388658a5989668e7d968f886b8f8099918b9595b695dd9ae08d9596b796de9ce089828776815a824d82598e5f9a5e825f8f659c63888795a599cb9fcb8b8797a69bcca1cc86728368794f79437a4d843e8c2b7b5586468f338677978ba1aea6ab8977998ca2afa8ac83687f5f724d7042724a7632771a75527a3b7c22846b986fa68cab86866c9a70a88dad86815f7b5a6c4f68466c4b6c32691a7053713a6f228261944fa662aa5a84629651a864ac5c7e5878566855634e6750663762206d576d3e6827805788339b3c9e3282598a359e3ea1347b517554665c60596558633f5f286b5d6b45662e7d4e76298a278c1c8051792c8d298f1e794c745367646064645f62485e326c636c4c6536794768327b247b187d496b347e267e1b76487252696a636e666562505e3d6e686c51643f7642614271286e1d79446543742a721f734671516c6d6775686963565d4870696d56634872405f4e6a2d66247640634f6d2e6a25714471506f6e6c786b6b635b5d5173696e5963516f3e605964335f2d723e63596833632d6e44704f736d71796f6b655f5e5b7667705c645a6b3f6262603b59386f3e6561633a5e386b456f4e776878757368676160647962715d6562684165685c4556466b4068675f435a4569476e4d7b5e7e6a76606a62636d7c59725d686a6546676d5952535768446a6b5c505756664b6c4c7c50815978546c6068737b4d735b6c6f624c68715663526c64496b6e58605569634f694b78427f4475466e5b6d73774173587170605368775477528362506a745674557f6155654d713878366f3d6e55716c713b7154756b5e5b667f548e54995f58677c558b56965e5c615269376f30683b6a527164693b6d5375675c62638854a358ad5d60638655a159aa5c655d59613c6732613f66526e606240695673675b6b609157b35bba5b6a609056b25cb9596f5a635c45613a5c4862596b625d4a655e6f6c58755f9a59bf5ec459745f9a58bf5ec4567d577158525d4858565f65696d5958616b6c78568360a559ca5ecf57825fa659cb5fd0548b547f55605a5655635c74667e56655e7a698753915fb158d55ddb54905eb357d75ddc'},
['2_back720']={'',217,73.74,4,210,1.13,'24a12498238025772382219523a7248524982aa824a624c41fe123e525a624c41fe224e524a12498238026772482219521a82484239727a924a627c422e126e525a627c423e227e524a3259a258228792584219620a92586229822ab24a82ac425e129e525a82cc327e12ce426a1269827802b772882249523a72783249624a925a52ac225df29e326a52dc128de2de22d952d8c2d74306b2e762e8a309b2d78308b359b2c9a30b72dd531d92e9a33b730d535d8358b3482316b3361326c387a4082336f3c774679349039ad39cb3dce36903dac3dca41cb3c823a793464355a34653c6843613767415f48503c8744a048be4bbf3f85489e4cbc51bb447a41723862375836643c623d543d614252433f447f4f9557af5aaf487b538f5ca960a64c73486d3e603b583b673f693a5f435b4650423f4c7a5989659d679e50715d806a936c90546d4f6944603f5b426b47743f7348574a57434f5574637f728a738d57686573747d767c5b6857674a6245624b6d53774c824c5952624a685e6e6d757d747f7b5e626c6a7d6a7e6e63645e6652684d6e546d5e705b8253655c6b587c66657766865b896365617564845b87626b6167665b71587a5b6c656664755f74697068816c5c7c5289408d426e627d598b488f4d735f7066687a668364726a62656b6e7d756f727a71577b4085288524775f80498a308c307a5e7967777f7587737a7266696f7b7d7c6a74757958783b7d1e7a187d5c7c3e81217e1e825e8367867e8488877983677d72837d7f6c797883587c3c7a1f761b805c7941772472228a608d67937b94829773936097638d7d866d88708c58843e7b267b1f865f7e45752d7329926296679f74a375a2719d61a6599a7393649b59925f89477c397d308e60864779387a2f9a659e67a96bae68aa72a46fab6ba6619f57a54a98698d5f7e5a7e57975f8c547d4f7e48a16aa668b161b65eb16dac7ab285ae57a756ac54a071957a868087849f64946d85748673a96fad6ab65bbc58b764b477b889b457b161b569a876a08d939d95a5a76da0859395959ab175b46eba5abf55ba5fb870bb80ba5bba6ac077b07bad99a2afa5b7af77ad95a2aca6b2b97dba74be5dc357be60bd71bf7ebf61c271c97db882b8a0b0bbb4c1b880b99fb1bab6bfc085c17cc464c85dc367c377c683c468c977d182c08ac3a8bdc5c0c9c089c4a7bfc3c3c7c891c988ca70ce68ca73cb82ce8fcb74d182d98cc896ceb2c8ceccd3c895d0b1cacdcfd1d09ed095d27dd575d280d290d69dd281d890e09acfa3d8bdd2d9d6ddd0a3dabbd4d7d8db'},
['2_backfull']={'',217,75.96,212,211,1.006,'979f9796967d9873967e949296a5978297959ea697a497c392e196e598a497c392e297e5979f9795967d9973977e949293a6978197959ba797a49ac295e199e598a499c395e29ae597a09897987e9b759880939291a69982979598a997a59dc299e19de598a59dc398e19de597a09896997e9d759880949391a69a8298969aa997a59dc399e19de597a49cc398e19de5969b979297799a70967b958f97a1987d9c91a2a196a09cbe99dd9de196a09bbf98dd9de094919388916f9365907195809c8993739d7ba87c94969bb39bd29fd494969bb39bd3a0d491878f7e8968895e8869906d97678c6b95619c52928b9ba49fc3a3c3938b9da4a1c3a6c28f7e8b778266815b816787658a5886678b558d418f829b97a3b3a7b191819e95a6b0abac8c7688717d657a5c7b698167805a81638450823d8c7b9b89a79faa9d8f779e83aa99ae948970846d7866745f776c7e6f7b657d607f507b3e8a759a7ca98aab888d6d9c72ab80ae7a876a826a7569706475727d767973785f7b53744788709870a974aa728a659963a967ab6184667f69736e6d6d75787f797c7e746177596f56876c9664a65da85d865e9457a44fa54c81637d6872756d79767e81788283706975626f6986669358a145a347815b8f4d9c3b9d3a7f617c69747c718479808273887f7173776b767883608e4b97309b317e5a8946922b952b7c5f7b697781788a7c81806f8a75757a7c6d827b7e5c864089218d1f7b5a843f86208a1e795f7b697c8080887d817c6e866f7c7a82688c6f795c7b3e76207a1b795a7c3b781d7c1877607a68817b86807f7f78737f748271845f8e6074606f47652f662b7759723f68276c217462786783728975807c777979808466825a8a5971666659584a574b745a694d5c3e5d3b72667667836888698073777c788c825d7e5b835e6e6b616e526a5170705f6463545f54616f6a74677f5f855f7f69787a798d7e587a5f7e676c706182518952926d67627a538154876c6f70697a597f577a6177747986785777647b706a74639055a157aa6b70648b569c59a46a756d6d73587853735d736f777e725a746a7977687a65995bb15eb9697866985baf5fb6677d69746d5c71556d5f6f6f757b6c5f706f777c668167a15fbd63c3678167a160bc64c16486657c68646c5c68676c75727d68686d787583638a68a962c666cb658a68a962c767cb6292628864706868647369806f8764746a84738f619769b363d067d4629769b463d168d55f9e6095617c6474617f668d6c95618067916f9c5fa368bd62da66de60a368be62db67df'},
['2_backroll']={'',217,96.85,4,217,0.817,'789278867866745b7869737d6a8b776c6f80638c79986db974df6fe477986cba73df6de47b927b867b66775a7b69757e6d8c7a6c7280668c7b986fb976df71e47a986eb975df6ee47c997d8d7e6e7a627e7077846d8f7d73748767907c9f6db972e06de57b9f6bb870df6ae37eae7fa282847f77818678966d948089759a68987db469b96ce166e57cb467b86ae063e37fc881bd869f849286a17aa9729984a577ae6ca07ecd6bba6be265e47cce6abb69e462e47fda83d18bb68aa88ab77fb57d9e89bc7abc75a77ede73bb6ee268e17cdf70bf6be664e480e285db8fc490b78fc485b98ba38dca7fc280ab7ee47cbc71dd6bd97ce678bf6de167dc80e486e093d096c493ce8dbb98ac90d585c58bb47ee485be74d570cd7ce77fbf70d96bd180e587e496dc9ad296d995c2a2bd92e18ccb95c47fe38cc478cd76c27ce587c373d170c680dd87e096e29cdb97de9cc8a9cd91e591ce9bd37fd991c57dbf7db37cdc8cc278c376b881cb86d294dd9adb96d9a0c9abd78fdf95cc9cdb80c694bc82aa849f7dc890bb7dae7ea381b084ba90cf96d192caa0c3a7d88bce95c698db81aa96ab878f8b857eab92ac82938589819982a589c08fc78dbc9ac19dd885be8fc28fda8293979d8c7b91737f9392a1877f8b78818b809882b685c085b391c290da7db286c282d9848696989171976c8085909e8c77917381887e937ab07bbd7eaf85c581db76ab7ac273d78483959c96749d7381828ea2917a967a818e7c9773af72bd77b079c972dc70aa6fc366d6858b92aa9b86a18982898bad958a9a8f819d7ba26db26abe71b56fcd67de6cae66c55bd4859c8fc09ea4a3ab829a89c099a69dae81ae7baf6bb565be6eb869ce5fdc6ab161c555d185af8bd69dc6a1d083ad85d599c69bd181ad7baa6ba464aa6ea967bd5cc86ba261b454be85b085d89ad59ce183ae81d695d496df81a07c996d8a668b708f68a25ead6e8a639a56a484a480cc94d594e182a27cc990d28fde81977d8e71786a74737c6c90619b7279688b5b95849d7cc28dd78ce2829b78bf8ad387de81937e88766d6f6677717085669176706d83618f839979bc87d984e3819875b984d580de81907f857a67745e7b6b74806a8d7a6b7280668e829777b982db7de3819674b67fd87ae0818f80837d6379597e67787d6f8d7d68767f6c90829577b87fdd7ae4819475b67cdc76e1818d808180617c5680647c7c748f7f667a7f719282937ab87fdf7ae4809378b87ddf77e3818b817f82607e548262807b7b9281657e7f759382917eb983e07de580917db982e07be4'},
['2_blansh']={'ledge',140,47.46,237,218,0.966,'9a689a6299529a4c99539860996c9a559a629e6c9a6b9a7e979199939b6b9a7e97919a949a689a6299529b4c99539860986c9a559a629c6d9a6b9c7e99919c939b6b9c7e99919c949862985c984d9a47984e965a95669850975c986898659d779a8a9d8d99659d789b8b9e8d965b96559645974096479453945f964895559661965e9b6f99839c85975e9b709a839d859454944e923f94399340944c96579342944e985994579869987c9b7e95579969997d9c7e924e91488e3a8f348f3a934299478f3d94459a499251976299759c75935198629a759d7590488e43893789308a368f3595318a3a91399735904a97599b6b9e6a914a98599c6c9f6a8e448b40843883338537882f8c27863b8c34902c8e4697519d60a05e8f4698529e61a15e8b428840813d7e39803b82328328833f87368a2d8c4296499f52a14e8d439749a053a24e894086417e447b427e417e397e318144843c86348a3f943f9e419f3c8b409640a042a13d874084427e4b7b4c7c497c427b3c804b8344853e883e91369b319b2b893f93379c329c2c854083457e527b547d4f7c4a7a458150834b8546853e8d319525941f873f8e3196269620834281487f567d5b7d557c517a4c81548350854c823f882e8d1e8b198440892f8f1f8e1a8045804b805a7f607e597c567a528258835485508042822f861c83188242842f871c85197e497f4f815e81647f5d7c5a7a57825b845785547d467d327d1f7a1c7f467f327f1e7d1d7c4e7d538260836680607d5d7a5b835d845a84587a4b7739742671257c4b7938762574257a547c588361846780627d607a5e835f835d845b785272436c3369347a5173426d326b34785b7a5e8262856780647d6379628260825f825e765a6d516445624977596e4f6644644875637964816384667f657b657766806280637f64736469615f5c5e6275626b60615b6060736c766b7e6581667c67786a746d7d657d697c6d716e68745d765d7c726d69725e755f7b717774737a697d67796b75717277796a79717978707968875f91609670786986608f61946f82717d7570786c7472727a71817572767b78836e856b9864a766ac6e846b9764a666aa6d8f6e89707a72756f7c6f84718c707c7286768e6c926da668b76bbb6d916da568b76bba6b9d6b976c886e826c896d9270976d8a6f94749b6aa06db36ac56dc86ba06db36ac56dc868ad69a769986c93699a6ca26fa76a9b6da472ab68b06dc16ad46cd769b06dc26ad56dd766be66b867a969a367aa69b36db967ab6ab66fbd66c16cd168e36be666c16cd268e46be7'},
['2_bomb']={'water',178,51.37,174,219,1.095,'5b8d5b8759765b705a77588559925a795b875f925a905aa557ba5abc5b905aa657ba5abd5b8d5b865a765c6f5a77598459915b795b865d925a905ca558b95bbc5b905ca559ba5cbc5d805d795e6960635e6a5c775b845e6c5e795f865d8360975dac60ae5d8361975eab61ae6072606b615b6355615c616a6276615e626b65775f756489619d63a060756588629d659f6365635e634e6648634f675a6b636450685b6d646268667c649167936368677b65906892655966536642683c66436b49714b66456d4b744d655d697168866b88665c6b7069856c876850684968386a3268396e397336683b703b773868536e656d7a707c69536f646e79727b6b476b416a306c296a31702d74266b33723078296b4a7457736d766f6c4a7556746b776d6e406d3a6c2a6e236c2a7226761d6d2c74287a206e447849785f7b616e447948785d7c5f713b70356e25701e6e257422791a6f2776257c1c713e7c3d7b527e54713f7c3c7b517f53733873317021721a712277227c1a712479247f1d743b7e337e48814b743b7e327e4781497636752f7320741973207923801e74237b2481207638802c804283447739802c804183437935782f751f761875207b24822376227d26832479388128823e853f7a388128823d853f7c367a307721781a77217d26842678247f2885277c398327843c873e7d398327843c883d7e397d3379247a1d7a247e29852a7b27812b872a7f3b8428863d8a3e803c8528873d8a3e813e80387c297c227c2a802e872f7d2c8430882f8240862c89418c418340872c89418d41844682407e327f2b7f32833689377f3586388b37854888348b488f48854989348c498f498751854b813d8136813d85428c42824089438d4287538b3e8e53915388548b3f8e5392538a5f8859844b8444844b884f8e4f854e8c5190508a618d4c916094608b618e4d916195618c6e8a69865b8754865b8a5f915f875e8e61925f8d70905c947097708e71915c947197708f808d7a896c8965896d8d7094708a6f917295719082936d968199819183936e97829a829293908d8c7f8c788c80908396838d82948598849395958099949c94939596819a959d9495a793a18e938f8c8f9393979997909697999b9895a998949ca89fa796a999949ca9a0a898bb96b691a891a191a895ac9cab92ab99ae9dac98bd9ba89fbca2bc99be9ca99fbda3bd9ad098ca94bc94b594bc98c09fc095bf9cc2a0c19bd29ebda1d1a5d19cd29fbea2d2a5d29de39bde97d097c997d09bd4a2d498d39fd6a3d59ee5a1d1a4e5a7e69fe6a2d2a5e6a8e7'},
['2_cork']={'',217,81.85,95,209,1.042,'579a578f5575576a5576538c55a0567a578f5ea1579f57c051e055e5589f56c151e156e55799578f57745a6a5776568b589f5879568d59a1569f58c052e056e4579e57c152e157e55799588f59755d6c5a775b8a5f9a5a795589549c569e5bbf53dd57e2579f5ac056e15be5579d58935a785e6f5b7a6086678c597d558e56a056a15bc154e159e457a25fc05fe264e5589b599159775d6e5b7663766b71597e59915fa1579e5cbd5adf5fe059a165b66ad470d45b8d5b83596b5c625b67635c6a4d59745f84688c5b8f62ab64ca69c95c946c9b78af7dab5f7e5d75586159595a5a60486434586b617369735e7f68966fb174ad608671808188848162745f6d575e565758555d405d2b58696069656362746e85789b7d96647c756e8571886a656c6167565d54575753593e582858675f615f5a666a7475818785806872786088648b5d68646461575e535956555940552c5a665d5a5a5269637a6988778b6f6c697a548a5c8d546b5e665e5861545d575a5b4655355c645c5356496d5d7f5f8f6b92636f5f7c488d52904a6f59695b5c6456625c6261515b445e615d4c5441715a83579560985971577e3f9046923c72566d5a60675a67636a6b5d6856605f6049563f7657874d96519a4b735080399038922f755371596669616b6c6f76647864645e674a62447a5587448e3e9339744b82348b2c8e23785276596e6a6b6f73727d67856b6a5e714c74497c53843d832f8829774982318024831b7c517b59776a786f7a7280688a6f765d7c4c854a7d53803c78297c257b487f31752178187f5280598267866c8271816a8a74835a854a904a7d557a416f2d712b7f497b356d22701b825485598d6292678a6d846e887c8f568d4a954c7f59764d683a673b834c783d69296a2785588a5a965c9c609267897089849752914c9454815d745e645062568551764a663c653e895c8e5b9b56a158995f916e90839a509353946085617873677065798759765f645c63638c62915e9d50a34f9c55976497749b50965c976b8a678185708e709889637b776a826a8b8f6993619c4ca1489b4f985a97659a519a619e6f8e6d8b8f7ca27eac8d6d858b77a27aaa92719568994f9e479950965b956599549d63a4709176949888b28cba9276909887b68cbc967b977098569d4d985897669872995ba069a87495809ba093bf97c4968099a194c299c69988997d9a639e599a659b759f829b67a276ab7f988da1aa9ccaa0cf998da1ac9dcda2d19c959c8b9d71a0679d739f84a5909d75a485ae8f9c9ba7b5a2d6a6db9d9aa6b7a3d8a8dc'},
['2_dash']={'rail',217,89.98,221,212,0.792,'3b923b87396a3c5e3a6b388339993b6f3c86439a3b983bbc35e03ae53c973abd35e13ae53b923c863b693e5e3b6b3882389a3c6e3d86449a3b973ebc38e03de53c973cbd37e13ce53b923c873d69415f3d6c3983389a3e6e3f86469b3b9840bb3bdf40e43c973dbd37e13de54087417c435f47554362407940904363477b4e8e3f8d46b041d446d9408c42b23cd542d94679476e49514e4749544a6c4d814a56506b587d457f4ca248c64dcb467e4aa344c74acb4c6b4d604f4353394f46535c596e4f48575b61694b71559251b656bb4c70549350b755bb525d53525334572a5337594a615954395d4b68575163607b5da062a4536262795f9e65a158525847572a5a1f572c5e3e664b582f61406d4b58586a616b87708859586c5e6e8374845e4c5d415b245d185b2662376a445c2a653b70475e52715479767e745f52724e7a70806e644e63435e26601a5f28653a6d48602c693e734c64537854856d8a686553784a85658b606a5a684f62346428633569487059643a6c4d765d6a5f7e599067935e6c5f7d4f8e609357706b6d616746683a67476d5b746d694c7060797171708260965f97557270815a955c97517678736e6c556c486c55726a797c6e5a766e7e7f777d8666985a984e787e86649858984d7c7d7973715a724d725a76707d8374607a7583867d818b689c569b4b7e828b689c559b4a827d7f737859794c785979717f867a5e7d75858782819168a257a14c84829269a355a24b887b85717f56804a80577d6e7f85815c7f7285868880996cab61ab558a819a6cac5fac548e7b8c70875488488755826c8183885a846e86868e7fa073b372b5688f80a173b571b666937a926f8f5291468f548869847f90588a6c8883947fa77bb989bc81957fa87cba8abe8199749969974c9941974e91648c7a985292678f7d997aac81b99cbe989a7aad82ba9ebf999f6a9f5f9e42a2379e449a5a98719f479c5d9b739f70b083b6a6bba5a070b183b7a7bda5a562a556a639a92ea63ca452a468a63ea554a76aa467b184b1a9b6aca567b284b3a9b9aaaa61ab55ac38b02eac3bac51ae65ad3dae53b168aa66b288aeadb4b1ab66b388b1adb7b0b067b15cb23fb734b242b257b669b344b459b96daf6db690b1b4b5b9b16cb690b2b5b8b9b672b767b84abc40b84db862bc74b94fba64bf78b578bc9bb6bfbbc4b678bc9cb7c0bdc4bc80bc75be58c24ebe5bbe70c282be5cc072c586bb86c3a8bdccc2d1bc85c3a9bdcdc3d1c28fc283c366c75cc369c37fc792c46bc581ca95c194c9b6c4dac8dfc294c9b7c3dbc9e0'},
['2_doubleback']={'',217,78.85,208,211,1.315,'969c96929479976f957b938f95a3967e96929da396a196c191e095e597a196c291e196e5969e9694967a9970967c969198a4977f98939da696a39cc196e09be597a29dc297e19ce5969f9795977c9a72977e98929ca597809a95a0a696a49ec198e09ce597a49fc19ae09ee4969f9795977c9a72977e98929ca597809a95a0a696a49ec199e09de597a49fc19ae09fe49597958d94739769947597899d9a9478988c9f9c949b9db899d89ddc969b9eb89ad89fdb9288917f8d668f5b8e679773a1778e6b9777a27b918d9da49ec5a2c7938d9fa4a0c5a5c68f778c6f8559854e865890539846865e92599a4c8f7ba07ea69daa9c917ca17fa89dad9b8c6b88657d557c4b7e5386458931805a894c8c388d6e9a59a473a86f8e6f9b5aa674ab6f8861835f7758735077557c437a2e7a5c80497f358a618c419a509e498c638e429d51a04a8558805b74626f5f735e744a703778637a4e763c87567c3c8d3b8e3189577f3d8f3c913382517f59776d7371756971556a477b6b78577049824c71477f337d2a854d74488234802b7f4b8055816e7e787d6c745f6b59836a7b5e71597d476f5973396e3480467259753971347c47804d8a5e8c68865f7b5f73658b59815c7763794576656c4b674d7c4378646f496b4c79447e428b3f9143894381517d628b3d854e806076468160705c6d657844825e725a70637643793a7f24851f7e287f3b844c7f26833a864c754886467a5e7c67764787467b5d7e667343713a6b236c186c24742c7e306d28782e813174467d2b804b854c75477f2c824c874d70446b435e3f5a385e3c65326d2562426b35712772436b257a327e2b74456d277d34802d6d486a4f61615c635f5d5e495d37655f654b61386d435d3c6b2b6a217044603d6e2c6d236a4c6b566d6f6b79696d6061575a6f6a675f5c5968485b5c5d3c58386b475e5c603b5c3867526b58766679707367676b607877626d68647663516272575a525e664f65705a57565c645a695876547c5873576d686d7d75537166717b615d6a795975577f625a6b765a735a7c6163645c6e4a74486c4e6c6272726e4c706177715f686b7f5c8e5e9860666c7d5d8c5f955e6f6065644d6946635067626f6b65516b63756c5d74688d5ea762ae5d73698c5fa663ac5b7e5b745d5b61525d5d626c6a725d5f666d70745a83649e5ebd62c25b83659e5fbc64c1588e5884586a5c61586d5e7a6680596f627c6c82579362ad5ccc61d0589363ad5dcc62cf559f5595557b5972557e5b8c629456805e8e689554a460bc5adb5edf55a461bc5bdb60df'},
['2_doublewall']={'wall',217,59.3,340,207,1.403,'a5afa5a7a394a58ca395a2a5a3b4a498a5a7a9b4a4b2a4cba0e2a3e5a5b2a4cba0e3a4e6a6a9a7a2a68ea887a690a99eafa7a792a8a1aeaca6ada6c5a2dda6dea7adaac4a5dba9dca99ea996aa83ac7caa85b08eb78aaa86ad95b59ba9a1a9baa4d0a7cca9a1b5aeb5c6b7c1ac94ac8cac79af72ac7bb383b97dad7cb18aba8aab97aeafa8c3aabeac97b99ebfb1c0aaac8aac82ab6fad68ab70b17bb876ac72b37abb75ac8db59cb7b3b7adac8db997c0aac1a3ac80ab78a965ab5eaa66b070b76baa69b368b95dac83b787be9cbf95ad83b695bbabbca4ac79ab71a75fa857a860af63b55ba962b05bb44dac7cb679be8cc086ad7cb58fb5a7b7a2a76ca565a153a24ba253a951ad45a357aa4ead3fa76fb36eb984bb7fa86fb47cb394b690a15ea0579b469b3e9b46a342a6349c4aa443a734a261ae5bb074b373a362b05faf78b3779b52994d933d9335933d9b389d2995419d3b9f2c9c54a441a859ac599d55a643a95bad5a96499245893d88368a3b903290238c409336942797499630a041a33d984a9832a142a53e90418c4382467f4382438535822686478939872a913f882d952e962793408a2e972f98288a3b884183517f55814e7e407934864f84417e368a377d378626851f8c387f37892687208437863e89508858864f7e4878458a4d84477b4482347a47792f752d85347c467b2e782d7e3582378c3b8f40893d82447d4d8c388641804c7c36804d754272477d34814c7641744679367b2f8121851e80247f32824081228231843f7739843c7a4b7b527838853b7b4a7d51733871316c216d186d2173267b286e2476287d29733a7a257d3c813d743b7b267e3d823e6d3c693d603e5c3b5f3c63316825634068346b276e3a6627732a7424703c6828752c762567426649625a5f5f60585d4a593f6558624a5d3f663e5a42612f5f29693f5c43642f6229614a64506a5f6a67675f5e5d57626b5c635b5b605f485a5f5548514961475c5d574754485c545f5469566d5a67586163607369546460636f59555d6c51654f6c5a545f6b5264516a5660595c6150654f60535f63636f60516160666d54635d75517f528655625e74527e5485506f526855575952555958675e6f55595a67616f4f7358845198539d507259845198549c4a824b7a4c674f614c69507456794c6a52755a7b4a8651994db150b44a8552994db051b34496448e457b4774457d4a86508a457e4c88548b44994cac48c44bc745994dac49c44cc63fac3fa43f91428a3f93449d4aa03f95469e4ea23eb047c142d746db3fb048c143d747da'},
['2_droptuck']={'ledge',140,47.84,239,218,1.007,'9c689c629b539c4c9b549a609b6c9b559c62a06c9b6b9c7f98919b949c6b9b7f98929b949c689c629b529d4c9b549960996c9c559b629e6d9b6b9d7e9a919c949c6b9d7f9a929d949a619a5b9b4c9d469b4d985896659b4e995a996699649c77998a9c8d9a649d77998a9d8d9759985399439b3e99459651955d99469751975e965c9a6f96819984985b9a6f97819a849551954b963b9836963d964a9855963e964a995694549767947a977c95549867957a987c924b92459135922f9136973c9d3e9138973f9d41924d975e95729774934d985f9672997490458e3f8a328a2b8b31902b93208b34922f9526904797559568986b914798559669996b8d408b3c8532842c85308725861886358a2a8a1d8e42974b965f99618f43984c97609a618b3d883a81347f2e8132822580198336852a841e8b3e963d97519a518c3f973f98529b53883c853a7d367b317d347f287e1c7f38832c8320893c902e963f993d8a3d923097419a3f863b823b7b3a78367a387d2d7e217d3c80318224863a88269130932c883b8a289232952e833b803d7841753f783e7a337c277b417e367f2a843a7f28892a8a24853b81298b2b8c25813d7e41774974497647773b782f7a497b3c7b30813a7830812a8124823b7a31832a83247e407c4578527555774f754473397b50794476397e3d733c7b2e79297f3d753c7c2e7b297b447b4a7a59785e7857744d70457c56784d73457a417149743672327c4173497635733379497a4e7d5d7c637a5c74566f527e5a78557251774670556f416b40794672546f416d41764f79537f5e80647c5e755d6f5f7f5b795b725d744e706069526654764d725f6a526855745677587f5c81617c5e766371697f5a796073677256706a6667656c735571696767666c715f745e7c5c805f7b5e766773727c5b786575706f607074667a6680705f7073677a687f6f687266795e7c5f7861756c7479785f766b76776d6b6f7e678a688f6e696f7d6788698e6c736f6f7564786374677273737f74667472767e6b766e896696689c6c756e886695689a6a7f6c7a706d736a6f6f6f7b7185706f717b748669826c9565a467a969816c9465a367a7678c68876b786e746b7a6b856e8d6b7a6d867190678f6aa364b467b8678f69a264b367b7659b659567866981678868926c9967886a936e9c649e68b164c367c6659e68b164c467c662ac63a664976692649966a269a8649967a46bad62af67c163d366d663af67c163d466d660be60b861a963a361aa63b467bb61ab64b668bf5fc166d162e364e660c166d262e465e7'},
['2_flash']={'',217,82.73,211,211,0.962,'9999998e97749a699775968b97a09879998ea0a0999e99c093e097e59a9e98c093e198e59998998e98739b689875968a98a09978978d9aa1999d9abf95e09ae59a9d9cc097e19ce599989a8d9a739e699a75988b98a09b779689949e999d9cbf97e09ce5999da0bd9cdea1e299989a8e9c73a06a9b75998b9aa09d779789959e999d9cbf97e09ce5999da1bc9ddda2e1989499899a6f9d6599719b85a1969b739a899c9e98999cbb98dc9de09899a1b79fd9a5db9589957f9364955992659b6ea46f94699c7aa586958e9dae9bd0a0d3958ea2a7a3c9a9ca927e90748a5c8b518a5c925197408c619863a35d93829e9e9dc0a2c39383a48faab0afae8f758c6c825a814e82588444812f855e9054974390779e8e9fb0a4b29179a374af8eb4898c6c88667c5a79507b577a4173307f5d884f8d3b8e6e9e79a29ba79c8f709c59ad62b05a89658462775b7353765874426b337a5e834f873b8b669c5fa37fa87e8c689147a23aa130865f815f735f6e59725b6f46663877618051833d885e9547a060a55d8a61863f90228d1b835b7e5d71646b616f606c4b623f75657d5480408458883798449b3c875a7d3d7d1b791880577b5c706c6b6c6e6769535f4a756b7a577c43815379348b2f8c25845576406c2268257d557a5d72736d786f6f685d5d5a7671795c78477d506d3f7b29791f80516f4560345d3b7a53795e77787381737569685e6d7a74795f754d794e67516d30682a7c4f6a4d594757507753785d7c777b8278766c71637d7e727a607252754f666263415d3f784e66535554545d7454775d8071827d7c7270756a86826c7a5f71587151676f5d54575774506359515c50667157765c826886717f6a747470878264795d705d6d5569775969557170545f5e4d634d6d6e5a735b815d87637e61756f7384815a775c6f656a5b6a7d5880578a6d595d694b714c7b6b5f705c7e5384557b58746a747f7d52755e706e68616b835c945c9e6a5f5d794d874f9168646c5e774d7d4b76527166737a764e7360737365686a895ea361ab67676087529d56a5656b6863704c764770516d656f786f4f70627475637066925daf60b6656f629157ac5bb36273646a69506e49695468686b7a69546c6773766078629b5ab95ebf6278639a5ab85fbe5f7c60726358684f635b636e677f635c696e717b5e8161a45ac35ec85f8163a35cc261c75c885d7e5f63635b5f66607a64895f6866796e865b8e61ae5bce5fd35c8d64ad5dcd63d159965a8b5b705f675b735c8760975c7562876b93589b61ba5ada5ede5a9b63b85cd862dc'},
['2_flick']={'',217,96.84,251,217,0.9,'b68bb67fb360b653b462b27bb393b565b67fbd94b591b5b9afdfb4e4b691b5b9aee0b5e5b68cb680b561b955b563b57db894b666b880bf96b592bcb8b5debae4b692bdb9b6dfbce4b68eb682b663ba57b665b87fbd95b768ba81c197b594bfb8b8ddbde4b694c1b8b9ddbfe3b690b684b564b958b567b87fbe94b66abb82c397b596c0b8b9debee4b696c1b8bbdec1e3b594b488b169b35cb16aba7bc585b26ebd80c98ab599c2b9bfe0c4e5b69ac4b9c0e0c6e4b59eb293a87aa86da879b36cbb5aab7fb773c163b6a3c5bec9e5cfe5b7a4c7becbe6d1e5b4a9afa1a1929e86a18e9f749c5ba595a57ba363b6acc6c4d2e5d7e1b7aec8c4d3e7dae1b2b7acb29caf97a79baa91978687a0b1989d8e8db4b8c7cbd6e5dbddb6bac9ccd8e7dddfadc5a6c597cd90ca94c887c279be9bcd8fc782c3afc4c3cfd6dfd9d5b1c7c5d2d8e2dcd8a4b89ebc91ce8bd08eca80cf73d796cd89d27ddaa6b4bbb3cfb7d1aca9b7beb7d2bcd4b1999b95a38cbd86c387ba7cc972d990ba85ca7cda9a96ae87c27dc1719d98b18cc683c6788d8c8a9685b581be81b379c973df89b182c77dde8d869c6aac51a9479087a06db157af4d7f847e907fb07cbc7aaf76c874e182ac7fc57ede7e7e85588e34882c827e8a59943790307184729077af76bc72af73c975e279aa7bc47edd6f7f6b57692f622e727e7056702e6a2d638c66976fb270bf6bb36fcc75e271ad77c67ddc6088516c444c3e52648756694a47464d569b5ba368b76ac463ba6bcf73e169b371c87bdb52983e942a882793569641902e822c8c4ba451a860b365be5db765c96fd861af6bc276d247a435ba22c522d14aa238b624c226cd4295489459945f9b56985fa86ab4599163a26faf3e9736bc28d92be3409538ba2bd82fe03c8c4287507a587c4e7f588e639950795b89679638903ab832dd37e43a8e3db635dc3be1398d3d84496e506a477251825b8c486f53805f8c37933fb83bdf40e4389141b63ddd44e1398f3b844066465d406a477d508c406a497e548e379542b83ddf42e4399444b73fde45e2388f39833a643f593a673f7e46913b6941804a94389542b83bde40e4399544b83ddd43e3388f398339633d5839663c7f42943a693e814696389542b83ade3fe4399543b83cdd42e3388f398239633d5739663b7e41943a683e814596389542b83ade3fe4399543b83cdd42e3388e388238623c5639653b7e409339683d814595389441b83add3fe4399443b83bdd41e3388c388037603b543863397c3d9338663b7f439438923eb837de3ce439923fb938df3ee4'},
['2_flyroll']={'',207,86.92,4,201,0.842,'198a197f17631a581765167b17911868197f2092198f19b313d517da1a8f18b413d618da1989197f18621b5718641b7a208d19671e7c288c198f19b314d519da1a8f19b314d619da19891a7e1b621e581b6423722d7c1b662674327a188f1ab314d519da1a8e1ab312d418d81a891b7f1e63225a1e65296833671e672b693766198f1bb312d317d91a8e1ab30fd115d622802576295b2e53295d34593d50295e3659414f218522aa17c71bce228421a914c218c92b762e6c34533a4c34563e4d47403455404c4a3f297b289f1bb91ec12a7a279e18b31cbc346c37633f4c45473f4f494551373f4e4b44553631712c941da91fb333702c921ca31ead3c64405d4a4850444a4b54425c354a495640603339693089209921a43b6731862094229e455d495754455b4254485e4167355445603e6b334262357c238823934360377a2585268f4d5752525e4265415d46684172365e436b3d76344a5b3b71297928844c593d702b772b8256535b4e68406e40674472417c386840743d8035525642682f6e2e7854544467326c32775e4f644b713e773f6f437b41853a713e7d3d89385b524a61376536705d504c603964396e674c6c497a3d803e784183428e3d7a3d863f923b634f525c3f5f3d69654d545a415d41686f4a7547823d893e81418c459742823c8f419b406c4d5a59475b45666e4b5c5749594964784a7d478b3c923e894194489e488b3c9744a345744d6359505b4e66764a655752595164804a8647933c9a3d92409b4ca64e933b9e46ab497d4d6d605a61586c7f4b6f5e5c605c6a894b8e479b3aa23b9a3fa24eac519b3aa647b24c864f7a6b676d6577874d7d6b6a6d6a77914e9648a339aa39a13ea84fb353a239ad48b94d8e528a757878768390508f747c787c829a519e4aaa39b137a93daf4fb953aa3ab349bf4d97559a79887f878a99549f758d7d8e88a355a74db139b736b03eb650c053b03bba4ac64ea05aa77c96869591a258ac769b839c8dab5aaf52b73bbe37b63fbd51c754b73dc14dcd50a960b180a191a29caa5eb67ba68ea997b461b657be3fc439bd43c453ce57bd41c850d452b266b888aaa0ada9b365bd84af9db3a5bc68be5ec444c93cc347ca57d45cc447ce54db56bb6ebf91b4aeb8b5bc6dc38eb8acbdb2c571c667ca4ccf43ca4fd15edb64cb4fd55be25dc477c89abfbac3c0c576cb98c2b8c7bdcd7dce72d156d64dd159d969e270d25add66e969cc82d3a4cac4cfcacd82d6a2cdc3d3c7d689d77ed962dd59d965df76e980d966e474f079d58edeafd5cfdad4d68ee0add8cdddd2'},
['2_frog']={'',217,92.57,89,210,1.006,'589058845566585a566854805697576b58845f98579557bb51df56e5589557bc51e157e5588f5883566559595667547f5697576b56835b99579559bb54e059e558955abb55e05be5588f588357655a59576756805897576a5482569a57945bba57e05ce5599460b85cde62e2589058845666595a586859805e96566b5484569b57955dba5be05fe5599563b761dd67e1598d598156645858586560786a85566a58825d98589361b661dc66df5b9366b167d86dda5d805b755659574c585865597154565f5e72697f5d8569a36cc971cb5f856f9b73c079c061725e67554f5443574c5f3a65255657625e6f5c6276728a76b07bb1647777777f9a85976567615f544d51425548562f52185655624f6b40666a7a707d958397686b785484728a6c695e63595450504855494f3346235857614864356b5f7d4f837388736d61723c8252874a6d5667555757525256504d3e41365c5c60495d396f5577328352884e71576a337d3e8034714f6b535d5f575d5a584f4b424a6262624f5c47724c6e267f398332754e643878337928754a705265655f67615f5556485d6a6567565f567545672b7a2d7c2278476545752f7425794676506d69686f69645c60516b72676c5b6564784065377728761c7c416950743071277d437b4f776b7273736865675c777b6873606e6e7b3d68467529711f7f3e70587433702e8142814e816b7d767c696f6d697f84677b6578777e3c6f54742f6f29823c795e763871378542874d8b698a7687687b7076848e648569847d813d785f75396f37853c82627940744289438c4c96639770916487718586985e906a927f8540826678457247883e8a657d48784d8c46924aa059a3649b5b936d9481a0549c66a17a88458b6b7d5177568b43916781517d5890499649a64aac51a24e9d63a076a648a55ead708c4b936f825e7d668f48966c845b8164944e9a4aa83eaf40a642a358a76aa83eab55b46591529976866e837893509a74876b857598559d4da837af34a63ba551a963a73aad4fb75f965a9e7e8a84899097589d7d8982898d9c5c9f52a637ac30a53ba551a962a73bad50b85e9b62a187919e93a99b61a086909c93a6a065a25aa63dab34a540a555a966a642ae55b8639f6ca5919ab29eb9a06ba5909bb1a0b7a470a565a747ab3da74aa75fab6fa84caf5fb96ca376aa9ba3bfa8c5a476ac9aa5beabc3a87fa973aa55ae4aaa58aa6daf7dab5ab26dbc7aa884b0a7aacbafd0a984b3a5accab2ceac8dac81ad63b259ad66ae7cb28dae68b57cbe8bac93b6b4afd8b4ddad93b8b3b1d7b7db'},
['2_front']={'',217,96.11,86,208,0.87,'578c5780556158555563537c5594566757805f95579257b950df55e4589256ba50e056e5578c5780556159545663537c53945766567f5b9757925ab954df59e558925aba55e05be5578d578156625a565664527d529658685580589957935fb85adf5fe5589360b85cdf62e4578d578157625b565665547e5597596857815a9957935fb85be061e5579361b75ddf63e35888597b595c5d51585f5a785f8e5b625e7b6491588e5fb45adb60e0588d60b35cda62de5b7a5c6f5f5064465e5265676e766155696a73795b8160a85ace5fd45b8061a65bcd61d25e6f616467476d3f664a6f5a7a61684b735b7f635d76629d59c15ec95d74629b5ac060c66165655c6f43763e6e477756835d6f467a56875d5f6b639357b25bbc6069649058b05db8645c6a5678467f46764a7c5f866d77467f5c8a6961616589539e55a9635e6686559b58a667546e537e4f84547b53796c7f837d4d7e66847d6357667f5183508e6654687c5480548c6b4e7051805b85667c5f727070888057796a7682664e67765466506e694c6a745763546c6e4972507e6680727a676c6b657a7f6075666b766947676e5a4f54536d456a6c5d4d58527145744f7b6b7b78766a6a6361677d65746067656d41666760415940713f6a65633f5e407442754e776d7579736a695d62587a67745b6858713d655e65365f32753c695d693564327741764d736b6f756f676857634d78667455694d753b65556b2e6527793b69556f2e6a287a40774b70666a6d6d62684f65417563744f6b42793a664a71296d1f7d3b6a4b752a72217d41794a6d5e66606a596a466934725d75486e367d3c683c7925771a813d6c3e7d277b1c80447a496c5365506a4e6e3c70267154783f752981406f2c832484188442722e8626871b83477d476d4768406c4275347b1f724a7c39802485457d21912b942187487f23932d9723864c8048723c6e3272397d318822764183388c28884d8f279e41a33a8a4e9129a043a63b8952854a7836772979348535922f7c3c8a3c96348b559d43a765ac628d569e43a966af628c59894f8035802881348c3e9940823b90439d438d5ea167a78dac8c8f5ea366a98caf8b8f628d57883a892d893a924a9d528940954da35190689f83a1aaa7ac9268a182a4a9abaa927091648e4691398f47965a9f668f4c9b5ba76292769e979ebfa3c39476a196a1bda7c0967c95709351974594539967a27594569f67ac709582a1a39ecaa4cf9782a4a1a1c8a7cc9989987d985d9b5298609c76a4859963a275ae80988fa5afa0d6a5db9a8fa7ada3d4a9d9'},
['2_front540']={'',217,73.37,13,209,1.209,'2ca22b982a812c772a8228952aa82b852c9832a82ba62bc426e12ae52ca62bc526e22be52ca12c982b802d772b82289529a82b852a982eaa2ba62ec42ae12ee52ca62fc42be22fe52ca42c9a2c822f7a2c85289727aa2c87299829ab2ba832c42ee132e52ca834c330e034e42da02e972e7f31772f822b942aa72e832b952ba82ca532c12edf32e32ea535c031de35e13594358b37733a6b377538893b9b3777378a3c9c349937b732d436d8359939b635d33ad73d8a3e81406a4462416c487a5083406d487a52813b8e3bad35c938ce3d8f3ead38c93dce448146794b63505d4b6554685d654c665668606542853ea336bd38c3458642a439be3dc44c794f72575f5c5b55605e5d6556586362636c5d497c419636ab37b24c7e449939ae3cb65472586e625f685e605d685b705263666d6a7768507244853694359a5378478b399a3aa25c6c606b6d6472676b5e735d7c546d6d73787d7a586949713976377a5a724b7b3b803a8864686869756c797275637e658760737675817e896161515d42573f58616d516941633f686b6470687a757e7c7d6b866f8e73767d75827b8f6b5c5d4c4f3d4d39686759584c494949736176687d7c808482748b799184777f767a7a8774596a425f2c5f256f61654a5a3359307b5f7d687f7f8188847c8e7e918e7a7e7b7180797d59773d7021731b785c72406b246d1f835e82677f7f8089827d8d7e8f8f7e7b826c8a718459843b821d8618825a823c801e841b8a5e8866817a8084817789738981837a8a6d93728b59913d96219a1f8c5d924197259c2592608f658473827b836a89618666887991739a7793589f45a933ad309662a14fac3cb03e9a629564896a856d895e90528d498d7496779e789c5bab55b951bc4c9d68ac62ba5ebe5ea2659d63915f8d5c92559c4b9c3a93699c74a471a461b468c173c56da46cb373c17ec57baa6aa6649c579b4f9d52a650ac409e5ea66bb069ac69b978c38ec78aab6fb97ec394c891b16fb067ab54ac4aa853ab5aaf55b059b866c167b171b985bda1c19fb474bd87c2a2c6a0b975b96db957bb4cb357ae63a968c05bc567ca6bb679b791b7afb6afbd7abe91beafc0afc17fc276c45fc455be60b66ead77c963c96fc775be83b89db8bcb4bec484be9cbdbbbcbdc989c980cb68c95fc86ac278bb82cd6dc879c27fc78dbea7c0c5bbc9ca8ec0a6c2c4bec7d195d18cd174cf6bd176ce85c990d178ca85c28cd199c6b1cacec6d2d09ac5afc9ccc4d0d89fd996d97ed675d980d791d29dd882d291c99ad9a4cfbcd3d9d0ddd8a4cdbad2d7cddb'},
['2_fullback']={'',217,67.68,214,210,1.397,'95a7959e94899680948a939b94ad958d959e9bad95ab95c790e194e596ab95c790e295e595a7959e94889680948a939b94ad958c959e99ae95ab97c693e197e596ab97c794e298e595a7959f93899580948a959c98ac948d969f9bae95ac9ac697e29be596ac9bc699e29de595a994a0918b9382928c9898a0a0928f999ca2a495ad9bc69be29fe597ac9ec59de1a2e3939f91978b848b7a8b8493839a7c8d8797859f7e92a39bba9fd5a3d695a19eb8a2d3a6d3908e8c88837b8172827d87748766867a8c6d8f5c90939ca4a5b9a8b8938e9f9fa8b4acb18d7a88787d74796e7c7b7e75796e806d81607d538e819d87ab90ad8f90769e7dad85af818a6e85717a7675767c7f817f7c847a6b7c6576648d739b6caa64ac658b679a60a858a9558764846a7a77777d7f7e877b8987796e7f6a7f728a6595529f3da33f865c91499b359d34845a83627e767e7d8179886d90777d6e85638c6c85598b408d2691248354893b8b218f1f8153825a846d8773837184648c6a85648856915a7f527d3a78227b20814c7f347a1c7e187e4d8152885c8d608564815f86678a5187498d4f7b507243673467357e4675386a296c277b497f4988478e48875181588665883e8343894d784e6d5460525f587a446f4a6248624b78467b4183338831833b814c885782318040884a764b7264657066787645725d666a67707545763d79277c21792b7d3c864178297d39863e744a7c617679798074487d5f7677797d7245703d6b296c206c2a74317d2c6d2d76337e2e724881448360876173498144845f88606f476a44603c5e34603a68336e26633f6c38702a7047732c7e3c82377149742d7f3d83386c4b684f5e5859575c555e465f366158654863396c4760386e316e286e49623a7032702a69506858656d6273626a5e5d5953686a655c5d54674b5a56603d5d376a4c5d57633e60396656685d6f6e70786c6e636b5c6e706a6969606e63545d6e575552566553606d59545656635f675f726177667063686d647d725f6c6b687b6060617c5375507c615e637a5573547a606963646c5772566b5a686b697c6c586c6a6e7b5d6c62885493559b5e6a6385569157995d745f6d64596854635c646c687b645c686c6e7a5b79609357a95ab05c77619258a85bae5a825b7a5d64615e5d675f7664815d6864766c7f59875ea158ba5cbf5a8660a059b95dbd5793578a58755c6d58775b85608e59786084688b56975db058ca5bce57975faf59c95ecc54a5549c5586587e558857965da0558a5c96659c53a95bc056da59de54a95dbf58d95cdc'},
['2_gainer']={'',217,84.84,88,212,0.967,'5497548c5271546652725088529e5376548c5a9e539c53bf4de052e5549c53bf4de153e55496548b5270556552725188539d5375518b55a0539b55be50e055e5549b56be52e158e55496548b5370566553725388559e53744e884d9e539b57be54e058e5559b5cbb59de5fe25497548c52715566547355895a9d53764d8a4ca0539c58be57e15be5559c5eba5ddd62e15595558a526f546454705b82648e5274518b55a0549a5cba5edd63df579a61b662d968db5987577d52645358546360646b60526a597d628a598c64a86ac96fc85b8c69a16fc274c15c795a70515a504f53575b47613352605d6969695d7d6c9276af7bab5f7e70817d9b8295606f5c6750574e4d5252553c5425525e5f5b69506172737b8192858c637373628370866764665f6151584e505152513b4e25545e5f5366416567775f876e8b666769704a824e8444675e625d535c4f575356523f502958616051633c695e7543874989406b606a3c7c3a7e2f6b58655b58625360565c5645552f5d666252623c6c556e32802e81246f57643a763177276e536a595e69596a5c635c4c5b366369675562406f4f6630772376187250624172317127724f6f58666d617163696152603d6b6c6c586547724a623870236f19754b634b70336e2a764c74576f706a776b6c67576244736d715b684e754762456d296a207848675570366c2f794b79567871747a746e6c5d664f7b6d775e6d56774667546c33682c7b466d5d713b6d367d4b7e568170807b7d6e74626c5b846b7e61735e7a476e616e3e683b7e46746573426e40814d84558b6c8c78876c7c6673668d6785637a667d49776b714a6b4a80487c6b754b704c844f89559564976f916684687c7095608c63826e804e807174586e5c834c836f7657725c88538d549b58a060985b8d6687769b5593638c74845488777768737086528875786875708b5891559e4ca54f9c50946291789e4c99609776885c8e7d7c7c7a868a598c7c7a7c7a868f5f93579e45a4429c49985e99749d479e5da1738d6393858292839d8e6190848092819c9366955d9c44a23e9b489a5e9d719c48a05ea770916c968e89a78cb0926a958d88a78caf966f98659b4aa0419b4d9b629e739c4ea262aa719575999791b796bd96749a9692b697bc9a799b6f9c53a04a9c569d6aa17b9d58a46aad78997f9ea199c29dc79a7ea0a09bc1a0c69e879e7c9f61a3579f63a077a587a065a777b0849d8ca4ad9fcea4d39e8ca7aba1cda7d1a195a28aa36ea665a371a486a996a373a986b393a19aa9b9a4dba8e0a29aabb8a6daabde'},
['2_gainerfull']={'',217,75.92,93,211,1.05,'539f5396517d5473517f509251a55282539559a653a453c34de151e554a452c34de252e5539f5395527c5573527e519252a55381519454a753a354c350e154e554a356c351e156e5539f5395547c5774547f529353a654814e914da452a356c251e155e554a35bc057de5ce2539f5496557d58745580549455a754814f924da552a456c352e156e554a45bc057de5ce2549c5592557a5870567c58905ca1547d559158a353a058bf57de5be155a05cbc5bdc5fde589257885470566656715d7f668655745e7e6881579660b162d066d1599663af65ce6ace5c875a7e5369535e54685e6a6762546d5e6465575b8b67a16ebe72bc5e8a6b9d73b877b45f7e5c775266515c53655b61605155695c595e465f826d9278aa7ba76280718b7da0809a63765f715366515d52675a625b5257665d545d40637b7284809582916776757c838b86846770626d5667525f546b5c6a5a5e5a6360535e40677576788682877f6a6d796e88798a726a6b656a59695364587161735d6c5c6162545e456c717a6e8b708c6f6d657c628c658d5f6e6669695d6e576d5e786878657a5e6264575e50716c7f648f5d905d6f5e7e578e508e4c71636d6862755d79677e717871826169665d62607666835891469348715b7f4d8c3b8d3a756172696a7c6784708178737e7f67736c656d6f7960854b8e309231745a8046892b8b2b796078697481758a78817d6f8775727b76697e717b5c834085218a1f785a803f8320871e7c5f7d697f80838880817f6e896e7f7a81668c677c5c7e3e79207d1b7c5a7f3b7a1d7f18806083688a7b8f80887f827388738b718a5e93597d6078476e2f6f2b80597c3f7127742184628867927298758f7c8679898193668f58945580667559674a674b835a794d6b3e6c3b87668c6798689e6996738d7c8d8c985d9159945c846c776e676a6670865f7962695f6a608b6a90679b5fa15f9a699378948c9a59955f976988707d816d896e9189667e796e8070868f6f92699c59a2579b60977198849b5899669c748d75859078a17aaa8d6f868b789c7ba39275956d9c58a1539b5c996e9a7d9b5b9d6ca37a917b8e9a83b186b991788f9784af88b6967d98749b5ca0559b5f9a709d7e9c60a070a87d958295a18ebd91c3958097a08fbc94c199859a7b9d63a15b9c669d76a1839d67a376ac81998a9ca996c69acb99899ea898c59dc99d909e879f6ea3669f71a181a58ea072a681af8a9c95a2b29dd0a1d49d95a5b19fcfa4d2a19ca193a27aa672a27da48ea99ba37ea98db297a0a1a8bda2dba6dfa1a1aabca4d9a9dd'},
['2_handstand']={'',217,97.0,168,217,2.283,'868b867f846087538462827b84938566877f8e94869186b97fdf84e4879185ba7fe085e5868a877e885e8c5388618c79928f89648f7b988e869084b97fe085e5879088b884e08ae3868a897f8f62955a8f669a71a6798f659d6faa74859081b87ade7fe4868f8eb589dc90e086908a8796719d6e9575a275ae719672a470b16983957bbb6eda72e385948eb886dd8ce38291888c97809e829584a18cad8f977fa585b2887f956fb15dc45ecf819385bb7add7fe47c9483959395999c909895af9cc493939aaaa2be7896649f4f9d4da87b9477bc69db6ee47d98839d92aa96b58eaa8ac38fdb93a991c295db799666895573507b7c976eb65ccb5fd68290869990af92bc8cae89c88de192ae91c792e07e8a726b6b47644a828d6d92588e579a878889948fb08fbe8bae89c88de192ae91c792e18482815b82337b318884776e695165598a868b928fb08dbd8aae89c88de192ae91c792e1887f89578b2f852c8c81835e7d38783b8c858c918fb08dbd8aae89c88de192ae91c792e18a7e8a568b2e852b8e808c598b3185318d858d918fb08dbd8aae89c88de192ae91c793e18b7e8b568c2e852b8f808e588f308a2f8d858d918fb08dbd8aae89c88de192ae91c793e18b7e8c568d2e872b8f808f5890308b2f8d858d918fb08cbd8aae89c88de192ae91c793e18b7e8c558e2e882a8f80905891308c2f8e858d918fb08cbd8aae89c88de192ae91c793e18c7e8d558f2e892a8f80905892308c2f8e858d918fb08cbd8aae89c88de192ae91c793e18c7e8e55902e8a2a9080905892308d2e8d858d918fb08cbd8aae89c88de192ae91c792e18b7e8d56912e8a2a8f808f5890308b2f8c858c918fb08dbd8aae89c88de192ae91c792e18a7e8b568e2e882b8e80895a8633803489878a928fb08ebd8bae89c88de192ae91c792e1868085588730812d8a827e6374416f47848c879690af91bc8cad89c78ce092ad91c792e080867665703f6a4184886f835d735a7e7d98839c92a897b38fa98bc190d993a792bf96d779966490537c4f847c976fb65cca5fd57d92838f94899b8e918d97a39fb593879b9da5b0799468ab53b052bc7b927eba74de79e58492898a96769d75947b9e8aa9919577a186ae8d819778bb67d269dd83958bba82de87e5868b8a8192669960916b987fa28992699b7ca886849182ba76db7ae386908fb584d789de8689887e8d5f92568c638f7c968f8d64937c9d8d859085b87dde82e4868f8cb683da89e0868a877e885e8c538861877b8b9288648b7d9293869085b97edf84e5879087b880df86e4'},
['2_inside']={'ledge',135,50.91,219,218,0.985,'815f8159814883427e497b577a64854c88598a647f627d777b8b7b8e84628478838c848e815f8159824883427e497b567a64864b875989657f627e777d8b7c8e84628477838c858e815881518141833b7e427b4f795c85448651885e7f5b7f6e7e837e86835b846e83838585804f8148813883327d397b457852853b864889557e527e657d7a7d7c835283658279837c80468040822f83297e307a3b7846853388408b4a7d497c5c7b707a73824a815d807181747f3e8038832885237f277b307836862d8a368f3b7d407a517665766781427f557b687c6b7f3881328525882082227d267b26882b8d2f93307c3878467258715a803d7b4d755e76627e33812f87248b21841f801f7e1b892b8e3094317b32773c6f496d4b7f397845715270567e30812d89268c268720831d8218892f8d3592387b2d78316e3a6c3b7d36783c6e446d477d2e812d892c8d2d8824851f841b8834893a8c3f7b2a7b2a702d6e2c7c337a346f366d397d2d802e88338c36892b85248421863a843d843e7c287f28742472227a317d31722d702e7c2e7f31863a893f88338629832683407f3f7e3a7c28812b7720761d79307e33752873287c2f7e3483428447863c8530822c7e447a3f7b377d2a81317a207a1d792f7d37772775257b327c387e487f4e8244853982327a4877407a377d2e80377d247e2078307c3a782777247b367a3d794d79527e4c824281397549743f78387d347f3e7f29812678337a3d7a297a267a3c7842744f735379517f4b7f417149723e783a7d3b7d438231842f7937783f7d2d7e2a79437746704f6e5173557a527e4a6e48733e783d7c457c48853c873b793d794181348331794b764c6d4e6b4d6f5676587b546e4674417a417b4f7c4f874b894c7a457c458742883f785475526d4e6b4b6d56725d78606f4776457c487a597e5a885f8a607b5080518a578c55785e755a6e506d4b6d576f62726b724b794d7f5178647e69877688787b5d82638a708c70776a7565715770506e5c6e686e7375557c59825d766f7d7c828d83907a6a81788689888a777776717361735b70656d716b7b77617e68836d757c7a8d7da17da37a797e8a819e839f7685767f746f756871716d7d6b8779707e79847f7489779d79b179b479887c9b7daf7fb17696758f757f767971816e8d6b9679817e8a8391749976ac76c176c478987aab7bbf7dc175a875a17591768b71936e9f6ba979937e9e83a573ab75bd75d275d578ab7abc7ad07bd375ba74b375a3769d71a56eb16bbb79a57db181b972bd74cf73e473e777bd79ce78e37ae5'},
['2_inward']={'ledge',134,52.13,245,218,1.005,'a15ea0579f46a1409f479e559f62a04aa157a562a061a0769d8ba08ea161a0779d8ba08ea15ea0579f46a1409f479e559e62a049a057a363a061a376a08ba38ea161a376a08ba48e9e579e509c409e399c419a4e9a5c9d439d509f5d9e5aa56ca481a7849f5aa56da482a7859b4e9a4898389a319839974698549a3b9a489d559b51a361a477a7799c52a363a378a67a9844983e962d9726962e973b9b4697309a3d9f4798479f599f6ea27198489f5a9f6fa271953a95339522971c95239a2c9f3096259c2fa332953d9a5195659869953d9951956598699233932d961d9918961f9c23a22097209e25a5239137914c8757885e9236914c8756895c8f2e912a971c9b19961e9c22a21e971e9e23a5208e3189467e447d4b8e308a447e437e498c2b8f27961e9a1e95209a29a129961e9c28a32a8a2d85417b39793f8b2c863f7b377a3d89288c2795229924932595319a3a9421972f9c38872a843f7a36773b8829843d7a337938862789279229952d902b8d378d45922790338f418428823e783376378527833c793177358328862a8e3190378c32853981438e2e8936843f81277f3d762f73328226803b772d75308029822e883a8941863a7e3a783d893782387b3b7e287a3c742a712b7f277b3b7528732a7d2c7e32814280497e41783b7237823f7c3a75367b2a743a73256f247d297639742471247a307a377847764d7645723b6e327b45763a7132792d6f3672226f1e7b2d71367321711e7736753c70496d4c6f466d396b2d7348723a6f2e76336b317321711b78336d317420721b743d71416a49664869466a396c2c6c496e3b6f2e743a6b2d7522741c763b6d2e7621751b71456d46654862456445693b6d3068496c3e703372436e2f79297923734570307b287b226e4f6a4d62496044624768416e38644c6b45703c6f4e72397d3a7e33704f743b7f3a80346b596856604e5f48604d674a6d4362516a4e70486c5a734b7e52804d6d5b754c7f54814e686665615f565e4f5f5566556c506059685a6f566867735f7b6d7d696a6874607c6f7f6b6573636e5e605d595e6064626a605f6466686d68657570767689798766767178768b7a896283607d5d6d5d665d6e637369745e7164796b7d62866c916ea671a663866c926fa772a75f965e905c7f5d785c806188678b5d83628d68935f9966a967bf6ac1609967aa67c06ac15ca85ba15a905c8a5b925f9b649f5b935f9e65a65cab63bb62d064d35cab63bc62d265d459bb58b458a45a9d58a55caf61b559a75cb262bb59be60ce5de360e659be60cf5de461e7'},
['2_layout']={'',217,75.85,102,211,0.962,'589f5896567d5973577f559257a6588258955ea658a458c353e157e559a457c353e257e5589f5895577d5a73577f559255a6588157955ba758a45ac256e15ae559a45bc356e25be558a05897587e5b755980559354a75982569558a958a55dc25ae15de559a55fc35be160e558a05996597e5d755a80569456a75982579558a957a55dc259e15de559a55fc25be15fe45a9a5a915c785f705c7b5d8f60a15c7c5d9062a2589f5cbe57dc5be15a9f5ebe59dc5ee05d905f87616e656662716881708c6171688072895c945cb456d15ad65e945eb458d15dd66187637e68676c60686a71707b726769726e7d6e5f8b5caa53c556cc618b5eaa56c55acb647e68776f62745d6e65786782656e637964846062825b9e4fb552bd64815d9e52b555bc68776c7176617b5e75647e688868756180648b63657a5a904ba04ca967795c904ea050a86c70706d7c6482657b6783708c767c63866c91706872597f4985498f6a715b7e4c854c8e6f6b746b8169866e7f6d857b8b878168897692816c6b5b6c4b6849706e6a5d6b4d674c707366776a84708877817482868596846e88808d906f66605a524b4e517264625a544b515276637a6a85778880827a7d8a7a9b8574848483957361674b5d335836765f6a4b5f335b377a617c69847d8587817e77866f9085797f807a8b775d70406b2366227a5c73406d2269237d607e698281818b7e80747b6a79847c7d7777747c5b7b3c7c1c77187f5b7e3b7e1c7a19816080697e817b8a7b7f75706f63817d7f6e7c61805b863d8e228a1b835b893e90228d1c856181687b7d76827879786978597e7a826a8559855c91469d339c2a885e9348a0359f2c8863846679737473776f7c6480577d7285678c5a89609955a84ea9458c629b57ab51ac488c6687657a6776627a63816087597e688964925d8d659e66ad6db0658f67a068af70b2688f6a8b657f5c7c547f5a875d8e5c835f8e629860916ba076ad89b183926da278af8ab384936f90688757864d87568e5e95618a5b94629e649471a283ab9eaf9a9573a385ac9fb19b9775946d8e578f4d8e5895629c67915c9a66a56a9779a38fa8adadac987aa490a9aeaead9a7e9974955d9753955e9b6aa3709761a06daa739b82a59ba6baabbc9b82a59ca7bbacbc9e899d7f9b679d5d9b69a175a97b9c6ca578af7f9e8da7a8a7c7abca9f8ea8a8a7c8accaa193a189a071a367a073a680ae87a175a983b38aa198abb1a9d1add5a298acb2aad1aed4a59ea594a47ca773a47eaa8db296a580ad8fb697a5a3afbcabdbafdfa6a3b0bcacdbb1df'},
['2_monkey']={'rail',217,91.56,230,210,0.787,'3f903f853d67405b3d693b813d983e6d3f8547993f963fbb39df3de540963ebc39e13ee53f903f843e67425b3f693e8140983f6c3f84449a3f9640bb3be03fe5409642bc3de043e53f9040844066445b406941814497416b4083449a3f9541bb3ce040e5409546b941de47e243844479465b4b51465e49764e8a476047784b8f428a45b03ed443d944894bad46d14cd649764a6b4e4e53454e515268597a4e53516b577f487c49a240c545cb497c4fa048c44ec94e6d516356465b3e554a5b5f6370564a5b6164734d734c9940b844c04e72529847b84cbf546a57605e46643f5e4a645e6d6e5e49655e6f6f52704f9540ad42b7536e539545ae48b75a6d5e64674c6d4766506d647574664e6e6278735772529740a640b15970559643a645b15f72646a6f5575526d5a746e7c7e6e57766b807b5c77559b42a141ad5e75589a45a145ac65746a6d765a7d59745f79758285755c7d70868162785a9c469d44a763765c9a499c48a66a706f6a7c5a83597a5f7a7684867c5a81718984677461994e974ba26972639750964fa1706b756683578a57805c7c7284858257846f8a846c6f6b955793559e6e6d6d935992589d75677b6288558f568659806f84858855876d8a84726b7690638f609a7469788e648e63997b65805f8e5295528b56846c85848d528a698a81776982896e856c907967848770856f908060855a924a994a904f8964867c914b8d628c797d658d797a7878837f638f787b787b8385588a50963d9d3b94428d57886d953e90548e6b835d9663836e837a845b9763856f867a8b4e8e45992e9f2a97338f478a5c98309345915b88539c558c6b8e768a519d558e6c91779046933d9b23a11e9a28923b8d509b26963a944f8e4ca150946c97768f4ba350966e9a779545973b9e20a3189d249638924d9d239938984d934ba7529b709e79944aa8529e72a27a9a4a9c3fa022a61aa0269a3b9851a1269e3c9f52994fab5d9f7aa2839a4fac5ca37ea8859f51a045a428a91fa42c9f429f58a42da443a7599e56ad6ea18da5959f56ae6ea791ac96a459a54ea730ac26a733a54aa65fa835aa4caf61a35fad80a3a1a8a8a45eaf7ea9a3afa7a963aa57ac3ab030ac3daa53ac68ac3faf55b668a869ae8da8b1acb7a968b18bacb0b2b4ae6eaf63b045b43ab048af5eb273b14ab560bc72ad74b399aebdb2c2af74b697b1bcb7c0b37bb470b552b948b555b46cb780b657ba6dc27fb381b9a5b4cab9cfb481bca4b7c8bdcdb98ab97fba61be56ba64b97bbc90bb66bf7cc68fb890bfb3bad8bfddb990c2b2bdd7c2db'},
['2_monkeygainer']={'rail',217,61.03,179,209,1.044,'39ad39a53892398a389336a338b2389539a53eb339b139ca35e238e53ab138ca35e338e639ad39a538913a8a389337a339b2399538a43ab439b13aca37e23ae53ab03cca38e23ce539ac3aa53a913d8a3a9339a33ab23b9437a236b239b03ac936e23ae539b03ec83ae03ee43ea03f99438646804388409840a843893e953ca43da43dbd36d339d83ea341bc3bd23fd74694488f4f7f537c4e824c924da24f814b8f4a9e449841b037c038c7459745b03cc23fc84d92508e59835e83588758975aa6598458945aa34b9546ad3ab03ab84c934aac3eb23fb9528f568d608564875e895f9863a55f85629565a450924ba9409c3ea351904ea9429c42a458925b8f64866987638a619966a5648666966aa555954ca7498e469456934da34e8c4b8f5c955f9067846c826687649667a5678568956aa45a984d915a90588a5b9754825b975e915f8e6188657669716578658867986578668968985e92637d5c905f935e91647a61936496637b6373625f64586260676c6c77636366726b7f637f7080668f6894647f6e6e7485788369606759604c5f43604a67486e44624f6a5572576a627764797c7d7c6b63745080598353704c6c4a62455f3f614266386b2c65476d407335714c7d4388508b4c724e73348031812a76447246684a644867476b3a6e2b6b4b703d712e77427b2a882c8925794471307d267d1e7b43784870546c566f51704271327453754472367c3f742a802080187e41713a7b2a7a2381447f4b7b5c7761785a764a743c7d5a7c4c76428040733b7c277a21824176477d327a2c8646864e8662836983607d53784a885f84547d4f8543794e7c35793187437d54803b7c388c4b8d529164906c8e63865c805a93608d5b855b8a48825d80447c438c47865e83468046925095559c629e6a996391638a699d5f96608f688f4f8d6885548156914e8f678754845797589b59a55ca962a35f9b679774a55aa0649c72955896728a67876d965797708b66896c9e61a15eab57b059a95aa468a378aa57a866a9769b639d7c907d8f859c619d7b907d9084a46ba766ae58b256ad5bab6aac79ad59af69b277a26ea3889894999ba36da38798939a9aaa77ac70b05eb45ab061af70b27eb061b46fb97ba97baa94a1a7a4adaa7aab93a2a7a5acb085b17db46ab764b46cb47bb786b46db97abf83af89b2a2acb8afbcb088b3a1aeb8b1bbb695b78eb87abb74b87cb98abd95b97dbe8ac592b699bbb1b6c8b9ccb699bcb0b7c7bbcabca8bda0be8dc186be8fbf9dc3a7be90c39ccaa4bcacc2c2bddac1ddbdacc4c1bfd9c3db'},
['2_overbah']={'',217,93.98,203,210,1.006,'998e998297649a589866967e9796996a9a82a196999499ba93df98e59a9498bb93e099e5998e998298649b589866957e9596996998829e9899949dba97df9ce59a949cbb97e19de599909a8599669c5a9968948093989a6b9683989c9996a2b99ddfa2e59a96a2ba9ee1a4e599919a8599669d5b9a699681969a996c9684969c9997a2b99ee0a3e59b97a3ba9fe1a5e5988a997e995f9d549a629b7ba0919964977d9a95978f9eb49adb9fdf998f9fb59bdba1df957b967098529d479955a169ab7798569b6fa185938198a793cd98d295819aa794cd9ad2917094659a489f409a4ca559b15e994c9f62a9738f75939b8bbf90c69175959b8dbf92c58e65925c9c44a23f9b49a655b2589b46a25bad698b6a8f9182b086b98d69919085af89b78a5c90569d47a5479c4ca360ae6b9d47a15faa7087608987789a79a5895e8c857b997ea487548d539d51a3579956986e9d849c4f9a669e7e8356847d707c6e878554897a757d7488834d8951975e9c68936089708587985990688c7f7f4d7e746d5d6864824a857172616f6a804884508f6690738a677d697374906187637e727c45776b6d48674a7f437f6a724e6d537c447f4e856a8477806974606b5f8765805e7563793f6f626d3b66387c3e786570416b4379417a4d7b6b787676686d5966517e667a596f58763c68586b31662b7a3b715e6e386936753f744b70686c716d646653614675647355694f733a624d6b2a6722773a6a576d30682c723f6f4a66636168635e604b5e3a6b606c4f644571395d426b26681c753a634e6c2b68246e416a485d5a575b5b555c415c2d625a664760386f3b5b346d246c18723d5e426d286b1e6b436547564f504b554a5a385e225b50633e602a6c3f5d247125731b6f425d317026701a6747614652434d3a513f5a3263205645613765226945671f78317d296b486424772c7a22644c5e4750394d2e50375b326727543d62376c28664d712d7e4b834667506f2b7f43843c60535c4a5135502851345c386834543a623c6f386255754a7d6e836d63587648806a86665d5a5a505236532852365c406643553b61466e4a5e5e716c75927b925f60726d77927e9159655859533c552f533e5a4c635255425f536b5d5a6a68856aac70ae5b6b68886bae71b0567355675249553d524b595b6163544f5c62676f5678629862bf67c25779629a61c168c4528052745055544a515857695f72525b596f637e52855fa35cca61cf53865fa65ccc62d14f8e4e824e6352584e6654795c844f69557e5f8e4e935cb157d75cdc50945cb357d95ddd'},
['2_palm']={'wall',217,63.58,339,211,1.191,'a1aba1a3a08ea286a08f9fa0a0b0a192a1a3a7b0a1afa1c99de2a0e5a2afa1c99de2a1e5a3a3a49ba386a67fa388a598aaa5a48aa79aaea6a3a7a3c29ddaa0dea4a7a6c1a0d9a3dda699a791a87cab75a87eae8ab591a980af8cb794a59da4b79ccc9fd2a69cacb5a3c9a7cfa98eaa86ab72ae6bab74b27cba81ac75b37ebc84a892a7ac9ec0a0c6a992afa9a6bda9c3a983aa7bac67af60ac69b371ba76ac6ab472bd77a887a7a29eb5a0bba987af9fa6b2a9b8a978aa71ac5caf55ac5eb365ba6aac5fb466bd6ba87ca7979eaaa0b1a97caf94a6a7a9ada971aa69ab54ad4dab56b25bba5cab57b45cbd5ca975a98fa1a5a4aba974b08ca7a1aba6a465a45da248a340a249aa46b03da34cac48b33ea468a981a49aa89ea568ad7ea796aa9a9f599d529642963996419b339b2398459e379f279f5caa6da887ab8aa05cab6da886ac8a994f964a8d408b398c3e8d2d881f8f4391328e249a50a852a96cad6e9c52a954aa6eaf6f94479045863f8339853d862c801e88428a31872395479f35a64baa499748a137a84eac4c8e418a4180417c3c7f3e802d7d1e834286328322903f90259c309f2b914192279e33a22d893c853f7b4677447a427b327a227f4681367f258a3981248f23901c8c3b84259224931d8439813f794d754f774a763a752a7c4c7c3b792c8436772e822081198637792e852084187e387d407a537659775173426f367d51794273367d34703a7724741e8035723a7923761e79397a417c557a5d7954714a6b427e5177496e4277366c476c2c682a79356f466d2c6a2b733c76427d517e5a7a52714f694f7e4e764d6d4e713a6a52623c5e3f73396c50633d60406e4072437c4a7f51794c705269597c47744e6d566b40695b5c54595b6d3f6a595d545b5b68476c4677437b4775466e526a607742714f6d5d66486663596b5973674767615a6b5b72634f674b704175426e456a5469656f416d516d626151636c577b59826250636a587a5a815d59615368456d43674865586668684668566b665b5c5e765488568e5d5b5f755586578c58645a5e604c6548604f5e5f606d604e625e676b566859825096529c57675a815194549a5372546a58575b51575957685a7558595b686173517653904da750ac5275558f4ea652aa4d814e795065535e506750755381506855755c7e4c85509f4ab74ebb4d85529e4cb650ba4894488c4a774d704a7a4b884e924a7b4f87578f47984db048c94bcc48984faf4ac74eca42a843a0448b4784448d459c49a7448f499b51a442ac49c344db47df43ac4ac246da4add'},
['2_palmblansh']={'wall',217,54.39,331,209,1.231,'a2b3a2ada09ba294a19ca0aaa1b8a19ea2aca6b8a2b7a2cd9ee2a1e5a2b7a1cd9ee3a1e6a3ada4a6a394a68ea496a5a3a9aea497a7a5acafa3b0a3c79edba1dfa4b0a6c7a0dba3dea6a4a79da88baa85a88dad97b39da88ead99b4a0a5a7a4be9dd0a0d5a6a7abbca4cda6d2a89ba994aa82ad7daa84b08cb790ab85b18db992a89ea6b59fc5a1cba89eaeb2a6c3a8c8a891a98bab79ad73ab7bb182b786ab7cb283b987a895a7ac9fbca1c2a895aea9a6baa8bfa888a982ab70ad6aab72b178b77cab73b279ba7da88ca7a29fb3a1b9a98baea0a6b0a8b5a882a97baa69ac63aa6bb070b771aa6cb270b971a885a89ca2aea4b3a985ae99a7abaab0a477a470a25fa458a260a95faf5aa362ab61b25ba47ba890a4a5a7a9a57bab8da6a2a9a69f6c9d669758975198589d51a046995ba054a4499f6ea87ea795ab97a06fa97ea895ac979a63975f8f578d508f55924d9342915997519b479b64a66caa80ae7f9c65a76dab82af81945b91598856855288548a4f8b478b589053954c955ba15cab68ae64975ca25eac6aaf668f558c5583587f5682568352844d86598b568f5190549c50a751a94b92559d51a954aa4d8a5087537f5d7b5d7e5a7e567e52825c86588a548b4e9543a03ca0358c4f9745a23ea237854d82527e627b657c5f7b5a7a55805f845b8756854a8c3894289222874b8e39962995247f4c7f537e647d6b7c637a5d78588061825c84567f488032841c811881498332861d84197a4c7b537f637f6a7d63795e7659805f815a825679497534721e6e1d7b497734741e711d754e77537f5d81647d5e785b74597f5a7f577e55734d6a3e622d5f30754c6c3d642c612f705273547c56805a7a58755870597c547b547a556d52624e5746544b6f51634c584457496a576e5677517b53755470576b5c76517554745968595d615263516a69575e5f53615368655e685b705174516f546a5c676570526e596e6263615c73527d528464605d71527b54816067636369566d5468596563646e69576862696c5e6a5c80538f55955f695d7f538d55935b715d6c625d665a6160606c6176625f626b647659755b8b539c55a15a745b8b539b55a0567d57775a675d625a695a745c7e5a695b755e805581579751ab53af5580579751aa54ae508c51855374566e53765480568953765582598c508f53a54fba52bd508f53a54fba52bd4b9d4c964d854f7f4d874e9151994d884f93549d4ba050b44cc94fcc4ba050b54cca4fcd46af46a847974a91479949a44cab479a4aa64faf45b34cc548da4bdd46b34cc648db4bde'},
['2_palmdrop']={'ledge',118,47.52,198,218,1.483,'6751664b653b6735663c65496555663e674b6a5566546667637a667c67546667637a667d6750674a673b6935673c67496854673e684a6c54665368676479677c67536867657a687c6753674d6a3e6c3a69406a4c6c576a416b4d6f5766566b686577677c67566c676677697b675668516d4470416c466c536e5e6c466e52715d65596b6a6376647b66586c686575677a675969556f4c734b6e4e6d5b6e676f4c6f597165655b696d6075607b665a6b6c62746379675d695b715674576f586d646e7070557062716e655f66735c755b7b665e68715e745e7967656a647262756570656b6e6e7a7161706d717a6466617857745679666564785a74597a67606a617164746870656b6f6e7a7162706e717a64615c6e54635167666060705766556b675b6a5d716373686f646c6f6e7a7161706d717a655b5a5d544f515166595d62565454576a506c54735c7562715e706a7276745a74677573684f5e48593756396a4e5f4d5a3c583d6d486f4d7558765e73597365757176557662786e6b46643a60285c286d46643d602b5e2b714372487755775c75567562766e7853785f7a6b6f416832651f621f7140693366206321744175477855785c76567562766e7a5379607a6c733f6c306a1d661c753e6e2f6c1b6a1b784278487a57795d77577462736e7b557960786c773f6f316e1d6b1c783f732e731b70197b447b4a7a5a795f785973606e697c58785f75687a4172357421711e7c417632781f761c7f477e4d7b5c7960795a72596c5c7d5a775a725e7e44753a7a297824804578387e287c23824c80517b5d785f7a5a75526e4e7d5c795374518249793f8133802d844a7c3e8433832d855283557c5c795c7b5a7a4e76447e5c7e507b4786507e448840883a885180448a3f8a3a895a865b7e5c7b597e5a804f7f43805d845283468a5984488e4c90478b5a8649904c92478c648962825d8058825c8755884b845f8a588c4d8d638d50965a98568e658e51975b9957906e8d6b8762865b87618d5f905889649062955a916f965f9d6da06a927097609e6ea16b937b91768d698d638d69926b96688e6c956e9b6a947c9e76a288a586957d9e76a388a686978996839375936e937597799b7a94789a7ca07b978ba093a3a6a6a6988ba192a4a5a7a59a9a9a949885997e98859c8ba08c99879f8da58e9a9ca1aba1bfa4c19b9da2aaa3bea6c09eac9da69d979f919d98a19ea6a09e9aa49faaa09dafa4bfa2d2a5d49eafa5bea3d1a6d3a1bfa1b9a2aaa4a4a2aba6b2abb4a2aca8b2aeb5a1c2a7d1a4e4a7e7a1c2a9d0a5e3a8e5'},
['2_palmside']={'wall',217,65.99,241,209,1.186,'83a983a0838b84827e8c7b9d7aae888f8ba08eae80ad7dc77ae17ae586ad86c885e287e583a083988282837a7d857c967ba587858b958fa080a580c07fda80de87a488be88d88bdb8496838e817981707c7c7c8c7d99867a8b848f88819b84b685ce86d387998bae8dc68fca848b8383816e81657c717d817e8e866f8b748f75829086ab87c288c7888d8ca28eb991bd847f83778162815a7c667d767e8386648b678f678285869f88b788bc88828d968eae91b28474836c8157814f7c5b7d6b7e7786588b5b8f5a827a869487ac88b188778d8c8ea391a7846c8464824f83467d527d5f7d6987518c528f4f8271858c86a486a9886f8c858c9c8fa1836084578542873a80427f497e498a468e44933d8063807d7e967d9b8664877c849386998253844c8a3a8e348636863188268e42943f9a367f54796a717c6f81845a7e7077817788814985448e3893358b318d28931c8f4296439e3f7e4675546b5e68618150785e6f686d6e8040843e8f3994388d2f902996208f4392489a497d3c78406c4669477f47794c6d526b567f3a833a8e3b933e8e318e2b92288c458b4a8f4e7d347f3471336e327c407d406f3f6d427e3582388c4190468d378b2e8b2c8849844983487d2e8330752774237a397f3b723170327c327f388749894f8a408a32862e814d7d467c3e7d2b84337a20791b79337f3a752773257b317c397f4e7f558449873a8431794d774179367e2c82377e1e7f19782f7c397820771c7a32793a764e75547c4e824382367148723a78317e307f3a8221841c782c79367c1d7c187935763b6e496b4c734e7b487f3c6b407034772e7d367d3c86298927782e78338220831c7839743c694166416c4a754a7c436937702f782f7b3e7c3f8a378c3779327b33892b8a287740723f673b64386845704c784c6a32722f793378467d468b4a8d4b793a7e3b8d3e8e3c75487244683a653466446d4f72556c3374347b37764f7d538a5f8b61794480498d558f537452714d693e673766476a556d5e6d39763c7d3e74597c6287748876785080598b6b8d6a735e70576a46693e674d685d68686f437848804b72657a738289838c775e7f6d87838a83726c70656c516c4968566666647271507a59825f707376877ca07ca4766e7c84819c849e717d70756e606e5869646573627d73627b6c83756e82739a75b475b8748078987bb37db570906f886e736f6b69766584618d73757a81828b6d9570ac71c671ca739376ab77c679c96ea56e9c6e876f7f698a649861a2738a799880a36ca96ebf6ed96edd72a874c074da76dd'},
['2_pike']={'',217,81.54,89,211,0.918,'539a53905175536b51774f8c51a1527a538f5aa1539f53c04de051e5549f52c14de152e5539a538f5275546b52774f8c50a1537a528f56a3539f56c051e055e5549f56c151e156e5539b53915277556d53794f8e4fa3537b519053a552a059bf56e05ae554a05bc057e15ce5539b53915376566d5479528e53a3537b529055a552a059bf56e15ae554a05bbf57e15de45495558b55705966567259875e99557459895f9a539a57bb53dc58e0559a59bb56dc5be05889597f5b655f5c5c6764756e7e5b6864766f7f568e57b051d055d5588e59b054d059d55b7f5d76625d665562606d657765615f6d647964598457a64fc452ca5b8459a651c455ca5f76626e69586f52695b745e7f5c6959755c80595d7b579b4db750bf5e7a599b4fb754be626e676871577856705b7b63856771587c5f87635f725a924fae52b661715b9151ac55b466676b65785d7e5f76617d71867e785c806c8978626a5d8a53a656ae64685f8855a459ab69616f637c65816c7a697b7e7f927c637f78848c6662608358a05ba868606381599d5da46d5d72617e6e81777a707685749a7e6a7b7f7b94695c637c5b995ea16c5a667a5d97619e705974617d747f7f797571856b977f70778072916d5766765c925f9a705568745e906297745776607b787b8477786d80638c7e74747c6b887153676f5b885e9174526a6e5e87618f78567860787a7684757869775e7a7b76707566787551686659785a8279506b655c785e817b55795f7477707e717467695c6278756f6a65627a506959585e56687d516c595b5e5b687f577b5e71706c726f6c69586247756f705b6a4a7f526e475e395b4082537149613b5f4282597d5c70646b616f5f704a6f357564774f773a83567b387519701986587e3a781b731c865c805b73576f5073547a447f3377597f4a8639875b8e3c97209418895e8f3e9922951b8961855b794e7744794c83488c407c51884d93458b629b56ad52ad488c649d58ae53af498d66895e814a803f814a8a4f9350834e8f549a548e699f74ad88b1828f6ba075ae89b282906d8e63884c8940884c8f58975e8a50955ba06191719e88a5a7aaa692729f89a6a8aba69476936c8f5291478f5495619c6991579a65a46d947a9e96a0b8a5ba957b9f97a1b9a6b997819777955d9752955f9a6da17696629e70a9799786a1a3a0c5a5c89886a1a3a1c5a6c89b8d9b839a689d5e9a6a9f7aa6839b6da37cad869b92a5aea2cfa6d39c92a6aea3cfa8d39e999e8f9e75a16b9e77a388aa929f79a68ab0949e9ea9b9a4daa9de9f9eaab9a5daabde'},
['2_rayden']={'wall',217,59.76,345,212,1.24,'a7aea7a7a694a88ca695a5a4a6b3a797a7a7acb4a7b2a7caa3e2a6e5a8b2a7cba3e3a7e6a9a9a9a1a98eab86a98fab9eb1a8a991aba1b1aca9ada9c5a5dda8dea9adadc5a8dcacddac9dac96ac82af7bad84b28eba8cad85b095b89aaba1acb9a7d0a9ccaca1b7aeb8c6bac1ae93af8baf78b171af7ab583bc7daf7bb489bd89ae97b1aeacc3adbeaf97bc9dc2b1c3aaaf89ae81ae6eb066ae6fb479bb75af71b679be73ae8cb89abab2baacaf8cbb96c3a9c3a2af7fae77ac64ae5cac65b36dba68ad67b666bb5bae82ba86c19ac293af82b894beabbfa3ae78ad71a95faa56a95fb160b656aa62b259b54bae7bb979c18cc386af7bb78fb7a8baa2a86ba664a154a14ca154a74ba93da258a84baa3ca96eb473bb89be84aa6fb47eb795ba91a25f9f59984c9744984a9b3c992d9a4f9f42a034a361ad6eb086b485a362b161b875bb719d549a5091478f40914392348e26934b984098349e55aa5dab75af759f58a845b449b643974c93498a4587418a408a3186238c4a9043903c984aa545a95aad59994f9938a328a22391458d4583468043833f83308023864b8848894592429c30a440a73c93488c378f218c208b4087427d4879487c417d327a24804d824c824b8c3b8e269a2b9c258d4283387d277a2a853d8141794d754f78457736732a7c517d507c5185377e288b1f8b18873e7a3c6f356d3b7f3c7d4278517557764a743c6e327b54795577577e3672337a21781b813c74426744664c793c78437953775b764d72406b3a7b557858755e77376b416c2c68297a3c6e47614f6157733f74447952795a764d70436a407a53775a7362713a684c623a5e3b733f674c5b575c5e6c437047784e7a55754b6e4569457850755972646a4065555a4c57506c446152555d5664664a6a4a744b7850724a6b49664d744d71586f646448625f55625468654b5c5c506952706052644f6e49724a6c4a654f62586d4b6b576b645e535f6a5477557e5f5459694e7951805a5c5d57654a6a49644d5f575e63654c64596667585e5b775289548f595e56764d88508e546856615c51604d5b545961596d5c535c605e6d536b55844e99509e546a52834a974e9c4e75506e535c5756535e526c5377535f546c57784d794f9249a84cac4e784e9148a74bab4885497e4b6b4e654b6d4b7a4d854b6e4d7b508747894ba146b849bc48894aa145b849bb42994391447e47784480458d48974581468f4a9a419d47b342ca46cd429c47b442cb46cd3cad3ca53e92408c3d943ea142ac3e9540a344af3cb142c63edd41e03cb042c73ede41e1'},
['2_reverse']={'rail',217,87.8,205,209,0.873,'34943489326d3561326e3085329b337234893b9c349934bd2ee032e5359933be2ee133e534943488336c3661336e3185329b347134883a9d349936bd30e035e5359935be30e136e534933588356c3961356e3385339c367136883a9d339937bd32e037e5359937bd32e038e439863a7b3c5f40553c623b793e8f3d633e7b448f388c3cb037d23bd83a8b3db037d23cd74175426b454e4945445248684e7a45534a69527b407b439f3cc140c7417a459e3ec043c549684a5e4d4252394c4653585b654f4556586067476f4d9142ab46b34a6d538d48ab4db2525e535455395930533e5a4d6255573a614a6c554f6559854c904e9a5362637756925b985a5c5a525a385d2f57405e4f65595e386944744c586468785b7c5d875d5e6f6467806c856263615a5d425f3a594c605e676d633f6d48774d606c736c6e76707f6663775e767a7b7f6a6f67685f525e4b5b5d636f6b80664d6e5374566979746d7f77817f6f6e7b62837c877f71796d72625f5e585e6b6879718768586c5c6e5e71827172847a847f76767c688b7d8d80787873726761615a646d6e7b78896c586b5d675f788170707c7a787d7c747a698b7c8b7f7e6e7a6970586a536e6575797b8973506d5565597f78706770776a79816b76658478817b856982647d53774e7d607d787c887d4b735168568672746469776378856674657b77767a8b6c8c668d558a508f62887681868a4d7e55725a8c757c696c7c6a7d8968766a757c6f7e916895629d519d4b9f5e966e8d7e97498c51825692718a6a7c7f7d7e8d647e6a747e708197599c52a741ab3aab4da25f9b70a1399941944698629a649379977992568a637b79797c9d49a142ac2fb128af3ba94fa663a628a330a3359d52a85aa671ab729846975b88728974a241a539ac24b11cae30ab46ad5ba81eaa27ae2ea24ab157b171b7739f3fa35898709b73a742a839ac21b018ae2cad43b159aa1eae2ab533a74bb65fb57dbb81a642ad5fa57baa7eac49ad3fae25b31baf2cb044b459ae24b334ba40ab51b86db58fba94ac4bb36cae8cb390b153b149b32cb722b331b447b85ab32fb741be50b05ab87bb49eb8a3b157b77ab39cb8a0b65fb754b837bc2db83bb94fbd5fb83cbc4fc25fb565bb88b6abbbb0b664bb87b7aabcaebb6cbc61bd45c13bbd48be5bc26abe4ac05dc76eba72c195bcb8c1bdbc72c195bcb8c2bcc17dc172c355c74bc358c36bc77ac35ac66ecc7fc082c8a4c3c7c8ccc182c8a5c3c8c8ccc78ec883c966cd5cc969c97dcd8dc96bcb7fd191c793cfb4cad7cfdcc893cfb5cad8cfdd'},
['2_roll']={'',217,96.92,110,217,0.817,'698b697f67606a536762657b67936866697f7194699169b962df67e46a9168ba62e068e56e8b6f7f6e5f71536e626f7b73926f65737e7c916e9171b96bdf70e46f9172b96de073e4738c7380756179567564797c828d75667e7a8a88729279b872de78e473927bb776de7ce2759077857b66815d7b6a82808d897c6a8779957f749780b976dc7be4769682b77adc80e278977a8c83718a6c8276898b958e83748f809d7f769d84bb76d979e3779c85bb78db7de3799d7e958a82928188878e9e9a9e8a829690a38c77a385c172d474df78a184c273d876e27aa980a4909d96a28ca18eba9abd8f9a99ada7aa77ad83ce6ed36edf79ab82cf6ed66fe17bb081b091b596c08db889d194db91b196c9a4cb77b27fd86bcd67d879b07fd76bce69d97ca082a58fb68fc38bb781ca89dd90b08ec99bd278a179c968b063b8799e7bc66aaf66b77c9981a18aba86c386ba79c37bdb8cb383c58dd7799873be689c62a17a9377ba6b9a669e7c9c80a683c47dc77fc371c06ed886bd7ac27ed97a9b6dba699463957b9473b66e9268927da77eb27cd075cf78ce6bc263d780ca74c372da7aa56abb6d9766947d9e6fb971946b907db97cc475de6fd872db67c95cd87ada71c86ada7bb768c371a36b9c7fb16dbe759f71977dc67acf6fe36bd96cdf65c958cf75e070c866d17bc368c475ac71a381bf6dbd7ba7789c7dd079d66be268d669de66c559c271e271c866c57ccd6ac17ab478a982cb70ba81b080a47ddb78de69e067d467dc69c35eb66ee273ca69bd7dd86ebe80be80b382d976ba88bd8ab17de477e368dc67cf68d96ec367ad6de076cb70b67ee277bd89ca8bc082e57ebd90cd93c37de477df6ad068c46ace74be73a56ed679c679ad7fe481bc91d595ce82e788c096db9cd47ddc78d56cc06bb26dbf79b67e9f70c57dbb82a47fde8bbd96de9cda81e08fc39ae6a0e17dc979c070a6709971a67ea5879473ac81a98a977fcc91b998df9ddd80ce94c099e7a0e57db67aab748f7581749081968c8c76958499908f7eba93b696de9cde80bc95bd95e59ce67da67b9a777c7a6f787e838a8f897982858d938b7eab92b592dd98e07fac93bb90e296e57d9a7c8e796f7c637a7183838f8a7b758586928d7da08fb68dde93e17fa08fba8ae190e57d927d867b677e5b7b69827f8c8d7c6d84828f917d988ab888e08ee37e988aba85e18ce57d8e7d827b627e567b657f7d87917c6882808b947d9485b983e188e47e9485ba81e187e57d8c7d7f7b607e547b627c7c81937c667f7f87957d9281b97de082e57e9280ba7ce182e5'},
['2_roundat']={'',217,97.0,57,217,0.95,'478b477f456048534562437b45934666477f4f94479147b940df45e4489146ba40e046e5478a487e475e4b5347614c775489486451785c85469045b93dde43e448904ab845df4be4478c49804c6151574c64566f61744c655a6d676e469241ba36dc3ae447914fb649dd4fe247924a88516b5764516f5c70676a516d5f6b6c6345993bbc2bd52ddf469652b949de4fe347964c8e56765d72567c61796c70567664717168459d34b420bd20c9469950bd44dc49e4489b4d965b8663855a8e668c71865b826980767945a230a61b9e19a9469b4cc23cda40e349a64fa45f9d66a05da76aa976a85e976c997a9645ac319e1e891a9247a345c833d936e24bb151b362b568bb5fc06cc879cd61ac6fb37db646b6359d2780218649ac3ec92ad12cda51a057a567b06cb863ba6fc97ad467a574b081b94ca33f8534642e674f993ea82aa62bae5c8961916fa273ac6aac71c17cd271977da688b4568b4c6943473d485c8149803774377b69846d8d78a47dae72ac71c67bd77d9986ac90be63845a61523e4d3c6a7b5b6d4c574d5d748c77967fb084bb78b770cd7adf85a68bbe91d36e8b65665d435a4077826e6a644d66517e8c809784b389be7eb974ca7ae08baa8cc490dc79897164683f683b81837e637b417f43898889948ab18dbd86b57bc77ce08ea98dc390dc8685815e7b377e348b808e5c8f3895399582948d8fab92b78fae87c483dc92a490bd91d7947e99579b30a030977a9f57a633ad36a385a09097aa97b799ad94c58edc97a494be92d7a581b464c043c649a47fb564c347c84eb08eac969faa9cb7a2ad9dc496d99ea599be93d5b48cc983dd75e07fb289c784db78dd83bb9bb59ea5a8a0b2a9aca2c19ad3a5a49dbb95cfbf9bd2ace6b6e6c2bc98cface2b8e0c4c197bb96ab93a499ae97a5aa9cb9ab90a2a598b6c59ad0bddedadbe3c397ccbcdadad5e2c48bbe85b174a973b378aa8aa198b174a8879d97c790c7b9cfdecae4c58ec4b7cbdcc5e1c48dc182ba66b45ebb6ab37daa8cbb69b17da68cc693beb8c3dfbde4c592bcb7c1debae2c58fc483c263bd59c267bc7db58fc169ba7fb191c595bbb8c1dfbce4c495b9b8bfdeb9e3c58fc483c463c058c466c07eba93c369be81b695c595bbb8c2debde4c495bab8c1debbe3c58fc482c463c057c466c17ebb94c368bf81b796c595bbb8c2debee4c495bab8c1debbe3c58dc481c562c156c464c27dbd93c467c080b895c594bcb8c3debee4c493bbb8c2debce3c58cc580c660c254c662c57cc093c566c27fba94c592c0b9c6dfc1e5c492bfb9c5e0bfe5'},
['2_sideleft']={'',217,97.0,278,209,0.915,'a78ba77fa760a9539f629b7b9993ae66b27fb794a2919eb99adf9ae4ab91abbaa9e0ace5a78ba77fa75fa9539f629b7b9994ae65b27eb695a291a1b89edf9ee5ab91acb9abe0aee5a78da680a661a8559f649b7d9896ae66b27fb796a393a5b8a4dfa4e5ab92aeb8aee0b1e4a78da681a562a7559e659a7e9697ad66b37dba8fa394a7b8a8e0a9e5ab92afb8b0e0b4e4a589a47da25ea3519b62967b9291aa60b36dbc72a290a8b4abdcace0aa8db0b3b2dbb6dea27da0719b539b46945990708c81a353ad50b5489f85a7a7adcdaed1a780afa5b4cbb8cd9e719b66934a923e8d538a6786759b47a33ca92c9c7aa795b1b9b3bca372af93b8b6bcb69a67955e8a46883b865286658372923f98329b229971a683b4a0b6a49f66ae7ebc9cc09b965f905883477f3e805583668472893d8e3190249669a271b386b68b9b5aab69bc7ec07d92578c547c4b77447c5a83688771803e87348a2b94619c63af6eb3729651a456b761bb5e8e5188527751724e796084698b6c794281388635925a955aa85aad5c91499948ac48b0448a4d845175596f597966856a8d64744a7c3d843c8f538e56a04aa54a8c428d459f38a23386498150746270667b6c88698d5b7154784381408c4c8956983f9d3c863e84489330952a83467f51766a73717e6f8b668b55715e734a7d458846865790379432803d7e4d882d89267f457e517a6f7979836e8e5f8950736871547a4a8441855888328b2b7b3d7c537f2d7e277b457c51806f807a88688e53874a776e715e784f7f3d85547f2e812775417c567630742c77467b4f856888728b5c8b4584427d6d75647654793c834c752e752771477b556d376b357348794d885b8d628a4c843a7d3b826679657558723d7d436a33682e6e4d7852644262436f4b764b864c8d4f853d7c357439835b7a62735f6c4273425e425b406c5471545b545a576b50714a803e873d7c3272326b39814e7b5f7468674a674c535d515d6a5a675f546f547467556c4c77357d2f712e67345f3c7b437a5b796e62545d634e804d826960617353915496635c66516d34722b66315c3c5445723f77577c6c5e5e597b50a04fa36765618558aa5aae606461586439682e5d3953474b516b4273587b6a5b68588c54b353b7646c61915cb85fbc5c6e5c625e43613757444e54465f654a6e5e786f5774579855bf54c46075609b5dc260c6587b586f594f5c4452524963426f61556a69747a538155a353ca53cf5c815ea55ccd5fd15488547c555d58514e5f46723f805c6265776e884f8e52af50d650db588e5ab159d85cdc'},
['2_sideright']={'',217,97.0,130,209,0.915,'528b527f526054534b62477b45935a665e7f62944e9149b946df46e4579156ba55e058e5528b527f525f55534b61477b45935a655d7e61964e914bb849df48e5579157b956e059e5528d5280536156554c63487c45945b675d8061994e924db84bdf4be5579357b856e059e4528e5382546257574d63497a458e5b695e82639a4d934cb84ae049e5579456b954e056e4538a547e575f5b54505e4c6b48715e67638069954e8e4cb448dc47e0589155b552dd54e0577d59715e5363495751534e4f46645d6a74728452804ca546cc45ce5b8556a750ce52d15b715e66664b6c4260455d3a5b2b6b56716b797856724d9343b641b85e7a57954db94fbc5f67635e6f477541693f68326822725576687d745a664f7e409c3f9d60715a834ba04da5635f685877487e45723d72317424785879697d745e5a5469427e407f63695f714d864d8c67576d547d4c844c7a3f79357b2c7c5c7a6a7b7363515d564861466065626663516e50736b5171518253895681447e397d367f62796a776d6849694953485146675a6d5a575a555e6f4d7550845b8a61864c823e7e3c7f67776a75656d42754560395e346a5373565f4a5c4c724978508564896d8956864381407d6d7569745c733e7d486c306b2a6d4c7856663f643e76467a50836b857689608a4a84447a6f72657656793d824d762d762671467a576e376c347a457c517e6f7f7a86698d54874a766d705e77507e3d84537f2d812675417b587632742c7e457d51796f7778816e8c5f894f72666f52794a8341855688308b2a7a3d7b547e2e7e2782467e4f7467706d7b6d88658a546f5a72447d428847855591379633803b7d4c892d8a268648804d71596c5b776584658c58704a793a843b8b4d89529b42a041873d84439533982d8a4b834b734a6e47755981628d5f763b82348c388d549153a554a9568d428e42a242a63e8e50884b793d7535784c815d8b677f318c3296398f5a9a5fac6fb073924a9a4cad5cb15b92558d4c8234802a7e408158856c8a2e9735a23d915f9e73ac91ae959754a363b180b580955c93518d338c27863c835481699533a13eac4793659d85a4aaa6ae9b5ea57caca0b1a1996498589539962d8e3e875481679d3ba94ab454966c9c909fb8a0bc9e68a58ca8b3acb59d6d9c619c429d3694468c5a846ba346ae56b96299749d9a9ec19ec6a273a697a7bfaac2a17aa16ea14ea342995291668976a853b364bd719d80a0a49fcb9fd1a680a9a2a9c9accda587a57ba55ca7509e5f96748f85ad61b674c081a18da3b0a2d7a2dcaa8dacaeacd5afd9'},
['2_speed']={'rail',217,96.76,207,210,0.788,'2e8c2e7f2c602f542c622a7b2c942e662f7f36942e922eb927df2ce42f922dba27e02de52e8b2f7f2d5f31532e612d7b2f932f652e7e33952e912fb929df2ee52f9131b92be032e42e8a2f7e305e34533061307b349231642e7d32952e902fb829df2fe52f9035b730de36e2347f357337543b49375739703f85375936723a8b338534ad2ed433d934853bab36d23cd63a723c663f47443c3f4a45604d713f4c4265497b39783aa032c537cc3b77429d3cc443c84168435c473d4c3447404f525a5d47434e5a576d406e419637b93bc1416d499342b948be48634a584f3a55314f3b5948644d4f4058556265466847903ab13eb94869518d48b14eb84e645159583d5e35573c62446d45584461586b684c684c8f3eac40b54e6b598a4fad54b45569585f6045663f60426a467643604f69627372526b518f41a943b25471638456a15aa95b6b5f62684c6f47684673477f4168586f6c797b596a568b44a145a85a746c765d8861906164665d714a784870427b42873c6f58746f7c7f5f625b7e49914a97606e726864716978685b6d5578467f44783c833b8f357753776d7d7f655861704f815186666578606c69716f6e557350804287417f388a3796327e507b697d7e6c5169665776597a6c5f7e5d7468796e75537a4d86408e40863690369c31854e7f667e7e724f716260716275735d855c7b6a80707c51804c8d3e943e8c349634a22f8b4c8563817a794d79616a726d757a5b8b5d826c8771824d874793399a39922f9b30a72b91488a5e86748049805e747277748057915b886c8d7189478d4198329f309828a029ab24964090568d6c874388597c6f7f71875197598e6c93729042933b9d29a4269d20a423af1f9c37974e96658e409157826c85708e4c9c5a94729a7797429a39a122a71da11ca722b121a02f9e489f6095419a5a896e8b75964ca2619b7fa1859e46a03ba520ab18a51daa29b32da52ba545a85e9c48a466917b93839d4fa86ca28fa894a54da641aa23af1aaa23ae34b53faa2bac45b25ca351ab749b909e99a554ae76a99dafa1ac55ad49af2ab420af2cb241b850b030b448ba5dab5ab081a6a4aaacac5bb480afa7b5acb35fb452b633ba28b636b64cbb5eb639bb4fc362b264b68cb0b2b4b8b364ba8ab6b2bcb6ba69bb5dbc3ec133bc41bc57bf6abd43c259ca6bb96fbf97b9bdbec3bb6fc295bdbcc3c1c176c26ac34bc840c34ec264c578c450c966d178c17cc7a3c2cac7cfc27ccaa1c5c8cbcdc884c978ca59ce4eca5cc873cb88cb5ecf75d887c88acfb1cad8cfddc98ad1afccd6d2db'},
['2_steep']={'wall',217,59.21,333,207,1.276,'a0afa0a79f94a18d9f959ea59fb4a098a0a7a5b4a0b3a0cb9ce29fe5a1b3a0cb9ce3a0e6a2a8a2a0a28da486a28ea49da9a9a390a69facaaa2aba1c49cda9fdea2aba4c49fdaa2dda59ea597a783a97da785ac90b396a786ad92b599a4a2a3ba9bce9ed3a5a1aab8a2cba5d0a794a88daa79ad73aa7bb083b788aa7cb185b98aa798a5b09dc29fc8a797adada5c0a7c5a88aa883aa6fad69aa71b179b87daa72b27aba7fa78ea5a69db89fbea88dada3a5b5a7bba880a879aa65ad5faa67b16eb873aa68b26fba73a784a69c9dae9fb4a883ad99a5aca7b1a879a871a95eac57a960b065b866a961b265ba66a77da795a0a9a2afa87cae92a6a5a9aba46da366a153a34ba254a951af48a256ab52b149a371a888a39fa6a3a471ab86a59ca8a09e609c5a964a964296499a3c992d984d9c409c309f63a776a38da691a063a975a48ca790995596508d478b408d458b35842c8f498f3a89309a56a661a278a57d9b57a763a27aa67e944b90498744843e864282347a30894686387f32954ba249a161a464964da34ca264a5678f438b4381437e3f80417b347333844580377835904299339d4aa14b91449b359f4da34d893e86407c4679447b4475386d3c7f477a3b733d8a3b8d24963699348c3d902598389c35843a813f7a4c764e794971426a4b7d4c7744704b8437801f8c298e24863882208e2991237f387e3f7a517756784f704e6c5b7d4f754d71597e3574258122821b80357725832184197a387b407c537b5a7951715771667e4f7754766378356b307621741a7a356e2f771f7618743b77407d4f7e577a4f755b776a7e4c79577c667239653d692666217438673c6a2467216f3f73417c487f4f7a4a77597c657c457a5580606c3e614b5c3458356e3d63495d335a356a446e4478427c45764576547c5d77407950805967465f58534c505269446056544c5251654c68497140764170437152775b7140744f7b57624f5d655166506e644e5e645165516c5f5662516a446e4269476a566e6069456c54735d5e595d72517c52835f585d71527a53815a625c5c624c6648614f625d6569624e655c6b6659655a7e508f52955a655b7d518d5493557056695a575d515a595a675e725a595e66656f5473558c4fa152a65573578b50a054a4507f51785265555f52675474587e536858745f7b4f83529b4db250b65083549a4fb153b44a934b8b4c784f724c7a4f8753904d7b53865a8c4a974fad4bc44ec74b9651ac4cc350c645a846a0478d4987478f499c4ea547904d9b55a145ab4bc147d74adb46ab4dbf48d64cd9'},
['2_superman']={'',217,89.21,35,210,1.094,'37933787356b385f366c3483359a377038873f9b379837bc31e036e5389837bd31e137e537923887376a3a5f376c3584369a386f37873c9c379839bd33e038e538983abd34e03ae5379338883a6b3e613a6e39853b9b3a6f39873d9d369839bd33e037e538983dbc36df3ce3379339893c6c41633d6f418547973c703f87469a369936be2ddf32e538993bbd33de38e33a8f3c8441694660426c4b7a5682416c4a7c5587389432b727d52bdd3a9439b92ed733de418044774b5d51564b61576562654a5f576663683e8533a324bb27c4408538a72bc12fc947704c6855515b4c555561556c51545261546e524474358a249c25a646743a902aa32cad4e64535e5e4a64465d4e694c74475e4a6b4a77464b6839772782278d4d673d7c2b892d9455595a5566446d42654871467c41664473437f3f515d3e672c6d2b78535b416a2f722f7d5b50614d6e3f753f6d437941843d6e3f7b3e873b57534459315b30665951475a345e346962496747753c7c3d7440803f8c3c753b823b8f395e4b4b4d384c355660494d4d3a4d395868436e427d3a833c7b3e873f933f7d39893a963a644551443e403b4a6743534440403f4b6f3f753f843a8a3f823f8d459849843990409c446b40583d4535423e6d3e5a3c4735453f753c7b3e8a3f9046884390539a5f8a3d944d9f59713c5e394c2b4834743a61384f2c4c357c3a813f904894528c4c8d6390789045925c97727839653a5525502b7b37683b5826542d833a8742925594618e5785677f7b93508c6187767f376c4062225c248236704265246027893b8b469161906d8c60805e7462935c885a7d618637744472206c1d8a36784675227021903e8f4a8d66896f89638052774690618a517f488e397b4283207e1892397f458623821c9643934c89618465875d854782338e5f8e498737963d8339932391199a3f863d9627941d9d49974c8954845188508d3f91298e559541952c9e45902ca32ba520a1489231a52fa725a3509e4d90458c3b9042993aa22b9448a03da72ea550a72bb740bb39a753a82eb742bc3baa59a6519c3c9b309c3ca63eb1399f40ac42b83cac5cbd4cc66dcb6bad5ebe4dc76dcd6bb164af5aa93fab33a940b248bc49ac44b84dc44eb169c27bc59fcba1b26ac47ac79fcd9fb775b769b54db741b54fbd5ac65eb652c15ece62b77ac398c1bcc6c0b87ac597c3bbc9bebe82be76be5ac14fbe5cc66acf70bf5fc96cd573bd87c8a6c3cac8cfbf87caa5c5c9cbcdc490c585c568c95dc56acc7bd585c66ccf7ddb86c495ceb5c8d9cddec595d0b4cad7d0dc'},
['2_tsuka']={'',217,88.0,4,210,1.172,'2b942b89296c2b61296e2785299b2a722b89329c2a992abd24e029e52b992abe24e12ae52b932b88296b2c60296d2884299a2a712b89309e2a982bbc27e02be52b992cbd27e12de52b952b8b2c6f30652c6e2c842e992c772e8f32a42a992bbc24dd29e22b9d2fbf29e12fe52ca12f983482397c347d378c3d99338d399f41af2aa126be18d71cdc2caa33c129dd2ee2359e39984289488742814b87558940954c9e58a4329a26ae14bb16c034a73db32fc634cb3e7e41794b6b516a4b625762635e4978567962783b7a2d8b1b971c9b3c8747903aa13ea7466f48674d5552514e4d5a4464374c62575a6151456c3f843199339c467853824b99509e4f664e5d49494b414a41512e561a4b54514454344f655a7859965d96506e6270658c6b8c585e5358474d44454646482e46184a554c404a2d595d6a4f77657b5f5b636b4e78627d5c60575a574c5a47554b544a3c4527505d50474b33625464307635782b6458653478397a2f6951645657645163555f53484f345b645b4e55396a4d5c346e2b6f206d505f37712e7223724d6e55646a5e6d61665f515b3f68686853614172485f436e2e6d2475496244723070267a4a7854726d6d746f696a576648766a74576b497944674f72316f287d456b507632732a83488253806f7c787d6b765c7152846a805b7652814272597836732f854276597b3677308c478d528f6e8d798b6b825f7c5b92698c5d815a89427f617e3d79398c418261823c7d3a944797519e6a9e769a698f628963a064995e8e6191448d688646804694429066894484469d49a24fad61af6da9629d62976bae5ca55e9b6899479b6c8e5189569c459e6a914f8d54a64bab4dba53bf5bb656ab60a671b94fb15caa6ea24ca86f97619369a44aaa6d995e9666ae4fb44cc243c846bf47b85bb671c143bd58ba6eab53b374a0749e7ead50b572a271a17bb754bb4dc53acc38c33ec055c26bc63cc754ca6ab459bb7baa88ab93b657be79ad86af90c05bc151c638cb32c13cbe52bf65cb3cd052d665bc60c084b79cb8a6c25fc682bd9ac1a3c862c858c83cc933c13fbb54b564d041d454d863c468c48cc5acc4b3cd67cd8bcdaacfb1d16bd060cf43cd3ac946c259b868d548d559d265ce70cb94cfb7cbbcd570d193d5b6d3bada77d96cd84fd445d552d065c772da54d464cc6dd87cd19ed7c1d1c6db7cd29dd8bfd3c3e285e27ae15edc54e061dd74d781e063d873cd7ce38bd8aadfccdad1e28bd6a8ddcad8ceeb91eb86ea69e65fea6ce780e290e96ee280d78ceb96e2b6e8d8e4ddea96e0b5e6d7e1db'},
['2_turn']={'',217,97.0,118,210,0.74,'6a8b697f67606a536862667b679369666a7f7194699169b962df68e46a9169ba62e069e56a8b6a7f685f6c536962667b67936a656b7e739469916bb965df6ae56a916bba65e06be56a8b6a7f6a5f6e546a62677b69946b656e7e769369916db867df6de56a916db968e06ee46a8b6a7f6c5f70546c62697b6b936c65717d7a9069916eb868df6de56a916eb868df6ee46a876b7b6d5c72516d5f6c78718e6e6174787f876a8d6fb568db6ee16b8d70b469da6fdf6d7e6e726f5374486f56706f78807058796d86776c8472ab6bd170d86d8475aa6dd073d56f76706a714a763f704d73647c6e73507d638a676e7c76a16fc773ce707c7a9f72c478ca726f7262734377377046755a7e5b7648805a8d5a7075799872bd76c57375809378b77dbe7468745c743c7831703f75507b49794282548f50716e7b8f75b578bc776e83887cac81b4766376567637792b71397448773c7c3c854f8f4a73697b8777ad79b57a68847f7fa484ab795e785278327b267234724272338038864b8f4575647a8177a778af7d64837a809f84a67b5a7b4e7b2e7d227430703e6d2e833488498d437660787d77a376ab80608177819d83a37d577d4b7e2c801f762e703b692d863289478b42795d767a77a075a7825d7f76809c81a380558049822a821d792c703a672e89308a4588427b5b7477779d74a5845b7d777f9d7fa3825482488529851c7d2b723967308b2f8b4486427e5a7376789c74a4865a7c787f9f7da5845485488829861c812a763a68338c2e8b448344815a74767a9c75a4875a7c7980a17ca6875587488a29871d852b7a3b6c388d2f8a448147845b76797d9e78a6895b7d7c82a37da88956894a8b2b881e872d7e3d723d8d3089457f4b885c7a7c82a27ca98a5c7f7f85a67fab8c598b4d8c2d88218a30834079448c3388477e508b5f7f8186a781ae8c5f828388a983af8e5c8d508d3189258c338844804b8d3689497f568e6384878bad86b38e6285878cae86b3906190558f358b2a8f388c4886528e3a8a4d815c9167898c8eb389b99067898d8fb389b89366925a913a8d2f913d8f4e8a5a91408c538462936c8b9290b98bbe926c8b9391ba8bbe956e956194429036944592578e6493478f5b886b96748d9992c08dc594738d9a92c18cc59776976a964a923f964d9560916f965092648b75987c8fa094c78ecd977c8fa294c98ecd9a7e9972995295479955986a947b9858956d8e809a8491a896cf91d4998491aa96d090d59c869c7a9c5a984f9c5d9c7398879b609976928a9d8c94b19ad895dd9b8c95b29ad994de'},
['2_wall720']={'wall',217,53.32,331,209,1.369,'a2b4a2aea19ca396a19ea0aba1b9a2a0a2aea7b9a2b8a2cd9ee2a1e5a3b8a2ce9ee3a2e6a4afa4a9a497a691a498a6a6abada49aa5a8abb2a4b3a4c9a0dea3dea4b3a7c8a3dca7dda6a5a79ea78da987a78eac97b394a790aa9eb1a2a6a8a6bea2d2a4cfa7a8b1b4b1c9b3c5a99ca995a984ab7ea985af8db588a987ae93b593a89fabb4a6c7a7c2a99fb4a5bab7bbb0a993a98ca87baa74a87cad86b481a97eaf86b681a996b1a3b3b9b3b3a996b49fbbb0bbaaa98aa883a672a86ba773ac7cb277a775af77b46da98db394b9a6b9a0a98db19eb6b1b7aba984a87da46da566a56eab73b06aa570ad6eb161a987b38bb99dbb98aa87b099b1afb3aaa57aa3749e659e5e9e65a567a75a9f68a765a957a57caf85b599b794a67dae8db0a3b39e9f6e9d69965d9556965e9c5d9c50995fa05ca04ea070a97baf8fb18ca170ab7cb090b38d9a6397608f588d518e5a945b90509256995497479a67a46ead7eaf7d9c63a76baf7ab277955b915989548550885b8d5e885a8c4e924e8d469560a064ab6bac6b9757a25cad63ae608f548c5483547f54845c8a5f8566844c8a4c854f91599c5aa858a95b914f9c50a74fa84f8a4f87527e577b5c805b885a86687e538552835f8c50984ca240a4448b4c9648a03da241844c82517c5d7b657b5a8151815c7e5e8557866485488e3a94289728874b903d972b9a2d7f4a7e517d627c69785e7851755981618354815d7d467f31821c811882488433871e871c7a4a7b517e617d687c5e7852745c7e607955756079467333721e6f1c7949743572206f20744c77517d5d7e627f567a4a7c4c79617358745c75476c3765296425714e693e62305f2e6f5072527a577d567c54764c7c437758714f76466f4e65435a415a3b6c5063455842573c6a556d547551794d765871597655724b6c497141695a605a555f545e67525e5353575253645d67596e50724d70586c6372686c4b68516d5264625e70547a557e625a5c68527253745f66616168556b52685a66686b726653655f6a665e6a5d7f548c55925d665c7b5388558d59705b6b605c6458605f5f6c6277605d616a66735874598a519a53a059725a895299549d547d557658665b61586858745a7f58685b74607d538054964fa951ad547f569550a953ac4f8b4f855173546e51755181548a517655815b884e8f51a44db94fbc4f8e53a34eb852ba499e4a974b864e804b884c934f9c4b895093569949a14fb44ac94dcc4aa150b34bc74fca44b144aa45994893459b46a74ab0459c4aa650ad44b44ac646da48dd44b44cc547d94adc'},
['2_wallback']={'wall',217,64.02,335,208,1.186,'9faa9fa29d8e9f859e8f9c9f9db09e919fa2a4b09fae9fc89ae29ee59fae9ec99ae29ee5a1a5a19da088a380a089a399a9a4a18ca39ca9a8a0a9a1c39cdca0dda1a9a5c2a0dba4dca498a490a47ba774a47daa89b287a57fa88fb095a39ca4b79ecea1caa49cb0abb0c5b3c0a68da785a771aa69a772ae7cb576a774ad82b683a691a9aaa4c1a6bba791b49abbafbca7a783a77ba666a85ea667ac72b46da769af72b76ca687b096b2b0b3a9a787b492bca6bd9fa778a670a45ba653a45cab65b35fa55fae5eb552a77cb381bb97bb90a77cb18fb7a6b89fa670a568a155a24ca155aa57af4ca258aa4ead3fa773b272bb87bc81a774b089b0a3b39da265a05e9a4d99449a4ca143a2339b50a041a031a268af6cb584b87fa369ad7cad97b1929d599a539246913e9244943491259449963893299e5caa65ad7fb17e9f5dab6baa86af85984f944b8b42883a8a3f8a2e84228d448e3389269951a751a86bac6c9a52a854a96fad6f92478e4584408139843d842c7e1f87428931842394479e36a54ca94a9549a039a74fab4d8d4189417e417b3c7e3e7f2d7b1e8143843282228e408f259b319e2c904291279d34a12f883d843f7a46764479437a3278227d467f367e25883a80248e248f1c8a3c83259125921d823a7f40784d734f764a753a732a7b4c7b3b782c8236752d812081198537782d842083187d397c4078547559765172426e357b51774272357c356f3a7624731d7f35713a7823751d783979417a56795e7754704a6a427c5276496d4276366b476b2c672978356d466d2b692a723c75427c527d5b79526f4f684f7d4e754d6c4d703a6951623c5d3e72396b50623c5f3f6d4071437b4b7e52784c6f5268597b48734e6b566a40685a5b5358596c3e69595c535a5a68466c4577447b4774476d5269607642714f6c5d65486562586a587267466661596a5a71624e664a704175426e446a5469646f416d516c626051626b577a5882614f636a58795a805d57605268446d42674765586768684568566b655b5b5e755487568e5c5a5f745485578b58635a5c604b6547604e5f5e626c604d635d686a566659814f94529b57655a80509353995270546858555c4f585759675d7358585d6663705174538e4ca54faa5273558d4ea451a84d7f4e775062545c50655273577d506657725e7a4c83509d4ab54eb94d82519c4cb450b8489148894a754d6e4a774d85528e4a785183598947954dae48c64bca48954fac4ac54ec842a5439d44884781448b47994da2448c4b97539e42a949c044d948dc43a94bbf46d74ada'},
['2_wallflash']={'wall',217,58.98,337,211,1.185,'a3afa3a8a195a38da296a0a5a1b4a298a3a8a8b4a3b3a3cb9ee2a2e5a3b3a2cb9ee3a2e6a5aaa5a2a48fa688a491a69faca9a593a6a2acada4ada4c6a0dda4dea5ada8c5a3dca7dda79ea797a884aa7da885ad90b58ea887ab96b39ca7a2a7baa2d0a5cda8a2b2b0b2c7b5c3aa94aa8daa7aad73aa7bb085b77fab7db08ab88aa998acafa7c4a9bfaa98b79fbdb2beacaa8aaa83a970ac68aa71af7bb676aa73b27bb975aa8eb39cb5b4b5adab8eb798beabbfa4aa80aa79a866a95ea867ae6fb56aa86ab169b75eaa84b588bc9cbd96ab84b496b9abbaa4aa7aa872a561a658a561ad62b259a664ad5bb14eaa7db47bbc8ebe88ab7db391b3a9b5a3a46da2669c569c4e9d55a34da53f9e59a44da63fa46fb074b689b985a570af80b197b5939e619c5c944e9446954d973e953096519c459e369f64a971ad88b086a065ad67b37cb678995896548d4a8c438d488d38882c904d964198329a59a663a87bac7b9b5ba54cb156b3509450904e87498443864685377f2d8a4b904092329551a24ca663aa6396529a3aa532a52a8e4a8b4a814a7d4680487e39782f844c8a418d3290499837a149a446914b8e33941e9219894685487c4e784d7b4b783d71347f4f844287348a448a2b9732992c8b45843282197f188343804879557556775273436c3e7c538045803784407c2d8825881d86417b3472226f267e427c49785b75607658704d684d7b587c497a3b7d3f713a7825751f803f733b673365397843784b7a5e7865775c6f56675d7b5a794c754177406b4a6b31672f79406c4260415f487346754c7a5c7b64775c6f5d69697b58764e70477043695763425f43734266485a4a59516d4a704e79587b5f76596e5f6b6d7955734f6c4e6b4967605c5459596d48604f5451545968506b517553795873556c606b6e75516e51685765506469586a5771674f5b594f5e4f65625766566f5074526e53695f686e6f506957656360596272577d5784615858694c734e7a5d61605d67516c4f66546361636f6751655f656c5b645d7c558e57945c6257794d884f8e576c59665f5663535e595c675d745f585f666273556f5788509c53a1566e55874c994f9f5179537257605a5b56625570567c576259705e7b507c51954bab4eaf517c51944ba94ead4c874d804f6d52674f6f4e7c50884f70537c59864b8b4da348ba4bbd4c8a4ea249b94dbc46984791497e4c784980498d4b9849814d8d5396469c4ab345ca48cd479c4cb247c94bcc41ab41a44391458a429343a046ab439447a04ea940af46c541dc44df41af48c443db47de'},
['2_wallfront']={'wall',217,62.78,335,209,1.186,'a0aca0a49f8fa0879f919da19fb19f93a0a3a5b1a0afa0c99be29fe5a1af9fca9be29fe6a2a6a29ea18aa482a28ba49baaa5a28da49eaaa9a2aaa2c49ddca1dda2aaa6c3a1dca5dca59aa592a57da876a57fab8bb388a681a991b197a49ea5b7a0cfa2cba59eb0adb1c6b4c0a78fa887a873aa6ba875ae7eb679a876ae84b684a793aaaba5c2a7bca893b59bbcb0bda9a885a87da768a960a76aad74b56fa86cb074b86ea788b198b3b1b4aaa888b594bda8bda0a87aa772a55ea756a65fac68b462a661af61b655a87eb384bb99bb92a87eb291b8a8b9a0a872a76aa556a74ea557ad5cb453a659ae52b344a876b47bbb90bd89a876af8dada7afa1a367a460a54ba744a54dad4eb345a54eae48b33aa36bab7fab99ae95a36ba4859c9aa0989e5ca056a644aa40a546ad49b441a646af46b63c9c6099798d828e889d5f98768a7b8c8198529c4ea441a940a344ab4cb248a442ac4ab5479655906d8366816c9754916b84628269934a9748a142a644a045a354ab59a142a551ad58904d8d66815b7e61924b8e6482587f5e8e4492459c46a04b9a4997599a689c449a549c648b45895f7e527a578c448a5d7f4f7c5588408c43954d9854924e8a578664964a8f52895f853f83597947764a873e84577b457848833d85438b548c5d88547f5278548d50854f7c52803b7a52753a713b833a7c517739733a7d3c7e447f587e607c56754c6f4581547b4b73447c397149732f6f2b7e387348742e712c783d774473576f5b70546d456a37765472456d3877396a3c71266f207a396c3c73257020733f704567516352664d673d682e6b506c406b30733c672f72217119753d6930741f72186d4369455f4a5b475e466339682b634b683d6b2e6e4169297522751a70436b2b77217719684964485a44573f5942603a67305d47643e6a3369496c2f7a2f7b276b4a6e317c2f7d2862515f4d5644533d56425d3f653758476143683a64526d3f7a487c4165536f417c4a7e435d5a5a555248514052475a486143544b5d4b66455e5c6b537564785f5f5d6c55766679615865555f4f4f4e464f4f56545d545153595762545868666b6d81707f5969676b6d8271805274516d4c5a4d524c5b526558694e5e56665e6853775e8661a065a054785f86629f679f4d854c7d496a4b614a6b4d77537f4a6d52785a7d4d89559d56b75aba4e89579c58b65cb84795478d46794871467a49884e91477c4d88558e479850ad4ec751cb489951ac50c654c942a7429f428b4483428d449b49a6428e489b50a342ab4ac047d94adc43ab4cbe49d84ddb'},
['2_wallfull']={'wall',217,54.65,329,210,1.232,'a1b3a1ac9f9ba1949f9c9eaa9fb8a09ea1aca5b8a0b7a0cd9de29fe5a1b7a0cd9de3a0e6a2aea2a7a296a48fa297a4a4a9ada399a4a7a9b1a2b2a2c89edea1dea3b2a6c8a1dda5dea5a4a59da58ba884a58caa96b194a68ea89cb0a1a4a7a5bda0d2a3cea5a7afb4afcab2c5a79aa793a882aa7ba883ad8cb486a885ac91b491a79ea9b3a5c6a6c1a79eb3a4b9b6bab0a791a78aa778a972a77aac83b37fa77bae83b57ea794afa2b1b8b2b2a894b39ebab0baa9a788a781a56fa668a570ab7ab174a673ae75b36ba78bb193b8a5b89fa88bb09cb5b0b6a9a781a67ba36aa463a36baa70af67a46dac6baf5ea784b289b89cba96a885af97b0adb3a8a377a1719c629c5a9c62a364a6579e65a562a754a379ad82b396b692a47aac8bafa1b29c9d6c9b66945b9353945a9b5a9b4c965d9e5a9e4b9e6ea878ae8db18a9f6ea97bae90b18c9862955e8d568b4f8d57935691499056985496469964a46bac7caf7a9b63a66bae7bb177935a90588754844f86578d56884c8a51914e8d42945d9f5eaa69ac669659a15bac64ae5f8e548a5481557e52815b88598254844f8a4984428f579a54a655a85390509b4da74da848894f86527d5979597f60855b805e7d5083487d498b529549a041a2408a4a94409f389f34844d81527b5e78637f63855b836578577d4c7a54874d8f3e962c982c83478b37932693247e4b7e527b637a6a7f6483578761785e7b517d5b81498634871e8a1c7d478132831c851a794c7a527c637e697e637e55855a7a5f7b5182567a497a32751e771a78487831731d7618744e76537c5f80617c6278577f5a7c59794c814c724e6d3c632f642a73496d37642966236f5272547a587f587960735d79617a4f75497b4a6d55634f584957496e4c6446593f593d6a576d5676527a51755b70627668744b6f4e7551685c5f635365536a68535f5a535d535e645e675b6f5273506f586c65726e6d4e6a58705e63635e74537d5484635d5d6e5278537c5f67626268566c53685a66686b72675566626b6b5e6b5c81538e55955e685c7e538b55915a715c6c615d65596160606d6478615e606b657659755a8b529c54a25973598a519b54a0557d567759665c61596959755d7e59695b755f805481569750ab52af5580569750aa53ae4f8c50855274556e52765381578952765583598d4f8f53a54eba51bd508f52a54eba51bd4a9d4b974c854f7f4c874e9252994c884f94549e4aa150b44bc94ecd4ba150b54bca4fcd45b045a946974991469949a44dac479a4aa74fb045b34cc547da4add45b34cc647db4bde'},
['2_wallgainer']={'wall',217,59.67,349,208,1.229,'a9aea9a7a894aa8ca895a7a4a8b3a997a9a7aeb4a9b2a9caa5e2a8e5aab2a8cba5e3a8e6aba9aba2ab8ead87ab90ad9eb3a8ab92ada1b3acabadabc5a6ddaadeabadafc5aadcaeddae9dae96ae82b17bae84b48fbb8caf86b195b99bada1aebaa9d0abccaea1b9afb9c7bcc2b093b08cb178b371b17ab783be7db17cb689be89b097b3aeaec3afbeb197bd9ec4b2c5abb089b082b06eb267b070b67abd75b072b87ac074b08db99cbbb3bcadb18dbd97c4aac5a3b07fb078ae65b05dae66b56ebb69af68b767bd5cb083bc88c39cc395b183bb94c0aac1a3b078af71ab5fac57ab5fb360b957ac62b459b74ab07bbb7ac38dc587b17cbb8dbca5bf9faa6ca866a356a24ea355a94caa3da459a94ba83cab6fb673bd89bf84ac70b879bd8fc08aa360a15b994e9846994c9a3d962f9b519d419a33a462b06cb284b583a563b25eba71bd6c9e569b529249904292479037892e944b953b912f9f57ac58ae70b171a058aa47b550b84a984d954b8b4688408b438834812b8e488f388b2b9a4da33daa52ad509b4f9c36a932a92b92468e4684468142844382347d2787488938862a9345942c9f38a23395478f319923981c8c4188447f4a7b487e477d377b29824a833b812c8d3f852b922a93238e4084328c1e8a18863e83437b5078517a4d793e77307f4f7e407a31863b7a328527841f883c7b377f1f7c1b7f3d7e447b56775b7853744571397d537946733b7e39723e792976238139743f73267025793d7a447b577a5f7856724c6c457d54764c6f46773a6d496e316a2e7a396f4968346537733f75457b547c5c7954705269517c5075506c52703d6a53633f5f40723c6c52604a5e506c437046794d7c54774f6e54685b794a72516b5a6a43675c5b55595b6b42695a5d625d6966496a487447784b724a6c55686274466f526a5f644b6464586b5772654965625c745e7a6051634e6c4571456b48685767666c456a5469635e535f6c557a56815f52606b597f5c845a5a5d5664486847634b615b6369634963596667585e5a765186528d595c5b755388568d536656605b505f4c5b525a615b6e5b525c60616d526954824c944e9a536855814d9350994d734f6c525a5654525c516a5376525c556a5a754c774e8f47a54aa94d764f8e49a44ca84782487a4a674d61496a49774c824a6a4e7754804686499e44b547b947854b9d46b449b74094418d42794573427b43894693437c47884e90409845af40c644c9419847ae42c546c83aa83ba03c8d3e863b8f3c9d40a73c90419c47a53aac40c13cd93fdc3bab42c03dd741da'},
['2_wallleg']={'wall',217,63.83,331,207,1.182,'9dab9da29c8e9e869c8f9aa09cb09d929da2a2b09dae9dc898e29ce59eae9cc998e29ce59fa59f9d9f89a1819f8aa19aa7a49f8ca19da9a79fa99bc393da97dc9fa9a3c39edca2dda299a291a27ca574a37ea889b087a37fa88eb191a19d96ad8bbc8eb9a29caeacaec5b1c0a48ea586a571a869a573ac7db377a674ad7fb57ba492979d8ca78da2a592b398baadbba6a583a57ba466a75ea468ab72b26da56aae6db563a5879c9b92a893a2a587b48abb9ebd97a578a470a25ca454a35da966b160a35fac59b04aa57ca5969eaaa0a5a67cb482bb96bd90a570a468a055a14ca055a857ae4da158a74ca93ba574ab8baaa5ac9fa674b37eba94bc8ea1659f5e984d9844994c9f43a1349a509e409c30a168aa7cac96af92a269ae77b28fb68a9b5a995490468f3e90449335902593499438902a9c5ca76ba885ac849d5da96aaa85ae839650934b8942873a893f892e83228c448d3388269751a553a66daa6e9952a655a76fac7091488d4583408039823d822c7d1f85428731832392489d37a44da74c94499f39a551a94f8c4188417d41793c7c3e7e2d7a1e8042833280228d408e269a329d2d8f4291279c35a02f863d833f784574437742793277217c467e357d25873a80248d248e1d893c82259025911e813a7e3f764d724e75497439722a7a4c7a3b772b8136752d812080198437772d832083187c397b4077537358745071416d347a51764271357b356e397523731d7e3570397722751d773978417955775d76546f4969417b5274486c4175366a466b2b672877356c456c2b6929723c74427b527b5b77526e4f674e7c4e744c6b4c6f3a6851613a5d3c71386a4f623a5f3d6c4070437a4b7d52774d6e5267587a48724e6a566940675a5a5157576b3e68585b515a5867466b4576447a4874476d52685f7642704e6b5c64476562576857706645666058685970624d664a6f4174426e44695368646f416c516b616050616a56795781614e62695778597f5d57605268446d42674764576568684567556a655b5a5e745386558d5c595e735484568a58625a5c604a6547604e5e5e606c604c615d666b566658804f93519a57655a7f50925398526f546758545c4f585757665a7458575b6661725173538d4ca44fa95272558c4da351a74d7d4e765061545b50645173547f516455725c7d4c824f9c4ab44db84d81519b4cb350b7488f48874a734d6c4a754b844f904a764f84578d47934cac48c54bc948934eab4ac44ec743a3439b4486477f448946984aa3458a4a9751a042a749be44d747db43a74bbd46d64ad9'},
['2_wallpike']={'wall',217,58.47,323,210,1.186,'9bb09ba89a959c8e9a9699a69ab49b999ba8a0b59bb39bcb97e29ae59cb39bcc97e39be69daa9da39d909f899d919fa0a4a99d939fa3a5ad9dae9dc699dd9cde9daea1c69cdca0dda09fa098a085a37ea086a691ad8fa188a497ab9c9fa3a0bb9bd09dcda0a3abb1abc8aec3a295a28ea37ba574a37ca985b080a37ea88bb08ba299a5afa0c4a2bfa399afa0b5b4b6ada28ba284a271a46aa272a87caf77a374aa7cb276a28fab9dadb5aeaea38faf99b6acb7a5a281a27aa067a260a068a770ad6ba16ba96aaf5fa285ad8ab59eb597a385ac96b2acb3a5a27aa1739d619e599e62a563ab5a9e65a55ba94da27dad7cb58fb689a37eab91aba9aea39d6f9b689658965096589c4f9f42975b9c4d9d3e9d72a975b089b2859e72a785a99cac979864965e8f508f488f4f924193329153934393349966a470ac83af809a67a475aa8aae86945b9156894c8744894a893a872b8b4e8b3f8a30955ca25ead68af63965ea360ae6bb06590538c51834d8047824b803b7d2d854f8440813291539a44a639a53292559c45a73ba7348b4e874f7e517a4e7d4f7940743481527e4479388c4c8c348f1c8b188e4e8e35911e8e1a8649834d7a567755795374466e3b7d567949743e87477f34781f7521894881357b20782282477f4c785a745b7757704c69447b59754e6f468243763c6a3267378444783d6c336a387d467b4d775e7462755b6e5466507a5c73556c517c427047634962507e437247664965507847784e78617667765f6d5d655e7a5e735c6b5d77436d52625e626579436f51645e65657349754f7a607a6877606f64676a7b5c74616d6771466b5c636f657573466d5b666e68746f4d72507a5a7d61785b71656b707b577560706b6c4c6964647b677f6e4b6b6366796a7d6a536e5277517b55755471616e6f774f735d716b6754666c628365876952676b64826785655a6856714c754c6f4f6d5e6c6d704c6f5b6e6a635d62755d8c6090645b63745f8b628e6063635d694e6d4b68516760686e6850685f6a6d5f665d7f58955b9960655e7e59945d985c6e5d67615564506057616564716158626666735b715a8a55a058a45b715b89569f59a3577a587259605c5a59625c6e60785a635d70627c567d589654ac57b0577d589554ac58af52885381536e56675370577b5c825471587e5e88528c56a352ba56bd528c56a352bb56bd4d9a4e934e8051794e82538c58914f83538f5a984d9e53b24fc953cd4e9d53b34fca53cd49ac49a54a924c8b4a944e9f54a54a954ea255ab48b050c44bda4ede49b050c54bdc4fde'},
['2_wallroll']={'wall',217,67.17,339,210,1.194,'a0a7a09f9e89a0819e8b9d9c9ead9f8da09fa5ad9faca0c79be19ee5a0ac9fc89be29fe5a2a1a298a083a27aa085a297a6a6a186a596ada0a2a6a3c19edca2dda2a4a6c0a1daa6daa594a48ca376a56ea37aa78aad97a478ac82b586a59aa6b5a2cea5caa597afacb0c7b2c1a889a781a66ba862a66faa7fb08ca66db072b973a78eaaaaa5c1a8bba88bb39fbcb5bbada87da875a660a857a664ab74b081a761b064ba65a883af9bb2b5b2ada980b493bda9bca2a872a86aa654a84ca658ab68b175a756b158ba58a877b28cbba3b99ba975b487b6a2b79aa86aa862a64ca843a64fac5db367a74eb14fba4ba86fb185b89eb795a96db282ad9caf96a35fa456a341a538a341aa47b246a445ad43b63ba362a87ba697a992a463ab7ca394a7919e539f4b9f39a233a035a82fae23a042a93eaf369e539f68957c977e9e59a27097829a8699489a449b389f359c30a427aa199b42a444aa4198469d53905d916098509d5d9169946f9340953e97399b39982fa127a81c9643a04aa74e933b9e3f9145934593479d4b945297568e3a8f3a933c973f94329c29a5239146994da2548e339c33923294308d409b3f963e9a4089358a388e4291478f38952d9d298b4a924c9a4c892e98318f2692228739963b942f983183328439874a8b518a418f33952e854e8a479140842b92348b1f8e1a8233903a902594267e317e3a804f8356834a893c8e327d4d83428b377f2c8d38871e8a187c2e8a398d1f901f7832783a794e7b547b4f8244883776487d3b85327a30873a8421881d772c84368a1d8e1c7335723b7148734b744e7b49823d6f3e77337f2f7537823c82298728722e803289218c206e396d3c6a406c406d4a744a7c446935712e7a2f6f3e7d3f813886396e337c33872d8b2c6840673f643a663666446d4c764d64306c2e7531694778477e4c834e693b783c8340873c634862445f3960336043674e70555f3268327134634f725478617c636345724a7b567f535d525c4d5a3d5b365b4661536a5b5a38633a6d3a5e5a6c636f7673795e516c5b716d756c585e57575545573d564c5c5a646256425f46684558656476658c6990595e656e66856a85536d526550505348515657635e6a51505a55645553735b8a5aa35ea7536e5d845c9e60a04d7d4d754c5f4f574c63526f5a754d6156675f674d82549b52b656b94e80569754b259b54891488948734a6b48764e8255874875517c5b7c489650ad4cc750cb489552aa4ec452c842a6429d4387457f438a4897509e438a4c93559542aa4bc047da4ade43a94dbe48d84ddc'},
['2_wallside']={'wall',217,65.93,241,209,1.184,'83a983a0838b84827e8c7b9d7aae888f8ba08eae80ad7dc77be17ae586ad86c885e287e583a2839a8385847c7e877c977ca188888b998fa480a77fc27edc7edd87a689c088da8adb8496838e837884707e7b7e867e82887b8c8b8f90819a81b682cf82ca87998da78cc28ebc848b8482846d85657f6f7f797e7289708d7e907d828f80a883c082ba888e8e958dab8fa3858085778562875a80637f6e7f698a668e6f92698284819484ae82a788848c908ca58d9d8575856c8757894f82578062805d8c5c905d945381788081849882908779898e88a7899f856c866489508c49844e8253834b8e5692529846816f7f75818c80858772868b80a3829d836085588b468e3f8642863e88318f4d95489c3c80607c6e788877828566817f78937a908253854d8d3e913989388b2e8f1f8f4797439f3b7f5276636e766b76835a7b6f717d7180814985448e3a93378b328f28951b904496449f407e4675536b5c675f8150775e6e676c6c8041843e8f3994388d2f902997208f4392489b497d3c78406c4669477f47794c6d526a567f3a833a8e3b933e8e318e2b92278c458b4a8f4e7d347e3470336e327c407d406f3f6d427d3582388c4190468d378b2d8b2c8849844983487d2e8330752773237a397f3b723170327c327f388748894f8a408932862e814d7d467c3e7d2b84337a20791b78337e3a742772257b317c397f4e7f558449873a8431794d764179367e2c82377e1e7e19772f7b397720761c7a32793a764e74547c4e824381367148723a77317d307f3a8121841c772c79367c1d7c187935763b6e496b4d734e7b487f3c6b407034772e7c367c3b86288826782d7833821f821c7739733c694265426c4a754a7c436937702f782f7a3d7c3f89368c3778327a33882b8928763f723f673b64386846704c774c6932722f793278467c468b498c4b793a7e3a8c3e8d3b75487144673a643466446c4f72556b3274347a37764f7c538a5f8b60784480488d548e527452704c683e6637664769556d5f6d39753c7c3d73597b628673877677507f598a6b8c69725e70576946683e664d675d68696f4277477f49716479738289838c765d7e6c86828982716c6f646b506b4867566567647471507957815b6f7276887ba07ca4756d7b82819b839c707c6f746d5f6d5768636473617f72607a6a82706e81729a75b475b7747f78967bb07db36f8f6e876d716e6968746483608f73747a7f81866c946fab70c670c9729275a876c378c66ea36d9b6d866e7e6889649860a4728979957f9e6ba86dbf6dd96ddd71a773bd74d776da'},
}
-- END RUNVI FILM
function U.menuDraw(vw,vh)
    local sc=math.min(vw/1320,vh/779,2.35)
    local x,y=(vw-1224*sc)/2,(vh-700*sc)/2
    local ui=vise.ui
    local base={.050,.049,.095};local dark={.074,.073,.13};local card={.12,.119,.19}
    local white={1,.988,.957};local mute={.734,.739,.824};local dim={.587,.59,.706}
    local pink={1,.274,.508};local gold={1,.692,.317};local mint={.34,.939,.768}
    local pad=U.padUI;local T=U.t
    local function key(k,b) return pad and b or k end
    local function box(a,b,w,h,c,alpha,rad)
        if w>0 and h>0 then ui.draw_rect(x+a*sc,y+b*sc,w*sc,h*sc,c[1],c[2],c[3],alpha or 1,(rad or 0)*sc) end
    end
    local function stroke(a,b,m,n,c,width,alpha)
        if ui.draw_line then ui.draw_line(x+a*sc,y+b*sc,x+m*sc,y+n*sc,c[1],c[2],c[3],alpha or 1,width*sc)
        elseif math.abs(n-b)<.1 then box(a,b,m-a,width,c,alpha) end
    end
    local function grad(a,b,w,h,c,d,al,ar,dir)
        if ui.draw_rect_gradient and ui.draw_rect_gradient(x+a*sc,y+b*sc,w*sc,h*sc,c[1],c[2],c[3],al,d[1],d[2],d[3],ar,dir or 0) then return end
        for i=0,7 do
            local u=(i+.5)/8;local blend={}
            for j=1,3 do blend[j]=c[j]+u*(d[j]-c[j]) end
            if dir==1 then box(a,b+h*i/8,w,h/8+.15,blend,al+(ar-al)*u)
            else box(a+w*i/8,b,w/8+.15,h,blend,al+(ar-al)*u) end
        end
    end
    local function text(a,b,s,size,c,max,weight,align)
        s=tostring(s or '');if s=='' then return end
        weight=weight or 1
        local z=size*sc
        local w=ui.measure_text_px and ui.measure_text_px(s,z,weight) or 0
        if not finite(w) or w<=0 then w=U.len(s)*z*.64 end
        if max and w>max*sc then z=z*max*sc/w end
        local yy=y+b*sc+(size*sc-z)*.5
        if ui.draw_text_px and ui.draw_text_px(x+a*sc,yy,s,z,c[1],c[2],c[3],1,weight,align or 0) then return end
        local dx=align==1 and .5 or align==2 and 1 or 0
        if ui.draw_text then ui.draw_text(x+a*sc-dx*math.min(w,(max or 1224)*sc),yy,s,c[1],c[2],c[3],1) end
    end
    local function title(a,b,s,z,c,w)
        if ui.load_font and ui.draw_text and #s*z*.73<=w and not s:find('[^%z\1-\127]') then
            local sz=math.max(8,math.min(96,math.floor(sc*z+.5)))
            local id=U.typeface(sz)
            if id then ui.draw_text(x+a*sc,y+b*sc,s,c[1],c[2],c[3],1,id);return end
        end
        text(a,b,s,z,c,w,2)
    end
    local function note(a,b,s,n,width)
        local phrase=''
        for word in (s or ''):gmatch('%S+') do
            local joined=phrase=='' and word or phrase..' '..word
            if phrase~='' and U.len(joined)>n then
                text(a,b,phrase,17,mute,width,1);b=b+23;phrase=word
            else phrase=joined end
        end
        text(a,b,phrase,17,mute,width,1)
    end
    local function chip(a,b,w,h,s,bg,fg,z)
        box(a,b,w,h,bg,1,5);text(a+w/2,b+(h-z)/2,s,z,fg,w-12,2,1)
    end
    local function scene(i,a,b,w,h)
        if ui.draw_image and ui.draw_image('runvi/scene'..i..'.png',x+a*sc,y+b*sc,w*sc,h*sc,1,1,1,1) then return end
        grad(a,b,w,h,{.22,.15,.42},{.87,.32,.36},1,1,1)
        for j=0,18 do local t=h*(.12+(j*19%11)*.034);box(a+w*j/19,b+h-t,w/19,t,dark,.7) end
    end
    local function icon(k,a,b,clr)
        if k=='CROSS' then
            stroke(a-6,b-6,a+6,b+6,clr,2.5);stroke(a+6,b-6,a-6,b+6,clr,2.5)
        elseif k=='CIRCLE' then box(a-8,b-8,16,16,clr,1,8);box(a-5.5,b-5.5,11,11,dark,1,6)
        elseif k=='TRIANGLE' then
            stroke(a,b-8,a-8,b+6,clr,2);stroke(a,b-8,a+8,b+6,clr,2);stroke(a-8,b+6,a+8,b+6,clr,2)
        elseif k=='SQUARE' then box(a-7,b-7,14,14,clr,1,1);box(a-5,b-5,10,10,dark) end
    end
    local list=U.menuRows()
    local pos=math.max(1,math.min(#list,U.row));local cur=list[pos]
    if not cur then return end
    local p=U.pick;local profile=U.profile or modeIndex
    local home=U.tab==1 and not p;local binds=U.tab==2 and not p
    local ink=U.colors[home and cur.index or binds and profile or modeIndex] or pink
    local tabNames=U.settings.uk and {'РЕЖИМИ','КЕРУВАННЯ','ВИГЛЯД','СИСТЕМА'} or U.tabs
    U.rect(0,0,vw,vh,.012,.01,.04,.63)
    box(-7,8,1238,704,base,.44,10)
    box(0,0,1224,700,base,.985)
    grad(0,0,1224,4,pink,gold,1,1)
    box(0,4,1224,76,dark)
    U.logo(x+27*sc,y+11*sc,176*sc,58*sc)
    for i,name in ipairs(tabNames) do
        local a=242+(i-1)*155;local focus=i==U.tab
        if focus then
            grad(a,6,150,74,ink,ink,0,.12,1);box(a,77,150,3,ink)
        end
        text(a+75,32,name,17,focus and white or mute,131,2,1)
    end
    box(941,28,1,29,white,.15)
    box(969,38,9,9,enabled and mint or gold,1,5)
    text(990,33,enabled and T('RUNVI ON','УВІМКНЕНО') or T('RUNVI OFF','ВИМКНЕНО'),16,enabled and mint or gold,107,2)
    text(1195,33,'v'..VERSION,16,dim,83,2,2)
    if home then
        text(31,107,T('MOVEMENT STYLE','СТИЛЬ РУХУ'),16,mute,265,2)
        text(434,106,string.format('%02d   /   %02d',pos,#list),17,ink,100,2,2)
        for j,row in ipairs(list) do
            local b=147+(j-1)*92;local focus=j==pos;local active=row.index==modeIndex
            local tone=U.colors[row.index]
            if focus then
                grad(28,b,410,84,white,{.866,.852,.946},1,1);box(28,b,6,84,tone)
                for l=0,2 do stroke(392+l*9,b+71,401+l*9,b+52,base,4,1-.25*l) end
            else box(28,b,410,84,dark,.7);box(28,b,4,84,tone,.74) end
            text(50,b+30,string.format('%02d',j),18,focus and base or dim,37,2)
            title(97,b+23,row.label,31,focus and base or white,267)
            if active then
                box(365,b+13,60,23,focus and base or card,1,3)
                text(395,b+17,T('LIVE','У ГРІ'),13,mint,54,2,1)
            end
        end
        local id=cur.index
        local a=462;local w=734
        scene(id,a,105,w,299)
        grad(a,258,w,146,base,base,0,.99,1)
        grad(a,105,w*.44,299,base,base,.45,0)
        title(a+20,308,cur.label,44,white,632)
        text(a+22,367,U.caption(id),18,white,w-48,1)
        box(a,405,w,194,dark)
        text(a+22,423,key(T('QUICK KEYS','КЛАВІШІ'),'DUALSENSE'),16,ink,213,2)
        text(1175,423,pad and T('Hold ','Тримай ')..U.modName() or (U.settings.frs and 'FreeRunning Story' or 'RUNVI')..T(' layout',''),16,mute,355,1,2)
        box(a+22,453,w-44,1,white,.13)
        local bank=profiles[modeIds[id]];local shown,used={},{}
        local samples=({[1]={'@jump','fk_monkey','fk_dash','@roll'},[2]={'fk_front','fk_back','fk_gainer','fk_superman'},[3]={'fk_roundat','fk_flick','fk_doubleback','@roll'}})[id]
        local function take(k)
            if #shown<4 and bank[k] and not used[k] and bank[k][pad and 'pad' or 'keyboard']~='' then shown[#shown+1]=k;used[k]=true end
        end
        if samples then for _,k in ipairs(samples) do take(k) end end
        for _,row in ipairs(modes[id].tricks) do take(row.clip) end
        if #shown==0 then text(a+22,492,T('Assign keys in Controls.','Признач кнопки в розділі керування.'),18,mute,500) end
        for j,k in ipairs(shown) do
            local left=a+22+((j-1)%2)*350;local b=469+math.floor((j-1)/2)*63
            local raw=bank[k][pad and 'pad' or 'keyboard']
            local name=pad and U.chord(raw,U.assist and U.modName(raw)~='L1') or U.controlName(raw)
            local span=pad and 135 or 74
            if pad and ui.draw_line and (raw=='TRIANGLE' or raw=='CIRCLE' or raw=='CROSS' or raw=='SQUARE') then
                box(left,b,span,42,card,1,5)
                box(left+3,b+3,span-6,36,dark,1,3);icon(raw,left+23,b+21,({CROSS={.46,.79,1},CIRCLE=pink,TRIANGLE=mint,SQUARE={1,.58,.87}})[raw])
                text(left+43,b+11,name,17,white,87,2)
            else chip(left,b,span,42,name,card,white,17) end
            text(left+span+14,b+10,labelOf[k],19,white,323-span,2)
        end
    else
        local first=math.max(1,math.min(pos-3,#list-7))
        local bound=binds and 722 or 595
        local right=bound+28;local rw=1196-right
        local a=right+22;local ww=rw-44
        text(30,108,p and T('CHOOSE INPUT','ВИБІР КНОПКИ') or binds and modes[profile].name or U.tab==3 and T('HUD & GAMEPLAY','ІНТЕРФЕЙС І ГРА') or T('SHORTCUTS & DEVICES','КЛАВІШІ ТА ПРИСТРОЇ'),17,white,binds and 231 or 415,2)
        if binds then
            text(364,109,T('KEYBOARD','КЛАВІАТУРА'),15,U.device=='keyboard' and ink or mute,136,2,1)
            text(577,109,'DUALSENSE',15,U.device=='pad' and ink or mute,205,2,1)
        else text(bound-10,108,string.format('%02d  /  %02d',pos,#list),17,ink,119,2,2) end
        for j=first,math.min(#list,first+7) do
            local row=list[j];local b=145+(j-first)*57;local focus=j==pos
            local fg=focus and not row.bind and base or white
            box(28,b,bound-28,54,focus and (row.bind and card or white) or dark,focus and 1 or .86)
            if focus then box(28,b,5,54,ink) end
            local label=p and (row.key=='' and T('Unbind','Прибрати прив’язку') or p.device=='pad' and U.chord(row.key,false) or U.controlName(row.key)) or U.fieldText(row)
            text(47,b+16,label,19,fg,row.bind and 231 or (bound-50)*.64,focus and 2 or 1)
            if row.bind then
                local second=U.device=='pad'
                if focus then box(second and 447 or 292,b+5,second and 260 or 144,44,ink,1,4) end
                text(364,b+16,U.controlName(row.rawKey),18,focus and not second and base or row.rawKey=='' and dim or white,128,2,1)
                text(577,b+16,U.chord(row.rawPad,true),17,focus and second and base or row.rawPad=='' and dim or white,246,focus and 2 or 1,1)
            elseif row.value then
                if row.field~='uk' and (row.value=='ON' or row.value=='OFF') then
                    local on=row.value=='ON'
                    text(bound-85,b+18,U.valueText(row),15,focus and base or on and mint or dim,99,2,2)
                    box(bound-72,b+15,49,24,focus and base or on and mint or card,1,12)
                    box(bound-(on and 44 or 68),b+19,16,16,focus and (on and mint or white) or on and base or mute,1,8)
                else text(bound-20,b+16,U.valueText(row),18,focus and base or ink,(bound-48)*.32,2,2) end
            end
        end
        if #list>8 then
            box(bound+7,145,3,453,card);box(bound+7,145+453*(first-1)/#list,3,453*8/#list,ink)
        end
        box(right,104,rw,494,dark)
        if p then
            local old=p.device=='sys' and systemMap[p.row] or profiles[p.profile][p.row][p.device]
            local other=nil
            if cur.key~='' then
                if p.device=='sys' then
                    for id,k in pairs(systemMap) do if id~=p.row and k==cur.key then other=U.t(labelOf[id],U.fieldsUA[id]) end end
                else
                    for id,b in pairs(profiles[p.profile]) do if id~=p.row and b[p.device]==cur.key then other=labelOf[id] end end
                end
            end
            local function btn(k) return p.device=='pad' and U.chord(k,false) or U.controlName(k) end
            text(a,131,p.device=='pad' and 'DUALSENSE' or T('KEYBOARD','КЛАВІАТУРА'),16,ink,ww,2)
            title(a,166,U.t(labelOf[p.row] or p.row,U.fieldsUA[p.row]):upper(),31,white,ww)
            box(a,234,ww,1,white,.13)
            text(a,257,T('CURRENT','ЗАРАЗ'),15,mute,180,2)
            text(a+282,257,T('NEW INPUT','НОВА КНОПКА'),15,mute,190,2)
            chip(a,291,213,62,btn(old),card,white,22)
            text(a+248,309,'>',26,dim,32,2,1)
            chip(a+282,291,ww-282,62,U.listen and '...' or btn(cur.key),ink,base,21)
            if U.listen then
                text(a,392,T('PRESS A BUTTON    ','НАТИСНИ КНОПКУ    ')..math.ceil(U.listen)..T('s',' с'),21,gold,ww,2)
                note(a,453,T('Hold R1 with a button for a second layer. Press Esc or wait to cancel.','Затисни R1 для другої розкладки. Натисни Esc або зачекай для скасування.'),49,ww)
            else
                local msg=other and (T('Swap with ','Обмін із ')..other) or old==cur.key and T('Current binding','Поточна кнопка') or cur.key=='' and T('Remove this binding','Прибрати прив’язку') or T('Ready to confirm','Можна зберегти')
                text(a,393,msg,21,other and gold or mint,ww,2)
                note(a,453,p.device=='pad' and T('Choose from the list or start listening to record a button combination.','Вибери кнопку зі списку або почни запис комбінації.') or T('Press a key or choose from the list. Confirm to save.','Натисни клавішу або вибери зі списку. Підтвердь, щоб зберегти.'),49,ww)
            end
        elseif binds then
            local shown=cur.bind and U.posePanel(cur,right,105,rw,ink,box,stroke,grad)
            if not shown then scene(profile,right,105,rw,181);grad(right,213,rw,74,base,base,0,.78,1) end
            local yy=shown and 367 or 308
            text(a,yy,cur.bind and (U.device=='pad' and 'DUALSENSE' or T('KEYBOARD','КЛАВІАТУРА')) or T('PROFILE','ПРОФІЛЬ'),15,ink,ww,2)
            title(a,yy+29,U.fieldText(cur):upper(),29,white,ww)
            note(a,yy+78,U.note(cur),40,ww)
            box(a,533,ww,1,white,.15)
            local selected=U.device=='pad' and U.chord(cur.rawPad,true) or U.controlName(cur.rawKey)
            text(a,553,cur.bind and selected or U.valueText(cur),20,white,ww,2)
        elseif U.tab==3 then
            local q=U.settings
            text(a,126,T('HUD PREVIEW','ЗРАЗОК ІНТЕРФЕЙСУ'),16,ink,ww*.6,2)
            text(1172,126,q.scale..'%',16,mute,150,2,2)
            scene(modeIndex,right,165,rw,232)
            local z=q.scale/100;local fw=215*z
            local ax=q.position==2 and right+14 or q.position==3 and right+(rw-fw)/2 or 1182-fw
            local ay=q.position==4 and 384-100*z or 177
            U.scoreStrip(x+ax*sc,y+ay*sc,fw*sc/450,{modeIndex=modeIndex,mode=currentMode().name,score=820,combo=3,comboTime=4,title='Gainer',award=240,next='Superman',state='',active=false},true)
            text(a,419,U.fieldText(cur),22,white,ww,2)
            note(a,459,U.note(cur),49,ww)
        else
            text(a,132,T('SYSTEM','СИСТЕМА'),16,ink,ww,2)
            text(a,170,U.fieldText(cur),24,white,ww,2)
            title(a,222,U.valueText(cur),38,white,ww)
            note(a,299,cur.sys and T('Confirm to edit this shortcut. Keys reserved by tricks are hidden.','Підтвердь, щоб змінити клавішу. Клавіші трюків приховано.') or U.note(cur),48,ww)
            box(a,400,ww,1,white,.13)
            for i,pair in ipairs({{T('CONTROLLER','ҐЕЙМПАД'),not padEnabled and T('DISABLED','ВИМКНЕНО') or U.online and T('CONNECTED','ПІД’ЄДНАНО') or T('OFFLINE','НЕ ПІД’ЄДНАНО')},
                {T('MODIFIER','МОДИФІКАТОР'),(padModifier=='SHARE' and 'Create' or 'Touchpad')..(U.assist and ' / L1' or '')},
                {T('MENU','МЕНЮ'),systemMap['@MENU']}}) do
                text(a,380+i*50,pair[1],16,mute,219,2);text(1172,380+i*50,pair[2],17,i==1 and (U.online and mint or gold) or white,263,2,2)
            end
        end
    end
    local msg=U.lockWarn and T('Input capture incomplete. Check vise.log.','Не всі дії заблоковано. Перевір vise.log.') or U.confirmReset and T('Confirm again to reset this profile.','Підтвердь ще раз, щоб скинути профіль.') or (U.msgAge or 0)>0 and U.localMessage(menuMessage) or ''
    if msg~='' then text(30,609,msg,16,gold,1030,2) end
    if binds then text(1194,609,pos..'  /  '..#list,15,mute,105,1,2) end
    box(0,639,1224,61,dark)
    local function hint(a,width,k,s)
        local sz=math.min(width*.56,math.max(48,#k*8.2+22))
        chip(a,654,sz,31,k,card,white,15)
        text(a+sz+10,660,s,16,mute,width-sz-17,1)
    end
    if U.listen then hint(30,250,'Esc',T('Cancel','Скасувати'));text(321,660,T('Listening for DualSense input','Очікування кнопки DualSense'),17,gold,682,2)
    else
        hint(30,210,key('Up / Down','D-pad'),T('Select','Вибір'))
        hint(240,203,p and key('Left / Right','L2 / R2') or key('Tab','L1 / R1'),p and T('Page','Сторінка') or T('Tabs','Вкладки'))
        if home then hint(445,271,key('Space','Square'),T('Edit controls','Керування'))
        elseif p and p.device=='pad' then hint(445,271,key('Space','Square'),T('Listen','Записати'))
        elseif p then hint(445,271,T('Key','Кнопка'),T('Find input','Пошук'))
        elseif binds and cur.bind then hint(445,271,'Left / Right',T('Device','Пристрій'))
        elseif U.tab==4 then hint(445,271,key('PgUp / PgDn','L2 / R2'),T('Page','Сторінка'))
        else hint(445,271,'Left / Right',T('Adjust','Змінити')) end
        hint(716,267,key('Enter','Cross'),p and T('Confirm','Підтвердити') or home and T('Activate','Увімкнути') or (cur.sys or cur.bind) and T('Remap','Призначити') or T('Change','Змінити'))
        hint(992,192,key('Esc','Circle'),(p or U.confirmReset) and T('Cancel','Скасувати') or T('Close','Закрити'))
    end
end
local function drawHUD()
    local ui=vise.ui
    if not ui or not ui.available or not ui.available() or not ui.viewport_size then return end
    local vw,vh=ui.viewport_size()
    if not finite(vw) or not finite(vh) or vw<320 or vh<240 then return end
    -- Heartbeat is recorded even while RUNVI is disabled, but only after a valid callback.
    U.lastDraw=diag.tick;U.rendered=true
    if diag.active then diag.hudFrames=(diag.hudFrames or 0)+1 end
    if U.open then U.menuDraw(vw,vh)
    elseif hud.visible and not hud.ext then U.hudDraw(vw,vh,hud) end
end
local function monitorLanding(ped,dt)
    if not landingMonitor then landing=nil; return end
    local v=velocity(ped)
    if not v then landing=nil; return end
    if air(ped) then
        landing=landing or {peak=0,age=0}
        landing.age=landing.age+dt; landing.peak=math.max(landing.peak,-v.z)
    elseif landing then
        local l=landing; landing=nil
        local speed=horizontal(v)
        if l.age>=.15 and l.age<=8 and l.peak>=3 and l.peak<=8 and speed>=1 and speed<=7 then
            log(string.format('roll candidate (diagnostic only) fall=%.2f horizontal=%.2f air=%.2f',l.peak,speed,l.age))
        else log('landing rejected') end
    end
end
local loadedMode=nil
local function stamp(ped,cmd)
    cmd.ped=ped;cmd.model=fk.model(ped);cmd.preview=clipPreview;cmd.probe=physicsProbe
    return cmd
end
local function enqueue(ped,cmd,ttl)
    if not flow or pendingMode or cmd.mode~=modeIndex then return false end
    -- A rapid Flick repeat means one continuation. RoundAt may reserve
    -- two handsprings. Keep the next intentional distinct input.
    if action and action.flick and not action.preview and not action.probe then
        local count=0
        for _,item in ipairs(queue) do if item.id==cmd.id then count=count+1 end end
        local allowed=action.tr.round and cmd.id=='fk_flick' and 2 or 1
        if count>=allowed then
            diagEvent('LINK_REPEAT',action,cmd.id..' already buffered');return true
        end
        if cmd.tr and cmd.tr.kind=='fk' then
            local name=fk.dictName(ped,cmd.tr)
            if name and optional(vise.anim.has_dict_loaded,name)~=true then optional(vise.anim.request_dict,name) end
        end
    end
    if #queue>=QUEUE_LIMIT then feedback('QUEUE FULL');diagEvent('QUEUE_FULL',action,cmd.id);return false end
    local wait=ttl or QUEUE_TTL
    if action and action.fk then wait=math.max(wait,3.4) end
    for _,q in ipairs(queue) do wait=wait+(q.tr and q.tr.ms/1000+.35 or 1.4) end
    if not cmd.airOnly and (action or #queue>0 or fk.rollArm) then cmd.chained=true end
    stamp(ped,cmd);cmd.left=math.min(7,wait)
    queue[#queue+1]=cmd
    diagEvent('QUEUE',action,cmd.id..' ttl='..num(cmd.left,2)..' n='..#queue)
    feedback('NEXT: '..cmd.label)
    return true
end
local function enqueueExtras(ped,cmd)
    for _,extra in ipairs(cmd.extras or {}) do enqueue(ped,extra) end
    cmd.extras=nil
end
local function enqueueInputs(ped,cmd)
    enqueue(ped,cmd);enqueueExtras(ped,cmd)
end
local function dropControllerQueue()
    local keep={}
    for _,c in ipairs(queue) do
        if c.source and c.source:sub(1,3)=='DS:' then diagEvent('QUEUE_DROP',action,c.id..' controller offline')
        else keep[#keep+1]=c end
    end
    queue=keep
end
local function ageQueue(dt,ped)
    local nextQueue={}
    local model=fk.model(ped)
    for _,c in ipairs(queue) do
        c.left=c.left-dt
        if c.left>0 and c.mode==modeIndex and c.ped==ped and c.model==model and c.preview==clipPreview and c.probe==physicsProbe then nextQueue[#nextQueue+1]=c
        else diagEvent('QUEUE_DROP',action,c.id..' expired/context changed') end
    end
    queue=nextQueue
end
local function applyMode(target)
    fk.rollArm=nil;extDirty=true;U.rowCache=nil;U.awardAge=0;lastTrick=nil;comboTime=0;comboCount=0
    modeIndex=target;U.profile=target;clipPreview=false;physicsProbe=false;pendingMode=nil;arm=nil;r1Tap=nil;clearQueue();loadedMode=nil
    feedback(currentMode().name)
    log('mode '..currentMode().name)
    diagEvent('MODE',nil,currentMode().name)
end
local function dispatch(ped,cmd)
    if cmd.mode~=modeIndex then return false end
    diagEvent('DISPATCH',nil,cmd.id..' '..(cmd.source or '-'))
    if cmd.tr then
        if cmd.tr.kind=='fk' then
            -- Only an explicitly queued combination may cross a landing.
            -- A declined solo air request or a streaming delay must not
            -- produce a surprise new takeoff once on the ground.
            if cmd.airOnly and not air(ped) then
                diagEvent('AIR_INPUT_EXPIRED',nil,cmd.id);return false
            end
            if not cmd.chained and not clipPreview and air(ped) then cmd.airOnly=true end
            local d=fk.dictName(ped,cmd.tr)
            if d and optional(vise.anim.dict_exists,d)==true and optional(vise.anim.has_dict_loaded,d)~=true then
                optional(vise.anim.request_dict,d)
                feedback('ANIMATION LOADING - INPUT BUFFERED');diagEvent('LOAD_BUFFER',nil,cmd.id)
                return false,true
            end
        end
        landing=nil;local called,ok,retry=pcall(beginDirect,ped,cmd)
        if not called then if action then finish('isolated trick start error') end;diagEvent('ACTION_ERROR',nil,short(ok,72));feedback('TRICK START ERROR');return false end
        if not ok then diagEvent('REJECT',nil,cmd.id..' '..statusText) end
        return ok,retry
    end
    local key=cmd.key
    if key=='F9' then
        if not flow and not takeArm(ped) then feedback('ARM OR ENABLE DIRECT CONTROL');return false end
        if modeIndex==4 then feedback('WATERSPLASH UNDER REWORK');return false end
        local p,v=position(ped),velocity(ped)
        if not p or not v or air(ped) then return false,true end
        return fk.begin(ped,ground[1],p,v,cmd.source)
    elseif key=='F5' then scan(ped,'ledge')
    elseif key=='F10' then scan(ped,'vault')
    else return false end
    return action~=nil
end
local function drainQueue(ped)
    if action or (fk.post and fk.post.pending) or cooldown>0 then return end
    if pendingMode then applyMode(pendingMode);return end
    local c=queue[1]
    if not c or c.ped~=ped or c.mode~=modeIndex or c.model~=fk.model(ped) or c.preview~=clipPreview or c.probe~=physicsProbe then return end
    if c.retryAt and c.retryAt>diag.tick then return end
    if c.tr and c.tr.groundOnly and air(ped) then return end
    local accepted,retry=dispatch(ped,c)
    if accepted then table.remove(queue,1)
    elseif retry then c.retryAt=diag.tick+3;diagEvent('QUEUE_WAIT',nil,c.id)
    else table.remove(queue,1);diagEvent('QUEUE_DROP',nil,c.id..' rejected');feedback('NEXT TRICK REJECTED') end
end
local function tick(dt)
    pollExt(dt)
    local key,disconnected,cmd
    local wasOpen=U.open
    if wasOpen then
        key,disconnected,cmd=U.openInput()
        disconnected=padWasConnected and not U.pc()
        if disconnected then padWasConnected=false;H.triggerClear() end
    else key,disconnected,cmd=sampleInput(dt) end
    if cmd then diagEvent('INPUT',action,(cmd.source or '-')..' -> '..cmd.id) elseif key then diagEvent('KEY',action,key) end
    if key=='@MENU' then extActive=false;extPick=nil;extDirty=true;U.toggleMenu();key=nil;cmd=nil end
    local ownedMenu=wasOpen or U.open
    if wasOpen and U.open then U.nav(dt) end
    -- VISE Extensions may keep an edit session alive for 30 seconds.
    -- Only capture live UI frames, never that entire timeout.
    local gate=U.lock(dt,ownedMenu or menuHeartbeat)
    if ownedMenu or gate then cmd=nil;if key~='F6' and key~='NUMPAD0' then key=nil end end
    local edited=applyMenu()
    if edited and U.open then U.msgAge=2.6 end
    if U.modeRequest then
        local target=U.modeRequest;U.modeRequest=nil
        if action then pendingMode=target;clearQueue() else applyMode(target) end
    end
    if edited then extDirty=true end
    if extDirty and extRetry<=0 then extRetry=.5;publishExt() end
    if menuHeartbeat then menuHeartbeat=false;menuGrace=.18
    elseif finite(dt) and dt>0 then menuGrace=math.max(0,menuGrace-dt) end
    -- VISE extensions can retain their selection after the host has
    -- closed. Only live edit actions and the release guard own input.
    local menuOpen=edited or menuGrace>0 or U.open or ownedMenu or gate
    H.menuBlocked=menuOpen
    if menuOpen then H.stick=nil;H.stop('menu') end
    if menuOpen then if cmd then diagEvent('MENU_BLOCK',action,cmd.id) end;r1Tap=nil;clearQueue();cmd=nil;if key~='F6' and key~='NUMPAD0' and key~='F1' then key=nil end end
    if restoreRequested then
        restoreRequested=false;U.close();reset('restore all');diagEnd('restore');enabled=false;landingMonitor=false;return
    end
    if key=='F6' then
        H.stick=nil
        if U.open then U.close() end
        if extActive then extActive=false;extPick=nil;extDirty=true end
        reset('toggle');enabled=not enabled;if enabled then clipPreview=false;physicsProbe=false end;flow=true;landingMonitor=false;pedId=nil;loadedMode=nil
        if enabled then
            H.fault=false;fk.packStates={};fk.warmAge=0;fk.warmIndex=0;fk.probedLabels=0;diagStart()
            diagEvent('LAUNCH_MODE',nil,U.settings.directLaunch and 'direct primary' or 'native first')
            diagEvent('HAPTIC_CONFIG',nil,'native shake='..tostring(U.settings.rumble)..' strength='..U.settings.rumbleScale..'% adaptive torque=unverified')
            if not runtimeCheck() then enabled=false;diagEnd('incompatible SDK');log('SDK API check failed; update VISE');return end
            diagEvent('API_OK',nil,'required input/native/animation functions present')
        else diagEnd('toggle off') end
        feedback(enabled and ('ON - '..currentMode().name) or 'OFF');log('enabled='..tostring(enabled));return
    end
    if key=='F1' then cycleDiagnostics();extDirty=true;feedback('TELEMETRY '..diagMode);key=nil end
    if key=='@MODIFIER' then
        reset('modifier change')
        local _,msg=setModifier(padModifier=='TOUCHPAD' and 'SHARE' or 'TOUCHPAD')
        feedback(msg);log(msg);extDirty=true;return
    end
    if key=='NUMPAD2' then
        H.triggerClear();H.stop('controller toggle')
        if action and action.source and action.source:sub(1,3)=='DS:' then reset('controller mode change') end;dropControllerQueue();padEnabled=not padEnabled;padFault=false;padWasConnected=false;padConsumed={}
        feedback(padEnabled and 'CONTROLLER ON' or 'CONTROLLER OFF');log('controller='..tostring(padEnabled));return
    end
    if disconnected then
        H.stop('disconnect')
        if fk.rollArm and fk.rollArm.source and fk.rollArm.source:sub(1,3)=='DS:' then fk.rollArm=nil end
        dropControllerQueue()
        if action and action.source and action.source:sub(1,3)=='DS:' then reset('controller disconnected');return end
    end
    if key=='NUMPAD0' then H.stick=nil;if U.open then U.close() end;if extActive then extActive=false;extPick=nil;extDirty=true end;reset('manual cancel');return end
    if not enabled then
        if fk.post and finite(dt) and dt>0 and dt<.25 and vise.native.available() then
            local p=optional(vise.native.call,'PLAYER::PLAYER_PED_ID','->h')
            if p and exists(p) then fk.observeRelease(p,dt) end
        end
        return
    end
    if not finite(dt) or dt<=0 or dt>.25 then reset('invalid or delayed tick');return end
    cooldown=math.max(0,cooldown-dt)
    statusTime=math.max(0,statusTime-dt)
    atlasAge=atlasAge+dt;pcall(refreshFont)
    comboTime=math.max(0,comboTime-dt)
    if comboTime==0 then comboCount=0;lastTrick=nil end
    if arm then arm.left=arm.left-dt;if arm.left<=0 then arm=nil;log('arm expired') end end
    diagController()
    if not vise.native.available() then reset('native unavailable');pedId=nil;return end
    local ped=vise.native.call('PLAYER::PLAYER_PED_ID','->h')
    if not exists(ped) then reset('invalid character');pedId=nil;return end
    if pedId and pedId~=ped then reset('character changed');pedId=ped;fk.rigPed=nil;diag.bonePed=nil;return end
    pedId=ped
    local model=fk.model(ped)
    if fk.activeModel and fk.activeModel~=model then reset('character model changed');fk.activeModel=model;diag.bonePed=nil;fk.packStates={};return end
    fk.activeModel=model
    fk.observeRelease(ped,dt)
    diagHeartbeat(dt,ped)
    ageQueue(dt,ped)
    fk.impactTick(ped,dt)
    if fk.waterContact(ped) then fk.impact=nil;return end
    local owned=action and action.fk and (action.stage=='landing' or (action.stage=='air' and action.flightVerified) or action.stage=='native-takeoff' or action.stage=='lift-clearance' or action.stage=='impulse-check' or action.stage=='probe-flight' or (action.submitted and not action.stopped and ((action.clipAge or 0)<.15 or optional(vise.anim.is_playing,ped,action.dict,action.animName)==true)))
    if not safe(ped,action and action.kind=='climb-observation',true,owned) then pcall(diagUnsafe,ped);reset('unsafe character state');return end
    if vise.native.call('PED::IS_PED_IN_PARACHUTE_FREE_FALL','h->b',ped) then reset('parachute state');return end
    if vise.gameui and vise.gameui.mission_flag then
        local ok,mission=pcall(vise.gameui.mission_flag)
        if ok and mission==true then reset('mission active');return end
    end
    diagCause('ready')
    if not diag.packChecked then diag.packChecked=true;diagEvent('ZCD_PROFILE',nil,'model-scoped 78-track packs; no legacy animation') end
    if fk.captureState then fk.captureTick(ped,dt);return end
    if key=='F3' and not action then fk.captureStart(ped);return end
    fk.warm(ped,dt)
    if menuOpen then fk.rollArm=nil;fk.boardRun=nil
    else
        if cmd and cmd.rollInput then
            if action or air(ped) then fk.armRoll(ped,cmd.rollInput.source) end
            cmd.rollInput=nil
        end
        if cmd and cmd.id=='@roll' then fk.armRoll(ped,cmd.source);cmd=nil;key=nil end
        if action and action.tr and action.tr.intoRoll and action.flightVerified and not action.probe and not fk.rollArm and not action.autoRoll then
            local v=velocity(ped)
            if v and v.z<-1 then
                action.autoRoll=true;fk.armRoll(ped,action.source)
                if fk.rollArm then fk.rollArm.timed=false;fk.rollArm.parent=action end
            end
        end
        fk.springTick(ped,dt)
        fk.rollTrack(ped,dt)
    end
    if action then
        local captureOK=pcall(diagSample,action,ped,dt)
        if not captureOK then diagEvent('CAPTURE_FAILURE',action,'sample failed; gameplay unaffected');diagMode='EVENTS' end
    end
    if not menuOpen then suppressChord() end
    if loadedMode~=modeIndex then loadedMode=modeIndex end
    if key=='NUMPAD5' then
        local target=(pendingMode or modeIndex)%#modes+1
        if target==4 then target=5 end -- do not cycle into the disabled water mode
        if action then pendingMode=target;clearQueue();feedback('MODE AFTER CURRENT MOVE')
        else applyMode(target) end
        key=nil
    elseif key=='NUMPAD9' then
        if not action then flow=not flow;arm=nil;clearQueue();feedback(flow and 'DIRECT CONTROL ON' or 'MANUAL DIAGNOSTIC MODE') end
        key=nil
    elseif key=='NUMPAD4' then
        if not action and not (fk.post and fk.post.pending) and modeIndex~=4 then
            clipPreview=not clipPreview;physicsProbe=false;clearQueue();diagEvent('PREVIEW_MODE',nil,tostring(clipPreview))
            feedback(clipPreview and 'CLIP PREVIEW ON - STAND STILL' or currentMode().name..' GAMEPLAY ON')
        end
        key=nil
    elseif key=='NUMPAD6' then
        if not action and not (fk.post and fk.post.pending) and modeIndex~=4 then
            physicsProbe=not physicsProbe;clipPreview=false;clearQueue()
            feedback(physicsProbe and 'PHYSICS CONTROL - NO ANIMATION' or currentMode().name..' GAMEPLAY ON')
            diagEvent('PROBE_MODE',nil,tostring(physicsProbe))
        end
        key=nil
    elseif key=='F3' then
        diagEvent('MARK',action,'native ZCD test marker')
        key=nil
    elseif key=='NUMPAD7' then landingMonitor=not landingMonitor;landing=nil;key=nil end
    if action then
        local a=action
        if key=='F8' and not flow then finish('manual cancel');clearQueue();return end
        if flow and cmd and a.fk and not a.rig and cmd.tr and cmd.tr.kind=='fk' and air(ped) then
            finish('air trick handoff',false,true)
            local accepted,retry=dispatch(ped,cmd);if not accepted and retry then enqueue(ped,cmd) end;enqueueExtras(ped,cmd);return
        end
        if cmd then enqueueInputs(ped,cmd) end
        landing=nil;a.age=a.age+dt;a.frames=a.frames+1
        local limit=({['climb-observation']=3,ledge=1.2,vault=1.2,['fk-trick']=5.2,['landing-roll']=1.5})[a.kind] or .5
        if a.age>limit or a.frames>1200 then finish('timeout')
        elseif a.kind=='fk-trick' then
            local ok,err=pcall(fk.tick,a,dt)
            if not ok then diagEvent('ACTION_ERROR',a,short(err,72));finish('isolated trick error') end
        elseif a.kind=='landing-roll' then
            local ok,err=pcall(fk.rollTick,a,dt);if not ok then diagEvent('ROLL_ERROR',a,short(err,72));finish('roll isolated error') end
        elseif a.kind=='climb-observation' then
            if climbing(ped) then a.seen=true
            elseif a.seen then finish('native climb state ended',false,true);if flow then cooldown=0 end
            elseif a.age>.9 then finish('native climb not observed') end
        else scanTick(a,dt) end
        -- Buffered handoff: revalidate next action during this same script tick.
        -- A failed or cancelled move clears the queue inside finish; no stale replay.
        if not menuOpen and not action and not fk.rollArm then drainQueue(ped) end
        return
    end
    monitorLanding(ped,dt)
    if pendingMode then applyMode(pendingMode);return end
    if fk.rollArm and not action then if cmd then enqueueInputs(ped,cmd) end;return end
    if key=='F8' and not flow then
        if arm then arm=nil;log('disarmed')
        elseif cooldown<=0 then arm={ped=ped,left=5};log('armed for 5 seconds') end
    elseif key=='F2' then scan(ped,'ray')
    elseif cmd then
        if fk.post and fk.post.pending then enqueueInputs(ped,cmd)
        elseif #queue>0 then enqueueInputs(ped,cmd);drainQueue(ped)
        elseif flow and cmd.tr and cmd.tr.groundOnly and air(ped) then
            -- An explicit floor move during a moderate descent may wait for the
            -- game's grounded state. Never manufacture a landing or bypass ragdoll.
            local v=velocity(ped)
            if v and v.z<=0 and v.z>=-8 and horizontal(v)<=12 then
                enqueueInputs(ped,cmd);feedback('NEXT ON LANDING: '..cmd.label)
            else feedback('GROUND TRICK ONLY') end
        else
            local accepted,retry=dispatch(ped,cmd)
            if not accepted and retry and flow then enqueue(ped,cmd) end
            if flow then enqueueExtras(ped,cmd) end
        end
    elseif not menuOpen then drainQueue(ped) end
end
vise.on_tick(function(dt)
    diag.tick=diag.tick+1
    pcall(H.tick,dt)
    pcall(fk.captureDrain)
    local ok,err=pcall(tick,dt)
    if not ok then
        if U.open then U.close() end
        U.releaseAge=nil;U.locking=false
        enabled=false; padEnabled=false; padWasConnected=false; landingMonitor=false
        pcall(reset,'runtime error');diagEvent('RUNTIME_ERROR',nil,short(err,72));diagEnd('runtime error');log('disabled: '..tostring(err))
    elseif enabled and action and pedId==action.ped then
        local captureOK=pcall(diagSample,action,pedId,dt)
        if not captureOK then diagEvent('CAPTURE_FAILURE',action,'sample failed; gameplay unaffected');diagMode='EVENTS' end
    end
    if finite(dt) and dt>0 and dt<=.25 then U.awardAge=math.max(0,U.awardAge-dt) end
    local okUI,errUI=pcall(function()
        updateHUD()
        if finite(dt) and dt>0 and dt<=.25 then U.nativeTick(dt) end
    end)
    if U.drawError and not U.drawErrorLogged then U.drawErrorLogged=true;diagEvent('UI_DRAW_ERROR',nil,U.drawError);log('UI draw error: '..U.drawError) end
    if U.logoDrawn and not U.logoReported then U.logoReported=true;diagEvent('UI_LOGO_DRAW',nil,'image draw returned true');log('UI logo draw accepted') end
    if not okUI and not U.errorLogged then U.errorLogged=true;diagEvent('UI_ERROR',nil,short(errUI,72));log('UI error: '..short(errUI,72)) end
end)
-- SDK permits native cleanup on reload/removed, not shutdown. No global task clearing.
vise.on_unload(function(reason)
    if reason~='shutdown' then
        pcall(reset,'unload');U.nativeCancel()
        if U.logoKey and vise.gameui and vise.gameui.picture_release then pcall(vise.gameui.picture_release,U.logoKey) end
    end
    diagEnd(reason or 'unload')
end)
if vise.events and vise.events.on then
    vise.events.on('vise.mods.restore_all',function() restoreRequested=true end)
end
if vise.ui and vise.ui.on_hud then vise.ui.on_hud(function() local ok,err=pcall(drawHUD);if not ok then U.rendered=false;U.drawError=short(err,72) end end) end
if vise.ui and vise.ui.on_menu then vise.ui.on_menu(function() if extGeneration==0 and not U.open then drawBindingMenu() end end) end
if vise.menu and vise.menu.poll_cmd then
    local ok,raw=pcall(vise.menu.poll_cmd);if ok then extLastRaw=raw end
    publishExt()
end
log(VERSION..' loaded; '..systemMap.F6..' enable, '..systemMap.F3..' rig capture, '..systemMap.F1..' telemetry, '..systemMap.NUMPAD5..' mode, '..systemMap.NUMPAD0..' cancel; '..systemMap['@MODIFIER']..' modifier; '..systemMap.NUMPAD6..' physics control; '..systemMap['@MENU']..' RUNVI menu; L2/R2 extra bindings; finite native rumble; VISE Controls/Extensions fallback')
