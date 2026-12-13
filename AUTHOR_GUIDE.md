# 角色接入指南

## 内置清单

1. 将 cmr/characters/_template 复制为 cmr/characters/example。使用小写字母开头的唯一 ID，只含小写字母、数字和下划线。避开原版值、设置键及本地化键。
2. 在 character.lua 填写相同的 ID、中英文名、身高（米）和资源路径。将已编译且有授权的身体和手臂包分别放入 cmr/Custom/example_body 与 cmr/Custom/example_arms。每包保留 build.json 与资源文件。assets 中使用注册的逻辑路径，不带 .unit 后缀。
3. 模板只展示接口。请补齐由同一骨架生成的 skeleton.lua、physics_rig.lua、runtime_bind.lua 和 arms_v2_bind.lua。身体主分件键以 _af 结尾。手臂每个站点记录 {{一基节点编号, 腕部权重}, 插值比例, 静止四元数}，换 UNIT 必须重核编号。可选 collider_plan.lua 缺失或返回 nil 时关闭该角色的碰撞模拟。
4. 将 cmr/characters/roster.lua 改为 `return {"example"}`，多个 ID 按菜单顺序排列。重启后核对补丁器就绪数、F4 双语名、第一及第三人称。移除时先切回原版，再删清单项并移出对应资源。空清单为 `return {}`。

## 独立扩展

扩展排在 cmr 后面。以下代码放在扩展入口，路径以 mods 为起点。

```lua
local cmr = get_mod("cmr")
local path = "my_pack/characters/example/"
local entry = cmr:io_dofile(path.."character")
entry.character_path = path
entry.runtime_bind = path.."runtime_bind"
entry.native_arms_direct = path.."arms_v2_bind"
entry.asset_owner = "my_pack"
cmr.register_character(entry)
-- 如需覆盖默认懒加载，请在角色首次生成前调用
-- cmr.register_collider_plan(entry.id, plan)
```

确保 CustomAssets 清单的 owner 与 asset_owner 一致。运行时注册可供随机池和 `/cmr set 1 example` 使用。DMF 在启动时构建下拉菜单，后注册不会重建 F4。需要固定菜单项时请使用内置清单。请勿同时注册同一 ID。
