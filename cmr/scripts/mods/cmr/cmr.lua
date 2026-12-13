local mod = get_mod("cmr")
local root = "cmr/scripts/mods/cmr/"
local Registry = mod:io_dofile(root.."core/character_registry")
local Skeleton = mod:io_dofile(root.."core/ias_skeleton")
local pipeline = mod:io_dofile(root.."core/ias_runtime_factory")
local body_driver = mod:io_dofile(root.."core/ias_body_driver")
local weapon = mod:io_dofile(root.."core/ias_weapon_3p")
local verified_motion = mod:io_dofile(root.."core/verified_body_motion")
local custom_assets = mod:io_dofile(root.."core/custom_assets")
local weapon_scale = mod:io_dofile(root.."core/weapon_scale")
local actor_driver = mod:io_dofile(root.."core/actor_driver")
local actor_mount = mod:io_dofile(root.."core/actor_mount")
local animation = mod:io_dofile(root.."animation/ias_animation").runtime(mod)
local physics_runtime = mod:io_dofile(root.."physics/collider_runtime")
local registry=Registry.new()
mod.ias_registry=registry
local entries,optional=mod:io_dofile(root.."core/catalog")(mod)
local collision_plans=mod:io_dofile(root.."physics/collider_plans")(mod,optional)
function mod.register_collider_plan(id,plan)
    assert(type(id)=="string" and type(plan)=="table")
    collision_plans[id]=plan
end
function mod.reset_native() mod:set("character_global","vanilla",true) end
local physics = physics_runtime(mod,mod:io_dofile(root.."physics/collider_solver"),
    collision_plans,mod:io_dofile(root.."physics/ias_physics").carry_root,
    mod:io_dofile(root.."physics/collider_math"))
for _,entry in ipairs(entries) do registry:register(entry) end

local provider
local squad
function mod.register_character(entry)
    registry:register(entry)
    if squad then squad.changed("custom_teammates") end
end
function mod.register_asset_provider(adapter)
    assert(not provider and type(adapter.ready) == "function", "Invalid or duplicate IAS asset provider")
    provider = adapter
end
function mod.assets_ready(entry) return registry:ready(entry, provider) end
mod.register_asset_provider(custom_assets(mod,function() return get_mod("CustomAssets") end))
function mod.acquire_character(class, callback, chosen)
    local entry = chosen or mod.selected_character(class)
    if not entry then return nil,"no IAS character selected" end
    return provider:acquire(entry,callback)
end
function mod.release_character(handle) provider:release(handle) end
function mod.selected_character(class,profile,relation)
    if squad and profile then return squad.select(profile,relation) end
    return registry:select(class, function(id) return mod:get(id) end)
end

function mod.read_source_rig(id, include_physics)
    if not registry.entries[id] then return end
    local path = registry.entries[id].character_path or "cmr/characters/"..id.."/"
    local skeleton = mod:io_dofile(path.."skeleton")
    if include_physics == false then return skeleton end
    return skeleton,mod:io_dofile(path.."physics_rig")
end
function mod.read_source_physics(id)
    if registry.entries[id] then
        return mod:io_dofile((registry.entries[id].character_path or "cmr/characters/"..id.."/").."physics_rig")
    end
end

local bound_rigs = setmetatable({}, {__mode="kv"})
function mod.skeleton_statistics()
    local core, extended = 0, 0
    for _, rig in pairs(bound_rigs) do
        core = core + #rig.Core
        extended = extended + #rig.Extended
    end
    return core,extended
end

function mod.create_actor_pipeline(unit, bones, adapter, view, archetype)
    if not Registry.supports(archetype) then return nil,"unsupported IAS class" end
    local skeleton, err = Skeleton.bind(unit,bones,adapter)
    if not skeleton then return nil,err end
    bound_rigs[skeleton] = skeleton
    return pipeline(skeleton,{
        body_driver=function(rig,frame)
            local enabled = view == "1p" or view == "3p"
            if enabled and frame.drive_body then frame.drive_body(rig,frame) end
        end,
        animation=function(rig,frame)
            -- Independent animation stays dormant until a clip is enabled.
        end,
        physics=function(rig,frame)
            if mod:get("experimental_secondary_physics") and frame.solve_physics then frame.solve_physics(rig,frame) end
        end,
        weapon=function(rig,frame)
            if view == "3p" and frame.align_weapon then frame.align_weapon(rig,frame) end
        end,
    }),skeleton
end

local temp = mod:io_dofile(root.."core/temp_scope")()
local actions=mod:io_dofile(root.."core/weapon_actions")
local motion = verified_motion(mod,body_driver,weapon,animation,physics,temp,actions)
local scope = mod:io_dofile(root.."core/party_scope")
local portrait = mod:io_dofile(root.."core/portrait_bridge")(mod,scope,Registry.supports_profile)
local clear_actor_mount, detach_player, update_actor, preview_status, refresh_models =
    actor_mount(mod,actor_driver(mod),motion,physics,Registry.supports_profile,scope,portrait,temp)
portrait.install(preview_status)
squad=mod:io_dofile(root.."core/squad")(mod,scope,registry)
mod.update=function(dt)
    portrait.update()
    if squad.update(dt) then portrait.refresh(); refresh_models() end
end
mod.on_setting_changed=function(id)
    portrait.setting_changed(id)
    if squad.changed(id) or id=="replace_cutscenes" or id=="portrait_mode" then
        portrait.refresh()
        refresh_models()
    end
end
local clear_weapon_scale = weapon_scale.install(mod,Registry.supports_profile,detach_player,update_actor,motion.restore,actions)
mod.on_disabled = function()
    clear_weapon_scale()
    clear_actor_mount()
    scope.reset()
    provider:release_all()
    portrait.refresh()
end
mod.on_unload = mod.on_disabled
