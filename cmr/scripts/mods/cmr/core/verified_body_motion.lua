local function floor_planes_for(source,physics_world)
    if not (physics_world and PhysicsWorld and PhysicsWorld.raycast and ScriptUnit) then return end
    local data=ScriptUnit.has_extension(source,"unit_data_system")
    if not (data and data.read_component) then return end
    local ok,state=pcall(data.read_component,data,"inair_state")
    if not (ok and state) then return end
    if state.on_ground==false then return false end
    if state.on_ground~=true then return end
    local planes
    for _,side in ipairs({"left","right"}) do
        local toe="j_"..side.."toebase"
        if Unit.has_node(source,toe) then
            local p=Unit.world_position(source,Unit.node(source,toe))
            local success,hit,point,_,normal=pcall(PhysicsWorld.raycast,physics_world,
                p+Vector3(0,0,.20),Vector3(0,0,-1),.55,"closest",
                "types","statics","collision_filter","filter_player_mover")
            if success and hit and point and normal and normal.z>.3 then
                planes=planes or {}
                planes[side]={point=point,normal=normal}
            end
        end
    end
    return planes
end

local function action_kind(extension,source,template_name)
    if not extension then return end
    local data=extension._unit_data_extension
        or ScriptUnit and ScriptUnit.has_extension(source,"unit_data_system")
    if not data or not data.read_component or not template_name then return end
    local weapon=extension._weapon_extension
    local template=weapon and weapon:weapon_template()
        or require("scripts/settings/equipment/weapon_templates/weapon_templates")[template_name]
    local component=data:read_component("weapon_action")
    local action=component and template and template.actions and template.actions[component.current_action_name]
    local alternate=data:read_component("alternate_fire")
    return action and action.kind,alternate and alternate.is_active,component and component.current_action_name
end

return function(mod, create_body_driver, create_weapon_driver, animation, physics, temp, actions)
    local cache = {}
    local weapon_driver = create_weapon_driver("cmr",temp,actions)
    if weapon_driver.install_fx then weapon_driver.install_fx(mod) end
    local function get_driver(entry)
        if cache[entry.id] then return cache[entry.id] end
        local rig = mod:io_dofile(entry.runtime_bind)()
        rig.hammer_charge_native_offhand = entry.hammer_charge_native_offhand
        local main, rows
        for stem, data in pairs(rig.parts) do
            if stem:match("_af$") then main,rows = stem,data; break end
        end
        assert(rows,"IAS verified body rig is missing its main part")
        for _, name in ipairs(entry.assets.body) do
            rig.parts[name] = rows
            if type(rig.motion_root) == "table" then rig.motion_root[name] = rig.motion_root[main] end
        end
        cache[entry.id] = create_body_driver(rig,actions)
        return cache[entry.id]
    end

    local function fit_follower(piece,pose)
        local unit=piece.unit
        local indices=piece.pose_indices
        if not indices then indices={}; piece.pose_indices=indices end
        local function node(name)
            local index=indices[name]
            if index==nil then
                index=Unit.has_node(unit,name) and Unit.node(unit,name) or false
                indices[name]=index
            end
            return index
        end
        for name,q in pairs(pose.rotations) do
            local index=node(name)
            if index then Unit.set_local_rotation(unit,index,Quaternion.from_elements(q[1],q[2],q[3],q[4])) end
        end
        local p=pose.translation
        if p.name then
            local index=node(p.name)
            if index then Unit.set_local_position(unit,index,Vector3(p[1],p[2],p[3])) end
        end
    end
    local function solve(driver,state,frame,hold,free,weapon,template,floor,reloading,charging,supporting,root_pose)
        local lead=state.pieces[1]
        local pose=state.pose or {rotations={},translation={}}
        state.pose=pose
        Unit.set_local_pose(lead.unit,1,root_pose)
        local started=state.physics_started and os.clock()
        local ok,x,y,z,lx,ly,lz=temp("body_solve",driver.update,lead.unit,state.source,frame.dt,lead.path,
            frame.preview,hold,free,hold and weapon or nil,template,floor,reloading,charging,supporting,pose,frame.reference)
        if started then state.driver_ms=(state.driver_ms or 0)+(os.clock()-started)*1000 end
        assert(ok,"IAS body bind failed for "..lead.path)
        for i=2,#state.pieces do
            local follower=state.pieces[i]
            Unit.set_local_pose(follower.unit,1,root_pose)
            temp("body_copy",fit_follower,follower,pose)
        end
        return x,y,z,lx,ly,lz
    end

    local function drive(state,frame)
            local source, slot = state.source, frame.slot
            weapon_driver.restore(source)
            local driver = get_driver(state.entry)
            local weapon = slot and slot.unit_3p
            local template = slot and slot.item and slot.item.weapon_template
            local grip = weapon and Unit.alive(weapon)
                and driver.has_grip(template) and template~="unarmed" and template~="unarmed_hub_human"
            local floor = not frame.preview and frame.extension and floor_planes_for(source,frame.extension._physics_world)
            local kind,aiming,name
            if not frame.preview then kind,aiming,name=action_kind(frame.extension,source,template) end
            local reloading=actions.reloading(kind)
            local supporting=aiming or kind=="aim" or kind=="shoot_hit_scan"
                or kind=="flamer_gas" or kind=="flamer_gas_burst"
            local charging=actions.charging(template,name,kind)
            local free = frame.preview or template=="unarmed_hub_human"
            local root_pose = Matrix4x4.from_quaternion_position(Unit.world_rotation(source,1),Unit.world_position(source,1))
            for _, piece in ipairs(state.pieces) do
                physics.restore(piece)
                animation.restore(piece)
            end
            local x,y,z,lx,ly,lz=solve(driver,state,frame,grip,free,weapon,template,floor,reloading,charging,supporting,root_pose)
            state.husk=frame.husk
            -- Independent animation stays dormant in the local test build.
            local started=state.physics_started and os.clock()
            physics.drive(state,frame.dt)
            if started then
                local now=os.clock()
                state.solver_ms=(state.solver_ms or 0)+(now-started)*1000
                started=now
            end
            if grip and (frame.preview or frame.dt and frame.dt>0)
                and not weapon_driver.apply(source,slot,Vector3(x,y,z),state.world,frame.preview,lx,ly,lz,frame.extension) then
                solve(driver,state,frame,false,free,weapon,template,floor,reloading,charging,supporting,root_pose)
            end
            if started then state.weapon_ms=(state.weapon_ms or 0)+(os.clock()-started)*1000 end
    end
    return {restore=weapon_driver.restore,drive=function(state,frame) return temp("body_motion",drive,state,frame) end}
end
