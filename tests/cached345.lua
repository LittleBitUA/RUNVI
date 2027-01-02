-- Lua 5.4 regression harness: fake VISE, deterministic inputs, no game/engine.
local scriptPath=arg and arg[1] or 'scripts/runvi_30.luau'
local tests,passed=0,0
math.atan2=math.atan2 or math.atan
local rigFixture=dofile("tests/rig_fixture.lua")
local decoded=dofile("tests/decoded_actual_landmarks.lua")
local add=dofile("tests/additional_landmarks.lua");for m,r in pairs(add) do for k,v in pairs(r) do decoded[m][k]=v end end
local function eq(a,b,msg) assert(a==b,(msg or 'mismatch')..': '..tostring(a)..' ~= '..tostring(b)) end
local function test(name,fn)
    tests=tests+1
    local ok,err=pcall(fn)
    if ok then passed=passed+1; print('PASS '..name) else print('FAIL '..name..': '..tostring(err)) end
end
local function copy(t)
    if type(t)~="table" then return t end
    local out={} for k,v in pairs(t) do out[k]=copy(v) end return out
end
local cache345
local function mock(persisted,model,stance,classicKeys,directTests)
    local actualID=({'fbf1dae41545b75d','6b13b6b43f959856'})[model or 1]
    local m={ped='00000000000000000000000000000001',exists=true,native=true,x=0,y=0,z=0,fx=0,fy=1,fz=0,vx=0,vy=0,vz=0,
        onFoot=true,inAir=false,ragdoll=false,dead=false,vehicle=false,water=false,scene=false,climbing=false,
        keys={},pad={},padEdges={},connected=false,calls={},logs={},rays={},results={},nextId=0,dictionary=true,loaded=true,requested=true,
        animStatus='playing',playing=false,plays=0,stops=0,impulses=0,climbs=0,parachute=false,diving=false,waterHeight=nil,mission=false,hudTexts={},hudAvailable=true}
    m.persisted=copy(persisted);m.shakes={};m.shakeStops=0;m.shakeAttempts=0;m.padAxes={};m.events={};m.blocks={};m.ticks=0;m.menuSeq=0;m.phase=.5;m.phaseCalls=0;m.boneReads=0;m.hashes={};m.logoDraws=0;m.arcWrites=0;m.jumps=0;m.poseWrites=0;m.poseClears=0;m.poseRows=nil;m.boneByHash={};m.indexName={};m.poseAvailable=true
    m.rig=rigFixture.new(model or 1,stance or 1);m.poseWeight=0
    m.sim=false;m.autoClear=false;m.t=0;m.g=9.81;m.groundZ=-.9;m.nativeVz=3.6;m.naturalAt=.955
    function m:advance(dt)
        self.t=self.t+dt
        if self.pendingHeading then
            local r=self.pendingHeading;self.pendingHeading=nil
            self.heading=math.deg(r)%360;self.fx=-math.sin(r);self.fy=math.cos(r)
        end
        if not self.sim then return end
        if self.nextPos then self.x,self.y,self.z=table.unpack(self.nextPos);self.nextPos=nil end
        if self.climbFootGap then
            self.climbFootGap=self.climbFootGap-dt
            if self.climbFootGap<=0 then self.climbFootGap=nil;self.onFoot=true end
        end
        if self.nativeClimb then
            local c=self.nativeClimb;c.t=c.t+dt
            if c.t>=.045 then
                self.climbing=true;self.inAir=false;self.onFoot=false
                local t=math.min(1,(c.t-.045)/.57)
                self.y=c.y+(c.destY-c.y)*t
                self.z=c.z+(c.destZ-c.z)*t
                self.vx,self.vy,self.vz=0,0,0
                if t==1 then
                    self.climbing=false;self.onFoot=true;self.nativeClimb=nil
                    if self.climbTransitionGap then self.onFoot=false;self.climbFootGap=self.climbTransitionGap end
                    if self.badNativeLanding then self.y=c.y;self.z=0 end
                end
                return
            end
        end
        if self.jumpPending then
            self.jumpPending=self.jumpPending-dt
            if self.jumpPending<=0 then
                self.jumpPending=nil
                if not self.noNativeTakeoff then self.inAir=true;self.vz=self.nativeVz;self.onFoot=false end
            end
        end
        if self.wallBrakeIgnoredRun and self.impulses>0 and not self.playing then self.vy=2.0 end
        if self.wallHoldRun and self.held and self.held.W and not self.inAir
            and not (self.blocks and self.blocks[0xFDA83190]) then self.vy=self.wallHoldRun end
        if self.slideNativeCarryTicks and self.playing and self.clip=='slide' then
            self.slideNativeTicks=(self.slideNativeTicks or 0)+1
            if self.slideNativeTicks>self.slideNativeCarryTicks then self.slideNativeLock=true end
        end
        if self.playing and self.clip=='land_roll' then self.vx,self.vy=0,0 end
        if (self.lockPrimary or self.slideNativeLock) and self.playing and not self.playOptions.secondary and not (self.nativeWallRecoils and self.wallNativePush) then
            self.vx,self.vy,self.vz=0,0,0
        elseif self.inAir then
            if self.suppressSecondary and self.playing and self.playOptions.secondary
                and (not self.wallNativePush or self.wallSecondarySuppressed) then
                self.vx,self.vy=0,0;self.vz=self.vz*.1
            end
            self.x=self.x+self.vx*dt;self.y=self.y+self.vy*dt
            self.z=self.z+self.vz*dt-.5*self.g*dt*dt;self.vz=self.vz-self.g*dt
            local ground=(self.groundFn and self.groundFn(self.x,self.y,self.z+.35) or self.groundZ)+.9
            if self.pool and self.waterHeight and math.abs(self.y)>.32 and self.z<=self.waterHeight+.9 and self.vz<0 then
                if self.lagWaterRoot then
                    if not self.water then self.water=true;self.vz=0;self.inAir=false
                    elseif self.z<=self.waterHeight+.30 then self.inAir=false;self.swimming=true;self.vz=0 end
                else
                    self.water=true
                    if self.z<=self.waterHeight+.30 then self.inAir=false;self.swimming=true;self.vz=0 end
                end
            elseif self.z<=ground then self.impactSpeed=-self.vz;self.z=ground;self.vz=0;self.inAir=false;self.onFoot=true;self.lastLand=self.t end
        else
            self.x=self.x+self.vx*dt;self.y=self.y+self.vy*dt
            local friction=self.slidePhysics and .40 or 9
            self.vx=self.vx*math.max(0,1-friction*dt);self.vy=self.vy*math.max(0,1-friction*dt)
            if self.slideSlope then self.z=self.groundFn(self.x,self.y,self.z)+.9;self.vz=self.slideSlope*self.vy end
            if self.nativeLoadTerrain and not self.playing then
                local nx,ny,nz=table.unpack(self.groundNormal)
                self.z=self.groundFn(self.x,self.y,self.z)+.9
                self.vz=-(nx*self.vx+ny*self.vy)/nz
            end
        end
        if self.playing and not self.manualPhase then
            local fr=decoded[model or 1][self.clip]
            local src=self.clip=='land_roll' and 2.667 or (fr and (#fr-1)/60 or 1)
            local u=self.phase+self.playOptions.rate*dt/src
            self.phase=math.min(1,u)
            -- Engine-owned native-roll fixture: synthetic pose and root
            -- observation only; no actual game asset is being asserted here.
            if self.clip=='land_roll' and not self.nativeRollStall then
                self.y=self.y+dt*1.20
                self.vy=1.20;self.vx=0
            end
            if u>=self.naturalAt and not self.delayStop then self.playing=false end
        end
        if self.nativeLoadCase and self.playing and self.arcWrites==0 then self.nativeLoadCase(self,dt) end
    end
    function m:reportedAir()
        if self.wallAirLag and self.wallY and (not self.wallStopTick or self.ticks-self.wallStopTick<self.wallAirLag) then return false end
        return (self.inAir and not self.fakeAir) or (self.prepareAirFlag and self.playing and self.arcWrites==0) or (self.linkAirFlag and not self.playing and self.plays==1 and self.stops>0) or false
    end
    function m:simMode() self.sim=true;self.autoClear=true;self.useDecoded=true end
    function m:world()
      if self.cacheTick~=self.ticks or self.cacheRows~=self.poseRows or self.cacheWeight~=self.poseWeight then
        self.cacheP,self.cacheQ=rigFixture.eval(self.rig,self,self.ignorePose and nil or self.poseRows,self.ignorePose and 0 or self.poseWeight)
        self.cacheTick,self.cacheRows,self.cacheWeight=self.ticks,self.poseRows,self.poseWeight
      end
      return self.cacheP,self.cacheQ
    end
    buffer={
        create=function(size) m.bufferCreates=(m.bufferCreates or 0)+1;return {size=size} end,
        readi32=function(b,o) return b[o] or 0 end,
        readf32=function(b,o) return b[o] or 0 end,
        writef32=function(b,o,value) b[o]=value end,
        writestring=function(b,o,value) b[o]=value end,
        readstring=function(b,o,n) assert(n==16);return b[o] or string.rep('\0',16) end,
    }
    local function hash(str)
        local h=0;for i=1,#str do h=(h+str:lower():byte(i))&0xffffffff;h=(h+(h<<10))&0xffffffff;h=(h~(h>>6))&0xffffffff end
        h=(h+(h<<3))&0xffffffff;h=(h~(h>>11))&0xffffffff;h=(h+(h<<15))&0xffffffff
        m.hashes[str]=h;return h
    end
    for name in pairs(m.rig.by) do hash(name) end
    local boardID=string.rep('f',32)
    local carID=string.rep('V',16);local otherCarID=string.rep('W',16)
    m.carID=carID
    local function poolSlot()
        if not m.vaultPoolLimit then return true end
        m.vaultOutstanding=m.vaultOutstanding or {}
        local n=0;for _ in pairs(m.vaultOutstanding) do n=n+1 end
        if n>=m.vaultPoolLimit then
            m.vaultPoolDenied=(m.vaultPoolDenied or 0)+1;return false
        end
        m.vaultOutstanding[m.nextId+1]=true
        m.vaultPoolPeak=math.max(m.vaultPoolPeak or 0,n+1)
        return true
    end
    local names={
        ['STREAMING::HAS_ANIM_DICT_LOADED']={'u32->b',function(h)
            if not m.nativeRollAvailable then return nil end
            return m.nativeRollLoaded==true
        end},
        ['MISC::GET_FRAME_COUNT']={'->i32',function() return m.gameFrame or m.ticks end},
        ['MISC::GET_GAME_TIMER']={'->i32',function() return m.ticks*16 end},
        ['MISC::GET_FRAME_TIME']={'->f32',function() return .016 end},
        ['ENTITY::GET_ENTITY_ANIM_CURRENT_TIME']={'h,u32,u32->f32',function(p,d,c)
            eq(p,m.ped);eq(d,hash(m.playDict));eq(c,hash(m.clip));m.phaseCalls=m.phaseCalls+1
            if m.failPhase then error('phase read unavailable') end
            return m.phase
        end},
        ['ENTITY::GET_ENTITY_ROTATION']={'h,i32->v3',function(p,o)
            eq(o,2);if p==carID or p==otherCarID then return m.carPitch or 0,0,m.carYaw or 0 end
            eq(p,m.ped);return 0,0,math.atan(-m.fx,m.fy)
        end},
        ['ENTITY::GET_ENTITY_MODEL']={'h->u64',function(p)
            if p==carID or p==otherCarID then return m.carModel or '0xfedcba9876543210' end
            if p==boardID then return m.boardModel end;eq(p,m.ped);return m.modelHash or '0x'..actualID
        end},
        ['ENTITY::GET_ENTITY_BONE_INDEX_BY_NAME']={'h,u32->i32',function(p,h)
            eq(p,m.ped);if m.noBone then return -1 end
            if not m.boneByHash[h] then
                local id=#m.indexName+1;local name
                for k,v in pairs(m.hashes) do if v==h then name=k;break end end
                m.boneByHash[h]=id;m.indexName[id]=name or '?'
            end
            return m.boneByHash[h]
        end},
        ['ENTITY::_GET_WORLD_ROTATION_OF_ENTITY_BONE']={'h,i32,b,i32->v3',function(p,i,b,o)
            eq(p,m.ped);eq(b,false);eq(o,2);if m.badAxis then return 90,0,0 end
            local _,q=m:world();local idx=m.rig.by[m.indexName[i]];if not idx then return 0,0,0 end;return rigFixture.euler(q[idx])
        end},
        ['ENTITY::GET_WORLD_POSITION_OF_ENTITY_BONE']={'h,i32->v3',function(p,i)
            if m.noLoadingFeet then
                local a=m.state and m.state()
                if a and a.rig and (i==a.rig.id[11] or i==a.rig.id[14]) then return nil end
            end
            eq(p,m.ped);m.boneReads=m.boneReads+1
            if m.useDecoded and m.clip and m.playing then
                local frames=decoded[model or 1][m.clip=='land_roll' and 'roll' or m.clip]
                local point=frames and frames[math.min(#frames,math.floor(m.phase*(#frames-1)+.5)+1)][m.indexName[i]]
                if point and m.noFoot and (m.indexName[i]=='skel_l_foot' or m.indexName[i]=='skel_r_foot') then point={point[1],-1,point[3]} end
                if point and m.wallBodyIntrusion and m.clip=='wallflash' and m.phase>.08 and m.phase<.20 and m.indexName[i]=='skel_head' then point={point[1],point[2]+.75,point[3]} end
                if point and m.noLipHand and m.clip=='palmdrop' and m.indexName[i]=='skel_l_hand' then point={point[1],point[2]+.8,point[3]+.45} end
                if point and m.removeTwist and (m.indexName[i]=='skel_l_upperarm' or m.indexName[i]=='skel_r_upperarm') then
                    local s=m.indexName[i]=='skel_r_upperarm' and .19 or -.19
                    local q=frames[math.min(#frames,math.floor(m.phase*(#frames-1)+.5)+1)].skel_head
                    point={s,q[2]*.65,q[3]*.65}
                end
                if point and m.badFlickPalm and m.clip=='flick'
                    and m.phase>.35 and m.phase<.60 then point={point[1],point[2],point[3]+.32} end
                if point and m.clip=='handstand' then
                    local weight=math.min(1,math.max(0,(m.phase-.18)/.06),math.max(0,(.81-m.phase)/.065))
                    local sink=(m.handSink or 0)*weight
                    if m.badPalm and m.indexName[i]=='skel_l_hand' then sink=sink+.20*weight end
                    if sink~=0 then point={point[1],point[2],point[3]-sink} end
                end
                if point then return point[1]*m.fy+point[2]*m.fx+m.x,-point[1]*m.fx+point[2]*m.fy+m.y,point[3]+m.z end
            end
            local p=m:world();local idx=m.rig.by[m.indexName[i]]
            if not idx then return 0,0,0 end
            if m.badPerchFoot and m.perchSpec and m.z>m.perchSpec.top+.70 and not m.playing and m.indexName[i]=='skel_l_foot' then
                local q=p[idx];return q[1],q[2],q[3]+.40
            end
            return table.unpack(p[idx])
        end},
        ['VISE::_PED_BONE_OVERRIDE_COUNT']={'h->i32',function(p) return m.failCount and 0 or (m.poseRows and #m.poseRows or 0) end},
        ['TASK::TASK_JUMP']={'h,b->',function(p,b) eq(p,m.ped);eq(b,false);m.jumps=m.jumps+1; m.events[#m.events+1]={kind='jump',tick=m.ticks};if m.sim then m.jumpPending=.035 end end},
        ['PAD::SET_CONTROL_SHAKE']={'i32,i32,i32->',function(i,ms,freq)
            eq(i,0);assert(ms>=25 and ms<=160 and freq>=1 and freq<=180)
            m.shakes[#m.shakes+1]={ms=ms,freq=freq,tick=m.ticks};m.events[#m.events+1]={kind='shake',tick=m.ticks}
        end},
        ['PAD::STOP_CONTROL_SHAKE']={'i32->',function(i) eq(i,0);m.shakeStops=m.shakeStops+1 end},
        ['PAD::DISABLE_CONTROL_ACTION']={'i32,u32,b->',function(group,hash,b) assert(group==0 or group==2);eq(b,true);m.blocks[hash]=true
            m.groups[group][hash]=true end},
        ['PLAYER::PLAYER_PED_ID']={'->h',function() return m.ped end},
        ['ENTITY::DOES_ENTITY_EXIST']={'h->b',function(p)
            if p==carID or p==otherCarID then return m.roofSpec and not m.roofGone end;return m.exists
        end},
        ['ENTITY::IS_ENTITY_A_VEHICLE']={'h->b',function(p)
            return (p==carID or p==otherCarID) and not m.roofIsObject
        end},
        ['MISC::GET_GROUND_Z_AND_NORMAL_FOR_3D_COORD']={'v3,buf,buf->b',function(x,y,z,g,n)
            eq(g.size,4);eq(n.size,16)
            if m.groundUnavailable then return false end
            local z0=m.groundFn and m.groundFn(x,y,z) or m.groundZ;if z0==nil then return false end
            if m.groundPartial~='height' then g[0]=z0 end
            local normal=m.groundNormal or {0,0,1}
            if m.groundPartial~='normal' then n[0]=normal[1];n[4]=normal[2];n[8]=normal[3] end
            return true
        end},
        ['ENTITY::GET_ENTITY_COORDS']={'h,b->v3',function(p)
            if p==carID or p==otherCarID then return m.carX or 0,m.carY or 0,-.20 end
            return m.x,m.y,m.z
        end},
        ['ENTITY::GET_ENTITY_HEALTH']={'h->i32',function() return m.mockHp or 100 end},
        -- The actual Tequila native reports rotation/heading radians.
        -- Keep the test's m.heading in degrees for existing final-angle assertions.
        ['ENTITY::GET_ENTITY_HEADING']={'h->f32',function()
            if m.getHeadingMissing then return nil end
            local a=math.atan2(-m.fx,m.fy)
            if m.headingLegacyDegrees then a=math.deg(a)%360 end
            return a+(m.headingBias or 0)
        end},
        ['ENTITY::SET_ENTITY_HEADING']={'h,f32->',function(_,a)
            m.headingWrites=m.headingWrites or {}
            m.headingWrites[#m.headingWrites+1]={phase=m.phase,value=a}
            if m.rejectHeading then return end
            local r=m.headingLegacyDegrees and math.rad(a) or a
            if not m.headingLegacyDegrees then assert(a>=0 and a<=2*math.pi+.0001,'radian heading outside native range') end
            if m.headingDelay then m.pendingHeading=r
            else m.heading=math.deg(r)%360;m.fx=-math.sin(r);m.fy=math.cos(r) end
        end},
        ['ENTITY::GET_ENTITY_FORWARD_VECTOR']={'h->v3',function() return m.fx,m.fy,m.fz end},
        ['ENTITY::GET_ENTITY_VELOCITY']={'h,i32->v3',function(p,index)
            eq(index,-1);if p==carID or p==otherCarID then return m.carSpeed or 0,0,0 end
            return m.vx,m.vy,m.vz
        end},
        ['ENTITY::IS_ENTITY_IN_AIR']={'h->b',function() return m:reportedAir() end},
        ['PED::IS_PED_CLIMBING']={'h->b',function() return m.climbing end},
        ['PED::IS_PED_ON_FOOT']={'h->b',function()
            if m.wallReportFoot and m.wallAirLag and m.wallY and m.wallStopTick and not m:reportedAir() then return true end
            return m.onFoot
        end},
        ['PED::IS_PED_SWIMMING']={'h->b',function() return m.swimming or false end},
        ['PED::IS_PED_RAGDOLL']={'h->b',function() return m.ragdoll end},
        ['PED::IS_PED_DEAD_OR_DYING']={'h,b->b',function() return m.dead end},
        ['PED::IS_PED_IN_ANY_VEHICLE']={'h,b,b,b->b',function() return m.vehicle end},
        ['ENTITY::IS_ENTITY_IN_WATER']={'h->b',function() return m.water end},
        ['PED::IS_PED_IN_PARACHUTE_FREE_FALL']={'h->b',function() return m.parachute end},
        ['PED::IS_PED_DIVING']={'h->b',function() return m.diving end},
        ['WATER::GET_WATER_HEIGHT_NO_WAVES']={'v3,buf->b',function(x,y,z,b)
            eq(b.size,4); if m.waterHeight==nil then return false end
            if not m.badWaterOut then b[0]=m.waterHeight end
            return true
        end},
        ['ENTITY::_ENTITY_IS_IN_ANY_SCRIPTED_SCENE']={'h->b',function() return m.scene end},
        ['ENTITY::SET_ENTITY_VELOCITY']={'h,v3->',function(p,x,y,z)
            eq(p,m.ped); assert(x==x and y==y and z==z and x*x+y*y<=81.001 and (math.abs(z)<=6.2 or (directTests and not m.playing and z>=-13.2 and z<0)))
            if m.clip=='slide' and m.playing then
                assert(x*x+y*y<=m.vx*m.vx+m.vy*m.vy+.001,'slide accelerated')
                assert(math.abs(z-m.vz)<1e-8,'slide changed vertical velocity')
                m.slideWrites=(m.slideWrites or 0)+1
            end
            if m.wallY and m.wallStopSeen and z>.9 and x*x+y*y>1 then
                m.wallNativePush=true;m.wallPushWrites=(m.wallPushWrites or 0)+1
                m.wallPushPlaying=m.playing
                m.wallPushAir=m:reportedAir()
                if m.wallAirLag and not m.wallPushAir then m.wallLagConsumed=true end
            elseif m.nativeWallRecoils and m.wallY and z>.9 and x*x+y*y>1 then m.wallNativePush=true end
            if m.wallNativePush and z==0 and x==0 and y==0 then m.wallPostZero=(m.wallPostZero or 0)+1 end
            m.impulses=m.impulses+1;if z<-.5 then m.downWrites=(m.downWrites or 0)+1 end; m.lastImpulse={x,y,z};m.impulseOrigin={m.x,m.y,m.z};m.events[#m.events+1]={kind='impulse',tick=m.ticks};if m.sim and not m.suppressImpulse and not m.wallLagConsumed then m.vx,m.vy,m.vz=x,y,z;if m.lagWaterRoot and m.water and z<0 then m.inAir=true end end
        end},
        ['ENTITY::_SET_ENTITY_COORDS_NO_OFFSET_DEFERRED']={'h,v3,b,b,b,f32->',function(p,x,y,z,keep,clear,warp,zero)
            eq(p,m.ped);eq(keep,true);eq(clear,false);eq(warp,false);eq(zero,0)
            assert((x-m.x)^2+(y-m.y)^2+(z-m.z)^2<=.25001)
            if m.clip=='slide' and m.playing then
                assert(math.abs(z-m.z)<1e-8,'slide coordinate fallback forced height')
                local d=math.sqrt((x-m.x)^2+(y-m.y)^2)
                assert(d<=.3001);m.slideXYMax=math.max(m.slideXYMax or 0,d)
                m.slideXYN=(m.slideXYN or 0)+1
            end
            if m.clip=='roll' and m.playing then
                m.rollArcWrites=(m.rollArcWrites or 0)+1
                assert(math.abs(z-m.z)<1e-8,'forward roll wrote vertical entity movement')
                m.rollMaxStep=math.max(m.rollMaxStep or 0, math.sqrt((x-m.x)^2+(y-m.y)^2))
            end
            if m.clip and m.clip:find('wallrun_',1,true) and m.playing then
                m.wallRunWrites=(m.wallRunWrites or 0)+1
                assert(math.abs(z-m.z)<1e-8,'wallrun wrote vertical entity movement')
                m.wallRunMaxStep=math.max(m.wallRunMaxStep or 0,math.sqrt((x-m.x)^2+(y-m.y)^2))
            end
            if m.wallNativePush then m.wallPostCoords=(m.wallPostCoords or 0)+1 end
            m.arcWrites=m.arcWrites+1;m.highest=math.max(m.highest or m.z,z)
            if not m.ignoreArc then
                if m.delayedArc then m.nextPos={x,y,z} else m.x,m.y,m.z=x,y,z end
                if m.clip=='handstand' and m.handSink then
                    assert(math.abs(x-m.x)<.00001 and math.abs(y-m.y)<.00001,'handstand shifted horizontally')
                    assert(math.abs(z-m.z)<=.036,'handstand wrote a large position step')
                    m.inAir=z>m.groundZ+.91;m.onFoot=not m.inAir
                elseif m.sim and m.flickSlopeFixture and (m.clip=='flick' or m.clip=='roundat') then
                    -- Local floor clearance, not the mock's global flat level.
                    local localFloor=m.groundFn(x,y,z+.35)
                    m.inAir=localFloor==nil or z>localFloor+.91;m.onFoot=not m.inAir
                elseif m.sim and z>m.groundZ+.91 then m.inAir=true;m.onFoot=false end
            end
        end},
        ['TASK::TASK_CLIMB']={'h,b->',function(p,b) eq(p,m.ped);eq(b,false);m.climbs=m.climbs+1
            if m.contextSpec and not m.noNativeClimb then
                local c=m.contextSpec;local destY=c.face+(c.depth<.7 and 1.0 or .55)
                m.nativeClimb={t=0,y=m.y,z=m.z,destY=destY,destZ=(c.depth<.7 and -.9 or c.top)+.9}
            end
        end},
        ['SHAPETEST::START_SHAPE_TEST_LOS_PROBE']={'v3,v3,i32,h,i32->i32',function(x,y,z,xx,yy,zz,mask,p,flags)
            eq(p,m.ped); eq(mask,-1); eq(flags,4)
            if not poolSlot() then return 0 end
            m.nextId=m.nextId+1; m.rays[m.nextId]={x,y,z,xx,yy,zz}
            return m.badRayId or m.nextId
        end},
        ['SHAPETEST::START_SHAPE_TEST_CAPSULE']={'v3,v3,f32,i32,h,i32->i32',function(x,y,z,xx,yy,zz,radius,mask,p,flags)
            eq(p,m.ped); eq(mask,-1); eq(flags,4); assert(radius==.30 or radius==.36 or radius==.38 or radius==.075)
            if not poolSlot() then return 0 end
            m.nextId=m.nextId+1; m.rays[m.nextId]={x,y,z,xx,yy,zz,radius};m.capsules=(m.capsules or 0)+1
            return m.badRayId or m.nextId
        end},
        ['SHAPETEST::GET_SHAPE_TEST_RESULT']={'i32,buf,buf,buf,buf,b->u32',function(id,hit,pos,n,entity,b)
            assert(m.rays[id]); eq(hit.size,4); eq(pos.size,16); eq(n.size,16); eq(entity.size,16); eq(b,false)
            if m.shapeDelay then m.rayPolls=m.rayPolls or {};m.rayPolls[id]=(m.rayPolls[id] or 0)+1;if m.rayPolls[id]<=m.shapeDelay then return 1 end end
            local a=m.rays[id]
            if m.vaultRayFail and m.vaultRayFail(id,a) then
                if m.vaultOutstanding then m.vaultOutstanding[id]=nil end
                return 0
            end
            if m.wallPlantDelay and m.playing and not a[7] and math.abs(math.abs(a[5]-a[2])-.64)<.015 then
                m.localRayPolls=m.localRayPolls or {};m.localRayPolls[id]=(m.localRayPolls[id] or 0)+1
                if m.localRayPolls[id]<=m.wallPlantDelay then return 1 end
            end
            local r=table.remove(m.results,1)
            if m.vaultOutstanding then m.vaultOutstanding[id]=nil end
            if not r and m.slideObstacle and a[7] and a[5]>a[2]+.13 then
                r={hit=true,p={(a[1]+a[4])*.5,(a[2]+a[5])*.5,(a[3]+a[6])*.5},n={0,-1,0}}
            end
            if m.contextOptionalBad and a[7]==.075 then return 3 end
            if not r and m.loadingCeiling and a[7] and a[7]>=.29 then
                local ceiling=m.loadingCeiling
                local dz=a[6]-a[3]
                if math.abs(dz)>.001 then
                    local f=math.max(0,math.min(1,(ceiling-a[3])/dz))
                    local z=a[3]+f*dz
                    if math.abs(ceiling-z)<=a[7] then
                        r={hit=true,p={a[1]+f*(a[4]-a[1]),a[2]+f*(a[5]-a[2]),ceiling},n={0,0,-1}}
                        m.loadingCeilingHits=(m.loadingCeilingHits or 0)+1
                    end
                end
            end
            if not r and m.roofSpec then
                local c=m.roofSpec
                local vertical=not a[7] and a[6]<a[3] and math.abs(a[1]-a[4])<.0001 and math.abs(a[2]-a[5])<.0001
                if vertical then
                    local inside=math.abs(a[1]-(m.carX or 0))<=c.width and a[2]>=(c.back or -0.70)+(m.carY or 0)
                        and a[2]<=(c.front or .70)+(m.carY or 0) and not m.roofGone
                    local footRay=(a[3]-a[6])<.65
                    if m.roofMissingFoot and footRay and a[1]>.08 then inside=false end
                    if inside and a[3]>=c.top and a[6]<=c.top then
                        r={hit=true,p={a[1]+(m.roofOffRay and .08 or 0),a[2],c.top},n=m.roofSteep and {0,.8,.6} or {0,0,1},
                            entity=m.roofNoHandle and nil or (m.roofMixed and footRay and a[1]>.08 and otherCarID or carID)}
                        if m.roofNoHandle then r.entity=nil end
                    elseif m.roofLandingBlocked and a[3]-a[6]>1.6 and a[2]<-.9 then
                        r={hit=true,p={a[1],a[2],-.30},n={0,0,1},entity=otherCarID}
                    elseif a[3]>=m.groundZ and a[6]<=m.groundZ then
                        r={hit=true,p={a[1],a[2],m.groundZ},n={0,0,1}}
                    end
                elseif a[7] and m.roofPathBlocked then
                    r={hit=true,p={(a[1]+a[4])*.5,(a[2]+a[5])*.5,(a[3]+a[6])*.5},n={0,-1,0}}
                end
            end
            if not r and m.contextSpec then
                local c=m.contextSpec
                local across=math.abs(a[1])<=c.width and not (m.contextMissingSide and a[1]>.10)
                local exists=not m.contextGone
                if not a[7] and a[6]<a[3] and math.abs(a[2]-a[5])<.001 and math.abs(a[1]-a[4])<.001 then
                    local top=exists and across and a[2]>=c.face and a[2]<=c.face+c.depth and c.top or -.9
                    if a[3]>=top and a[6]<=top then
                        r={hit=true,p={a[1]+(m.contextOffRay and .08 or 0),a[2],top},n=(top~=-.9 and m.contextBadNormal) and {0,1,0} or {0,0,1}}
                    end
                elseif not a[7] and exists and not m.contextFaceGone and across and a[2]<c.face and a[5]>=c.face and a[3]<=c.top and a[3]>=-.9 then
                    r={hit=true,p={a[1],c.face,a[3]},n={0,-1,0}}
                elseif a[7] and m.contextBlocked and a[7]>.1 then
                    r={hit=true,p={(a[1]+a[4])*.5,(a[2]+a[5])*.5,(a[3]+a[6])*.5},n={0,-1,0}}
                end
            end
            if not r and m.perchSpec then
                local ps=m.perchSpec
                if not a[7] and math.abs(a[1]-a[4])<.001 and math.abs(a[2]-a[5])<.001 and a[6]<a[3] then
                    local top=m.groundFn(a[1],a[2],a[3])
                    if top>-.65 and a[3]>=top and a[6]<=top and not m.noPerchRay then
                        r={hit=true,p={a[1],a[2],top},n=m.slantedPerchRay and {0,1,0} or {0,0,1}}
                    end
                elseif a[7] and m.perchBlocked then
                    r={hit=true,p={(a[1]+a[4])*.5,(a[2]+a[5])*.5,(a[3]+a[6])*.5},n={0,-1,0}}
                end
            end
            if not r and m.railY and m.taperBarrier then
                local y=m.railY;local x=a[1];local d=a[2]-y-(m.capSkew or 0)*x
                local width=m.capWidth or .19;local top=m.capTop or .03
                local across=math.abs(x)<.65 and not (m.capMissingSide and x>.10)
                if not a[7] and a[6]<a[3] and math.abs(a[2]-a[5])<.001 then
                    local z,n=-.9,{0,0,1}
                    if across and d>=-.000001 and d<=width and not (m.capNoHand and m.plays>0 and x>.10 and a[3]<.50) then z=top
                    elseif across and d>=-.17 and d<0 then z,n=-.68,{0,-.80,.60}
                    elseif across and d>width and d<=width+.17 then z,n=-.68,{0,.80,.60} end
                    if m.taperWrongNormal and n[3]<.77 then n[2]=-n[2] end
                    if m.taperRunoutBad and d>.65 and x>.10 then z=-.46 end
                    if a[3]>=z and a[6]<=z then r={hit=true,p={x,a[2],z},n=n} end
                elseif across and (not a[7] or a[7]==.075) and a[2]<y-.09 and a[5]>=y-.09 and math.abs(a[3]+.29)<.015 then
                    r={hit=true,p={x,y-.09,a[3]},n={0,-1,0}}
                elseif a[7]==.075 and across and a[2]<y and a[5]>=y and math.abs(a[3]-top)<.075 then
                    r={hit=true,p={x,y+(m.taperAnchorInset or 0),top},n={0,-1,0}}
                elseif a[7] and a[7]>.1 and m.capCeiling then
                    r={hit=true,p={x,a[2],a[3]},n={0,0,-1}}
                end
            elseif not r and m.railY and m.railCap then
                -- Independent synthetic geometry: a thin disconnected-at-.61
                -- upper crossbar, not the legacy broad rail fixture.
                local y=m.railY;local w=m.capWidth or .09;local top=m.capTop or .05
                if m.capSkew then y=y+a[1]*m.capSkew end
                local half=m.capPost and .08 or .60
                local across=math.abs(a[1])<=half and (not m.capMissingSide or a[1]<.10)
                local capAlive=not (m.capRemoved and m.plays>0)
                if a[6]<a[3] and math.abs(a[2]-a[5])<.001 and not a[7] then
                    if capAlive and across and a[2]>=y-.00001 and a[2]<=y+w+.00001 and a[3]>=top and a[6]<=top
                        and not (m.capNoHand and m.plays>0 and a[1]>.10 and a[3]<.50) then
                        r={hit=true,p={a[1]+(m.capOffRay and .08 or (m.capOffLive and m.plays>0 and .08 or 0)),a[2],top},n=m.capVerticalOnly and {0,-1,0} or {0,0,1}}
                    elseif a[3]>=-.9 and a[6]<=-.9 then
                        local floor=(m.capRunoutBad and a[2]>y+.75 and a[1]>.1) and -.45 or -.9
                        if m.capOffset and a[2]>=y-m.capOffset and a[2]<y then floor=-.77 end
                        if m.capBase and a[2]>=y-.20 and a[2]<=y+(m.capBaseWide and 1.02 or .36) then floor=-.90+m.capBase end
                        r={hit=true,p={a[1],a[2],floor},n={0,0,1}}
                    end
                elseif m.capOffset and not a[7] and capAlive and across and math.abs(a[3]+.29)<.015
                    and a[2]<y-m.capOffset and a[5]>=y-m.capOffset then
                    -- Lower open mesh/front plane, with a curb underneath;
                    -- the real higher narrow handrail is inset behind it.
                    r={hit=true,p={a[1],y-m.capOffset,a[3]},n={0,-1,0}}
                elseif capAlive and across and a[2]<y and a[5]>=y and (not a[7] or a[7]==.075) then
                    local z=math.max(m.capSolid and -.9 or top-.055,math.min(a[3],top))
                    if math.abs(a[3]-z)<=(a[7] or .001) then r={hit=true,p={a[1],y,z},n={0,-1,0}} end
                elseif a[7] and a[7]>.1 and m.capCeiling and math.abs(a[3]-.78)<.05 then
                    r={hit=true,p={a[1],a[2],a[3]},n={0,0,-1}}
                end
            elseif not r and m.railY then
                if not a[7] and a[2]<m.railY and a[5]>=m.railY and not (m.railTest=='narrow' and a[1]>.1) then
                    r={hit=true,p={a[1],m.railY,a[3]},n={0,-1,0}}
                elseif not a[7] and a[6]<a[3] then
                    local top=(m.railTest=='wide' or a[2]-m.railY<.5) and (m.railTest=='tall' and .53 or .05) or -.9
                    r={hit=true,p={a[1],a[2],top},n={0,0,1}}
                elseif a[7] and m.railTest=='ceiling' then r={hit=true,p={a[1],a[2],a[3]},n={0,0,-1}} end
            end
            if not r and m.sideWallX then
                local wall=m.sideWallX
                local lo,hi=math.min(a[1],a[4]),math.max(a[1],a[4])
                if not a[7] and lo<wall and hi>=wall and math.abs(a[4]-a[1])>.04 then
                    local t=(wall-a[1])/(a[4]-a[1]);local y=a[2]+t*(a[5]-a[2]);local z=a[3]+t*(a[6]-a[3])
                    local localPlant=math.abs(a[4]-a[1])<.52
                    if (not m.sideWallMaxY or y<=m.sideWallMaxY) and (not m.sideWallMinY or y>=m.sideWallMinY)
                        and not (m.noSidePlant and localPlant) then
                        r={hit=true,p={wall,y,z},n={wall>0 and -1 or 1,0,0}}
                    end
                elseif a[7] and m.sideWallBlocked and math.abs(a[5]-a[2])>.1 then
                    r={hit=true,p={a[1],a[2]+.08,a[3]},n={0,-1,0}}
                end
            end
            if not r and m.wallY and m.wallContextTilt then
                local b=math.rad(m.wallContextTilt);local nx,ny=math.sin(b),-math.cos(b)
                local d0=a[1]*nx+a[2]*ny+m.wallY
                local d1=a[4]*nx+a[5]*ny+m.wallY
                if not a[7] and d0>0 and d1<=0 then
                    local t=d0/(d0-d1);r={hit=true,p={a[1]+(a[4]-a[1])*t,a[2]+(a[5]-a[2])*t,a[3]+(a[6]-a[3])*t},n={nx,ny,0}}
                end
            elseif not r and m.wallY then
                if m.entryPipe and a[7]==.30 and a[5]>a[2]+.02 and a[6]>a[3]+.08 then
                    r={hit=true,p={(a[1]+a[4])*.5,(a[2]+a[5])*.5,(a[3]+a[6])*.5},n={0,-1,0}}
                elseif not a[7] and a[2]<m.wallY and a[5]>=m.wallY and not (m.wallTest=='low' and a[3]>1) and not (m.wallTest=='trunk' and math.abs(a[1])>.22) and not (m.wallTest=='window' and math.abs(a[1])<.10 and a[3]>.35 and a[3]<.78) and not (m.noLocalPlant and math.abs(a[5]-a[2])<.66) then
                    local y=m.wallY+(m.wallTest=='corner' and a[1]>.1 and .24 or 0)
                    local frac=m.wallContextExact and (y-a[2])/(a[5]-a[2]) or 0
                    local x=a[1]+(a[4]-a[1])*frac
                    local iz=a[3]+(a[6]-a[3])*frac
                    -- Exact openings only remove measured anchors, not an
                    -- arbitrary unconditional mock hit. Lateral contact remains.
                    local empty=m.wallOffsetOpening and math.abs(x)<.14 and
                        (math.abs(iz+.22)<.04 or math.abs(iz-1.47)<.04)
                    if not empty then
                        r={hit=true,p={x,y+(m.wallBrokenVertical and iz>1.20 and .26 or 0),iz},
                            n=m.wallTest=='oblique' and {.75,-.66,0} or {0,-1,0}}
                    end
                elseif a[7] and ((m.wallTest=='ceiling' and a[5]==a[2]) or (m.wallTest=='blocked' and a[5]<a[2])) then
                    r={hit=true,p={a[1],a[2],a[3]},n={0,0,-1}}
                end
            end
            if m.rayUnwritten=='hit' then return 2 end
            if not r then if m.autoClear then hit[0]=0;return 2 end;return 1 end
            if r.status then return r.status end
            hit[0]=r.hit and (r.flag or 1) or 0
            if r.hit then
                if m.rayUnwritten~='position' then pos[0],pos[4],pos[8]=table.unpack(r.p) end
                if m.rayUnwritten~='normal' then n[0],n[4],n[8]=table.unpack(r.n) end
                if r.entity then entity[0]=r.entity end
            end
            return 2
        end},
    }
    names['OBJECT::GET_CLOSEST_OBJECT_OF_TYPE']={'v3,f32,u64,b,b->h',function(x,y,z,r,id,a,b)
        eq(id,'0x1234567812345678');eq(a,false);eq(b,false);return m.boardModel and boardID or nil
    end}
    vise={
        mm3_64=function(name) eq(name,'prop_am_pool_divingboard_01a');return '0x1234567812345678' end,
        log=function(s) m.logs[#m.logs+1]=s end,
        time={now=function() return 1234567 end,clock=function() return 1.23+m.ticks*.016 end},
        time={now=function() return m.wallTime or 1800000000 end},joaat=hash,version=function() return {version='mock-sdk'} end,platform=function() return 'mock' end,stats=function() return {last_tick_us=120} end,
        input={
            is_down=function(k) return (m.held and m.held[k]==true) or m.keys[k]==true end,
            just_pressed=function(k) return m.keys[k]==true end,
            pad_connected=function() return m.connected end,pad_type=function() return m.connected and (m.padFamily or 'dualsense') or 'none' end,pad_backend=function() return m.connected and (m.padBackend or 'hid') or 'none' end,
            pad_is_down=function(k) if m.padError==k then error('unsupported controller key') end;return m.pad[k]==true end,
            pad_just_pressed=function(k) return m.padEdges[k]==true end,
            pad_axis=function(k) if m.axisError then error('axis unavailable') end;return m.padAxes[k] or 0 end,
        },
        native={
            available=function() return m.native end,
            handle_valid=function(p) return type(p)=='string' and (#p==32 or p==carID or p==otherCarID) end,
            call=function(name,sig,...)
                if name=='PAD::SET_CONTROL_SHAKE' then m.shakeAttempts=m.shakeAttempts+1 end
                if m.rejectNative==name then return false end
                if m.failNative==name then error('injected failure') end
                local entry=assert(names[name],'unexpected native '..name); eq(sig,entry[1],'signature '..name)
                m.calls[#m.calls+1]=name
                return entry[2](...)
            end,
        },
        anim={
            pose={
                is_available=function() return m.poseAvailable end,
                set_many=function(p,rows,opt)
                    eq(p,m.ped);eq(#rows,19);eq(opt.additive,false);eq(opt.ttl,160);assert(opt.weight>=0 and opt.weight<=1);m.poseWeight=opt.weight
                    local seen={}
                    for _,r in ipairs(rows) do
                        assert(not seen[r.bone]);seen[r.bone]=true
                        assert(m.indexName[r.bone]~='skel_head' and m.indexName[r.bone]~='skel_spine0')
                        eq(r.pos,nil);eq(r.scale,nil)
                        local q=r.rot;assert(math.abs(q.x*q.x+q.y*q.y+q.z*q.z+q.w*q.w-1)<1e-6)
                    end
                    m.poseWrites=m.poseWrites+1
                    if m.failPose then return false,'rejected' end
                    m.poseRows=copy(rows);return true
                end,
                clear_all=function() m.poseClears=m.poseClears+1;if m.failClear then return false end;m.poseRows=nil;return true end,
            },
            hash=hash,
            list_custom=function() return {{name='test',clips={{name='probe',duration=1}}}} end,
            dict_exists=function(d) if d:find('gameplay@',1,true)==1 then m.lookups=(m.lookups or 0)+1;return d=='gameplay@vehicles@parachute@deployed@default@normal@base' and m.nativeRollAvailable==true end;assert(d:find('rv78_'..actualID..'_',1,true)==1); return m.dictionary end,
            has_dict_loaded=function(d) if d=='gameplay@vehicles@parachute@deployed@default@normal@base' then return m.nativeRollLoaded==true end;return m.loaded end,
            request_dict=function(d) m.requests=(m.requests or 0)+1;m.requestNames=m.requestNames or {};m.requestNames[#m.requestNames+1]=d;return m.requested end,
            play=function(p,d,c,opt)
                eq(p,m.ped)
                if c=='land_roll' then
                    eq(d,'gameplay@vehicles@parachute@deployed@default@normal@base');assert(m.nativeRollLoaded and m.nativeRollAvailable)
                    eq(opt.secondary,false);eq(opt.movable,false);eq(opt.auto_request,false);eq(opt.ik_flags,15);eq(opt.loop,false)
                    if m.nativeRollReject then return {status='error'} end
                    m.plays=m.plays+1;m.playing=true;m.events[#m.events+1]={kind='play',clip=c,tick=m.ticks};m.clip=c;m.playDict=d;m.playOptions=opt;m.phase=opt.start_phase;return {status='playing'}
                end
                assert(d:find('rv78_'..actualID..'_',1,true)==1); eq(opt.auto_request,false);eq(opt.blend_out,(c=='roll' or c=='backroll') and .13 or .135);eq(opt.ik_flags,15);eq(opt.movable,opt.secondary);eq(opt.upper_body,false);eq(opt.loop,false);if opt.secondary then eq(opt.blend_in,.08) else assert(opt.blend_in==.078 or opt.blend_in==.060) end;assert(opt.rate>=.79 and opt.rate<=1.551);if opt.secondary and c~='roll' and c~='backroll' then assert(m.inAir,'secondary playback before physical takeoff') end
                m.plays=m.plays+1;m.playing=true; m.events[#m.events+1]={kind='play',clip=c,tick=m.ticks};m.clip=c; m.playDict=d; m.playOptions=opt;m.phase=opt.start_phase; return {status=m.animStatus}
            end,
            is_playing=function() return m.playing and not m.silent end,
            stop=function(p,d,c,rate) assert(d:find('rv78_'..actualID..'_',1,true)==1 or (c=='land_roll' and d=='gameplay@vehicles@parachute@deployed@default@normal@base')); assert(rate==8 or rate==6); m.stops=m.stops+1;if m.wallY and not m.playOptions.secondary then m.wallStopSeen=true;m.wallStopTick=m.wallStopTick or m.ticks end;if not m.delayStop then m.playing=false end;m.events[#m.events+1]={kind='stop',clip=c,tick=m.ticks}; return true end,
        },
        gameui={mission_flag=function() return m.mission end,game_atlas=function() return m.atlas end,notice=function(k,t,msg) m.notices=m.notices or {};m.notices[#m.notices+1]=(t or "").." | "..(msg or "");return #m.notices end,picture_load=function() return "test_logo" end,cancel=function() return true end},
        storage={get=function(k) if k=='runvi_startup_seen_version' then return m.startupSeen end;eq(k,'native_bindings_v1');return copy(m.persisted) end,
            set=function(k,v) if k=='runvi_startup_seen_version' then m.startupSeen=v;return true end;eq(k,'native_bindings_v1');if m.failSave then return false end;m.persisted=copy(v);return true end},
        menu={sync=function(raw) m.menuRaw=raw;return not m.failSync end,poll_cmd=function() return m.menuRawCmd end},
        ui={
            on_menu=function(f) m.menuRender=f end,
            window=function(title,fn) m.windowTitle=title;fn() end,
            button=function(label) if m.click and label:find(m.click,1,true) then m.click=nil;return true end;return false end,
            text=function(s) m.menuText=s end,same_line=function() end,separator=function() end,
            checkbox=function(label,v) if m.click==label then m.click=nil;return not v,true end;return v,false end,
            on_hud=function(f) m.render=f end,available=function() return m.hudAvailable end,
            viewport_size=function() return 1920,1080 end,
            draw_rect=function() end,
            draw_image=function(path,x,y,w,h,r,g,b,a) assert(path=='runvi/logo.png' or path:match('^runvi/scene%d%.png$'));assert(w>0 and h>0);if path=='runvi/logo.png' then m.logoDraws=m.logoDraws+1 end;return not m.logoFail end,
            draw_text_px=function(x,y,str) m.hudTexts[#m.hudTexts+1]=str; return true end,
            draw_text=function(x,y,str) m.hudTexts[#m.hudTexts+1]=str end,
            draw_game_atlas=function() m.glyphDraws=(m.glyphDraws or 0)+1; return true end,
        },
        on_tick=function(f) m.tick=f end,
        on_unload=function(f) m.unload=f end,
        events={on=function(name,f) eq(name,'vise.mods.restore_all'); m.restore=f end},
    }
    local source
    if not cache345 then local file=assert(io.open(scriptPath,"r"));source=file:read("*a");file:close() end
    cache345=cache345 or assert(load("local vise, buffer = ...\n"..source.."\nreturn fk, function() return action,enabled end, function() return queue end,U,function() return modeIndex end,H,profiles"))
    m.fk,m.state,m.queue,m.U,m.modeState,m.H,m.profiles=cache345(vise,buffer)
    function m:step(key,dt)
        self.keys={}
        if type(key)=='table' then for _,k in ipairs(key) do self.keys[k]=true end elseif key then self.keys[key]=true end
        self:advance(dt or .016);self.ticks=self.ticks+1;self.groups={[0]={},[2]={}};self.blocks={};self.tick(dt or .016)
        self.keys={}; self.padEdges={}
    end
    function m:frames(n,dt) for _=1,n do self:step(nil,dt) end end
    function m:has(s) for _,l in ipairs(self.logs) do if l:find(s,1,true) then return true end end return false end
    function m:enabled() self:step('HOME'); self:step() end
    function m:arm() self:step('PAUSE') end
    function m:hit(p,n) self.results[#self.results+1]={hit=true,p=p,n=n} end
    function m:clear() self.results[#self.results+1]={hit=false} end
    function m:vaultResults() self:hit({.8,0,.35},{-1,0,0}); self:clear(); self:hit({1.8,0,0},{0,0,1}) end
    function m:mode(n) for _=2,n do self:step('NUMPAD5') end end
    function m:roofResults()
        self:hit({0,0,0},{0,0,1});self:hit({3.6,0,0},{0,0,1})
        self:hit({3.6,.42,0},{0,0,1});self:hit({3.6,-.42,0},{0,0,1})
        for _=1,5 do self:clear() end
    end
    function m:waterResults()
        self:hit({0,0,0},{0,0,1}); for _=1,7 do self:clear() end
    end
    function m:hudHas(s) self.hudTexts={};self.render();for _,t in ipairs(self.hudTexts) do if t:find(s,1,true) then return true end end;return false end
    function m:ledgeResults() self:hit({.8,0,.7},{-1,0,0}); self:hit({1.05,0,1.2},{0,0,1}); self:clear(); self:clear() end
    function m:press(b)
        self.connected=true;self.pad.SHARE=true;self.pad[b]=true;self.padEdges[b]=true;self:step()
        self.pad[b]=nil;self:step()
    end
    function m:altPress(b)
        self.connected=true;self.pad.SHARE=true
        if not self.pad.R1 then self.pad.R1=true;self.padEdges.R1=true;self:step() end
        self.pad[b]=true;self.padEdges[b]=true;self:step()
        self.pad[b]=nil;self:step()
    end
    function m:releaseLayer() self.pad.R1=nil;self:step() end
    function m:clickMenu(label)
        self.click=label;self.menuRender();assert(self.click==nil,'button missing '..label);self:step()
    end
    function m:closeMenu() self:frames(3,.1) end
    function m:extClick(label)
        local id=nil
        for k,v in self.menuRaw:gmatch('"id":"(g%d+r%d+)","label":"([^"]+)"') do if v==label then id=k;break end end
        assert(id,'extension button missing '..label)
        self.menuSeq=self.menuSeq+1
        self.menuRawCmd=string.format('{"session":"test","seq":%d,"menu_id":"runvi_controls","item_id":"%s","type":"action"}',self.menuSeq,id)
        self:step();self:frames(6,.1)
    end
    -- Explicit A/B coverage of 0.34.0 native-first opt-out in original suite.
    -- The direct suite below runs unmodified fresh install defaults.
    if not directTests then m.U.settings.directLaunch=false end
    if not classicKeys then m.U.layout(false) end
    m.ui=vise.ui
    return m
end


local function phase(m,u,dt)
 m.manualPhase=true;m.phase=u;m:step(nil,dt or .02)
end
local function untilCondition(m,pred,n,dt)
 for _=1,n do if pred() then return true end;m:step(nil,dt or .016) end
 return pred()
end
local function selected(m,key,dt)
 m:step(key,dt)
 assert(untilCondition(m,function()return m.plays>0 or (m.state()==nil and m.impulses>0 and not m.inAir) end,120,dt),'no playback: '..table.concat(m.logs,'\n'))
end
local function waitDone(m,dt)
 assert(untilCondition(m,function()return m.state()==nil and #m.queue()==0 and not m.inAir end,360,dt),'no completion: '..table.concat(m.logs,'\n'))
end
local function preview(m,key,dt)
 m:step('NUMPAD4',dt);m:step(key,dt);waitDone(m,dt)
 assert(m:has('preview motion confirmed'),table.concat(m.logs,'\n'))
 eq(m.jumps,0);eq(m.impulses,0);eq(m.arcWrites,0);eq(m.poseWrites,0);eq(m.playOptions.secondary,false)
end
local function checkOrder(m)
 local j,i,p=nil,nil,nil
 for _,e in ipairs(m.events) do if e.kind=='jump' then j=j or e.tick elseif e.kind=='impulse' then i=i or e.tick elseif e.kind=='play' then p=p or e.tick end end
 assert(j and i and p and j<i and i<p,'native jump -> observed flight -> directional impulse -> secondary')
end
local function assertGame(m,i)
 eq(m.jumps,1);eq(m.impulses,1);eq(m.plays,1);eq(m.arcWrites,0);eq(m.poseWrites,0)
 eq(m.playOptions.secondary,true);eq(m.playOptions.upper_body,false)
 local travel=m.y-m.impulseOrigin[2]
 if i==2 or i==5 then assert(travel<-.35,'Backflip must travel backward') else assert(travel>.35,'forward trick must travel forward') end
 assert(m:has('native landing confirmed'),table.concat(m.logs,'\n'))
 checkOrder(m)
end
test('disabled does not start',function()local m=mock();m:step('1');eq(m.jumps,0);eq(m.plays,0)end)
test('unknown model or missing dictionary fails without jump',function()
 local m=mock();m.dictionary=false;m:enabled();m:step('4');eq(m.plays,0);eq(m.jumps,0);assert(m:has('ZCD_NOT_CALIBRATED'))
end)
test('unloaded clip is buffered automatically and starts on ready',function()
 local m=mock();m:simMode();m.loaded=false;m:enabled();m:step('4');eq(m.plays,0);assert(m:has('LOAD_BUFFER'))
 m.loaded=true;waitDone(m);assertGame(m,4)
end)
test('all five profiles are distinct and Backflip is negative along heading',function()
 local m=mock();local seen={}
 for _,id in ipairs({'fk_front','fk_back','fk_gainer','fk_superman','fk_blansh'}) do
  local v=m.fk.profileVector({clip=id},{x=0,y=0,z=0},{x=0,y=1,z=0})
  local back=id=='fk_back' or id=='fk_blansh';assert(v and (back and v.y<0 or not back and v.y>0))
  local key=v.y..','..v.z;assert(not seen[key]);seen[key]=true
 end
 local v=m.fk.profileVector({clip='fk_back'},{x=0,y=0,z=0},{x=1,y=0,z=0})
 assert(v.x<0 and math.abs(v.y)<1e-6)
end)
test('all eight ground gameplay clips use real simulated gravity and measured direction at 20/30/60/120 FPS',function()
 for _,fps in ipairs({20,30,60,120}) do for model=1,2 do for i=1,4 do
  local m=mock(nil,model);m:simMode();m:enabled();m:step(tostring(i),1/fps);waitDone(m,1/fps)
  local yes,err=pcall(assertGame,m,i);assert(yes,'model '..model..' clip '..i..' fps '..fps..' '..tostring(err))
 end end end
end)
test('moving takeoff carries bounded momentum, rechecks current path',function()
 local m=mock();m:simMode();m:enabled();m.vy=3;m:step('3');waitDone(m)
 assertGame(m,3);assert(m.lastImpulse[2]>2.05)
end)
test('stationary Backflip at rotated facing requests world-correct direction',function()
 local m=mock();m:simMode();m.fx=1;m.fy=0;m:enabled();m:step('2');waitDone(m)
 assert(m.lastImpulse[1]<-1 and math.abs(m.lastImpulse[2])<.01);assert(m:has('native landing confirmed'))
end)
test('three swept segments checked before native takeoff, obstruction in middle blocks it',function()
 local m=mock();m:enabled();m:step('4');eq(m.capsules,3)
 m:clear();m:hit({0,1.5,1.5},{0,0,-1});m:clear();m:step()
 eq(m.plays,0);eq(m.impulses,0);eq(m.jumps,0);assert(m:has('takeoff path obstructed') or m:has('takeoff clearance unavailable'))
end)
test('unknown ground blocks movement without native jump',function()
 local m=mock();m:enabled();m.groundUnavailable=true;m:step('4');eq(m.plays,0);eq(m.jumps,0);assert(m:has('ground probe unavailable'))
end)
test('destination footprint rejects a cliff/edge',function()
 local m=mock();m:enabled()
 m.groundFn=function(x,y,z) if math.abs(x)>.20 then return -4 end;return -.9 end
 m:step('4');eq(m.jumps,0);eq(m.plays,0);assert(m:has('landing width insufficient'))
end)
test('native jump not observed: no impulse or fake clip',function()
 local m=mock();m:simMode();m.noNativeTakeoff=true;m:enabled();m:step('4');waitDone(m)
 eq(m.jumps,1);eq(m.impulses,0);eq(m.plays,0);assert(m:has('native takeoff not observed'))
end)
test('preflight speed increase rejects only this trick; mod remains enabled',function()
 local m=mock();m:simMode();m:enabled();m:step('4');m.vx=12;m:step();eq(m.impulses,0);eq(m.jumps,0)
 assert(m:has('launch speed outside limits'));local _,on=m.state();assert(on);assert(not m:has('RUNTIME_ERROR'))
end)
test('in-air path obstruction prevents impulse after native jump',function()
 local m=mock();m:simMode();m:enabled();m:step('4')
 assert(untilCondition(m,function()local a=m.state();return a and a.stage=='lift-clearance' end,60))
 m.autoClear=false;m:hit({0,0,.8},{0,0,-1});m:step()
 eq(m.impulses,0);eq(m.plays,0);eq(m.jumps,1)
end)
test('0.30.4 regression: no direction despite impulse refuses to show a fake flip',function()
 local m=mock();m:simMode();m.suppressImpulse=true;m:enabled();m:step('2');waitDone(m)
 eq(m.jumps,1);eq(m.impulses,1);eq(m.plays,0);assert(m:has('directional flight not observed'));assert(not m:has('completed verified chain'))
end)
test('engine suppresses physical motion after secondary: no repeated impulse/no score',function()
 local m=mock();m:simMode();m.suppressSecondary=true;m:enabled();m:step('4');waitDone(m)
 eq(m.plays,1);eq(m.impulses,1);assert(not m:has('completed verified chain'));assert(m:has('secondary task suppressed flight') or m:has('landed before animation recovery') or m:has('ZCD motion not confirmed'))
end)
test('false air flag still uses measured clearance after native takeoff',function()
 local m=mock();m:simMode();m.fakeAir=true;m:enabled();m:step('1');waitDone(m);assertGame(m,1)
end)
test('physics-only control tracks flight for all profiles with no animation or score',function()
 for i=1,4 do
  local m=mock();m:simMode();m:enabled();m:step('NUMPAD6');m:step(tostring(i));waitDone(m)
  eq(m.jumps,1);eq(m.impulses,1);eq(m.plays,0);eq(m.arcWrites,0);assert(m:has('PHYSICS CONTROL PASSED'));assert(not m:has('completed verified chain'))
 end
end)
test('short descending rooftop does not inject a second jump/impulse',function()
 local m=mock();m:simMode();m:enabled();m.inAir=true;m.z=.12;m.vz=-1;m:step('4')
 eq(m.plays,0);eq(m.jumps,0);eq(m.impulses,0);assert(#m.queue()>0 or m:has('PATH_REJECT'))
end)
test('descending rooftop uses lower surface and preserves momentum',function()
 local m=mock();m:simMode();m:enabled();m.inAir=true;m.z=7;m.vy=2;m.vz=-1;m:step('4')
 waitDone(m);eq(m.plays,1);eq(m.jumps,0);eq(m.impulses,0);assert(m:has('native landing confirmed'),table.concat(m.logs,'\n'))
end)
test('all ten stationary previews on two rigs at 20/30/60/120 FPS',function()
 for _,fps in ipairs({20,30,60,120}) do for model=1,2 do for i=1,5 do
  local m=mock(nil,model);m:simMode();m:enabled();preview(m,tostring(i),1/fps)
 end end end
end)
test('natural early blend-out at .92 is accepted, actual interruption at .88 is not',function()
 local m=mock();m:simMode();m.naturalAt=.925;m:enabled();preview(m,'4',.025);assert(m:has('NATURAL_END'))
 local n=mock();n:simMode();n.manualPhase=true;n:enabled();n:step('NUMPAD4');n:step('4')
 for i=1,44 do phase(n,i*.02,.02) end
 n.playing=false;n:step(nil,.016);n:frames(15,.02)
 assert(n:has('animation lost before recovery'));assert(not n:has('preview motion confirmed'))
end)
test('duplicate frame and repeated phase cannot qualify two-frame shape',function()
 local m=mock();m:simMode();m.manualPhase=true;m:enabled();m:step('NUMPAD4');m:step('4')
 for _,u in ipairs({.05,.15,.25,.29}) do phase(m,u) end
 local a={rig=m.fk.captureLandmarks(m.ped),ped=m.ped,tr={clip='fk_superman'},traceId='audit'}
 m.gameFrame=1234;phase(m,.33);assert(m.fk.shape(a,.33));assert(not a.shapeSeen)
 m.gameFrame=1235;assert(m.fk.shape(a,.33));assert(not a.shapeSeen)
 phase(m,.34);assert(m.fk.shape(a,.34));assert(a.shapeSeen)
end)
test('phase stall cancels action without disabling script',function()
 local m=mock();m:simMode();m.manualPhase=true;m:enabled();m:step('NUMPAD4');m:step('4');phase(m,.30);m:frames(20,.02)
 assert(m:has('animation phase stalled') or m:has('native phase discontinuity'));local _,on=m.state();assert(on)
end)
test('large downward velocity is never a settled contact',function()
 local m=mock();m:enabled();local a={ped=m.ped,floor=-.9,floorPos={x=0,y=0,z=0},offset=.9,o={x=0,y=0,z=0},seenAir=true}
 local p={x=0,y=0,z=.1};local v={x=0,y=0,z=-10}
 eq(m.fk.landing(a,p,v,.016),false);m:step();eq(m.fk.landing(a,p,v,.016),false)
 local zero={x=0,y=0,z=0};m:step();eq(m.fk.landing(a,p,zero,.016),false);eq(m.fk.landing(a,p,zero,.016),false);m:step();eq(m.fk.landing(a,p,zero,.016),true)
end)
test('release acknowledgement blocks next until named clip absent; retries scoped',function()
 local m=mock();m:simMode();m.manualPhase=true;m:enabled();m:step('NUMPAD4');m:step('4')
 m.delayStop=true;m:step('NUMPAD0');eq(m.playing,true);m:step('2');eq(m.plays,1)
 m:frames(8,.03);eq(m.plays,1);assert(m:has('RELEASE_RETRY'))
 m.delayStop=false;m.playing=false;m:step();eq(m.plays,2);eq(m.clip,'back')
end)
test('preview interrupted by movement performs no velocity request',function()
 local m=mock();m.useDecoded=true;m:enabled();m:step('NUMPAD4');m:step('4');m.vx=1;m:step();eq(m.stops,1);eq(m.impulses,0)
end)
test('rejected native animation stops only requested name; no global cleanup',function()
 local m=mock();m.animStatus='pending';m:enabled();m:step('NUMPAD4');m:step('4');eq(m.plays,1);eq(m.stops,1);eq(m.impulses,0);eq(m.poseClears,0)
end)
test('Num4 clears buffered gameplay input instead of reinterpreting it as preview',function()
 local m=mock();m.loaded=false;m:enabled();m:step('4');assert(#m.queue()==1);m:step('NUMPAD4');m.loaded=true;m:step();eq(#m.queue(),0);eq(m.plays,0)
end)
test('three simultaneous inputs queue in deterministic order and do not disappear',function()
 local m=mock();m:simMode();m:enabled();m:step('NUMPAD4');m:step({'1','2','3'});waitDone(m)
 eq(m.plays,3)
 local p={};for _,e in ipairs(m.events) do if e.kind=='play' then p[#p+1]=e.clip end end
 eq(table.concat(p,','),'front,back,gainer')
end)
test('two inputs during pending release both survive',function()
 local m=mock();m:simMode();m.manualPhase=true;m:enabled();m:step('NUMPAD4');m:step('4');m.delayStop=true;m:step('NUMPAD0');m:step({'1','2'})
 eq(#m.queue(),2);m.delayStop=false;m.playing=false;m.manualPhase=false;waitDone(m);eq(m.plays,3)
end)
test('buffered ground chain uses separate directional takeoffs after confirmed contacts',function()
 local m=mock();m:simMode();m:enabled();m:step('2')
 assert(untilCondition(m,function()return m.plays==1 end,90));m:step({'3','4'});waitDone(m)
 eq(m.jumps,3);eq(m.impulses,3);eq(m.plays,3);eq(m.arcWrites,0)
 local n=0;for _,l in ipairs(m.logs) do if l:find('completed verified chain=',1,true) then n=n+1 end end;eq(n,3)
end)
test('temporary queue delay preserves subsequent command until safe',function()
 local m=mock();m:simMode();m:enabled();m.loaded=false;m:step({'1','2'});eq(#m.queue(),2);m.loaded=true;m.vx=12;m:step();assert(#m.queue()==2)
 m.vx=0;waitDone(m);eq(m.plays,2)
end)
test('injected Touchpad API exception leaves keyboard usable',function()
 local m=mock();m:simMode();m:enabled();m:step('DELETE');m.connected=true;m.padError='TOUCHPAD';m:step();assert(m:has('PAD_API_ERROR'))
 m:step('4');waitDone(m);assertGame(m,4);assert(not m:has('RUNTIME_ERROR'))
end)
test('controller disconnect removes its queued move but keeps active keyboard move',function()
 local m=mock();m:simMode();m.manualPhase=true;m:enabled();m.connected=true;m:step();m:step('NUMPAD4');m:step('4')
 m.pad.SHARE=true;m.pad.SQUARE=true;m.padEdges.SQUARE=true;m:step();eq(#m.queue(),1)
 m.connected=false;m:step();eq(#m.queue(),0);eq(m.stops,0)
end)
test('Create plus Circle executes direct physical binding; disconnect cancels',function()
 local m=mock();m:simMode();m:enabled();m.connected=true;m:step();m.pad.SHARE=true;m:step()
 m.pad.CIRCLE=true;m.padEdges.CIRCLE=true;m:step();assert(untilCondition(m,function()return m.plays==1 end,90))
 eq(m.clip,'superman');m.connected=false;m:step();eq(m.stops,1)
end)
test('Touchpad plus Square direct Backflip on supported controller mock',function()
 local m=mock();m:simMode();m:enabled();m:step('DELETE');m.connected=true;m:step();m.pad.TOUCHPAD=true;m:step();m.pad.SQUARE=true;m.padEdges.SQUARE=true;m:step()
 waitDone(m);eq(m.clip,'back');assertGame(m,2)
end)
test('model changes on same handle abort named clip',function()
 local m=mock();m:simMode();m:enabled();m:step('NUMPAD4');m:step('4');m.modelHash='0x1111111111111111';m:step();eq(m.stops,1);assert(m:has('character model changed'))
end)
test('capture preserves fourteen complete 78-joint logs',function()
 local m=mock();m:enabled();m:step('END');m:frames(1100,.025);local n=0
 for _,l in ipairs(m.logs) do if l:find('RUNVI78|END|',1,true)==1 then assert(l:match('|78$'));n=n+1 end end
 eq(n,14);eq(m.poseWrites,0)
end)
test('incomplete rigs rejected before movement',function()
 local m=mock();m.noBone=true;m:enabled();m:step('4');eq(m.plays,0);eq(m.impulses,0);eq(m.jumps,0);assert(m:has('78-BONE MAPPING INCOMPLETE'))
 m:step('END');eq(m.fk.captureState,nil);assert(m:has('RIG_MISSING'))
end)

test('high rooftop flight buffers a second compatible clip without additional lift',function()
 local m=mock();m:simMode();m:enabled();m.inAir=true;m.z=11.8;m.vy=2;m.vz=2
 m:step('4');assert(untilCondition(m,function()return m.plays==1 end,40));m:step('1')
 waitDone(m);eq(m.jumps,0);eq(m.impulses,0)
 assert(m:has('AIR_HANDOFF'),table.concat(m.logs,'\n'));eq(m.plays,2)
 assert(m:has('native landing confirmed'),table.concat(m.logs,'\n'))
end)
test('unexpected stronger gravity must either confirm real landing or reject, never manufacture motion',function()
 for _,g in ipairs({7.5,12,14}) do
  local m=mock();m:simMode();m.g=g;m:enabled();m:step('4');waitDone(m)
  eq(m.impulses,1);eq(m.arcWrites,0);eq(m.poseWrites,0);assert(m:has('native landing confirmed') or m:has('landed before animation recovery') or m:has('directional flight not observed') or m:has('NOT ENOUGH VERIFIED AIR TIME') or m:has('ZCD motion not confirmed'),table.concat(m.logs,'\n'))
  local _,on=m.state();assert(on)
 end
end)
test('water, ragdoll, parachute and vehicle states abort without velocity writes',function()
 for _,k in ipairs({'water','ragdoll','parachute','vehicle'}) do
  local m=mock();m:simMode();m:enabled();m:step('4');m[k]=true;m:step();eq(m.jumps,0);eq(m.impulses,0);eq(m.plays,0)
 end
end)
test('cancel during native takeoff does not create extra jump or clear other game tasks',function()
 local m=mock();m:simMode();m:enabled();m:step('4');m:step();eq(m.jumps,1);m:step('NUMPAD0');m:frames(80);eq(m.impulses,0);eq(m.plays,0);eq(m.poseClears,0)
end)
test('ground probe refreshes when displacement exceeds .16m',function()
 local m=mock();m:enabled();local a={ped=m.ped,offset=.9,o={x=0,y=0,z=0},floor=-.9,floorPos={x=0,y=0,z=.6},groundAge=0}
 m.groundFn=function(x,y,z) return x>.25 and -1.4 or -.9 end
 local g=m.fk.sampleGround(a,{x=.3,y=0,z=.6},{x=5,y=0,z=0},.016)
 assert(math.abs(a.floor+1.4)<.001);assert(math.abs(g-1.1)<.001)
end)
test('no full-body animation after actual short flight: no fake land success',function()
 local m=mock();m:simMode();m:enabled();m:step('4');assert(untilCondition(m,function()return m.plays==1 end,90))
 m.z=0;m.vz=0;m.inAir=false;m.onFoot=true
 m:frames(20,.02);assert(not m:has('completed verified chain'));eq(m.impulses,1)
end)
test('flat floor rejects Blansh; standing roll refuses fake animation',function()
 local m=mock();m:simMode();m:enabled();m:step('5');m:step('6');eq(m.jumps,0);eq(m.plays,0);assert(m:has('CONTEXT_REJECT'));eq(m.fk.rollArm,nil)
end)
test('Blansh facing away from a checked drop travels backward',function()
 for model=1,2 do
  local m=mock(nil,model);m:simMode();m:enabled();m.groundFn=function(x,y,z) return y<-.72 and -3.0 or -.9 end
  m:step('5');waitDone(m);assertGame(m,5)
 end
end)
test('Rooftop starts from grounded run-up with lower landing',function()
 local m=mock();m:simMode();m:enabled();eq(m.modeState(),2)
 m.groundFn=function(x,y,z) return y>1.4 and -3 or -.9 end;m.vy=5
 m:step('1');waitDone(m);assertGame(m,1);assert(m.y>1.4)
end)
test('menu tabs navigate and mode selection works',function()
 local m=mock();m:enabled();m.render();m:step('NUMPAD8');assert(m.U.open);assert(m:hudHas('TRICKING') or m:hudHas('Tricking'))
 m:step('DOWN');m:step('ENTER');m:step();eq(m.modeState(),3);m:step('TAB');eq(m.U.tab,2);m:step('TAB');eq(m.U.tab,3);m:step('RIGHT');m:step();assert(m.U.settings.position~=1);m:step('ESCAPE');assert(not m.U.open)
end)
test('native notice fallback when HUD draw is absent',function()
 local m=mock();m:simMode();m:enabled();m:frames(65,.025);assert(m:has('NATIVE_NOTICE'));assert(m.notices and #m.notices>0)
 m:step('4');waitDone(m);m:frames(45,.025);assert(m:has('UI_NATIVE_NOTICE'))
end)
test('roll buffers only in a real descent and expires or clears on unsafe state',function()
 local m=mock();m:simMode();m:enabled();m.inAir=true;m.z=2;m.vy=2;m.vz=-1;m:step('6');assert(m.fk.rollArm);m.water=true;m:step();eq(m.fk.rollArm,nil);eq(m.impulses,0)
end)
test('high impact outside checked bound does not launch or fake animation',function()
 local m=mock();m:simMode();m:enabled();m.inAir=true;m.z=18;m.vy=2;m.vz=0;m:step('4');eq(m.jumps,0);eq(m.plays,0);eq(m.impulses,0);assert(m:has('PATH_REJECT'))
end)
if decoded[1].roll then
test('rolling touchdown transfers observed motion at most once, without pose overrides',function()
 for model=1,2 do
  local m=mock(nil,model);m:simMode();m:enabled();m.inAir=true;m.z=2;m.vy=4;m.vz=-2;m:step('6')
  m:frames(110,.016);eq(m.plays,1);eq(m.impulses,2);eq(m.clip,'roll');eq(m.lastImpulse[3],0);assert(m.rollArcWrites and m.rollArcWrites>3);assert(m.rollMaxStep<=.251);eq(m.poseWrites,0);assert(m:has('landing roll confirmed'),table.concat(m.logs,'\n'))
 end
end)
end
test('HUD renders actual brand and title; direct binding remap swaps and persists',function()
 local m=mock();m:simMode();m:enabled();m.render();assert(m:hudHas('FREERUNNING'));assert(m.logoDraws>0)
 m:step('NUMPAD8');m:step('TAB');eq(m.U.tab,2)
 for _=1,4 do m:step('DOWN') end
 m:step('ENTER');assert(m.U.pick and m.U.pick.row=='fk_gainer');m:step('DOWN');m:step('ENTER');m:step()
 eq(m.persisted.profiles.freestyle.fk_gainer.keyboard,'4');eq(m.persisted.profiles.freestyle.fk_superman.keyboard,'3')
 local n=mock(m.persisted);n:simMode();n:enabled();n:step('4');waitDone(n);eq(n.clip,'gainer')
end)
test('DualSense modifier with both sticks opens settings and D-pad navigates',function()
 local m=mock();m:enabled();m.render();m.connected=true;m.pad.SHARE=true;m.pad.L3=true;m.pad.R3=true
 m.padEdges.L3=true;m.padEdges.R3=true;m:step();assert(m.U.open)
 m.pad.L3=nil;m.pad.R3=nil;m.pad.SHARE=nil;m.pad.DPAD_DOWN=true;m.padEdges.DPAD_DOWN=true;m:step();eq(m.U.row,3)
 m.pad.DPAD_DOWN=nil;m.pad.CIRCLE=true;m.padEdges.CIRCLE=true;m:step();assert(not m.U.open)
end)
test('sprinting approach preserves a forward velocity above walking speed',function()
 local m=mock();m:simMode();m:enabled();m.vy=8;m:step('3');waitDone(m)
 assertGame(m,3);assert(m.lastImpulse[2]>5,'lost running momentum: '..m.lastImpulse[2])
end)
test('opposed air direction refuses to manufacture a direction reversal',function()
 local m=mock();m:simMode();m:enabled();m.inAir=true;m.z=5;m.vy=4;m.vz=-1;m:step('2')
 eq(m.plays,0);eq(m.impulses,0);eq(m.jumps,0);assert(m:has('AIR TRICK DIRECTION MISMATCH'))
end)
test('right analog trigger adds forward flip, half squeeze does not launch, held does not repeat',function()
 local m=mock();m:simMode();m:enabled();m.connected=true;m:step()
 m.pad.SHARE=true;m.padAxes.RT=.42;m:step();eq(m.jumps,0);assert(m.blocks[0x07CE1E61]);eq(#m.shakes,0)
 m.padAxes.RT=.63;m:step();waitDone(m);eq(m.clip,'front');assertGame(m,1);eq(#m.shakes,3)
 m:frames(60);eq(m.plays,1);eq(#m.shakes,3)
 assert(m.shakes[3].freq>m.shakes[1].freq)
 m.padAxes.RT=.45;m:step();m.padAxes.RT=.70;m:step();m:frames(5);eq(m.plays,1);eq(#m.queue(),0)
 m.padAxes.RT=.20;m:step();m.padAxes.RT=.65;m:step();waitDone(m);eq(m.plays,2)
end)
test('left analog trigger adds backward flip and refuses held-before-modifier activation',function()
 local m=mock();m:simMode();m:enabled();m.connected=true;m:step();m.padAxes.LT=.8;m:step()
 m.pad.SHARE=true;m:step();m:frames(15);eq(m.plays,0);eq(m.jumps,0);eq(#m.shakes,0);assert(m.blocks[0xF84FA74F])
 m.padAxes.LT=.1;m:step();m.padAxes.LT=.7;m:step();waitDone(m);eq(m.clip,'back');assertGame(m,2)
end)
test('digital-only trigger fallback is one shot and releases on button up',function()
 local m=mock();m:simMode();m:enabled();m.connected=true;m.axisError=true;m:step()
 m:press('R2');waitDone(m);eq(m.clip,'front');eq(m.plays,1);eq(#m.shakes,3)
end)
test('vibration follows observed physical action, not request or preview, and obeys setting',function()
 local m=mock();m:simMode();m:enabled();m.connected=true;m:step();m:step('NUMPAD4');m:press('CIRCLE');waitDone(m);eq(#m.shakes,0)
 m:step('NUMPAD4');m.U.settings.rumble=false;m:press('CIRCLE');waitDone(m);eq(#m.shakes,0);eq(m.plays,2)
 local n=mock();n:simMode();n:enabled();n.connected=true;n:step();n.suppressImpulse=true;n:press('CIRCLE');waitDone(n);eq(#n.shakes,0)
end)
test('vibration strength scales native frequency and never writes trigger effect',function()
 local m=mock();m:simMode();m:enabled();m.connected=true;m:step();m.U.settings.rumbleScale=10;m:press('CIRCLE');waitDone(m);eq(#m.shakes,3)
 for _,r in ipairs(m.shakes) do assert(r.freq>=1 and r.freq<=18) end
 for _,name in ipairs(m.calls) do assert(not name:find('PAD::_SET_PAD_TRIGGER_EFFECT',1,true)) end
end)
test('native shake failure isolated from physical trick and other attempts',function()
 local m=mock();m:simMode();m:enabled();m.connected=true;m:step();m.failNative='PAD::SET_CONTROL_SHAKE'
 m:press('CIRCLE');waitDone(m);assertGame(m,4);eq(m.shakeAttempts,1);assert(m:has('HAPTIC_UNAVAILABLE'));assert(not m:has('RUNTIME_ERROR'))
end)
test('manual cancel stops only a still-active owned vibration',function()
 local m=mock();m:simMode();m:enabled();m.connected=true;m:step();m:press('CIRCLE')
 assert(untilCondition(m,function()return #m.shakes>0 end,90));m:step('NUMPAD0');eq(m.shakeStops,1)
 m:frames(30);eq(m.shakeStops,1);eq(#m.shakes,1)
end)
test('keyboard tricks do not vibrate a connected controller',function()
 local m=mock();m:simMode();m:enabled();m.connected=true;m:step();m:step('4');waitDone(m);assertGame(m,4);eq(#m.shakes,0)
end)
test('migration preserves old custom trigger assignment rather than overriding it',function()
 local m=mock();m:enabled();m.render();m:step('NUMPAD8');m:step('TAB');m:step('TAB');m:step('RIGHT');m:step('ESCAPE')
 assert(m.persisted)
 for _,pr in pairs(m.persisted.profiles) do pr['@trigger_back']=nil;pr['@trigger_front']=nil;pr['@trigger_gainer']=nil;pr['@trigger_superman']=nil end
 m.persisted.profiles.freestyle.fk_gainer.pad='L2'
 local n=mock(m.persisted);n:simMode();n:enabled();n.connected=true;n:step();n:press('L2');waitDone(n);eq(n.clip,'gainer')
end)
if decoded[1].roll then
test('controller landing roll haptics occur only after actual contact and recover',function()
 local m=mock();m:simMode();m:enabled();m.connected=true;m:step();m.inAir=true;m.z=2;m.vy=4;m.vz=-2
 m:press('DPAD_DOWN');eq(#m.shakes,0);m:frames(110,.016);eq(m.clip,'roll');eq(#m.shakes,2);assert(m:has('landing roll confirmed'))
end)
end
test('second trigger layer uses Gainer and Superman without triggering default R1 vault',function()
 for _,item in ipairs({{'LT','gainer',3},{'RT','superman',4}}) do
  local m=mock();m:simMode();m:enabled();m.connected=true;m:step();m.pad.SHARE=true;m.pad.R1=true;m.padEdges.R1=true;m:step()
  m.padAxes[item[1]]=.8;m:step();waitDone(m);eq(m.clip,item[2]);assertGame(m,item[3]);eq(#m.shakes,3)
  m.pad.R1=nil;m:step();m:frames(20);eq(m.plays,1)
 end
end)
test('short haptic pulses remain event-based at 20,30,60,120 FPS',function()
 for _,fps in ipairs({20,30,60,120}) do
  local m=mock();m:simMode();m:enabled();m.connected=true;m:step(nil,1/fps);m.pad.SHARE=true;m.padAxes.RT=.8;m:step(nil,1/fps)
  waitDone(m,1/fps);eq(m.clip,'front');eq(#m.shakes,3);eq(m.shakeAttempts,3);eq(m.shakeStops,0)
 end
end)
local moves32={{'7','sideleft','DPAD_LEFT'},{'8','sideright','DPAD_RIGHT'},{'9','pike','CROSS'},
 {'0','flash','SQUARE'},{'U','back720','TRIANGLE'},{'I','droptuck','CIRCLE'}}
local function prep32(m,n)
 if n==6 then m.groundFn=function(x,y,z) return y<-.72 and -3 or -.9 end end
 if n==5 then m.vy=7.8 end
end
for n,spec in ipairs(moves32) do
 test('0.32 '..spec[2]..' direction and verified landing / both rigs at 20,30,60,120 Hz',function()
  for model=1,2 do for _,fps in ipairs({20,30,60,120}) do
   local m=mock(nil,model);m:simMode();m:enabled();prep32(m,n)
   m:step(spec[1],1/fps);waitDone(m,1/fps)
   assert(m:has('native landing confirmed'),model..'/'..fps..'\n'..table.concat(m.logs,'\n'))
   eq(m.clip,spec[2]);eq(m.plays,1);eq(m.jumps,1);eq(m.impulses,1);eq(m.poseWrites,0);eq(m.arcWrites,0);checkOrder(m)
   if n<=2 then assert(m.x*(n==1 and -1 or 1)>.6);assert(math.abs(m.y)<.01)
   elseif n==4 or n==6 then assert(m.y<-.5) else assert(m.y>.6) end
   if n==5 then assert(m:has('TWIST')) end
  end end
 end)
 test('0.32 '..spec[2]..' preview / both rigs no velocity',function()
  for model=1,2 do local m=mock(nil,model);m:simMode();m:enabled();preview(m,spec[1],1/60);eq(m.clip,spec[2]) end
 end)
 test('0.32 '..spec[2]..' pad chord single action + rumble',function()
  local m=mock();m:simMode();m:enabled();m.connected=true;m:step();prep32(m,n)
  if n<=2 then m:press(spec[3]) else m:altPress(spec[3]);m:releaseLayer() end
  waitDone(m);eq(m.clip,spec[2]);eq(m.plays,1);eq(m.climbs,0);eq(#m.shakes,3)
  assert(m:has('native landing confirmed'),table.concat(m.logs,'\n'))
 end)
end
test('drop tuck still needs a ledge on level ground',function()
 for _,key in ipairs({'I'}) do
  local m=mock();m:simMode();m:enabled();m:step(key);m:frames(60);eq(m.jumps,0);eq(m.plays,0);assert(m:has('CONTEXT_REJECT'))
 end
end)
test('720 rejects straight-layout somersault with shoulder rotation removed',function()
 local m=mock();m:simMode();m:enabled();prep32(m,5);m.removeTwist=true;m:step('U');waitDone(m)
 assert(m:has('TWIST'),table.concat(m.logs,'\n'));assert(not m:has('native landing confirmed'));assert(m:has('TWIST_REJECT') and m:has('degrees=0.0') and not m:has('completed verified chain'),table.concat(m.logs,'\n'))
end)
test('sideways travel rotates with heading and keeps run momentum',function()
 local m=mock();m:simMode();m:enabled();m.fx=1;m.fy=0;m.vx=4;m:step('7');waitDone(m)
 assert(m.y>1 and m.x>1);assert(m:has('native landing confirmed'),table.concat(m.logs,'\n'))
end)
test('airborne side trick has no extra impulse and requires lateral motion',function()
 for _,side in ipairs({-1,1}) do
  local m=mock();m:simMode();m:enabled();m.inAir=true;m.z=5;m.vx=side*3;m.vz=-1;m:step('8');waitDone(m)
  eq(m.impulses,0);eq(m.jumps,0);eq(m.plays,side==1 and 1 or 0)
  if side==1 then assert(m:has('native landing confirmed')) end
 end
end)
test('mode hotkey skips unavailable WaterSplash',function()
 local m=mock();m:simMode();m:enabled();for _,i in ipairs({3,5,6,1,2}) do m:step('NUMPAD5');eq(m.modeState(),i) end
end)
test('0.31.1 profiles keep custom keyboard and pad bindings before allocating new defaults',function()
 local m=mock();m:simMode();m:enabled();m.render();m:step('NUMPAD8');m:step('TAB')
 for _=1,4 do m:step('DOWN') end
 m:step('ENTER');m:step('DOWN');m:step('ENTER');m:step()
 for _,pr in pairs(m.persisted.profiles) do for _,spec in ipairs(moves32) do pr['fk_'..spec[2]]=nil end end
 local pr=m.persisted.profiles.freestyle;pr.fk_gainer.keyboard='7';pr.fk_gainer.pad='R1+SQUARE'
 local x=mock(m.persisted);x:simMode();x:enabled();x:step('7');waitDone(x);eq(x.clip,'gainer');eq(x.plays,1)
 local y=mock(m.persisted);y:simMode();y:enabled();y.connected=true;y:step();y:altPress('SQUARE');waitDone(y);eq(y.clip,'gainer');eq(y.plays,1)
 local z=mock(m.persisted);z:simMode();z:enabled();z:step('8');waitDone(z);eq(z.clip,'sideright')
end)
test('short flight and slow dictionary load cannot become an unrequested ground takeoff',function()
 for _,loaded in ipairs({true,false}) do
  local m=mock();m:simMode();m:enabled();m.loaded=loaded;m.inAir=true;m.z=.12;m.vz=-1;m.vy=2
  m:step('9');m:frames(12);m.loaded=true;m:frames(200)
  eq(m.jumps,0);eq(m.impulses,0);eq(m.plays,0);eq(#m.queue(),0);assert(m:has('AIR_INPUT_EXPIRED'))
 end
end)
if decoded[1].roll then
test('Front Pike -> buffered roll -> Side Flip R without a new jump for the roll',function()
 for model=1,2 do
  local m=mock(nil,model);m:simMode();m:enabled();m.vy=4;m:step('9')
  assert(untilCondition(m,function()return m.plays==1 and m.vz< -1 end,120))
  m:step({'6','8'});assert(m.fk.rollArm);eq(#m.queue(),1);m:frames(290)
  assert(m:has('landing roll confirmed'),table.concat(m.logs,'\n'))
  eq(m.plays,3);eq(m.clip,'sideright');eq(m.jumps,2);eq(m.poseWrites,0)
 end
end)
end
local function wallMock(model)
 local m=mock(nil,model)
 m:simMode();m:enabled();m:step('NUMPAD5');m:step('NUMPAD5');eq(m.modeState(),5)
 m.wallY=1.12;m.vy=4.6;return m
end
for n,name in ipairs({'wallback','wallflash','wallpike'}) do
 test('wall exit '..name..' two measured steps before push / both models 20 30 60 120',function()
  for model=1,2 do for _,fps in ipairs({20,30,60,120}) do
   local m=wallMock(model);local dt=1/fps
   m:step(tostring(n),dt);waitDone(m,dt)
   assert(m:has('native landing confirmed'),model..'/'..fps..'\n'..table.concat(m.logs,'\n'))
   eq(m.clip,name);eq(m.jumps,1);eq(m.plays,1);eq(m.impulses,2);eq(m.arcWrites,0);eq(m.poseWrites,0)
   assert(m:has('WALL_RISE') and m:has('WALL_STEP_R') and m:has('WALL_STEP_L') and m:has('WALL_PUSH'))
   assert(m.y<m.impulseOrigin[2]-1.0 and m.lastImpulse[2] < -2.5)
  end end
 end)
 test('wall exit '..name..' pad and vibration',function()
  local m=wallMock(2);m.vy=0;m.connected=true;m:step();m.vy=4.6;m:press(({'CROSS','SQUARE','TRIANGLE'})[n]);waitDone(m)
  assert(m:has('native landing confirmed'));eq(m.clip,name);eq(#m.shakes,4);eq(m.plays,1)
 end)
end
test('wall exit requires run up and stable vertical plane / headroom / exit',function()
 for _,cause in ipairs({'speed','noWall','oblique','low','corner','ceiling','blocked','air','tooNear'}) do
  local m=wallMock(1);m.wallTest=cause
  if cause=='speed' then m.vy=.4 elseif cause=='noWall' then m.wallY=nil elseif cause=='air' then m.inAir=true;m.z=1 elseif cause=='tooNear' then m.wallY=.35 end
  m:step('1');m:frames(60);eq(m.jumps,0,cause);eq(m.plays,0,cause);eq(m.impulses,0,cause);eq(m.arcWrites,0);assert(m:has('WALL_REJECT'),cause)
 end
end)
test('wall exit requires fresh surface after native takeoff',function()
 local m=wallMock(1);m:step('1');assert(untilCondition(m,function()return m.jumps==1 end,25))
 m.wallY=nil;m:frames(140);eq(m.impulses,0);eq(m.plays,0);assert(m:has('WALL_REJECT'))
end)
test('lost plane, no visible step, suppressed lift and cancellation cannot push or score',function()
 for _,case in ipairs({'lost','pose','lift','cancel'}) do
  local m=wallMock(2);m.noFoot=case=='pose';m.suppressImpulse=case=='lift';m:step('2')
  assert(untilCondition(m,function()return m.plays==1 end,60))
  if case=='lost' then m.wallY=nil elseif case=='cancel' then m:step('NUMPAD0') end
  m:frames(170)
  eq(m.impulses,1,case);assert(not m:has('WALL_PUSH'),case);assert(not m:has('completed verified chain'),case)
 end
end)
test('Parkour key 2 maps to wall backflip, action deferred across mode change',function()
 local m=wallMock(1);m.vy=0;m:step('NUMPAD5');m:step('NUMPAD5');eq(m.modeState(),1)
 m.vy=4.6;m:step('2');m:step('NUMPAD5');eq(m.modeState(),1);waitDone(m);m:frames(5)
 eq(m.clip,'wallback');eq(m.modeState(),2);assert(m:has('native landing confirmed'))
end)
test('Tricking keys 1 and 4 map to single twist and forward layout / both rigs, four speeds',function()
 for _,fps in ipairs({20,30,60,120}) do for model=1,2 do for _,k in ipairs({'1','4'}) do
  local m=mock(nil,model);m:simMode();m:enabled();m:step('NUMPAD5');m:step(k,1/fps);waitDone(m,1/fps)
  eq(m.clip,k=='1' and 'backfull' or 'layout');assertGame(m,k=='1' and 2 or 1)
  if k=='1' then assert(m:has('TWIST')) end
 end end end
end)
test('Tricking 3 uses run-up 720 and User Mode has both wall and ground bindings',function()
 local m=mock();m:simMode();m:enabled();m:step('NUMPAD5');m.vy=6;m:step('3');waitDone(m);eq(m.clip,'back720');assertGame(m,1)
 local x=wallMock(2);x.vy=0;x:step('NUMPAD5');eq(x.modeState(),6);x.vy=4.6;x:step('K');waitDone(x);eq(x.clip,'wallflash')
 x.vy=0;x:step('O');waitDone(x);eq(x.clip,'backfull');eq(x.plays,2)
end)
test('all banks have unique nonempty keys and pad chords; six mode identities',function()
 local m=mock();m:simMode();m:enabled();local total=0
 for _,pr in pairs(m.profiles) do
  total=total+1;local k,b={},{}
  for name,item in pairs(pr) do
   if item.keyboard~='' then assert(not k[item.keyboard],name);k[item.keyboard]=1 end
   if item.pad~='' then assert(not b[item.pad],name);b[item.pad]=1 end
  end
 end
 eq(total,6)
end)
test('each playable mode draws its own HUD and first bindings, no nil color',function()
 local m=mock();m:simMode();m:enabled();m.render();m:step('NUMPAD8')
 for i,key in ipairs({'Front Flip','Back Full','Wall Backflip','Front Flip','Jump'}) do
  if i>1 then m:step('DOWN') end
  if key~='-' then assert(m:hudHas(key),key) end
  assert(not m.U.drawError,m.U.drawError)
 end
end)
test('wall trigger R2 differs from FreeRunning and Tricking R2, no repeat',function()
 for _,j in ipairs({2,3,5}) do
  local m=mock();m:simMode();m:enabled()
  if j~=2 then m:step('NUMPAD5') end
  if j==5 then m:step('NUMPAD5') end
  m.connected=true;m:step();m.pad.SHARE=true;m.padAxes.RT=.82
  if j==5 then m.wallY=1.12;m.vy=4.6 end
  m:step();waitDone(m);m:frames(20);eq(m.plays,1)
  eq(m.clip,j==2 and 'front' or j==3 and 'layout' or 'wallback')
 end
end)
test('0.31 ground and rooftop bindings migrate to Parkour and User Mode',function()
 local m=mock();m:simMode();m:enabled();m.render();m:step('NUMPAD8');m:step('TAB')
 for _=1,4 do m:step('DOWN') end
 m:step('ENTER');m:step('DOWN');m:step('ENTER');m:step()
 local v=m.persisted.profiles
 v.rooftop=v.freestyle;v.user=nil;v.rooftop.fk_inside=nil;v.rooftop.fk_gainer.keyboard='J'
 v.ground.real_jump.keyboard='V'
 for _,k in ipairs({'fk_wallback','fk_wallflash','fk_front','fk_wallpike','@trigger_wallback','@trigger_front'}) do v.ground[k]=nil end
 local x=mock(m.persisted)
 eq(x.profiles.ground.real_jump.keyboard,'V');eq(x.profiles.user.fk_gainer.keyboard,'J')
 eq(x.profiles.user.fk_wallback.keyboard,'');eq(x.profiles.user.fk_wallpike.keyboard,'L')
end)
local function classic(i,model)
 local m=mock(nil,model,nil,true)
 m:simMode();m:enabled()
 assert(m.U.settings.frs)
 for _=1,5 do if m.modeState()==i then break end;m:step('NUMPAD5') end
 eq(m.modeState(),i)
 return m
end
local function pool(m)
 m.waterHeight=-1.8;m.pool=true
 m.groundFn=function(x,y,z) return y<=.32 and math.abs(x)<.5 and -.9 or -4.2 end
end
local function tailLog(m)
 local lines={}
 for _,l in ipairs(m.logs) do if l:find('RUNVI|E',1,true) or l:find('RUNVI|J',1,true) or l:find('error',1,true) then lines[#lines+1]=l end end
 return table.concat(lines,'\n')
end
test('FRS layout keys unique per mode and old layout survives',function()
 local m=classic(2,1)
 for id,rows in pairs(m.profiles) do
  local kb,pad={},{}
  for name,b in pairs(rows) do
   if b.keyboard~='' then assert(not kb[b.keyboard],id..name..b.keyboard);kb[b.keyboard]=true end
   if b.pad~='' then assert(not pad[b.pad],id..name..b.pad);pad[b.pad]=true end
  end
 end
 eq(m.profiles.freestyle.fk_superman.keyboard,'N');eq(m.profiles.freestyle.fk_gainer.keyboard,'L')
 m.U.layout(false);eq(m.profiles.freestyle.fk_superman.keyboard,'4')
 m.U.layout(true);eq(m.profiles.freestyle.fk_superman.keyboard,'N')
end)
for _,case in ipairs({
 {1,'X','turn'},{1,'E','monkeygainer','rail'},{1,'3','reverse','rail'},{1,'4','handstand','floor'},
 {2,'2','overbah'},{2,'E','front540','run'},{2,'3','flyroll','run'},{2,'4','tsuka','run'},{2,'7','palmdrop','lip'},
 {3,'1','flick','floor'},{5,'3','wallleg','wall'},{5,'4','wallgainer','wall'},{5,'5','rayden','wall'},
 {5,'6','palmside','wall'},{5,'7','palm','wall'},{5,'8','palmblansh','wall'},{5,'R','wallroll','wall'},{5,'T','steep','wall'},
 {1,'1','accuracy'},{1,'NUMPAD3','monkey','rail'},{1,'2','dash','rail'},{1,'R','speed','rail'},
 {2,'6','cork','run'},{2,'I','frog'},{2,'P','gainerfull'},{2,'H','inward','ledge'},{2,'J','inside','ledge'},
 {2,'5','bomb','pool'},{2,'N','superman','pool'},{3,'2','doubleback'},{3,'6','fullback'},
 {5,'1','wallfront','wall'},{5,'2','wallside','wall'},{5,'9','doublewall','wall'},{5,'NUMPAD3','wallfull','wall'},{5,'E','wall720','wall'}
}) do
 test('FRS physical '..case[3]..' 2 rigs x 20/30/60/120',function()
  for model=1,2 do for _,fps in ipairs({60,30,120,20}) do
   local m=classic(case[1],model);local dt=1/fps
   if case[4]=='lip' then m.groundFn=function(x,y,z)return y>.42 and -3.5 or -.9 end
   elseif case[4]=='run' then m.vy=5.8
   elseif case[4]=='rail' then m.railY=1.6;m.vy=4.6
   elseif case[4]=='wall' then m.wallY=1.12;m.vy=4.6
   elseif case[4]=='pool' then pool(m)
   elseif case[4]=='ledge' then m.groundFn=function(x,y,z)return y<-.72 and -3 or -.9 end end
   m:step(case[2],dt);waitDone(m,dt)
   assert(m:has(case[4]=='pool' and 'water entry confirmed' or case[4]=='floor' and 'ground support confirmed' or 'native landing confirmed'),model..'/'..fps..'\n'..tailLog(m))
   eq(m.clip,case[3]);eq(m.plays,1)
   if case[3]=='turn' or case[3]=='tsuka' or case[3]=='front540' then assert(math.abs(m.heading-180)<1) end
   if case[4]=='floor' then eq(m.impulses,0);eq(m.jumps,0) end
   if case[3]=='flyroll' and decoded[1].roll then m:frames(fps*2,dt);assert(m:has('landing roll confirmed'),fps..tailLog(m));assert(not m:has('ROLL_BRAKE')) end
   if case[3]=='palmdrop' then assert(m.arcWrites>6 and m.y>1.5) elseif case[3]=='flick' then assert(m.arcWrites>5 and m.y< -2.2) elseif case[3]=='flyroll' then eq(m.arcWrites,m.rollArcWrites or 0) else eq(m.arcWrites,0) end;eq(m.poseWrites,0)
   if case[4]=='rail' then assert(m:has('VAULT_TOP') and m.y>m.railY+.9) end
   if case[4]=='pool' then assert(m:has('BOARD_ARM') and m:has('WATER_ENTRY'));eq(m.impulses,1) end
  end end
 end)
end
test('Monkey rejects no barrier, wide box, overhead obstruction and tall fence',function()
 for _,kind in ipairs({'none','wide','ceiling','tall','narrow'}) do
  local m=classic(1,1);m.vy=4.6;if kind~='none' then m.railY=1.6 end;m.railTest=kind
  m:step('NUMPAD3');m:frames(24);eq(m.impulses,0);eq(m.jumps,0);eq(m.plays,0);assert(m:has('VAULT_REJECT'))
 end
end)
test('no water move on flat ground or disabled Splash',function()
 for i=1,2 do local m=classic(2,1)
 if i==2 then pool(m);m.U.settings.splash=false end
 m:step('5');m:frames(30);eq(m.jumps,0);eq(m.impulses,0);eq(m.plays,0) end
end)
test('native springboard once only above deep water, dry/wide/disabled/shallow reject',function()
 for _,kind in ipairs({'ok','shallow','wide','disabled','dry','bad','off'}) do
  local m=classic(2,1);pool(m)
  if kind=='wide' then m.groundFn=function(x,y,z) return y<=.32 and -.9 or -4.2 end
  elseif kind=='shallow' then m.waterHeight=-3.6
  elseif kind=='disabled' then m.U.settings.spring=false
  elseif kind=='off' then m.U.settings.splash=false
  elseif kind=='bad' then m.badWaterOut=true
  elseif kind=='dry' then m.waterHeight=nil end
  m:frames(10);m:step('ADD');m:frames(100)
  eq(m.impulses,kind=='ok' and 1 or 0,kind..tailLog(m))
  if kind=='ok' then assert(m.lastImpulse[3]>m.nativeVz and m:has('BOARD_LAUNCH')) end
 end
end)
if decoded[1].roll then
test('timed C on descent brakes only once, unarmed or disabled never brakes',function()
 for _,fps in ipairs({20,30,60,120}) do for _,kind in ipairs({'timed','unarmed','off','early','blocked','tooFast'}) do
  local m=classic(1,2);m.inAir=true;m.z=kind=='early' and 7 or 1.55;m.vy=4;m.vz=kind=='tooFast' and -14 or -6.2
  if kind=='off' then m.U.settings.rollAssist=false end
  if kind=='blocked' then m:hit({0,1,-.25},{0,-1,0}) end
  if kind~='unarmed' then m:step('C',1/fps) end
  m:frames(2*fps,1/fps)
  if kind=='timed' then assert(m:has('ROLL_BRAKE') and m:has('landing roll confirmed'),fps..tailLog(m));eq(m.impulses,2);assert(m.impactSpeed<5.5)
  else assert(not m:has('ROLL_BRAKE'),kind);if kind=='unarmed' then assert(m.impactSpeed>7) end end
 end end
end)
end

test('running C roll and DualSense Monkey',function()
 local m=classic(1,2);m.railY=1.6;m.vy=4.6;m:press('DPAD_LEFT');waitDone(m);eq(m.clip,'monkey');assert(m:has('native landing confirmed'))
 if decoded[1].roll then local x=classic(1,1);x.vy=4.8;x:step('C');x:frames(90);assert(x:has('landing roll confirmed') and not x:has('ROLL_BRAKE')) end
end)
test('ground support refuses obstruction, turn requires measured heading',function()
 local m=classic(1,2);m:hit({0,0,.4},{0,0,-1});m:step('4');m:frames(30);eq(m.plays,0)
 local x=classic(1,1);x.rejectHeading=true;x:step('X');waitDone(x);assert(not x:has('native landing confirmed'))
end)
test('FRS binding map matches all 48 positions from v2.25 including context-only moves',function()
 local m=classic(2,1)
 local slots={
  ground={'C41#2E3RX','@roll handstand accuracy monkey dash monkeygainer reverse speed turn'},
  freestyle={'1268#EYUIPLHJMN3457','back overbah cork front sideright front540 backfull back720 frog gainerfull gainer inward inside blansh superman flyroll tsuka bomb palmdrop'},
  tricking={'123456','flick doubleback backfull back720 blansh fullback'},
  wallflips={'1234567890#ERT','wallfront wallside wallleg wallgainer rayden palmside palm palmblansh doublewall wallback wallfull wall720 wallroll steep'}}
 local n=0
 for mode,t in pairs(slots) do
  local k=0
  for name in t[2]:gmatch('%S+') do k=k+1;n=n+1;eq(m.profiles[mode][name=='@roll' and name or 'fk_'..name].keyboard,(t[1]:sub(k,k)=='#' and 'NUMPAD3' or t[1]:sub(k,k)),mode..name) end
  eq(k,#t[1])
 end
 eq(n,48)
end)
test('FRS variations stored in menu, no water mode and independent sprint settings',function()
 local m=classic(2,1);m.render();m:step('NUMPAD8');eq(#m.U.menuRows(),5)
 m:step('TAB');m:step('TAB');eq(m.U.tab,3)
 for _,field in ipairs({'frs','splash','spring','rollAssist'}) do
  for i,row in ipairs(m.U.menuRows()) do if row.field==field then m.U.row=i end end
  m:step('RIGHT');m:step();eq(m.U.settings[field],false)
 end
 local x=mock(m.persisted,1,nil,true)
 eq(x.U.settings.frs,false);eq(x.U.settings.splash,false);eq(x.U.settings.spring,false);eq(x.U.settings.rollAssist,false)
 eq(x.profiles.freestyle.fk_superman.keyboard,'4');x.U.layout(true);eq(x.profiles.freestyle.fk_superman.keyboard,'N')
end)
test('read-only FALL_OBS measures HP delta and rejects repeated brakes',function()
 local m=classic(1,1);m.mockHp=120;m.inAir=true;m.z=1.45;m.vy=4;m.vz=-6.2
 m:step('C');m:frames(7);m:step('C');m.mockHp=104;m:frames(85)
 eq(m.impulses,2);assert(m:has('FALL_OBS') and m:has('delta=16'))
end)
local function directMock(model,fps,mode)
 local m=mock(nil,model,nil,true,true)
 assert(m.U.settings.directLaunch and m.U.settings.frs)
 m:simMode();m:enabled()
 m.noNativeTakeoff=true;m.suppressSecondary=true;m.delayedArc=true;m.nativeWallRecoils=true
 m.lockPrimary=fps==20 or fps==60
 for _=1,5 do if m.modeState()==(mode or 2) then break end;m:step('NUMPAD5') end
 return m
end
local function directLog(m)
 local t={}
 for _,line in ipairs(m.logs) do if line:find('RUNVI|E',1,true) or line:find('error',1,true) then t[#t+1]=line end end
 return table.concat(t,'\n')
end
for _,case in ipairs({
 {'X','turn',nil,1},{'E','monkeygainer','rail',1},{'3','reverse','rail',1},{'2','dash','rail',1},{'R','speed','rail',1},
 {'I','frog'},{'H','inward','ledge'},{'J','inside','ledge'},{'5','bomb','pool'},{'6','fullback',nil,3},{'K','droptuck','ledge'},{'O','flash'},
 {'1','back'},{'8','front'},{'L','gainer'},{'N','superman'},{'2','overbah'},{'3','flyroll','run'},
 {'4','tsuka','run'},{'E','front540','run'},{'NUMPAD3','sideright'},{'Z','sideleft'},{'DECIMAL','layout'},{'B','pike'},
 {'NUMPAD3','monkey','rail',1},{'M','blansh','ledge'},{'N','superman','pool'},{'0','doubleback'},
 {'Y','backfull'},{'U','back720','run'},{'6','cork','run'},{'P','gainerfull'},{'1','accuracy',nil,1}
}) do
 test('DIRECT '..case[2]..' '..(case[3] or 'ground')..', 2 rigs x 20/30/60/120',function()
  for model=1,2 do for _,fps in ipairs({60,30,120,20}) do
   local m=directMock(model,fps,case[4]);local dt=1/fps
   if case[3]=='run' then m.vy=5.8
   elseif case[3]=='rail' then m.railY=1.6;m.vy=4.6
   elseif case[3]=='pool' then
    m.waterHeight=-1.8;m.pool=true
    m.groundFn=function(x,y,z) return y<=.32 and math.abs(x)<.5 and -.9 or -4.2 end
   elseif case[3]=='ledge' then m.groundFn=function(x,y,z)return y<-.72 and -3 or -.9 end end
   m:step(case[1],dt);waitDone(m,dt)
   assert(m:has(case[3]=='pool' and 'water entry confirmed' or 'native landing confirmed'),model..'/'..fps..'\n'..directLog(m))
   eq(m.jumps,0);eq(m.clip,case[2]);eq(m.plays,1);eq(m.playOptions.secondary,false);eq(m.poseWrites,0)
   assert(m.arcWrites>7 and m:has('DIRECT_MOVING') and m:has('DIRECT_END') and m:has('PLAY_CONFIRMED'))
   if case[2]=='back' then assert(m.y<-.5) end
   if case[2]=='superman' or case[2]=='gainer' or case[2]=='front' then assert(m.y>.8) end
   if case[3]=='rail' then assert(m.y>m.railY+.9) end
   if case[2]=='flyroll' then m:frames(2*fps,dt);assert(m:has('landing roll confirmed'),fps..directLog(m)) end
  end end
 end)
end
test('DIRECT rejection or missing play confirmation never starts movement',function()
 for i=1,3 do
  local m=directMock(1,60)
  if i==1 then m.animStatus='rejected' elseif i==2 then m.naturalAt=.001 else m.failPhase=true end
  m:step('1');m:frames(60);eq(m.plays,1);eq(m.jumps,0);eq(m.arcWrites,0);eq(m.impulses,0);assert(not m:has('completed verified chain'))
 end
end)
test('DIRECT stop promptly if the engine refuses to move',function()
 for i=1,2 do
  local m=directMock(1,60)
  if i==1 then m.ignoreArc=true else m.failNative='ENTITY::_SET_ENTITY_COORDS_NO_OFFSET_DEFERRED' end
  m:step('1');waitDone(m);eq(m.jumps,0);eq(m.plays,1);assert(m.phase<.46 and not m.playing and m:has('DIRECT_NO_TRAVEL') and not m:has('completed verified chain'),directLog(m))
 end
end)
test('DIRECT preview, explicit physics probe and ordinary jump stay independent',function()
 local m=directMock(1,60);preview(m,'1',1/60)
 local n=directMock(2,60);n.noNativeTakeoff=false;n:step('NUMPAD6');n:step('1');waitDone(n)
 eq(n.plays,0);eq(n.arcWrites,0);eq(n.jumps,1);assert(n:has('PHYSICS_PROBE'))
 local q=directMock(1,60);q:step('ADD');q:frames(15);eq(q.plays,0);eq(q.arcWrites,0);eq(q.jumps,1)
end)
test('DIRECT actual VISE stop mid-flight or cancellation stops all corrections',function()
 for i=1,4 do
  local m=directMock(2,60);m:step('N');m:frames(18)
  local n=m.arcWrites;assert(n>0)
  if i==1 then m.playing=false elseif i==2 then m.ragdoll=true elseif i==3 then m:step('NUMPAD0') else m.modelHash='0xaabb' end
  m:frames(65);eq(m.arcWrites,n);assert(not m:has('completed verified chain'));assert(not m:has('DIRECT_HANDOFF'))
 end
end)
test('DIRECT no blind path when obstacle present, new, or cast unavailable',function()
 for i=1,3 do
  local m=directMock(1,60)
  if i==1 then m:hit({0,0,.42},{0,0,-1}) elseif i==2 then m.badRayId=0 end
  m:step('8')
  if i==3 then m:frames(20);assert(m.arcWrites>0);m.badRayId=0 end
  m:frames(40);assert(not m:has('completed verified chain'))
  if i~=3 then eq(m.plays,0);eq(m.arcWrites,0) else assert(m:has('SWEEP UNAVAILABLE')) end
  eq(m.jumps,0)
 end
end)
test('DIRECT repeated phase advances clock, duplicate frame never writes',function()
 for i=1,2 do
  local m=directMock(1,60);m:step('L');m:frames(15)
  if i==1 then m.manualPhase=true else m.gameFrame=m.ticks end
  local n=m.arcWrites;assert(n>0);m:frames(20);if i==1 then assert(m.arcWrites>n and m:has('animation phase stalled')) else eq(m.arcWrites,n) end
  m:step('NUMPAD0');assert(not m:has('completed verified chain'))
 end
end)
test('DIRECT modifier + R2 on simulated controller launches primary',function()
 local m=directMock(1,60);m:press('R2');eq(m.plays,0);m:press('R2');waitDone(m);eq(m.playOptions.secondary,false);eq(m.clip,'front');eq(m.jumps,0)
 assert(m:has('native landing confirmed'),directLog(m))
end)
test('DIRECT menu switch persists and recovers legacy A/B path',function()
 local m=directMock(1,60);m.render();m:step('NUMPAD8');m:step('TAB');m:step('TAB')
 for i,row in ipairs(m.U.menuRows()) do if row.field=='directLaunch' then m.U.row=i end end
 m:step('RIGHT');m:step();eq(m.U.settings.directLaunch,false)
 local x=mock(m.persisted,1,nil,true,true);eq(x.U.settings.directLaunch,false)
 x:simMode();x:enabled();x:step('1');waitDone(x);eq(x.jumps,1);eq(x.arcWrites,0);eq(x.playOptions.secondary,true)
end)
test('DIRECT two buffered controls survive task release and real simulated contact',function()
 local m=directMock(2,60);m:step('1');m:frames(25);m:step('N');waitDone(m)
 eq(m.plays,2);eq(m.jumps,0);assert(m:has('completed verified chain=2'),directLog(m))
end)
for _,w in ipairs({{'0','wallback'},{'DECIMAL','wallflash'},{'B','wallpike'},
 {'1','wallfront'},{'2','wallside'},{'3','wallleg'},{'4','wallgainer'},{'5','rayden'},{'6','palmside'},{'7','palm'},
 {'8','palmblansh'},{'9','doublewall'},{'NUMPAD3','wallfull'},{'E','wall720'},{'R','wallroll'},{'T','steep'}}) do
 test('DIRECT wall '..w[2]..' 2 rigs x 20/30/60/120',function()
  for model=1,2 do for _,fps in ipairs({60,30,120,20}) do
   local m=directMock(model,fps,5);local dt=1/fps;m.wallY=1.12;m.vy=4.6
   m:step(w[1],dt);waitDone(m,dt)
   assert(m:has('native landing confirmed') and m:has('WALL_PUSH'),model..'/'..fps..'\n'..directLog(m))
   eq(m.jumps,0);eq(m.plays,2);eq(m.clip,w[2]);eq(m.playOptions.secondary,true);assert(m.arcWrites>1);eq(m.wallPostCoords,nil);eq(m.wallPostZero,nil)
  end end
 end)
end
test('DIRECT wall needs measured contact before exit',function()
 for k=1,3 do
  local m=directMock(1,60,5);m.wallY=1.12;m.vy=4.6
  if k==1 then m.noFoot=true elseif k==2 then m.ignoreArc=true else m.wallTest='ceiling' end
  m:step('0');waitDone(m);eq(m.jumps,0);assert(not m:has('WALL_PUSH') and not m:has('completed verified chain'))
 end
end)
test('DIRECT standing supports retain primary playback without travel',function()
 for _,case in ipairs({{1,'4','handstand'}}) do
  for model=1,2 do for _,fps in ipairs({60,30,120,20}) do
   local m=directMock(model,fps,case[1]);local dt=1/fps;m:step(case[2],dt);waitDone(m,dt)
   eq(m.clip,case[3]);eq(m.arcWrites,0);eq(m.jumps,0);eq(m.plays,1);eq(m.playOptions.secondary,false)
   assert(m:has('ground support confirmed'),directLog(m))
  end end
 end
end)
test('DIRECT visibly marks probe and preview even between attempts',function()
 local m=directMock(1,60);m:step('NUMPAD6');m:frames(10);assert(m:hudHas('NO ANIMATION'))
 m:step('NUMPAD4');m:frames(10);assert(m:hudHas('NO TRAVEL'));assert(not m:hudHas('NO ANIMATION'))
end)
test('DIRECT input during clear, missing clip and scene change cannot force a move',function()
 local m=directMock(1,60);m.loaded=false;m:step('1');m:frames(12)
 eq(m.jumps,0);eq(m.plays,0);eq(m.arcWrites,0)
 m.loaded=true;assert(untilCondition(m,function()return m.plays==1 end,10));eq(m.jumps,0);eq(m.arcWrites,0);m.scene=true;m:frames(100);eq(m.arcWrites,0)
end)
test('DIRECT rolls use actual descent after handoff',function()
 for model=1,2 do for _,fps in ipairs({60,30,120,20}) do
  local m=directMock(model,fps);local dt=1/fps;m:step('N',dt)
  assert(untilCondition(m,function()return m.phase>.79 and m.plays>0 end,180,dt))
  m:step('C',dt);m:frames(fps*3,dt)
  assert(m:has('landing roll confirmed'),directLog(m));eq(m.jumps,0)
 end end
end)

for _,case in ipairs({{'6','cork'},{'U','back720'},{'E','front540'},{'3','flyroll'},{'4','tsuka'}}) do
 test('FLOW standing and walking '..case[2]..' on both rigs without run-up',function()
  for rig=1,2 do for _,fps in ipairs({20,30,60,120}) do for _,speed in ipairs({0,1.35}) do
   local m=directMock(rig,fps);local dt=1/fps
   m.fakeAir=true;m.vy=speed
   m:step(case[1],dt);waitDone(m,dt)
   assert(m:has('native landing confirmed') and not m:has('run-up missing') and m:has('ARC_DESCENT'),rig..'/'..fps..directLog(m))
   eq(m.jumps,0);eq(m.clip,case[2]);assert(m.highest<1.05 and m.highest>.42)
   if case[2]=='cork' and speed==0 then assert(m.y>.95 and m.y<1.8,tostring(m.y)) end
  end end end
 end)
end
test('FLOW continuous ballistic time while the animation phase briefly repeats',function()
 for _,fps in ipairs({20,30,60,120}) do
  local dt=1/fps;local m=directMock(1,fps)
  m.vy=5.2;m:step('6',dt)
  assert(untilCondition(m,function()return m.plays==1 and m.phase>.48 end,160,dt))
  local d=m.state().guided
  local t=d.t;local n=m.arcWrites
  m.manualPhase=true;m:step(nil,dt);m:step(nil,dt)
  assert(math.abs(d.t-t-2*dt)<.001 and m.arcWrites==n+2)
  m:step('NUMPAD0')
 end
end)
test('FLOW interruption after movement never continues a deferred chain',function()
 local m=directMock(1,60);m:step('6');m:frames(10);local n=m.arcWrites;assert(n>0)
 m.scene=true;m:frames(70);eq(m.arcWrites,n);assert(not m:has('completed verified chain'))
end)
test('FLOW cork to cork at rest receives next input on contact',function()
 for _,fps in ipairs({20,30,60,120}) do
  local m=directMock(2,fps);local dt=1/fps;m:step('6',dt);m:frames(math.floor(fps*.48),dt)
  m:step('6',dt)
  assert(untilCondition(m,function() return m.plays==2 end,150,dt),directLog(m))
  assert(m.lastLand and m.t-m.lastLand<=dt*2.2+.001,directLog(m))
  waitDone(m,dt);assert(m:has('completed verified chain=2'),directLog(m))
 end
end)
test('FLOW coast forward into real contact without any post-contact pushes',function()
 for _,fps in ipairs({20,30,60,120}) do
  local m=directMock(1,fps);local dt=1/fps;m.vy=5.2;m.held={W=true};m:step('6',dt);waitDone(m,dt)
  assert(m:has('ARC_CONTACT') and m:has('DIRECT_HANDOFF') and m.vy>1.65,directLog(m))
  local n=m.impulses;local a=m.arcWrites;m:frames(18,dt);eq(m.impulses,n);eq(m.arcWrites,a)
 end
end)

test('TRICKING Flick needs real backward movement on both rigs at four tick rates',function()
 for rig=1,2 do for _,fps in ipairs({20,30,60,120}) do
    local m=directMock(rig,fps,3);local dt=1/fps;m:step('1',dt);waitDone(m,dt)
    assert(m:has('FLICK_TRAVEL') and m:has('ground support confirmed') and m.y< -2.2 and m.y> -2.7,rig..'/'..fps..directLog(m))
    eq(m.jumps,0);eq(m.impulses,0);eq(m.z,0)
 end end
end)
test('TRICKING Flick refuses rear obstacle, water, drop or missing movement',function()
 for k=1,5 do
   local m=directMock(1,60,3)
   if k==1 then for i=1,3 do m:clear() end;m:hit({0,-1,0},{0,1,0})
   elseif k==2 then m.groundFn=function(x,y,z)return y< -1 and -2.9 or -.9 end
   elseif k==3 then m.waterHeight=-.35
   elseif k==4 then m.ignoreArc=true
   else m:step('NUMPAD4') end
   m:step('1');m:frames(150)
   assert(not m:has('completed verified chain') and m.y==0,directLog(m))
   if k<4 then eq(m.arcWrites,0);eq(m.plays,0) end
 end
end)
test('TRICKING L1 on GameInput reaches both layers without a jump',function()
 for _,case in ipairs({{2,'SQUARE','back'},{2,'CROSS','front'},{3,'DPAD_LEFT','flick'},{3,'CIRCLE','fullback'}}) do
   local m=directMock(2,60,case[1]);m.connected=true;m.padBackend='gameinput';m.padFamily='generic';m:step()
   m.pad.L1=true;m.padEdges.L1=true;m:step();m:frames(2)
   eq(m.jumps,0);eq(m.plays,0)
   if case[1]==3 then m.pad.R1=true;m.padEdges.R1=true;m:step() end
   m.pad[case[2]]=true;m.padEdges[case[2]]=true;m:step();m:frames(2)
   m.pad={};m:frames(135)
   assert(m:has('MODIFIER_CONFIRMED') and m.clip==case[3] and m:has('completed verified chain'),directLog(m))
   eq(m.jumps,0);eq(m.plays,1)
 end
end)
test('TRICKING L1 shortcut respects settings, edge order and backend',function()
 for i=1,4 do
   local m=directMock(1,30);m.connected=true;m.padBackend=i==1 and 'hid' or 'gameinput';m.U.settings.l1Assist=i~=2;m:step()
   if i==3 then m.pad.SQUARE=true;m.padEdges.SQUARE=true;m:step() end
   m.pad.L1=true;m.padEdges.L1=true;m:step()
   if i==4 then m.pad.L3=true;m.padEdges.L3=true;m:step();eq(m.modeState(),2);m:frames(7);eq(m.modeState(),3)
   elseif i~=3 then m.pad.SQUARE=true;m.padEdges.SQUARE=true;m:step() end
   m:frames(70);eq(m.jumps,0);eq(m.plays,0)
 end
end)
test('TRICKING pool Backflip and Front Flip, low arc, no long freefall',function()
 for rig=1,2 do for _,fps in ipairs({20,30,60,120}) do for _,b in ipairs({'1','8'}) do
   local m=directMock(rig,fps);local dt=1/fps;m.waterHeight=-1.70;m.pool=true
   m.groundFn=function(x,y,z)return math.abs(y)<=.32 and -.9 or -4.2 end
   m:step(b,dt);waitDone(m,dt)
   assert(m:has('WATER_ARC') and m:has('water entry confirmed') and m.highest<.76 and m.highest>.66 and math.abs(m.y)>1.65,rig..'/'..fps..directLog(m))
   eq(m.jumps,0)
 end end end
end)
test('TRICKING standing Flyroll does not lose a shortened last step',function()
 for rig=1,2 do for _,fps in ipairs({20,30,60,120}) do
    local m=directMock(rig,fps);local dt=1/fps;m:step('3',dt);m:frames(3*fps,dt)
    assert(m:has('landing roll confirmed'),rig..'/'..fps..directLog(m))
 end end
end)
test('TRICKING contact flex after release needs two grounded samples, never an air catch',function()
 for rig=1,2 do
  local m=directMock(rig,30,3);local dt=1/30
  m:step('6',dt)
  assert(untilCondition(m,function()return m:has('DIRECT_END') end,75,dt))
  m.inAir=false;m.z=-.15;m.vz=0;m.onFoot=true;m.nextPos=nil
  m:step(nil,dt);assert(not m:has('native landing confirmed'),directLog(m))
  m:frames(3,dt);assert(m:has('CONTACT_FLEX') and m:has('native landing confirmed'),directLog(m))
 end
end)

local function uiStart(off)
 local m=mock(nil,1,nil,true,true)
 if not off then m:enabled() end
 m.render();m:step('NUMPAD8');assert(m.U.open,'menu did not open');return m
end
local function blocked(m)
 assert(#m.U.actions>=80)
 for _,g in ipairs({0,2}) do
  for _,k in ipairs({0x4CF871D0,0x07CE1E61,0x4D8FB4C1,0xF84FA74F}) do assert(m.groups[g][k],'missing action '..k..' group '..g) end
  local n=0;for k in pairs(m.groups[g]) do n=n+1 end
  eq(n,#m.U.actions)
 end
end
test('keyboard and idle no controller, groups 0 and 2 every frame',function()
 local m=uiStart();blocked(m);m:step();blocked(m);m:step('UP');blocked(m);eq(m.U.row,1)
 m:step('8');blocked(m);eq(m.plays,0);eq(m.jumps,0);eq(#m.queue(),0)
 m:step('ESCAPE');blocked(m);m:frames(8);assert(not next(m.blocks));assert(not m.U.open)
end)
test('capture available while RUNVI gameplay disabled',function()
 local m=uiStart(true);blocked(m);m:step('DOWN');blocked(m);m:step('NUMPAD8');blocked(m)
 m:frames(10);assert(not next(m.blocks))
end)
test('held gamepad during close, release guard and no queued trick',function()
 local m=uiStart();m.connected=true;m.pad.DPAD_UP=true;m.padEdges.DPAD_UP=true;m:step();blocked(m);eq(m.U.row,1)
 m.pad.CIRCLE=true;m.padEdges.CIRCLE=true;m:step();assert(not m.U.open);blocked(m);m:frames(14);blocked(m)
 m.pad={};m:frames(8);assert(not next(m.blocks));eq(m.plays,0);eq(m.jumps,0)
end)
test('held keyboard across Escape and bounded recovery',function()
 local m=uiStart();m.held={UP=true};m:step('ESCAPE');m:frames(5,.08);blocked(m)
 m:frames(19,.08);assert(not next(m.blocks))
end)
test('loss of renderer cannot cause invisible capture',function()
 local m=uiStart();m:frames(60);assert(not m.U.open);assert(not next(m.blocks))
end)
test('quick bindings, repeat, page step and tab memory',function()
 local m=uiStart();m:step('SPACE');eq(m.U.tab,2);eq(m.U.row,3);m:step('PAGEDOWN');eq(m.U.row,11)
 m.held={DOWN=true};m:step('DOWN');m:frames(6,.08);assert(m.U.row>12)
 m.held={};local pos=m.U.row;m:step('TAB');eq(m.U.tab,3)
 m.held={SHIFT=true};m:step('TAB');eq(m.U.tab,2);eq(m.U.row,pos)
end)
test('direct keyboard input requires confirmation and permits cancel',function()
 local m=uiStart();m:step('SPACE');m:step('ENTER');local p=m.U.pick;local old=m.profiles[p.profile][p.row].keyboard
 m:step('K');eq(m.U.menuRows()[m.U.row].key,'K');m:step('ESCAPE');eq(m.profiles[p.profile][p.row].keyboard,old)
 m:step('ENTER');m:step('K');m:step('ENTER');m:step();eq(m.profiles[p.profile][p.row].keyboard,'K');blocked(m)
end)
test('DualSense direct button listen, then confirm with Cross',function()
 local m=uiStart();m.connected=true
 local function edge(b) m.padEdges[b]=true;m:step();blocked(m) end
 edge('SQUARE');eq(m.U.tab,2);eq(m.U.device,'pad');edge('CROSS');local p=m.U.pick
 edge('SQUARE');assert(m.U.listen);edge('TRIANGLE');assert(not m.U.listen);eq(m.U.menuRows()[m.U.row].key,'TRIANGLE')
 edge('CROSS');m:step();eq(m.profiles[p.profile][p.row].pad,'TRIANGLE');eq(m.plays,0)
end)
test('reset confirmation can be cancelled without erasing user keys',function()
 local m=uiStart();m:step('SPACE');m.U.row=#m.U.menuRows();m:step('ENTER');assert(m.U.confirmReset)
 m:step('ESCAPE');assert(m.U.open and not m.U.confirmReset);m:step('ENTER');m:step('ENTER');assert(not m.U.confirmReset)
end)
test('frame guard also when gameplay chord suppression is off',function()
 local m=uiStart();m.U.tab=4
 for i,r in ipairs(m.U.menuRows()) do if r.field=='suppress' then m.U.row=i end end
 m:step('ENTER');m:step();eq(m.U.menuRows()[m.U.row].value,'OFF');m:step('UP');blocked(m)
end)
test('GameInput L1 and both stick buttons, analog page step and no held retrigger',function()
 local m=mock();m:enabled();m.render();m.connected=true;m.padBackend='gameinput';m:step()
 m.pad.L1=true;m.pad.L3=true;m.pad.R3=true;m.padEdges.R3=true;m:step();assert(m.U.open);blocked(m)
 m.pad={};m.padEdges.SQUARE=true;m:step();eq(m.U.tab,2)
 m.padAxes.RT=.81;m:step();eq(m.U.row,11);m:frames(4);eq(m.U.row,11)
 m.padEdges.CIRCLE=true;m:step();m:frames(8);blocked(m)
 m.padAxes.RT=0;m:frames(6);assert(not next(m.blocks));eq(m.jumps,0);eq(m.plays,0)
end)
test('native error visible once, recovery and closing still work',function()
 local m=uiStart();m.failNative='PAD::DISABLE_CONTROL_ACTION';m:step();assert(m.U.lockWarn and m:has('UI_INPUT_FAIL'))
 assert(m:hudHas('Input capture incomplete'));m.failNative=nil;m:step();blocked(m);assert(not m.U.lockWarn)
 m:step('ESCAPE');m:frames(8);assert(not next(m.blocks))
end)
test('remap warns about collision before swapping',function()
 local m=uiStart();m:step('SPACE');m:step('ENTER');m:step('1')
 assert(m:hudHas('Swap with Backflip'));m:step('ESCAPE');assert(not m.U.pick)
end)
test('all menu rows render for each active profile with both devices',function()
 local m=uiStart()
 for _,id in ipairs({1,2,3,5,6}) do
  m.U.profile=id
  for _,device in ipairs({'keyboard','pad'}) do
   m.U.device=device;m.U.padUI=device=='pad'
   for tab=1,4 do
    m.U.tab=tab
    for j,r in ipairs(m.U.menuRows()) do
     m.U.row=j;m.hudTexts={};m.render();assert(not m.U.drawError,m.U.drawError);assert(#m.hudTexts>=10)
    end
   end
  end
 end
end)
test('normal action resumes after release and raw pad cannot replay a trigger',function()
 local m=uiStart();m.connected=true;m.pad.SHARE=true;m.padAxes.RT=.9;m:step()
 m:step('ESCAPE');m:frames(12);blocked(m);eq(m.plays,0)
 m.padAxes.RT=0;m.pad.SHARE=nil;m:frames(10);eq(m.plays,0);assert(not next(m.blocks))
 m:simMode();selected(m,'8');eq(m.plays,1)
end)
test('open and close by shortcut while waiting for DualSense input',function()
 local m=uiStart();m.connected=true;m.padEdges.SQUARE=true;m:step();m:step('ENTER');m:step('SPACE');assert(m.U.listen)
 m:step('NUMPAD8');blocked(m);assert(not m.U.open and not m.U.listen);m:frames(10);assert(not next(m.blocks))
end)
test('long button listen timeout and unplug keep keyboard usable',function()
 local m=uiStart();m.connected=true;m.padEdges.SQUARE=true;m:step();m:step('ENTER');m:step('SPACE')
 for j=1,55 do if j%12==0 then m.render() end;m:step(nil,.1);blocked(m) end
 assert(not m.U.listen and m.U.pick);m:step('SPACE');m.connected=false;m:step();assert(not m.U.listen)
 m:step('ESCAPE');m:step('ESCAPE');assert(not m.U.open)
end)

local function testPad345(mode)
 local m=directMock(1,60,mode);m.connected=true;m.padBackend='gameinput';m:step();m.render();return m
end
local function down345(m,k) m.pad[k]=true;m.padEdges[k]=true;m:step(nil,1/60) end
test('345 both orders of staggered stick clicks with either modifier',function()
 for _,mod in ipairs({'SHARE','L1'}) do for _,first in ipairs({'L3','R3'}) do for _,lag in ipairs({1,3,5}) do
  local m=testPad345();m.pad[mod]=true;down345(m,first);m:frames(lag-1,1/60);down345(m,first=='L3' and 'R3' or 'L3')
  assert(m.U.open and not m:has('manual cancel'));eq(m.modeState(),2);m.pad={};m:step('ESCAPE');m:frames(12);eq(m.modeState(),2)
 end end end
end)
test('345 single clicks fire once on release or timeout, never on disconnect',function()
 for _,key in ipairs({'L3','R3'}) do for j=1,3 do
  local m=testPad345();m.pad.SHARE=true;down345(m,key)
  eq(m.modeState(),2);assert(not m:has('manual cancel'))
  if j==1 then m.pad={} elseif j==2 then m.connected=false end
  m:frames(12)
  eq(m.modeState(),(j~=2 and key=='L3') and 3 or 2)
  eq(m:has('manual cancel'),j~=2 and key=='R3')
 end end
end)
test('345 new buttons after menu dismissal do not extend exit lock',function()
 for _,key in ipairs({'L1','CROSS','UP','SHARE','OPTIONS'}) do
  local m=testPad345();m:step('NUMPAD8');m:step('ESCAPE');m.pad[key]=true;m.held={[key]=true}
  m:frames(7);assert(not m.U.locking and not m.groups[0][0x4CF871D0])
  if key=='L1' then down345(m,'CROSS');m.pad={};m:frames(85);eq(m.plays,1) end
 end
end)
test('345 reserved create leaves capture, circle goes back',function()
 local m=testPad345();m:step('NUMPAD8');m:step('SPACE');m:step('RIGHT');m:step('ENTER');m:step('SPACE')
 down345(m,'SHARE');assert(not m.U.listen and m.U.pick);m.pad={};down345(m,'CIRCLE');assert(not m.U.pick and m.U.open)
end)
test('345 suppress both pause actions for explicitly remapped Options',function()
 local m=testPad345();m:step('NUMPAD8');m:step('SPACE');m:step('RIGHT');m:step('ENTER');m:step('SPACE')
 down345(m,'OPTIONS');m.pad.OPTIONS=nil;m:step('ENTER');m:step('ESCAPE');m:frames(8)
 m.pad.L1=true;down345(m,'OPTIONS')
 for _,g in ipairs({0,2}) do assert(m.groups[g][0xD82E0BD2] and m.groups[g][0x4A903C11]) end
end)
test('345 digital trigger with a noisy analog rest can fire exactly once',function()
 local m=testPad345();m.padAxes.RT=.04;m.pad.SHARE=true;down345(m,'R2');m:frames(100);eq(m.plays,1);assert(m:has('TRIGGER_EDGE'))
end)
test('345 gameplay resumes after extension activity',function()
 local m=testPad345();m:extClick('Open RUNVI settings');m:frames(10);m:step('8');m:frames(90);eq(m.plays,1)
end)
test('345 system picker never accepts a reserved trick key',function()
 local m=testPad345();m:step('NUMPAD8');m:step('TAB');m:step('TAB');m:step('TAB');m:step('ENTER')
 assert(m.U.pick and m.U.pick.device=='sys')
 for _,r in ipairs(m.U.menuRows()) do assert(r.key~='8') end
end)
test('345 expired combo gives full points on next precision jump',function()
 local m=testPad345(1);m:step('1');m:frames(90);eq(m.U.award,110);m:frames(400);m:step('1');m:frames(90);eq(m.U.award,110)
end)
test('345 Accuracy, Superman, Front and Side have a loaded launch and release on both rigs',function()
 for i=1,2 do for _,c in ipairs({{'1',1},{'N',2},{'8',2},{'Z',2}}) do
  for _,fps in ipairs({20,30,60,120}) do
   local m=directMock(i,fps,c[2]);local dt=1/fps;m:step(c[1],dt)
   assert(untilCondition(m,function()return m.state() and m.state().guided end,60,dt))
   local a=m.state();assert(a.guided.delay>=.067)
   waitDone(m,dt);assert(m:has('PLANT') and m:has('native landing confirmed') and a.recovered and not m:has('ARC_POSE_LATE'),directLog(m))
  end
 end end
end)
test('Accuracy spam cannot queue another precision jump while active or releasing',function()
 for model=1,2 do for _,fps in ipairs({20,30,60,120}) do
  local dt=1/fps;local m=directMock(model,fps,1)
  m:step('1',dt);assert(m.state() and m.state().clip=='fk_accuracy')
  for _=1,6 do m:step('1',dt);eq(#m.queue(),0) end
  waitDone(m,dt);m:frames(fps*2,dt)
  eq(m.plays,1);eq(#m.queue(),0);assert(m:has('ACCURACY_REPEAT') and m:has('native landing confirmed'),directLog(m))
  m:step('1',dt);waitDone(m,dt);eq(m.plays,2)
 end end
end)
test('Accuracy named release pending discards repeated jump but preserves distinct buffered trick',function()
 local m=directMock(1,60,1);m:step('1');m:frames(5);assert(m.playing)
 m.delayStop=true;m:step('NUMPAD0');assert(m.fk.post and m.fk.post.pending and not m.state())
 m:step('1');eq(#m.queue(),0)
 m:step('Z');eq(#m.queue(),1);eq(m.queue()[1].tr.clip,'fk_front')
 m:step('1');eq(#m.queue(),1);assert(m:has('ACCURACY_REPEAT'))
 m.delayStop=false;m.playing=false
end)
test('Accuracy loading retries retain one intent and never extend queue with duplicate taps',function()
 local m=directMock(1,60,1);m.loaded=false
 m:step('1');eq(#m.queue(),1);local ttl=m.queue()[1].left
 for _=1,7 do m:step('1');eq(#m.queue(),1) end
 assert(m.queue()[1].left<ttl and m:has('ACCURACY_REPEAT'))
 m.loaded=true;waitDone(m);m:frames(100)
 eq(m.plays,1);eq(#m.queue(),0)
end)
test('Accuracy cannot start as an unsupported air trick and has a lower flat arc',function()
 for model=1,2 do for _,fps in ipairs({20,30,60,120}) do
  local dt=1/fps;local q=directMock(model,fps,1)
  q.inAir=true;q.vy=2;q.vz=-.4;q.z=1.0;q:step('1',dt);q:frames(fps*2,dt)
  eq(q.plays,0);eq(q.arcWrites,0);eq(q.jumps,0);assert(q:has('ACCURACY / NEED GROUND CONTACT'))
  local m=directMock(model,fps,1);m:step('1',dt)
  assert(untilCondition(m,function()return m.state() and m.state().guided end,60,dt))
  local a=m.state();eq(a.plan.v.z,3.05)
  waitDone(m,dt);assert(m:has('native landing confirmed') and a.peak<.5,directLog(m));eq(m.jumps,0)
 end end
end)
test('345 continuing to hold W when the menu closes never stalls steering or a new trick',function()
 local m=testPad345();m.held={W=true};m:step('NUMPAD8');m:step('ESCAPE');m:frames(5)
 assert(not m.U.locking);m:step('8');m:frames(90);eq(m.plays,1)
end)
test('345 preserve selected mode on Home re-enable',function()
 local m=testPad345(1);m:step('HOME');m:step();m:step('HOME');eq(m.modeState(),1)
end)

test('346 rejects flat, missing, narrow and high lip without animation',function()
 for _,g in ipairs({-.9,-1.6,-7.1,'hole','side'}) do
  local m=directMock(1,60,2)
  m.groundFn=function(x,y)
   if y<.4 then return -.9 end
   if g=='hole' then return nil end
   if g=='side' then return x<0 and -3.2 or -.9 end
   return g
  end
  m:step('7');m:frames(45);eq(m.plays,0);eq(m.arcWrites,0);eq(m.jumps,0)
 end
end)
test('346 lip moves forward and down across both rigs',function()
 for model=1,2 do for _,fps in ipairs({20,30,60,120}) do
  local dt=1/fps;local m=directMock(model,fps,2)
  m.groundFn=function(x,y,z) return y>.4 and -3.5 or -.9 end
  m:step('7',dt);waitDone(m,dt)
  assert(m:has('native landing confirmed') and m.y>1.6 and m.z< -2,model..' '..fps..directLog(m))
 end end
end)
test('346 RoundAt forward turn and plant on both rigs',function()
 for model=1,2 do for _,fps in ipairs({20,30,60,120}) do
  local dt=1/fps;local m=directMock(model,fps,3);m:step('T',dt);waitDone(m,dt)
  assert(m:has('ground support confirmed') and m.y>2.1 and math.abs(m.heading-180)<1,model..' '..fps..directLog(m))
 end end
end)
test('346 Flick spam allows Double Backflip and skips neutral rest',function()
 for model=1,2 do for _,fps in ipairs({20,30,60,120}) do
  local dt=1/fps;local m=directMock(model,fps,3)
  m:step('1',dt)
  for _,key in ipairs({'1','1','1','1','2','2'}) do m:step(nil,dt);m:step(key,dt) end
  m:frames(fps*4,dt)
  assert(m.plays==3 and m.clip=='doubleback' and m:has('LINK_PLANT') and not m:has('QUEUE_FULL') and m:has('native landing confirmed'),model..' '..fps..directLog(m))
 end end
end)
test('346 RoundAt Flick Flick Double Backflip backward roll',function()
 for model=1,2 do for _,fps in ipairs({60,30,20,120}) do
  local dt=1/fps;local m=directMock(model,fps,3)
  m:step('T',dt)
  for _,key in ipairs({'1','1','2'}) do m:frames(2,dt);m:step(key,dt) end
  assert(untilCondition(m,function()local a=m.state();return a and a.clip=='fk_doubleback' and a.descending and a.flightVerified end,5*fps,dt),directLog(m))
  m:step('C',dt);m:frames(fps*3,dt)
  local c={};for _,e in ipairs(m.events) do if e.kind=='play' then c[#c+1]=e.clip end end
  assert(table.concat(c,',')=='roundat,flick,flick,doubleback,backroll' and m:has('landing roll confirmed'),model..' '..fps..directLog(m))
 end end
end)
test('346 bomb is folded at entry',function()
 for model=1,2 do for _,fps in ipairs({60,30,20,120}) do
  local dt=1/fps;local m=directMock(model,fps,2);pool(m);m:step('5',dt)
  waitDone(m,dt);assert(m:has('SPLASH_TUCK') and m:has('water entry confirmed') and m.phase<.92,directLog(m))
 end end
end)
test('346 DualSense GameInput roundat to flick to double to backroll',function()
 for model=1,2 do
  local m=directMock(model,60,3);m.connected=true;m.padBackend='gameinput';m.padFamily='generic';m:step()
  down345(m,'L1');down345(m,'R1');down345(m,'DPAD_RIGHT');m.pad.DPAD_RIGHT=nil;m:frames(4)
  down345(m,'DPAD_LEFT');m.pad.DPAD_LEFT=nil;m:frames(4)
  down345(m,'DPAD_LEFT');m.pad.DPAD_LEFT=nil;m:frames(4)
  down345(m,'CROSS');m.pad.CROSS=nil;m.pad.R1=nil
  assert(untilCondition(m,function()local a=m.state();return a and a.clip=='fk_doubleback' and a.descending and a.flightVerified end,300,1/60),directLog(m))
  down345(m,'DPAD_DOWN');m.pad={};m:frames(180)
  local c={};for _,e in ipairs(m.events) do if e.kind=='play' then c[#c+1]=e.clip end end
  assert(table.concat(c,',')=='roundat,flick,flick,doubleback,backroll' and m:has('landing roll confirmed') and m.jumps==0,directLog(m))
 end
end)
test('346 loss of lip on recheck aborts before travel',function()
 local m=directMock(1,60,2)
 m.groundFn=function(x,y) return y>.38 and -3.5 or -.9 end
 m:step('7');m.groundFn=function()return -.9 end
 m:frames(50);assert(m.plays==0 and m.arcWrites==0,directLog(m))
end)
test('346 side flip water short arc, no stalled position past launch',function()
 for model=1,2 do for _,fps in ipairs({20,30,60,120}) do
  local dt=1/fps;local m=directMock(model,fps,2)
  m.waterHeight=-1.62;m.pool=true;m.vy=4.7
  m.groundFn=function(x,y) return y>.78 and -4.6 or -.9 end
  m:step('Z',dt)
  local z=m.z;local repeats=0;local count=0;local hi=0
  for j=1,math.ceil(fps*2.5) do
   m:step(nil,dt)
   if m.state() and m.state().guided and m.state().guided.n>3 and not m.state().guided.ended then
    count=count+1;if math.abs(z-m.z)<.000002 then repeats=repeats+1 else repeats=0 end
    hi=math.max(hi,repeats)
   end
   z=m.z
  end
  assert(m:has('WATER_ARC') and m:has('water entry confirmed') and count>7 and hi<3,model..' '..fps..' '..hi..directLog(m))
 end end
end)
test('346 verified release at early native end over flat ground',function()
 for model=1,2 do for _,fps in ipairs({20,30,60,120}) do
  local dt=1/fps;local m=directMock(model,fps,2);m.naturalAt=.893
  m:step('6',dt);waitDone(m,dt)
  assert(m:has('native landing confirmed') and not m:has('animation lost before recovery'),directLog(m))
 end end
end)
test('forward primary roll travels on the observed phase even when native friction prevents locomotion',function()
 for model=1,2 do for _,fps in ipairs({20,30,60,120}) do
  local m=directMock(model,fps,1);local dt=1/fps;m.suppressImpulse=true;m.vy=3.7
  m:step('C',dt)
  if m.state() then m.vy=0 end
  m:frames(fps*2,dt)
  assert(m:has('ROLL_PRIMARY') and not m:has('ROLL_ASSIST') and m:has('landing roll confirmed'),model..'/'..fps..directLog(m));assert(m.rollArcWrites and m.rollArcWrites>3);assert(m.rollMaxStep<=.251);eq(m.jumps,0);eq(m.poseWrites,0)
 end end
end)


test('forward primary roll requires measured dry flat travel, rejects ignored and rejected motion',function()
 for model=1,2 do for _,failure in ipairs({'ignored','rejected','wet','uneven','new obstacle'}) do
  local fps=60;local dt=1/fps;local m=directMock(model,fps,1);m.vy=3.7
  m:step('C',dt);assert(untilCondition(m,function()return m.plays>=1 end,60,dt))
  eq(m.clip,'roll');eq(m.playOptions.secondary,false);eq(m.playOptions.movable,false)
  if failure=='ignored' then m.ignoreArc=true
  elseif failure=='rejected' then m.failNative='ENTITY::_SET_ENTITY_COORDS_NO_OFFSET_DEFERRED'
  elseif failure=='wet' then m.waterHeight=.0
  elseif failure=='uneven' then m.groundFn=function(x,y,z)return y>m.y+.01 and -1.3 or -.9 end
  else
   assert(untilCondition(m,function()local a=m.state();return a and a.rollRay~=nil end,60,dt))
   local x,y=m.x,m.y;m:hit({x,y+.2,-.27},{0,-1,0})
  end
  waitDone(m,dt);assert(not m:has('landing roll confirmed'),failure..' '..directLog(m))
  eq(m.jumps,0);eq(m.poseWrites,0);assert((m.rollMaxStep or 0)<=.251)
  local last=m.rollArcWrites or 0;m:frames(20,dt);eq(m.rollArcWrites or 0,last)
 end end
end)
test('forward primary roll duplicate native phase does not accumulate travel',function()
 local m=directMock(1,60,1);local dt=1/60;m.vy=4
 m:step('C',dt);assert(untilCondition(m,function()return m.plays>=1 end,60,dt))
 m.manualPhase=true;m.phase=.32;m:frames(4,dt)
 local n=m.rollArcWrites or 0;assert(n>0);m:frames(5,dt);eq(m.rollArcWrites or 0,n)
end)

test('350 bridge two missing flags only with measured phase advance',function()
 for model=1,2 do
  local m=directMock(model,60,2)
  local silent=0
  for i=1,120 do
   local a=m.state()
   m.silent=a and a.guided and m.phase>.33 and silent<2
   local old=m.arcWrites
   m:step(i==1 and '1' or nil,1/60)
   if m.silent then silent=silent+1;eq(m.arcWrites,old+1) end
   if i>10 and not m.state() then break end
  end
  eq(silent,2);assert(m:has('PHASE_BRIDGE') and m:has('native landing confirmed'))
 end
end)
test('350 no guessed movement after task and phase both disappear',function()
 local m=directMock(1,60,2);m:step('1',1/60)
 for i=1,45 do local a=m.state();if a and a.guided and m.phase>.33 then break end;m:step(nil,1/60) end
 local n=m.arcWrites;assert(n>1);m.silent=true;m.failPhase=true;m:frames(5,1/60)
 eq(m.arcWrites,n);assert(not m:has('PHASE_BRIDGE') and not m:has('native landing confirmed'))
end)
test('350 exact board hash and dry water protection',function()
 local m=directMock(1,60,2);local p={x=0,y=0,z=0};local f={x=0,y=1,z=0}
 assert(not m.fk.boardModel(p));m.boardModel='0x1234567812345679';assert(not m.fk.boardModel(p))
 m.boardModel='0x1234567812345678';assert(m.fk.boardModel(p));assert(not m.fk.board(p,f,-.9))
 pool(m);local hit,verified=m.fk.board(p,f,-.9);assert(hit and verified)
end)
test('350 no vault credit for high or single hand on a two-handed plant',function()
 local m=directMock(1,60,1)
 local a={tr={clip='fk_monkey'},railPoint={x=0,y=1.6,z=0},top=.05,rig={right={x=1,y=0,z=0},f={x=0,y=1,z=0}}}
 local pts={[5]={x=.2,y=1.66,z=.35},[8]={x=-.2,y=1.68,z=.12}}
 m.fk.checkCatch(a,.40,pts);assert(not a.vaultSeen);pts[5].z=.1
 m.fk.checkCatch(a,.63,pts);assert(not a.vaultSeen)
 m.fk.checkCatch(a,.40,pts);assert(a.vaultSeen)
end)
test('350 diagnostic candidates do not play animations',function()
 local m=directMock(1,60,2);m:step('PAGEUP');m:frames(130,1/60)
 eq(m.lookups,#m.fk.referenceLabels);eq(m.plays,0);assert(m:has('DICT_PROBE'))
end)
test('351 language change persists, invalidates display cache',function()
 local m=uiStart();m:step('TAB');m:step('TAB');local u=m.U
 local rows=u.menuRows();assert(rows==u.menuRows());eq(u.len('МОВА'),4)
 for i,r in ipairs(rows) do if r.field=='uk' then u.row=i end end
 m:step('ENTER');m:step();assert(u.settings.uk and rows~=u.menuRows());assert(m:hudHas('ВИГЛЯД'))
 assert(m.persisted.display.uk);m:step('DOWN');m:step('ENTER');assert(not u.settings.motion)
end)
test('351 GameInput hints track modifier and R1',function()
 local m=uiStart();m.connected=true;m.padBackend='gameinput';m:step()
 local u=m.U;eq(u.chord('R1+CROSS',true),'L1 + R1 + Cross');assert(u.chord('L1',true)~='L1 + L1')
 m.connected=false;m:step();assert(u.chord('CROSS',true)~='L1 + Cross');eq(u.chord('',true),'Unbound')
end)
test('351 scrub all preview samples on both rigs without gameplay',function()
 local m=uiStart();local u=m.U;local n=0;local strokes=0
 local function stroke(x,y,a,b,_,w)
  assert(x>=0 and x<=450 and a>=0 and a<=450 and y>=0 and y<=240 and b>=0 and b<=240 and w>0)
  strokes=strokes+1
 end
 local function nop()end
 m.ui.draw_line=nop
 for k,f in pairs(u.film) do
  n=n+1;eq(#f[7],26*72,k);assert(f[6]>0 and f[7]:match('^%x+$'))
  m.fk.activeModel=k:sub(1,1)=='1' and 'fbf1dae41545b75d' or '6b13b6b43f959856'
  local r={move={clip='fk_'..k:sub(3)}}
  for i=0,51 do u.filmAge=i/50*1.24*f[6];assert(u.posePanel(r,0,0,450,{1,1,1},nop,stroke,nop,nop)) end
 end
 eq(n,112);assert(strokes>=n*52*12);eq(m.plays,0);eq(m.jumps,0);eq(#m.queue(),0)
end)
test('351 animation progress, pause, no-line fallback and device change',function()
 local m=uiStart();local u=m.U;local n=0;local sum=0
 m.ui.draw_line=function(x,y,a,b) n=n+1;sum=sum+x+y+a+b;return true end
 m.ui.draw_rect_gradient=function()return false end
 m:step('SPACE');m.render();assert(n>12 and not u.drawError);local s=sum;sum=0;m:frames(8);m.render();assert(s~=sum)
 u.settings.motion=false;sum=0;m.render();s=sum;sum=0;m:frames(8);m.render();eq(sum,s)
 m.ui.draw_line=nil;m.render();assert(not u.drawError);eq(m.plays,0);eq(m.jumps,0);blocked(m)
end)
test('351 bilingual menu scroll, picker and narrow screens',function()
 local m=uiStart();local u=m.U
 for _,uk in ipairs({true,false}) do
  u.settings.uk=uk
  for _,wh in ipairs({{1280,720},{1024,768},{2560,1080}}) do
   m.ui.viewport_size=function()return wh[1],wh[2] end
   for t=1,4 do u.tab=t;for i,r in ipairs(u.menuRows()) do u.row=i;m.render();assert(not u.drawError,u.drawError) end end
  end
 end
 u.tab=4;u.row=1;m:step('ENTER');assert(u.pick);local rows=u.menuRows();assert(rows==u.menuRows())
 m:step('DOWN');assert(u.menuRows()==rows);m:step('ESCAPE');assert(not u.pick and u.menuRows()~=rows)
end)
test('351 explicit false heading result cancels turn',function()
 local m=directMock(1,60,3);m.rejectNative='ENTITY::SET_ENTITY_HEADING';m:step('T');m:frames(130,1/60)
 assert(m:has('heading change rejected'));assert(not m.state())
end)

local function lgRects(m)
 local n=0;local orig=m.ui.draw_rect
 m.ui.draw_rect=function(x,y,w,h,r,g,b,a,rad)
  assert(w>0 and h>0 and a>0 and a<=1 and x==x and y==y)
  n=n+1;return orig(x,y,w,h,r,g,b,a,rad)
 end
 return function()return n end
end
test('LG01 enabled compact HUD persists across menu grace and intentional hide',function()
 local m=uiStart();local u=m.U;local count=lgRects(m)
 m:step('ESCAPE');assert(not u.open)
 for _,k in ipairs({'logo','mode','trick','combo','next'}) do u.settings[k]=false end
 for i=1,180 do
  m:step(nil,.016);local n=count();m.render();assert(count()>n,'visible HUD blanked')
 end
 eq(u.hudLastState,'anchor')
 u.settings.overlay=false;local n=count();m.render();eq(count(),n);eq(u.hudLastState,'hidden')
 m:step('NUMPAD8');assert(u.open);n=count();m.render();assert(count()>n)
 m:step('ESCAPE');u.settings.overlay=true;m:step('HOME');m:step();n=count();m.render();eq(count(),n)
end)
test('LG02 transient draw error contained, fallback and recovery recorded',function()
 local m=mock();m:enabled();local u=m.U
 local orig=u.hudDraw;u.hudDraw=function() error('fixture draw fault')end
 local n=lgRects(m);local before=n();m.render();assert(n()>before)
 eq(u.hudLastState,'error');eq(u.hudErrors,1);eq(u.hudFallbacks,1);assert(u.drawError)
 u.hudDraw=orig;m.render();eq(u.hudLastState,'hud');assert(u.drawError==nil);eq(u.hudFallbacks,1)
end)
test('LG03 diagnostics bounded by tick time, not callbacks or state churn',function()
 for _,rate in ipairs({1,2,4}) do
  local m=mock();m:enabled();local u=m.U
  local function count()local n=0;for _,l in ipairs(m.logs) do if l:find('UI_GLASS',1,true) then n=n+1 end end;return n end
  m.render();eq(count(),1)
  for i=1,299 do
   m:step(nil,1/60)
   for j=1,rate do
    u.settings.logo=(j%2)==0;u.settings.mode=false;u.settings.trick=false;u.settings.combo=false;u.settings.next=false
    m.render()
   end
  end
  eq(count(),1)
  m:step(nil,1/60);m:step(nil,1/60);m.render();eq(count(),2)
  for i=1,250 do m.render() end
  eq(count(),2)
 end
end)
test('LG04 all five HUD positions produce finite positive geometry',function()
 local m=mock();m:enabled();local u=m.U
 local count=lgRects(m)
 for _,v in ipairs({{1024,768},{1920,1080},{2560,1080}}) do
  m.ui.viewport_size=function()return v[1],v[2] end
  for i=1,5 do
   u.settings.position=i;local old=count();m.render();assert(count()>old);assert(not u.drawError,u.drawError)
  end
 end
end)
test('LG05 home mode preview never launches character animation',function()
 local m=uiStart();local u=m.U;local strokes=0
 m.ui.draw_line=function()strokes=strokes+1 end
 for i=1,5 do
  u.row=i;local old=strokes;m.render();assert(strokes>old)
  assert(not u.drawError);eq(m.plays,0);eq(m.jumps,0)
 end
end)


test('LG06 no full-screen background or scene image, text sprites have fallback',function()
 local m=uiStart();local u=m.U;local count=0;local walls=0;local pics=0
 local old=m.ui.draw_rect
 m.ui.draw_rect=function(x,y,w,h,...) if x<=0 and y<=0 and w>=1920 and h>=1080 then walls=walls+1 end;return old(x,y,w,h,...) end
 m.ui.draw_image=function(path,x,y,w,h)
  if path:find('runvi/scene',1,true) then pics=pics+1 end
  if path:find('runvi/type/label_',1,true) then count=count+1;assert(w>0 and h>0);return true end
  return true
 end
 for t=1,4 do u.tab=t;u.row=1;m.render();assert(not u.drawError) end
 eq(walls,0);eq(pics,0);assert(count>12)
 m.ui.draw_image=function(path) if path:find('runvi/type/label_',1,true) then return false end return true end
 u.tab=1;assert(m:hudHas('TRICKING'));assert(not u.drawError)
end)



test('LG07 six mocap lab clips on both rigs, stationary only',function()
 for model=1,2 do
  for _,case in ipairs({{'8','mocap_front',2},{'1','mocap_back',2},{'Z','mocap_side',2},{'NUMPAD3','mocap_vault',1},{'T','mocap_roundat',3},{'R','mocap_speed',1}}) do
   local m=mock(nil,model,nil,true,true);m:simMode();m:enabled();m.U.settings.mocapLab=true
   for i=1,6 do if m.modeState()==case[3] then break end;m:step('NUMPAD5');m:step() end
   eq(m.modeState(),case[3]);m:step('NUMPAD4');m:step(case[1])
   assert(m.playDict and m.playDict:find(case[2],1,true),case[2]);eq(m.clip,case[2]);eq(m.playOptions.secondary,false)
   eq(m.jumps,0);eq(m.impulses,0);eq(m.arcWrites,0);eq(m.poseWrites,0)
  end
  local a=mock(nil,model,nil,true,true);a:simMode();a:enabled();a.U.settings.mocapLab=true
  a:step('8');for i=1,200 do if a.plays>0 then break end;a:step() end
  assert(a.plays>0 and not a.playDict:find('mocap',1,true));eq(a.clip,'front')
 end
end)
test('LG08 compact layout: all tabs, both languages, three aspect ratios, keyboard and pad',function()
 local m=uiStart();local u=m.U;local vw,vh=1920,1080;local n=0
 m.ui.viewport_size=function()return vw,vh end
 local function good(x,y,w,h)
  assert(x==x and y==y and w>0 and h>0)
  assert(x>=-1 and y>=-1 and x+w<=vw+1 and y+h<=vh+1,'overflow '..x..','..y..','..w..','..h..' @ '..vw..'x'..vh)
  n=n+1
 end
 m.ui.draw_rect=function(x,y,w,h,r,g,b,a,rad) good(x,y,w,h);assert(a>0 and a<=1) end
 m.ui.draw_image=function(path,x,y,w,h) good(x,y,w,h);assert(not path:find('scene',1,true));return true end
 m.ui.draw_rect_gradient=function(x,y,w,h,...) good(x,y,w,h);return true end
 m.ui.draw_text_px=function(x,y,s,size) assert(x>=0 and x<=vw and y>=0 and y+size<=vh+1 and size>0);return true end
 m.ui.draw_line=function(x,y,a,b,...) assert(x>=0 and x<=vw and a>=0 and a<=vw and y>=0 and y<=vh and b>=0 and b<=vh) end
 for _,v in ipairs({{1280,720},{1920,1080},{2560,1080},{1024,768}}) do
  vw,vh=v[1],v[2]
  for _,uk in ipairs({false,true}) do
   u.settings.uk=uk
   for _,pad in ipairs({false,true}) do
    u.padUI=pad;u.device=pad and 'pad' or 'keyboard'
    for t=1,4 do
     u.tab=t;local rows=u.menuRows()
     for _,k in ipairs({1,math.max(1,math.floor(#rows/2)),#rows}) do
      u.row=k;local old=n;m.render();assert(n>old);assert(not u.drawError,u.drawError)
     end
    end
   end
  end
 end
end)
test('LG09 compact HUD geometry, all positions and scales including full score and trick data',function()
 local m=mock();m:enabled();local u=m.U;local vw,vh=1920,1080
 m.ui.draw_rect=function(x,y,w,h,...) assert(w>0 and h>0 and x>=0 and y>=0 and x+w<=vw+1 and y+h<=vh+1) end
 m.ui.draw_image=function(path,x,y,w,h) assert(path=='runvi/logo.png' and x>=0 and y>=0 and x+w<=vw and y+h<=vh);return true end
 m.ui.draw_text_px=function(x,y,txt,size,...) assert(x>=0 and y>=0 and x<=vw and y+size<=vh+1);return true end
 for _,v in ipairs({{1280,720},{1920,1080},{2560,1080},{1024,768}}) do
  vw,vh=v[1],v[2]
  for _,scale in ipairs({60,100,160}) do
   u.settings.scale=scale
   for pos=1,5 do
    u.settings.position=pos
    assert(u.hudDraw(vw,vh,{mode='FREERUNNING',title='Front Flip',score=8652,combo=7,comboTime=2,award=600,next='Gainer',state='',active=true,phase=.62}))
   end
  end
 end
end)
test('LG10 Floating Glass textures cover only intended panels; centre remains unobstructed and fallback works',function()
 local m=uiStart();local u=m.U;local lensCount=0;local rectCount=0
 local function noCover(x,y,w,h)
    assert(w>0 and h>0 and x>=0 and y>=0 and x+w<=1921 and y+h<=1081)
    local central=x<1248 and x+w>936 and y<900 and y+h>200
    assert(not central,'centre obstruction '..x..','..y..','..w..','..h)
 end
 m.ui.draw_image=function(path,x,y,w,h)
    noCover(x,y,w,h)
    assert(path=='runvi/logo.png' or path:match('^runvi/type/label_%d+%.png$') or path:match('^runvi/glass/[%w_]+%.png$'))
    if path:find('/glass/',1,true) then lensCount=lensCount+1 end
    return true
 end
 m.ui.draw_rect=function(x,y,w,h,...) noCover(x,y,w,h);rectCount=rectCount+1 end
 m.ui.draw_line=function() end
 for t=1,4 do
    u.tab=t;u.row=1;local old=lensCount;m.render();assert(lensCount>old+3);assert(not u.drawError,u.drawError)
 end
 m.ui.draw_image=function(path) if path:find('/glass/',1,true) then return false end;return false end
 for t=1,4 do
    u.tab=t;u.row=1;local old=rectCount;m.render();assert(rectCount>old);assert(not u.drawError,u.drawError)
 end
end)
test('LG11 decoded retargets: five complete on both rigs, side guard safely rejects',function()
 for model=1,2 do
  for _,case in ipairs({{'8','mocap_front',2},{'1','mocap_back',2},{'Z','mocap_side',2},{'NUMPAD3','mocap_vault',1},{'T','mocap_roundat',3},{'R','mocap_speed',1}}) do
   local m=mock(nil,model,nil,true,true);m:simMode();m:enabled();m.U.settings.mocapLab=true
   for i=1,6 do if m.modeState()==case[3] then break end;m:step('NUMPAD5');m:step() end
   eq(m.modeState(),case[3]);m:step('NUMPAD4');m:step(case[1])
   assert(m.playDict and m.playDict:find(case[2],1,true));eq(m.clip,case[2]);waitDone(m,.016)
   if case[2]=='mocap_side' then
    assert(not m:has('preview motion confirmed') and (m:has('animation lost before recovery') or m:has('preview geometry not confirmed')),case[2]..' '..table.concat(m.logs,'\n'))
   else assert(m:has('preview motion confirmed'),case[2]..' '..table.concat(m.logs,'\n')) end
   eq(m.jumps,0);eq(m.impulses,0);eq(m.arcWrites,0);eq(m.poseWrites,0)
  end
 end
end)
test('LG12 VISE image gradient and pixel-text unavailable or false: still renders every tab',function()
 local m=uiStart();local u=m.U;local rects=0;local words=0
 m.ui.draw_image=function() return false end
 m.ui.draw_rect_gradient=function() return false end
 m.ui.draw_text_px=function() return false end
 m.ui.draw_rect=function(x,y,w,h,...) assert(w>0 and h>0);rects=rects+1 end
 m.ui.draw_text=function(x,y,str) assert(str and str~='');words=words+1 end
 m.ui.draw_line=function() end
 for t=1,4 do u.tab=t;u.row=t==2 and 3 or 1;local r,w=rects,words;m.render();assert(rects>r and words>w);assert(not u.drawError,u.drawError) end
 m:step('ESCAPE');m:step();local r,w=rects,words;m.render();assert(rects>r and words>w);assert(not u.drawError,u.drawError)
end)
test('LG13 Home: every mode exposes every binding, separate trick selection and page scroll; no gameplay',function()
 local m=uiStart();local u=m.U
 for modeRow=1,5 do
    u.row=modeRow;local row=u.menuRows()[modeRow];local id=row.index
    local at,ms=u.homeIndex(id);eq(at,1);assert(#ms>=4)
    local initial=u.row
    m:step('RIGHT');eq(u.homeIndex(id),2);eq(u.row,initial)
    m:step('LEFT');eq(u.homeIndex(id),1);eq(u.row,initial)
    for _=1,math.ceil(#ms/6)+2 do m:step('PAGEDOWN') end
    eq(u.homeIndex(id),#ms);eq(u.row,initial)
    local seen={}
    for i=#ms,1,-1 do
        eq(u.homeIndex(id),i);seen[ms[i].id]=true
        m.ui.draw_line=function() end;m.render();assert(not u.drawError,u.drawError)
        if i>1 then m:step('LEFT') end
    end
    for _,r in ipairs(ms) do assert(seen[r.id]) end
    eq(u.homeIndex(id),1);eq(u.row,initial)
 end
 eq(m.plays,0);eq(m.jumps,0);eq(m.impulses,0)
 -- Controller D-pad left/right navigates tricks, not modes.
 m.connected=true;m:step();local row=u.menuRows()[u.row];local initial=u.row
 m.padEdges.DPAD_RIGHT=true;m.pad.DPAD_RIGHT=true;m:step();eq(u.homeIndex(row.index),2);eq(u.row,initial);m.pad.DPAD_RIGHT=nil
 m.padEdges.DPAD_LEFT=true;m.pad.DPAD_LEFT=true;m:step();eq(u.homeIndex(row.index),1);eq(u.row,initial);m.pad.DPAD_LEFT=nil
end)
test('LG14 width cache bounded; viewport, backend, tick epoch and failures recover',function()
 local m=uiStart();local u=m.U;local count=0
 m.ui.measure_text_px=function(s,z,w) count=count+1;return u.len(s)*z*.64 end
 m.ui.draw_image=function() return true end
 m.ui.draw_line=function() end
 u.tab=1;u.row=2;m.render();local first=count;assert(first>0)
 for _=1,40 do m.render() end
 eq(count,first);assert(u.widthCache.count<=512);assert(not u.drawError)
 m.ui.viewport_size=function()return 1280,720 end;m.render();assert(count>first);local after=count
 u.hudSeconds=u.hudSeconds+5.1;m.render();assert(count>after)
 for i=1,700 do u.textWidth(m.ui,'unique-'..i,17,1) end
 assert(u.widthCache.count<=512)
 m.ui.measure_text_px=function() return false end;eq(u.textWidth(m.ui,'a',17,1),0);eq(u.widthCache.count,0)
 m.ui.measure_text_px=function() error('mock unsupported measurement') end;eq(u.textWidth(m.ui,'a',17,1),0)
 m.render();assert(not u.drawError)
 m.ui.measure_text_px=function() return 123 end;eq(u.textWidth(m.ui,'a',17,1),123)
end)
test('LG15 zero-command visible frame falls back; explicit false APIs do not claim painted',function()
 local m=uiStart();local u=m.U;local old=u.menuDraw
 u.menuDraw=function() return true end
 local before=u.hudFallbacks;m.render();eq(u.hudFallbacks,before+1);eq(u.hudLastState,'anchor');assert(u.framePainted)
 m.ui.draw_rect=function() return false end
 m.ui.draw_image=function() return false end
 m.ui.draw_text_px=function() return false end
 m.ui.draw_text=function() return false end
 m.render();eq(u.hudLastState,'unavailable');assert(not u.rendered)
 u.menuDraw=old
 -- Restore drawing; successful frames recover without an arbitrary callback/time gate.
 m.ui.draw_rect=function() end;m.ui.draw_image=function() return true end
 m.ui.draw_text_px=function() return true end;m.render();assert(u.rendered and u.framePainted);eq(u.hudLastState,'menu')
end)
test('LG16 probe backend exception is contained: no movement or global disable',function()
 for _,op in ipairs({'SHAPETEST::START_SHAPE_TEST_LOS_PROBE','SHAPETEST::GET_SHAPE_TEST_RESULT','SHAPETEST::START_SHAPE_TEST_CAPSULE'}) do
    local m=directMock(1,60,1);m.vy=4.6;m.railY=1.6
    m.failNative=op;m:step('NUMPAD3');m:frames(25)
    local _,enabled=m.state();assert(enabled,'global disable '..op)
    eq(m.plays,0);eq(m.jumps,0);eq(m.arcWrites,0);eq(m.impulses,0)
    assert(m:has(op=='SHAPETEST::GET_SHAPE_TEST_RESULT' and 'RAY_QUERY_FAIL' or 'RAY_SUBMIT_FAIL'),directLog(m))
    assert(not m:has('RUNTIME_ERROR'))
 end
end)
test('LG17 vault rejection includes measured cause and keeps old geometry gates',function()
 for _,kind in ipairs({'none','wide','ceiling','tall','narrow'}) do
  local m=classic(1,1);m.vy=4.6;if kind~='none' then m.railY=1.6 end;m.railTest=kind
  m:step('NUMPAD3');m:frames(24);eq(m.impulses,0);eq(m.jumps,0);eq(m.plays,0)
  assert(m:has('VAULT_REJECT'))
  assert(m:has('VAULT_FACE_REJECT') or m:has('VAULT_TOP_REJECT') or m:has('VAULT_RUNOUT_REJECT'),kind)
 end
end)
test('LG18 required buffer API missing disables cleanly before gameplay',function()
 for _,name in ipairs({'readi32','readf32','writef32'}) do
  local m=mock(nil,1,nil,true,true);buffer[name]=nil;m:enabled()
  local _,on=m.state();assert(not on);assert(m:has('API_MISSING') and m:has('buffer.'..name))
  assert(not m:has('RUNTIME_ERROR'));eq(m.plays,0);eq(m.jumps,0)
 end
end)
test('LG19 reused HUD state clears diagnostic and optional values after preview toggle',function()
 local m=mock(nil,1,nil,true,true);m:enabled()
 local u=m.U;local original=u.hudDraw;local seen
 u.hudDraw=function(vw,vh,h)
  if seen then eq(h,seen) else seen=h end
  return original(vw,vh,h)
 end
 m.render();assert(seen and not seen.diagnostic)
 m:step('NUMPAD4');m.render();assert(seen.diagnostic and seen.diagnostic:find('PREVIEW',1,true))
 m:step('NUMPAD4');m.render();eq(seen.diagnostic,nil)
end)
test('LG20 display title typography preserves actual settings and both languages',function()
 local m=uiStart();local u=m.U;u.tab=3;u.row=1
 local list=u.menuRows()
 eq(u.fieldText(list[1]),'HUD position');eq(u.fieldText(list[2]),'HUD scale')
 u.settings.uk=true;eq(u.fieldText(list[1]),'Розташування');eq(u.fieldText(list[2]),'Масштаб')
 for _,r in ipairs(list) do assert(u.fieldText(r)~='') end
 m.render();assert(not u.drawError)
end)
test('LG21 slope-compatible vertical speed allows running; unsupported lift remains rejected',function()
 local m=mock();m:enabled();m.groundNormal={0,-.4472135955,.894427191}
 local p={x=0,y=0,z=0};local v={x=0,y=4,z=2}
 assert(m.fk.canStart(m.ped,{},p,v,false));assert(not m.fk.canStart(m.ped,{},p,{x=0,y=4,z=4},false))
 m.groundUnavailable=true;assert(not m.fk.canStart(m.ped,{},p,v,false))
end)
test('LG22 running edge survey delays explicit forward trick until near known edge',function()
 local m=directMock(1,60);m.groundFn=function(x,y,z)return y<2.2 and -.9 or -3.0 end
 m.vy=5.4;m:step('N')
 local a=m.state();assert(a and a.stage=='approach-edge',directLog(m));eq(m.plays,0);eq(m.impulses,0)
 m.y=1.65;m.vy=5.4;m:step()
 assert(m:has('RUNUP_COMMIT'),directLog(m));eq(m.impulses,0);eq(m.jumps,0)
end)
test('LG23 running edge intent cancels if heading or speed changes; flat slope not an edge',function()
 local m=directMock(1,60);m.groundFn=function(x,y,z)return y<2.1 and -.9 or -3 end
 m.vy=5.4;m:step('N');assert(m.state() and m.state().stage=='approach-edge')
 m.fx=1;m.fy=0;m:step();eq(m.state(),nil);eq(m.plays,0);eq(m.arcWrites,0)
 local n=mock();n:enabled();n.groundFn=function(x,y,z)return -.9-.40*y end
 local nrm=.92847669
 local edge=n.fk.findRunEdge({x=0,y=0,z=0},{x=0,y=5,z=-2},{x=0,y=1,z=0},-.9,0,.371390676,nrm)
 eq(edge,nil)
end)
test('LG24 water exit clears stale board and roll automation and recovery expires',function()
 local m=directMock(1,60);m.water=true;m:step();assert(m.fk.waterRecovery>.6)
 m.water=false;m:step();assert(m.fk.waterRecovery>0)
 m.fk.boardRun={ped=m.ped,age=0};m.fk.springTick(m.ped,.016);eq(m.fk.boardRun,nil)
 eq(m.impulses,0);m:frames(45);eq(m.fk.waterRecovery,0)
end)
test('LG25 long Superman water flight fits supported clip time if feasible',function()
 local m=directMock(1,60);m.waterHeight=-3.5;m.pool=true
 m.groundFn=function(x,y,z)return y<=.32 and -.9 or -6.0 end
 m.vy=4.8;m:step('N');assert(m:has('WATER_PHASE_FIT'),directLog(m))
 local a=m.state();assert(a and a.plan and a.plan.water and a.plan.time<=1.34)
 waitDone(m);assert(m:has('WATER_ENTRY'),directLog(m))
 eq(m.jumps,0);assert(m.arcWrites>0)
end)
test('LG26 already-airborne input never receives a new jump or upward impulse',function()
 local m=directMock(1,60);m.z=4.0;m.vy=4.2;m.vz=-1.4;m.inAir=true;m.onFoot=false
 m:step('N');m:frames(80);eq(m.jumps,0);eq(m.impulses,0);eq(m.arcWrites,0)
end)
test('LG27 narrow wall trunk can qualify through center support; actual local plant required',function()
 local m=directMock(1,60,5);m.wallY=1.12;m.wallTest='trunk';m.vy=4.6
 m:step('3');waitDone(m)
 assert(m:has('WALL_LOCAL'),directLog(m));assert(m:has('WALL_LOCAL_PLANT'),directLog(m));assert(m:has('WALL_PUSH'),directLog(m))
 eq(m.clip,'wallleg');eq(m.jumps,0)
end)
test('LG28 wall with missing middle window probe qualifies with actual foot contact',function()
 local m=directMock(1,60,5);m.wallY=1.12;m.wallTest='window';m.vy=4.6
 m:step('0');waitDone(m)
 assert(m:has('WALL_LOCAL'),directLog(m));assert(m:has('WALL_LOCAL_PLANT'),directLog(m));assert(m:has('WALL_PUSH'),directLog(m))
end)
test('LG29 delayed clearance during run predicts a supported launch and rechecks it',function()
 local m=directMock(1,60);m.shapeDelay=4;m.vy=5.6;m:step('N')
 for i=1,24 do
  if m.plays>0 then break end
  m.vy=5.6;m:step()
 end
 assert(m:has('RUNUP_REPLAN'),directLog(m));assert(m.plays==1,directLog(m));eq(m.jumps,0)
end)
test('LG30 local wall without actual limb hits cannot push away',function()
 local m=directMock(1,60,5);m.wallY=1.12;m.wallTest='trunk';m.noLocalPlant=true;m.vy=4.6
 m:step('3');waitDone(m)
 assert(m:has('WALL_LOCAL'),directLog(m));assert(not m:has('WALL_PUSH'),directLog(m))
end)
test('LG31 early flight handoff uses measured descent; missing bottom probe may use confirmed water',function()
 local m=directMock(1,60);m.groundUnavailable=true;m.waterHeight=-1.8
 local p={x=0,y=0,z=1.2};local v={x=0,y=0,z=0}
 local a={ped=m.ped,released=true,descend=true,descending=true,flightVerified=true,stageAge=.02,offset=.9,rig={f={x=0,y=1,z=0}},
  tr={},plan={water=true,dest=-1.8,v={x=0,y=3,z=5}},guided={pending=true,t=.7,last=p}}
 m.fk.directTransfer(a,p,v,false);eq(m.impulses,1);assert(m.lastImpulse[3]<=0 and not a.guided.pending)
 m.fk.directTransfer(a,p,v,false);eq(m.impulses,1)
 local q=directMock(1,60);local b={ped=q.ped,released=true,descending=true,flightVerified=true,stageAge=.02,offset=.9,rig={f={x=0,y=1,z=0}},
  tr={},plan={water=false,dest=-.9,v={x=0,y=3,z=5}},guided={pending=true,t=.7,last=p}}
 q.groundUnavailable=true;q.fk.directTransfer(b,p,v,false);assert(b.guided.pending);eq(q.impulses,0)
 q.groundUnavailable=false;q.inAir=true;q.fk.directTransfer(b,p,{x=0,y=3,z=5-9.81*.7},false);assert(not b.guided.pending);eq(q.impulses,0)
end)
test('LG32 water-plane handoff restores descent even below standing-offset target',function()
 local m=directMock(1,60);m.waterHeight=-1.8;m.groundZ=-4.2
 local p={x=0,y=0,z=-.92};local a={ped=m.ped,released=true,descending=true,flightVerified=true,stageAge=.02,offset=.9,rig={f={x=0,y=1,z=0}},
  tr={},plan={water=true,dest=-1.8,v={x=0,y=3,z=4}},guided={pending=true,t=.9,last=p}}
 m.fk.directTransfer(a,p,{x=0,y=0,z=0},false)
 eq(m.impulses,1);assert(m.lastImpulse[3]<0 and not a.guided.pending)
 m.fk.directTransfer(a,p,{x=0,y=0,z=0},false);eq(m.impulses,1)
end)
test('LG33 water-entry release downward only once if swimming not yet begun',function()
 for _,fps in ipairs({20,30,60,120}) do
  local m=directMock(1,fps);m.waterHeight=-1.8;m.z=-1.0;m.water=true;m.vy=.35
  local a={ped=m.ped,model=m.fk.model(m.ped),rig={f={x=0,y=1,z=0}},released=true,dict='fake',animName='fake'}
  m.fk.waterEntry={a=a,ped=m.ped,model=a.model,plane=-1.8,p={x=0,y=0,z=-1},age=0,descent=-7.2}
  m.fk.waterReleaseTick(m.ped,1/fps);eq(m.impulses,1);eq(m.lastImpulse[2],.35);eq(m.lastImpulse[3],-5.4)
  m.fk.waterReleaseTick(m.ped,1/fps);eq(m.impulses,1);eq(m.fk.waterEntry,nil)
 end
end)
test('LG34 water-entry correction never overrides swim, native descent, unsafe or stale observation',function()
 for _,scenario in ipairs({'swim','dive','down','ragdoll','mission','noPlane','differentPlane','dry','tooDeep','upward','tooLate'}) do
  local m=directMock(1,60);m.waterHeight=-1.8;m.z=-1;m.water=true
  local a={ped=m.ped,model=m.fk.model(m.ped),rig={f={x=0,y=1,z=0}},released=true,dict='fake',animName='fake'}
  local e={a=a,ped=m.ped,model=a.model,plane=-1.8,p={x=0,y=0,z=-1},age=0,descent=-7.2}
  m.fk.waterEntry=e
  if scenario=='swim' then m.swimming=true elseif scenario=='dive' then m.diving=true
  elseif scenario=='down' then m.vz=-2 elseif scenario=='ragdoll' then m.ragdoll=true
  elseif scenario=='mission' then m.mission=true elseif scenario=='noPlane' then m.waterHeight=nil
  elseif scenario=='differentPlane' then m.waterHeight=-2.2 elseif scenario=='dry' then m.water=false
  elseif scenario=='tooDeep' then m.z=-1.6 elseif scenario=='upward' then m.vz=.5
  elseif scenario=='tooLate' then e.age=.21 end
  m.fk.waterReleaseTick(m.ped,1/60);eq(m.impulses,0,scenario);eq(m.fk.waterEntry,nil)
 end
end)
test('LG35 full Double Backflip into deep pool arms handoff at premature wet flag',function()
 for _,rig in ipairs({1,2}) do for _,fps in ipairs({30,60}) do
   local m=directMock(rig,fps);m.waterHeight=-1.7;m.pool=true
   m.groundFn=function(x,y,z)return math.abs(y)<=.32 and -.9 or -4.2 end
   local dt=1/fps;m:step('0',dt);waitDone(m,dt)
   assert(m:has('WATER_ENTRY') and m:has('WATER_TOUCH'),directLog(m))
   assert(m:has('WATER_RELEASE_ARM') or m:has('DIRECT_HANDOFF') or m:has('DIRECT_HANDOFF_NATIVE'),directLog(m))
   local before=m.impulses;m:step(nil,dt);assert(m.impulses==before,directLog(m))
   local n=m.impulses;m:frames(6,dt);assert(m.impulses==n,directLog(m))
   eq(m.jumps,0)
 end end
end)
test('LG36 delayed native water contact sinks after verified handoff, never hangs at foot-plane',function()
 for _,fps in ipairs({20,30,60,120}) do
  local m=directMock(1,fps);m.waterHeight=-1.8;m.z=-.98;m.water=true;m.pool=true;m.lagWaterRoot=true;m.y=2
  m.groundZ=-4.2;m.vz=0;m.inAir=false
  local a={ped=m.ped,model=m.fk.model(m.ped),rig={f={x=0,y=1,z=0}},released=true,dict='fake',animName='fake'}
  m.fk.waterEntry={a=a,ped=m.ped,model=a.model,plane=-1.8,p={x=0,y=2,z=-.98},age=0,descent=-7.2}
  m:step(nil,1/fps);eq(m.impulses,1)
  m:frames(math.ceil(.20*fps),1/fps);assert(m.swimming and m.z<=m.waterHeight+.30, fps..' '..m.z);eq(m.impulses,1)
 end
end)
test('P8 Palm Drop requires both measured palms before any guided displacement',function()
 for model=1,2 do for _,fps in ipairs({20,30,60,120}) do
  local dt=1/fps;local m=directMock(model,fps,2)
  m.groundFn=function(x,y,z) return y>.4 and -3.5 or -.9 end
  m:step('7',dt)
  for i=1,math.ceil(fps*3.2) do
   local a=m.state()
   if m.arcWrites>0 then assert(m:has('LIP_PALMS') and m:has('LIP_RELEASE'),directLog(m));break end
   m:step(nil,dt)
  end
  assert(m.arcWrites>0,directLog(m))
  waitDone(m,dt)
  assert(m:has('native landing confirmed'),directLog(m))
  eq(m.jumps,0)
  local n=directMock(model,fps,2)
  n.groundFn=m.groundFn;n.noLipHand=true;n:step('7',dt);waitDone(n,dt)
  eq(n.arcWrites,0);eq(n.impulses,0);eq(n.jumps,0)
  assert(n:has('LIP_REJECT') and not n:has('LIP_RELEASE'),directLog(n))
 end end
end)
test('P8 Palm Drop loses upper deck after playback, no fake hand push',function()
 local m=directMock(1,60,2)
 m.groundFn=function(x,y) return y>.4 and -3.5 or -.9 end
 m:step('7')
 assert(untilCondition(m,function()return m.plays==1 and m.phase>.21 end,75))
 -- A support ray now sees an open gap under exactly one hand.
 m.groundFn=function(x,y) return (x<-.10 and y>.30 or y>.4) and -3.5 or -.9 end
 waitDone(m)
 eq(m.arcWrites,0);eq(m.impulses,0);eq(m.jumps,0)
 assert(m:has('LIP_REJECT') and not m:has('LIP_RELEASE'),directLog(m))
end)

test('TL1 verified flat ground survives a false early native air flag',function()
 for model=1,2 do for _,fps in ipairs({20,30,60,120}) do
    local dt=1/fps;local m=directMock(model,fps,3);m.prepareAirFlag=true
    m:step('2',dt);waitDone(m,dt)
    assert(m:has('DIRECT_PREP_CONTACT') and m:has('native landing confirmed'),model..'/'..fps..directLog(m))
    assert(m.arcWrites>0 and m.plays==1 and m.jumps==0)
 end end
end)
test('TL2 genuine lost ground or physical lift is still rejected',function()
 for k=1,3 do
    local m=directMock(1,60,3);m.prepareAirFlag=true
    m:step('2');assert(untilCondition(m,function()return m.plays==1 end,30))
    if k==1 then m.z=.35
    elseif k==2 then m.groundUnavailable=true
    else m.groundFn=function() return -2.0 end end
    m:frames(20)
    assert(m:has('DIRECT / GROUND LOST') or m:has('DIRECT / START MOVED'),directLog(m))
    eq(m.arcWrites,0);eq(m.jumps,0);eq(m.impulses,0)
 end
end)
test('TL3 ground linked continuation pauses during residual air flag, then starts once grounded',function()
 local m=directMock(1,60,3);m.linkAirFlag=true
 m:step('1');m:frames(2);m:step('1')
 assert(untilCondition(m,function()return m:has('LINK_WAIT_GROUND') end,100),directLog(m))
 eq(m.plays,1);assert(#m.queue()>0)
 m:frames(6);eq(m.plays,1);m.linkAirFlag=false
 waitDone(m);eq(m.plays,2);assert(m:has('completed verified chain=2'),directLog(m))
end)
test('TL4 linked support retries brief residual slide, but solo input still rejects',function()
 local m=directMock(1,60,3)
 m:step('1');m:frames(2);m:step('1')
 -- Keep the previous clip released but briefly expose residual drift.
 assert(untilCondition(m,function()return m.plays==1 and m.stops==1 end,100),directLog(m))
 m.vy=.64
 m:step()
 assert(m:has('WAIT FOR GROUND CONTACT'),directLog(m))
 m:frames(8);waitDone(m);eq(m.plays,2)
 local n=directMock(1,60,3);n.vy=.64;n:step('1');n:frames(20)
 eq(n.plays,0)
end)


test('TL5 lost linked contact expires and never dispatches later buffered moves',function()
 for k=1,2 do
   local m=directMock(1,60,3);m.linkAirFlag=true
   m:step('1');m:frames(2);m:step('1');m:frames(2);m:step('2')
   assert(untilCondition(m,function()return m:has('LINK_WAIT_GROUND') end,100),directLog(m))
   if k==1 then m:frames(40)
   else m.x=.5;m:step() end
   m.linkAirFlag=false;m:frames(50)
   eq(m.plays,1);eq(#m.queue(),0);assert(m:has('LINK_LOST'),directLog(m))
 end
end)

test('P8 Handstand restores sunken bilateral contact using phase-bound vertical fit',function()
 for rig=1,2 do for _,fps in ipairs({20,30,60,120}) do
  local m=directMock(rig,fps,1);local dt=1/fps;m.handSink=.12;m.lockPrimary=true
  m:step('4',dt)
  assert(untilCondition(m,function()return m.plays==1 and m.phase>.56 end,3*fps,dt),directLog(m))
  assert(m:has('HANDSTAND_PALMS') and m:has('HANDSTAND_FIT') and m.arcWrites>2,directLog(m))
  assert(m.z>.07 and m.z<=.201 and math.abs(m.x)<.001 and math.abs(m.y)<.001)
  waitDone(m,dt);assert(m:has('ground support confirmed'),rig..'/'..fps..directLog(m))
  assert(math.abs(m.z)<.035 and m.highest<=.201);eq(m.jumps,0);eq(m.impulses,0)
 end end
end)
test('P8 Handstand actual asymmetric, missing, moving support and ignored fit are rejected',function()
 for _,failure in ipairs({'asymmetric','missing','uneven','ignored','rejected'}) do
  local m=directMock(1,60,1);m.handSink=.13;m.lockPrimary=true
  if failure=='asymmetric' then m.badPalm=true end
  if failure=='ignored' then m.ignoreArc=true elseif failure=='rejected' then m.failNative='ENTITY::_SET_ENTITY_COORDS_NO_OFFSET_DEFERRED' end
  m:step('4')
  assert(untilCondition(m,function()return m.plays>0 and m.phase>.21 end,100))
  if failure=='missing' then m.groundUnavailable=true
  elseif failure=='uneven' then m.groundFn=function(x,y,z) return x<-.07 and -.7 or -.9 end end
  waitDone(m);assert(not m:has('ground support confirmed'),failure..' '..directLog(m));eq(m.jumps,0);eq(m.impulses,0)
  if failure=='asymmetric' or failure=='missing' or failure=='uneven' then eq(m.arcWrites,0) end
 end
end)
test('P9 interrupted verified guided descent is restored once only after named release',function()
 for _,fps in ipairs({20,30,60,120}) do
  local m=directMock(1,fps);m.z=1.1;m.inAir=true;m.onFoot=false;m.vx=.3;m.vy=.4;m.vz=0
  local p={x=0,y=0,z=1.1}
  local a={ped=m.ped,model=m.fk.model(m.ped),dict='fake',animName='fake',offset=.9,stage='air',
   flightVerified=true,descending=true,seenAir=true,plan={water=false,v={x=0,y=3,z=5}},guided={n=8,t=1.1,last=p}}
  m.fk.armInterruptedDescent(a,'animation phase stalled');assert(m.fk.interruptedFall)
  m.playing=true
  m.fk.interruptedDescentTick(m.ped,1/fps);eq(m.impulses,0)
  m.playing=false
  m.fk.interruptedDescentTick(m.ped,1/fps);eq(m.impulses,1);eq(m.lastImpulse[1],.3);eq(m.lastImpulse[2],.4);assert(m.lastImpulse[3]<0 and m.lastImpulse[3]>=-5.8)
  m.fk.interruptedDescentTick(m.ped,1/fps);eq(m.impulses,1);eq(m.fk.interruptedFall,nil)
 end
end)
test('P9 interrupted descent never reasserts manual cancel, obstruction, natural fall or unsafe loss',function()
 for _,k in ipairs({'manual','obstacle','noGround','wet','native','up','landed','changed','unverified','tooLate','ragdoll'}) do
  local m=directMock(1,60);m.z=1.1;m.inAir=true;m.onFoot=false
  local p={x=0,y=0,z=1.1}
  local a={ped=m.ped,model=m.fk.model(m.ped),dict='fake',animName='fake',offset=.9,stage='air',flightVerified=true,
   descending=true,seenAir=true,plan={water=false,v={x=0,y=3,z=5}},guided={n=8,t=1.1,last=p}}
  local why='animation phase stalled'
  if k=='manual' then why='manual cancel' elseif k=='obstacle' then why='DIRECT / CORRIDOR BLOCKED'
   elseif k=='noGround' then m.groundUnavailable=true elseif k=='wet' then m.waterHeight=0
   elseif k=='unverified' then a.flightVerified=false end
  m.fk.armInterruptedDescent(a,why)
  if k=='native' then m.vz=-2 elseif k=='up' then m.vz=.7 elseif k=='landed' then m.inAir=false
   elseif k=='changed' then m.y=1 elseif k=='tooLate' and m.fk.interruptedFall then m.fk.interruptedFall.age=.23
   elseif k=='ragdoll' then m.ragdoll=true end
  m.fk.interruptedDescentTick(m.ped,1/60);eq(m.impulses,0,k);eq(m.fk.interruptedFall,nil,k)
 end
end)
test('P9 lost phase during actual dry guided descent never awards or adds a lift',function()
 local m=directMock(1,60);m.groundFn=function(x,y,z)return y>.35 and -3.1 or -.9 end
 m:step('8');assert(untilCondition(m,function() local a=m.state();return a and a.guided and a.flightVerified and a.descending and a.plan.v.z-9.81*a.guided.t< -2.0 and m.z>0 end,120),directLog(m))
 local stopped=false
 m.manualPhase=true;m.playing=false
 for i=1,12 do
  if not m.state() then stopped=true;break end
  m.vz=0;m.inAir=true;m:step()
 end
 assert(stopped and m:has('ABORT_FALL_ARM'),directLog(m))
 m:step();assert(m:has('ABORT_FALL_RESTORE') or m:has('ABORT_FALL_NATIVE'),directLog(m))
 assert(not m:has('native landing confirmed') and (not m.lastImpulse or m.lastImpulse[3]<=0));eq(m.jumps,0)
end)
test('P9 default FRAME retains motion telemetry without optional pose reads; PageUp restores full trace',function()
 local a=directMock(1,60);local b=directMock(1,60)
 assert(a:has('diag=FRAME'));b:step('PAGEUP');assert(b:has('DIAGNOSTICS') and b:has('POSE'))
 local function count(m,prefix)local n=0;for _,l in ipairs(m.logs) do if l:sub(1,#prefix)==prefix then n=n+1 end end;return n end
 a:step('8');b:step('8');waitDone(a);waitDone(b)
 assert(a:has('native landing confirmed') and b:has('native landing confirmed'))
 eq(a.plays,b.plays);eq(a.arcWrites,b.arcWrites)
 assert(count(a,'RUNVI|F|')>10 and count(a,'RUNVI|P|')==0 and count(b,'RUNVI|P|')>10)
 assert(a.boneReads<b.boneReads and b.boneReads-a.boneReads>100)
end)
test('P9 compact motion preview uses existing glass; full preview retains backdrop',function()
 local m=directMock(1,60);local u=m.U;local compact,full=0,0
 local function cbox(x,y,w,h)if x==0 and y==0 and w==408 and h==155 then compact=compact+1 end end
 local function fbox(x,y,w,h)if x==0 and y==0 and w==450 and h==240 then full=full+1 end end
 local function nop()end
 m.ui.draw_line=nop
 assert(u.posePanel({move={clip='fk_front'}},0,0,408,{1,1,1},cbox,nop,nop,155))
 assert(u.posePanel({move={clip='fk_front'}},0,0,450,{1,1,1},fbox,nop,nop))
 eq(compact,0);eq(full,1);eq(m.plays,0);eq(m.jumps,0)
end)
test('P9 dry narrow cap vaults use actual upper crossbar & fresh wrist rays',function()
 for model=1,2 do for _,fps in ipairs({20,30,60,120}) do for _,case in ipairs({{'NUMPAD3','monkey'},{'2','dash'},{'R','speed'},{'E','monkeygainer'},{'3','reverse'}}) do
  local dt=1/fps;local m=directMock(model,fps,1)
  m.railCap=true;m.railY=1.6;m.vy=4.6;m.capWidth=.13
  m:step(case[1],dt);waitDone(m,dt)
  assert(m:has('VAULT_CAP') and m:has('VAULT_CAP_HAND') and m:has('native landing confirmed'),model..'/'..fps..'/'..case[2]..'\n'..directLog(m))
  eq(m.clip,case[2]);eq(m.jumps,0);assert(m.y>m.railY+.90)
 end end end
end)
test('P9 narrow cap refuses single post, gap, wet and unsafe runway before motion',function()
 for _,bad in ipairs({'post','gap','wide','tall','ceiling','wet','runout','off-ray'}) do
  local m=directMock(1,60,1);m.railCap=true;m.railY=1.6;m.vy=4.6
  if bad=='post' then m.capPost=true elseif bad=='gap' then m.capMissingSide=true
  elseif bad=='wide' then m.capWidth=.5 elseif bad=='tall' then m.capTop=.43
  elseif bad=='ceiling' then m.capCeiling=true
  elseif bad=='wet' then m.waterHeight=.08
  elseif bad=='runout' then m.capRunoutBad=true
  elseif bad=='off-ray' then m.capOffRay=true end
  m:step('NUMPAD3');waitDone(m)
  eq(m.plays,0);eq(m.jumps,0);eq(m.arcWrites,0);eq(m.impulses,0)
  assert(m:has('VAULT_REJECT'),bad..'\n'..directLog(m))
 end
end)
test('P9 narrow cap losing contact in flight earns no vault score or additional lift',function()
 for _,bad in ipairs({'removed','missing wrist','off-wrist'}) do
  local m=directMock(1,60,1);m.railCap=true;m.railY=1.6;m.vy=4.6;m.capWidth=.13
  if bad=='removed' then m.capRemoved=true elseif bad=='off-wrist' then m.capOffLive=true else m.capNoHand=true end
  m:step('NUMPAD3');waitDone(m)
  assert(m:has('VAULT_CAP') and m:has('VAULT_CAP_REJECT') and not m:has('VAULT_CAP_HAND') and not m:has('native landing confirmed'),bad..'\n'..directLog(m))
  eq(m.jumps,0)
 end
end)
test('P9 thin solid face and narrow upper crossbar remain cap-classified',function()
 for model=1,2 do for _,fps in ipairs({20,30,60,120}) do for _,width in ipairs({.06,.09,.18}) do
  local m=directMock(model,fps,1);local dt=1/fps
  m.railCap=true;m.capSolid=width~=.09;m.railY=1.6;m.vy=4.6;m.capWidth=width
  m:step('NUMPAD3',dt);waitDone(m,dt)
  assert(m:has('VAULT_CAP') and m:has('VAULT_CAP_HAND') and m:has('native landing confirmed'),model..'/'..fps..'/'..width..'\n'..directLog(m))
 end end end
end)
local function capMock(model,fps,depth,width,top)
 local m=directMock(model,fps,1)
 local ps={center=1.24,halfDepth=depth*.5,halfWidth=width*.5,top=top or -.40};m.perchSpec=ps
 m.groundFn=function(x,y,z)
    if math.abs(y-ps.center)<=ps.halfDepth and math.abs(x)<=ps.halfWidth and not m.capGone then return ps.top end
    return -.9
 end
 return m
end
test('ACCURACY cap landing uses real broad top, stops and stays without ongoing hold',function()
 for model=1,2 do for _,fps in ipairs({20,30,60,120}) do
  local m=capMock(model,fps,.82,1.12);local dt=1/fps
  m:step('1',dt)
  local a=m.state();assert(a and a.plan and a.plan.perch,directLog(m))
  waitDone(m,dt);assert(m:has('PERCH_TARGET') and m:has('PERCH_LAND') and m:has('native landing confirmed'),model..'/'..fps..' '..directLog(m))
  assert(math.abs(m.y-m.perchSpec.center)<.23 and math.abs(m.z-(m.perchSpec.top+.9))<.06)
  local writes=m.arcWrites;local impulses=m.impulses;local y,z=m.y,m.z
  m:frames(fps,dt);eq(m.arcWrites,writes);eq(m.impulses,impulses);assert(math.abs(m.y-y)<.03 and math.abs(m.z-z)<.03)
  eq(m.jumps,0);eq(m.plays,1)
 end end
end)
test('ACCURACY cap never accepts narrow, high, missing, slanted or blocked geometry',function()
 for _,scenario in ipairs({'thin','narrow','high','missRay','badNormal','blocked'}) do
  local m=capMock(1,60,scenario=='thin' and .13 or .82,scenario=='narrow' and .30 or 1.12,scenario=='high' and -.05 or -.40)
  if scenario=='missRay' then m.noPerchRay=true elseif scenario=='badNormal' then m.slantedPerchRay=true elseif scenario=='blocked' then m.perchBlocked=true end
  m:step('1');local a=m.state()
  if scenario=='thin' or scenario=='narrow' or scenario=='high' then assert(not a or not a.plan or not a.plan.perch) end
  m:frames(180);assert(not m:has('PERCH_LAND'),scenario..' '..directLog(m))
  if scenario=='missRay' or scenario=='badNormal' or scenario=='blocked' then eq(m.arcWrites,0);eq(m.plays,0) end
 end
end)
test('ACCURACY cap vanishing before and during descent never produces fake landing',function()
 for _,when in ipairs({'before','during'}) do
  local m=capMock(2,60,.82,1.12);m:step('1');assert(m.state() and m.state().plan.perch)
  if when=='during' then
    assert(untilCondition(m,function()local a=m.state();return a and a.guided and a.guided.t>.4 end,80,1/60),directLog(m))
  end
  m.capGone=true;m:frames(160)
  assert(not m:has('PERCH_LAND') and not m:has('native landing confirmed'),when..' '..directLog(m))
 end
end)
test('ACCURACY cap requires measured both feet on native support, no false award if one floats',function()
 local m=capMock(1,60,.82,1.12);m.badPerchFoot=true
 m:step('1');assert(m.state().plan.perch);waitDone(m)
 assert(m:has('NATIVE CAP LANDING NOT CONFIRMED') and not m:has('PERCH_LAND') and not m:has('completed verified chain'))
end)
test('ACCURACY moving grounded approach may settle on a verified broad cap',function()
 for model=1,2 do for _,fps in ipairs({30,60,120}) do
  local m=capMock(model,fps,.92,1.2);m.perchSpec.center=2.0;m.vy=3.1
  local dt=1/fps;m:step('1',dt);assert(m.state() and m.state().plan.perch,directLog(m))
  waitDone(m,dt);assert(m:has('PERCH_LAND'),model..'/'..fps..' '..directLog(m))
  assert(math.abs(m.vy)<.45 and math.abs(m.y-2)<.30)
 end end
end)
test('ACCURACY continuous uphill slope keeps ordinary plan, not precision stop',function()
 local m=directMock(1,60,1);m.vy=3.1
 m.groundFn=function(x,y,z)return -.9+.22*y end
 m.groundNormal={0,-.21486,.97664}
 m:step('1');local a=m.state()
 assert(a and a.plan and not a.plan.perch and not m:has('PERCH_TARGET'),directLog(m))
 assert(m.fk.abruptRise({x=0,y=0,z=0},{x=0,y=2,z=.44},-.9,-.46)==false)
end)

local function wallrunMock(model,fps,side)
 local m=directMock(model,fps,5);m.noNativeTakeoff=false;m.lockPrimary=true;m.sideWallX=side*.65
 return m
end
local function wallrunDrive(m,dt)
 m.vy=5.0;m:step('Y',dt)
 for _=1,math.ceil(2/dt) do
  if not m.state() then break end
  if not m.playing and not m.inAir then m.vy=5.0 end
  m:step(nil,dt)
 end
end
test('new wallrun authentic left/right clip, native jump, three actual contact rays, horizontal steps only',function()
 for model=1,2 do for _,side in ipairs({-1,1}) do for _,fps in ipairs({20,30,60,120}) do
  local m=wallrunMock(model,fps,side);wallrunDrive(m,1/fps)
  assert(m:has('wall run confirmed'),model..'/'..side..'/'..fps..'\n'..directLog(m))
  eq(m.clip,side<0 and 'wallrun_l' or 'wallrun_r');eq(m.jumps,1);eq(m.impulses,0);eq(m.poseWrites,0)
  assert(m.wallRunWrites and m.wallRunWrites>2 and m.wallRunMaxStep<=.221);eq(m.playOptions.secondary,false)
  eq(m.plays,1);assert(m.y>1.3)
 end end end
end)
test('wallrun cancels on absent/short wall, missing local plant, obstruction, no native takeoff and rejected coordinates',function()
 for _,kind in ipairs({'absent','short','no plant','blocked','no jump','ignored write'}) do
  local m=wallrunMock(1,60,1)
  if kind=='absent' then m.sideWallX=nil elseif kind=='short' then m.sideWallMaxY=.5 elseif kind=='no plant' then m.noSidePlant=true
  elseif kind=='blocked' then m.sideWallBlocked=true elseif kind=='no jump' then m.noNativeTakeoff=true elseif kind=='ignored write' then m.ignoreArc=true end
  wallrunDrive(m,1/60);assert(not m:has('wall run confirmed'),kind..'\n'..directLog(m));eq(m.impulses,0)
  if kind~='ignored write' then eq(m.wallRunWrites or 0,0,kind) end
  eq(m.poseWrites,0);local n=m.wallRunWrites or 0;m:frames(20);eq(m.wallRunWrites or 0,n)
 end
end)
test('wallrun lost side support stops promptly and no-lock physics receives no scripted lift',function()
 local dt=1/60
 for _,kind in ipairs({'dynamic wall loss','clip phase stalled','gravity not suspended'}) do
  local m=wallrunMock(1,60,1);m.vy=4.5;m:step('Y',dt)
  if kind=='gravity not suspended' then m.lockPrimary=false end
  for _=1,math.ceil(2/dt) do
   if not m.state() then break end
   if not m.playing and not m.inAir then m.vy=4.5 end
   local a=m.state()
   if kind=='dynamic wall loss' and a and a.wallRun and a.wallRun.contacts and a.wallRun.contacts>=1 then m.sideWallX=nil end
   if kind=='clip phase stalled' and a and a.wallRun and a.wallRun.contacts and a.wallRun.contacts>=1 then m.manualPhase=true end
   m:step(nil,dt)
  end
  assert(not m.state(),kind)
  if kind~='gravity not suspended' then assert(not m:has('wall run confirmed'),kind) end
  eq(m.impulses,0);eq(m.poseWrites,0);eq(m.jumps,1)
  local n=m.wallRunWrites or 0;m:frames(20,dt);eq(m.wallRunWrites or 0,n)
 end
end)
test('wallrun new binding preserves FRS/classic and saved profile compatibility',function()
 local m=directMock(1,60,5)
 eq(m.profiles.wallflips.fk_wallrun.keyboard,'Y');eq(m.profiles.wallflips.fk_wallrun.pad,'R1+L2')
 m.U.layout(false);eq(m.profiles.wallflips.fk_wallrun.keyboard,'Y');m.U.layout(true);eq(m.profiles.wallflips.fk_wallrun.keyboard,'Y')
 local previous=m.profiles;previous.wallflips.fk_wallrun=nil;previous.user.fk_wallrun=nil
 local free=mock({version=3,display={frs=true},profiles=previous},1,nil,true,true)
 eq(free.profiles.wallflips.fk_wallrun.keyboard,'Y');eq(free.profiles.wallflips.fk_wallrun.pad,'R1+L2')
 local unset=free.profiles;unset.wallflips.fk_wallrun.keyboard='';unset.wallflips.fk_wallrun.pad=''
 local unbound=mock({version=3,display={frs=true},profiles=unset},1,nil,true,true)
 eq(unbound.profiles.wallflips.fk_wallrun.keyboard,'');eq(unbound.profiles.wallflips.fk_wallrun.pad,'')
 previous.wallflips.fk_wallfront.keyboard='Y'
 previous.wallflips.fk_wallside.pad='R1+L2'
 local restored=mock({version=3,display={frs=true},profiles=previous},1,nil,true,true)
 eq(restored.profiles.wallflips.fk_wallfront.keyboard,'Y');eq(restored.profiles.wallflips.fk_wallside.pad,'R1+L2')
 eq(restored.profiles.wallflips.fk_wallrun.keyboard,'');eq(restored.profiles.wallflips.fk_wallrun.pad,'')
end)
test('wallrun DualSense modifier + R1 + L2 analog trigger launches once',function()
 local dt=1/60;local m=wallrunMock(1,60,1)
 m.connected=true;m:step(nil,dt);m.pad.SHARE=true;m.pad.R1=true;m.padEdges.R1=true;m:step(nil,dt)
 m.padAxes.LT=.82;m.vy=5;m:step(nil,dt)
 assert(m.state(),directLog(m))
 for _=1,math.ceil(2/dt) do
  if not m.state() then break end
  if not m.playing and not m.inAir then m.vy=5 end
  m:step(nil,dt)
 end
 assert(m:has('wall run confirmed') and m.clip=='wallrun_r',directLog(m));eq(m.jumps,1);eq(m.impulses,0);eq(m.plays,1)
 m:frames(20,dt);eq(m.plays,1)
end)

local function climbMock(model,fps,face,top,depth)
 local m=directMock(model,fps,1)
 local ps={face=face or .84,top=top or 1.08,depth=depth or 1.7,width=.65};m.contextSpec=ps
 m.groundFn=function(x,y,z)
   if not m.contextGone and math.abs(x)<=ps.width and y>=ps.face and y<=ps.face+ps.depth then return ps.top end
   return -.9
 end
 return m
end
test('P10 native mantle checks broad real top, observes engine climb and both foot landing',function()
 for model=1,2 do for _,fps in ipairs({20,30,60,120}) do
  local m=climbMock(model,fps);local dt=1/fps
  m:step('NUMPAD1',dt);waitDone(m,dt)
  assert(m:has('NATIVE_CLIMB_REQUEST') and m:has('NATIVE_CLIMB_SEEN') and m:has('NATIVE_CLIMB_LAND'),model..'/'..fps..' '..directLog(m))
  eq(m.climbs,1);eq(m.plays,0);eq(m.arcWrites,0);eq(m.impulses,0);eq(m.jumps,0)
  assert(m.z>1.7 and m.y>.9)
 end end
end)
test('P10 grounded context rejects missing side, wrong top normal, shallow cap, wet and blocked clearance',function()
 for _,bad in ipairs({'side','normal','cap','wet','blocked','offRay','badRange'}) do
  local m=climbMock(1,60,bad=='badRange' and 1.85 or nil,nil,bad=='cap' and .20 or nil)
  if bad=='side' then m.contextMissingSide=true elseif bad=='normal' then m.contextBadNormal=true
  elseif bad=='wet' then m.waterHeight=1.12 elseif bad=='blocked' then m.contextBlocked=true elseif bad=='offRay' then m.contextOffRay=true end
  m:step('NUMPAD1');waitDone(m)
  eq(m.climbs,0,bad);eq(m.impulses,0);eq(m.arcWrites,0)
 end
end)
test('P10 native low vault has actual far dry runout and never needs custom lift',function()
 local m=climbMock(1,60,.78,-.34,.25)
 m:step('SUBTRACT');waitDone(m)
 assert(m:has('NATIVE_CLIMB_REQUEST') and m:has('NATIVE_CLIMB_LAND'),directLog(m))
 eq(m.climbs,1);eq(m.plays,0);eq(m.jumps,0);eq(m.arcWrites,0)
end)
test('P10 explicit air ledge makes one native request without extra impulse',function()
 for model=1,2 do
  local m=climbMock(model,60,.86,1.08,1.8);m.inAir=true;m.onFoot=false;m.z=.60;m.vy=2.0;m.vz=-.4
  m:step('NUMPAD1');waitDone(m)
  assert(m:has('NATIVE_CLIMB_REQUEST') and m:has('airborne=1') and m:has('NATIVE_CLIMB_LAND'),model..' '..directLog(m))
  eq(m.climbs,1);eq(m.jumps,0);eq(m.impulses,0);eq(m.arcWrites,0)
 end
end)
test('P10 stale support, bad native landing and no observed climb do not release buffered tricks',function()
 for _,bad in ipairs({'gone','noState','badLand','reject'}) do
  local m=climbMock(1,60)
  if bad=='noState' then m.noNativeClimb=true elseif bad=='badLand' then m.badNativeLanding=true elseif bad=='reject' then m.rejectNative='TASK::TASK_CLIMB' end
  m:step('NUMPAD1')
  if bad=='gone' then
    assert(untilCondition(m,function()local a=m.state();return a and a.stage=='context-clear' end,30))
    m.contextGone=true
  end
  m:step('1');m:frames(220)
  assert(not m:has('NATIVE_CLIMB_LAND'),bad..' '..directLog(m))
  eq(m.plays,0,bad);eq(#m.queue(),0);eq(m.arcWrites,0)
 end
end)
test('P10 repeated context intent does not replay, distinct trick waits until verified cap',function()
 local m=climbMock(1,60,.84,1.08,5.0)
 m:step('NUMPAD1');assert(untilCondition(m,function() local a=m.state();return a and a.kind=='climb-observation' end,30),directLog(m))
 for i=1,4 do m:step('NUMPAD1');m:step('SUBTRACT') end
 eq(#m.queue(),0);m:step('1')
 assert(#m.queue()==1 and m.plays==0)
 m:frames(200)
 assert(m:has('NATIVE_CLIMB_LAND') and m:has('CONTEXT_REPEAT') and m:has('PLAY_CONFIRMED'),directLog(m))
 eq(m.climbs,1);eq(m.plays,1)
end)
test('P10 adaptive low barrier chooses speed or monkey by measured height and reuses full vault gate',function()
 for _,case in ipairs({{-.12,'speed'},{.05,'monkey'}}) do
  local m=directMock(1,60,1);m.railCap=true;m.railY=1.75;m.capWidth=.13;m.capTop=case[1];m.vy=4.8
  local dt=1/60;m:step('SUBTRACT',dt)
  for i=1,15 do
   if m.plays>0 or not m.state() then break end
   m.vy=4.8;m:step(nil,dt)
  end
  waitDone(m,dt)
  assert(m:has('CONTEXT_VAULT') and m:has('VAULT_CAP_HAND') and m:has('native landing confirmed'),case[2]..' '..directLog(m))
  eq(m.clip,case[2]);eq(m.climbs,0);eq(m.jumps,0)
 end
end)
test('P10 a face disappearing after clearance rejects before native request',function()
 local m=climbMock(2,60)
 m:step('NUMPAD1')
 assert(untilCondition(m,function()local a=m.state();return a and a.stage=='context-final' end,25),directLog(m))
 m.contextFaceGone=true
 waitDone(m)
 assert(m:has('FRESH COLLISION CHANGED') and not m:has('NATIVE_CLIMB_REQUEST'),directLog(m))
 eq(m.climbs,0);eq(m.arcWrites,0);eq(m.impulses,0)
end)
test('P10 failed context probe does not disable mod and a later correct climb succeeds',function()
 local m=climbMock(1,60);m.failNative='SHAPETEST::GET_SHAPE_TEST_RESULT'
 m:step('NUMPAD1');waitDone(m);eq(m.climbs,0)
 local _,enabled=m.state();assert(enabled and not m:has('RUNTIME_ERROR'))
 m.failNative=nil;m:step('NUMPAD1');waitDone(m)
 assert(m:has('NATIVE_CLIMB_LAND'));eq(m.climbs,1)
end)
test('P10 moving grounded mantle waits until real reachable range without stopping the run',function()
 for model=1,2 do for _,fps in ipairs({20,30,60,120}) do
  local m=climbMock(model,fps,1.52,1.08,1.8);local dt=1/fps
  m.vy=3.4;m:step('NUMPAD1',dt)
  for i=1,math.ceil(fps*.6) do
   local a=m.state();if not a or a.kind=='climb-observation' then break end
   m.vy=3.4;m:step(nil,dt)
  end
  waitDone(m,dt);assert(m:has('NATIVE_CLIMB_LAND'),model..'/'..fps..' '..directLog(m))
  eq(m.climbs,1);eq(m.impulses,0);eq(m.arcWrites,0)
 end end
end)
test('P10 airborne ledge buffered during another trick is not replayed after ground landing',function()
 local m=directMock(1,60,1)
 m:step('1')
 assert(untilCondition(m,function()local a=m.state();return a and a.flightVerified and m.inAir end,80),directLog(m))
 m:step('NUMPAD1');assert(#m.queue()==1 and m.queue()[1].contextAirOnly)
 waitDone(m);assert(m:has('CONTEXT_AIR_EXPIRED'),directLog(m))
 eq(m.climbs,0);eq(m.plays,1)
end)
test('P10 context auto-vault repeat burst cannot trigger another move',function()
 local m=directMock(2,60,1);m.railCap=true;m.railY=1.75;m.capWidth=.13;m.vy=4.8
 m:step('SUBTRACT')
 for i=1,20 do
   if m.plays>0 or not m.state() then break end
   m.vy=4.8;m:step(nil,1/60)
 end
 assert(m.state() and m.state().contextOrigin and m.plays==1,directLog(m))
 for i=1,3 do m:step('SUBTRACT');m:step() end
 eq(#m.queue(),0);waitDone(m);eq(m.plays,1);eq(m.climbs,0);assert(m:has('CONTEXT_REPEAT'))
end)
test('P10 native climb transient missing on-foot flag does not reset valid observed landing',function()
 local m=climbMock(1,60);m.climbTransitionGap=.10
 m:step('NUMPAD1');waitDone(m)
 assert(m:has('NATIVE_CLIMB_LAND') and not m:has('unsafe character state'),directLog(m))
 eq(m.climbs,1);eq(m.impulses,0);eq(m.arcWrites,0)
end)
test('P10 optional narrow probe failure does not break verified broad native vault',function()
 local m=climbMock(1,60,.78,-.34,.25);m.contextOptionalBad=true
 m:step('SUBTRACT');waitDone(m)
 assert(m:has('NATIVE_CLIMB_LAND'),directLog(m));eq(m.climbs,1)
end)
test('P11 ray results require freshly written hit flag, point, normal and true diagonal segment',function()
 local m=directMock(1,60)
 local p,q={x=0,y=0,z=0},{x=1,y=1,z=1}
 local function cast(hit,unwritten)
  local a={ped=m.ped,contextRays={}}
  assert(m.fk.contextRay(a,p,q))
  if hit then m:hit(hit,{0,0,1}) end
  m.rayUnwritten=unwritten
  local state=m.fk.contextPoll(a,.016);m.rayUnwritten=nil
  return state,a.contextRays[1].result
 end
 local st,h=cast({.5,.5,.5});eq(st,'done');assert(h.hit)
 st=cast({.9,.1,.5});eq(st,'invalid')
 for _,kind in ipairs({'hit','position','normal'}) do
  st=cast({.5,.5,.5},kind);eq(st,'invalid',kind)
  -- The hit flag mock returns before consuming a queued result. Clear it.
  m.results={}
 end
 st,h=cast(nil);eq(st,'done');assert(not h.hit)
end)
test('P11 no stale ground or water output after native success without full writes',function()
 local m=directMock(1,60)
 local p={x=0,y=0,z=0}
 eq(m.fk.ground(p),-.9)
 for _,k in ipairs({'height','normal'}) do
  m.groundPartial=k;eq(m.fk.ground(p),nil,k);m.groundPartial=nil
 end
 m.groundNormal={.8,.8,1};eq(m.fk.ground(p),nil)
 m.groundNormal={0,0,.94};local g,x,y,z=m.fk.ground(p);eq(g,-.9);assert(math.abs(z-1)<1e-8)
 m.waterHeight=-1.7;eq(m.fk.waterAt(p),-1.7);m.badWaterOut=true;eq(m.fk.waterAt(p),nil)
end)
test('P11 query scratch and empty queue are reused, no per-frame stale buffer allocation',function()
 local m=directMock(1,60)
 local p,q={x=0,y=0,z=0},{x=0,y=1,z=1}
 m.fk.ground(p);m.fk.waterAt(p);local count=m.bufferCreates
 local queue=m.queue()
 for i=1,60 do
  eq(m.fk.ground(p),-.9);m.fk.waterAt(p)
  local a={ped=m.ped,contextRays={}};assert(m.fk.contextRay(a,p,q))
  eq(m.fk.contextPoll(a,.016),'done')
  m:step(nil,1/60)
 end
 eq(m.bufferCreates,count);eq(m.queue(),queue)
end)
test('P11 Handstand and native jump bursts coalesce; fresh deliberate input still works',function()
 local m=directMock(1,60,1)
 m:step('4');assert(untilCondition(m,function()return m.plays==1 end,100))
 for i=1,4 do m:step('4');m:step() end
 eq(#m.queue(),0);waitDone(m);eq(m.plays,1);assert(m:has('SINGLE_MOVE_REPEAT'))
 m:step('4');waitDone(m);eq(m.plays,2)
 local n=directMock(1,60,1);n.noNativeTakeoff=false
 n:step('ADD');assert(untilCondition(n,function()return n.inAir end,100))
 for i=1,4 do n:step('ADD');n:step() end
 eq(#n.queue(),0);waitDone(n);eq(n.jumps,1);assert(n:has('SINGLE_MOVE_REPEAT'))
end)
test('P11 Wall Run repeated key during active native run cannot replay after release',function()
 local m=wallrunMock(1,60,1);m.vy=5;m:step('Y')
 for i=1,20 do
  if m.plays>0 then break end
  if not m.inAir then m.vy=5 end
  m:step(nil,1/60)
 end
 eq(m.plays,1)
 for i=1,4 do m:step('Y');m:step() end
 eq(#m.queue(),0)
 m:frames(180);eq(m.jumps,1);eq(m.plays,1);assert(m:has('SINGLE_MOVE_REPEAT'))
end)
test('P11 dry terrain requires known water result, not a missing or invalid native output',function()
 local m=directMock(1,60)
 local p={x=0,y=0,z=0};local z,wet=m.fk.surface(p);eq(z,-.9);eq(wet,false)
 local w,known=m.fk.waterAt(p);eq(w,nil);eq(known,true)
 m.waterHeight=-.3;m.badWaterOut=true;w,known=m.fk.waterAt(p);eq(w,nil);eq(known,false);eq(m.fk.surface(p),nil)
 m.badWaterOut=false;m.waterHeight=1.0;w,known=m.fk.waterAt(p);eq(w,nil);eq(known,false);eq(m.fk.surface(p),nil)
 m.failNative='WATER::GET_WATER_HEIGHT_NO_WAVES';w,known=m.fk.waterAt(p);eq(w,nil);eq(known,false);eq(m.fk.surface(p),nil)
 m.failNative=nil;m.waterHeight=nil;eq(m.fk.surface(p),-.9)
end)
test('P11 automatic unsafe reset cannot retry named clip indefinitely',function()
 local m=mock();m:simMode();m.manualPhase=true;m:enabled();m:step('NUMPAD4');m:step('4')
 m.delayStop=true;m.water=true;m:frames(200)
 eq(m.stops,3);assert(m.fk.post and m.fk.post.warned)
 m.water=false;m:step('2');eq(#m.queue(),0);eq(m.plays,1)
 m:step('NUMPAD0');eq(m.stops,4)
 m:frames(100);m:step('NUMPAD0');eq(m.stops,4)
 m.delayStop=false;m.playing=false;m.manualPhase=false;m:step()
 m:step('2');waitDone(m);eq(m.plays,2)
end)
test('P11 dry handoff never brakes faster native descent or overrides already observed direction',function()
 local p={x=0,y=0,z=1.2}
 local function state(m)
  m.inAir=true
  return {ped=m.ped,released=true,descending=true,flightVerified=true,stageAge=.02,offset=.9,rig={f={x=0,y=1,z=0}},
   tr={},plan={water=false,dest=-.9,v={x=0,y=3,z=5}},guided={pending=true,t=.7,last=p,observedV={x=0,y=1,z=-2}}}
 end
 local m=directMock(1,60);local a=state(m)
 m.fk.directTransfer(a,p,{x=.2,y=.1,z=-5},false);eq(m.impulses,0)
 local n=directMock(1,60);local b=state(n)
 n.fk.directTransfer(b,p,{x=1.1,y=-.4,z=0},false);eq(n.impulses,1);eq(n.lastImpulse[1],1.1);eq(n.lastImpulse[2],-.4);assert(n.lastImpulse[3]<0)
 local q=directMock(1,60);local c=state(q)
 q.fk.directTransfer(c,p,{x=0,y=0,z=0},false);eq(q.impulses,1);assert(q.lastImpulse[2]<=1.201 and q.lastImpulse[2]>=1.19 and q.lastImpulse[3]<0)
end)
test('Flyroll link uses floor-matched roll phase, same two clips, single recovery award',function()
 for model=1,2 do for _,fps in ipairs({20,30,60,120}) do for _,speed in ipairs({0,1.35,5.8}) do
  local m=directMock(model,fps,2);local dt=1/fps;m.vy=speed
  m:step('3',dt)
  assert(untilCondition(m,function()return m.plays==2 end,240,dt),directLog(m))
  eq(m.clip,'roll');eq(m.playOptions.start_phase,.14);eq(m.playOptions.secondary,false)
  assert(m:has('FLYROLL_LINK_READY') and m:has('FLYROLL_LINK_PLAY'),directLog(m))
  local a=m.state();assert(a and a.flyLink);eq(m.U.award,0)
  waitDone(m,dt)
  assert(m:has('landing roll confirmed'),directLog(m));assert(m.U.award>=195 and m.U.award~=80)
  eq(m.jumps,0);eq(m.poseWrites,0);eq(m.plays,2)
  local stop,play
  for _,e in ipairs(m.events) do
   if e.kind=='stop' and e.clip=='flyroll' then stop=e.tick end
   if e.kind=='play' and e.clip=='roll' then play=e.tick end
  end
  if stop then assert(play and (play-stop)*dt<=.25,model..'/'..fps) end
 end end end
end)
test('Flyroll link cannot award or continue through an obstructed roll runway',function()
 for model=1,2 do for _,fps in ipairs({20,60}) do
  local m=directMock(model,fps,2);local dt=1/fps;m.vy=3.5
  m:step('3',dt)
  assert(untilCondition(m,function()return m.fk.rollArm and m.fk.rollArm.flyLink end,240,dt),directLog(m))
  m.shapeDelay=1
  assert(untilCondition(m,function()local a=m.state();return a and a.kind=='landing-roll' and a.stage=='roll-clear' end,60,dt),directLog(m))
  m:hit({m.x,m.y+.2,-.27},{0,-1,0})
  waitDone(m,dt)
  assert(not m:has('landing roll confirmed') and not m:has('FLYROLL_LINK_PLAY'),directLog(m));eq(m.plays,1);eq(m.poseWrites,0);eq(m.U.award,0)
 end end
end)


test('DS1 supported dry Double Backflip uses a visible loaded set and uncompressed ballistic flight',function()
 for rig=1,2 do for _,fps in ipairs({20,30,60,120}) do
  local m=directMock(rig,fps,2);local dt=1/fps
  m:step('0',dt)
  assert(untilCondition(m,function()local a=m.state();return a and a.guided and a.submitted end,100,dt),directLog(m))
  local a=m.state();assert(a.doubleSet and a.plan.time>1.05 and a.plan.time<1.07 and a.plan.v.z==5.20,directLog(m))
  assert(a.guided.delay>.19 and a.guided.delay<.23 and a.rate>.99 and a.rate<1.08,directLog(m))
  local old=m.arcWrites
  assert(untilCondition(m,function() return m.arcWrites>old end,100,dt),directLog(m))
  assert(m.phase>=.14 and m.phase<=.23,directLog(m))
  waitDone(m,dt)
  assert(m:has('DOUBLE_SET_PLAN') and m:has('native landing confirmed'),rig..'/'..fps..' '..directLog(m))
  assert(m.highest>1.34 and m.highest<1.40 and m.y< -1.5 and m.plays==1 and m.jumps==0,directLog(m))
 end end
end)
test('DS2 stationary double set does not leave ground if support vanishes during the longer loading pose',function()
 for k=1,2 do
  local m=directMock(1,60,2)
  m:step('0')
  assert(untilCondition(m,function()local a=m.state();return a and a.guided and a.submitted end,50),directLog(m))
  if k==1 then m.groundUnavailable=true else m.groundFn=function() return -1.5 end end
  m:frames(30)
  eq(m.arcWrites,0);eq(m.jumps,0);eq(m.impulses,0);assert(m:has('DOUBLE_SET_REJECT'),directLog(m))
 end
end)
test('DS3 longer double set is never added to already airborne or pool-bound trajectories',function()
 local m=directMock(1,60,2);m.z=3.8;m.inAir=true;m.onFoot=false;m.vy=-2;m.vz=-1
 m:step('0');m:frames(8)
 assert(not m:has('DOUBLE_SET_PLAN'));eq(m.jumps,0);eq(m.impulses,0);eq(m.arcWrites,0)
 local n=directMock(1,60,2)
 n.waterHeight=-1.70;n.pool=true;n.groundFn=function(x,y,z)return math.abs(y)<=.32 and -.9 or -4.2 end
 n:step('0');n:frames(5);assert(not n:has('DOUBLE_SET_PLAN'))
 local b=directMock(1,60,2);b.vy=-1.5;b:step('0')
 assert(not b:has('DOUBLE_SET_PLAN'))
end)

local function pool11(model,fps)
 local m=directMock(model,fps,2)
 m.waterHeight=-1.8;m.pool=true
 m.groundFn=function(x,y,z)return math.abs(y)<=.32 and -.9 or -4.2 end
 return m
end
test('P11 water Superman and Overbah release before foot plane, award only measured immersion',function()
 for rig=1,2 do for _,fps in ipairs({20,30,60,120}) do for _,key in ipairs({'N','2'}) do
  local m=pool11(rig,fps);local dt=1/fps
  m:step(key,dt)
  local a=m.state();assert(a and a.plan and a.plan.water,directLog(m))
  assert(untilCondition(m,function()return a.guided~=nil end,40,dt),directLog(m))
  assert(a.plan.time-a.guided.stopT>=.065 and a.plan.time-a.guided.stopT<=.096)
  assert(untilCondition(m,function()return a.waterTouch~=nil end,180,dt),directLog(m))
  assert(m:has('DIRECT_END') and a.guided.ended and not m.playing)
  if a.waterTouch and m.z-m.waterHeight>.43 then
    assert(not m:has('water entry confirmed') and not m:has('WATER_ENTRY'))
  end
  waitDone(m,dt)
  assert(m:has('WATER_ENTRY') and m:has('water entry confirmed'),rig..'/'..fps..'/'..key..' '..directLog(m))
  assert(m.z-m.waterHeight<=.43 or m.swimming)
  assert((m.downWrites or 0)<=1 and m.jumps==0,directLog(m))
  local n=m.arcWrites;local impulses=m.impulses;m:frames(20,dt);eq(m.arcWrites,n);eq(m.impulses,impulses)
 end end end
end)
test('P11 wet feet without immersion time out without splash award or a second restoration',function()
 local m=pool11(2,60);m.lagWaterRoot=true;m:step('N')
 assert(untilCondition(m,function()return m.water end,180,1/60),directLog(m))
 assert(m.state() and m.state().waterTouch and not m:has('water entry confirmed'))
 assert(m.z-m.waterHeight>.42)
 m:frames(70,1/60);assert(m.state()==nil and m:has('WATER_ENTRY_TIMEOUT') and not m:has('water entry confirmed'),directLog(m))
 assert((m.downWrites or 0)<=1)
end)
test('P11 measured faster water descent is not pulled upward to its forecast',function()
 local m=pool11(2,60);local dt=1/60;m:step('N',dt)
 assert(untilCondition(m,function()local a=m.state();return a and a.descending and a.flightVerified and a.guided and a.guided.t>a.plan.v.z/9.81+.015 end,180,dt),directLog(m))
 local a=m.state();assert(a and a.guided and not a.guided.ended)
 local n=m.arcWrites
 m.nextPos=nil;m.z=m.z-.30
 m:step(nil,dt)
 assert(m:has('WATER_REBOUND_AVOIDED') and a.guided.ended and m.arcWrites==n,directLog(m))
 m:frames(50,dt);assert(m.arcWrites==n and (m.downWrites or 0)<=1,directLog(m))
end)
test('P12 Monkey migrates the old Q binding in both layouts without stealing custom keys',function()
 local m=classic(1,1)
 eq(m.profiles.ground.fk_monkey.keyboard,'NUMPAD3')
 m.U.layout(false);eq(m.profiles.ground.fk_monkey.keyboard,'NUMPAD3')
 m.U.layout(true)
 local pr=m.profiles
 pr.ground.fk_monkey.keyboard='Q';pr.ground.fk_monkey.otherKey='Q'
 pr.ground.fk_accuracy.keyboard='NUMPAD3';pr.ground.fk_accuracy.otherKey='NUMPAD3'
 local x=mock({version=3,profiles=pr,display={frs=true}},1,nil,true,true)
 eq(x.profiles.ground.fk_monkey.keyboard,'DIVIDE');eq(x.profiles.ground.fk_monkey.otherKey,'DECIMAL')
 eq(x.profiles.ground.fk_accuracy.keyboard,'NUMPAD3')
 pr.ground.fk_monkey.keyboard='F4';pr.ground.fk_monkey.otherKey=''
 local y=mock({version=3,profiles=pr,display={frs=true}},1,nil,true,true)
 eq(y.profiles.ground.fk_monkey.keyboard,'F4');eq(y.profiles.ground.fk_monkey.otherKey,'')
end)
test('P12 Q no longer triggers Monkey; Numpad3 does with real geometry',function()
 local m=directMock(1,60,1);m.vy=4.6;m.railY=1.6
 m:step('Q');eq(m.plays,0);assert(m.state()==nil)
 m:step('NUMPAD3');waitDone(m)
 assert(m:has('native landing confirmed'),directLog(m));eq(m.clip,'monkey')
end)
test('P12 Q and V are absent from both default keyboard layouts and known V/Q remap preserves pad',function()
 local m=classic(1,1)
 for _,layout in ipairs({true,false,true}) do
  m.U.layout(layout)
  for id,pr in pairs(m.profiles) do for k,b in pairs(pr) do
   assert(b.keyboard~='Q' and b.keyboard~='V',id..'/'..k..'/'..b.keyboard)
  end end
 end
 local old=m.profiles
 local known={{'ground','fk_wallback','V','DECIMAL'},{'freestyle','fk_sideright','Q','NUMPAD3'},
 {'freestyle','fk_layout','V','DECIMAL'},{'tricking','fk_layout','V','DECIMAL'},
 {'wallflips','fk_wallfull','Q','NUMPAD3'},{'wallflips','fk_wallflash','V','DECIMAL'}}
 for _,r in ipairs(known) do
  local b=old[r[1]][r[2]];b.keyboard=r[3];b.otherKey=r[3]
 end
 local x=mock({version=3,monkeyBindingRevision=1,profiles=old,display={frs=true}},1,nil,true,true)
 for _,r in ipairs(known) do
  local b=x.profiles[r[1]][r[2]]
  eq(b.keyboard,r[4]);eq(b.otherKey,r[4]);eq(b.pad,old[r[1]][r[2]].pad)
 end
 x.U.layout(false);x.U.layout(true)
 local restart=mock({version=3,monkeyBindingRevision=1,coverMapBindingRevision=1,profiles=x.profiles,display={frs=true}},1,nil,true,true)
 for _,r in ipairs(known) do
  local b=restart.profiles[r[1]][r[2]]
  eq(b.keyboard,r[4]);eq(b.otherKey,r[4])
 end
 -- A deliberately saved custom V on an unrelated action is not overwritten.
 old.ground.real_jump.keyboard='F4';old.ground.fk_wallback.keyboard='J'
 old.ground.real_jump.otherKey='V';old.ground.fk_wallback.otherKey=''
 local y=mock({version=3,profiles=old,display={frs=true}},1,nil,true,true)
 eq(y.profiles.ground.real_jump.otherKey,'V');eq(y.profiles.ground.fk_wallback.keyboard,'J')
end)
test('P12 V does not trigger a front layout and replacement Decimal does',function()
 local m=directMock(1,60,2)
 m:step('V');eq(m.plays,0);assert(m.state()==nil)
 m:step('DECIMAL');waitDone(m)
 assert(m:has('native landing confirmed'),directLog(m));eq(m.clip,'layout')
end)

local function gradeRunway(m,x,y)
 m.flickSlopeFixture=true
 local n=math.sqrt(1+x*x+y*y)
 m.groundNormal={-x/n,-y/n,1/n}
 m.groundFn=function(px,py,pz)return -.9+x*px+y*py end
end
test('TG1 dry coherent shallow grade supports Flick and RoundAt with measured surface-relative travel',function()
 for rig=1,2 do for _,fps in ipairs({20,30,60,120}) do
  for _,case in ipairs({{'1',-.045},{'1',.045},{'T',-.045},{'T',.045}}) do
   local dt=1/fps;local m=directMock(rig,fps,3)
   gradeRunway(m,.016,case[2])
   m:step(case[1],dt);waitDone(m,dt)
   assert(m:has('FLICK_PLANE') and m:has('ground support confirmed'),rig..'/'..fps..'/'..case[1]..directLog(m))
   assert(math.abs(m.y)>2.2 and math.abs(m.z-case[2]*m.y)<.01,directLog(m))
   eq(m.jumps,0);eq(m.impulses,0)
  end
 end end
end)
test('TG2 shallow slope solver still rejects abrupt ledge, wet lane, excessive grade and mismatched plane',function()
 for k=1,4 do
  local m=directMock(1,60,3);gradeRunway(m,.016,.045)
  if k==1 then m.groundFn=function(x,y,z)return -.9+.016*x+.045*y+(y< -1.1 and -.15 or 0) end
  elseif k==2 then m.waterHeight=-.75
  elseif k==3 then gradeRunway(m,0,.09)
  else m.groundFn=function(x,y,z)return -.9+.016*x+.075*y end end
  m:step('1');m:frames(100)
  eq(m.arcWrites,0);eq(m.jumps,0);eq(m.plays,0)
 end
end)
test('TG3 changed flank or vanished sloped runway cancels motion rather than crossing drop',function()
 for _,side in ipairs({-.28,.28}) do
  local m=directMock(1,60,3);gradeRunway(m,.016,.045)
  m:step('1');assert(untilCondition(m,function()return m.arcWrites>0 end,50),directLog(m))
  m.groundFn=function(x,y,z)return -.9+.016*x+.045*y+(math.abs(x-side)<.03 and -.6 or 0) end
  local before=m.arcWrites
  m:frames(50)
  assert(m:has('FLICK / RUNOUT CHANGED') and not m:has('ground support confirmed'),directLog(m))
  eq(m.arcWrites,before);eq(m.jumps,0);eq(m.impulses,0)
 end
end)


test('TG4 stationary dry aerial chooses shorter fully supported footprint without smaller probes or heading change',function()
 for rig=1,2 do for _,fps in ipairs({20,30,60,120}) do
  local m=directMock(rig,fps,2);local dt=1/fps
  m.groundFn=function(x,y,z)return y>1.40 and y<1.56 and -2.2 or -.9 end
  m:step('8',dt)
  local a=m.state()
  assert(a and a.landingScale and a.plan and not a.plan.water and a.plan.target.y<1.26,directLog(m))
  assert(a.plan.v.z==3.82 and math.abs(a.plan.v.x)<.001,directLog(m))
  waitDone(m,dt)
  assert(m:has('DRY_FOOTPRINT_REPLAN') and m:has('native landing confirmed'),directLog(m))
  assert(m.y>.85 and m.y<1.38);eq(m.jumps,0);eq(m.plays,1)
 end end
end)
test('TG5 footprint replan never accepts unsafe width, unknown probes or a pool destination',function()
 for k=1,3 do
  local m=directMock(1,60,2)
  if k==1 then m.groundFn=function(x,y,z) if math.abs(x)>.20 then return -4 end;return -.9 end
  elseif k==2 then m.groundPartial='height'
  else
   m.waterHeight=-1.8;m.pool=true;m.groundFn=function(x,y,z)return y>.32 and -4.2 or -.9 end
  end
  m:step('8');waitDone(m)
  assert(not m:has('DRY_FOOTPRINT_REPLAN'),directLog(m))
  if k<3 then eq(m.plays,0);eq(m.arcWrites,0) end
 end
end)

test('P12 repeated Front Pike B taps never queue or re-launch before genuine ground recovery',function()
 for model=1,2 do for _,fps in ipairs({20,30,60,120}) do
  local dt=1/fps;local m=directMock(model,fps,2)
  m:step('B',dt);assert(untilCondition(m,function()return m.plays==1 end,100,dt),directLog(m))
  for i=1,5 do m:step('B',dt);m:step(nil,dt) end
  eq(#m.queue(),0);waitDone(m,dt);eq(m.plays,1)
  assert(m:has('SINGLE_MOVE_REPEAT'))
  -- Just-finished clip still owns the pose during an unexpected air flag.
  local pike=m.fk.pikeRecovery;assert(pike)
  m.inAir=true;m.onFoot=false;m.z=m.z+.4;m.vz=-.3;m.vy=2
  m:step('B',dt);eq(m.plays,1);assert(m:has('PIKE_REPEAT_REJECT'))
  m.inAir=false;m.onFoot=true;m.vz=0;m.vy=0;m.z=0
  m:frames(4,dt);assert(not m.fk.pikeRecovery,directLog(m))
  m:step('B',dt);waitDone(m,dt);eq(m.plays,2)
 end end
end)
test('P12 first-step native air flag is overridden only by fresh physical terrain support',function()
 for rig=1,2 do
  local m=directMock(rig,60,2)
  m:step('B');assert(untilCondition(m,function()local a=m.state();return a and a.guided and a.submitted end,100,1/60),directLog(m))
  local a=m.state();local d=a.guided;assert(d.prepareSupport)
  m.groundNormal={0,-.371390676,.92847669};m.groundFn=function(x,y,z)return -.9+.4*y end
  d.prepareSupport.nx=0;d.prepareSupport.ny=-.371390676;d.prepareSupport.nz=.92847669
  a.observed=true;a.clipAge=.12
  local p={x=m.x,y=m.y,z=m.z};local v={x=0,y=0,z=0}
  assert(m.fk.prepareTerrainContact(a,p,v,.14),directLog(m))
  assert(not m.fk.prepareTerrainContact(a,{x=p.x,y=p.y,z=p.z+.18},v,.14))
  assert(not m.fk.prepareTerrainContact(a,p,{x=0,y=0,z=1},.14))
  assert(not m.fk.prepareTerrainContact(a,p,v,.27))
  m.groundFn=function()return -2.2 end
  assert(not m.fk.prepareTerrainContact(a,p,v,.14))
 end
end)
test('WF12 wall flash from Parkour clears measured ground brake and full body approach on both rigs',function()
 for model=1,2 do for _,fps in ipairs({20,30,60,120}) do
  local m=directMock(model,fps,1);local dt=1/fps;m.wallY=1.12;m.vy=4.6
  m:step('B',dt);waitDone(m,dt)
  assert(m:has('WALL_BRAKE') and m:has('WALL_ENTRY_CLEAR') and m:has('WALL_LOCAL_PLANT') and m:has('WALL_PUSH') and m:has('native landing confirmed'),model..'/'..fps..'\n'..directLog(m))
  eq(m.clip,'wallflash');eq(m.jumps,0)
  local brake,play
  for _,e in ipairs(m.events) do if e.kind=='impulse' and not brake then brake=e.tick elseif e.kind=='play' then play=e.tick end end
  assert(brake and play and brake<play)
 end end
end)
test('WF12 body pipe and unobserved ground brake prevent primary wall launch',function()
 for model=1,2 do for _,fps in ipairs({20,30,60,120}) do
  for _,bad in ipairs({'pipe','ignored brake'}) do
   local m=directMock(model,fps,1);local dt=1/fps;m.wallY=1.12;m.vy=4.6
   if bad=='pipe' then m.entryPipe=true else m.suppressImpulse=true;m.wallBrakeIgnoredRun=true end
   m:step('B',dt);waitDone(m,dt)
   eq(m.plays,0);eq(m.jumps,0);eq(m.arcWrites,0)
   assert(m:has(bad=='pipe' and 'WALL_ENTRY_BLOCKED' or 'WALL / RUN-UP BRAKE LOST'),bad..'\n'..directLog(m))
   assert(not m:has('WALL_PUSH') and not m:has('native landing confirmed'))
  end
 end end
end)
test('WF12 both flat facades and local walls must supply actual limb support; body overlap stops ascent',function()
 for _,bad in ipairs({'missing flat limb','body penetration'}) do
  local m=directMock(2,60,1);m.wallY=1.12;m.vy=4.6
  if bad=='missing flat limb' then m.noLocalPlant=true else m.wallBodyIntrusion=true end
  m:step('B');waitDone(m)
  assert(m:has('WALL_ENTRY_CLEAR') and not m:has('WALL_PUSH') and not m:has('completed verified chain'),bad..'\n'..directLog(m))
  assert(m:has(bad=='missing flat limb' and 'WALL / FIRST FOOT NOT CONFIRMED' or 'WALL_BODY_REJECT'),directLog(m))
  eq(m.jumps,0)
 end
end)
test('WF12 actual ragdoll remains an unsafe state; no extra push or score',function()
 local m=directMock(2,60,1);m.wallY=1.12;m.vy=4.6
 m:step('B')
 assert(untilCondition(m,function()return m.plays==1 end,90),directLog(m))
 m.ragdoll=true;m:frames(10)
 assert(m:has('unsafe character state') and not m:has('WALL_PUSH') and not m:has('completed verified chain'),directLog(m))
 eq(m.jumps,0)
end)
test('WF12 delayed local plant results are collected before next supported step',function()
 for model=1,2 do for _,fps in ipairs({30,60,120}) do for _,key in ipairs({'DECIMAL','7','6'}) do
  local m=directMock(model,fps,5);local dt=1/fps;m.wallY=1.12;m.vy=4.6;m.wallPlantDelay=1
  m:step(key,dt);waitDone(m,dt)
  assert(m:has('WALL_LOCAL_PLANT') and m:has('WALL_PUSH') and m:has('native landing confirmed'),model..'/'..fps..'/'..key..'\n'..directLog(m))
 end end end
end)
test('P12 recovery handoff limits only synthetic dry trick carry on verified runway',function()
 local p={x=0,y=0,z=.35}
 local function state(m)
  m.inAir=true
  return {ped=m.ped,released=true,descending=true,flightVerified=true,fromGround=true,approach=5.2,age=.9,stageAge=.02,offset=.9,
   rig={f={x=0,y=1,z=0},right={x=1,y=0,z=0}},tr={clip='fk_superman'},plan={water=false,dest=-.9,v={x=0,y=7,z=5}},
   guided={pending=true,t=.9,last=p,observedV={x=0,y=7,z=-3}}}
 end
 for _,mode in ipairs({'released','keyboard','controller','native','unsupported'}) do
  local m=directMock(1,60);local a=state(m)
  if mode=='keyboard' then m.held={W=true} elseif mode=='controller' then m.connected=true;m.padAxes.LY=.6
  elseif mode=='unsupported' then m.groundFn=function(x,y,z) return y>.1 and -2 or -.9 end end
  local v=mode=='native' and {x=1.1,y=-.4,z=0} or {x=0,y=0,z=0}
  m.fk.directTransfer(a,p,v,false);eq(m.impulses,1);assert(m.lastImpulse[3]<0)
  if mode=='released' then assert(m.lastImpulse[2]>1.8 and m.lastImpulse[2]<=1.9)
  elseif mode=='keyboard' or mode=='controller' then assert(math.abs(m.lastImpulse[2]-5.2)<.001)
  elseif mode=='native' then eq(m.lastImpulse[1],1.1);eq(m.lastImpulse[2],-.4);assert(not a.guided.dryCarry)
  else eq(m.lastImpulse[2],7) end
  if mode~='native' then assert(a.guided.dryCarry) end
 end
end)
test('P12 recovery contact settles only proven synthetic carry with released controls',function()
 local p={x=0,y=0,z=0}
 for _,mode in ipairs({'settle','keyboard','controller','unknown','native','reverse','fast','water','perch','roll','air','support'}) do
  local m=directMock(1,60)
  local a={ped=m.ped,released=true,landed=true,descending=true,flightVerified=true,fromGround=true,age=1.05,stageAge=.1,offset=.9,
   tr={clip='fk_superman'},plan={water=false,dest=-.9},guided={dryCarry={x=0,y=5,z=0,age=.9}}}
  local v={x=0,y=5,z=0}
  if mode=='keyboard' then m.held={W=true} elseif mode=='controller' then m.connected=true;m.padAxes.LX=.6
  elseif mode=='unknown' then m.connected=true;m.axisError=true elseif mode=='native' then a.guided.dryCarry=nil
  elseif mode=='reverse' then v.y=-5 elseif mode=='fast' then v.y=9 elseif mode=='water' then a.plan.water=true
  elseif mode=='perch' then a.plan.perch=true elseif mode=='roll' then a.tr.intoRoll=true elseif mode=="air" then m.inAir=true
  elseif mode=='support' then m.groundZ=-1.3 end
  m.fk.recoveryAfterContact(a,p,v);m.fk.recoveryAfterContact(a,p,v)
  if mode=='settle' then eq(m.impulses,1);eq(m.lastImpulse[2],2.2);eq(m.lastImpulse[3],0);assert(a.guided.drySettled)
  else eq(m.impulses,0) end
 end
end)
test('P16 compares stable and preview versions numerically, rejecting non-release tags',function()
 local m=mock()
 assert(m.U.releaseNewer('v0.35.2-preview.17','0.35.2-preview.16'))
 assert(m.U.releaseNewer('v0.35.2','0.35.2-preview.16'))
 assert(not m.U.releaseNewer('v0.35.2-preview.9','0.35.2-preview.16'))
 assert(not m.U.releaseNewer('v0.35.1','0.35.2-preview.16'))
 assert(not m.U.releaseNewer('v0.35.2-preview.16','0.35.2-preview.16'))
 assert(not m.U.releaseNewer('v0.35.2-preview.17; bad','0.35.2-preview.16'))
end)
test('Public 0.0.1 startup notice appears once while RUNVI is disabled, with no gameplay writes',function()
 local m=mock();m:simMode()
 m:frames(100,1/60)
 assert(m.U.startup.done and m.U.startup.remaining>0)
 m.render()
 assert(m.U.startup.painted)
 assert(table.concat(m.hudTexts,' '):find('0.0.1',1,true))
 eq(m.plays,0);eq(m.impulses,0);eq(m.arcWrites,0)
 m:frames(600,1/60);eq(m.U.startup.remaining,0)
 m.render();assert(m.U.startup.done)
end)
test('Public 0.0.1 startup update displays only genuine newer release and never repeats native fallback',function()
 local m=mock();m:simMode();m.hudAvailable=false
 m.U.startupRead=function()m.U.startup.latest='0.0.2' end
 m:frames(230,1/60)
 assert(m.U.startup.nativeSent and m.U.startup.nativeId)
 local n=#m.notices
 assert(table.concat(m.notices,' '):find('0.0.2',1,true))
 m:frames(500,1/60);eq(#m.notices,n)
 local q=mock();q.U.settings.startup=false;q:frames(200,1/60)
 eq(q.U.startup.remaining,0);assert(q.U.startup.done)
end)
test('Public 0.0.1 ignores stale, future, malformed and wrong repository release data',function()
 local m=mock()
 local record={repo='LittleBitUA/RUNVI',channel='public-v1',latest='v0.0.2',checkedAt=1800000000}
 eq(m.U.startupRelease(record,1800000001),'0.0.2')
 eq(m.U.startupRelease(record,1800086401),nil)
 eq(m.U.startupRelease(record,1799999699),nil)
 record.repo='SomeOther/RUNVI';eq(m.U.startupRelease(record,1800000001),nil)
 record.repo='LittleBitUA/RUNVI';record.latest='v0.0.1';eq(m.U.startupRelease(record,1800000001),nil)
 record.latest='v0.0.2';record.checkedAt='1800000000';eq(m.U.startupRelease(record,1800000001),nil)
 record.checkedAt=1800000000;record.channel=nil;record.latest='v0.35.1';eq(m.U.startupRelease(record,1800000001),nil)
end)
test('Public 0.0.1 normal startup announces installed upgrade only when prior seen version is older',function()
 local m=mock();m.startupSeen='0.35.2-preview.19';m:frames(100,1/60)
 assert(m.U.startup.installedUpdate);eq(m.startupSeen,'0.0.1')
 m.render();assert(table.concat(m.hudTexts,' '):find('updated to',1,true))
 local n=mock();n.startupSeen='0.0.1';n:frames(100,1/60)
 assert(not n.U.startup.installedUpdate)
end)
test('P13 Tsukahara radians in real-log heading directions and early native release',function()
 for _,fps in ipairs({30,60}) do for _,angle in ipairs({-1.02,-1.85,2.44,-1.69,0}) do
  local m=directMock(2,fps,2);local dt=1/fps
  m.fx=-math.sin(angle);m.fy=math.cos(angle);m.headingDelay=true;m.lockPrimary=true;m.naturalAt=.904
  m:step('4',dt);waitDone(m,dt)
  assert(m:has('PIVOT_HEADING') and m:has('PIVOT_OBSERVED') and m:has('native landing confirmed'),fps..'/'..angle..'\n'..directLog(m))
  assert(m.fx*math.sin(angle)-m.fy*math.cos(angle)>.99)
  assert(m.headingWrites and #m.headingWrites>4)
  local previous=angle
  for _,w in ipairs(m.headingWrites) do
   assert(w.value>=0 and w.value<=2*math.pi+.0001 and w.phase>=.44 and w.phase<=.84)
   local delta=m.fk.headingDelta(w.value,previous)
   assert(delta>=-.001 and delta<.65,'unexpected heading discontinuity '..delta)
   previous=w.value
  end
  eq(m.jumps,0);eq(m.plays,1);eq(m.poseWrites,0)
 end end
end)
test('P13 pivot can use an independently identified degree ABI; inconsistent heading rejects',function()
 local m=directMock(1,60,2);local a=-.74
 m.headingLegacyDegrees=true;m.fx=-math.sin(a);m.fy=math.cos(a);m.vx=m.fx*5.8;m.vy=m.fy*5.8
 m:step('4');waitDone(m)
 assert(m:has('deg raw=') and m:has('native landing confirmed'),directLog(m))
 assert(m.fx*math.sin(a)-m.fy*math.cos(a)>.99)
 local n=directMock(2,60,2);n.headingBias=10;n:step('4');n:frames(60)
 eq(n.plays,0);assert(not n:has('native landing confirmed') and n:has('PIVOT_HEADING_REJECT'))
end)
test('P13 pivot refuses ignored heading and still rejects genuine premature clip loss',function()
 local m=directMock(2,30,2);m.rejectHeading=true;m:step('4',1/30);waitDone(m,1/30)
 assert(m:has('heading change not observed') and not m:has('native landing confirmed'),directLog(m))
 local q=directMock(2,60,2);q.naturalAt=.70;q:step('4');waitDone(q)
 assert(not q:has('native landing confirmed') and q:has('animation lost before recovery'),directLog(q))
 eq(q.jumps,0)
end)
test('WC13 contextual direct flips from rest: all 16 authored tricks, both rigs and four frame rates',function()
 for _,key in ipairs({'0','DECIMAL','B','1','2','3','4','5','6','7','8','9','NUMPAD3','E','R','T'}) do
  for model=1,2 do for _,fps in ipairs({20,30,60,120}) do
   local m=directMock(model,fps,5);local dt=1/fps;m.wallY=.98;m.vy=0
   m:step(key,dt);waitDone(m,dt)
   assert(m:has('WALL_ENTRY_CLEAR') and m:has('WALL_LOCAL_PLANT') and m:has('WALL_PUSH') and m:has('native landing confirmed'),key..'/'..model..'/'..fps..'\n'..directLog(m))
   eq(m.jumps,0);m:step(nil,dt);assert(not m.blocks[0xFDA83190])
  end end
 end
end)
test('WC13 near wall at rest or walking: bounded automatic entry, no run-up needed',function()
 for model=1,2 do for _,fps in ipairs({20,30,60,120}) do for _,d in ipairs({.38,.52,.80,1.35,1.72}) do
  local m=directMock(model,fps,1);local dt=1/fps;m.wallY=d;m.vy=d>.60 and .75 or 0
  m:step('B',dt);waitDone(m,dt)
  assert(m:has('WALL_PUSH') and m:has('native landing confirmed'),model..'/'..fps..'/'..d..'\n'..directLog(m))
  eq(m.jumps,0)
 end end end
end)
test('WC13 side-facing contextual cone aligns to the real wall and repeats full contact probes',function()
 for model=1,2 do for _,fps in ipairs({30,60,120}) do for _,angle in ipairs({-48,25,48}) do
  local m=directMock(model,fps,1);local dt=1/fps;m.wallY=1.0;m.vy=0
  m.wallContextExact=true;m.heading=angle;m.fx=-math.sin(math.rad(angle));m.fy=math.cos(math.rad(angle))
  m:step('B',dt);waitDone(m,dt)
  assert(m:has('WALL_CONTEXT_ALIGN') and m:has('WALL_PUSH') and m:has('native landing confirmed'),angle..'/'..model..'/'..fps..'\n'..directLog(m))
  assert(math.abs((m.heading+180)%360-180)<2);eq(m.jumps,0)
 end end end
end)
test('WC13 held movement cannot replace an owned contextual wall step',function()
 for model=1,2 do for _,fps in ipairs({20,30,60,120}) do
   local m=directMock(model,fps,1);local dt=1/fps;m.wallY=1.67;m.vy=3.8;m.wallHoldRun=3.8;m.held={W=true}
   m:step('B',dt)
   assert(untilCondition(m,function()return m.blocks[0xFDA83190] end,8,dt),directLog(m))
   assert(m.blocks[0xFDA83190] and m.blocks[0x4D8FB4C1] and m.blocks[0x8FFC75D6] and not m.blocks[0x9959A6F0])
   waitDone(m,dt);assert(m:has('WALL_PUSH') and m:has('native landing confirmed'),model..'/'..fps..'\n'..directLog(m))
   m.held={};m:step(nil,dt);assert(not m.blocks[0xFDA83190])
 end end
end)
test('WC13 contextual no wall, too near/far/behind, blocked body path and unavailable input do not launch',function()
 for _,bad in ipairs({'no wall','near','far','behind','pipe','input'}) do
  local m=directMock(1,60,1);m.wallY=bad=='near' and .27 or bad=='far' and 2.6 or 1.0;m.vy=0
  if bad=='no wall' then m.wallY=nil
  elseif bad=='behind' then m.heading=120;m.fx=-math.sin(math.rad(120));m.fy=math.cos(math.rad(120));m.wallContextExact=true
  elseif bad=='pipe' then m.entryPipe=true
  elseif bad=='input' then m.rejectNative='PAD::DISABLE_CONTROL_ACTION' end
  m:step('B');m:frames(60)
  eq(m.plays,0);eq(m.jumps,0);eq(m.arcWrites,0)
  assert(not m:has('WALL_PUSH') and not m.blocks[0xFDA83190],bad..'\n'..directLog(m))
 end
end)
test('WC13 real radian wall heading and delayed native observation; ignored heading stops safely',function()
 for _,legacy in ipairs({false,true}) do for _,delay in ipairs({0,2}) do
  local m=directMock(2,60,1);m.wallY=.96;m.wallContextTilt=25;m.headingLegacyDegrees=legacy
  m.heading=65;m.fx=-math.sin(math.rad(65));m.fy=math.cos(math.rad(65));m.vy=0;m.headingDelay=delay>0
  if delay>0 then
   local advance=m.advance;local left=delay
   m.advance=function(self,dt)
    if self.pendingHeading and left>0 then local q=self.pendingHeading;self.pendingHeading=nil;advance(self,dt);self.pendingHeading=q;left=left-1
    else advance(self,dt) end
   end
  end
  m:step('B');waitDone(m)
  assert(m:has('WALL_CONTEXT_HEADING') and m:has('WALL_CONTEXT_ALIGN') and m:has('WALL_PUSH') and m:has('native landing confirmed'),tostring(legacy)..'/'..delay..'\n'..directLog(m))
  assert(math.abs((m.heading-25+180)%360-180)<1)
  assert(#m.headingWrites==1 and math.abs(m.headingWrites[1].value-(legacy and 25 or math.rad(25)))<.015)
 end end
 local n=directMock(1,60,1);n.wallY=1;n.wallContextTilt=25;n.heading=65;n.fx=-math.sin(math.rad(65));n.fy=math.cos(math.rad(65));n.rejectHeading=true
 n:step('B');n:frames(80);eq(n.plays,0);eq(n.arcWrites,0)
 assert(n:has('WALL / ALIGNED CONTACT LOST') and not n:has('WALL_PUSH') and #n.headingWrites==1,directLog(n))
end)

-- Cases reproduce P12's first-step log pattern: observed primary load,
-- dry supported start, native air=false, measured small root bob.
local function nativeBob(m,case)
 m.nativeLoadCase=function(self,dt)
  local a=self.state()
  if not a or not a.guided or not a.plan then return end
  local o=a.plan.origin
  self.x=o.x+(case.dx or 0)
  self.y=o.y+(case.dy or 0)
  local g=self.groundFn and self.groundFn(self.x,self.y,self.z) or self.groundZ
  self.z=g+a.offset+case.gap
  self.vx=0;self.vy=0;self.vz=case.vz
  self.inAir=case.air==true;self.onFoot=not self.inAir
 end
end
test('NL13 P12 Overbah, Superman, Side Left and Double Backflip loading bob transitions from measured support',function()
 local cases={{key='2',gap=.108,vz=1.09,clip='overbah'},
  {key='N',gap=.038,vz=1.30,clip='superman'},
  {key='N',gap=.036,vz=1.04,clip='superman'},
  {key='Z',gap=-.033,vz=-.92,clip='sideleft'},
  {key='Z',gap=.037,vz=.92,clip='sideleft'},
  {key='0',gap=.086,vz=.24,clip='doubleback'},
  {key='0',gap=.100,vz=.23,clip='doubleback'}}
 for rig=1,2 do for _,fps in ipairs({30,60}) do for _,case in ipairs(cases) do
  local m=directMock(rig,fps,2);local dt=1/fps
  -- A dry ledge takeoff with a valid destination lower than source matches
  -- the recorded Side Left cases and exercises non-flat landing clocks.
  if case.clip=='sideleft' then m.groundFn=function(x,y,z)return x<-.58 and -2.8 or -.9 end end
  nativeBob(m,case)
  m:step(case.key,dt)
  assert(untilCondition(m,function()return m.arcWrites>0 end,70,dt),case.clip..'/'..rig..'/'..fps..directLog(m))
  local a=m.state();assert(a.guided.nativeLoad and m:has('DIRECT_NATIVE_LOAD'),directLog(m))
  local nominal=a.plan.origin.z+a.plan.v.z*a.guided.t-4.905*a.guided.t*a.guided.t
  assert(math.abs(a.guided.requested.z-nominal)<.001,'first step outside checked arc '..directLog(m))
  assert(a.guided.requested.z>=m.z-.001,'first step snaps down '..directLog(m))
  m.nativeLoadCase=nil
  waitDone(m,dt)
  assert(m:has('native landing confirmed'),case.clip..'/'..rig..'/'..fps..directLog(m))
  eq(m.jumps,0);eq(m.plays,1)
 end end end
end)
test('NL13 supported uphill early loading with native XY carry retains the measured first height',function()
 for rig=1,2 do
  local m=directMock(rig,30,2);local dt=1/30
  local slope=.72;local n=math.sqrt(1+slope^2)
  m.groundNormal={0,-slope/n,1/n}
  m.groundFn=function(x,y,z)return -.9+slope*math.min(.80,math.max(-.80,y)) end
  m.nativeLoadTerrain=true;m.vy=4.5;m.vz=2.27
  nativeBob(m,{gap=.04,vz=1.30,dy=.20})
  m:step('N',dt)
  assert(untilCondition(m,function()return m.arcWrites>0 end,70,dt),directLog(m))
  local a=m.state();assert(a.guided.nativeLoad and a.guided.requested.z>=m.z-.001,directLog(m))
  m.nativeLoadCase=nil
 end
end)
test('NL13 real air, missing floor, changed plane, absent live foot and high root rise still reject before motion',function()
 for _,bad in ipairs({'air','floor','plane','foot','rise','speed'}) do
  local m=directMock(1,60,2)
  m:step('2')
  assert(untilCondition(m,function()return m.plays==1 end,30),directLog(m))
  nativeBob(m,{gap=bad=='rise' and .27 or .11,vz=bad=='speed' and 2.4 or 1.09,air=bad=='air'})
  if bad=='floor' then m.groundUnavailable=true
  elseif bad=='plane' then m.groundNormal={0,-.6,.8}
  elseif bad=='foot' then m.noLoadingFeet=true end
  m:frames(30)
  eq(m.arcWrites,0,bad);eq(m.jumps,0);eq(m.impulses,0)
  assert(not m:has('DIRECT_NATIVE_LOAD') and not m:has('native landing confirmed'),bad..directLog(m))
 end
end)

test('NL13 overhead blocks the prechecked nominal path and no loading exception bypasses it',function()
 for rig=1,2 do
  local m=directMock(rig,60,2)
  m.loadingCeiling=1.45
  nativeBob(m,{gap=.108,vz=1.09})
  m:step('2')
  m:frames(70)
  assert((m.loadingCeilingHits or 0)>0,directLog(m))
  eq(m.arcWrites,0);eq(m.plays,0);eq(m.jumps,0);eq(m.impulses,0)
  assert(not m:has('DIRECT_NATIVE_LOAD') and not m:has('native landing confirmed'),directLog(m))
 end
end)

test('P15 Flick retimed through real bilateral hand plant, 2 rigs at 4 frame rates',function()
 for rig=1,2 do for _,fps in ipairs({20,30,60,120}) do
  local m=directMock(rig,fps,3);local dt=1/fps;m:step('1',dt);waitDone(m,dt)
  assert(m:has('src=1250') and m:has('FLICK_PALMS') and m:has('ground support confirmed'),rig..'/'..fps..directLog(m))
  assert(m.playOptions.duration_ms>=1390)
  eq(m.jumps,0);eq(m.impulses,0)
 end end
end)
test('P15 Flick refuses missing bilateral palm contact, without pretending successful geometry',function()
 for rig=1,2 do for _,fps in ipairs({20,30,60,120}) do
  local m=directMock(rig,fps,3);m.badFlickPalm=true
  m:step('1',1/fps);waitDone(m,1/fps)
  assert(m:has('FLICK / PALM SUPPORT UNCONFIRMED') and not m:has('ground support confirmed'),directLog(m))
  eq(m.jumps,0);eq(m.impulses,0)
 end end
end)
test('P15 Flick input bursts crossing another owner reserve one Flick',function()
 for rig=1,2 do
  local m=directMock(rig,60,3);m:step('2')
  assert(untilCondition(m,function()return m.plays==1 end,80),directLog(m))
  for _=1,4 do m:step('1');m:step() end
  eq(#m.queue(),1);assert(m:has('LINK_REPEAT'),directLog(m))
 end
end)
test('P15 Flick waits for settled ground and does not start during residual bob',function()
 local m=directMock(1,60,3)
 -- Raw engine z motion following a prior owner can be nonzero even if on foot.
 m.vz=.30;m:step('1')
 eq(m.plays,0)
 assert(m:has('FLICK / WAIT FOR GROUND SETTLE'),directLog(m))
 m.vz=0
 m:frames(8)
 -- If buffered, it may start after stable observations; never duplicate.
 assert(m.plays<=1)
end)

test('WS15 real lateral anchors recover central low/high opening without abandoning limb contact',function()
 for rig=1,2 do for _,fps in ipairs({30,60,120}) do
  local m=directMock(rig,fps,5);local dt=1/fps;m.wallY=.96;m.wallOffsetOpening=true;m.wallContextExact=true
  m:step('0',dt);waitDone(m,dt)
  assert(m:has('WALL_SCAN_MASK') and m:has('L=0') and m:has('H=0') and m:has('WALL_LOCAL_PLANT') and m:has('WALL_PUSH'),directLog(m))
  assert(m:has('native landing confirmed'),directLog(m))
 end end
end)
test('WS15 bounded fan retains actual side anchors while aligning offset facades',function()
 for _,angle in ipairs({-48,48}) do
  local m=directMock(2,60,5);m.wallY=.96;m.wallOffsetOpening=true;m.wallContextExact=true
  m.heading=angle;m.fx=-math.sin(math.rad(angle));m.fy=math.cos(math.rad(angle))
  m:step('0');waitDone(m)
  assert(m:has('WALL_CONTEXT_MASK') and m:has('WALL_CONTEXT_ALIGN') and m:has('WALL_LOCAL_PLANT') and m:has('WALL_PUSH'),directLog(m))
 end
end)
test('WS15 no tall anchors, an offset parallel upper plane and missing limb contact cannot launch',function()
 for _,mode in ipairs({'short','disconnected','plant'}) do
  local m=directMock(2,60,5);m.wallY=.96;m.wallOffsetOpening=true;m.wallContextExact=true
  if mode=='short' then m.wallTest='low' elseif mode=='disconnected' then m.wallBrokenVertical=true else m.noLocalPlant=true end
  m:step('0');waitDone(m)
  assert(not m:has('WALL_PUSH') and not m:has('native landing confirmed'),mode..'\n'..directLog(m))
  assert(m:has('WALL_SCAN_MASK'))
 end
end)

test('W15 confirmed wall plants yield one native recoil, never a synthetic aerial root or zero velocity',function()
 for model=1,2 do for _,fps in ipairs({20,30,60,120}) do
  local m=directMock(model,fps,5);local dt=1/fps;m.wallY=.98
  m:step('0',dt)
  assert(untilCondition(m,function()return m:has('WALL_PUSH') end,100,dt),directLog(m))
  local n=m.arcWrites;local k=m.impulses
  waitDone(m,dt)
  assert(m:has('WALL_NATIVE_RECOIL') and m:has('native landing confirmed'),directLog(m))
  eq(m.arcWrites,n);eq(m.impulses,k);eq(m.wallPostCoords,nil);eq(m.wallPostZero,nil)
 end end
end)
test('W15 native recoil lost after confirmation abandons ownership without another push',function()
 local m=directMock(2,60,5);m.wallY=.98;m:step('E')
 assert(untilCondition(m,function()return m:has('WALL_NATIVE_RECOIL') end,120),directLog(m))
 local n,k=m.arcWrites,m.impulses
 m.wallSecondarySuppressed=true
 waitDone(m)
 assert(m:has('WALL_NATIVE_RECOIL_INTERRUPTED') and not m:has('native landing confirmed'),directLog(m))
 eq(m.arcWrites,n);eq(m.impulses,k);assert(not m.playing)
end)
test('W17 primary lock does not consume recoil after confirmed named release',function()
 for model=1,2 do for _,fps in ipairs({20,30,60,120}) do
  local m=directMock(model,fps,5);m.wallY=.98;m.nativeWallRecoils=false;m.lockPrimary=true
  local dt=1/fps;m:step('0',dt);waitDone(m,dt)
  assert(m:has('WALL_RELEASE_REQUEST') and m:has('WALL_RELEASE_CONFIRMED') and m:has('WALL_NATIVE_RECOIL') and m:has('WALL_AIR_RESUME') and m:has('native landing confirmed'),model..'/'..fps..'\n'..directLog(m))
  eq(m.wallPushWrites,1);eq(m.wallPushPlaying,false);eq(m.plays,2);eq(m.wallPostCoords,nil);eq(m.wallPostZero,nil)
 end end
end)
test('W17 rejected recoil after release cannot be reissued or resumed',function()
 local m=directMock(2,60,5);m.wallY=.98;m.lockPrimary=true
 m:step('E');assert(untilCondition(m,function()local a=m.state();return a and a.stage=='wall-release' end,120),directLog(m))
 m.suppressImpulse=true
 assert(untilCondition(m,function()return m:has('WALL_PUSH') end,30),directLog(m))
 local n,k=m.arcWrites,m.impulses;waitDone(m)
 assert(m:has('WALL_NATIVE_RECOIL_LOST') and not m:has('native landing confirmed'),directLog(m))
 eq(m.wallPushWrites,1);eq(m.plays,1);eq(m.arcWrites,n);eq(m.impulses,k)
 assert(not m.playing and not m.blocks[0xFDA83190])
end)
test('W17 unconfirmed or delayed primary stop never authorizes recoil',function()
 for _,bad in ipairs({'stop suppression','surface drift','native fall'}) do
  local m=directMock(2,60,5);m.wallY=.98;m.lockPrimary=true
  m:step('0')
  if bad=='stop suppression' then m.delayStop=true end
  assert(untilCondition(m,function()local a=m.state();return a and a.stage=='wall-release' end,120),directLog(m))
  if bad=='surface drift' then m.x=m.x+.25 elseif bad=='native fall' then m.vz=-2.3 end
  local n,k=m.arcWrites,m.impulses
  if bad=='stop suppression' then
   m:frames(20);assert(not m.state() and m:has('WALL / PRIMARY RELEASE TIMEOUT'),directLog(m))
   -- Simulate the game eventually relinquishing its old named task; the
   -- release barrier outlives the rejected action, and never replays it.
   m.delayStop=false;m.playing=false
  end
  waitDone(m)
  assert(not m:has('WALL_PUSH') and not m:has('native landing confirmed'),bad..'\n'..directLog(m))
  eq(m.arcWrites,n);eq(m.impulses,k);eq(m.wallPushWrites,nil)
 end
end)

-- P17 actual releases retained a grounded report for one frame after the
-- named task was gone. This fixture discards any early native impulse,
-- rather than assuming successful return means physical motion.
test('W18 observed native air after named release permits one real recoil, 2 rigs and 4 FPS',function()
 for model=1,2 do for _,fps in ipairs({20,30,60,120}) do
  local m=directMock(model,fps,5);m.wallY=.98;m.wallAirLag=2;m.wallReportFoot=model==2;m.lockPrimary=true
  local dt=1/fps;m:step('1',dt);waitDone(m,dt)
  assert(m:has('WALL_RELEASE_CONFIRMED') and m:has('WALL_AIR_WAIT') and m:has('WALL_AIR_CONFIRMED') and m:has('WALL_NATIVE_RECOIL') and m:has('native landing confirmed'),model..'/'..fps..'\n'..directLog(m))
  eq(m.wallPushWrites,1);eq(m.wallPushPlaying,false);eq(m.wallPushAir,true);eq(m.wallLagConsumed,nil);eq(m.wallPostCoords,nil);eq(m.wallPostZero,nil)
 end end
end)
test('W18 exact twelve live release and next-native-air deltas permit only a single timely push',function()
 -- dt values in seconds from FRAME log; last observed native release
 -- took .031 + .0728 = .104s with a substantial but bounded descent.
 for _,r in ipairs({{'1',.030,.0308},{'1',.030,.0301},{'1',.028,.0270},
  {'2',.030,.0301},{'3',.028,.0259},{'1',.031,.0313},{'2',.031,.0322},
  {'3',.033,.0329},{'4',.033,.0312},{'5',.031,.0314},{'6',.075,.0270},{'6',.031,.0728}}) do
  local m=directMock(2,30,5);m.wallY=.98;m.wallAirLag=2;m.wallReportFoot=true;m.lockPrimary=true
  m:step(r[1],1/30)
  assert(untilCondition(m,function()local a=m.state();return a and a.stage=='wall-release' end,120,1/30),directLog(m))
  local n,k=m.arcWrites,m.impulses
  m:step(nil,r[2]);assert(m:has('WALL_AIR_WAIT'),directLog(m))
  eq(m.impulses,k);eq(m.wallPushWrites,nil)
  m:step(nil,r[3]);assert(m:has('WALL_AIR_CONFIRMED') and m:has('WALL_PUSH'),directLog(m))
  eq(m.wallPushWrites,1);eq(m.wallPushAir,true);eq(m.wallLagConsumed,nil);eq(m.arcWrites,n)
  waitDone(m,1/30);eq(m.wallPushWrites,1);eq(m.wallPostCoords,nil);eq(m.wallPostZero,nil)
 end
end)
test('W18 no observed air in contact window, false air after handoff or lost release pose cannot launch',function()
 for _,bad in ipairs({'never air','stale release','clip returns','new upward motion'}) do
  local m=directMock(2,60,5);m.wallY=.98;m.wallAirLag=100;m.lockPrimary=true
  m:step('1');assert(untilCondition(m,function()return m:has('WALL_AIR_WAIT') end,120),directLog(m))
  local n,k=m.arcWrites,m.impulses
  if bad=='stale release' then m.x=m.x+.24
  elseif bad=='clip returns' then m.playing=true
  elseif bad=='new upward motion' then m.wallAirLag=2;m.vz=.55 end
  waitDone(m)
  assert(not m:has('WALL_PUSH') and not m:has('native landing confirmed'),bad..'\n'..directLog(m))
  assert(m:has(bad=='never air' and 'WALL_AIR_STATE_LOST' or bad=='clip returns' and 'WALL / PRIMARY CLIP RETURNED' or bad=='new upward motion' and 'WALL / CONTACT RELEASE MOTION CHANGED' or 'WALL / CONTACT RELEASE LOST'),bad..'\n'..directLog(m))
  eq(m.wallPushWrites,nil);eq(m.arcWrites,n);eq(m.impulses,k)
 end
end)

test('V16 narrow vault completes every refined real probe in finite shape pool batches',function()
 for model=1,2 do for _,fps in ipairs({20,30,60,120}) do
  local m=directMock(model,fps,1);local dt=1/fps;m.railCap=true;m.railY=1.60;m.capWidth=.13;m.vy=4.6;m.vaultPoolLimit=8
  m:step('NUMPAD3',dt);waitDone(m,dt)
  assert(m:has('VAULT_CAP_BATCH') and m:has('VAULT_CAP_HAND') and m:has('native landing confirmed'),model..'/'..fps..'\n'..directLog(m))
  assert(m.vaultPoolPeak<=8 and not m.vaultPoolDenied);eq(m.jumps,0)
 end end
end)
test('V15 measured inset upper rail overrides .13m curb but not absent or blocked rail',function()
 for _,mode in ipairs({'good','no upper','blocked'}) do
  local m=directMock(2,60,1);m.railCap=true;m.railY=1.30;m.capWidth=.09;m.capOffset=.20;m.vy=.67;m.vaultPoolLimit=8
  if mode=='no upper' then m.capTop=-.77 elseif mode=='blocked' then m.capCeiling=true end
  m:step('NUMPAD3');waitDone(m)
  if mode=='good' then
   assert(m:has('VAULT_UPPER_ANCHOR') and m:has('VAULT_CAP_HAND') and m:has('native landing confirmed'),directLog(m))
  else
   assert(not m:has('VAULT_CAP_HAND') and not m:has('native landing confirmed'),mode..'\n'..directLog(m))
   eq(m.plays,0);eq(m.jumps,0);eq(m.arcWrites,0)
  end
 end
end)
test('V15 contextual direct vault accepts zero or walking measured approach only on valid nearby rail',function()
 for _,speed in ipairs({0,.66,1.39}) do for _,distance in ipairs({.96,1.28}) do
  local m=directMock(1,60,1);m.railCap=true;m.railY=distance;m.capWidth=.13;m.vy=speed
  m:step('NUMPAD3');waitDone(m)
  assert(m:has('VAULT_CONTEXT_APPROACH') and m:has('VAULT_CAP_HAND') and m:has('native landing confirmed'),speed..'/'..distance..'\n'..directLog(m))
 end end
 for _,bad in ipairs({'none','too near','too far','backward','lateral','wet'}) do
  local m=directMock(1,60,1);m.railCap=true;m.railY=bad=='too near' and .63 or bad=='too far' and 2.10 or .98;m.capWidth=.13;m.vy=0
  if bad=='none' then m.railY=nil elseif bad=='backward' then m.vy=-.7 elseif bad=='lateral' then m.vx=1.3 elseif bad=='wet' then m.waterHeight=.08 end
  m:step('NUMPAD3');waitDone(m)
  eq(m.jumps,0);eq(m.plays,0);eq(m.arcWrites,0)
  assert(not m:has('native landing confirmed'),bad..'\n'..directLog(m))
 end
end)

local function slideMock(rig,fps)
 local m=directMock(rig,fps,1);m.slidePhysics=true;m.lockPrimary=false;m.vy=5.7
 return m
end
test('P15 Slide carries and decays measured momentum on both rigs and four frame rates',function()
 for rig=1,2 do for _,fps in ipairs({20,30,60,120}) do
  local m=slideMock(rig,fps);local dt=1/fps;m:step('LCTRL',dt)
  waitDone(m,dt)
  assert(m:has('SLIDE / MOMENTUM COMPLETE') and m:has('SLIDE_GROUND'),rig..'/'..fps..directLog(m))
  eq(m.plays,1);eq(m.jumps,0);eq(m.arcWrites,0);assert(m.y>1.5 and m.y<8.0)
  assert(m.slideWrites and m.slideWrites>0);eq(m.lastImpulse[3],0)
  assert(not m:has('completed verified chain'))
 end end
end)
test('P15 Slide remains grounded on coherent dry inclines, keeps measured Z velocity',function()
 for rig=1,2 do for _,grade in ipairs({-.045,.045}) do
  local m=slideMock(rig,60);m.slideSlope=grade;m.groundFn=function(x,y,z)return -.9+grade*y end
  local ny=-grade/math.sqrt(1+grade*grade);local nz=1/math.sqrt(1+grade*grade);m.groundNormal={0,ny,nz}
  m:step('LCTRL');waitDone(m)
  assert(m:has('SLIDE / MOMENTUM COMPLETE'),directLog(m));eq(m.arcWrites,0);eq(m.jumps,0)
 end end
end)
test('P15 Slide refuses standing, air, water, obstruction, wrong direction, menu, vehicle',function()
 for _,bad in ipairs({'standing','air','water','edge','wall','backward','menu','vehicle'}) do
  local m=slideMock(1,60)
  if bad=='standing' then m.vy=0
  elseif bad=='air' then m.inAir=true;m.z=2;m.onFoot=false
  elseif bad=='water' then m.waterHeight=-.30
  elseif bad=='edge' then m.groundFn=function(x,y,z)return y>1.5 and -3 or -.9 end
  elseif bad=='wall' then m.slideObstacle=true
  elseif bad=='backward' then m.vy=-5
  elseif bad=='menu' then m.render();m:step('NUMPAD8');assert(m.U.open)
  elseif bad=='vehicle' then m.vehicle=true end
  m:step('LCTRL');m:frames(12)
  eq(m.plays,0,bad);eq(m.jumps,0);eq(m.impulses,0);eq(m.arcWrites,0)
  if bad=='standing' then assert(not m.blocks[0xDB096B85]) end
 end
end)
test('P15 Slide does not queue repeats or replay after release; new obstacle aborts',function()
 local m=slideMock(1,60);m:step('LCTRL')
 assert(untilCondition(m,function()return m.plays==1 end,15),directLog(m))
 for _=1,4 do m:step('LCTRL');m:step() end
 eq(#m.queue(),0);m.slideObstacle=true
 waitDone(m);m:frames(100)
 eq(m.plays,1);eq(m.jumps,0);eq(m.arcWrites,0)
 assert(m:has('SLIDE / OBSTACLE') and not m:has('SLIDE / MOMENTUM COMPLETE'),directLog(m))
end)
test('P15 Slide flat fallback carries only measured run-up through bounded observed XY steps',function()
 for rig=1,2 do for _,fps in ipairs({20,30,60,120}) do
  local m=slideMock(rig,fps);m.lockPrimary=true;m:step('LCTRL',1/fps);waitDone(m,1/fps)
  eq(m.plays,1);eq(m.impulses,0);eq(m.jumps,0)
  assert(m.arcWrites>5 and m.slideXYMax<=.3001 and m.y>1.5)
  assert(m:has('SLIDE_XY') and m:has('SLIDE / MOMENTUM COMPLETE'),directLog(m))
 end end
end)
test('P15 Slide will not invent momentum after loss on slope or ignored flat write',function()
 for _,bad in ipairs({'slope','ignored','obstacle'}) do
  local m=slideMock(1,60);m.lockPrimary=true
  if bad=='slope' then
    m.slideSlope=.045;m.groundFn=function(x,y,z)return -.9+.045*y end
    local ny=-.045/math.sqrt(1+.045*.045);local nz=1/math.sqrt(1+.045*.045)
    m.groundNormal={0,ny,nz}
  elseif bad=='ignored' then m.ignoreArc=true end
  m:step('LCTRL')
  if bad=='obstacle' then
   assert(untilCondition(m,function()return m.arcWrites>2 end,30),directLog(m));m.slideObstacle=true
  end
  waitDone(m)
  eq(m.plays,1);eq(m.impulses,0);eq(m.jumps,0)
  assert(not m:has('SLIDE / MOMENTUM COMPLETE'),directLog(m))
  if bad=='slope' then eq(m.arcWrites,0) end
  if bad=='ignored' then assert(m.arcWrites<=1 and m:has('SLIDE / XY STEP UNOBSERVED'),directLog(m)) end
  if bad=='obstacle' then assert(m:has('SLIDE / OBSTACLE'),directLog(m)) end
 end
end)
test('WB15 wall entry and outbound plane checks share finite native shape pool',function()
 for model=1,2 do for _,fps in ipairs({20,30,60,120}) do for _,key in ipairs({'0','E','7'}) do
  local m=directMock(model,fps,5);local dt=1/fps;m.wallY=.98;m.vaultPoolLimit=8
  m:step(key,dt);waitDone(m,dt)
  assert(m:has('WALL_SCAN_BATCH') and m:has('WALL_NATIVE_RECOIL') and m:has('native landing confirmed'),model..'/'..fps..'/'..key..'\n'..directLog(m))
  assert(m.vaultPoolPeak<=8 and not m.vaultPoolDenied)
 end end end
end)
test('WB15 five-angle contextual fan also stays within finite native pool',function()
 for _,angle in ipairs({-48,48}) do
  local m=directMock(2,60,5);m.wallY=.96;m.wallContextExact=true;m.vaultPoolLimit=8
  m.heading=angle;m.fx=-math.sin(math.rad(angle));m.fy=math.cos(math.rad(angle))
  m:step('0');waitDone(m)
  assert(m:has('WALL_CONTEXT_MASK') and m:has('WALL_CONTEXT_ALIGN') and m:has('native landing confirmed'),directLog(m))
  assert(m.vaultPoolPeak<=8 and not m.vaultPoolDenied)
 end
end)

test('P16 PageDown NumLock-off alias dispatches Monkey once and retains explicit ray chord',function()
 for _,k in ipairs({'PAGEDOWN',{'PAGEDOWN','NUMPAD3'}}) do
  local m=directMock(1,60,1);m.vy=4.6;m.railY=1.6
  m:step(k);waitDone(m)
  assert(m:has('native landing confirmed'),directLog(m));eq(m.clip,'monkey');eq(m.plays,1)
  assert(not m:has('diagnostic'),directLog(m))
 end
 local m=directMock(1,60,1);m.vy=4.6;m.railY=1.6;m.held={RCTRL=true}
 m:step('PAGEDOWN');m:frames(10)
 assert(m:has('diagnostic'),directLog(m));eq(m.plays,0)
end)
test('P16 Num3 alias follows active mode and does not steal different explicit mapping',function()
 local m=directMock(1,60,2);m:step('PAGEDOWN');waitDone(m)
 assert(m:has('NUM3_ALIAS') and m:has('fk_sideright'),directLog(m))
 local n=directMock(1,60,1);n.profiles.ground.fk_monkey.keyboard='F4';n:step('PAGEDOWN');n:frames(10)
 assert(n:has('diagnostic'),directLog(n));eq(n.plays,0)
end)

test('P16 Slide live-log one-frame native carry then zero speed resumes bounded XY at real headings',function()
 for rig=1,2 do for _,fps in ipairs({20,30,60,120}) do
  for _,v in ipairs({{-2.72,6.27},{-3.88,5.87},{-2.76,4.72}}) do
   local m=slideMock(rig,fps);local dt=1/fps;local speed=math.sqrt(v[1]^2+v[2]^2)
   m.vx,m.vy=v[1],v[2];m.fx,m.fy=v[1]/speed,v[2]/speed;m.slideNativeCarryTicks=1
   m:step('LCTRL',dt);waitDone(m,dt)
   assert(m:has('SLIDE_XY') and m:has('SLIDE / MOMENTUM COMPLETE') and m:has('SLIDE_RESULT'),rig..'/'..fps..directLog(m))
   assert((m.x*m.fx+m.y*m.fy)>1.5 and m.arcWrites>5 and m.slideXYMax<=.3001)
   eq(m.jumps,0);eq(#m.queue(),0)
  end
 end end
end)
test('P16 Slide stop after genuine later native collision is never converted into a new translation',function()
 local m=slideMock(2,60);m.slideNativeCarryTicks=18
 m:step('LCTRL');waitDone(m)
 eq(m.arcWrites,0);eq(m.jumps,0)
 assert(not m:has('SLIDE_XY') and m:has('SLIDE / NATIVE TASK REMOVED MOMENTUM'),directLog(m))
end)
test('P16 Slide permits slight early native running acceleration while clamping original momentum',function()
 local m=slideMock(2,30);m.vy=4.32;m:step('LCTRL',1/30)
 assert(untilCondition(m,function()return m.plays==1 end,12,1/30),directLog(m))
 m.vy=4.82;m.slideNativeCarryTicks=1
 m:step(nil,1/30);waitDone(m,1/30)
 assert(m:has('SLIDE_XY') and m:has('SLIDE / MOMENTUM COMPLETE'),directLog(m))
 eq(m.jumps,0)
end)
test('P16 Slide late native loss cannot spend a stalled first-frame displacement as recovery',function()
 local m=slideMock(2,60);m.slideNativeCarryTicks=1
 m:step('LCTRL');assert(untilCondition(m,function()return m.plays==1 end,8),directLog(m))
 m.shapeDelay=15;m:frames(30)
 eq(m.plays,1);eq(m.arcWrites,0);eq(m.jumps,0)
 assert(not m:has('SLIDE / MOMENTUM COMPLETE'),directLog(m))
end)

test('P16 Slide native lock on gently uneven ground never adjusts Z or exceeds support tolerance',function()
 for rig=1,2 do for _,grade in ipairs({-.018,.018}) do
  local m=slideMock(rig,30);m.slideNativeCarryTicks=1;m.slideSlope=grade
  m.groundFn=function(x,y,z)return -.9+grade*y end
  local nz=1/math.sqrt(1+grade*grade);m.groundNormal={0,-grade*nz,nz}
  local dt={.032,.033,.031,.032,.035,.053,.027,.031}
  m:step('LCTRL',dt[1])
  for i=1,80 do if not m.state() then break end;m:step(nil,dt[i%#dt+1]) end
  assert(m:has('SLIDE_XY') and m:has('SLIDE / MOMENTUM COMPLETE'),directLog(m))
  assert(m.arcWrites>5 and m.slideXYMax<=.3001 and math.abs(m.z-(m.groundFn(m.x,m.y,m.z)+.9))<=.085)
  eq(m.jumps,0)
 end end
end)

test('V16 genuine upper rail on dry .477m foundation accepts only verified top, hand and clear distant runout',function()
 for model=1,2 do for _,fps in ipairs({20,30,60,120}) do
  local m=directMock(model,fps,1);local dt=1/fps;m.railCap=true;m.railY=1.40;m.capWidth=.09;m.capOffset=.20;m.capTop=.101;m.capBase=.477;m.vy=.66;m.vaultPoolLimit=8
  m:step('NUMPAD3',dt);waitDone(m,dt)
  assert(m:has('VAULT_UPPER_ANCHOR') and m:has('VAULT_CAP_SAMPLES') and m:has('VAULT_CAP_CLASS') and m:has('VAULT_CAP_HAND') and m:has('native landing confirmed'),model..'/'..fps..'\n'..directLog(m))
  assert(m.vaultPoolPeak<=8 and not m.vaultPoolDenied)
 end end
 for _,bad in ipairs({'high base','wide base','vertical only','no palms'}) do
  local m=directMock(2,60,1);m.railCap=true;m.railY=1.4;m.capWidth=.09;m.capOffset=.20;m.capTop=.101;m.capBase=.477;m.vy=.66
  if bad=='high base' then m.capBase=.65 elseif bad=='wide base' then m.capBaseWide=true
  elseif bad=='vertical only' then m.capVerticalOnly=true else m.capNoHand=true end
  m:step('NUMPAD3');waitDone(m)
  assert(not m:has('native landing confirmed') and not m:has('VAULT_CAP_HAND'),bad..'\n'..directLog(m))
  if bad~='no palms' then eq(m.plays,0);eq(m.arcWrites,0) end
 end
end)
test('V16 close Monkey at .29m is range-rejected without movement or native substitute',function()
 local m=directMock(2,60,1);m.railY=.29;m.railCap=true;m.capWidth=.09;m.capSolid=true;m.vy=0
 m:step('NUMPAD3');waitDone(m)
 assert(m:has('VAULT_CAP_RANGE') and m:has('STEP BACK 0.5 M'),directLog(m))
 eq(m.plays,0);eq(m.arcWrites,0);eq(m.jumps,0);eq(m.climbs,0)
end)

test('V16 slight rail skew finds actual compatible side tops without bypassing fresh wrists',function()
 for _,skew in ipairs({-.14,.14}) do
  local m=directMock(2,60,1);m.railCap=true;m.railY=1.3;m.capWidth=.09;m.capSkew=skew;m.vy=.66
  m:step('NUMPAD3');waitDone(m)
  assert(m:has('VAULT_CAP_CLASS') and m:has('VAULT_CAP_HAND') and m:has('native landing confirmed'),skew..'\n'..directLog(m))
 end
end)

local function roofMock(model,fps,clip)
 local m=directMock(model,fps,2)
 m.roofSpec={top=.75,width=.72,back=-.63,front=.69}
 m.z=m.roofSpec.top+.90; m.vx,m.vy,m.vz=0,0,0
 m.vaultPoolLimit=8
 return m,clip or 'M'
end
test('P17 parked car roof actual bilateral support and dry-road backflip/Blansh',function()
 for model=1,2 do for _,fps in ipairs({20,30,60,120}) do
  for _,key in ipairs({'M','1','8'}) do
   local m=roofMock(model,fps,key);local dt=1/fps
   m:step(key,dt);waitDone(m,dt)
   assert(m:has('ROOF_SUPPORT') and m:has('ROOF_COMMIT') and m:has('ROOF_LOAD') and m:has('ROOF_DEPARTED')
      and m:has('native landing confirmed'),model..'/'..fps..'/'..key..'\n'..directLog(m))
   eq(m.plays,1);eq(m.jumps,0);assert(m.arcWrites>7 and m.vaultPoolPeak<=8 and not m.vaultPoolDenied)
   assert(math.abs(m.z)<.12 and math.abs(m.y)>.8)
  end
 end end
end)
test('P17 car roof shape checks reject unknown/moving/missing feet/mixed entity/wrong normal without writes',function()
 for _,bad in ipairs({'roofIsObject','roofMissingFoot','roofMixed','roofSteep','roofNoHandle','roofOffRay','carSpeed','carPitch','roofPathBlocked','roofLandingBlocked'}) do
  local m=roofMock(1,60)
  m[bad]=bad=='carSpeed' and .25 or (bad=='carPitch' and .40 or true)
  m:step('M');waitDone(m)
  eq(m.plays,0,bad..directLog(m));eq(m.arcWrites,0);eq(m.impulses,0);eq(m.jumps,0)
 end
end)
test('P17 car roof Blansh requires real rear edge and dry road; no leap back onto the vehicle',function()
 local m=roofMock(2,60);m.roofSpec.back=-2.8
 m:step('M');waitDone(m);eq(m.plays,0);eq(m.arcWrites,0);assert(m:has('edge blocked'),directLog(m))
 local n=roofMock(2,60);n.roofSpec.front=6
 n:step('8');waitDone(n);eq(n.plays,0);eq(n.arcWrites,0);assert(n:has('landing blocked'),directLog(n))
end)
test('P17 stationary roof must remain unchanged at path commit and before first step',function()
 for _,mode in ipairs({'moved','rotated','despawned','post play motion','off edge','model changed'}) do
  local m=roofMock(1,60)
  m:step('M')
  if mode=='post play motion' then assert(untilCondition(m,function()return m.plays==1 end,25),directLog(m));m.carSpeed=.3
  else
   assert(untilCondition(m,function()return m:has('ROOF_SUPPORT') end,20),directLog(m))
   if mode=='moved' then m.carX=.09 elseif mode=='rotated' then m.carYaw=.10
   elseif mode=='despawned' then m.roofGone=true elseif mode=='model changed' then m.carModel='0xfedcba9876543211' else m.y=.8;m.inAir=true end
  end
  waitDone(m)
  eq(m.arcWrites,0,mode..directLog(m));eq(m.impulses,0);eq(m.jumps,0)
  assert(not m:has('ROOF_DEPARTED'))
 end
end)
test('P17 parked roof accepts the early primary air flag only with a newly verified actual foot',function()
 local m=roofMock(1,60);m.prepareAirFlag=true
 m:step('M');waitDone(m)
 assert(m:has('ROOF_LOAD') and m:has('ROOF_DEPARTED') and m:has('native landing confirmed'),directLog(m))
 local n=roofMock(1,60)
 n:step('M');assert(untilCondition(n,function()return n.plays==1 end,25),directLog(n))
 n.z=n.z+.40
 waitDone(n);eq(n.arcWrites,0);eq(n.impulses,0)
 assert(not n:has('ROOF_LOAD'),directLog(n))
 local q=roofMock(1,60);q.prepareAirFlag=true
 q.nativeLoadCase=function(m) m.vz=.70 end
 q:step('M');waitDone(q);eq(q.arcWrites,0);eq(q.impulses,0)
 assert(not q:has('ROOF_LOAD'),directLog(q))
end)
test('V17 passive running vault scout holds no movement, then explicit input adopts checked geometry',function()
 for model=1,2 do for _,fps in ipairs({30,60,120}) do
  local m=directMock(model,fps,1);local dt=1/fps
  m.railCap=true;m.railY=3.8;m.capWidth=.13;m.vaultPoolLimit=8
  m.held={W=true};m.wallHoldRun=6.8;m.vy=6.8
  assert(untilCondition(m,function()local c=m.fk.vaultScout;return c and c.stage=='survey-ready' end,math.ceil(.65*fps)),directLog(m))
  eq(m.plays,0);eq(m.jumps,0);eq(m.arcWrites,0);eq(m.impulses,0)
  m:step('NUMPAD3',dt);waitDone(m,dt)
  assert(m:has('VAULT_SCOUT_ADOPT') and m:has('VAULT_SCOUT_RECHECK') and m:has('VAULT_CAP_HAND') and m:has('native landing confirmed'),model..'/'..fps..'\n'..directLog(m))
  assert(m.vaultPoolPeak<=8 and not m.vaultPoolDenied);eq(m.jumps,0)
 end end
end)
test('V17 cached vault with disappeared cap or changed heading never starts a trick',function()
 for _,bad in ipairs({'cap removed','heading'}) do
  local m=directMock(2,60,1);local dt=1/60
  m.railCap=true;m.railY=3.8;m.capWidth=.13;m.vaultPoolLimit=8;m.held={W=true};m.wallHoldRun=6.8;m.vy=6.8
  assert(untilCondition(m,function()local c=m.fk.vaultScout;return c and c.stage=='survey-ready' end,40),directLog(m))
  if bad=='cap removed' then m.railY=nil else m.fx=1;m.fy=0 end
  m:step('NUMPAD3',dt);waitDone(m,dt)
  assert(not m:has('native landing confirmed'));eq(m.plays,0);eq(m.arcWrites,0);eq(m.jumps,0)
 end
end)

test('P18 idle animation warm prioritizes active bank and yields to explicit input, scout, and airborne state',function()
 local m=directMock(1,60,1);m.loaded=false;m.fk.warmMode=nil;m.fk.warmAge=.15
 m.fk.warm(m.ped,.15,false)
 assert(m.requestNames[#m.requestNames]:find('_'..m.fk.warmOrder[1].clip:sub(4),1,true),m.requestNames[#m.requestNames])
 local n=m.requests;m.fk.warm(m.ped,.15,true);eq(m.requests,n)
 m.inAir=true;m.fk.warm(m.ped,.15,false);eq(m.requests,n);m.inAir=false
 m.fk.vaultScout={stage='survey-ready'};m.fk.warm(m.ped,.15,false);eq(m.requests,n);m.fk.vaultScout=nil
 m.fk.warm(m.ped,.15,false);assert(m.requests>n)
end)
test('P18 an active normal flip never opportunistically loads unrelated dictionaries',function()
 local m=directMock(2,60,2);m:step('8',1/60);assert(untilCondition(m,function()return m.playing end,100,1/60))
 m.loaded=false;local requests=m.requests or 0
 while m.state() do m:step(nil,1/60);eq(m.requests or 0,requests) end
 assert(m:has('native landing confirmed'),directLog(m));m:frames(12,1/60);assert((m.requests or 0)>requests)
end)
test('P18 late named tuck recovery only accepts real near-contact, never scores or repeats arc',function()
 local m=directMock(2,60,2);m:step('NUMPAD3',1/60)
 assert(untilCondition(m,function()local a=m.state();return a and a.guided and a.guided.n>=3 end,100,1/60),directLog(m))
 local a=m.state();local d=a.guided;local target=a.plan.target
 a.observed=true;a.flightVerified=true;a.seenAir=true;a.descending=true;a.turnDirectionSeen=true
 a.shapeSeen=false;a.recovered=false;a.rotation=360*(a.tr.turns or 1);a.lossPhase=.865;a.lossExpected=.88;a.lossProjected=.88
 d.t=d.stopT-.05;d.last={x=target.x,y=target.y,z=target.z+.10}
 local p=d.last;local v={x=0,y=1,z=-1}
 local writes,vel=m.arcWrites,m.impulses
 a.lossPhase=.65;assert(not m.fk.unscoredContact(a,p,v))
 a.lossPhase=.865;m.waterHeight=0;assert(not m.fk.unscoredContact(a,p,v));m.waterHeight=nil
 assert(m.fk.unscoredContact(a,p,v),directLog(m))
 assert(a.recoveryUnscored and d.ended and not d.pending)
 eq(m.arcWrites,writes);eq(m.impulses,vel)
end)

test('V18 adopted scout with native handle failure retries fresh once, never auto-starts',function()
 for _,bad in ipairs({'none','rail-top','twice','too close'}) do
  local m=directMock(2,60,1);local dt=1/60
  m.railCap=true;m.railY=3.8;m.capWidth=.13;m.vaultPoolLimit=8;m.held={W=true};m.wallHoldRun=6.8;m.vy=6.8
  if bad=='rail-top' then m.capSolid=true end
  assert(untilCondition(m,function()local c=m.fk.vaultScout;return c and c.stage==(bad=='rail-top' and 'rail-top' or 'rail-face') end,25),directLog(m))
  local c=m.fk.vaultScout;local doomed=c.rail[1].ray.id;local badN=0
  if bad=='too close' then c.railPoint={x=0,y=m.y+1.08,z=0} end
  m.vaultRayFail=function(id,a)
      if id==doomed or (bad=='twice' and badN==1 and id>doomed+6) then badN=badN+1;return true end
      return false
  end
  m:step('NUMPAD3',dt);waitDone(m,dt)
  if bad=='none' or bad=='rail-top' then
      assert(m:has('VAULT_PROBE_FAILURE_DETAIL') and m:has('VAULT_PROBE_RETRY') and m:has('VAULT_CAP_HAND') and m:has('native landing confirmed'),directLog(m))
  else
      assert(not m:has('native landing confirmed'),directLog(m));eq(m.plays,0);eq(m.arcWrites,0)
  end
  local n=0;for _,l in ipairs(m.logs) do if l:find('|VAULT_PROBE_RETRY|',1,true) then n=n+1 end end
  eq(n,bad=='too close' and 0 or 1);assert(m.vaultPoolPeak<=8)
 end
end)
test('V18 tapered concrete cap requires measured actual flanks and crown, plus fresh wrists',function()
 for _,bad in ipairs({'none','late anchor','missing crown','wrong slope','runout','wide','no palms'}) do
  local m=directMock(2,60,1);local dt=1/60
  m.taperBarrier=true;m.railY=1.45;m.capWidth=.19;m.vy=.65;m.vaultPoolLimit=8
  if bad=='late anchor' then m.taperAnchorInset=.105 elseif bad=='missing crown' then m.capMissingSide=true elseif bad=='wrong slope' then m.taperWrongNormal=true elseif bad=='runout' then m.taperRunoutBad=true elseif bad=='wide' then m.capWidth=.53 elseif bad=='no palms' then m.capNoHand=true end
  m:step('NUMPAD3',dt);waitDone(m,dt)
  if bad=='none' or bad=='late anchor' then
      assert(m:has('VAULT_TAPER_REFINE') and m:has('VAULT_TAPER_CLASS') and m:has('VAULT_CAP_HAND') and m:has('native landing confirmed'),directLog(m))
  else
      assert(not m:has('native landing confirmed') and not m:has('VAULT_CAP_HAND'),bad..'\n'..directLog(m))
      if bad~='no palms' then eq(m.plays,0);eq(m.arcWrites,0) end
  end
  assert(m.vaultPoolPeak<=8)
 end
end)
test('V18 repeated vault tap is ignored, distinct move stays explicitly queued',function()
 local m=directMock(2,60,1);m.railY=1.55;m.railCap=true;m.capWidth=.13;m.vy=4.6
 m:step('NUMPAD3');assert(m.state());m:step('NUMPAD3');m:step('2');m:step('NUMPAD3')
 eq(#m.queue(),1);eq(m.queue()[1].id,'fk_dash');assert(m:has('SINGLE_MOVE_REPEAT'))
end)
test('P18 Slide accepts local coherent gravel variation, never changes root Z',function()
 for rig=1,2 do for _,fps in ipairs({20,30,60}) do
  local m=slideMock(rig,fps);local dt=1/fps
  m.slideNativeCarryTicks=1
  m.groundFn=function(x,y,z)return -.9+.013*math.sin(y*6)+.009*y end
  m:step('LCTRL',dt);waitDone(m,dt)
  assert(m:has('SLIDE_XY') and m:has('SLIDE / MOMENTUM COMPLETE') and m.arcWrites>5 and m.y>1.5,rig..'/'..fps..directLog(m))
  eq(m.jumps,0);eq(m.impulses,0)
 end end
end)
test('P18 Slide natural native task release after phase .916 wins over outstanding XY target',function()
 for rig=1,2 do
  local m=slideMock(rig,30);local dt=1/30;m.slideNativeCarryTicks=1;m.naturalAt=.927
  m:step('LCTRL',dt);waitDone(m,dt)
  assert(m:has('SLIDE / MOMENTUM COMPLETE') and not m:has('SLIDE / XY STEP UNOBSERVED'),directLog(m))
  assert(m.arcWrites>5 and m.y>1.5);eq(m.jumps,0);eq(m.impulses,0)
 end
end)
test('P18 Slide local continuity still rejects a real curb, edge or water',function()
 for _,bad in ipairs({'curb','edge','water'}) do
  local m=slideMock(2,30);m.slideNativeCarryTicks=1
  if bad=='curb' then m.groundFn=function(x,y,z)return y>1.5 and -.70 or -.90 end
  elseif bad=='edge' then m.groundFn=function(x,y,z)return y>1.5 and -1.4 or -.90 end
  else m.waterHeight=-.50 end
  m:step('LCTRL',1/30);waitDone(m,1/30)
  eq(m.plays,0,bad);eq(m.arcWrites,0);eq(m.impulses,0)
 end
end)

test('P18 native descent waits for air flag and hands over only once',function()
 local m=directMock(2,60);local p={x=0,y=0,z=1.5};local a={ped=m.ped,released=true,descending=true,flightVerified=true,stageAge=.02,offset=.9,
  rig={f={x=0,y=1,z=0}},tr={},plan={water=false,dest=-.9,v={x=0,y=3,z=4}},guided={pending=true,t=.9,last=p}}
 m.inAir=false;m.fk.directTransfer(a,p,{x=0,y=0,z=0},false)
 eq(m.impulses,0);assert(a.guided.pending and m:has('DIRECT_HANDOFF_WAIT_AIR'))
 m.inAir=true;a.stageAge=.05;m.fk.directTransfer(a,p,{x=0,y=0,z=-.71},false)
 eq(m.impulses,1);assert(m.lastImpulse[3]<-4 and not a.guided.pending)
 m.fk.directTransfer(a,p,{x=0,y=0,z=-.71},false);eq(m.impulses,1)
end)
test('P18 verified parked roof at 1.348m supports Blansh and a shorter ordinary frontflip flight',function()
 for model=1,2 do
  local m=roofMock(model,60);m.roofSpec.top=.448;m.z=1.348
  m:step('8');waitDone(m)
  assert(m:has('ROOF_SUPPORT') and m:has('DRY_PHASE_FIT') and m:has('native landing confirmed'),directLog(m))
  local n=roofMock(model,60);n.roofSpec.top=.448;n.z=1.348
  n:step('M');waitDone(n)
  assert(n:has('ROOF_SUPPORT') and n:has('ROOF_DEPARTED') and n:has('native landing confirmed'),directLog(n))
 end
end)

local function nativeRollFixture(model,fps,available,loaded)
 local m=directMock(model,fps,1);m.nativeRollAvailable=available;m.nativeRollLoaded=loaded
 m.U.settings.rollAssist=false;m.inAir=true;m.z=1.35;m.vy=3.7;m.vz=-3.1
 return m
end
test('P19 native engine roll owns motion, verified shape and grounded travel, no manual physics writes',function()
 for model=1,2 do for _,fps in ipairs({20,30,60,120}) do
  local m=nativeRollFixture(model,fps,true,true);local dt=1/fps;m.held={W=true}
  m:step('C',dt);assert(untilCondition(m,function()return m.plays>0 end,60,dt),directLog(m));eq(m.clip,'land_roll')
  m:step('C',dt);waitDone(m,dt)
  assert(m:has('NATIVE_ROLL_START') and m:has('NATIVE_ROLL_RESULT') and m:has('landing roll confirmed'),model..'/'..fps..directLog(m))
  eq(m.plays,1);eq(m.arcWrites,0);eq(m.impulses,0);eq(m.jumps,0);eq(m.poseWrites,0)
  assert(not m:has('ROLL_ASSIST') and m.y>1)
 end end
end)
test('P19 unavailable or disabled native asset falls back to owned ZCD roll before playback',function()
 for _,mode in ipairs({'absent','not loaded','disabled'}) do
  local m=nativeRollFixture(2,60,mode~='absent',mode=='disabled')
  if mode=='disabled' then m.U.settings.nativeRoll=false end
  m:step('C');waitDone(m)
  eq(m.clip,'roll');assert(m:has('landing roll confirmed'),mode..directLog(m));assert(not m:has('NATIVE_ROLL_START'))
 end
end)
test('P19 unsupported, stalled, prematurely lost or unsafe native roll cannot score or reissue movement',function()
 for _,bad in ipairs({'stall','rejected','early loss','water','ragdoll'}) do
  local m=nativeRollFixture(2,60,true,true);local dt=1/60
  if bad=='stall' then m.nativeRollStall=true;m.lockPrimary=true
  elseif bad=='rejected' then m.nativeRollReject=true end
  m:step('C',dt)
  if bad~='rejected' then
   assert(untilCondition(m,function()return m.plays>0 end,90,dt),directLog(m))
   if bad=='early loss' then m.playing=false
   elseif bad=='water' then m.waterHeight=0
   elseif bad=='ragdoll' then m.ragdoll=true end
  end
  waitDone(m,dt)
  assert(not m:has('landing roll confirmed'),bad..directLog(m));eq(m.U.award,0)
  eq(m.impulses,0);eq(m.arcWrites,0);eq(m.jumps,0)
 end
end)
test('P19 native roll needs complete checked shoulders and forward clearance',function()
 local m=nativeRollFixture(1,60,true,true);m.shapeDelay=1
 m:step('C');assert(untilCondition(m,function()local a=m.state();return a and a.nativeRoll and a.stage=='roll-clear' end,90),directLog(m))
 m.groundFn=function(x,y,z)return y>m.y+.3 and -.4 or -.9 end
 waitDone(m);eq(m.plays,0);eq(m.arcWrites,0);eq(m.impulses,0)
end)

print('TOTAL '..passed..'/'..tests)
assert(passed==tests)
