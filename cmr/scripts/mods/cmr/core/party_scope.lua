local M={epoch=0}
local members,scenes={},setmetatable({},{__mode="k"})
local last_mode,last_view
function M.team_scene(reference)
    return reference and (reference:match("^LobbyView") or reference:match("^MissionIntroView")
        or reference:match("^EndView") or reference:match("^CutsceneCharacterExtension"))
end
function M.reset()
    members,scenes={},setmetatable({},{__mode="k"})
    last_mode,last_view=nil,nil
    M.epoch=M.epoch+1
end
local function remember(profile)
    if profile and profile.character_id then members[profile.character_id]=true end
end
function M.track(owner,reference,profile)
    local scene=M.team_scene(reference)
    if not scene then return end
    scenes[owner]=profile
end
function M.untrack(owner) scenes[owner]=nil end
function M.in_scene()
    if next(scenes) then return true end
    local ui=Managers.ui
    return ui and ui.view_active and (ui:view_active("mission_intro_view") or ui:view_active("end_view")
        or ui:view_active("lobby_view"))
end
function M.update()
    local gm=Managers.state and Managers.state.game_mode
    local mode=gm and gm:game_mode_name()
    local ui=Managers.ui
    local view=ui and ui.view_active and (ui:view_active("lobby_view") and "lobby"
        or ui:view_active("mission_intro_view") and "intro" or ui:view_active("end_view") and "end") or nil
    local changed=view~=last_view or (mode and mode~=last_mode)
    if (mode and mode~=last_mode and (mode=="hub" or mode=="prologue_hub" or (not view and last_view~="intro" and last_view~="lobby")))
        or (view=="lobby" and last_view~="lobby") or (view=="intro" and last_view=="end")
        or ((last_view=="end" or last_view=="lobby") and not view and mode=="hub") then
        M.epoch=M.epoch+1
        members={}
        for _,profile in pairs(scenes) do remember(profile) end
    end
    last_mode,last_view=mode or last_mode,view
    return changed
end

function M.same(a,b)
    return a and b and (a==b or a.character_id and a.character_id==b.character_id) or false
end

function M.local_player()
    return Managers.player and Managers.player:local_player_safe(1)
end

function M.find_player(profile)
    if not (profile and Managers.player) then return end
    for _,player in pairs(Managers.player:players()) do
        if M.same(profile,player:profile()) then return player end
    end
end

local function account(player,profile)
    local id=player and player.account_id
    if type(id)=="function" then id=player:account_id() end
    return id or profile and profile.account_id
end

function M.own_operative_preview(profile)
    local ui=Managers.ui
    if not (profile and ui and ui.view_active and ui:view_active("main_menu_view")) then return false end
    local view=ui:view_instance("main_menu_view")
    local profiles=view and view.character_profiles and view:character_profiles()
    for _,candidate in pairs(profiles or {}) do
        if M.same(profile,candidate) then return true end
    end
    return false
end

function M.relation(player,profile,reference)
    local team=M.team_scene(reference)

    local myself=M.local_player()
    if M.own_operative_preview(profile) or reference=="MainMenuBackgroundView" or reference=="InventoryView"
        or reference=="CharacterAppearanceView" or reference=="InventoryCosmeticsView"
        or myself and (player==myself or M.same(profile,myself:profile())) then return "self" end
    local gm=Managers.state and Managers.state.game_mode
    local mode=gm and gm:game_mode_name()
    local party=Managers.party_immaterium
    local id=account(player,profile)
    local list=party and (party.other_members or party.all_members)
    if list then
        for key,member in pairs(list(party) or {}) do
            local aid=account(member)
            if (id and (id==aid or type(key)=="string" and id==key)) or (member.profile and type(member.profile)=="function"
                and M.same(profile,member:profile())) then
                return "strike_team",aid or id
            end
        end
    end
    if team or (player and mode and mode~="hub" and mode~="prologue_hub") then
        remember(profile)
        return "party",id
    end
    if profile and members[profile.character_id] then return "party",id end
    if player and (mode=="hub" or mode=="prologue_hub") then return "hub",id end
    return "other"
end

function M.model(setting,relation,hub)
    return relation=="self" or (relation=="hub" and hub==true)
        or (relation=="strike_team" and (setting=="strike_team" or setting=="party"))
        or (relation=="party" and setting=="party")
end
function M.portrait(setting,relation,replaced)
    return replaced and (setting=="self" and relation=="self" or setting=="party" and relation~="other")
end

return M
