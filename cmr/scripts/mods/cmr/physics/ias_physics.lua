local Physics = {}
local sqrt, min, max = math.sqrt, math.min, math.max
local sin,cos,atan2=math.sin,math.cos,math.atan2
local step = 1 / 120
local fields = {"px","py","pz","vx","vy","vz","tx","ty","tz","ox","oy","oz",
    "length","qx","qy","qz","qw","ax","ay","az","bx","by","bz","radius","spring","damping","swing","gravity"}

function Physics.new(count)
    local state = {count=count, capsules=0, elapsed=0, energy=0, neighbors={}}
    for _, key in ipairs(fields) do
        local column = {}
        for i=1,max(count,8) do column[i]=0 end
        state[key]=column
    end
    for i=1,count do
        state.spring[i],state.damping[i],state.swing[i],state.gravity[i]=300,.75,.32,0
    end
    return state
end

local function segment_distance(x,y,z,ax,ay,az,bx,by,bz)
    local dx,dy,dz=bx-ax,by-ay,bz-az
    local t=max(0,min(1,((x-ax)*dx+(y-ay)*dy+(z-az)*dz)/max(dx*dx+dy*dy+dz*dz,1e-12)))
    dx,dy,dz=x-ax-t*dx,y-ay-t*dy,z-az-t*dz
    return sqrt(dx*dx+dy*dy+dz*dz),dx,dy,dz
end

function Physics.reset(state)
    for i=1,state.count do
        state.px[i],state.py[i],state.pz[i]=state.tx[i],state.ty[i],state.tz[i]
        state.vx[i],state.vy[i],state.vz[i]=0,0,0
    end
    state.elapsed,state.energy=0,0
end

local function soft_limit(speed,threshold)
    if speed<=threshold then return 1 end
    -- Continuous at the knee, asymptotically bounded to twice the threshold.
    return (2*threshold-threshold*threshold/speed)/speed
end

function Physics.carry_root(s,dt,x,y,z,yaw,linear,angular,vertical)
    local ox,oy,oz=s.root_x,s.root_y,s.root_z
    local heading=s.root_yaw
    s.root_x,s.root_y,s.root_z,s.root_yaw=x,y,z,yaw
    if not ox or dt<=0 or dt>.15 then return end
    local dx,dy,dz=x-ox,y-oy,z-oz
    local alpha=1-soft_limit(sqrt(dx*dx+dy*dy)/dt,linear)
    local vertical_alpha=1-soft_limit(math.abs(dz)/dt,vertical or linear)
    local turn=atan2(sin(yaw-heading),cos(yaw-heading))
    local carry=turn*(1-soft_limit(math.abs(turn)/dt,angular))
    local c,k=cos(carry),sin(carry)
    for i=1,s.count do
        local px,py=s.px[i]-ox,s.py[i]-oy
        local vx,vy=s.vx[i],s.vy[i]
        s.px[i],s.py[i]=ox+c*px-k*py+dx*alpha,oy+k*px+c*py+dy*alpha
        s.pz[i]=s.pz[i]+dz*vertical_alpha
        s.vx[i],s.vy[i]=c*vx-k*vy,k*vx+c*vy
    end
end

function Physics.advance(s,dt)
    s.elapsed=min(s.elapsed+max(dt,0),4*step)
    local energy=0
    while s.elapsed>=step do
        s.elapsed=s.elapsed-step
        energy=0
        for i=1,s.count do
            local tx,ty,tz=s.tx[i],s.ty[i],s.tz[i]
            local ox,oy,oz=s.ox[i],s.oy[i],s.oz[i]
            local length=s.length[i]
            local spring,damping=s.spring[i],s.damping[i]
            local vx=(s.vx[i]+(tx-s.px[i])*spring*step)*damping
            local vy=(s.vy[i]+(ty-s.py[i])*spring*step)*damping
            local vz=(s.vz[i]+((tz-s.pz[i])*spring-s.gravity[i])*step)*damping
            local x,y,z=s.px[i]+vx*step,s.py[i]+vy*step,s.pz[i]+vz*step
            for c=1,s.capsules do
                local ax,ay,az=s.ax[c],s.ay[c],s.az[c]
                local bx,by,bz=s.bx[c],s.by[c],s.bz[c]
                local rest_distance=segment_distance(tx,ty,tz,ax,ay,az,bx,by,bz)
                local radius=min(s.radius[c],rest_distance)
                local distance,dx,dy,dz=segment_distance(x,y,z,ax,ay,az,bx,by,bz)
                if distance<radius and distance>1e-7 then
                    local push=(radius-distance)/distance
                    x,y,z=x+dx*push,y+dy*push,z+dz*push
                end
            end
            local neighbor=s.neighbors[i]
            if neighbor then
                local dx,dy,dz=x-s.px[neighbor],y-s.py[neighbor],z-s.pz[neighbor]
                local separation=sqrt(dx*dx+dy*dy+dz*dz)
                local nx,ny,nz=tx-s.tx[neighbor],ty-s.ty[neighbor],tz-s.tz[neighbor]
                local limit=.65*sqrt(nx*nx+ny*ny+nz*nz)
                if separation<limit and separation>1e-7 then
                    local push=(limit-separation)/separation
                    x,y,z=x+dx*push,y+dy*push,z+dz*push
                end
            end
            local dx,dy,dz=x-tx,y-ty,z-tz
            local offset=sqrt(dx*dx+dy*dy+dz*dz)
            local limit=2*length*sin(s.swing[i]*.5)
            local factor=min(1,limit/max(offset,1e-7))
            dx,dy,dz=tx+dx*factor-ox,ty+dy*factor-oy,tz+dz*factor-oz
            factor=length/max(sqrt(dx*dx+dy*dy+dz*dz),1e-7)
            x,y,z=ox+dx*factor,oy+dy*factor,oz+dz*factor
            s.vx[i],s.vy[i],s.vz[i]=(x-s.px[i])/step,(y-s.py[i])/step,(z-s.pz[i])/step
            s.px[i],s.py[i],s.pz[i]=x,y,z
            energy=max(energy,min(offset,limit),sqrt(vx*vx+vy*vy+vz*vz)*step)
        end
        s.energy=energy
    end
end

return Physics
