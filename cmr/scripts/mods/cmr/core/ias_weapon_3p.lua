return function(log_tag,temp,actions)
local U,W,V,Q,M=Unit,World,Vector3,Quaternion,Matrix4x4
local state=setmetatable({}, {__mode="k"})
local reported=setmetatable({}, {__mode="k"})
local mount_names={
    "j_rightweaponattach","j_leftweaponattach",
    "j_rightweaponattachpoint","j_leftweaponattachpoint",
    "ep_mainhand","ep_offhand","ap_weapon","ap_weapon_left","ap_weapon_right",
}
local tolerance=.00005
local goal_tolerance=.0005

local function alive(unit) return unit and U.alive(unit) end

local function node_label(unit,node)
    local lookup=U.scene_graph_item_name or U.node_name
    if lookup then
        local ok,name=pcall(lookup,unit,node)
        if ok and type(name)=="string" then return name end
    end
end

local function placeholder(u)
    return U.get_data and U.get_data(u,"unit_name")=="content/characters/empty_item/empty_item"
end

local function independent_left(slot)
    local key=slot.item and slot.item.weapon_template
    return type(key)=="string" and (key:match("^forcestaff_") or actions and (actions.dual_or_shield(key) or actions.hand_casting(key)))
end

local function units_for(source,slot,split)
    local weapon=slot.unit_3p
    local units,seen,left={weapon},{[weapon]=true},{}
    local graph=slot.attachments_by_unit_3p or {}
    local independent=independent_left(slot)
    local lm=independent and U.has_node(source,"j_leftweaponattach") and U.node(source,"j_leftweaponattach")
    local rm=lm and U.has_node(source,"j_rightweaponattach") and U.node(source,"j_rightweaponattach")
    local named={}
    local function add(child)
        if alive(child) and not seen[child] and not placeholder(child) then
            seen[child]=true
            units[#units+1]=child
        end
    end
    if split or (slot.item and (slot.item.weapon_template or ""):match("^flamer_")) then
        for key,child in pairs(slot.attachment_id_lookup_3p or {}) do
            if type(key)=="string" and child~=weapon then
                named[child]=true
                if key=="left" or key:sub(1,5)=="left." then left[child]=true end
                add(child)
            end
        end
    end
    local i=1
    while i<=#units do
        local parent=units[i]
        for _,child in ipairs(graph[parent] or {}) do
            if alive(child) and child~=weapon then
                local off=false
                if lm and not named[child] then
                    local node,owner=U.scene_graph_parent(child,1)
                    off=owner==source and node==lm
                    if split and not owner and rm and parent==weapon then
                        local p=U.world_position(child,1)
                        off=V.length(p-U.world_position(source,lm))<V.length(p-U.world_position(source,rm))
                    end
                end
                if split and off then left[child]=true end
                if split or not off then add(child) end
            end
        end
        i=i+1
    end
    if split then
        local queue={}
        for u in pairs(left) do queue[#queue+1]=u end
        i=1
        while i<=#queue do
            for _,u in ipairs(graph[queue[i]] or {}) do
                if u~=weapon and seen[u] and not left[u] then
                    left[u]=true
                    queue[#queue+1]=u
                end
            end
            i=i+1
        end
    end
    if split then
        -- Lookup order is arbitrary. A linked parent can invalidate an already aligned child.
        local ordered,visited={},{}
        local function visit(u)
            if visited[u] or not seen[u] then return end
            visited[u]=true
            local _,owner=U.scene_graph_parent(u,1)
            if owner then visit(owner) end
            ordered[#ordered+1]=u
        end
        for _,u in ipairs(units) do visit(u) end
        units=ordered
    end
    return units,left,lm
end

local function parent_of(unit,node,count)
    if node==1 then return nil end
    local parent,owner=U.scene_graph_parent(unit,node)
    if type(parent)=="number" and parent>=1 and parent<=count and parent~=node
        and (type(owner)~="userdata" or owner==unit) then return parent end
end

local function mounts_for(source,slot,units)
    local candidates={}
    local count=U.num_scene_graph_items(source)
    local staff=independent_left(slot)
    local function add(name)
        if staff and name=="j_leftweaponattach" then return end
        if type(name)=="string" and U.has_node(source,name) then
            local node=U.node(source,name)
            if node>1 and node<=count then candidates[node]=name end
        end
    end
    local item=slot.item or {}
    add(item.wielded_attach_node)
    add(item.attach_node)
    -- The right-hand attachment is also the usual root driver when the item
    -- supplies a numeric attachment index or the root itself has another name.
    add("j_rightweaponattach")
    local node_name=U.scene_graph_item_name or U.node_name
    local function add_linked(name)
        for _,unit in ipairs(units) do
            if U.has_node(unit,name) then add(name); return end
        end
    end
    for _,name in ipairs(mount_names) do add_linked(name) end
    if node_name then
        for node=2,count do
            local name=node_label(source,node)
            if type(name)=="string" and (name:match("^j_.*weapon") or name:match("^ap_")) then
                add_linked(name)
            end
        end
    end

    local mounts={}
    for node,name in pairs(candidates) do
        local visited={[node]=true}
        local parent=node
        local ancestor=false
        for _=1,count do
            parent=parent_of(source,parent,count)
            if not parent or visited[parent] then break end
            visited[parent]=true
            if candidates[parent] then ancestor=true; break end
        end
        if not ancestor then mounts[#mounts+1]={node,name} end
    end
    return mounts
end

local function snapshot(unit)
    local count=U.num_scene_graph_items(unit)
    local rows,children,queue,visited={},{},{},{}
    for node=1,count do
        local parent=parent_of(unit,node,count)
        local row={node=node,parent=parent,point=Vector3Box(U.world_position(unit,node))}
        rows[node]=row
        if parent then
            local list=children[parent] or {}
            list[#list+1]=row
            children[parent]=list
        else
            queue[#queue+1]=row
            visited[node]=true
        end
    end
    for i=1,count do
        local row=queue[i]
        if not row then break end
        for _,child in ipairs(children[row.node] or {}) do
            if not visited[child.node] then
                visited[child.node]=true
                queue[#queue+1]=child
            end
        end
    end
    -- Linked node-parent indices may form a cycle across Units. Take a flat
    -- snapshot of that remainder without using those edges to walk the graph.
    for node=1,count do
        if not visited[node] then queue[#queue+1]=rows[node] end
    end
    return queue,rows
end

local function local_delta(unit,node,delta)
    local parent=M.multiply(M.inverse(U.local_pose(unit,node)),U.world_pose(unit,node))
    local inverse=M.inverse(parent)
    local p=U.world_position(unit,node)
    return M.transform(inverse,p+delta)-M.transform(inverse,p)
end

local function move(record,unit,node,delta)
    local base=U.local_position(unit,node)
    local applied=base+local_delta(unit,node,delta)
    local rows=record.by_unit[unit]
    if not rows then rows={}; record.by_unit[unit]=rows end
    local row=rows[node]
    if not row then
        row={unit=unit,node=node,base=Vector3Box(base)}
        rows[node]=row
        record.writes[#record.writes+1]=row
    end
    row.applied=Vector3Box(applied)
    U.set_local_position(unit,node,applied)
end

local function restore(source)
    local record=state[source]
    if not record then return end
    state[source]=nil
    for i=#record.writes,1,-1 do
        local row=record.writes[i]
        if alive(row.unit) and V.length(U.local_position(row.unit,row.node)-row.applied:unbox())<tolerance then
            U.set_local_position(row.unit,row.node,row.base:unbox())
        end
    end
    if alive(source) then W.update_unit_and_children(record.world,source) end
    for _,unit in ipairs(record.units) do
        if alive(unit) then W.update_unit(record.world,unit) end
    end
end

local function diagnostics(slot,unit,index,node,error,phase)
    if not (Log and Log.info) then return end
    local history=reported[unit]
    if not history then history={}; reported[unit]=history end
    if history[phase] then return end
    history[phase]=true
    local id
    for key,part in pairs(slot.attachment_id_lookup_3p or {}) do
        if part==unit and type(key)=="string" then id=key; break end
    end
    local parent,owner=U.scene_graph_parent(unit,node)
    local resource=U.get_data and U.get_data(unit,"unit_name")
    local label=node_label(unit,node)
    local parent_name=type(parent)=="number" and parent>=1
        and parent<=U.num_scene_graph_items(unit) and node_label(unit,parent)
    Log.info(log_tag, "Weapon %s %s unit_index=%d attachment=%s unit=%s asset=%s node=%s parent=%s parent_index=%s parent_unit=%s error_mm=%.3f",
        tostring(slot.item and slot.item.weapon_template),phase,index,tostring(id),tostring(unit),tostring(resource),
        tostring(label or node),tostring(parent_name),tostring(parent),tostring(owner),error*1000)
end

local cast_nodes={fx_left="left",fx_right="right",fx_both="mid",fx_charge="mid",
    fx_shard_01="right",fx_shard_02="right",fx_shard_03="right",fx_shard_04="right"}
local function prepare_fx(source,slot,record,original,offset,left_offset,lm,extension)
    local key=slot.item and slot.item.weapon_template or ""
    if not (actions and actions.early_fx(key)) then return end
    local casting=actions.hand_casting(key)
    local mid=left_offset and (offset+left_offset)*.5
    local targets={}
    local function bind(name,unit,node)
        if node then targets[name]={unit=unit,node=node} end
    end
    local function assign(unit,rows,name,delta)
        if not delta or not U.has_node(unit,name) then return end
        local node=U.node(unit,name)
        if not rows[node] then return end
        rows[node].fx_offset=delta
        bind(name,unit,node)
    end
    for i,unit in ipairs(record.units) do
        local rows=original[i].rows
        if casting then
            for name,side in pairs(cast_nodes) do
                assign(unit,rows,name,side=="left" and left_offset or side=="mid" and mid or offset)
            end
        elseif key:match("^forcestaff_") then
            assign(unit,rows,"j_leftweaponattach",left_offset)
        elseif key:match("^flamer_") then
            assign(unit,rows,"fx_muzzle_02",offset)
        end
    end
    if casting then
        for name,side in pairs(cast_nodes) do
            if not targets[name] and U.has_node(source,name) then
                local node=U.node(source,name)
                if node>1 then
                    bind(name,source,node)
                    targets[name].point=Vector3Box(U.world_position(source,node))
                    targets[name].delta=Vector3Box(side=="left" and left_offset or side=="mid" and mid or offset)
                end
            end
        end
    end
    record.targets=targets
    if not extension then return end
    local inv=extension._inventory_component
    local wielded=extension._wielded_slot or (inv and inv.wielded_slot)
    local sources=extension._fx_sources and extension._fx_sources[wielded]
    if not sources then return end
    record.fx={}
    for alias,id in pairs(sources) do
        local name="fx"..alias
        if alias=="_muzzle" then
            if key:match("^flamer_") then name="fx_muzzle_02"
            elseif key:match("^forcestaff_p2_") then name="j_leftweaponattach"
            elseif casting then name="fx_right" end
        end
        local target=targets[name]
        if not target and name=="j_leftweaponattach" and lm then target={unit=source,node=lm} end
        if target then record.fx[id]=target end
    end
end

local function install_fx(mod)
    local class=CLASS and CLASS.PlayerUnitFxExtension
    if not class then return end
    local function resolve(self,id,attachment)
        local record=not attachment and state[self._unit]
        local t=record and record.fx and record.fx[id]
        if t and alive(t.unit) then return t end
    end
    mod:hook(class,"vfx_spawner_pose",function(next,self,id,attachment)
        local t=resolve(self,id,attachment)
        if t then return U.world_pose(t.unit,t.node) end
        return next(self,id,attachment)
    end)
    mod:hook(class,"vfx_spawner_unit_and_node",function(next,self,id,attachment)
        local t=resolve(self,id,attachment)
        if t then return t.unit,t.node,t.unit,t.node end
        return next(self,id,attachment)
    end)
end

local function mark_left_chain(base,snapshot,offset,left_offset)
    local gap=V.length(left_offset-offset)
    -- Snapshot order visits local parents before their descendants. External
    -- parents (e.g. node 45 linked to the actor) have no local parent row.
    for _,row in ipairs(snapshot.order) do
        if row.node~=1 then
            local parent=snapshot.rows[row.parent]
            local label=node_label(base,row.node)
            local belongs=parent and parent.fx_offset==left_offset
                or label and label:lower():find("left",1,true)
            if not belongs and gap>tolerance then
                local moved=U.world_position(base,row.node)-row.point:unbox()
                belongs=V.length(moved-left_offset)+gap*.1<V.length(moved-offset)
                    and V.length(moved)>tolerance
            end
            if belongs then row.fx_offset=left_offset end
        end
    end
end

local function finish_left(record,unit,rows,left_offset)
    W.update_unit(record.world,unit)
    for _,row in ipairs(rows) do
        local delta=row.point:unbox()+(row.fx_offset or left_offset)-U.world_position(unit,row.node)
        if V.length(delta)>tolerance then
            move(record,unit,row.node,delta)
            W.update_unit(record.world,unit)
        end
    end
end

local function apply(source,slot,shift,world,preview,lx,ly,lz,extension)
    if not shift then return true end
    if not lx and V.length(shift)<.00001 and not (actions and actions.early_fx(slot.item and slot.item.weapon_template or "")) then return true end
    if not (world and alive(source) and alive(slot.unit_3p) and W.update_unit_and_children and W.update_unit
        and U.num_scene_graph_items and U.scene_graph_parent) then return false end

    if placeholder(slot.unit_3p) then return true end
    local units,left,lm=units_for(source,slot,lx~=nil)
    local mounts=mounts_for(source,slot,units)
    local offset=Q.rotate(U.world_rotation(source,1),shift)
    local left_offset=lx and Q.rotate(U.world_rotation(source,1),V(lx,ly,lz))
    local record={world=world,units=units,writes={},by_unit={}}
    local original={}
    for i,unit in ipairs(units) do
        local order,rows=snapshot(unit)
        original[i]={rows=rows,offset=left[unit] and left_offset or offset,order=order,root=rows[1]}
    end
    prepare_fx(source,slot,record,original,offset,left_offset,lm,extension)
    state[source]=record

    for _,mount in ipairs(mounts) do move(record,source,mount[1],offset) end
    if lm and left_offset then move(record,source,lm,left_offset) end
    -- Re-evaluate the carrier before observing what the cross-Unit links did.
    W.update_unit_and_children(world,source)
    W.update_unit_and_children(world,slot.unit_3p)

    if left_offset and actions and actions.dual_or_shield(slot.item and slot.item.weapon_template) then
        local base=slot.unit_3p
        if temp then temp("dual_base",mark_left_chain,base,original[1],offset,left_offset)
        else mark_left_chain(base,original[1],offset,left_offset) end
    end
    if record.targets then
        for _,target in pairs(record.targets) do
            if target.point then
                local delta=target.point:unbox()+target.delta:unbox()-U.world_position(source,target.node)
                if V.length(delta)>tolerance then move(record,source,target.node,delta) end
            end
        end
        W.update_unit_and_children(world,source)
        for _,u in ipairs(units) do W.update_unit(world,u) end
    end

    -- First align roots. Refresh only the edited Unit afterwards so that a
    -- subsequent whole-tree refresh does not discard the residual correction.
    for i,unit in ipairs(units) do
        if left[unit] then W.update_unit(world,unit) end
        local root=original[i].root
        if root then
            local residual=root.point:unbox()+(root.fx_offset or original[i].offset)-U.world_position(unit,1)
            local distance=V.length(residual)
            if distance>.001 then diagnostics(slot,unit,i,1,distance,"root residual") end
            if distance>tolerance then
                move(record,unit,1,residual)
                W.update_unit(world,unit)
            end
        end
    end

    local max_error=0
    local root=original[1].root
    -- One additional bounded pass lets an earlier node catch up when another
    -- native link changed its effective parent during the first correction.
    for pass=1,2 do
        local edited=false
        for i,unit in ipairs(units) do
            for _,row in ipairs(original[i].order) do
                local residual=row.point:unbox()+(row.fx_offset or original[i].offset)-U.world_position(unit,row.node)
                local distance=V.length(residual)
                if distance>.001 then diagnostics(slot,unit,i,row.node,distance,"node residual") end
                if distance>tolerance then
                    move(record,unit,row.node,residual)
                    W.update_unit(world,unit)
                    edited=true
                end
            end
        end
        if left_offset and edited then
            for _,u in ipairs(units) do if left[u] then W.update_unit(world,u) end end
        end
        if not edited then break end
    end
    if left_offset then
        for i,unit in ipairs(units) do
            if left[unit] then
                if temp then temp("dual_left",finish_left,record,unit,original[i].order,left_offset)
                else finish_left(record,unit,original[i].order,left_offset) end
            end
        end
    end
    local observed=root and U.world_position(slot.unit_3p,1)-root.point:unbox() or offset
    for i,unit in ipairs(units) do
        for _,row in ipairs(original[i].order) do
            local delta=U.world_position(unit,row.node)-row.point:unbox()
            local error=V.length(delta-(row.fx_offset or original[i].offset))
            if not left[unit] and not row.fx_offset then error=math.max(error,V.length(delta-observed)) end
            max_error=math.max(max_error,error)
            if error>=goal_tolerance then diagnostics(slot,unit,i,row.node,error,"remaining residual") end
        end
    end
    local history=reported[slot.unit_3p] or {}
    local surface=preview and "preview" or "training/gameplay"
    local result=surface..(max_error<goal_tolerance and " within tolerance" or " above tolerance")
    if not history[result] and Log and Log.info then
        local labels={}
        for i,mount in ipairs(mounts) do labels[i]=mount[2] end
        if left_offset and lm then labels[#labels+1]="j_leftweaponattach" end
        Log.info(log_tag,"Weapon assembly %s mounts=%s units=%d relative_error_mm=%.3f surface=%s",
            tostring(slot.item and slot.item.weapon_template),table.concat(labels,","),#units,max_error*1000,surface)
        history[result]=true
        reported[slot.unit_3p]=history
    end
    return true
end

if not temp then return {apply=apply,restore=restore,install_fx=install_fx} end
return {
    install_fx=install_fx,
    apply=function(...) return temp("weapon_apply",apply,...) end,
    restore=function(...) return temp("weapon_restore",restore,...) end,
}
end
