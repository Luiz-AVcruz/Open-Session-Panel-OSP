-- Copyright (C) 2026 Luiz-AVcruz
-- AGPL-3.0-or-later; see LICENSE and ADDITIONAL-PERMISSION.
local fixture=assert(loadfile('tests/test_client.lua'))
setfenv(fixture,setmetatable({arg={arg[1],'fixture'}},{__index=_G}))
local world=fixture()
local root='savegame.mod.osp_beta.theme.'
local function click(w,id)
    local state=w:draw()
    local r=assert(state.controls[id],id)
    assert(not r.disabled,id)
    local x,y=(r.x+r.w/2)*state.layout.scale,(r.y+r.h/2)*state.layout.scale
    w:pressAt(x,y);w:releaseAt(x,y)
end
local w=world(1920,1080,{})
w:tick('p');click(w,'tab_appearance');click(w,'settings_section_scale')
click(w,'text_size_125')
local l=w:draw().layout
assert(l.scale==1.25 and l.w*l.scale==1120 and l.h*l.scale==720)
click(w,'window_size_110')
l=w:draw().layout
assert(math.abs(l.w*l.scale-1232)<.01 and l.scale==1.25)
local again=world(1920,1080,w.reg)
again:tick('p');assert(again:draw().layout.scale==1.25)
click(again,'tab_tools');click(again,'tool_mode_player')
click(again,'tool_player_select');click(again,'tool_player_select_option_23')
assert(again:draw().selected==23)
click(again,'tab_permissions');click(again,'permission_view_expand')
assert(again:draw().permissionExpanded)
click(again,'permission_view_close');click(again,'tab_appearance')
click(again,'appearance_restore')
assert(again:draw().layout.scale==1 and again:draw().layout.w==1120)
assert(#w.sent==0 and #again.sent==0)
local theme=w.api.OSP.Theme
for _,text in ipairs({90,100,110,125}) do
    for _,window in ipairs({90,100,110,125}) do
        w.reg[root..'text_size']=tostring(text);w.reg[root..'window_size']=tostring(window)
        for _,size in ipairs({{640,480},{1024,768},{1280,720},{1920,1080},{3440,1440}}) do
            local bounds=theme.panelSize({w=size[1],h=size[2]})
            assert(bounds.panelW>=544 and bounds.panelH>=393.6)
            assert(bounds.panelW<=bounds.w*.96+.01 and bounds.panelH<=bounds.h*.96+.01)
            assert(bounds.scale<=text/100)
        end
    end
end
w.reg[root..'text_size']='0';w.reg[root..'window_size']='9999999'
local safe=theme.panelSize({w=1920,h=1080})
assert(safe.scale==1 and safe.panelW==1120 and safe.panelH==720)
print('PASS panel zoom, window size, scaled input, persistence and recovery')
