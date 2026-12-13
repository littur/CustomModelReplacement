-- Numerical candidate for the v1.1 solver. Arrays are populated at bind time.
local M={}
local sqrt,abs,min,max=math.sqrt,math.abs,math.min,math.max

local function radial(x,y,z,r)
    local d=x*x+y*y+z*z
    if d>=r*r then return end
    if d<1e-14 then return 1,0,0,r end
    d=sqrt(d)
    return x/d,y/d,z/d,r-d
end

function M.penetration(kind,x,y,z,a,b,c,axis)
    if kind==1 then return radial(x,y,z,a) end
    if kind==2 then
        if axis==0 then x=x-min(b,max(-b,x))
        elseif axis==1 then y=y-min(b,max(-b,y))
        else z=z-min(b,max(-b,z)) end
        if axis==0 and x*x+y*y+z*z<1e-14 then return 0,1,0,a end
        return radial(x,y,z,a)
    end
    local dx,dy,dz=a-abs(x),b-abs(y),c-abs(z)
    if dx<=0 or dy<=0 or dz<=0 then return end
    if dx<=dy and dx<=dz then return x<0 and -1 or 1,0,0,dx end
    if dy<=dz then return 0,y<0 and -1 or 1,0,dy end
    return 0,0,z<0 and -1 or 1,dz
end

function M.add_pair(s,particle,collider,group,mask,allowed,other_group,other_mask)
    if not allowed or math.floor(mask/2^group)%2==0
        or other_mask and math.floor(other_mask/2^other_group)%2==0 then return end
    local i=#s.particle+1
    s.particle[i],s.collider[i]=particle,collider
    s.contact_x[i],s.contact_y[i],s.contact_z[i]=0,0,0
end

function M.distance_links(s,dt,iterations,continuing)
    if not continuing then for i=1,#s.link_a do s.lambda[i]=0 end end
    for _=1,min(2,iterations) do
        for i=1,#s.link_a do
            local a,b=s.link_a[i],s.link_b[i]
            local wa,wb=s.inv_mass[a],s.inv_mass[b]
            local x,y,z=s.px[b]-s.px[a],s.py[b]-s.py[a],s.pz[b]-s.pz[a]
            local d=sqrt(x*x+y*y+z*z)
            if d>1e-7 and wa+wb>0 then
                local alpha=s.compliance[i]/(dt*dt)
                local delta=(s.rest[i]-d-alpha*s.lambda[i])/(wa+wb+alpha)
                s.lambda[i]=s.lambda[i]+delta
                local p,q=wa*delta/d,wb*delta/d
                s.px[a],s.py[a],s.pz[a]=s.px[a]-x*p,s.py[a]-y*p,s.pz[a]-z*p
                s.px[b],s.py[b],s.pz[b]=s.px[b]+x*q,s.py[b]+y*q,s.pz[b]+z*q
            end
        end
    end
end

local function contact(s,slot)
        local i,j=s.particle[slot],s.collider[slot]
        local x,y,z=s.px[i]-s.cx[j],s.py[i]-s.cy[j],s.pz[i]-s.cz[j]
        local margin=s.margin and s.margin[slot] or 0
        local bound=s.bound_sq and s.bound_sq[j]
        if bound and x*x+y*y+z*z>=bound+margin*(2*sqrt(bound)+3*margin) then return end
        local ux,uy,uz=s.ux[j],s.uy[j],s.uz[j]
        local vx,vy,vz=s.ox[j],s.oy[j],s.oz[j]
        local wx,wy,wz=s.wx[j],s.wy[j],s.wz[j]
        local a,b,c,d=M.penetration(s.kind[j],x*ux+y*uy+z*uz,x*vx+y*vy+z*vz,x*wx+y*wy+z*wz,
                                    s.a[j]+margin,s.b[j]+(s.kind[j]==3 and margin or 0),
                                    s.c[j]+(s.kind[j]==3 and margin or 0),s.axis[j])
        if d and s.slack then d=d-s.slack[slot] end
        return d,a,b,c,ux,uy,uz,vx,vy,vz,wx,wy,wz
end

function M.skirt_frame(s,x,y,z,fx,fy,fz,sx,sy,sz,left,right)
    s.hx,s.hy,s.hz,s.fx,s.fy,s.fz=x,y,z,fx,fy,fz
    for i=1,#s.px do
        local side=s.skirt_side[i]
        local lift=side<0 and left or right
        local gain=min(1,max(0,(lift-.10)/.68))*s.skirt_drive[i]
        local out=gain*side*(s.short_skirt and .043 or .035)
        if s.short_skirt then gain=gain*1.22 end
        if s.base_x then s.base_x[i],s.base_y[i],s.base_z[i]=s.tx[i],s.ty[i],s.tz[i] end
        s.tx[i]=s.tx[i]+fx*gain*.10+sx*out
        s.ty[i]=s.ty[i]+fy*gain*.10+sy*out
        s.tz[i]=s.tz[i]+fz*gain*.10+sz*out
    end
end

local function lift_angle(u,rig,idx,axis,fx,fy,fz,rotate,elements)
    local qx,qy,qz,qw=elements(u.world_rotation(rig.lead,idx))
    local x,y,z=rotate(qx,qy,qz,qw,axis[1],axis[2],axis[3])
    return x*fx+y*fy+z*fz
end

function M.skirt_targets(s,rig,u,math3,elements)
    local a,b,c,d=elements(u.world_rotation(rig.lead,rig.pelvis))
    local p=u.world_position(rig.lead,rig.pelvis)
    local g=rig.forward_axis
    local x,y,z=math3.rotate(a,b,c,d,g[1],g[2],g[3])
    local len=sqrt(x*x+y*y)
    local sx,sy=0,0
    if len>1e-6 then sx,sy=y/len,-x/len end
    local left=lift_angle(u,rig,rig.left_thigh,rig.left_axis,x,y,z,math3.rotate,elements)
    local right=lift_angle(u,rig,rig.right_thigh,rig.right_axis,x,y,z,math3.rotate,elements)
    M.skirt_frame(s,p.x,p.y,p.z,x,y,z,sx,sy,0,left,right)
end

local function skirt_barrier(s,velocity)
    for i,plane in ipairs(s.skirt_plane) do
        if plane~=0 and s.inv_mass[i]>0 then
            local x,y,z=s.fx,s.fy,s.fz
            local d=(s.px[i]-s.hx)*x+(s.py[i]-s.hy)*y+(s.pz[i]-s.hz)*z
            local dv=plane-d
            if not velocity and dv*plane>0 then
                s.px[i],s.py[i],s.pz[i]=s.px[i]+dv*x,s.py[i]+dv*y,s.pz[i]+dv*z
            elseif velocity and dv*plane>=-1e-7 then
                local v=s.vx[i]*x+s.vy[i]*y+s.vz[i]*z
                if v*plane<0 then s.vx[i],s.vy[i],s.vz[i]=s.vx[i]-v*x,s.vy[i]-v*y,s.vz[i]-v*z end
            end
        end
    end
end

function M.residual(s,slot)
    return max(0,contact(s,slot) or 0)
end

function M.collide(s,only,retain)
    local hit=false
    for slot=only or 1,only or #s.particle do
        local i=s.particle[slot]
        local d,a,b,c,ux,uy,uz,vx,vy,vz,wx,wy,wz=contact(s,slot)
        local nx,ny,nz=0,0,0
        if d and d>0 and s.inv_mass[i]>0 then
            hit=true
            nx,ny,nz=a*ux+b*vx+c*wx,a*uy+b*vy+c*wy,a*uz+b*vz+c*wz
            local dx,dy,dz=nx*d,ny*d,nz*d
            local plane=s.skirt_plane and s.skirt_plane[i] or 0
            if plane~=0 then
                -- Project onto the intersection of the contact tangent and skirt barrier.
                local x,y,z=s.fx,s.fy,s.fz
                local gap=plane-(s.px[i]-s.hx)*x-(s.py[i]-s.hy)*y-(s.pz[i]-s.hz)*z
                local dot=x*nx+y*ny+z*nz
                if (gap-dot*d)*plane>0 and dot*plane<0 then
                    local push=(gap-dot*d)/max(.08,1-dot*dot)
                    dx,dy,dz=dx+push*(x-dot*nx),dy+push*(y-dot*ny),dz+push*(z-dot*nz)
                end
            end
            s.px[i],s.py[i],s.pz[i]=s.px[i]+dx,s.py[i]+dy,s.pz[i]+dz
        end
        if not retain or nx~=0 or ny~=0 or nz~=0 then
            s.contact_x[slot],s.contact_y[slot],s.contact_z[slot]=nx,ny,nz
        end
    end
    return hit
end

-- Call after velocity reconstruction so the correction cannot create bounce.
function M.slide_velocity(s,only)
    for slot=only or 1,only or #s.particle do
        local i=s.particle[slot]
        local x,y,z=s.contact_x[slot],s.contact_y[slot],s.contact_z[slot]
        local dot=s.vx[i]*x+s.vy[i]*y+s.vz[i]*z
        s.vx[i],s.vy[i],s.vz[i]=s.vx[i]-dot*x,s.vy[i]-dot*y,s.vz[i]-dot*z
    end
end

function M.reset(s)
    for i=1,#s.px do
        s.px[i],s.py[i],s.pz[i]=s.tx[i],s.ty[i],s.tz[i]
        s.vx[i],s.vy[i],s.vz[i]=0,0,0
    end
    if s.skirt_plane then M.collide(s); skirt_barrier(s,false) end
end

function M.substep(s,dt,y_up)
    for i=1,#s.px do
        local tx,ty,tz=s.tx[i],s.ty[i],s.tz[i]
        local x,y,z=s.px[i],s.py[i],s.pz[i]
        s.prev_x[i],s.prev_y[i],s.prev_z[i]=x,y,z
        if s.inv_mass[i]==0 then
            s.px[i],s.py[i],s.pz[i]=tx,ty,tz
        else
            local k,c,g=s.spring[i],s.damping[i]*dt,s.gravity[i]
            local dy,dz=(ty-y)*k,(tz-z)*k
            if y_up then dy=dy-g else dz=dz-g end
            local dx=x+(s.vx[i]+(tx-x)*k*dt)*c-tx
            dy=y+(s.vy[i]+dy*dt)*c-ty
            dz=z+(s.vz[i]+dz*dt)*c-tz
            local cap=min(1,s.limit[i]/max(sqrt(dx*dx+dy*dy+dz*dz),1e-8))
            s.px[i],s.py[i],s.pz[i]=tx+dx*cap,ty+dy*cap,tz+dz*cap
        end
    end
    M.distance_links(s,dt,1)
    M.collide(s)
    M.distance_links(s,dt,1,true)
    M.collide(s,nil,true)
    if s.skirt_plane then skirt_barrier(s,false) end
    for i=1,#s.px do
        local x,y,z=(s.px[i]-s.prev_x[i])/dt,(s.py[i]-s.prev_y[i])/dt,(s.pz[i]-s.prev_z[i])/dt
        local cap=min(1,3.0/max(sqrt(x*x+y*y+z*z),1e-8))
        s.vx[i],s.vy[i],s.vz[i]=x*cap,y*cap,z*cap
    end
    M.slide_velocity(s)
    if s.skirt_plane then skirt_barrier(s,true) end
end

return M
