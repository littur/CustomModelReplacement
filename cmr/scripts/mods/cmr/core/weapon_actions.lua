local M={}
function M.hand_casting(t)
    return t and (t:match("^psyker_smite") or t:match("^psyker_chain_lightning")
        or t:match("^psyker_throwing_knives") or t:match("^psyker_force_field")) ~= nil
end
function M.early_fx(t)
    return t and (M.hand_casting(t) or t:match("^flamer_") or t:match("^forcestaff_"))
end
function M.reloading(kind)
    return kind and (kind:find("reload",1,true)~=nil or kind=="ranged_load_special")
end
function M.charging(template,name,kind)
    if not template or not kind then return false end
    if template:match("^thunderhammer_2h_") or template:match("^powermaul_2h_") then
        return (kind=="activate_special" or kind=="toggle_special") and name and name:find("special",1,true)~=nil
    elseif template:match("^powersword_") or template:match("^forcesword_") then
        return kind=="activate_special" or kind=="toggle_special" or kind=="toggle_special_with_block" or kind=="vent_warp_charge"
    elseif template:match("^forcestaff_") then
        return kind=="activate_special" or kind=="vent_warp_charge" or kind:find("overload_charge",1,true)~=nil
    end
    return false
end

function M.dual_or_shield(template)
    if template and template:sub(1,4)=="bot_" then template=template:sub(5) end
    return template and (template:match("^dual_") or template:find("_shield_",1,true)
        or template:match("^transonic_sword_transonic_knife_")) or false
end

function M.one_hand_pistol(t)
    if t and t:sub(1,4)=="bot_" then t=t:sub(5) end
    return t and not M.dual_or_shield(t) and (t=="laspistol_killshot" or t=="zola_laspistol" or t:match("^laspistol_p") or t:match("^stubrevolver_p")
        or t:match("^boltpistol_p") or t:match("^autopistol_p") or t:match("^phosphor_pistol_p")
        or t:match("^needle_?pistol_p")) ~= nil
end

function M.one_hand_melee(t)
    if t and t:sub(1,4)=="bot_" then t=t:sub(5) end
    return t and (t:match("^combatsword_linesman_p[12]$") or t:match("^combatsword_p[123]_") or t:match("^combatknife_")
        or t:match("^combataxe_") or t:match("^powersword_p[123]_") or t:match("^forcesword_p%d_")
        or t:match("^chainsword_p1_") or t:match("^chainaxe_p1_") or t:match("^powermaul_p[123]_") or t:match("^transonic_knife_")
        or t:match("^transonic_sword_p%d_") or t:match("^crowbar_") or t:match("^saw_"))
        and not t:find("_2h_",1,true)
end

function M.uses_shaft(template)
    if template and (template:match("^high_bot_") or template:match("^bot_")) then
        template=template:gsub("^high_bot_",""):gsub("^bot_","")
    end
    return template and (template=="lasgun_killshot" or template=="autogun_killshot" or template:find("_2h_",1,true)
        or template:match("^bolter_p1_") or template:match("^flamer_p1_")
        or template:match("^forcestaff_") or template:match("^shotgun_") or template:match("^lasgun_p[123]_")
        or template:match("^arc_rifle_") or template:match("^galvanic_rifle_") or template:match("^plasmagun_")
        or template:match("^autogun_p"))
end

return M
