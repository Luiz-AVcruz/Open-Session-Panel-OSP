-- Copyright (C) 2026 Luiz-AVcruz
-- AGPL-3.0-or-later; see LICENSE and ADDITIONAL-PERMISSION.
local function fixture(name)
    local f=assert(loadfile('tests/test_'..name..'.lua'))
    setfenv(f,setmetatable({arg={arg[1],'fixture'}},{__index=_G}))
    return f()
end
local world=fixture('client')
local function shows(w,text)
    w:draw()
    assert(table.concat(w.texts,'|'):find(text,1,true),'missing '..text)
end
for _,width in ipairs({640,1920}) do
    local w=world(width,width==640 and 480 or 1080,{})
    local e=w.api
    local list=e.shared.osp.players
    list[1].toolRules={gun=false,sledge=true}
    for i=3,6 do
        list[i]=e.OSP.copy(list[2]);list[i].id=i;list[i].name='Member '..i
    end
    list[6].profileReady=false
    w:tick('p');w:clickControl('tab_tools');w:clickControl('tools_actions');w:clickControl('tools_enable_filtered')
    shows(w,e.OSP.L('policy_personal',2))
    w:clickControl('impact_next');shows(w,'Member 6');shows(w,e.OSP.L('policy_pending'))
    w:clickControl('impact_prev');shows(w,'Member 3')
    w:clickControl('confirm_cancel')
    e.OSP.ToolSearch.query='pistol'
    w:clickControl('tools_actions');w:clickControl('tools_disable_results')
    shows(w,e.OSP.L('policy_personal',1))
    w:clickControl('confirm_cancel');assert(#w.sent==0)
end
local s=fixture('server')({catalog={'sledge','gun'}})
local w=world(1920,1080,{})
local e=w.api
local T=e.OSP.L
assert(s.command(11,'role_tool_policy',0,{role='helper',id='sledge',mode='enabled'}))
assert(s.command(11,'role_assign',23,{id='helper'}))
e.shared.osp=s.api.shared.osp
w:tick('p');w:clickControl('tab_tools');w:clickControl('tool_mode_player');w:clickControl('tool_player_next')
shows(w,T('role_select_label')..' · '..T('role_helper'))
assert(s.command(11,'role_assign',23,{id='guest'}))
e.shared.osp=s.api.shared.osp
shows(w,T('tool_exclusive',T('role_guest')))
assert(s.command(11,'tool',23,{id='sledge',enabled=true}))
e.shared.osp=s.api.shared.osp
shows(w,e.shared.osp.scopedRoleToolExceptions and T('tool_grant_role',T('role_guest')) or T('tool_grant_personal'))
assert(s.command(11,'tool_policy',0,{id='gun',mode='disabled'}))
e.shared.osp=s.api.shared.osp
shows(w,T('tool_source_global'))
assert(s.command(11,'tool',23,{id='gun',enabled=true}))
e.shared.osp=s.api.shared.osp
shows(w,T('tool_grant_global'))
w:clickControl('tab_settings');w:clickControl('settings_section_access')
shows(w,T('access_host'))
local guest=world(1920,1080,{})
local g=guest.api
g.GetLocalPlayer=function() return 23 end
g.shared.osp=s.api.shared.osp
g.client.init()
guest:tick('p');guest:clickControl('tab_settings');guest:clickControl('settings_section_access')
shows(guest,g.OSP.L('role_preview_title',g.OSP.L('role_guest')))
assert(guest:draw().controls.tab_permissions.disabled)
assert(s.command(11,'role_assign',23,{id='self'}))
g.shared.osp=s.api.shared.osp
shows(guest,g.OSP.L('permission_scope_self'))
shows(guest,g.OSP.L('permission_scope_off'))
assert(#guest.sent==0)
print('PASS tool policy preview and live access')
