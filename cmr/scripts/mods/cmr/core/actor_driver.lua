local function drive_role(role)
    if role == "j_spine2" then return true end
    local part = role:match("^j_left(.+)") or role:match("^j_right(.+)")
    return part and (part == "shoulder" or part == "arm" or part == "forearm" or part:match("^hand"))
end

return function(mod)
    local authored = {}
    local direct_aux
    local direct_binds={}
    return function(unit, source, entry, world)
        local direct
        if entry.native_arms_direct then
            direct_aux=direct_aux or mod:io_dofile("cmr/scripts/mods/cmr/core/ias_first_person_aux")
            local path=entry.native_arms_direct
            direct_binds[path]=direct_binds[path] or mod:io_dofile(path)
            direct=direct_aux(unit,source,direct_binds[path])
            if not entry.native_arms_sleeves then return direct end
        end
        authored[entry.id] = authored[entry.id] or mod.read_source_rig(entry.id,false).bones
        local nodes, driven = {}, {}
        for _, bone in ipairs(authored[entry.id]) do
            local role = bone.role
            if Unit.has_node(unit,bone.name) then
                local index = Unit.node(unit,bone.name)
                local row = {node=index,parent=nodes[bone.parent],pose=Matrix4x4Box(Unit.local_pose(unit,index))}
                nodes[bone.name] = row
                if role and drive_role(role) and (not direct or not role:find("hand",1,true)) and Unit.has_node(unit,role) then
                    assert(Unit.has_node(source,role),"native first-person UNIT missing "..role)
                    row.driver = Unit.node(unit,role)
                    row.source = Unit.node(source,role)
                    local relative = Matrix4x4.multiply(Unit.world_pose(unit,index),
                        Matrix4x4.inverse(Unit.world_pose(unit,row.driver)))
                    row.offset = Matrix4x4Box(relative)
                    driven[#driven+1] = row
                end
            else
                -- The arm compiler flattens the unweighted armature object
                -- into the UNIT root; its authored children are still nodes.
                assert(not role and (not bone.parent or bone.parent == ""),
                    "first-person UNIT missing "..bone.name)
            end
        end
        assert(#driven >= (direct and 7 or 37),"first-person author-to-native bind is incomplete")
        return function(dt)
            direct(dt)
            local root = Unit.world_pose(source,1)
            local poses = {}
            local function solve(node)
                if poses[node] then return poses[node] end
                local parent = node.parent and solve(node.parent) or root
                local world
                if node.driver then
                    world = Matrix4x4.multiply(node.offset:unbox(),Unit.world_pose(source,node.source))
                    Unit.set_local_pose(unit,node.node,Matrix4x4.multiply(world,Matrix4x4.inverse(parent)))
                else
                    world = Matrix4x4.multiply(node.pose:unbox(),parent)
                end
                poses[node] = world
                return world
            end
            for _, row in ipairs(driven) do solve(row) end
        end
    end
end
