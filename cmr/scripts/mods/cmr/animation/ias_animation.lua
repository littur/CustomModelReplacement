local Animation = {}
local min,max,sqrt=math.min,math.max,math.sqrt

local function nlerp(ax,ay,az,aw,bx,by,bz,bw,t)
    if ax*bx+ay*by+az*bz+aw*bw<0 then bx,by,bz,bw=-bx,-by,-bz,-bw end
    local x,y,z,w=ax+(bx-ax)*t,ay+(by-ay)*t,az+(bz-az)*t,aw+(bw-aw)*t
    local inverse=1/sqrt(x*x+y*y+z*z+w*w)
    return x*inverse,y*inverse,z*inverse,w*inverse
end

local masks={
    full_body=function() return true end,
    upper_body=function(r) return r:match("^j_spine") or r:match("^j_.*arm")
        or r:match("^j_.*shoulder") or r=="j_neck" or r=="j_head" end,
    lower_body=function(r) return r=="j_hips" or r:match("^j_.*leg") or r:match("^j_.*foot") or r:match("toe") end,
    hands=function(r) return r:match("^j_.*hand") end,
    face=function(r) return r=="j_head" or r:match("^j_.*eye") or r:match("^j_jaw") end,
}

function Animation.weight(weight,active,dt)
    local delta=max(0,dt)/.2
    return active and min(1,weight+delta) or max(0,weight-delta)
end

function Animation.sample(clip, keys, time, weight)
    local phase=time*clip.fps%clip.frames
    local frame=math.floor(phase)
    local i=frame*4+1
    local j=((frame+1)%clip.frames)*4+1
    local x,y,z,w=nlerp(keys[i],keys[i+1],keys[i+2],keys[i+3],
        keys[j],keys[j+1],keys[j+2],keys[j+3],phase-frame)
    return nlerp(0,0,0,1,x,y,z,w,weight*weight*(3-2*weight))
end

local function wave(x,y,z,amplitude)
    local keys={}
    for i=0,15 do
        local angle=math.sin(i*math.pi/8)*amplitude*.5
        local s=math.sin(angle)
        keys[#keys+1]=x*s
        keys[#keys+1]=y*s
        keys[#keys+1]=z*s
        keys[#keys+1]=math.cos(angle)
    end
    return keys
end

local demo={fps=4,frames=16,mask="upper_body",tracks={
    j_neck=wave(1,0,0,.026), j_head=wave(0,1,0,.038),
}}

function Animation.runtime(mod)
    local U,Q=Unit,Quaternion
    local roles_by_id={}
    local function prepare(actor,piece,clip)
        local id=actor.entry.id
        if not roles_by_id[id] then
            local roles={}
            for _, bone in ipairs(mod.read_source_rig(id,false).bones) do
                if bone.role then roles[bone.role]=bone.name end
            end
            roles_by_id[id]=roles
        end
        local nodes={}
        local mask=assert(masks[clip.mask],"invalid IAS animation mask")
        for role,keys in pairs(clip.tracks) do
            local bone=roles_by_id[id][role]
            if mask(role) and bone and U.has_node(piece.unit,bone) then
                assert(#keys==clip.frames*4,"invalid IAS animation key count for "..role)
                nodes[#nodes+1]={index=U.node(piece.unit,bone),keys=keys}
            end
        end
        return nodes
    end
    return {
        restore=function(piece)
            if not piece.animation_nodes then return end
            for _, row in ipairs(piece.animation_nodes) do
                if row.w then
                    U.set_local_rotation(piece.unit,row.index,Q.from_elements(row.x,row.y,row.z,row.w))
                    row.w=nil
                end
            end
        end,
        drive=function(actor,frame,kind)
            local dt=frame.dt or 0
            local data=actor.animation
            local enabled=mod:get("custom_animation")
            if not enabled and not data then return end
            if not data then
                local path=actor.entry.animations and actor.entry.animations.idle
                local clip=type(path)=="string" and mod:io_dofile(path) or demo
                data={clip=clip,weight=0,time=0}
                actor.animation=data
            end
            local position=U.world_position(actor.source,1)
            local x,y=position.x,position.y
            local moving=data.x and (x-data.x)^2+(y-data.y)^2>(.12*dt)^2
            data.x,data.y=x,y
            local combat=kind and kind~="idle"
            data.weight=Animation.weight(data.weight,enabled and not moving and not combat,dt)
            if data.weight==0 then data.time=0; return end
            local clip=data.clip
            data.time=(data.time+dt)%(clip.frames/clip.fps)
            for _, piece in ipairs(actor.pieces) do
                piece.animation_nodes=piece.animation_nodes or prepare(actor,piece,clip)
                for _, row in ipairs(piece.animation_nodes) do
                    local base=U.local_rotation(piece.unit,row.index)
                    row.x,row.y,row.z,row.w=Q.to_elements(base)
                    local delta=Q.from_elements(Animation.sample(clip,row.keys,data.time,data.weight))
                    U.set_local_rotation(piece.unit,row.index,Q.multiply(base,delta))
                end
            end
        end,
    }
end

return Animation
