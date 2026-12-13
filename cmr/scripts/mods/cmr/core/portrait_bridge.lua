return function(mod,scope,supports)
    local pending,last=false,-math.huge
    local active=setmetatable({},{__mode="k"})
    local shots=setmetatable({},{__mode="k"})
    local item_spawners=setmetatable({},{__mode="k"})
    local focus_request=false
    local M={}
    function M.item_focus(spawner)
        return focus_request or item_spawners[spawner]
    end
    function M.refresh() pending=true end
    function M.replaced(owner,profile)
        if not scope.same(active[owner],profile) then active[owner]=profile; M.refresh() end
    end
    function M.removed(owner)
        if active[owner] then active[owner]=nil; M.refresh() end
    end
    function M.allowed(profile)
        if not supports(profile) or (mod:get("replace_cutscenes")==false and scope.in_scene()) then return false end
        local relation=scope.relation(scope.find_player(profile),profile)
        if not scope.model(mod:get("replacement_scope") or "party",relation,mod:get("replace_hub_players")) then return false end
        return scope.portrait(mod:get("portrait_mode") or "party",relation,
            mod.selected_character(profile.archetype.name,profile,relation)~=nil)
    end
    function M.setting_changed(key)
        if key:match("^character_") or key=="replacement_scope" or key=="portrait_mode" or key=="replace_cutscenes" then
            M.refresh()
        end
    end
    local in_menu=false
    function M.update()
        if scope.update() then M.refresh() end
        local ui=Managers.ui
        local menu=ui and ui.view_active and ui:view_active("main_menu_view") or false
        if menu and not in_menu then M.refresh() end
        in_menu=menu
        if not pending or os.clock()-last<.25 then return end
        local handlers=Managers.ui and Managers.ui._back_buffer_render_handlers
        local portraits=handlers and handlers.portraits
        if portraits and portraits.update_all then
            pending=false
            last=os.clock()
            portraits:update_all()
        end
    end
    local hooked_main_menu,hooked_portrait=false,false
    function M.install(status)
        mod:hook_require("scripts/ui/views/main_menu_view/main_menu_view",function(MainMenuView)
            if hooked_main_menu then return end
            hooked_main_menu=true
            mod:hook_safe(MainMenuView,"_event_profiles_changed",M.refresh)
        end)
        mod:hook_require("scripts/ui/portrait_ui",function(Portrait)
            if hooked_portrait then return end
            hooked_portrait=true
            mod:hook(Portrait,"_spawn_profile",function(next,self,profile,render_context)
                local before=focus_request
                local item=render_context and render_context.camera_focus_slot_name~=nil
                focus_request=item or false
                shots[self]=nil
                local old=self._profile_spawner
                if old then old._ias_portrait_fallback=nil end
                local ok,result=pcall(next,self,profile,render_context)
                focus_request=before
                if old then item_spawners[old]=nil end
                if not ok then error(result,0) end
                local spawner=self._profile_spawner
                if item then
                    if spawner then item_spawners[spawner]=true end
                    return result
                end
                local world=self._world_spawner
                local base=world and (world.boxed_camera_start_position and world:boxed_camera_start_position() or world._boxed_camera_start_position)
                shots[self]=base and {base=Vector3Box(base:unbox()),profile=profile}
                return result
            end)
            mod:hook(Portrait,"_is_ready_to_capture_request",function(next,self)
                local native_ready=next(self)
                if not native_ready then return false end
                local shot=shots[self]
                local spawner=self._profile_spawner
                if not shot or not spawner then return native_ready end
                if not M.allowed(shot.profile) then
                    if shot.focused then self._world_spawner:set_camera_position(shot.base:unbox()); shot.focused=nil end
                    return native_ready
                end
                local state=status(spawner)
                if state and state.replaced then
                    local node=state.head or state.skeleton_head
                    local lead=state.pieces[1] and state.pieces[1].unit
                    if lead and node and Unit.has_node(lead,node) and Unit.has_node(state.source,"j_head") then
                        local dz=Unit.world_position(lead,Unit.node(lead,node)).z-
                            Unit.world_position(state.source,Unit.node(state.source,"j_head")).z
                        if not shot.focused then
                            self._world_spawner:set_camera_position(shot.base:unbox()+Vector3(0,0,dz))
                            local world=self._world_spawner
                            if World and World.update_unit and world._camera_unit then
                                World.update_unit(world:world(),world._camera_unit)
                            end
                            shot.focused=true
                        end
                    end
                    return true
                end
                shot.started=shot.started or Managers.time:time("main")
                if Managers.time:time("main")-shot.started>=15 then
                    spawner._ias_portrait_fallback=true
                    spawner:_update_items_visibility()
                    return true
                end
                return false
            end)
        end)
    end
    return M
end
