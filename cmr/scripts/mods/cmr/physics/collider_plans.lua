return function(mod,optional)
    if not optional then local unused; unused,optional=mod:io_dofile("cmr/scripts/mods/cmr/core/catalog")(mod) end
    local absent={}
    return setmetatable({}, {__index=function(cache,id)
        local entry=mod.ias_registry and mod.ias_registry.entries[id]
        if not entry or absent[id] then return nil end
        local path=entry.collider_plan or (entry.character_path or "cmr/characters/"..id.."/").."collider_plan"
        local plan=optional(path)
        if plan and plan.nodes then rawset(cache,id,plan);return plan end
        absent[id]=true
    end})
end
