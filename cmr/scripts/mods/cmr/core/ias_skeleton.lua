local Skeleton = {}
Skeleton.__index = Skeleton

-- The manifest is in source hierarchy order. Each node keeps its authored
-- parent-local transform, including unmapped and non-skinned chain nodes.
function Skeleton.bind(unit, definitions, api)
    local self = setmetatable({unit=unit, api=api, nodes={}, ordered={}, Core={}, Extended={}}, Skeleton)
    for _, bone in ipairs(definitions) do
        assert(type(bone.name) == "string" and not self.nodes[bone.name], "Duplicate IAS bone")
        assert(not bone.parent or self.nodes[bone.parent], "Missing or unordered parent: "..bone.name)
        assert(bone.layer == "Core" or bone.layer == "Extended", "Invalid bone layer: "..bone.name)
        if not api.has_node(unit, bone.name) then
            return nil, "UNIT missing bone "..bone.name
        end
        local entry = {
            name=bone.name, role=bone.role, layer=bone.layer, parent=self.nodes[bone.parent],
            index=api.node(unit, bone.name), rest_position=bone.position, rest_rotation=bone.rotation,
            rest_scale=bone.scale,
        }
        self.nodes[entry.name] = entry
        self.ordered[#self.ordered+1] = entry
        local layer = self[bone.layer]
        layer[#layer+1] = entry
    end
    return self
end

function Skeleton:write(name, position, rotation)
    local bone = assert(self.nodes[name], "Unknown IAS bone "..tostring(name))
    if position then self.api.set_local_position(self.unit, bone.index, position) end
    if rotation then self.api.set_local_rotation(self.unit, bone.index, rotation) end
end

function Skeleton:restore(layer)
    for _, bone in ipairs(layer and self[layer] or self.ordered) do
        self:write(bone.name, self.api.vector(bone.rest_position), self.api.quaternion(bone.rest_rotation))
    end
end

return Skeleton
