local Registry = {}
Registry.__index = Registry
Registry.classes = {"psyker","veteran","zealot","cryptic"}
local supported = {}
for _, name in ipairs(Registry.classes) do supported[name] = true end

function Registry.supports(name)
    return supported[name] == true
end

function Registry.supports_profile(profile)
    local a=profile and profile.archetype
    return a and Registry.supports(a.name) and (a.breed=="human" or a.breed=="cryptic" and a.name=="cryptic") or false
end

function Registry.new()
    return setmetatable({entries={}, ordered={}}, Registry)
end

function Registry:register(entry)
    assert(type(entry.id) == "string" and entry.id:match("^[a-z][a-z0-9_]*$"), "Invalid IAS character ID")
    assert(not self.entries[entry.id], "Duplicate IAS character "..entry.id)
    assert(entry.height_m > 0 and entry.names.en and entry.names["zh-cn"], "Incomplete IAS character manifest")
    self.entries[entry.id] = entry
    self.ordered[#self.ordered+1] = entry.id
end

function Registry:select(class, get)
    if not self.supports(class) then return nil end
    local selection = get("character_"..class)
    if not selection or selection == "inherit" then selection = get("character_global") end
    return self.entries[selection]
end

-- A registrar must explicitly prove readiness. A manifest and the presence
-- of files on disk cannot prove that the engine can load a package.
function Registry:ready(entry, provider, keys)
    if not (entry and entry.assets and provider) then return false end
    local ok, ready, reason, detail = pcall(provider.ready, provider, entry, keys)
    if not ok then return false,"missing_custom_assets",tostring(ready) end
    return ready == true, reason, detail
end
return Registry
