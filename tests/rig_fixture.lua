-- Independent 3D articulated skeleton fixture, original geometry. No game assets.
-- Matrix composition, independent of production quaternion arithmetic.
local M={}
local function V(x,y,z)return {x,y,z}end
local function add(a,b)return V(a[1]+b[1],a[2]+b[2],a[3]+b[3])end
local function sub(a,b)return V(a[1]-b[1],a[2]-b[2],a[3]-b[3])end
local function mul(a,b)
 local r={}
 for i=1,3 do for j=1,3 do local t=0;for k=1,3 do t=t+a[(i-1)*3+k]*b[(k-1)*3+j] end;r[(i-1)*3+j]=t end end
 return r
end
local function tr(a)return {a[1],a[4],a[7],a[2],a[5],a[8],a[3],a[6],a[9]}end
local function apply(a,v)return V(a[1]*v[1]+a[2]*v[2]+a[3]*v[3],a[4]*v[1]+a[5]*v[2]+a[6]*v[3],a[7]*v[1]+a[8]*v[2]+a[9]*v[3])end
local function Rx(t)local c,s=math.cos(t),math.sin(t);return {1,0,0,0,c,-s,0,s,c}end
local function Ry(t)local c,s=math.cos(t),math.sin(t);return {c,0,s,0,1,0,-s,0,c}end
local function Rz(t)local c,s=math.cos(t),math.sin(t);return {c,-s,0,s,c,0,0,0,1}end
local function quat(a)
 local x,y,z,w
 local trace=a[1]+a[5]+a[9]
 if trace>0 then
   local v=2*math.sqrt(trace+1);w=v/4;x=(a[8]-a[6])/v;y=(a[3]-a[7])/v;z=(a[4]-a[2])/v
 elseif a[1]>a[5] and a[1]>a[9] then
   local v=2*math.sqrt(1+a[1]-a[5]-a[9]);w=(a[8]-a[6])/v;x=v/4;y=(a[2]+a[4])/v;z=(a[3]+a[7])/v
 elseif a[5]>a[9] then
   local v=2*math.sqrt(1+a[5]-a[1]-a[9]);w=(a[3]-a[7])/v;x=(a[2]+a[4])/v;y=v/4;z=(a[6]+a[8])/v
 else
   local v=2*math.sqrt(1+a[9]-a[5]-a[1]);w=(a[4]-a[2])/v;x=(a[3]+a[7])/v;y=(a[6]+a[8])/v;z=v/4
 end
 return {x,y,z,w}
end
local function mat(q)
 local x,y,z,w=table.unpack(q)
 return {1-2*(y*y+z*z),2*(x*y-z*w),2*(x*z+y*w),2*(x*y+z*w),1-2*(x*x+z*z),2*(y*z-x*w),2*(x*z-y*w),2*(y*z+x*w),1-2*(x*x+y*y)}
end
local function blend(a,b,t)
 local q=quat(a);local r={b.x,b.y,b.z,b.w}
 local d=0;for i=1,4 do d=d+q[i]*r[i] end
 if d<0 then d=-d;for i=1,4 do r[i]=-r[i] end end
 local aa,bb=1-t,t
 if d<.9995 then local ang=math.acos(math.min(1,d));aa=math.sin((1-t)*ang)/math.sin(ang);bb=math.sin(t*ang)/math.sin(ang) end
 local n=0;for i=1,4 do q[i]=q[i]*aa+r[i]*bb;n=n+q[i]^2 end
 for i=1,4 do q[i]=q[i]/math.sqrt(n) end
 return mat(q)
end
local function euler(a)
 local x=math.asin(math.max(-1,math.min(1,a[8])))
 if math.abs(math.cos(x))<1e-6 then return x,0,math.atan(a[4],a[1]) end
 return x,math.atan(-a[7],a[9]),math.atan(-a[2],a[5])
end
M.euler=euler
M.quat=quat
M.tr=tr
M.apply=apply
M.mul=mul
M.blend=blend
M.Rx=Rx
M.Rz=Rz
M.Ry=Ry
-- Explicit parent order. Bodies differ in arm, shank and torso dimensions.
function M.new(model,stance)
 local scale=model==2 and 1.13 or .98
 local sh=model==2 and .193 or .158
 local a=model==2 and .300 or .260
 local f=model==2 and .276 or .247
 local thigh=model==2 and .457 or .405
 local calf=model==2 and .440 or .399
 local bones,by={},{}
 local function bone(name,parent,p,w)
   local i=#bones+1;name='skel_'..name;local pa=parent and by['skel_'..parent]
   w=w or mul(Rz(.23*i),mul(Rx(.17*i),Ry(.47*i)))
   local r={n=name,pa=pa,point=p,world=w}
   if pa then r.offset=apply(tr(bones[pa].world),sub(p,bones[pa].point));r.base=mul(tr(bones[pa].world),w)
   else r.offset=p;r.base=w end
   bones[i]=r;by[name]=i
 end
 local id=Rx(0)
 bone('root',nil,V(0,0,0),id)
 bone('pelvis','root',V(0,0,0),Ry(math.pi/2))
 bone('spine0','pelvis',V(0,0,.025*scale))
 bone('spine1','spine0',V(0,0,.075*scale))
 bone('spine2','spine1',V(0,0,.145*scale))
 bone('spine3','spine2',V(0,.008,.300*scale))
 bone('neck0','spine3',V(0,.012,.422*scale))
 bone('head','neck0',V(0,.022,.56*scale))
 for side=1,2 do
   local sign=side==1 and 1 or -1
   local prefix=side==1 and 'r_' or 'l_'
   local shoulder=V(sign*sh,0,.370*scale)
   bone(prefix..'clavicle','spine3',V(sign*.035,0,.36*scale))
   local armPitch=stance==2 and (side==1 and 75 or -22) or (stance==3 and 48 or 9)
   local elbowPitch=stance==2 and (side==1 and 44 or 62) or (stance==3 and 70 or 12)
   local hp=stance==2 and (side==1 and 32 or -8) or (stance==3 and 22 or 4)
   local kp=stance==2 and -42 or (stance==3 and -30 or -8)
   local function down(l,p,sp)
    return apply(Rx(math.rad(p)),apply(Ry(math.rad(sign*sp)),V(0,0,-l)))
   end
   local el=add(shoulder,down(a,armPitch,-6))
   local hand=add(el,down(f,armPitch+elbowPitch,-4))
   bone(prefix..'upperarm',prefix..'clavicle',shoulder)
   bone(prefix..'forearm',prefix..'upperarm',el)
   bone(prefix..'hand',prefix..'forearm',hand)
   local hip=V(sign*(model==2 and .11 or .102),0,-.060*scale)
   local knee=add(hip,down(thigh,hp,0))
   local foot=add(knee,down(calf,hp+kp,0))
   bone(prefix..'thigh','pelvis',hip)
   bone(prefix..'calf',prefix..'thigh',knee)
   bone(prefix..'foot',prefix..'calf',foot)
 end
 return {bones=bones,by=by,model=model,stance=stance}
end
function M.eval(rig,m,rows,weight)
 local overrides={}
 for _,r in ipairs(rows or {}) do overrides[m.indexName[r.bone]]=r.rot end
 local p,q={},{}
 for i,b in ipairs(rig.bones) do
   local r=b.base
   -- Simulate a different source locomotion pose and moving root after takeoff.
   if m.inAir and m.dynamicSource then
      local t=m.ticks*.14
      local amplitude=b.n:find('upperarm') and .80 or (b.n:find('forearm') and .45 or (b.n:find('thigh') and .32 or .06))
      local worldRight=apply(tr(b.world),V(1,0,0))
      local delta={x=worldRight[1]*math.sin(amplitude*math.sin(t)*.5),y=worldRight[2]*math.sin(amplitude*math.sin(t)*.5),z=worldRight[3]*math.sin(amplitude*math.sin(t)*.5),w=math.cos(amplitude*math.sin(t)*.5)}
      r=mul(r,mat({delta.x,delta.y,delta.z,delta.w}))
   end
   if overrides[b.n] and not (m.ignoreRoot and b.n=='skel_root') and not (m.ignoreArms and (b.n:find('arm') or b.n:find('hand'))) and not (m.ignoreLegs and (b.n:find('thigh') or b.n:find('calf'))) then r=blend(r,overrides[b.n],weight) end
   if b.pa then
     p[i]=add(p[b.pa],apply(q[b.pa],b.offset))
     q[i]=mul(q[b.pa],r)
   else
     p[i]=V(m.x,m.y,m.z);q[i]=mul(Rz(math.atan(-m.fx,m.fy)),r)
   end
 end
 return p,q
end
return M
