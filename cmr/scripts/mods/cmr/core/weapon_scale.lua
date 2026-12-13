local M = {}
local muzzle_nodes = {"fx_muzzle","fx_muzzle_01","fx_muzzle_02","ap_muzzle"}
local tolerance = 0.0005

local function clamp(value, lower, upper)
    return math.max(lower,math.min(upper,value))
end

function M.factor(mode, height, manual)
    if mode == "auto" and type(height) == "number" then return clamp(height/1.80,0.78,1) end
    if mode == "manual" then return clamp(tonumber(manual) or 1,0.75,1.10) end
    return 1
end

local function assembly(root, attachments, api)
    local units, seen = {root}, {[root]=true}
    local index = 1
    while index <= #units do
        local unit = units[index]
        for _, child in ipairs(attachments and attachments[unit] or {}) do
            if api.alive(child) and not seen[child] then
                units[#units+1] = child
                seen[child] = true
            end
        end
        index = index + 1
    end
    return units
end

local function unchanged(parts, prior)
    if #parts ~= #prior then return false end
    for i, unit in ipairs(parts) do
        if unit ~= prior[i] then return false end
    end
    return true
end

function M.controller(api, failed, applied)
    local entries = {}
    local function restore(root, entry)
        if entry.factor ~= 1 and api.alive(root) then
            api.set_scale(root,entry.base[1],entry.base[2],entry.base[3])
            api.refresh(entry.world,root)
        end
        entries[root] = nil
    end
    local function scale_root(world, root, description, factor)
        local parts = assembly(root,description.attachments,api)
        local current = entries[root]
        if current and current.request == factor and unchanged(parts,current.parts) then return end
        if current then restore(root,current) end
        local x,y,z = api.local_scale(root)
        local entry = {base={x,y,z},factor=1,request=factor,parts=parts,world=world}
        entries[root] = entry
        local origin = api.position(root,1)
        local probes = {}
        local function probe(unit,node)
            probes[#probes+1] = {unit,node,api.position(unit,node)-origin,api.world_scale(unit,node)}
        end
        for _, unit in ipairs(parts) do
            probe(unit,1)
            for _, name in ipairs(muzzle_nodes) do
                local node = api.node(unit,name)
                if node then probe(unit,node) end
            end
        end
        entry.factor = factor
        api.set_scale(root,x*factor,y*factor,z*factor)
        api.refresh(world,root)
        origin = api.position(root,1)
        local max_position_error,max_scale_error = 0,0
        for _, row in ipairs(probes) do
            local unit,node,offset,scale = row[1],row[2],row[3],row[4]
            local position_error = api.length(api.position(unit,node)-origin-offset*factor)
            local scale_error = api.length(api.world_scale(unit,node)-scale*factor)
            max_position_error = math.max(max_position_error,position_error)
            max_scale_error = math.max(max_scale_error,scale_error)
            if position_error > tolerance or scale_error > tolerance then
                restore(root,entry)
                entries[root] = entry
                entry.factor = 1
                if failed then failed(description.view,position_error,scale_error) end
                return
            end
        end
        if applied then applied(description.view,factor,#parts,#probes-#parts,max_position_error,max_scale_error) end
    end
    return {
        update=function(world, roots, factor)
            for root, entry in pairs(entries) do
                if factor == 1 or not roots[root] or not api.alive(root) or world ~= entry.world then
                    restore(root,entry)
                end
            end
            if factor == 1 then return end
            for root, description in pairs(roots) do
                if api.alive(root) then scale_root(world,root,description,factor) end
            end
        end,
    }
end

function M.install(mod, supports, detach_player, update_actor, restore_alignment, actions)
    actions=actions or mod:io_dofile("cmr/scripts/mods/cmr/core/weapon_actions")
    local controller, extension
    local function clear()
        if controller then
            local ok, err = pcall(controller.update,nil,{},1)
            if not ok then mod:warning("Weapon scale restore: "..tostring(err)) end
        end
    end
    local function tick(is_husk,next,self,unit,dt,t,...)
        local player = Managers.player and Managers.player:local_player_safe(1)
        local tick_before, tick_after
        if not is_husk and player and player.player_unit == unit then
            extension = self
            if restore_alignment then restore_alignment(unit) end
            local profile = player:profile()
            local archetype = profile and profile.archetype
            local selected = archetype and mod.selected_character(archetype.name)
            local factor = supports(profile)
                and M.factor("off",selected and selected.height_m,1) or 1
            local world = unit and Unit.alive(unit) and Unit.world(unit)
            local inventory = self._inventory_component
            local slot = self._equipment and self._equipment[self._wielded_slot or (inventory and inventory.wielded_slot)]
            tick_before = update_actor and not self._is_in_first_person_mode
                and slot and slot.item and actions.early_fx(slot.item.weapon_template)
            tick_after = update_actor and not tick_before
            if factor ~= 1 and world and Unit.local_scale and Unit.set_local_scale and World.update_unit_and_children then
                if not controller then
                    controller = M.controller({
                        alive=function(unit) return unit and Unit.alive(unit) end,
                        local_scale=function(candidate) local v=Unit.local_scale(candidate,1); return v.x,v.y,v.z end,
                        set_scale=function(candidate,x,y,z) Unit.set_local_scale(candidate,1,Vector3(x,y,z)) end,
                        position=Unit.world_position,
                        world_scale=function(candidate,node) return Matrix4x4.scale(Unit.world_pose(candidate,node)) end,
                        node=function(candidate,name) if Unit.has_node(candidate,name) then return Unit.node(candidate,name) end end,
                        refresh=World.update_unit_and_children,length=Vector3.length,
                    },function(view,position,scale)
                        mod:warning(string.format("%s weapon scale restored: linked transform mismatch (%.3f mm / %.6f)",view,position*1000,scale))
                    end,function(view,factor,parts,muzzles,position,scale)
                        mod:info(string.format("%s weapon scale %.3fx: %d parts / %d muzzle nodes; error %.3f mm / %.6f",
                            view,factor,parts,muzzles,position*1000,scale))
                    end)
                end
                local roots = {}
                if slot then
                    for _, view in ipairs({"1p","3p"}) do
                        local root = slot["unit_"..view]
                        if root then roots[root] = {attachments=slot["attachments_by_unit_"..view],view=view} end
                    end
                end
                local ok, err = pcall(controller.update,world,roots,factor)
                if not ok then
                    clear()
                    controller=nil
                    mod:warning("Weapon scale disabled: "..tostring(err))
                end
            else
                clear()
            end
        end
        if (is_husk or not (player and player.player_unit == unit)) and update_actor then
            if restore_alignment then restore_alignment(unit) end
            local slot=self._equipment and self._equipment[self._wielded_slot]
            local template=slot and slot.item and slot.item.weapon_template or ""
            tick_before=actions.early_fx(template)
            tick_after=not tick_before
        end
        if tick_before then update_actor(self,unit,dt,nil,is_husk and "husk" or "local") end
        local result = next(self,unit,dt,t,...)
        if tick_after then update_actor(self,unit,dt,nil,is_husk and "husk" or "local") end
        return result
    end
    local function destroy(next,self,...)
        if detach_player then detach_player(self) end
        if self == extension then
            clear()
            extension = nil
        end
        return next(self,...)
    end
    local function install_class(class,is_husk)
        mod:hook(class,"update_unit_position",function(next,...)
            return tick(is_husk,next,...)
        end)
        mod:hook(class,"destroy",destroy)
    end
    install_class(CLASS.PlayerUnitVisualLoadoutExtension,false)
    install_class(CLASS.PlayerHuskVisualLoadoutExtension,true)
    return clear
end

return M
