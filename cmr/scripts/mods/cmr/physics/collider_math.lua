local M={}
local sqrt,min,atan2,sin,cos=math.sqrt,math.min,math.atan2,math.sin,math.cos

function M.multiply(x,y,z,w,a,b,c,d)
    return w*a+x*d+y*c-z*b,w*b-x*c+y*d+z*a,w*c+x*b-y*a+z*d,w*d-x*a-y*b-z*c
end

function M.rotate(x,y,z,w,a,b,c)
    local u,v,t=2*(y*c-z*b),2*(z*a-x*c),2*(x*b-y*a)
    return a+w*u+y*t-z*v,b+w*v+z*u-x*t,c+w*t+x*v-y*u
end

function M.swing(ax,ay,az,bx,by,bz,limit)
    local x,y,z=ay*bz-az*by,az*bx-ax*bz,ax*by-ay*bx
    local n=sqrt(x*x+y*y+z*z)
    if n<1e-8 then return 0,0,0,1 end
    local angle=min(limit,atan2(n,ax*bx+ay*by+az*bz))*.5
    local k=sin(angle)/n
    return x*k,y*k,z*k,cos(angle)
end

return M
