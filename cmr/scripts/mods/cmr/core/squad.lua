return function(mod,scope,registry)
    local M={}
    local slots,epoch,elapsed,dirty={},scope.epoch,0,true
    local friends=mod:get("friend_models") or {}
    local last_self
    if mod:get("replacement_scope")=="all" then
        mod:set("replace_hub_players",true)
        mod:set("replacement_scope","party")
    end
    local function range() return mod:get("replacement_scope") or "party" end
    local function by_class(class)
        return registry:select(class,function(id) return mod:get(id) end)
    end
    local function sync()
        if epoch~=scope.epoch then slots,epoch,dirty={},scope.epoch,true end
    end
    local function register(profile,relation,aid)
        if not profile or not profile.archetype or (relation~="strike_team" and relation~="party") then return end
        local id=profile.character_id
        aid=aid or profile.account_id
        local free
        for i=1,3 do
            local row=slots[i]
            if not row then free=free or i
            elseif row.profile==profile or id and row.id==id or aid and row.aid==aid and (not id or not row.id or relation=="strike_team") then
                if row.relation~=relation or row.class~=profile.archetype.name or aid and row.aid~=aid then dirty=true end
                row.profile,row.relation,row.class=profile,relation,profile.archetype.name
                row.aid,row.id=aid or row.aid,id or row.id
                return row
            end
        end
        if not free then return end
        local row={id=id,aid=aid,profile=profile,relation=relation,class=profile.archetype.name,index=free}
        slots[free],dirty=row,true
        return row
    end
    local function collect()
        sync()
        local present={}
        local me=scope.local_player()
        local self_profile=me and me:profile()
        local self_class=self_profile and self_profile.archetype and self_profile.archetype.name
        if self_class~=last_self then last_self,dirty=self_class,true end
        for _,player in pairs(Managers.player and Managers.player:players() or {}) do
            local p=player:profile()
            if p and p.archetype then
                local row=register(p,scope.relation(player,p))
                if row then present[row]=true end
            end
        end
        if not scope.in_scene() and Managers.player and Managers.state and Managers.state.game_mode then
            for i=1,3 do
                local row=slots[i]
                if row and not present[row] then
                    row.missed=(row.missed or 0)+1
                    if row.missed>=4 then slots[i],dirty=nil,true end
                elseif row then row.missed=nil end
            end
        end
    end
    local function assign()
        local occupied={}
        local me=scope.local_player()
        local p=me and me:profile()
        local own=p and p.archetype and by_class(p.archetype.name)
        if own then occupied[own.id]=true end
        local mode=range()
        for i=1,3 do
            local row=slots[i]
            if row then
                local enabled=scope.model(mode,row.relation) and registry.supports_profile(row.profile)
                local choice=enabled and mode~="self" and mod:get("custom_teammates") and
                    (row.override or (row.relation=="strike_team" and friends[row.aid]) or mod:get("teammate_"..i))
                row.random=choice=="random"
                row.model=nil
                if enabled and not row.random then
                    if not choice or choice=="inherit_class" then row.model=by_class(row.class)
                    else row.model=registry.entries[choice] end
                    if row.model then occupied[row.model.id]=true end
                end
            end
        end
        for i=1,3 do
            local row=slots[i]
            if row and row.random then
                if not row.lock or occupied[row.lock] then
                    local pool={}
                    for _,id in ipairs(registry.ordered) do if not occupied[id] then pool[#pool+1]=id end end
                    row.lock=#pool>0 and pool[math.random(#pool)] or nil
                end
                if row.lock then occupied[row.lock]=true; row.model=registry.entries[row.lock] end
            end
        end
    end
    function M.select(profile,relation)
        if not registry.supports_profile(profile) then return end
        if relation=="self" or relation=="hub" then return by_class(profile.archetype.name) end
        sync()
        local row=register(profile,relation)
        if not row then return end
        if dirty then assign() end
        return row.model
    end
    function M.update(dt)
        elapsed=elapsed+(dt or 0)
        if elapsed>=.5 or epoch~=scope.epoch then elapsed=0; collect() end
        if dirty then assign(); dirty=false; return true end
    end
    function M.changed(key)
        if key=="replacement_scope" or key=="replace_hub_players" or key=="custom_teammates"
            or key:match("^teammate_") or key:match("^character_") then
            local i=tonumber(key:match("^teammate_(%d)$"))
            if i and slots[i] then slots[i].override=nil end
            dirty=true
            return true
        end
    end
    local hooked=false
    local function hook(view)
        if not view or hooked then return end
        hooked=true
        mod:hook(view,"_update_settings_content_widgets",function(next,self,...)
            local category=self._selected_category_entry
            for _,widget in ipairs(self._settings_content_widgets or {}) do
                local entry=widget.content and widget.content.entry
                if entry and (entry.mod_name=="cmr" or category and category.mod_name=="cmr") then
                    local id=entry.setting_id or ""
                    if id=="custom_teammates" or id:match("^teammate_[123]$") then
                        entry.disabled=range()=="self" or (id~="custom_teammates" and not mod:get("custom_teammates"))
                        if widget.content.hotspot then widget.content.hotspot.disabled=entry.disabled end
                    end
                end
            end
            return next(self,...)
        end)
    end
    if CLASS and CLASS.DMFOptionsView then hook(CLASS.DMFOptionsView)
    else mod:hook_require("dmf/scripts/mods/dmf/modules/ui/options/dmf_options_view",hook) end
    local function parse(value)
        if not value then return end
        value=value:lower()
        if value=="auto" then return "inherit_class" end
        if value=="random" or value=="vanilla" or value=="clear" then return value end
        for id,entry in pairs(registry.entries) do
            if value==id or value==entry.names["zh-cn"] or value==entry.names.en:lower() then return id end
        end
    end
    mod:command("cmr","list | set 1-3 <model/random/vanilla/auto> | friend 1-3 <model/clear>",function(action,index,...)
        collect();assign()
        if not action or action=="" or action=="list" then
            for i=1,3 do
                local row=slots[i]
                if row then
                    mod:echo("%d  %s  %s  %s  %s",i,row.profile.name or "?",row.class,
                        row.relation=="strike_team" and "组队" or "野排/Bot",row.model and row.model.names["zh-cn"] or "原版")
                else mod:echo("%d  空位",i) end
            end
            return
        end
        local row=index and slots[tonumber(index)]
        local value=parse(table.concat({...}," "))
        if not row or not value then return mod:echo("请用 /cmr list 核对队友编号和角色名") end
        if action=="friend" and row.aid and row.relation=="strike_team" and (registry.entries[value] or value=="clear") then
            if value=="clear" then friends[row.aid]=nil else friends[row.aid]=value end
            mod:set("friend_models",friends)
            row.override=nil
        elseif action=="set" and value~="clear" and scope.model(range(),row.relation) then
            row.override=value
        else return mod:echo("请检查替换范围、组队状态或指令参数") end
        if value~="clear" and range()~="self" then mod:set("custom_teammates",true,true) end
        dirty=true
        mod:echo("队友 %d  %s",row.index,value)
    end)
    return M
end
