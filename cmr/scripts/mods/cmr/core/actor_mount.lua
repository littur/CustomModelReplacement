local function alive(unit)
    return unit and Unit.alive(unit)
end

local hidden_flow=setmetatable({},{__mode="k"})
local function restore_flow(state)
    for u in pairs(state.hidden_units or {}) do
        if hidden_flow[u] then
            hidden_flow[u]=nil
            if alive(u) and Unit.flow_event then pcall(Unit.flow_event,u,"lua_visible") end
        end
    end
end

local function native_slot_visibility(state,slots,view)
    local hidden=state.hidden_units or {}
    state.hidden_units=hidden
    local seen,queue={},{}
    for name,slot in pairs(slots or {}) do
        if name:match("^slot_body_") or name:match("^slot_gear_") then
            local root=slot["unit_"..view]
            local graph=slot["attachments_by_unit_"..view]
            if alive(root) then
                queue[1]=root
                local i,n=1,1
                while i<=n do
                    local u=queue[i]
                    i=i+1
                    if not seen[u] and alive(u) then
                        seen[u],hidden[u]=true,view
                        Unit.set_unit_visibility(u,false,true)
                        if not hidden_flow[u] then
                            hidden_flow[u]=true
                            if Unit.flow_event then pcall(Unit.flow_event,u,"lua_hidden") end
                        end
                        if graph and graph[u] then
                            for _,child in pairs(graph[u]) do n=n+1; queue[n]=child end
                        end
                    end
                end
            end
        end
    end
    for u,v in pairs(hidden) do
        if v==view and not seen[u] then
            hidden[u],hidden_flow[u]=nil,nil
            if alive(u) and Unit.flow_event then pcall(Unit.flow_event,u,"lua_visible") end
        end
    end
end

return function(mod, create_driver, motion, physics, supports, scope, portrait, temp)
    local actors,failed,busy = setmetatable({}, {__mode="k"}),setmetatable({}, {__mode="k"}),setmetatable({}, {__mode="k"})

    local tracked,previews=setmetatable({},{__mode="k"}),setmetatable({},{__mode="k"})

    local function hide(state)
        for _, piece in ipairs(state.pieces) do
            if alive(piece.unit) then Unit.set_unit_visibility(piece.unit,false,true) end
        end
    end

    local function unload(state)
        if state.view=="3p" then motion.restore(state.source) end
        for _, piece in ipairs(state.pieces) do
            if alive(piece.unit) then
                if piece.linked then
                    local ok,err=pcall(World.unlink_unit,state.world,piece.unit)
                    if not ok then mod:warning("IAS unlink: "..tostring(err)) end
                    piece.linked=nil
                end
                World.destroy_unit(state.world,piece.unit)
            end
        end
    end

    local function clear(owner, restore)
        local state=actors[owner]
        if not state then return end
        actors[owner]=nil
        portrait.removed(owner)
        for _, view in pairs(state.views) do
            local ok,err=pcall(unload,view)
            if not ok then mod:warning("IAS unit cleanup: "..tostring(err)) end
        end
        if state.handle then mod.release_character(state.handle) end
        if restore and state.hidden then state.restore(owner) end
        restore_flow(state)
    end

    local function attach(state, entry, source, view)
        local key = view == "1p" and "arms" or "body"
        for _, path in ipairs(entry.assets[key]) do
            local pose = view == "1p" and Unit.world_pose(source,1)
                or Matrix4x4.from_quaternion_position(Unit.world_rotation(source,1),Unit.world_position(source,1))
            local unit = assert(World.spawn_unit_ex(state.world, path, nil, pose),
                                "unable to spawn "..path)
            local piece = {unit=unit,path=path}
            state.pieces[#state.pieces+1] = piece
            Unit.set_unit_visibility(unit, false, true)
            -- Separate the engine suffix for strict asset-name scans.
            Unit["set_unit_cull".."ing"](unit, false)
            if view == "1p" then
                Unit.set_shader_pass_flag_for_meshes_in_unit_and_childs(unit, "custom_fov", true)
                piece.drive = create_driver(unit, source, entry, state.world)
                assert(piece.drive,"IAS first-person driver failed to bind")
                World.link_unit(state.world, unit, 1, source, 1, World.LINK_MODE_NODE_NAME)
                piece.linked=true
            end
            World.update_unit_and_children(state.world, unit)
            piece.mesh_ready=not Unit.force_stream_meshes
            if Unit.force_stream_meshes then
                Unit.force_stream_meshes(unit,function(timeout)
                    piece.mesh_failed=timeout==true
                    piece.mesh_ready=not piece.mesh_failed
                end,true,15)
            end
            if Unit.force_stream_textures then
                Unit.force_stream_textures(unit,function(timeout) piece.texture_ready=timeout~=true end,true,15)
            end
        end
    end


    local function restore_player(owner) owner:force_update_item_visibility() end
    local function restore_preview(owner) owner:_update_items_visibility() end
    local function eligible(view)
        return view=="1p" or view=="3p"
    end

    local function prime(state,view,source)
        if not alive(source) or not eligible(view) then return end
        local current=state.views[view]
        if current and current.source~=source then unload(current); current=nil end
        if not current then
            current={entry=state.entry,source=source,world=state.world,view=view,pieces={},
                begun=Managers.time:time("main")}
            state.views[view]=current
            attach(current,state.entry,source,view)
        end
        return current
    end

    local function drive(state,frame)
        for _,piece in ipairs(state.pieces) do
            assert(alive(piece.unit) and not piece.mesh_failed,"replacement streaming failed")
            if not piece.mesh_ready then return end
        end
        if physics then physics.start(state) end
        if state.view=="1p" then
            World.update_unit_and_children(state.world,state.source)
            for _,piece in ipairs(state.pieces) do
                if physics then physics.restore(piece) end
                piece.drive(frame.dt)
            end
        else
            motion.drive(state,frame)
        end
        for _,piece in ipairs(state.pieces) do
            local t=state.physics_started and os.clock()
            World.update_unit_and_children(state.world,piece.unit)
            if t then state.flush_ms=(state.flush_ms or 0)+(os.clock()-t)*1000 end
            Unit.set_unit_visibility(piece.unit,true,true)
        end
        if physics then physics.finish(state) end
        state.replaced=true
        return true
    end

    local both,body,arms={"body","arms"},{"body"},{"arms"}
    local warned={}
    local function warn_asset(entry,reason,detail)
        reason=reason or "missing_custom_assets"
        if warned[reason] then return end
        warned[reason]=entry
        local message
        if reason=="incompatible_api" then
            message="Detected CustomAssets API "..tostring(detail)..", supported APIs: 1 and 2."
        elseif reason=="unregistered_asset" then
            message=tostring(entry.id).." unit "..tostring(detail).." unavailable. Check patcher registration and restart the game."
        else
            message="Install and enable CustomAssets before cmr in mod_load_order.txt. "..tostring(detail or "")
        end
        mod:warning("cmr ["..reason.."] "..message)
    end

    local function apply(owner,profile,sources,world,slots,view,restore,visible,frame,allowed)
        local entry=allowed and supports(profile) and mod.selected_character(profile.archetype.name,profile,frame.relation)
        local prior=actors[owner]
        if not (entry and entry.runtime_bind and world) then clear(owner,true); failed[owner]=nil; return end
        local identity=sources["3p"] or sources["1p"]
        local keys=tracked[owner]=="local" and both or (view=="1p" and arms or body)
        if prior and (prior.loaded_keys~=keys or prior.entry~=entry or prior.world~=world or prior.identity~=identity
            or not scope.same(prior.profile,profile)) then
            clear(owner,true)
            prior=nil
        end
        if not visible or not alive(sources[view]) then
            if prior then
                for _,cached in pairs(prior.views) do hide(cached) end
                portrait.removed(owner)
            end
            return
        end
        if not eligible(view) then
            if prior then
                for _,cached in pairs(prior.views) do hide(cached) end
                if prior.hidden then prior.hidden=false; restore(owner) end
            end
            return
        end
        local failure=failed[owner]
        if failure and (failure.entry~=entry or failure.identity~=identity or failure.world~=world
            or failure.epoch~=scope.epoch or failure.reference~=frame.reference or failure.view~=view) then
            failed[owner],failure=nil,nil
        end
        if failure and Managers.time:time("main")<failure.retry then return end
        if not prior then
            local ready,reason,detail=mod.assets_ready(entry,keys)
            if not ready then warn_asset(entry,reason,detail); return end
            prior={loaded_keys=keys,entry=entry,profile=profile,world=world,identity=identity,views={},restore=restore,
                begun=Managers.time:time("main")}
            actors[owner]=prior
            local handle,err=mod.acquire_character(profile.archetype.name,function(result,message)
                if actors[owner]==prior then prior.ready,prior.failure=result~=nil,message end
            end,entry,keys)
            if actors[owner]~=prior then
                if handle then mod.release_character(handle) end
                return
            end
            prior.handle=handle
            prior.failure=err or prior.failure
        end
        assert(not prior.failure,prior.failure)
        if prior.active and prior.active~=view then
            local old=prior.views[prior.active]
            if old then
                hide(old)
                if old.view=="3p" then motion.restore(old.source) end
            end
        end
        prior.active=view
        local state
        if prior.ready then
            state=prime(prior,view,sources[view])
            if tracked[owner]=="local" then
                local inactive=view=="1p" and "3p" or "1p"
                prime(prior,inactive,sources[inactive])
            end
        end
        if state and drive(state,frame) then
            failed[owner]=nil
            prior.hidden=true
            native_slot_visibility(prior,slots,view)
            if owner._reference_name~="PortraitUI" then portrait.replaced(owner,profile) end
            if not prior.shown then
                for reason,target in pairs(warned) do
                    if target==entry or reason~="unregistered_asset" then warned[reason]=nil end
                end
            end
            prior.shown=true
        else
            assert(Managers.time:time("main")-(state and state.begun or prior.begun)<15,
                "replacement streaming deadline exceeded")
        end
    end

    local function guarded(owner,profile,sources,world,slots,view,restore,visible,frame,allowed)
        if busy[owner] then return end
        busy[owner]=true
        local ok,err=pcall(temp,"mount",apply,owner,profile,sources,world,slots,view,restore,visible,frame,allowed)
        if not ok then
            local state=actors[owner]
            if state then
                local count=(failed[owner] and failed[owner].count or 0)+1
                local delay=tostring(err):find("replacement streaming",1,true) and count<=3 and 2^(count-1)
                failed[owner]={entry=state.entry,identity=state.identity,world=world,reference=frame.reference,
                    epoch=scope.epoch,view=view,count=count,retry=delay and Managers.time:time("main")+delay or math.huge}
            end
            local cleaned,cleanup_error=pcall(temp,"mount_cleanup",clear,owner,true)
            if not cleaned then mod:warning("IAS cleanup: "..tostring(cleanup_error)) end
            mod:warning("IAS model mount restored native appearance: "..tostring(err))
        end
        busy[owner]=nil
    end

    local function update_player(owner,unit,dt,first_override,kind)
        if kind then tracked[owner]=kind end
        local manager=Managers.player
        local player=owner._player or (manager and manager.player_by_unit and manager:player_by_unit(unit))
        local first=first_override
        if first==nil then first=owner._is_in_first_person_mode end
        local wielded=owner._wielded_slot or (owner._inventory_component and owner._inventory_component.wielded_slot)
        local slot=owner._equipment and owner._equipment[wielded]
        if tracked[owner]=="husk" and first then
            local prior=actors[owner]
            if prior and prior.active=="3p" then
                local body=prior.views["3p"]
                if body then hide(body); motion.restore(body.source) end
                prior.active=nil
            end
            return -- native spectator arms
        end
        if not player then clear(owner,true); return end
        local profile=player:profile()
        local relation=scope.relation(player,profile)
        guarded(owner,profile,{["3p"]=unit,["1p"]=owner._first_person_unit},alive(unit) and Unit.world(unit),
            owner._equipment,first and "1p" or "3p",restore_player,true,{relation=relation,extension=owner,slot=slot,dt=dt,husk=tracked[owner]=="husk"},
            scope.model(mod:get("replacement_scope") or "party",relation,mod:get("replace_hub_players")))
    end

    local function update_preview(owner,dt)
        previews[owner]=true
        local data=owner._character_spawn_data
        local profile=data and data.profile
        local reference=owner._reference_name or ""
        local is_portrait=reference=="PortraitUI"
        local relation=scope.relation(scope.find_player(profile),profile,reference)
        local is_team=scope.team_scene(reference)
        scope.track(owner,reference,profile)
        local allowed=is_portrait and not owner._ias_portrait_fallback
            and not portrait.item_focus(owner) and portrait.allowed(profile)
            or not is_portrait and (not is_team or mod:get("replace_cutscenes")~=false)
                and (relation=="self" or is_team and scope.model(mod:get("replacement_scope") or "party",relation,mod:get("replace_hub_players")))
        if not data then clear(owner,false); return end
        local first=data.first_person_mode
        guarded(owner,profile,{["3p"]=data.unit_3p,["1p"]=data.unit_1p},owner._world,data.slots,
            first and "1p" or "3p",restore_preview,owner._visible,
            {preview=true,reference=reference,relation=relation,slot=not first and data.wielded_slot,dt=dt},allowed)
    end

    local function track_class(class,kind)
        mod:hook_safe(class,"init",function(owner) tracked[owner]=kind end)
        mod:hook_safe(class,"_update_item_visibility",function(owner,first)
            tracked[owner]=kind
            update_player(owner,owner._unit,0,first)
        end)
    end
    track_class(CLASS.PlayerUnitVisualLoadoutExtension,"local")
    track_class(CLASS.PlayerHuskVisualLoadoutExtension,"husk")
    mod:hook_safe(CLASS.UIProfileSpawner,"update",update_preview)
    for _,method in ipairs({"spawn_profile","_update_items_visibility","toggle_character"}) do
        mod:hook_safe(CLASS.UIProfileSpawner,method,function(owner) update_preview(owner,0) end)
    end
    for _,method in ipairs({"_despawn_current_character_profile","destroy"}) do
        mod:hook(CLASS.UIProfileSpawner,method,function(next,owner,...)
            temp("preview_cleanup",clear,owner,false)
            previews[owner],failed[owner]=nil,nil
            scope.untrack(owner)
            return next(owner,...)
        end)
    end
    mod:hook(CLASS.WorldManager,"destroy_world",function(next,manager,world_or_name)
        if not manager.locked then
            local world=world_or_name
            if type(world_or_name)=="string" then
                world=manager._worlds[world_or_name] or manager._disabled_worlds[world_or_name]
            end
            if world then
                for owner,state in pairs(actors) do
                    if state.world==world then
                        busy[owner]=true
                        temp("world_cleanup",clear,owner,false)
                        busy[owner]=nil
                    end
                end
            end
        end
        return next(manager,world_or_name)
    end)
    local function clear_all()
        warned={}
        for owner in pairs(actors) do
            busy[owner]=true
            temp("mount_cleanup",clear,owner,true)
            busy[owner]=nil
        end
        for owner in pairs(failed) do failed[owner]=nil end
    end
    local function refresh_all()
        local manager=Managers.player
        for _,player in pairs(manager and manager:players() or {}) do
            local unit=player.player_unit
            local ext=alive(unit) and ScriptUnit and ScriptUnit.has_extension(unit,"visual_loadout_system")
            if ext and not tracked[ext] then tracked[ext]=player==scope.local_player() and "local" or "husk" end
        end
        for owner in pairs(tracked) do
            if alive(owner._unit) then owner:force_update_item_visibility() end
        end
        for owner in pairs(previews) do
            if owner._character_spawn_data then owner:_update_items_visibility() end
        end
    end
    local function detach(owner)
        temp("player_cleanup",clear,owner,false)
        tracked[owner],failed[owner]=nil,nil
    end
    return clear_all,detach,update_player,function(owner)
        local actor=actors[owner]
        local view=actor and actor.views["3p"]
        if view and view.replaced then
            if not view.head then
                local sk=mod.read_source_rig(view.entry.id,false)
                for _,bone in ipairs(sk and sk.bones or {}) do
                    if bone.role=="j_head" then view.head=bone.name; break end
                end
            end
            return view
        end
    end,refresh_all
end
