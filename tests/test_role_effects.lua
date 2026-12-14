-- Copyright (C) 2026 Luiz-AVcruz
-- AGPL-3.0-or-later; see LICENSE and ADDITIONAL-PERMISSION.
local fixture=assert(loadfile('tests/test_server.lua'))
setfenv(fixture,setmetatable({arg={arg[1],'fixture'}},{__index=_G}))
local make=fixture()
local function check(value,message) assert(value,message) end
local function save(w,id,name,version,permissions,effects)
    return w.command(11,'role_save',0,{id=id,name=name,version=version,
        permissions=permissions or {},effects=effects})
end
local function create(w,name,effects,permissions)
    local ok,code,result=save(w,'',name,0,permissions,effects)
    check(ok,code)
    return result.template
end
local function assign(w,player,id)
    local ok,code=w.command(11,'role_assign',player,{id=id})
    check(ok,code)
end
local function sharedPlayer(w,id)
    for _,player in ipairs(w.api.shared.osp.players) do if player.id==id then return player end end
end

-- Automatic effects take effect on assignment and are restored on Role changes.
do
    local w=make()
    local roleA=create(w,'Effect A',{god=true,freeze=true,speed=2})
    local roleB=create(w,'Effect B',{fly=true})
    assign(w,23,roleA.id)
    check(w.players[23].params.godMode==true,'Role enables god mode')
    check(sharedPlayer(w,23).freeze and sharedPlayer(w,23).speed==2,'Role applies freeze and speed')
    local profile='savegame.mod.osp_beta.players.'..w.identities[23]..'.'
    check(not w.api.HasKey(profile..'god') and not w.api.HasKey(profile..'freeze')
        and not w.api.HasKey(profile..'speed'),'automatic effects do not become personal profile choices')
    assign(w,23,roleB.id)
    check(w.players[23].params.godMode==false,'leaving Role restores captured god mode')
    check(not sharedPlayer(w,23).freeze and sharedPlayer(w,23).speed==1,'leaving Role restores other captured values')
    check(sharedPlayer(w,23).fly,'new Role applies its own effect')
    assign(w,23,'guest')
    check(not sharedPlayer(w,23).fly,'leaving Role restores captured flight')
end

-- Manual choices made before assignment are restored, including after reconnect.
do
    local w=make()
    local role=create(w,'God Role',{god=true})
    check(w.command(11,'god',23,true))
    assign(w,23,role.id)
    check(w.api.HasKey('savegame.mod.osp_beta.players.'..w.identities[23]..'.god'),'manual choice remains saved')
    assign(w,23,'guest')
    check(w.players[23].params.godMode==true,'leaving Role restores the prior manual choice')
    assign(w,23,role.id)
    local reload=make({identities={[23]=w.identities[23]}})
    check(reload.players[23].params.godMode==true,'reconnect keeps personal choice and assigned Role effect')
end

-- Batch assignment applies effects to each eligible player and never the host.
do
    local w=make()
    local role=create(w,'Batch Flight',{fly=true})
    local targets={}
    for _,id in ipairs({23,47}) do targets[#targets+1]={id=id,join=sharedPlayer(w,id).profileChallenge} end
    local payload={host=w.api.shared.osp.profileHost,actorJoin=sharedPlayer(w,11).profileChallenge,
        role=role.id,targets=targets}
    check(w.command(11,'roles_assign_many',0,payload),'batch role assignment succeeds')
    check(sharedPlayer(w,23).fly and sharedPlayer(w,47).fly,'batch assignment applies Role effects')
    local ok=w.command(11,'role_assign',11,{id=role.id})
    check(not ok,'host cannot receive an automatic Role effect')
end

-- The effective Role configuration follows edits, resets and deletion.
do
    local w=make()
    local role=create(w,'Editable',{god=true})
    assign(w,23,role.id)
    local ok,code,result=save(w,role.id,role.name,role.version,role.permissions,{fly=true})
    check(ok,code)
    role=result.template
    check(sharedPlayer(w,23).fly and not w.players[23].params.godMode,'editing updates current assignees')
    ok,code,result=save(w,role.id,role.name,role.version,role.permissions,nil)
    check(ok,code)
    role=result.template
    check(sharedPlayer(w,23).fly,'omitted effects preserve saved Role effects')
    check(w.command(11,'role_reset',0,{id=role.id,version=role.version}),'Role reset succeeds')
    check(not sharedPlayer(w,23).fly and w.players[23].params.godMode,'reset restores initial effects')
    for _,entry in ipairs(w.api.shared.osp.templates) do if entry.id==role.id then role=entry end end
    local okDelete=w.command(11,'role_delete',0,{id=role.id,version=role.version})
    check(okDelete and sharedPlayer(w,23).role=='guest','deleting assigned Role returns player to guest')
    check(not w.players[23].params.godMode,'deleting Role restores its captured effect')
end

-- Invalid effect values and effect grants above a delegate's ceiling are rejected.
do
    local w=make()
    local ok=save(w,'','Bad speed',0,{}, {speed=4})
    check(not ok,'out-of-range Role speed is rejected')
    ok=save(w,'','Conflicting movement',0,{}, {fly=true,noclip=true})
    check(not ok,'Role cannot enable Fly and Noclip together')
    for _,effects in ipairs({{heal=true},{god=1},{speed=0/0},{speed='2'},'god'}) do
        check(not save(w,'','Invalid',0,{},effects),'invalid effects rejected')
    end
    local permissions={role_assign=2,role_create=2,role_edit=2,role_delete=2,god=1}
    local delegate=create(w,'Limited role manager',nil,permissions)
    assign(w,23,delegate.id)
    local effectRole=create(w,'God grant',{god=true})
    local assigned=w.command(23,'role_assign',47,{id=effectRole.id})
    check(not assigned,'delegate cannot assign a Role whose effect exceeds their permission ceiling')
    local batch={host=w.api.shared.osp.profileHost,actorJoin=sharedPlayer(w,23).profileChallenge,
        role=effectRole.id,targets={{id=47,join=sharedPlayer(w,47).profileChallenge}}}
    check(not w.command(23,'roles_assign_many',0,batch),'batch uses the same ceiling')
    check(not w.command(23,'role_save',0,{id='',version=0,name='Denied',permissions={},effects={god=true}}))
    check(not w.command(23,'role_delete',0,{id=effectRole.id,version=1}))
    assign(w,47,effectRole.id)
    check(not w.command(23,'role_assign',47,{id='guest'}),'cannot remove protected effects')
    check(save(w,effectRole.id,effectRole.name,1,{},{}))
    check(not w.command(23,'role_reset',0,{id=effectRole.id,version=2}),'cannot restore initial effects above ceiling')
    permissions.god=2
    check(save(w,delegate.id,delegate.name,1,permissions))
    check(w.command(23,'role_reset',0,{id=effectRole.id,version=2}))
    check(sharedPlayer(w,47).god,'delegate with full scope can apply the effect')
end


-- Shared effects survive a switch, but their original baseline is not lost.
do
    local w=make()
    local a=create(w,'First flight',{fly=true,strength=true,speed=2,ammo=true})
    local b=create(w,'Second flight',{fly=true,speed=1.25})
    check(w.command(11,'noclip',23,true))
    check(w.command(11,'speed',23,0.75))
    assign(w,23,a.id)
    local player=sharedPlayer(w,23)
    check(player.fly and not player.noclip and player.ammo and player.strength)
    w.tick();check(w.players[23].speed==14)
    assign(w,23,b.id)
    player=sharedPlayer(w,23)
    check(player.fly and not player.noclip and not player.ammo and not player.strength)
    w.tick();check(w.players[23].speed==8.75)
    local reload=make({identities=w.identities})
    player=sharedPlayer(reload,23)
    check(player.fly and not player.noclip and player.speed==1.25,'role applied on rejoin before publication')
    for _,session in ipairs({w,reload}) do
        assign(session,23,'guest')
        player=sharedPlayer(session,23)
        check(not player.fly and player.noclip and player.speed==0.75,'personal movement restored')
    end
end

-- Explicit choices can supersede automatic grants without leaking to another Role.
do
    local w=make()
    local a=create(w,'With overrides',{god=true,fly=true,speed=2},{god=1,speed=1})
    assign(w,23,a.id)
    check(w.command(23,'god',23,false))
    check(w.command(23,'speed',23,1))
    check(w.command(11,'noclip',23,true))
    local reload=make({identities=w.identities})
    local player=sharedPlayer(reload,23)
    check(not player.fly and player.noclip and not player.god and player.speed==1,'manual choices survive map load')
    assign(reload,23,'guest')
    assign(reload,23,a.id)
    player=sharedPlayer(reload,23)
    check(player.fly and not player.noclip and player.god and player.speed==2,'new assignment reapplies defaults')
    check(reload.command(11,'effects_off_on_load',0,true))
    local cleared=make({identities=w.identities})
    player=sharedPlayer(cleared,23)
    check(not player.fly and not player.noclip and not player.god and player.speed==1,'map reset wins on entry')
    check(cleared.command(11,'effects_off_on_load',0,false))
end

-- A guest preset must not affect the host or an unidentified connection.
do
    local w=make()
    check(save(w,'guest','Visitors',0,{}, {god=true}))
    check(not sharedPlayer(w,11).god and sharedPlayer(w,23).god)
    local pending=make({unidentified=true})
    check(not sharedPlayer(pending,23).god)
    pending.identify(23)
    check(sharedPlayer(pending,23).god and not sharedPlayer(pending,11).god)
    check(pending.command(11,'role_reset',0,{id='guest',version=1}))
    check(not sharedPlayer(pending,23).god)
end
print('PASS Role effects application, restoration, persistence and authority')

local client=assert(loadfile('tests/test_client.lua'))
setfenv(client,setmetatable({arg={arg[1],'fixture'}},{__index=_G}))
local world=client()
for _,size in ipairs({{640,480,'pt'},{1024,768,'es'},{1920,1080,'en'}}) do
    local server=make()
    local ui=world(size[1],size[2],{['savegame.mod.osp_beta.language']=size[3]})
    ui.api.shared=server.api.shared
    ui:tick('p');ui:clickControl('tab_permissions');ui:clickControl('permission_view_expand')
    ui:clickControl('role_create_custom')
    ui:clickControl('role_effect_god');ui:clickControl('role_effect_fly');ui:clickControl('role_effect_noclip')
    ui:clickControl('role_effect_speed_up')
    ui:clickControl('role_editor_save')
    local request=ui.sent[#ui.sent].args
    local arg=request[4]
    check(request[2]=='role_save' and arg.effects.god and arg.effects.noclip and not arg.effects.fly)
    check(arg.effects.speed==1.25 and arg.permissions.god==0,'automatic effects are independent of permissions')
    local ok,code,result=server.command(11,request[2],request[3],arg)
    check(ok,code)
    ui.api.client.ospResult(ok,code,result,request[5])
    assign(server,23,result.template.id)
    local player=sharedPlayer(server,23)
    check(player.god and player.noclip and not player.fly and player.speed==1.25)
    local reload=make({identities=server.identities})
    player=sharedPlayer(reload,23)
    check(player.god and player.noclip and player.speed==1.25)
    ui:clickControl('permission_view_expand');ui:clickControl('role_edit_custom')
    ui:clickControl('role_effect_speed');ui:clickControl('role_effect_god')
    ui:clickControl('role_editor_save')
    local edited=ui.sent[#ui.sent].args[4]
    check(not edited.effects.god and not edited.effects.speed and edited.effects.noclip)
end
print('PASS role effects editor, server and reconnect')
