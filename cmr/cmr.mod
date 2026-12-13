return {
    run = function()
        local root = "cmr/scripts/mods/cmr/cmr"
        new_mod("cmr", {mod_script=root, mod_data=root.."_data", mod_localization=root.."_localization"})
    end,
    packages = {},
}
