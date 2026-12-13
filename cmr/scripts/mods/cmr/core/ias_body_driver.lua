-- Per-model binding data and per-Unit state are isolated inside this factory.
return function(rig_data,actions)
local parts=assert(rig_data.parts)
local native_hips,native_feet=rig_data.native_hips,rig_data.native_feet
local motion_root,torso_axis=rig_data.motion_root,rig_data.torso_axis
local native_points=rig_data.native_points
local grip_profiles=rig_data.weapon_overrides or {}
local palm_fraction=rig_data.palm_center_fraction or 1
local sole_points=rig_data.sole_points
local M = {}
local U, Q, V = Unit, Quaternion, Vector3
local function quat(a) return Q.from_elements(a[1], a[2], a[3], a[4]) end
local function vec(a) return V(a[1], a[2], a[3]) end
local cache = setmetatable({}, {__mode="k"})
local chains = {}
for _, side in ipairs({"right","left"}) do
    local p="j_"..side
    chains[#chains+1]={p.."arm",p.."forearm",p.."hand",false}
    chains[#chains+1]={p.."upleg",p.."leg",p.."foot",true}
end

local function aim(rotation, a, b, limit)
    local na,nb=V.length(a),V.length(b)
    if na<1e-6 or nb<1e-6 then return rotation end
    a,b=a/na,b/nb
    local axis=V.cross(a,b)
    local length=V.length(axis)
    local dot=V.dot(a,b)
    if length<1e-6 then
        if dot>=0 then return rotation end
        axis=V.cross(a,math.abs(V.dot(a,V(0,0,1)))<.9 and V(0,0,1) or V(0,1,0))
        length=V.length(axis)
    end
    return Q.multiply(Q.axis_angle(axis/length,math.min(math.atan2(length,dot),limit or math.pi)),rotation)
end

local bolter_curl={middle=math.rad(78),ring=math.rad(62)}

local function hinge(a,pole,goal,l1,l2)
    local ray=goal-a
    local d=V.length(ray)
    if d<1e-5 or math.min(l1,l2)<1e-5 then return end
    local dir=ray/d
    d=math.max(math.abs(l1-l2)+.00001,math.min(d,l1+l2-.00001))
    local along=(l1*l1+d*d-l2*l2)/(2*d)
    local p=pole-a
    p=p-dir*V.dot(p,dir)
    if V.length(p)<1e-5 then
        local axis=math.abs(V.dot(dir,V(0,0,1)))<.9 and V(0,0,1) or V(0,1,0)
        p=axis-dir*V.dot(axis,dir)
    end
    return a+dir*along+V.normalize(p)*math.sqrt(math.max(0,l1*l1-along*along)), a+dir*d
end

local function native_knee_dir(points,prefix)
    local hip,knee,foot=points[prefix.."upleg"],points[prefix.."leg"],points[prefix.."foot"]
    if not (hip and knee and foot) then return end
    local chord=foot-hip
    if V.length(chord)<1e-5 then return end
    chord=V.normalize(chord)
    local bend=knee-hip
    bend=bend-chord*V.dot(bend,chord)
    if V.length(bend)>=1e-4 then return V.normalize(bend) end
end

local function safe_knee_pole(hip,foot,bend,forward,outward,extra)
    local ray=foot-hip
    if V.length(ray)<1e-5 then return hip+forward end
    local dir=V.normalize(ray)
    local front=forward-dir*V.dot(forward,dir)
    if V.length(front)<1e-5 then return hip+(bend or V(0,0,1)) end
    front=V.normalize(front)
    local pole=bend and bend-dir*V.dot(bend,dir) or front
    if V.length(pole)<1e-5 then pole=front end
    pole=V.normalize(pole)
    local along=V.dot(pole,front)
    local tangent=pole-front*along
    local lateral=V.length(tangent)
    local front_min=.25
    along=math.max(along,front_min)
    if outward and extra and extra>0 then
        local side=outward-dir*V.dot(outward,dir)-front*V.dot(outward,front)
        if V.length(side)>1e-5 then tangent=tangent+V.normalize(side)*math.min(extra*4,.45*along) end
    end
    lateral=V.length(tangent)
    local maximum=along*math.sqrt(1/front_min^2-1)
    if lateral>maximum then tangent=tangent*(maximum/lateral) end
    return hip+front*along+tangent
end

local function share_forearm_roll(forearm,delta,axis)
    if V.length(axis)<1e-6 then return forearm end
    axis=V.normalize(axis)
    local x,y,z,w=Q.to_elements(delta)
    local twist=2*math.atan2(V.dot(V(x,y,z),axis),w)
    twist=(twist+math.pi)%(2*math.pi)-math.pi
    local hand_twist=math.max(-math.rad(55),math.min(math.rad(55),.40*twist))
    local remaining=twist-hand_twist
    return Q.multiply(Q.axis_angle(axis,remaining),forearm)
end

local function smoothstep(low,high,value)
    local t=math.max(0,math.min(1,(value-low)/(high-low)))
    return t*t*(3-2*t)
end

-- Blend into a 49 degree cone. Apply the same world correction to the fingers.
local function palm_turn(forward,native_forward,across,native_across)
    local delta=aim(Q.from_elements(0,0,0,1),forward,native_forward)
    if V.length(native_forward)>1e-6 then
        local axis=V.normalize(native_forward)
        across=Q.rotate(delta,across)
        delta=aim(delta,across-axis*V.dot(across,axis),native_across-axis*V.dot(native_across,axis))
    end
    return delta
end

local function wrist_cone(delta,axis,forward)
    local direction=Q.rotate(delta,forward)
    local length=V.length(axis)*V.length(direction)
    if length<1e-8 then return delta end
    local cosine=V.dot(axis,direction)/length
    if cosine>=.743144825 then return delta end
    local angle=math.acos(math.max(-1,cosine))
    local start,limit=math.rad(42),math.rad(49)
    local allowed=limit-(limit-start)*math.exp(-(angle-start)/(limit-start))
    return aim(delta,direction,axis,angle-allowed)
end

local function follow(previous,target,dt,tau)
    if not dt or dt<=0 then return previous or target end
    return target+((previous or 0)-target)*math.exp(-math.min(dt,.1)/tau)
end

local function shaft_reach(origin, axis, shoulder, radius)
    local offset = origin-shoulder
    local a = V.dot(axis,axis)
    if a<1e-8 then return 1 end
    local b = V.dot(offset,axis)
    local c = V.dot(offset,offset)-radius*radius
    local discriminant = b*b-a*c
    local chord = math.sqrt(math.max(0,discriminant))
    return math.max(.55,math.min(1,(-b+chord)/a))
end

local function closest_shaft(origin, axis, shoulder)
    local length_sq=V.dot(axis,axis)
    local alpha=V.dot(shoulder-origin,axis)/math.max(length_sq,1e-8)
    return origin+axis*math.max(.55,math.min(1,alpha))
end

local function offhand_filter(binding,weapon,template,dt)
    local state=binding.offhand_filter
    if not state or state.weapon~=weapon or state.template~=template or not dt or dt<=0 or dt>.12 then
        state={weapon=weapon,template=template}
        binding.offhand_filter=state
    end
    return state,1-math.exp(-math.max(0,dt or 0)/.042)
end

local shoulder_preview={powersword_2h_p1_m1=true}
local bolter_support={
    bolter_p1_m1={.00410446,.22555132,-.04172134},
    bolter_p1_m2={.00356082,.22736678,-.04330264},
}

function M.has_grip(template) return template~=nil and template~="" end

function M.clear(unit) if unit then cache[unit]=nil end end

function M.update(unit, source, dt, stem, preview, grip, free_motion, weapon, template, floor_planes, reloading, charging, supporting, output, reference)
    if template and template:sub(1,4)=="bot_" then template=template:sub(5) end
    if not unit or not source or not U.alive(unit) or not U.alive(source) or not parts[stem] then return false end
    local binding=cache[unit]
    if not binding or binding.source~=source then
        binding={source=source,rows={},roles={},by_name={}}
        for _, row in ipairs(parts[stem]) do
            if not U.has_node(unit,row[1]) then return false end
            local from = row[6]~="" and U.has_node(source,row[6]) and U.node(source,row[6])
            local entry={row=row,node=U.node(unit,row[1]),from=from}
            binding.rows[#binding.rows+1]=entry
            binding.by_name[row[1]]=entry
            if from and row[9] then binding.roles[row[6]]=entry end
        end
        -- Intermediate FK only needs mapped joints and their parent chains.
        -- The final pass still writes the complete pose in the original order.
        local needed={}
        local root_name=type(motion_root)=="table" and motion_root[stem] or motion_root
        for _,entry in ipairs(binding.rows) do
            if entry.from or entry.row[1]==root_name then
                local joint=entry
                while joint and not needed[joint] do
                    needed[joint]=true
                    joint=binding.by_name[joint.row[2]]
                end
            end
        end
        binding.solve_rows={}
        for _,entry in ipairs(binding.rows) do
            if needed[entry] then binding.solve_rows[#binding.solve_rows+1]=entry end
        end
        cache[unit]=binding
    end
    local inverse_frame=Q.inverse(U.world_rotation(source,1))
    local root=U.world_position(source,1)
    local rotations, positions, desired, corrected, corrections, source_points={},{},{},{},{},{}
    local translation={}
    local shift=V(0,0,0)
    local profile=grip and template and grip_profiles[template]
    local hub_run=not preview and template=="unarmed_hub_human"
    local relaxed_offhand=preview and template and template:match("^combatsword_p2_m%d+$")
    local contact=grip and weapon and {
        position=Q.rotate(inverse_frame,U.world_position(weapon,1)-root),
        rotation=Q.multiply(inverse_frame,U.world_rotation(weapon,1)),
        profile=profile,
    }
    for _,entry in ipairs(binding.rows) do
        local row=entry.row
        if entry.from then
            local animated=Q.multiply(inverse_frame,U.world_rotation(source,entry.from))
            local delta=Q.multiply(animated,Q.inverse(quat(row[7])))
            desired[row[1]]=Q.multiply(delta,quat(row[5]))
            if row[9] then source_points[row[6]]=Q.rotate(inverse_frame,U.world_position(source,entry.from)-root) end
        end
    end
    local hips=binding.roles.j_hips
    local rotation=hips and Q.multiply(desired[hips.row[1]],Q.inverse(quat(hips.row[5])))
    local front=rotation and Q.rotate(rotation,V(0,1,0)) or V(0,1,0)
    local flat_front=V(front.x,front.y,0)
    local knee_forward=V.length(flat_front)>1e-5 and V.normalize(flat_front) or V(0,1,0)
    if rig_data.clips then
        local clip=rig_data.clips(unit,source,template,dt,preview)
        for name,rotation in pairs(clip or {}) do
            local entry=binding.roles[name]
            if entry then desired[entry.row[1]]=rotation end
        end
    end

    local knee_directions={j_left=native_knee_dir(source_points,"j_left"),
        j_right=native_knee_dir(source_points,"j_right")}
    local function evaluate(write)
        for _,entry in ipairs(write and binding.rows or binding.solve_rows) do
            local row=entry.row
            local name,parent_name=row[1],row[2]
            local local_rest=not rotations[parent_name] and quat(row[4])
            local parent=rotations[parent_name] or Q.multiply(quat(row[5]),Q.inverse(local_rest))
            local local_position=translation[name] or vec(row[3])
            local offset=Q.rotate(parent,local_position)
            if write and translation[name] then
                U.set_local_position(unit,entry.node,local_position)
                if output then
                    local p=output.translation
                    p.name,p[1],p[2],p[3]=name,local_position.x,local_position.y,local_position.z
                end
            end
            positions[name]=(positions[parent_name] or (vec(row[8])-offset))+offset
            local world=corrected[name] or desired[name]
            if relaxed_offhand and (row[6]:match("^j_lefthand") or row[6]:match("^j_leftinhand")) then
                world=nil
            end
            if not row[9] and corrections[row[6]] and world then world=Q.multiply(corrections[row[6]],world) end
            local local_rotation=world and Q.multiply(Q.inverse(parent),world) or local_rest or quat(row[4])
            if write and entry.from then
                U.set_local_rotation(unit,entry.node,local_rotation)
                if output then
                    local saved=output.rotations[name]
                    if not saved then saved={}; output.rotations[name]=saved end
                    saved[1],saved[2],saved[3],saved[4]=Q.to_elements(local_rotation)
                end
            end
            rotations[name]=Q.multiply(parent,local_rotation)
        end
    end

    evaluate(false)
    local hips=binding.roles.j_hips
    if hips and source_points.j_hips then
        local root_motion=assert(binding.by_name[type(motion_root)=="table" and motion_root[stem] or motion_root])
        local row=root_motion.row
        local name=row[1]
        local parent=rotations[row[2]] or Q.multiply(quat(row[5]),Q.inverse(quat(row[4])))
        -- Transfer the pelvis displacement from native rest without replacing the model's rest pelvis.
        local delta=source_points.j_hips-vec(native_hips)
        local seated=preview and reference and reference:match("^MissionIntroView")
        if seated then
            delta=source_points.j_hips-positions[hips.row[1]]
        elseif preview then
            delta=delta*(hips.row[8][3]/native_hips[3])
        end
        translation[name]=vec(row[3])+Q.rotate(Q.inverse(parent),delta)
        if not free_motion then
        evaluate(false)
        local chest=binding.roles.j_spine2
        if chest and not contact then
            local node=chest.row[1]
            local pivot=positions[node]
            local extra=V(0,0,0)
            for _,side in ipairs({"right","left"}) do
                local prefix="j_"..side
                local a,b,c=binding.roles[prefix.."arm"],binding.roles[prefix.."forearm"],binding.roles[prefix.."hand"]
                if a and b and c then
                    local u,l,w=positions[a.row[1]],positions[b.row[1]],positions[c.row[1]]
                    local ray=source_points[prefix.."hand"]-u
                    local d=V.length(ray)
                    local reach=V.length(l-u)+V.length(w-l)
                    if d>reach and d>1e-5 then extra=extra+ray*((d-reach)/d) end
                end
            end
            local up=Q.rotate(rotations[node],vec(torso_axis))
            corrected[node]=aim(rotations[node],up,up+extra,math.rad(20))
            evaluate(false)
        end
        -- Rotate the shoulder girdle toward the original wrist target when the
        -- wrist is outside the source arm's reach. Source offsets stay fixed.
        for _,side in ipairs({"right","left"}) do
            local prefix="j_"..side
            local shoulder=binding.roles[prefix.."shoulder"]
            local upper=binding.roles[prefix.."arm"]
            local elbow=binding.roles[prefix.."forearm"]
            local wrist=binding.roles[prefix.."hand"]
            if not contact and shoulder and upper and elbow and wrist then
                local key=shoulder.row[1]
                local a,b,c=positions[upper.row[1]],positions[elbow.row[1]],positions[wrist.row[1]]
                local target=source_points[prefix.."hand"]
                if V.length(target-a)>V.length(b-a)+V.length(c-b) then
                    local origin=positions[key]
                    corrected[key]=aim(rotations[key],a-origin,target-origin,math.rad(24))
                end
            end
        end
        evaluate(false)
        for _,chain in ipairs(chains) do
            local u,l,e=binding.roles[chain[1]],binding.roles[chain[2]],binding.roles[chain[3]]
            if u and l and e and (not contact or chain[4]) then
                local a,b,c=u.row[1],l.row[1],e.row[1]
                local target=source_points[chain[3]]
                if grip and chain[3]=="j_lefthand" then target=target+shift end
                local pole=source_points[chain[2]]
                if chain[4] then
                    -- Preserve toe clearance and stance width from the independent rest rig.
                    local gap=vec(e.row[8])-vec(native_feet[chain[3]])
                    local support=V(gap.x,0,gap.z)
                    target=target+support
                    pole=safe_knee_pole(positions[a],target,knee_directions[chain[1]:sub(1,-6)],knee_forward)
                end
                local bend,tip=hinge(positions[a],pole,
                    target,V.length(positions[b]-positions[a]),V.length(positions[c]-positions[b]))
                if bend then
                    if grip and chain[3]=="j_righthand" then shift=tip-target end
                    corrected[a]=aim(rotations[a],positions[b]-positions[a],bend-positions[a])
                    corrected[b]=aim(rotations[b],positions[c]-positions[b],tip-bend)
                    corrections[chain[1]]=Q.multiply(corrected[a],Q.inverse(desired[a]))
                    corrections[chain[2]]=Q.multiply(corrected[b],Q.inverse(desired[b]))
                end
            end
        end
        end
    end
    -- Match animated segment directions in free poses, where wrists and feet
    -- have no absolute contact target. Keep each authored segment length.
    if free_motion or contact then
        for _,chain in ipairs(chains) do
            local u,l,e=binding.roles[chain[1]],binding.roles[chain[2]],binding.roles[chain[3]]
            if u and l and e and (preview or not contact or not chain[4]) then
                local a,b,c=u.row[1],l.row[1],e.row[1]
                local p1=source_points[chain[2]]-source_points[chain[1]]
                local p2=source_points[chain[3]]-source_points[chain[2]]
                local s1=vec(native_points[chain[2]])-vec(native_points[chain[1]])
                local s2=vec(native_points[chain[3]])-vec(native_points[chain[2]])
                local function displacement(animated, rest)
                    if V.length(animated)<1e-6 or V.length(rest)<1e-6 then return 0 end
                    return V.length(V.normalize(animated)-V.normalize(rest))
                end
                -- Leave the exact bind pose untouched and ramp in smoothly
                -- as the native chain moves out of its authoring stance.
                local blend=math.min(1,(displacement(p1,s1)+displacement(p2,s2))/.6)
                local limit=math.pi*blend*blend*(3-2*blend)
                corrected[a]=aim(rotations[a],positions[b]-positions[a],p1,limit)
                corrected[b]=aim(rotations[b],positions[c]-positions[b],p2,limit)
                corrections[chain[1]]=Q.multiply(corrected[a],Q.inverse(desired[a]))
                corrections[chain[2]]=Q.multiply(corrected[b],Q.inverse(desired[b]))
            end
        end
    end
    if hub_run then
        evaluate(false)
        -- Give the upper arm a little room only when its elbow crosses inward.
        for _,side in ipairs({"left","right"}) do
            local prefix="j_"..side
            local shoulder,elbow=binding.roles[prefix.."arm"],binding.roles[prefix.."forearm"]
            if shoulder and elbow then
                local a,b=shoulder.row[1],elbow.row[1]
                local outward=V(side=="left" and -1 or 1,0,0)
                local ray=positions[b]-positions[a]
                local inward=V.dot(ray,outward)
                if inward<.006 then
                    corrected[a]=aim(rotations[a],ray,ray+outward*(.006-inward),math.rad(7))
                    corrections[prefix.."arm"]=Q.multiply(corrected[a],Q.inverse(desired[a]))
                end
            end
        end
    end
    if preview then
        binding.sole_motion=nil
        evaluate(false)
        if hips and not (reference and reference:match("^MissionIntroView")) then
            local lift=0
            for _,side in ipairs({"left","right"}) do
                local joint=binding.roles["j_"..side.."foot"]
                if joint then
                    local key=joint.row[1]
                    local z=positions[key].z
                    lift=math.max(lift,-z)
                    local x,y,u,w=Q.to_elements(rotations[key])
                    local a,b,c=2*(x*u-w*y),2*(y*u+w*x),1-2*(x*x+y*y)
                    for _,point in ipairs(sole_points and sole_points[side] or {}) do
                        lift=math.max(lift,-z-a*point[1]-b*point[2]-c*point[3])
                    end
                end
            end
            if lift>0 then
                local name=type(motion_root)=="table" and motion_root[stem] or motion_root
                local row=binding.by_name[name].row
                local parent=rotations[row[2]] or Q.multiply(quat(row[5]),Q.inverse(quat(row[4])))
                local up=V(0,0,lift+1e-6)
                translation[name]=translation[name]+Q.rotate(Q.inverse(parent),up)
                for key,point in pairs(positions) do positions[key]=point+up end
            end
        end
    elseif floor_planes or binding.sole_motion then
        evaluate(false)
        local up=Q.rotate(inverse_frame,V(0,0,1))
        local last=binding.sole_motion
        if last and (not dt or dt<=0 or dt>.15 or
            (root.x-last.x)^2+(root.y-last.y)^2+(root.z-last.z)^2>.65^2) then
            last=nil
        end
        local next_motion={x=root.x,y=root.y,z=root.z}
        local active=false
        local function smooth(low,high,x)
            local t=math.max(0,math.min(1,(x-low)/(high-low)))
            return t*t*(3-2*t)
        end
        for _,side in ipairs({"left","right"}) do
            local plane=floor_planes and floor_planes[side]
            local prefix="j_"..side
            local thigh,shin,ankle=binding.roles[prefix.."upleg"],binding.roles[prefix.."leg"],binding.roles[prefix.."foot"]
            local toe_name=prefix.."toebase"
            local wanted=0
            if plane and thigh and shin and ankle and U.has_node(source,toe_name)
                and plane.normal.z>.3 and V.length(plane.normal)>1e-5 then
                local normal=Q.rotate(inverse_frame,V.normalize(plane.normal))
                local surface=Q.rotate(inverse_frame,plane.point-root)
                local toe=Q.rotate(inverse_frame,U.world_position(source,U.node(source,toe_name))-root)
                local toe_distance=V.dot(toe-surface,normal)
                local influence=smooth(-.050,-.018,toe_distance)*(1-smooth(.028,.082,toe_distance))
                if influence>0 then
                    local a,b,c=thigh.row[1],shin.row[1],ankle.row[1]
                    local height=math.huge
                    for _,point in ipairs(sole_points[side]) do
                        local p=Q.rotate(rotations[c],vec(point))+positions[c]
                        height=math.min(height,V.dot(p-surface,normal))
                    end
                    local goal_height=math.max(0,toe_distance-.024)
                    local delta=(goal_height-height)*influence/V.dot(up,normal)
                    wanted=math.max(-.055,math.min(.090,delta))
                end
            end
            if thigh and shin and ankle then
                local previous=last and (last[side] or 0) or wanted
                local missing=side.."_missing"
                if last and not plane and floor_planes~=false and math.abs(previous)>1e-6 then
                    local elapsed=(last[missing] or 0)+dt
                    next_motion[missing]=elapsed
                    if elapsed<=.045 then wanted=previous end
                end
                local step=last and (floor_planes==false and 1.35 or .85)*dt or math.huge
                local correction=previous+math.max(-step,math.min(step,wanted-previous))
                if math.abs(correction)>1e-6 then
                    next_motion[side]=correction
                    active=true
                    local a,b,c=thigh.row[1],shin.row[1],ankle.row[1]
                    local goal=positions[c]+up*correction
                    local l1,l2=V.length(positions[b]-positions[a]),V.length(positions[c]-positions[b])
                    local offset=goal-positions[a]
                    local vertical=V.dot(offset,up)
                    local horizontal=offset-up*vertical
                    local planar=V.length(horizontal)
                    local length=l1+l2-1e-5
                    local reach=math.sqrt(math.max(0,length^2-vertical^2))
                    if planar>reach and planar>1e-6 then
                        local retained=planar-math.min(planar-reach,.025)
                        local max_vertical=math.sqrt(math.max(0,length^2-retained^2))
                        vertical=math.max(-max_vertical,math.min(max_vertical,vertical))
                        goal=positions[a]+horizontal*(retained/planar)+up*vertical
                    end
                    local bend,tip=hinge(positions[a],safe_knee_pole(positions[a],goal,
                        knee_directions[prefix],knee_forward),goal,l1,l2)
                    if bend then
                        corrected[a]=aim(rotations[a],positions[b]-positions[a],bend-positions[a])
                        corrected[b]=aim(rotations[b],positions[c]-positions[b],tip-bend)
                        corrections[prefix.."upleg"]=Q.multiply(corrected[a],Q.inverse(desired[a]))
                        corrections[prefix.."leg"]=Q.multiply(corrected[b],Q.inverse(desired[b]))
                    end
                end
            end
        end
        binding.sole_motion=(active or floor_planes) and next_motion or nil
    end
    if not preview then
        evaluate(false)
        local left,right=binding.roles.j_leftupleg,binding.roles.j_rightupleg
        if left and right then
            local lh,rh=positions[left.row[1]],positions[right.row[1]]
            local across=rh-lh
            local flat=V(across.x,across.y,0)
            local width=V.length(flat)
            local rest_width=V.length(vec(right.row[8])-vec(left.row[8]))
            if width>1e-5 then
                local lateral,center=flat/width,(lh+rh)*.5
                local foot_min,knee_min=.19*rest_width,.13*rest_width
                for _,side in ipairs({"left","right"}) do
                    local prefix="j_"..side
                    local thigh,shin,ankle=binding.roles[prefix.."upleg"],binding.roles[prefix.."leg"],binding.roles[prefix.."foot"]
                    if thigh and shin and ankle then
                        local a,b,c=thigh.row[1],shin.row[1],ankle.row[1]
                        local hip,knee,foot=positions[a],positions[b],positions[c]
                        local outward=lateral*(side=="left" and -1 or 1)
                        local foot_gap=foot_min-V.dot(foot-center,outward)
                        local knee_gap=knee_min-V.dot(knee-center,outward)
                        local ray=foot-hip
                        local bend=knee-hip
                        local inverted=false
                        if V.length(ray)>1e-5 then
                            local axis=V.normalize(ray)
                            inverted=V.dot(bend-axis*V.dot(bend,axis),knee_forward)<=0
                        end
                        if foot_gap>0 or knee_gap>0 or inverted then
                            local goal=foot+outward*math.max(0,foot_gap)
                            local l1,l2=V.length(knee-hip),V.length(foot-knee)
                            local bend,tip=hinge(hip,safe_knee_pole(hip,goal,knee_directions[prefix],knee_forward),goal,l1,l2)
                            if bend then
                                local gap=math.max(0,knee_min-V.dot(bend-center,outward))
                                -- Keep the native pole and continuously increase its outward bias.
                                -- No tangent sign is chosen across the knee circle.
                                if gap>0 then
                                    local safe=safe_knee_pole(hip,goal,knee_directions[prefix],knee_forward,
                                        outward,gap*(1+smoothstep(0,.045,gap)))
                                    local corrected_bend,corrected_tip=hinge(hip,safe,goal,l1,l2)
                                    if corrected_bend then bend,tip=corrected_bend,corrected_tip end
                                end
                                corrected[a]=aim(rotations[a],knee-hip,bend-hip)
                                corrected[b]=aim(rotations[b],foot-knee,tip-bend)
                                corrections[prefix.."upleg"]=Q.multiply(corrected[a],Q.inverse(desired[a]))
                                corrections[prefix.."leg"]=Q.multiply(corrected[b],Q.inverse(desired[b]))
                            end
                        end
                    end
                end
            end
        end
    end
    local hands
    local casting=contact and actions.hand_casting(template)
    local single=contact and actions.one_hand_melee(template)
    local left_native,left_indices
    local finger_turn
    local primary_goal,primary_knuckles,single_turn
    local function primary_palm()
        local a,b,c,w=unpack(primary_knuckles)
        local wrist=positions[w]
        return wrist+((positions[a]+positions[b]+positions[c])/3-wrist)*palm_fraction
    end
    local curl_weight=0
    if contact then
        evaluate(false)
        -- Universal shoulder-carry detection in preview (works for Relic Blade, Heavy Eviscerator,
        -- Thunder Hammer, etc. without a per-weapon whitelist) AND universal shoulder-height base shift
        -- so weapons naturally drop from 1.75m native chest/face height to the fitted chest height.
        local anchor_weight=0
        local shoulder_shift=V(0,0,0)
        local fitted_l_arm=binding.roles.j_leftarm
        local fitted_r_arm=binding.roles.j_rightarm
        local base_shift=V(0,0,0)
        local shotgun=template and template:match("^shotgun_")
        local sword=template and (template:match("^powersword_") or template:match("^forcesword_"))
        local dual=actions.dual_or_shield(template)
        local pistol=actions.one_hand_pistol(template)
        local ranged=not dual and (pistol or (actions.uses_shaft(template) and not template:find("_2h_",1,true)))
        local staff=template and template:match("^forcestaff_")
        local short_support=staff or (template and template:match("^flamer_p1_"))
        local revolver=preview and template and template:match("^stubrevolver_p1_m%d+$")
        local relic=template=="powersword_2h_p1_m1"
        if not single and not casting and fitted_l_arm and fitted_r_arm and source_points.j_leftarm and source_points.j_rightarm then
            local native_mid=(source_points.j_leftarm+source_points.j_rightarm)*.5
            local fitted_mid=(positions[fitted_l_arm.row[1]]+positions[fitted_r_arm.row[1]])*.5
            base_shift=fitted_mid-native_mid
            if relic and not preview then
                -- Fade a small drop in only when the sword is carried high.
                local height=math.max(0,math.min(1,(contact.position.z-native_mid.z+.05)/.12))
                base_shift=base_shift-V(0,0,.025*height*height*(3-2*height))
            end
        end
        if preview and fitted_r_arm and source_points.j_rightarm and source_points.j_righthand and source_points.j_lefthand then
            local shoulder=source_points.j_rightarm
            local hand=source_points.j_righthand
            local offhand=source_points.j_lefthand
            local height=math.max(0,math.min(1,(hand.z-shoulder.z+.02)/.10))
            local offhand_clear=math.max(0,math.min(1,(shoulder.z-offhand.z-.12)/.12))
            local weight=height*offhand_clear
            anchor_weight=weight*weight*(3-2*weight)
            shoulder_shift=positions[fitted_r_arm.row[1]]-shoulder
            if template and template:match("^chainsword_2h_") then
                shoulder_shift=shoulder_shift+V(.012,.035,0)
            end
        end
        shift=base_shift*(1-anchor_weight)+shoulder_shift*anchor_weight
        local native_palms={}
        for _,side in ipairs({"right","left"}) do
            local prefix="j_"..side
            local i1,m1,r1=source_points[prefix.."handindex1"],source_points[prefix.."handmiddle1"],source_points[prefix.."handring1"]
            local wrist=source_points[prefix.."hand"]
            if i1 and m1 and r1 and wrist then
                native_palms[side]=wrist+((i1+m1+r1)/3-wrist)*palm_fraction
            end
        end
        local filter,blend=offhand_filter(binding,weapon,template,dt)
        local charge_alpha=0
        if sword then
            charge_alpha=follow(filter.charge_alpha,charging and 1 or 0,dt,charging and .060 or .110)
            filter.charge_alpha=charge_alpha
            if charge_alpha<=.005 then filter.swipe,filter.swipe_offset=nil,nil end
        end
        if (single or casting) and native_palms.right then
            local r=binding.roles
            primary_goal=native_palms.right
            primary_knuckles={r.j_righthandindex1.row[1],r.j_righthandmiddle1.row[1],r.j_righthandring1.row[1],r.j_righthand.row[1]}
            -- Protract the clavicle only when charging close to the torso.
            -- The upper arm, elbow and wrist keep their retargeted world rotations.
            if charge_alpha>0 and r.j_rightshoulder and fitted_r_arm and fitted_l_arm then
                local key=r.j_rightshoulder.row[1]
                local upper=positions[fitted_r_arm.row[1]]
                local center=(upper+positions[fitted_l_arm.row[1]])*.5
                local gap=V.dot(primary_palm()-center,knee_forward)
                local amount=.04*charge_alpha*(1-smoothstep(.19,.34,gap))
                if amount>.00001 then
                    local ray=upper-positions[key]
                    corrected[key]=aim(rotations[key],ray,ray+knee_forward*amount,math.rad(17))
                    evaluate(false)
                end
            end
            shift=primary_palm()-primary_goal
        end
        local hand_span=(native_palms.right and native_palms.left)
            and V.length(native_palms.left-native_palms.right) or math.huge
        local reload_phase=0
        if ranged then
            reload_phase=follow(filter.reload_blend,reloading and 1 or 0,dt,reloading and .045 or .100)
            filter.reload_blend=reload_phase
            local wanted=shotgun and (1-smoothstep(.28,.52,hand_span)) or 1
            filter.reload_mix=follow(filter.reload_mix,wanted,dt,.045)
        end
        hands={}
        for _,side in ipairs({"right","left"}) do
            local point=contact.profile and contact.profile[side]
            local support=side=="left" and not preview and not reloading and bolter_support[template]
            local prefix="j_"..side
            local upper,fore,wrist=binding.roles[prefix.."arm"],binding.roles[prefix.."forearm"],binding.roles[prefix.."hand"]
            local index,middle,ring=prefix.."handindex1",prefix.."handmiddle1",prefix.."handring1"
            local a,b,c=binding.roles[index],binding.roles[middle],binding.roles[ring]
            local native_palm=native_palms[side]
            if not (single and side=="right") and native_palm and upper and fore and wrist and a and b and c
                and not (relaxed_offhand and side=="left") then
                local u,e,w=upper.row[1],fore.row[1],wrist.row[1]
                local knuckles=(positions[a.row[1]]+positions[b.row[1]]+positions[c.row[1]])/3
                local goal=native_palm
                local alpha=1
                local released=side=="left" and charge_alpha>.005
                if (dual or staff or casting) and side=="left" then
                    left_native,left_indices=native_palm,{a.row[1],b.row[1],c.row[1],w}
                end
                local blend_reload=side=="left" and ranged
                local reload_mix=blend_reload and filter.reload_mix or nil
                local tracks_native=side=="left" and ((reloading and not ranged) or released)
                local support_point=support and contact.position+Q.rotate(contact.rotation,vec(support))
                -- A held ADS flag may outlive the authored offhand release.
                local support_weight=0
                if support_point then
                    local threshold=supporting and .13 or .083
                    local wanted=1-smoothstep(threshold-.025,threshold+.025,V.length(native_palm-support_point))
                    support_weight=filter.support and filter.support+(wanted-filter.support)*blend or wanted
                    filter.support=support_weight
                end
                if side=="left" and charging and template:match("^thunderhammer_2h_") and rig_data.hammer_charge_native_offhand then
                    -- Charge moves the lower grip along the shaft. Use the
                    -- native trajectory at full weight and include it in reach.
                    goal=native_palm
                elseif point then
                    local nominal=contact.position+Q.rotate(contact.rotation,vec(point))
                    local distance=V.length(nominal-native_palm)
                    if template=="bolter_p1_m1" and side=="right" and not reloading then
                        local weight=math.max(0,math.min(1,(.075-distance)/.035))
                        curl_weight=weight*weight*(3-2*weight)
                    end
                    alpha=math.max(0,math.min(1,(.115-distance)/.065))
                    alpha=alpha*alpha*(3-2*alpha)
                    if side=="left" then alpha=alpha*(1-anchor_weight) end
                    if (preview and side=="right") or tracks_native then
                        goal=native_palm
                        alpha=1
                    elseif side=="right" then
                        -- Use the authored anchor only while the native hand is near it.
                        goal=native_palm+(nominal-native_palm)*alpha
                        alpha=1
                    else
                        goal=nominal
                    end
                else
                    -- Universal weapon-agnostic path: track live native palm in weapon space!
                    if side=="left" then
                        if tracks_native then
                            goal=native_palm
                            alpha=1
                        else
                            -- Automatically detect two-handed grip vs released offhand by inter-hand span
                            local grip_t=math.max(0,math.min(1,(.70-hand_span)/.12))
                            alpha=grip_t*grip_t*(3-2*grip_t)*(1-anchor_weight)
                            goal=native_palm
                        end
                    else
                        goal=native_palm
                        alpha=1
                    end
                end
                if released then
                    goal,support_weight=native_palm,0
                    alpha=actions.one_hand_melee(template) and charge_alpha or alpha+(1-alpha)*charge_alpha
                elseif side=="left" and (dual or actions.one_hand_melee(template) or (staff and charging)) then
                    alpha,support_weight=0,0
                elseif side=="left" and short_support and not reloading then
                    alpha=alpha*(1-smoothstep(.44,.48,hand_span))
                end
                if side=="left" and pistol then
                    alpha,goal=1-smoothstep(.14,.24,hand_span),native_palm
                end
                if blend_reload then
                    goal=goal+(native_palm-goal)*reload_phase
                    alpha=alpha+(reload_mix-alpha)*reload_phase
                end
                if support_weight>0 then
                    goal=goal+(support_point-goal)*support_weight
                    alpha=alpha+(1-alpha)*support_weight
                end
                if side=="left" and ranged and alpha<.0001 and not shotgun then
                    filter.reload_wrist,filter.goal=nil,nil
                    alpha=0
                end
                if not casting and (alpha>0 or (blend_reload and shotgun)) then
                    if side=="right" then
                        primary_goal=goal
                        primary_knuckles={a.row[1],b.row[1],c.row[1],w}
                    end
                    local forward=source_points[middle]-source_points[prefix.."hand"]
                    local source_forward=positions[b.row[1]]-positions[w]
                    local orientation_weight=single and 1 or released and smoothstep(0,.25,alpha) or (ranged and 1 or alpha)
                    local delta=aim(Q.from_elements(0,0,0,1),source_forward,forward,math.pi*orientation_weight)
                    if V.length(forward)>1e-6 and V.length(source_forward)>1e-6 then
                        local axis=V.normalize(Q.rotate(delta,source_forward))
                        local across=Q.rotate(delta,positions[c.row[1]]-positions[a.row[1]])
                        local native_across=source_points[ring]-source_points[index]
                        delta=aim(delta,across-axis*V.dot(across,axis),
                            native_across-axis*V.dot(native_across,axis),math.pi*orientation_weight)
                    end
                    local offset=Q.rotate(delta,(knuckles-positions[w])*palm_fraction)
                    local l1,l2=V.length(positions[e]-positions[u]),V.length(positions[w]-positions[e])
                    local slide=side=="left" and native_palms.right and not preview and (not reloading or ranged)
                        and (not charging or released)
                        and not support and (not short_support or hand_span<.48)
                        and actions.uses_shaft(template)
                    local shaft=slide and (native_palm-native_palms.right)
                    local shaft_weight=slide and smoothstep(.83,1,alpha)*(1-reload_phase)*(1-charge_alpha) or 0
                    local shaft_offset
                    if support_weight>0 and primary_goal then
                        -- Treat the guard as its own rail; neither lateral position nor
                        -- height comes from the right-hand pistol grip.
                        shaft=Q.rotate(contact.rotation,V(0,.034/.45,0))
                        shaft_offset=support_point-shaft-primary_goal
                        shaft_weight=support_weight
                    end
                    hands[#hands+1]={side=side,prefix=prefix,u=u,e=e,w=w,l1=l1,l2=l2,
                        alpha=alpha,delta=delta,wrist=goal-offset,tracks_native=tracks_native,reload_mix=reload_mix,
                        shaft=shaft,shaft_offset=shaft_offset,shaft_weight=shaft_weight,palm_offset=offset,
                        charge_adjustment=charging and not released and side=="left" and (native_palm-goal)*(1-alpha)}
                end
            end
        end
        -- Project a shared translation into the intersection of the two arm
        -- reach spheres before solving elbows. Leave the weapon's rotation intact.
        local adjustment={}
        for i=1,#hands do adjustment[i]=V(0,0,0) end
        for _=1,(single or casting) and 0 or 12 do
            for i,hand in ipairs(hands) do
                local next_shift=shift+adjustment[i]
                local wrist=hand.wrist+next_shift
                if hand.shaft and primary_goal then
                    local rail=closest_shaft(primary_goal+(hand.shaft_offset or V(0,0,0))+next_shift-hand.palm_offset,hand.shaft,positions[hand.u])
                    wrist=wrist+(rail-wrist)*hand.shaft_weight
                end
                local ray=wrist-positions[hand.u]
                local distance=V.length(ray)
                local reach=(hand.l1+hand.l2)*(.985-.045*hand.shaft_weight)
                local reach_weight=hand.side=="left" and shotgun and (1-reload_phase) or 1
                local step=not hand.tracks_native and distance>reach
                    and ray*((distance-reach)/distance*hand.alpha*reach_weight) or V(0,0,0)
                shift=next_shift-step
                adjustment[i]=step
            end
        end
        -- Add receiver clearance only where it preserves the current reach.
        local clearance=(shotgun and .04*(1-reload_phase))
            or (not reloading and (template=="bolter_p1_m1" and .04 or (revolver and .02 or 0))) or 0
        if clearance>0 and not revolver and #hands<2 then
            clearance=0
        end
        if clearance>0 then
            for _,hand in ipairs(hands) do
                if hand.shaft and primary_goal then
                    local shoulder=positions[hand.u]
                    local nearest=closest_shaft(primary_goal+(hand.shaft_offset or V(0,0,0))+shift-hand.palm_offset,hand.shaft,shoulder)
                    local ray=nearest-shoulder
                    local radius=(hand.l1+hand.l2)*.94
                    local slack=radius*radius-V.dot(ray,ray)
                    local allowed=math.max(0,math.sqrt(math.max(0,ray.y*ray.y+slack))-ray.y)
                    clearance=clearance+(math.min(clearance,allowed)-clearance)*hand.shaft_weight
                elseif not hand.tracks_native then
                    if hand.side=="left" then
                        clearance=clearance*math.max(0,(hand.alpha-.9)*10)
                    end
                    local ray=hand.wrist+shift-positions[hand.u]
                    local radius=(hand.l1+hand.l2)*.985
                    local slack=math.max(0,radius*radius-V.dot(ray,ray))
                    local allowed=math.sqrt(ray.y*ray.y+slack)-ray.y
                    clearance=math.min(clearance,allowed)
                end
            end
            shift=shift+V(0,clearance,0)
        end
        local travel=V.length(shift)
        local maximum_travel=single and .48 or preview and .45 or .38
        if travel>maximum_travel then shift=shift*(maximum_travel/travel) end
        local state=binding.weapon_contact
        if state and state.weapon==weapon and state.template==template then
            local previous=state.shift:unbox()
            local delta=shift-previous
            local length=V.length(delta)
            local speed=1.35+2.65*reload_phase
            if not preview and template and template:match("^thunderhammer_2h_") and state.position and dt and dt>0 then
                local native_speed=V.length(contact.position-state.position:unbox())/dt
                speed=speed+math.min(.9,math.max(0,(native_speed-.65)*.4))
            end
            local step=math.min(math.max(dt or 0,0),.1)*speed
            if length>step then
                local wanted=shift
                shift=previous+delta*(step/length)
                if state.position and step>0 then
                    local stock_motion=contact.position-state.position:unbox()
                    local stock_speed=V.length(stock_motion)
                    local extra=wanted-shift
                    local a=V.dot(extra,extra)
                    if stock_speed>step and a>1e-10 then
                        -- Spend the extra correction only when it fits within the
                        -- apparent motion that the native animation already makes.
                        local visible=stock_motion+shift-previous
                        local bound=math.max(stock_speed,V.length(visible))
                        local b=V.dot(visible,extra)
                        local c=V.dot(visible,visible)-bound*bound
                        local fraction=math.min(1,math.max(0,(-b+math.sqrt(math.max(0,b*b-a*c)))/a))
                        local forward=V.dot(visible,stock_motion)
                        local extra_forward=V.dot(extra,stock_motion)
                        if extra_forward<0 then
                            fraction=math.min(fraction,math.max(0,forward/-extra_forward))
                        end
                        shift=shift+extra*fraction
                    end
                end
            end
        end
        binding.weapon_contact={weapon=weapon,template=template,shift=Vector3Box(shift),position=Vector3Box(contact.position)}
        for _,hand in ipairs(hands) do
            local shoulder=not hand.shaft and binding.roles[hand.prefix.."shoulder"]
            local target=hand.wrist+shift
            local deficit=V.length(target-positions[hand.u])-(hand.l1+hand.l2)*.99
            if shoulder and deficit>0 then
                local key=shoulder.row[1]
                local pivot=positions[key]
                local weight=math.min(1,deficit/.06)
                local limit=math.rad(18)*hand.alpha*weight*weight*(3-2*weight)
                corrected[key]=aim(rotations[key],positions[hand.u]-pivot,target-pivot,limit)
                evaluate(false)
            end
        end
        for _,hand in ipairs(hands) do
            local hand_shift=shift
            if single then
                -- Use the final free-palm orientation for the swipe anchor too.
                local i,m,r,w=unpack(primary_knuckles)
                local wrist=positions[w]
                single_turn=palm_turn(positions[m]-wrist,source_points.j_righthandmiddle1-source_points.j_righthand,
                    positions[r]-positions[i],source_points.j_righthandring1-source_points.j_righthandindex1)
                hand_shift=wrist+Q.rotate(single_turn,primary_palm()-wrist)-primary_goal
            elseif hand.side=="left" and primary_goal and (ranged or hand.shaft or hand.tracks_native or charging or rig_data.follow_final_primary) then
                -- Right is solved first. Track the same final translation that
                -- moves the magazine or hammer, including the primary reach clamp.
                evaluate(false)
                hand_shift=primary_palm()-primary_goal
            end
            local goal=hand.wrist+hand_shift
            if hand.charge_adjustment then goal=goal+hand.charge_adjustment end
            if hand.shaft and primary_goal then
                local origin=primary_palm()+(hand.shaft_offset or V(0,0,0))-hand.palm_offset
                local shoulder=positions[hand.u]
                local reach=.94*(hand.l1+hand.l2)
                local clavicle=binding.roles[hand.prefix.."shoulder"]
                if clavicle then
                    local key=clavicle.row[1]
                    local pivot=positions[key]
                    local nearest=closest_shaft(origin,hand.shaft,shoulder)
                    local upper,to_goal=shoulder-pivot,nearest-pivot
                    local a,b=V.length(upper),V.length(to_goal)
                    if a*b>1e-8 then
                        local angle=math.acos(math.max(-1,math.min(1,V.dot(upper,to_goal)/(a*b))))
                        local cosine=(a*a+b*b-(reach-.001)^2)/(2*a*b)
                        local needed=angle-math.acos(math.max(-1,math.min(1,cosine)))
                        local limit=math.max(0,math.min(math.rad(18),needed))
                            *smoothstep(0,.026,V.length(nearest-shoulder)-reach)*hand.shaft_weight
                        limit=filter.clavicle and filter.clavicle+(limit-filter.clavicle)*blend or limit
                        filter.clavicle=limit
                        corrected[key]=aim(rotations[key],upper,to_goal,limit)
                        evaluate(false)
                        shoulder=positions[hand.u]
                    end
                end
                local alpha=shaft_reach(origin,hand.shaft,shoulder,reach)
                local previous=filter.alpha
                local filtered=previous and previous+(alpha-previous)*blend or alpha
                -- Clamp the filtered coefficient to the current reach maximum.
                filter.alpha=math.min(filtered,alpha)
                local rail_goal=origin+hand.shaft*filter.alpha
                local ray=rail_goal-shoulder
                rail_goal=shoulder+ray*math.min(1,reach/math.max(V.length(ray),1e-8))
                goal=goal+(rail_goal-goal)*hand.shaft_weight
            end
            if hand.side=="left" and not hand.tracks_native and primary_goal then
                -- Filter in weapon space, preserving native motion of the entire weapon.
                local anchor=primary_palm()
                local inverse=Q.inverse(contact.rotation)
                local relative=Q.rotate(inverse,goal-anchor)
                local previous=filter.goal and filter.goal:unbox()
                if previous then
                    local mix=blend+(1-blend)*smoothstep(.012,.065,V.length(relative-previous))
                    relative=previous+(relative-previous)*mix
                end
                filter.goal=Vector3Box(relative)
                goal=anchor+Q.rotate(contact.rotation,relative)
            elseif hand.side=="left" and hand.tracks_native then
                -- Smooth only the adaptation offset. Preserve the native swipe velocity.
                local native=source_points.j_lefthand
                local offset=goal-native
                local old=filter.swipe and filter.swipe:unbox()
                if old then offset=old+(offset-old)*blend end
                filter.swipe=Vector3Box(offset)
                goal=native+offset
            end
            local target=positions[hand.w]+(goal-positions[hand.w])*hand.alpha
            if single and hand.tracks_native then
                -- Limit adaptation, not the underlying animation, even on the first frame.
                local rest=positions[hand.w]
                local previous=filter.swipe_offset and filter.swipe_offset:unbox() or V(0,0,0)
                local change=target-rest-previous
                local step=1.8*math.max(0,dt or 0)
                local offset=previous+change*math.min(1,step/math.max(V.length(change),1e-7))
                filter.swipe_offset=Vector3Box(offset)
                target=rest+offset
            elseif ranged and hand.side=="left" then
                local previous=filter.reload_wrist and filter.reload_wrist:unbox()
                local native=source_points.j_lefthand
                -- Keep native animation deltas while damping changes in adaptation.
                local offset=target-native
                if previous then
                    local change=offset-previous
                    local distance=V.length(change)
                    local step=1.1*math.max(0,dt or 0)
                    if distance>step and distance>1e-6 then offset=previous+change*(step/distance) end
                end
                filter.reload_wrist=Vector3Box(offset)
                target=native+offset
            end
            local pole=positions[hand.u]+source_points[hand.prefix.."forearm"]-source_points[hand.prefix.."arm"]
            if hand.side=="left" then
                pole=positions[hand.e]+(pole-positions[hand.e])*hand.alpha
            end
            local bend,tip=hinge(positions[hand.u],pole,target,hand.l1,hand.l2)
            if bend then
                corrected[hand.u]=aim(rotations[hand.u],positions[hand.e]-positions[hand.u],bend-positions[hand.u])
                corrected[hand.e]=aim(rotations[hand.e],positions[hand.w]-positions[hand.e],tip-bend)
                local forearm_change=Q.multiply(corrected[hand.e],Q.inverse(rotations[hand.e]))
                if hand.side=="left" then
                    local mid=binding.roles.j_lefthandmiddle1.row[1]
                    local initial=hand.delta
                    hand.delta=wrist_cone(initial,tip-bend,positions[mid]-positions[hand.w])
                    if hand.delta~=initial then finger_turn=Q.multiply(hand.delta,Q.inverse(initial)) end
                end
                local wrist_diff=Q.multiply(hand.delta,Q.inverse(forearm_change))
                corrected[hand.e]=share_forearm_roll(corrected[hand.e],wrist_diff,tip-bend)
                corrections[hand.prefix.."arm"]=Q.multiply(corrected[hand.u],Q.inverse(desired[hand.u]))
                corrections[hand.prefix.."forearm"]=Q.multiply(corrected[hand.e],Q.inverse(desired[hand.e]))
                for _,entry in ipairs(binding.rows) do
                    local row=entry.row
                    if entry.from and (row[6]:sub(1,#hand.prefix+4)==hand.prefix.."hand" or (finger_turn and hand.side=="left" and row[6]:match("^j_leftinhand"))) then
                        corrected[row[1]]=Q.multiply(hand.delta,rotations[row[1]])
                    end
                end
            end
        end
    else
        binding.weapon_contact=nil
        binding.offhand_filter=nil
    end
    local alpha_by_side={}
    for _,hand in ipairs(hands or {}) do alpha_by_side[hand.side]=.9+.1*hand.alpha end
    do
        evaluate(false)
        for _,side in ipairs({"left","right"}) do
            local prefix="j_"..side
            local names={prefix.."hand",prefix.."handmiddle1",prefix.."handindex1",prefix.."handring1"}
            local w,m,i,r=binding.roles[names[1]],binding.roles[names[2]],binding.roles[names[3]],binding.roles[names[4]]
            if w and m and i and r and not alpha_by_side[side] and not (relaxed_offhand and side=="left") then
                local wrist=positions[w.row[1]]
                local forward=positions[m.row[1]]-wrist
                local native_forward=source_points[names[2]]-source_points[names[1]]
                local across=positions[r.row[1]]-positions[i.row[1]]
                local native_across=source_points[names[4]]-source_points[names[3]]
                local delta=side=="right" and single_turn or palm_turn(forward,native_forward,across,native_across)
                local fore=binding.roles[prefix.."forearm"]
                if single and side=="left" and fore then
                    local initial=delta
                    delta=wrist_cone(delta,wrist-positions[fore.row[1]],forward)
                    if delta~=initial then finger_turn=Q.multiply(delta,Q.inverse(initial)) end
                end
                if fore then
                    local key=fore.row[1]
                    corrected[key]=share_forearm_roll(rotations[key],delta,wrist-positions[key])
                end
                for _,entry in ipairs(binding.rows) do
                    local row=entry.row
                    if entry.from and (row[6]:sub(1,#prefix+4)==prefix.."hand"
                        or row[6]:sub(1,#prefix+6)==prefix.."inhand") then
                        corrected[row[1]]=Q.multiply(delta,rotations[row[1]])
                    end
                end
            end
        end
    end
    evaluate(false)
    for _,side in ipairs({"left","right"}) do
        local strength=(single and side=="right") and 1 or alpha_by_side[side] or .9
        if not (relaxed_offhand and side=="left") then
            local prefix="j_"..side.."hand"
            for _,digit in ipairs({"thumb","index","middle","ring","pinky"}) do
                local labels={prefix..digit.."1",prefix..digit.."2",prefix..digit.."3"}
                local chain={binding.roles[labels[1]],binding.roles[labels[2]],binding.roles[labels[3]]}
                if chain[1] and chain[2] and chain[3] then
                    local a,b,c=chain[1].row[1],chain[2].row[1],chain[3].row[1]
                    local first=positions[b]-positions[a]
                    local second=positions[c]-positions[b]
                    local native_first=source_points[labels[2]]-source_points[labels[1]]
                    local native_second=source_points[labels[3]]-source_points[labels[2]]
                    if side=="left" and finger_turn then
                        native_first=Q.rotate(finger_turn,native_first)
                        native_second=Q.rotate(finger_turn,native_second)
                    end
                    local delta=aim(Q.from_elements(0,0,0,1),first,native_first,.85*strength)
                    local terminal=aim(delta,Q.rotate(delta,second),native_second,1.05*strength)
                    local curl=side=="right" and curl_weight>0 and bolter_curl[digit]
                    if curl then
                        -- Adjust the bend in the current finger plane, preserving grip and bone lengths.
                        local forward=Q.rotate(delta,first)
                        local tip=Q.rotate(terminal,second)
                        local axis=V.cross(forward,tip)
                        local length=V.length(axis)
                        if length>1e-8 then
                            local angle=math.atan2(length,V.dot(forward,tip))
                            local change=math.max(-.21,math.min(.21,(curl-angle)*.4))*curl_weight
                            terminal=Q.multiply(Q.axis_angle(axis/length,change),terminal)
                        end
                    end
                    corrected[a]=Q.multiply(delta,rotations[a])
                    corrected[b]=Q.multiply(terminal,rotations[b])
                    corrected[c]=Q.multiply(terminal,rotations[c])
                end
            end
        end
    end
    if output then output.translation.name=nil end
    evaluate(true)
    if primary_goal then
        -- Align the visual assembly with the final primary hand, including the
        -- reach clamp, wrist orientation and finger alignment of this frame.
        shift=primary_palm()-primary_goal
    end
    if left_indices then
        -- Same palm fraction as the right hand, without seven extra temporary vectors.
        local i,j,k,h=unpack(left_indices)
        local a,b,c,w=positions[i],positions[j],positions[k],positions[h]
        local lx=w.x+((a.x+b.x+c.x)/3-w.x)*palm_fraction-left_native.x
        local ly=w.y+((a.y+b.y+c.y)/3-w.y)*palm_fraction-left_native.y
        local lz=w.z+((a.z+b.z+c.z)/3-w.z)*palm_fraction-left_native.z
        return true,shift.x,shift.y,shift.z,lx,ly,lz
    end
    return true,shift.x,shift.y,shift.z
end

return M





end
