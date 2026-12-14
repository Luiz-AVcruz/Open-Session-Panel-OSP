-- Copyright (C) 2026 Luiz-AVcruz
-- AGPL-3.0-or-later; see LICENSE and ADDITIONAL-PERMISSION.
local function fixture(name)
    local f=assert(loadfile('tests/test_'..name..'.lua'))
    setfenv(f,setmetatable({arg={arg[1],'fixture'}},{__index=_G}))
    return f()
end
local world=fixture('client')
for _,language in ipairs({'pt','es','en'}) do
    local w=world(640,480,{['savegame.mod.osp_beta.language']=language})
    local e=w.api
    e.shared.osp.templates=e.OSP.Permissions.list({})
    w:tick('p')
    for _,tab in ipairs({'players','session','tools','permissions','activity','settings'}) do
        e.OSP.UI.selectTab(tab,true);w:draw()
        for _,text in ipairs(w.texts) do
            assert(not text:match('%.%.%.$') or text=='...' or text:match('^Long name') or text:match('^XXX'),
                language..' '..tab..' clipped '..text)
        end
    end
    e.shared.osp.rules={regen=false,time=0.5}
    w:clickControl('tab_session');w:clickControl('reset_rules')
    assert(w:draw().confirm.message==e.OSP.L('confirm_reset_rules'))
    w:clickControl('confirm_cancel');assert(#w.sent==0)
    w:clickControl('reset_rules');w:clickControl('confirm_accept')
    assert(#w.sent==1 and w.sent[1].args[2]=='reset_rules')
end

local server=fixture('server')()
local ok,code,result=server.command(11,'role_save',0,{id='',name='Pilot',version=0,permissions={},effects={fly=true}})
assert(ok,code)
local role=result.template
local w=world(1920,1080,{})
local e=w.api
e.shared=server.api.shared
w:tick('p');w:clickControl('tab_permissions');w:chooseRole(role.id)
w:clickControl('permission_view_target_23');w:clickControl('permission_view_batch_apply')
local old=w:draw().confirm
assert(old.arg.roleVersion==role.version and old.message:find(e.OSP.L('permission_fly'),1,true))
assert(server.command(11,'role_save',0,{id=role.id,name='Guard',version=role.version,permissions={},effects={freeze=true}}))
assert(not w:draw().confirm and #w.sent==0,'dismiss stale dialog')
local applied,reason=server.command(11,'roles_assign_many',0,old.arg)
assert(not applied and reason=='conflict' and not server.api.shared.osp.players[2].freeze,'reject stale request in transit')
w:clickControl('permission_view_batch_apply')
local current=w:draw().confirm
assert(current.message:find('Guard',1,true) and current.message:find(e.OSP.L('permission_freeze'),1,true))
w:clickControl('confirm_accept')
assert(server.command(11,'roles_assign_many',0,w.sent[1].args[4]))
w:ack();w:clickControl('tab_players');w:clickControl('player_23');w:draw()
local source=e.OSP.L('role_effect_list',e.OSP.L('permission_freeze'))
assert(table.concat(w.texts,'|'):find(source,1,true),'role effect shown')
assert(server.command(11,'freeze',23,false))
w:draw();assert(not table.concat(w.texts,'|'):find(source,1,true),'manual override removes role label')
print('PASS panel confirmations, role changes and compact labels')
