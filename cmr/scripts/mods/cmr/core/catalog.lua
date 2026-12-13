return function(mod)
    local function optional(path)
        -- DMF reports absent files even inside pcall. Probe optional files first.
        local fs=Mods and Mods.lua and Mods.lua.io
        if fs and fs.open then
            local file=fs.open("../mods/"..path..".lua","r")
            if not file then return end
            file:close()
        end
        local ok,value=pcall(mod.io_dofile_unsafe or mod.io_dofile,mod,path)
        if ok and type(value)=="table" then return value end
    end
    local entries,seen={},{}
    for _,id in ipairs(optional("cmr/characters/roster") or {}) do
        if type(id)=="string" and id:match("^[a-z][a-z0-9_]*$") and not seen[id] then
            local e=optional("cmr/characters/"..id.."/character")
            if e and e.id==id and e.names and e.names.en and e.names["zh-cn"] and
                type(e.height_m)=="number" and e.height_m>0 then
                entries[#entries+1]=e
                seen[id]=true
            end
        end
    end
    return entries,optional
end
