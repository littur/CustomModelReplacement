local mod=get_mod("cmr")
local entries=mod:io_dofile("cmr/scripts/mods/cmr/core/catalog")(mod)
local labels = {
    mod_name={"Custom Model Replacement System","自定义模型更换系统"},
    mod_description={"Standalone custom character model replacement, physics, animation, and voice framework","独立自定义角色模型、物理、动作与语音扩展系统"},
    replace_cutscenes={"Replace cutscenes","替换过场动画"},
    characters={"Character selection","人物选择"},
    core_features={"Features","功能设置"},
    replacement_scope={"Model replacement scope","模型替换范围"},
    portrait_mode={"Portrait replacement","是否更换头像"},
    scope_self={"Self only","仅自己有效"},
    scope_party={"Whole squad","更换小队成员"},
    scope_strike={"Premade group","更换组队成员"},
    replace_hub_players={"Replace hub players","是否更换大厅成员"},
    custom_teammates={"Customize teammates","自定义队友"},
    teammate_1={"Teammate 1","队友 1"},
    teammate_2={"Teammate 2","队友 2"},
    teammate_3={"Teammate 3","队友 3"},
    inherit_class={"Use class selection","跟随职业设置"},
    random={"Random","随机"},
    portrait_off={"Off","不更换"},
    portrait_party={"Strike team","更换队伍"},
    experimental_secondary_physics={"Physics Simulation","物理模拟效果"},
    character_global={"Global selection","全局"},
    character_psyker={"Psyker","灵能者"},
    character_veteran={"Veteran","老兵"},
    character_zealot={"Zealot","狂信徒"},
    character_cryptic={"Skitarii","护教军士兵"},
    vanilla={"Native character","原版人物"},
    inherit_global={"Use global selection","使用全局选择"},
}
local loc = {}
for key, label in pairs(labels) do loc[key] = {en=label[1],["zh-cn"]=label[2]} end
for _,entry in ipairs(entries) do loc[entry.id]=entry.names end
return loc
