local mod=get_mod("cmr")
local entries=mod:io_dofile("cmr/scripts/mods/cmr/core/catalog")(mod)
local characters = {}
for _, class in ipairs({"global","psyker","veteran","zealot","cryptic"}) do
    local options = {{text="vanilla",value="vanilla"}}
    if class ~= "global" then table.insert(options,1,{text="inherit_global",value="inherit"}) end
    for _,entry in ipairs(entries) do
        local id=entry.id
        options[#options+1] = {text=id,value=id}
    end
    characters[#characters+1] = {setting_id="character_"..class,type="dropdown",
        default_value=class == "global" and "vanilla" or "inherit",options=options}
end

local function checkbox(id, enabled)
    return {setting_id=id,type="checkbox",default_value=enabled}
end

local custom=checkbox("custom_teammates",false)
custom.sub_widgets={}
for i=1,3 do
    local options={{text="inherit_class",value="inherit_class"},{text="random",value="random"}}
    for _,v in ipairs(characters[1].options) do options[#options+1]={text=v.text,value=v.value} end
    custom.sub_widgets[i]={setting_id="teammate_"..i,type="dropdown",default_value="inherit_class",options=options}
end

-- A DMF dropdown needs at least two choices.
if #entries==0 then
    characters[1]={setting_id="character_global",type="button",button_text="vanilla",
        button_trigger="pressed",button_hold_duration=1,function_name="reset_native"}
end
return {name=get_mod("cmr"):localize("mod_name"),description="mod_description",is_togglable=true,options={widgets={
    {setting_id="characters",type="group",sub_widgets=characters},
    {setting_id="core_features",type="group",sub_widgets={
        {setting_id="replacement_scope",type="dropdown",default_value="party",options={
            {text="scope_self",value="self"},{text="scope_strike",value="strike_team"},{text="scope_party",value="party"},
        }},
        checkbox("replace_hub_players",false),custom,
        {setting_id="portrait_mode",type="dropdown",default_value="party",options={
            {text="portrait_off",value="off"},{text="scope_self",value="self"},{text="portrait_party",value="party"},
        }},
        checkbox("replace_cutscenes",true),
        checkbox("experimental_secondary_physics",true),
    }},
}}}
