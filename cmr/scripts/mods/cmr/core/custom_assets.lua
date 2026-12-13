local Provider = {}
Provider.__index = Provider

local required={"resolve_resource","can_get_resource","acquire","release"}
local defaults={"body","arms"}
local function package_ids(api, entry, keys)
    if not api or type(api.is_api_compatible)~="function"
        or (type(api.is_enabled)=="function" and not api:is_enabled()) then
        return nil,"missing_custom_assets"
    end
    if not (api.is_api_compatible(2) or api.is_api_compatible(1)) then
        return nil,"incompatible_api",tostring(api.API_VERSION)
    end
    for _,method in ipairs(required) do
        if type(api[method])~="function" then return nil,"missing_custom_assets",method end
    end
    local ids, names_to_check, seen = {}, {}, {}
    for _, key in ipairs(keys or defaults) do
        local names = entry.assets[key]
        if type(names) == "string" then names = {names} end
        if type(names) ~= "table" or #names == 0 then return nil, "unregistered_asset",key end
        for _, name in ipairs(names) do
            if type(name) ~= "string" then return nil, "unregistered_asset",key end
            local record = api.resolve_resource("unit",name)
            local asset = record and record.asset
            if not (asset and type(asset.logical_id) == "string" and type(asset.owner)=="string"
                and (asset.owner==(entry.asset_owner or "cmr") or (name:match("^content/mods/darktide_ias/")
                    and asset.logical_id==asset.owner..":"..name:match("([^/]+/[^/]+)$"):gsub("/","_")))
                and type(asset.package_name) == "string" and api.can_get_resource("package",asset.package_name)) then
                return nil, "unregistered_asset",name
            end
            names_to_check[#names_to_check+1] = name
            if not seen[asset.logical_id] then
                ids[#ids+1] = asset.logical_id
                seen[asset.logical_id] = true
            end
        end
    end
    return ids,names_to_check
end

function Provider:ready(entry, keys)
    local ids,reason,detail=package_ids(self.lookup(),entry,keys)
    if ids then return true end
    return false,reason,detail
end

function Provider:release(handle)
    if handle.closed then return end
    handle.closed = true
    self.handles[handle] = nil
    for _, ticket in ipairs(handle.tickets) do handle.api.release(ticket) end
end

function Provider:release_all()
    for handle in pairs(self.handles) do self:release(handle) end
end

function Provider:acquire(entry, callback, keys)
    local api = self.lookup()
    local ids, names, detail = package_ids(api,entry,keys)
    if not ids then return nil,names,detail end
    local handle = {api=api,tickets={},remaining=#ids}
    self.handles[handle] = true
    local acquiring, failure = true, nil
    local function finish()
        if acquiring or handle.closed or handle.finished or (not failure and handle.remaining ~= 0) then return end
        handle.finished=true
        if not failure then
            for _, name in ipairs(names) do
                if not api.can_get_resource("unit",name) then
                    failure = "IAS unit not visible after loading: "..name
                    break
                end
            end
        end
        if failure then
            self:release(handle)
            callback(nil,failure)
        else
            callback(handle)
        end
    end
    for _, id in ipairs(ids) do
        local ok, ticket, acquire_error = pcall(api.acquire,self.owner,id,function(_,_,load_error)
            if handle.closed then return end
            failure = failure or load_error
            handle.remaining = handle.remaining-1
            finish()
        end)
        if not ok then self:release(handle); return nil,ticket end
        if not ticket then self:release(handle); return nil,acquire_error end
        if handle.closed then api.release(ticket); return nil,"cancelled" end
        handle.tickets[#handle.tickets+1] = ticket
    end
    acquiring = false
    finish()
    return handle
end

return function(owner,lookup)
    return setmetatable({owner=owner,lookup=lookup,handles={}},Provider)
end
