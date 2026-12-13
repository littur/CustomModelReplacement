local U,Q=Unit,Quaternion
local min,max=math.min,math.max
local elements=Q.to_elements
local step=1/120

return function(mod,solver,plans,carry_root,math3)
    local mul,rotate,swing=math3.multiply,math3.rotate,math3.swing
    local function camera_pose(camera,vp)
        return camera:camera_position(vp),camera:camera_rotation(vp)
    end
    local function rate(actor)
        if not actor.husk or actor.view~="3p" then return 120 end
        local player=Managers.player and Managers.player:local_player_safe(1)
        if not player then return 120 end
        local camera=Managers.state and Managers.state.camera
        local vp=player.viewport_name
        local origin,rotation
        if camera and vp then
            local ok,p,q=pcall(camera_pose,camera,vp)
            if ok then origin,rotation=p,q end
        end
        if not origin and player.player_unit and U.alive(player.player_unit) then origin=U.world_position(player.player_unit,1) end
        if not origin then return 120 end
        local pos=U.world_position(actor.source,1)
        local x,y,z=pos.x-origin.x,pos.y-origin.y,pos.z-origin.z
        local d=x*x+y*y+z*z
        if d>256 then return 0 end
        if d>16 and rotation then
            local forward=Q.forward(rotation)
            if x*forward.x+y*forward.y+(z+1)*forward.z<0 then return 0 end
        end
        return d>64 and 60 or 120
    end
    local function prepare(actor,plan)
        local lead=actor.pieces[1].unit
        local rig={lead=lead,nodes={},shape_groups={},order=plan.order,state={count=#plan.nodes},elapsed=0}
        local s=rig.state
        local id=actor.entry.id
        s.short_skirt=plan.short_skirt==true
        for key,column in pairs(plan.state) do
            local copy={}
            for i,value in ipairs(column) do copy[i]=value end
            s[key]=copy
        end
        s.tx,s.ty,s.tz={},{},{}
        for i,d in ipairs(plan.nodes) do
            if not U.has_node(lead,d[1]) or not U.has_node(lead,d[2]) then return nil,d[1] end
            rig.nodes[i]={node=U.node(lead,d[1]),parent=U.node(lead,d[2]),ancestor=d[3],child=d[4],
                data=d,outputs={}}
            s.tx[i],s.ty[i],s.tz[i]=0,0,0
        end
        for _,piece in ipairs(actor.pieces) do
            local stem=piece.path:match("/([^/]+)$") or piece.path
            local bindings=plan.writes[stem]
            if not bindings then return nil,piece.path end
            piece.collision_outputs={}
            for _,link in ipairs(bindings) do
                local row=rig.nodes[link[1]]
                if not U.has_node(piece.unit,row.data[1]) then return nil,row.data[1] end
                local out={node=U.node(piece.unit,row.data[1]),unit=piece.unit,
                    ancestor=link[2],compensate=link[2]~=row.ancestor}
                piece.collision_outputs[#piece.collision_outputs+1]=out
                row.outputs[#row.outputs+1]=out
            end
        end
        local used,by_node={},{}
        for _,index in ipairs(s.collider or {}) do used[index]=true end
        for i,d in ipairs(plan.shapes) do
            if used[i] then
                if not U.has_node(lead,d[1]) then return nil,d[1] end
                local node=U.node(lead,d[1])
                local group=by_node[node]
                if not group then
                    group={node=node,shapes={}}
                    by_node[node]=group
                    rig.shape_groups[#rig.shape_groups+1]=group
                end
                group.shapes[#group.shapes+1]={index=i,data=d}
            end
        end
        if plan.skirt then
            local skirt=plan.skirt
            s.base_x,s.base_y,s.base_z={},{},{}
            rig.pelvis=U.node(lead,skirt.hips)
            rig.left_thigh=U.node(lead,skirt.left)
            rig.right_thigh=U.node(lead,skirt.right)
            rig.left_axis,rig.right_axis=skirt.left_axis,skirt.right_axis
            rig.forward_axis=skirt.forward_axis
            rig.skirt_up,rig.skirt_pitch,rig.skirt_nodes=skirt.up_axis,skirt.pitch_weight,{}
            for i,anchor in pairs(skirt.anchors or {}) do
                rig.skirt_nodes[#rig.skirt_nodes+1]={tonumber(i),anchor}
            end
        end
        return rig
    end

    local function update_shapes(s,rig)
        local unit=rig.lead
        for _,row in ipairs(rig.shape_groups) do
            local x,y,z,w=elements(U.world_rotation(unit,row.node))
            local p=U.world_position(unit,row.node)
            for _,shape in ipairs(row.shapes) do
                local i,d=shape.index,shape.data
                local a,b,c=rotate(x,y,z,w,d[2],d[3],d[4])
                s.cx[i],s.cy[i],s.cz[i]=p.x+a,p.y+b,p.z+c
                s.ux[i],s.uy[i],s.uz[i]=rotate(x,y,z,w,d[5],d[6],d[7])
                s.ox[i],s.oy[i],s.oz[i]=rotate(x,y,z,w,d[8],d[9],d[10])
                s.wx[i],s.wy[i],s.wz[i]=rotate(x,y,z,w,d[11],d[12],d[13])
            end
        end
    end

    local function sample(rig)
        local s,unit=rig.state,rig.lead
        for i,row in ipairs(rig.nodes) do
            local p=U.world_position(unit,row.node)
            row.x,row.y,row.z=p.x,p.y,p.z
            row.qx,row.qy,row.qz,row.qw=elements(U.world_rotation(unit,row.node))
            local d=row.data
            if d[16]==1 and d[8]==i then
                -- Keep head rotation and lateral spacing. Cap the gravity correction.
                local x,y,z,w=mul(row.qx,row.qy,row.qz,row.qw,-d[12],-d[13],-d[14],d[15])
                local bx,by,bz=rotate(x,y,z,w,d[17],d[18],d[19])
                local sx,sy,sz,sw=swing(bx,by,bz,0,0,-1,.40)
                row.hx,row.hy,row.hz,row.hw=mul(sx,sy,sz,sw,x,y,z,w)
            end
        end
        for i,row in ipairs(rig.nodes) do
            local d=row.data
            if d[16]==1 then
                local anchor=rig.nodes[d[8]]
                local x,y,z,w=anchor.hx,anchor.hy,anchor.hz,anchor.hw
                local a,b,c=rotate(x,y,z,w,d[9],d[10],d[11])
                s.tx[i],s.ty[i],s.tz[i]=anchor.x+a,anchor.y+b,anchor.z+c
                row.bx,row.by,row.bz,row.bw=mul(x,y,z,w,d[12],d[13],d[14],d[15])
            else
                s.tx[i],s.ty[i],s.tz[i]=row.x,row.y,row.z
                row.bx,row.by,row.bz,row.bw=row.qx,row.qy,row.qz,row.qw
            end
        end
    end

    local function compensate_skirt(rig)
        local axis=rig.skirt_up
        if not axis then return end
        local x,y,z,w=elements(U.world_rotation(rig.lead,rig.pelvis))
        local a,b,c=rotate(x,y,z,w,axis[1],axis[2],axis[3])
        local n=(a*a+b*b)^.5
        if n<1e-6 then return end
        local half=.5*rig.skirt_pitch*math.atan2(n,c)
        local sa=math.sin(half)/n
        x,y,z,w=b*sa,-a*sa,0,math.cos(half)
        local s=rig.state
        for _,entry in ipairs(rig.skirt_nodes) do
            local i,anchor=entry[1],rig.nodes[entry[2]]
            local row=rig.nodes[i]
            local dx,dy,dz=rotate(x,y,z,w,row.x-anchor.x,row.y-anchor.y,row.z-anchor.z)
            s.tx[i],s.ty[i],s.tz[i]=anchor.x+dx,anchor.y+dy,anchor.z+dz
            row.bx,row.by,row.bz,row.bw=mul(x,y,z,w,row.qx,row.qy,row.qz,row.qw)
        end
    end

    local function relative(p,q,r,ancestor)
        if not ancestor then return p,q,r end
        local x,y,z=rotate(ancestor.cx,ancestor.cy,ancestor.cz,ancestor.cw,
            p-ancestor.x,q-ancestor.y,r-ancestor.z)
        return ancestor.fx+x,ancestor.fy+y,ancestor.fz+z
    end

    local function apply(rig,first)
        local s,unit=rig.state,rig.lead
        local nodes=rig.nodes
        for _,i in ipairs(rig.order) do
            local row=nodes[i]
            local x,y,z,w=row.bx,row.by,row.bz,row.bw
            local j=row.child
            if row.data[20]==1 then
                local ax,ay,az=rotate(x,y,z,w,0,.065,0)
                local u,v,t,r=swing(ax,ay,az,ax+s.px[i]-s.tx[i],ay+s.py[i]-s.ty[i],az+s.pz[i]-s.tz[i],s.swing_cap[i])
                x,y,z,w=mul(u,v,t,r,x,y,z,w)
            elseif j>0 then
                -- Keep the pre-lift direction so that skirt target motion reaches FK.
                local tx,ty,tz=s.base_x or s.tx,s.base_y or s.ty,s.base_z or s.tz
                local u,v,t,r=swing(tx[j]-tx[i],ty[j]-ty[i],tz[j]-tz[i],
                    s.px[j]-s.px[i],s.py[j]-s.py[i],s.pz[j]-s.pz[i],
                    s.swing_cap and s.swing_cap[i] or (first and .68 or .75))
                x,y,z,w=mul(u,v,t,r,x,y,z,w)
            end
            row.wx,row.wy,row.wz,row.ww=x,y,z,w
            row.cx,row.cy,row.cz,row.cw=mul(x,y,z,w,-row.qx,-row.qy,-row.qz,row.qw)
            row.fx,row.fy,row.fz=relative(row.x,row.y,row.z,nodes[row.ancestor])
            if #row.outputs>0 then
                row.px,row.py,row.pz,row.pw=elements(U.world_rotation(unit,row.parent))
                local needs_position=false
                for _,out in ipairs(row.outputs) do needs_position=needs_position or out.compensate end
                if needs_position then
                    local p=U.world_position(unit,row.parent)
                    row.ax,row.ay,row.az=p.x,p.y,p.z
                end
            end
        end
        for _,row in ipairs(nodes) do
            for _,out in ipairs(row.outputs) do
                local x,y,z,w=row.px,row.py,row.pz,row.pw
                local ancestor=nodes[out.ancestor]
                if ancestor then
                    x,y,z,w=mul(ancestor.cx,ancestor.cy,ancestor.cz,ancestor.cw,x,y,z,w)
                end
                local a,b,c,d=mul(-x,-y,-z,w,row.wx,row.wy,row.wz,row.ww)
                out.x,out.y,out.z,out.w=elements(U.local_rotation(out.unit,out.node))
                -- Stingray's setters require a quaternion at the API boundary.
                local q=Q.from_elements(a,b,c,d)
                if out.compensate then
                    local p=U.local_position(out.unit,out.node)
                    out.px,out.py,out.pz=p.x,p.y,p.z
                    local px,py,pz=relative(row.ax,row.ay,row.az,ancestor)
                    local u,v,t=rotate(-x,-y,-z,w,row.fx-px,row.fy-py,row.fz-pz)
                    U.set_local_pose(out.unit,out.node,Matrix4x4.from_quaternion_position(q,Vector3(u,v,t)))
                else
                    U.set_local_rotation(out.unit,out.node,q)
                end
                out.written=true
            end
        end
    end

    return {
        rate=rate,
        restore=function(piece)
            if not piece.collision_outputs then return end
            for _,out in ipairs(piece.collision_outputs) do
                if out.written then
                    local q=Q.from_elements(out.x,out.y,out.z,out.w)
                    if out.compensate then
                        U.set_local_pose(piece.unit,out.node,Matrix4x4.from_quaternion_position(q,Vector3(out.px,out.py,out.pz)))
                    else
                        U.set_local_rotation(piece.unit,out.node,q)
                    end
                    out.written=false
                end
            end
        end,
        start=function(actor)
            if mod.profile_physics and mod:get("experimental_secondary_physics") then
                actor.physics_started=os.clock()
            else
                actor.physics_started=nil
                actor.physics_count,actor.physics_sum=0,0
                actor.driver_ms,actor.solver_ms,actor.weapon_ms,actor.flush_ms=nil,nil,nil,nil
            end
        end,
        finish=function(actor)
            local start=actor.physics_started
            if not start or not actor.collision_rig then return end
            local n=(actor.physics_count or 0)+1
            local elapsed=(actor.physics_sum or 0)+max(0,os.clock()-start)
            if n==60 then
                mod:info(string.format("IAS %s whole actor (60 frames): %.3f ms/frame",actor.view,elapsed*1000/60))
                if actor.view=="3p" then
                    mod:info(string.format("CMR %s %s 60f ms: driver %.3f physics %.3f weapon %.3f final_world %.3f",
                        actor.entry.id,actor.husk and "remote" or "local/preview",(actor.driver_ms or 0)/n,
                        (actor.solver_ms or 0)/n,(actor.weapon_ms or 0)/n,(actor.flush_ms or 0)/n))
                end
                actor.driver_ms,actor.solver_ms,actor.weapon_ms,actor.flush_ms=nil,nil,nil,nil
                n,elapsed=0,0
            end
            actor.physics_count,actor.physics_sum=n,elapsed
        end,
        drive=function(actor,dt)
            if not mod:get("experimental_secondary_physics") or not dt or dt<=0 then
                if actor.collision_rig then actor.collision_rig.initialized=false end
                return
            end
            local hz=rate(actor)
            if hz==0 then
                if actor.collision_rig then actor.collision_rig.initialized=false end
                actor.lod_dt=nil
                return
            end
            local tick=hz==60 and 2*step or step
            if hz==60 and actor.collision_rig and actor.collision_rig.initialized then
                dt=dt+(actor.lod_dt or 0)
                if dt<1/30 then
                    actor.lod_dt=dt
                    apply(actor.collision_rig,false)
                    return
                end
            end
            actor.lod_dt=nil
            local first=actor.view=="1p"
            if actor.collision_rig==nil then
                local plan=plans[first and actor.entry.id.."_1p" or actor.entry.id]
                if not plan then return end
                local rig,missing=prepare(actor,plan)
                actor.collision_rig=rig or false
                if missing then mod:warning("IAS collision rig missing node "..missing) end
            end
            local rig=actor.collision_rig
            if not rig then return end
            local s=rig.state
            World.update_unit_and_children(actor.world,rig.lead)
            local x,y,z,w=elements(U.world_rotation(rig.lead,1))
            sample(rig)
            update_shapes(s,rig)
            if rig.pelvis then
                compensate_skirt(rig)
                solver.skirt_targets(s,rig,U,math3,elements)
            end
            local root=U.world_position(actor.source,1)
            local fx,fy=rotate(x,y,z,w,0,1,0)
            local yaw=fx*fx+fy*fy>1e-5 and math.atan2(fy,fx) or (s.root_yaw or 0)
            carry_root(s,dt,root.x,root.y,root.z,yaw,3.0,3.5,7.5)
            if not rig.initialized or dt>.15 then
                solver.reset(s)
                rig.initialized,rig.elapsed=true,0
            else
                rig.elapsed=min(rig.elapsed+dt,4*tick)
                while rig.elapsed>=tick do
                    rig.elapsed=rig.elapsed-tick
                    solver.substep(s,tick,false)
                end
            end
            apply(rig,first)
        end,
    }
end
