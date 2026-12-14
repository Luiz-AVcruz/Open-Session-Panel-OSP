-- Copyright (C) 2026 Luiz-AVcruz
-- AGPL-3.0-or-later; see LICENSE and ADDITIONAL-PERMISSION.
local function fixture(name)
    local f=assert(loadfile('tests/test_'..name..'.lua'))
    setfenv(f,setmetatable({arg={arg[1],'fixture'}},{__index=_G}))
    return f()
end
local ui=fixture('client')
do
    local make=fixture('server')
    local s=make({catalog={'sledge','lantern'}})
    assert(s.command(11,'role_assign',23,{id='helper'}))
    assert(s.command(11,'role_tool_policy',0,{role='guest',id='lantern',mode='enabled'}))
    assert(not s.players[23].tools.lantern)
    local t=make({catalog={'sledge','lantern'},unidentified=true})
    t.tick()
    assert(not t.api.shared.osp.players[2].profileReady)
    assert(not t.players[23].tools.lantern and not t.players[47].tools.lantern)
    t.identify(23,s.identities[23])
    assert(t.api.shared.osp.players[2].role=='helper' and not t.players[23].tools.lantern)
    t.identify(47,s.identities[47])
    assert(t.api.shared.osp.players[3].role=='guest' and t.players[47].tools.lantern)
end

for _,initial in ipairs({true,false}) do
    local s=fixture('server')({catalog={'sledge','scanner'}})
    local tools=s.players[23].tools
    local function rule(mode)
        assert(s.command(11,'role_tool_policy',0,{role='guest',id='scanner',mode=mode}))
    end
    tools.scanner=initial
    rule('disabled')
    rule('default')
    assert(tools.scanner==initial)
    tools.scanner=not initial
    s.tick()
    assert(tools.scanner==not initial)
    rule('disabled')
    assert(not tools.scanner)
    rule('default')
    s.tick()
    assert(tools.scanner==not initial)
end

do
    local s=fixture('server')({catalog={'sledge','scanner'}})
    assert(s.command(11,'role_assign',47,{id='admin'}))
    local function save(actor,id,name,version)
        local ok,why,r=s.command(actor,'role_save',0,{id=id,name=name,version=version,permissions={}})
        assert(ok,why)
        return r.template
    end
    local role=save(11,'','Pilot',0)
    local w=ui(1920,1080,{})
    w.api.shared=s.api.shared
    w:tick('p')
    for _,id in ipairs({'tab_tools','tool_mode_role','tool_role_select','tool_role_select_option_'..role.id,
        'role_tool_scanner','role_tool_scanner_option_enabled'}) do w:clickControl(id) end
    local dialog=assert(w:draw().confirm)
    save(47,role.id,'Visitors',role.version)
    w:tick()
    assert(not w:draw().confirm and #w.sent==0)
    local accepted,reason=s.command(11,dialog.action,dialog.target,dialog.arg)
    assert(not accepted and reason=='conflict' and not s.api.shared.osp.roleTools[role.id])
    w:clickControl('role_tool_scanner');w:clickControl('role_tool_scanner_option_enabled')
    local current=assert(w:draw().confirm)
    assert(current.message:find('Visitors',1,true))
    assert(s.command(11,current.action,current.target,current.arg))
end

do
    local w=ui(1920,1080,{})
    w:tick('p')
    w:clickControl('tab_tools')
    w:clickControl('action_search_open')
    w.api.shared.osp.players[1].toolConflicts={sledge=true}
    w:tick()
    w:draw()
    local st=w:draw()
    assert(not st.confirm and not st.controls.action_search_input.disabled)
    w:tick('esc')
    w:draw()
    st=w:draw()
    assert(st.confirm.compatibility and not st.controls.compatibility_notice_x.disabled)
    w:clickControl('compatibility_notice_x')
    assert(not w:draw().confirm)
end
print('PASS tool access on entry, map changes, role revisions and deferred notices')
