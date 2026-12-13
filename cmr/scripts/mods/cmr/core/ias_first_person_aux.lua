-- Drives only the non-native twist support hierarchy for a directly linked UNIT.
local U,Q=Unit,Quaternion
local sin,cos,atan2,sqrt,pi=math.sin,math.cos,math.atan2,math.sqrt,math.pi

local function twist_angle(chain,projected,w,dt)
    if projected*projected+w*w<1e-10 then return chain.angle or 0 end
    local principal=2*atan2(projected,w)
    local angle=principal
    if chain.angle and dt and dt>0 and dt<=.2 then
        while angle-chain.angle>pi do angle=angle-2*pi end
        while angle-chain.angle< -pi do angle=angle+2*pi end
        if math.abs(angle)>pi+pi/6 then angle=principal end
    end
    chain.angle=angle
    return angle
end

local function power(q,t)
    local x,y,z,w=Q.to_elements(q)
    if w<0 then x,y,z,w=-x,-y,-z,-w end
    local len=sqrt(x*x+y*y+z*z)
    if len<1e-8 then return Q.from_elements(0,0,0,1) end
    local a=atan2(len,w)*t
    local k=sin(a)/len
    return Q.from_elements(x*k,y*k,z*k,cos(a))
end

return function(unit,source,data)
    local chains={}
    for _,chain in ipairs(data) do
        assert(U.has_node(source,chain.parent) and U.has_node(source,chain.endpoint),
            "IAS direct 1P is missing a native arm role")
        local axis=assert(chain.axis,"IAS direct 1P is missing its bind twist axis")
        local row={parent=U.node(source,chain.parent),endpoint=U.node(source,chain.endpoint),
            axis=Vector3Box(Vector3(axis[1],axis[2],axis[3])),
            neutral=QuaternionBox(Q.from_elements(unpack(chain.neutral_inverse))),stations={}}
        chains[#chains+1]=row
        for _,station in ipairs(chain.stations) do
            local node,wrist_share=unpack(station[1])
            assert(node>=1 and node<=U.num_scene_graph_items(unit),"Invalid 1P bind index")
            row.stations[#row.stations+1]={node,station[2],
                QuaternionBox(Q.from_elements(unpack(station[3]))),wrist_share}
        end
    end
    return function(dt)
        for _,chain in ipairs(chains) do
            local p=U.world_position(source,chain.parent)
            local e=U.world_position(source,chain.endpoint)
            local basis=U.world_rotation(source,chain.parent)
            local inverse=Q.inverse(basis)
            local delta=Q.multiply(Q.multiply(inverse,U.world_rotation(source,chain.endpoint)),chain.neutral:unbox())
            local x,y,z,w=Q.to_elements(delta)
            if w<0 then x,y,z,w=-x,-y,-z,-w end
            local axis=chain.axis:unbox()
            local theta=twist_angle(chain,x*axis.x+y*axis.y+z*axis.z,w,dt)
            local swing=Q.multiply(delta,Q.inverse(Q.axis_angle(axis,theta)))
            local local_axis=Q.rotate(inverse,e-p)
            for _,station in ipairs(chain.stations) do
                local node,t,rest,share=station[1],station[2],station[3],station[4]
                local position=local_axis*t
                local rotation=Q.axis_angle(axis,theta*t)
                if share>0 then
                    local partial=power(swing,share)
                    position=local_axis+Q.rotate(partial,position-local_axis)
                    rotation=Q.multiply(partial,rotation)
                end
                U.set_local_position(unit,node,position)
                U.set_local_rotation(unit,node,Q.multiply(rotation,rest:unbox()))
            end
        end
    end
end
