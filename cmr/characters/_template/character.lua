-- Copy to characters/example and supply your own compiled units.
local root="cmr/characters/example/"
return {id="example", names={en="Example",["zh-cn"]="示例"}, breed="human", height_m=1.6,
 character_path=root, runtime_bind=root.."runtime_bind", native_arms_direct=root.."arms_v2_bind",
 assets={body={"content/mods/cmr/example/body"},arms={"content/mods/cmr/example/arms"}}}
