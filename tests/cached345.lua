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
    local boardID=string.rep('f',32)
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
        ['ENTITY::GET_ENTITY_MODEL']={'h->u64',function(p) if p==boardID then return m.boardModel end;eq(p,m.ped);return m.modelHash or '0x'..actualID end},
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
                    local top=(m.railTest=='wide' or a[2]-m.railY<.5) and (m.railTest=='tall' and .53 or .05) or -.9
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
    names['OBJECT::GET_CLOSEST_OBJECT_OF_TYPE']={'v3,f32,u64,b,b->h',function(x,y,z,r,id,a,b)
        eq(id,'0x1234567812345678');eq(a,false);eq(b,false);return m.boardModel and boardID or nil
    end}
    vise={
        mm3_64=function(name) eq(name,'prop_am_pool_divingboard_01a');return '0x1234567812345678' end,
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
            dict_exists=function(d) if d:find('gameplay@',1,true)==1 then m.lookups=(m.lookups or 0)+1;return false end;assert(d:find('rv78_'..actualID..'_',1,true)==1); return m.dictionary end,
            has_dict_loaded=function() return m.loaded end,
            request_dict=function() m.requests=(m.requests or 0)+1;return m.requested end,
            play=function(p,d,c,opt)
                eq(p,m.ped); assert(d:find('rv78_'..actualID..'_',1,true)==1); eq(opt.auto_request,false);eq(opt.blend_out,(c=='roll' or c=='backroll') and .13 or .135);eq(opt.ik_flags,15);eq(opt.movable,opt.secondary);eq(opt.upper_body,false);eq(opt.loop,false);if opt.secondary then eq(opt.blend_in,.08) else assert(opt.blend_in==.078 or opt.blend_in==.060) end;assert(opt.rate>=.79 and opt.rate<=1.551);if opt.secondary and c~='roll' and c~='backroll' then assert(m.inAir,'secondary playback before physical takeoff') end
                m.plays=m.plays+1;m.playing=true; m.events[#m.events+1]={kind='play',clip=c,tick=m.ticks};m.clip=c; m.playDict=d; m.playOptions=opt;m.phase=opt.start_phase; return {status=m.animStatus}
            end,
            is_playing=function() return m.playing and not m.silent end,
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
  m:frames(110,.016);eq(m.plays,1);eq(m.impulses,2);eq(m.clip,'roll');eq(m.lastImpulse[3],0);eq(m.arcWrites,0);eq(m.poseWrites,0);assert(m:has('landing roll confirmed'),table.concat(m.logs,'\n'))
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
 {1,'1','accuracy'},{1,'Q','monkey','rail'},{1,'2','dash','rail'},{1,'R','speed','rail'},
 {2,'6','cork','run'},{2,'I','frog'},{2,'P','gainerfull'},{2,'H','inward','ledge'},{2,'J','inside','ledge'},
 {2,'5','bomb','pool'},{2,'N','superman','pool'},{3,'2','doubleback'},{3,'6','fullback'},
 {5,'1','wallfront','wall'},{5,'2','wallside','wall'},{5,'9','doublewall','wall'},{5,'Q','wallfull','wall'},{5,'E','wall720','wall'}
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
   if case[3]=='palmdrop' then assert(m.arcWrites>6 and m.y>1.5) elseif case[3]=='flick' then assert(m.arcWrites>5 and m.y< -2.2) else eq(m.arcWrites,0) end;eq(m.poseWrites,0)
   if case[4]=='rail' then assert(m:has('VAULT_TOP') and m.y>m.railY+.9) end
   if case[4]=='pool' then assert(m:has('BOARD_ARM') and m:has('WATER_ENTRY'));eq(m.impulses,1) end
  end end
 end)
end
test('Monkey rejects no barrier, wide box, overhead obstruction and tall fence',function()
 for _,kind in ipairs({'none','wide','ceiling','tall','narrow'}) do
  local m=classic(1,1);m.vy=4.6;if kind~='none' then m.railY=1.6 end;m.railTest=kind
  m:step('Q');m:frames(24);eq(m.impulses,0);eq(m.jumps,0);eq(m.plays,0);assert(m:has('VAULT_REJECT'))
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
  ground={'C41Q2E3RX','@roll handstand accuracy monkey dash monkeygainer reverse speed turn'},
  freestyle={'1268QEYUIPLHJMN3457','back overbah cork front sideright front540 backfull back720 frog gainerfull gainer inward inside blansh superman flyroll tsuka bomb palmdrop'},
  tricking={'123456','flick doubleback backfull back720 blansh fullback'},
  wallflips={'1234567890QERT','wallfront wallside wallleg wallgainer rayden palmside palm palmblansh doublewall wallback wallfull wall720 wallroll steep'}}
 local n=0
 for mode,t in pairs(slots) do
  local k=0
  for name in t[2]:gmatch('%S+') do k=k+1;n=n+1;eq(m.profiles[mode][name=='@roll' and name or 'fk_'..name].keyboard,t[1]:sub(k,k),mode..name) end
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
 m.noNativeTakeoff=true;m.suppressSecondary=true;m.delayedArc=true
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
 {'4','tsuka','run'},{'E','front540','run'},{'Q','sideright'},{'Z','sideleft'},{'V','layout'},{'B','pike'},
 {'Q','monkey','rail',1},{'M','blansh','ledge'},{'N','superman','pool'},{'0','doubleback'},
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
for _,w in ipairs({{'0','wallback'},{'V','wallflash'},{'B','wallpike'},
 {'1','wallfront'},{'2','wallside'},{'3','wallleg'},{'4','wallgainer'},{'5','rayden'},{'6','palmside'},{'7','palm'},
 {'8','palmblansh'},{'9','doublewall'},{'Q','wallfull'},{'E','wall720'},{'R','wallroll'},{'T','steep'}}) do
 test('DIRECT wall '..w[2]..' 2 rigs x 20/30/60/120',function()
  for model=1,2 do for _,fps in ipairs({60,30,120,20}) do
   local m=directMock(model,fps,5);local dt=1/fps;m.wallY=1.12;m.vy=4.6
   m:step(w[1],dt);waitDone(m,dt)
   assert(m:has('native landing confirmed') and m:has('WALL_PUSH'),model..'/'..fps..'\n'..directLog(m))
   eq(m.jumps,0);eq(m.plays,1);eq(m.clip,w[2]);eq(m.playOptions.secondary,false);assert(m.arcWrites>7)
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
  local m=directMock(1,fps);local dt=1/fps;m.vy=5.2;m:step('6',dt);waitDone(m,dt)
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
test('346 friction fallback requires measured roll and dry floor',function()
 for model=1,2 do for _,fps in ipairs({20,30,60,120}) do
  local m=directMock(model,fps,1);local dt=1/fps;m.suppressImpulse=true;m.vy=3.7
  m:step('C',dt)
  if m.state() then m.vy=0 end
  m:frames(fps*2,dt)
  assert(m:has('ROLL_ASSIST') and m:has('landing roll confirmed'),model..'/'..fps..directLog(m))
 end end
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
 local m=directMock(1,60,2);m:frames(130,1/60)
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
 eq(n,108);assert(strokes>=n*52*12);eq(m.plays,0);eq(m.jumps,0);eq(#m.queue(),0)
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
print('TOTAL '..passed..'/'..tests)
assert(passed==tests)
