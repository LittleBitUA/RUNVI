-- Lua 5.4 regression harness: fake VISE, deterministic inputs, no game/engine.
local scriptPath=arg and arg[1] or 'scripts/runvi_30.luau'
local tests,passed=0,0
math.atan2=math.atan2 or math.atan
local rigFixture=dofile("tests/rig_fixture.lua")
local decoded=dofile("tests/decoded_actual_landmarks.lua")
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
        if not self.sim then return end
        if self.nextPos then self.x,self.y,self.z=table.unpack(self.nextPos);self.nextPos=nil end
        if self.jumpPending then
            self.jumpPending=self.jumpPending-dt
            if self.jumpPending<=0 then
                self.jumpPending=nil
                if not self.noNativeTakeoff then self.inAir=true;self.vz=self.nativeVz;self.onFoot=false end
            end
        end
        if self.lockPrimary and self.playing and not self.playOptions.secondary then
            self.vx,self.vy,self.vz=0,0,0
        elseif self.inAir then
            if self.suppressSecondary and self.playing and self.playOptions.secondary then
                self.vx,self.vy=0,0;self.vz=self.vz*.1
            end
            self.x=self.x+self.vx*dt;self.y=self.y+self.vy*dt
            self.z=self.z+self.vz*dt-.5*self.g*dt*dt;self.vz=self.vz-self.g*dt
            local ground=(self.groundFn and self.groundFn(self.x,self.y,self.z+.35) or self.groundZ)+.9
            if self.pool and self.waterHeight and math.abs(self.y)>.32 and self.z<=self.waterHeight+.9 and self.vz<0 then self.water=true;self.inAir=false;self.vz=0
            elseif self.z<=ground then self.impactSpeed=-self.vz;self.z=ground;self.vz=0;self.inAir=false;self.onFoot=true;self.lastLand=self.t end
        else
            self.x=self.x+self.vx*dt;self.y=self.y+self.vy*dt
            self.vx=self.vx*math.max(0,1-9*dt);self.vy=self.vy*math.max(0,1-9*dt)
        end
        if self.playing and not self.manualPhase then
            local fr=decoded[model or 1][self.clip]
            local src=fr and (#fr-1)/60 or 1
            local u=self.phase+self.playOptions.rate*dt/src
            self.phase=math.min(1,u)
            if u>=self.naturalAt and not self.delayStop then self.playing=false end
        end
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
        create=function(size) return {size=size} end,
        readi32=function(b,o) return b[o] or 0 end,
        readf32=function(b,o) return b[o] or 0 end,
        writef32=function(b,o,value) b[o]=value end,
    }
    local function hash(str)
        local h=0;for i=1,#str do h=(h+str:lower():byte(i))&0xffffffff;h=(h+(h<<10))&0xffffffff;h=(h~(h>>6))&0xffffffff end
        h=(h+(h<<3))&0xffffffff;h=(h~(h>>11))&0xffffffff;h=(h+(h<<15))&0xffffffff
        m.hashes[str]=h;return h
    end
    for name in pairs(m.rig.by) do hash(name) end
    local names={
        ['MISC::GET_FRAME_COUNT']={'->i32',function() return m.gameFrame or m.ticks end},
        ['MISC::GET_GAME_TIMER']={'->i32',function() return m.ticks*16 end},
        ['MISC::GET_FRAME_TIME']={'->f32',function() return .016 end},
        ['ENTITY::GET_ENTITY_ANIM_CURRENT_TIME']={'h,u32,u32->f32',function(p,d,c)
            eq(p,m.ped);eq(d,hash(m.playDict));eq(c,hash(m.clip));m.phaseCalls=m.phaseCalls+1
            if m.failPhase then error('phase read unavailable') end
            return m.phase
        end},
        ['ENTITY::GET_ENTITY_ROTATION']={'h,i32->v3',function(p,o) eq(p,m.ped);eq(o,2);return 0,0,math.atan(-m.fx,m.fy) end},
        ['ENTITY::GET_ENTITY_MODEL']={'h->u64',function(p) eq(p,m.ped);return m.modelHash or '0x'..actualID end},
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
            eq(p,m.ped);m.boneReads=m.boneReads+1
            if m.useDecoded and m.clip and m.playing then
                local frames=decoded[model or 1][m.clip]
                local point=frames and frames[math.min(#frames,math.floor(m.phase*(#frames-1)+.5)+1)][m.indexName[i]]
                if point and m.noFoot and (m.indexName[i]=='skel_l_foot' or m.indexName[i]=='skel_r_foot') then point={point[1],-1,point[3]} end
                if point and m.removeTwist and (m.indexName[i]=='skel_l_upperarm' or m.indexName[i]=='skel_r_upperarm') then
                    local s=m.indexName[i]=='skel_r_upperarm' and .19 or -.19
                    local q=frames[math.min(#frames,math.floor(m.phase*(#frames-1)+.5)+1)].skel_head
                    point={s,q[2]*.65,q[3]*.65}
                end
                if point then return point[1]*m.fy+point[2]*m.fx+m.x,-point[1]*m.fx+point[2]*m.fy+m.y,point[3]+m.z end
            end
            local p=m:world();local idx=m.rig.by[m.indexName[i]]
            if not idx then return 0,0,0 end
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
        ['ENTITY::DOES_ENTITY_EXIST']={'h->b',function() return m.exists end},
        ['MISC::GET_GROUND_Z_AND_NORMAL_FOR_3D_COORD']={'v3,buf,buf->b',function(x,y,z,g,n)
            eq(g.size,4);eq(n.size,16)
            if m.groundUnavailable then return false end
            local z0=m.groundFn and m.groundFn(x,y,z) or m.groundZ;if z0==nil then return false end;g[0]=z0;n[0]=0;n[4]=0;n[8]=1;return true
        end},
        ['ENTITY::GET_ENTITY_COORDS']={'h,b->v3',function() return m.x,m.y,m.z end},
        ['ENTITY::GET_ENTITY_HEALTH']={'h->i32',function() return m.mockHp or 100 end},
        ['ENTITY::GET_ENTITY_HEADING']={'h->f32',function() return m.getHeadingMissing and nil or (m.heading or 0) end},
        ['ENTITY::SET_ENTITY_HEADING']={'h,f32->',function(_,a) if m.rejectHeading then return end;m.heading=a;m.fx=-math.sin(math.rad(a));m.fy=math.cos(math.rad(a)) end},
        ['ENTITY::GET_ENTITY_FORWARD_VECTOR']={'h->v3',function() return m.fx,m.fy,m.fz end},
        ['ENTITY::GET_ENTITY_VELOCITY']={'h,i32->v3',function(p,index) eq(index,-1);return m.vx,m.vy,m.vz end},
        ['ENTITY::IS_ENTITY_IN_AIR']={'h->b',function() return m.inAir and not m.fakeAir end},
        ['PED::IS_PED_CLIMBING']={'h->b',function() return m.climbing end},
        ['PED::IS_PED_ON_FOOT']={'h->b',function() return m.onFoot end},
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
            m.impulses=m.impulses+1; m.lastImpulse={x,y,z};m.impulseOrigin={m.x,m.y,m.z};m.events[#m.events+1]={kind='impulse',tick=m.ticks};if m.sim and not m.suppressImpulse then m.vx,m.vy,m.vz=x,y,z end
        end},
        ['ENTITY::_SET_ENTITY_COORDS_NO_OFFSET_DEFERRED']={'h,v3,b,b,b,f32->',function(p,x,y,z,keep,clear,warp,zero)
            eq(p,m.ped);eq(keep,true);eq(clear,false);eq(warp,false);eq(zero,0)
            assert((x-m.x)^2+(y-m.y)^2+(z-m.z)^2<=.25001)
            m.arcWrites=m.arcWrites+1;m.highest=math.max(m.highest or m.z,z)
            if not m.ignoreArc then
                if m.delayedArc then m.nextPos={x,y,z} else m.x,m.y,m.z=x,y,z end
                if m.sim and z>m.groundZ+.91 then m.inAir=true;m.onFoot=false end
            end
        end},
        ['TASK::TASK_CLIMB']={'h,b->',function(p) eq(p,m.ped); m.climbs=m.climbs+1 end},
        ['SHAPETEST::START_SHAPE_TEST_LOS_PROBE']={'v3,v3,i32,h,i32->i32',function(x,y,z,xx,yy,zz,mask,p,flags)
            eq(p,m.ped); eq(mask,-1); eq(flags,4)
            m.nextId=m.nextId+1; m.rays[m.nextId]={x,y,z,xx,yy,zz}
            return m.badRayId or m.nextId
        end},
        ['SHAPETEST::START_SHAPE_TEST_CAPSULE']={'v3,v3,f32,i32,h,i32->i32',function(x,y,z,xx,yy,zz,radius,mask,p,flags)
            eq(p,m.ped); eq(mask,-1); eq(flags,4); assert(radius==.30 or radius==.36 or radius==.38)
            m.nextId=m.nextId+1; m.rays[m.nextId]={x,y,z,xx,yy,zz,radius};m.capsules=(m.capsules or 0)+1
            return m.badRayId or m.nextId
        end},
        ['SHAPETEST::GET_SHAPE_TEST_RESULT']={'i32,buf,buf,buf,buf,b->u32',function(id,hit,pos,n,entity,b)
            assert(m.rays[id]); eq(hit.size,4); eq(pos.size,16); eq(n.size,16); eq(entity.size,16); eq(b,false)
            local r=table.remove(m.results,1)
            local a=m.rays[id]
            if not r and m.railY then
                if not a[7] and a[2]<m.railY and a[5]>=m.railY and not (m.railTest=='narrow' and a[1]>.1) then
                    r={hit=true,p={a[1],m.railY,a[3]},n={0,-1,0}}
                elseif not a[7] and a[6]<a[3] then
                    local top=(m.railTest=='wide' or a[2]-m.railY<.5) and (m.railTest=='tall' and .53 or m.height-.9) or -.9
                    r={hit=true,p={a[1],a[2],top},n={0,0,1}}
                elseif a[7] and m.railTest=='ceiling' then r={hit=true,p={a[1],a[2],a[3]},n={0,0,-1}} end
            end
            if not r and m.wallY then
                if not a[7] and a[2]<m.wallY and a[5]>=m.wallY and not (m.wallTest=='low' and a[3]>1) then
                    local y=m.wallY+(m.wallTest=='corner' and a[1]>.1 and .24 or 0)
                    r={hit=true,p={a[1],y,a[3]},n=m.wallTest=='oblique' and {.75,-.66,0} or {0,-1,0}}
                elseif a[7] and ((m.wallTest=='ceiling' and a[5]==a[2]) or (m.wallTest=='blocked' and a[5]<a[2])) then
                    r={hit=true,p={a[1],a[2],a[3]},n={0,0,-1}}
                end
            end
            if not r then if m.autoClear then hit[0]=0;return 2 end;return 1 end
            if r.status then return r.status end
            hit[0]=r.hit and (r.flag or 1) or 0
            if r.hit then pos[0],pos[4],pos[8]=table.unpack(r.p); n[0],n[4],n[8]=table.unpack(r.n) end
            return 2
        end},
    }
    vise={
        log=function(s) m.logs[#m.logs+1]=s end,
        time={now=function() return 1234567 end,clock=function() return 1.23+m.ticks*.016 end},
        joaat=hash,version=function() return {version='mock-sdk'} end,platform=function() return 'mock' end,stats=function() return {last_tick_us=120} end,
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
            handle_valid=function(p) return type(p)=='string' and #p==32 end,
            call=function(name,sig,...)
                if name=='PAD::SET_CONTROL_SHAKE' then m.shakeAttempts=m.shakeAttempts+1 end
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
            dict_exists=function(d) if d:find('gameplay@',1,true)==1 then m.lookups=(m.lookups or 0)+1;return false end;assert(d:find('rv78_'..actualID..'_',1,true)==1); return m.dictionary end,
            has_dict_loaded=function() return m.loaded end,
            request_dict=function() m.requests=(m.requests or 0)+1;return m.requested end,
            play=function(p,d,c,opt)
                eq(p,m.ped); assert(d:find('rv78_'..actualID..'_',1,true)==1); eq(opt.auto_request,false);eq(opt.blend_out,(c=='roll' or c=='backroll') and .13 or .135);eq(opt.ik_flags,15);eq(opt.movable,opt.secondary);eq(opt.upper_body,false);eq(opt.loop,false);if opt.secondary then eq(opt.blend_in,.08) else assert(opt.blend_in==.078 or opt.blend_in==.060) end;assert(opt.rate>=.79 and opt.rate<=1.551);if opt.secondary and c~='roll' and c~='backroll' then assert(m.inAir,'secondary playback before physical takeoff') end
                m.plays=m.plays+1;m.playing=true; m.events[#m.events+1]={kind='play',clip=c,tick=m.ticks};m.clip=c; m.playDict=d; m.playOptions=opt;m.phase=opt.start_phase; return {status=m.animStatus}
            end,
            is_playing=function() return m.playing end,
            stop=function(p,d,c,rate) assert(d:find('rv78_'..actualID..'_',1,true)==1); assert(rate==8 or rate==6); m.stops=m.stops+1;if not m.delayStop then m.playing=false end;m.events[#m.events+1]={kind='stop',clip=c,tick=m.ticks}; return true end,
        },
        gameui={mission_flag=function() return m.mission end,game_atlas=function() return m.atlas end,notice=function(k,t,msg) m.notices=m.notices or {};m.notices[#m.notices+1]=(t or "").." | "..(msg or "");return #m.notices end,picture_load=function() return "test_logo" end,cancel=function() return true end},
        storage={get=function(k) eq(k,'native_bindings_v1');return copy(m.persisted) end,
            set=function(k,v) eq(k,'native_bindings_v1');if m.failSave then return false end;m.persisted=copy(v);return true end},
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

local function pool(m)
 m.waterHeight=-1.8;m.pool=true
 m.groundFn=function(x,y,z) return y<=.32 and math.abs(x)<.5 and -.9 or -4.2 end
end
local function directMock(model,fps,mode)
 local m=mock(nil,model,nil,true,true)
 assert(m.U.settings.directLaunch and m.U.settings.frs)
 m:simMode();m:enabled()
 m.noNativeTakeoff=true;m.suppressSecondary=true;m.delayedArc=true
 m.lockPrimary=fps==20 or fps==60
 for _=1,5 do if m.modeState()==(mode or 2) then break end;m:step('NUMPAD5') end
 return m
end
local cases={{1,'C','roll'},{1,'4','handstand'},{1,'1','accuracy'},{1,'Q','monkey'},{1,'2','dash'},{1,'E','monkeygainer'},{1,'3','reverse'},{1,'R','speed'},{1,'X','turn'},{2,'1','back'},{2,'2','overbah'},{2,'6','cork'},{2,'8','front'},{2,'Q','sideright'},{2,'E','front540'},{2,'Y','backfull'},{2,'U','back720'},{2,'I','frog'},{2,'P','gainerfull'},{2,'L','gainer'},{2,'H','inward'},{2,'J','inside'},{2,'M','blansh'},{2,'N','superman'},{2,'3','flyroll'},{2,'4','tsuka'},{2,'5','bomb'},{2,'7','palmdrop'},{3,'1','flick'},{3,'2','doubleback'},{3,'3','backfull'},{3,'4','back720'},{3,'5','blansh'},{3,'6','fullback'},{5,'1','wallfront'},{5,'2','wallside'},{5,'3','wallleg'},{5,'4','wallgainer'},{5,'5','rayden'},{5,'6','palmside'},{5,'7','palm'},{5,'8','palmblansh'},{5,'9','doublewall'},{5,'0','wallback'},{5,'Q','wallfull'},{5,'E','wall720'},{5,'R','wallroll'},{5,'T','steep'},{3,'T','roundat'},{2,'K','droptuck'},{2,'O','flash'},{2,'Z','sideleft'},{2,'V','layout'},{2,'B','pike'},{5,'V','wallflash'},{5,'B','wallpike'},{2,'N','superrun'},{2,'N','superwater'},{2,'6','corkrun'},{2,'Q','sidewater'},{3,'T','combo'},{2,'N','superroof'},{2,'7','palmshort'},{2,'7','palmlong'}}

local function run(midx,fps,case,h)
 local mode,key,name=table.unpack(case)
 local m=directMock(midx,fps,mode)
 m.height=h/100;local dt=1/fps
 if name=='palmdrop' or name=='palmshort' or name=='palmlong' then m.groundFn=function(x,y,z) return y>.42 and (name=='palmshort' and -2.3 or name=='palmlong' and -6.05 or -3.5) or -.9 end
 elseif name=='superroof' then m.vy=4.6;m.groundFn=function(x,y,z) return y>1.02 and y<3.2 and -6.2 or -.9 end
 elseif name=='roll' then m.vy=4.5
 elseif name=='corkrun' or name=='superrun' or name=='flyroll' or name=='tsuka' or name=='front540' or name=='back720' then m.vy=5.8
 elseif name=='monkey' or name=='monkeygainer' or name=='dash' or name=='reverse' or name=='speed' then m.railY=1.6;m.vy=4.6
 elseif mode==5 then m.wallY=1.12;m.vy=4.6
 elseif name=='bomb' or name=='superwater' then pool(m)
 elseif name=='sidewater' then
  m.waterHeight=-1.62;m.pool=true;m.vy=4.7
  m.groundFn=function(x,y,z) return math.abs(x)<.46 and -.9 or -4.9 end
 elseif name=='blansh' or name=='inside' or name=='inward' or name=='droptuck' then m.groundFn=function(x,y,z)return y<-.72 and -3 or -.9 end end
 local id=midx..','..fps..','..h..','..name
 local c=false
 for j=1,7*fps do
  local k=nil
  if name=='combo' then
   if j==4 or j==7 then k='1' elseif j==10 then k='2' end
   local a=m.state()
   if not c and a and a.clip=='fk_doubleback' and a.descending and a.flightVerified then k='C';c=true end
  end
  m:step(j==1 and key or k,dt)
  local a=m.state()
  if fps==60 or name=='combo' then
   print(string.format('F,%s,%d,%s,%s,%d,%.6f,%.6f,%.6f,%.6f,%.6f,%.6f,%.6f,%.6f,%.6f,%.6f,%.6f',id,j,m.clip or '-',a and a.stage or '-',m.playing and 1 or 0,m.phase,m.x,m.y,m.z,m.fx,m.fy,m.vy,m.vz,m.playOptions and m.playOptions.rate or 0,a and a.guided and a.guided.t or -1,a and a.floor or -99))
  end
  if j>8 and not m.state() and #m.queue()==0 and not m.inAir and not m.fk.rollArm then break end
 end
 print('S,'..id..','..m.plays..','..(m.clip or '-')..','..string.format('%.4f',m.y))
 for _,l in ipairs(m.logs) do if l:find('RUNVI|E',1,true) and (l:find('|END|',1,true) or l:find('|REJECT|',1,true) or l:find('|ARC_PLAN|',1,true) or l:find('|ACTION_ERROR|',1,true) or l:find('|LINK_PLANT|',1,true) or l:find('|DIRECT_END|',1,true) or l:find('|WALL_REJECT|',1,true)) then print('E,'..id..','..l) end end
end
for _,h in ipairs({65,80,95,110,117}) do
 for model=1,2 do for _,case in ipairs(cases) do
 if case[1]==1 and case[3]~='roll' and case[3]~='turn' and case[3]~='accuracy' and case[3]~='handstand' then run(model,60,case,h) end end end
end