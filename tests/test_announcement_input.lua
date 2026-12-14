-- Copyright (C) 2026 Luiz-AVcruz
-- AGPL-3.0-or-later; see LICENSE and ADDITIONAL-PERMISSION.
local factory=assert(loadfile('tests/test_client.lua'))
setfenv(factory,setmetatable({arg={arg[1],'fixture'}},{__index=_G}))
local world=factory()
local function check(value,message) assert(value,message) end
local w=world(640,480,{['savegame.mod.osp_beta.language']='pt'})
local e=w.api
e.OSP.UI.open(true);e.OSP.UI.selectTab('session')
w:clickControl('announcement_field')
for _,key in ipairs({'a','t','e','n','ç','ã','o'}) do w:tick(key) end
check(e.OSP.UI.getState().typing,'announcement remains focused')
w:draw()
local shown=table.concat(w.texts,'|')
check(shown:find('atenção_',1,true),'composed Portuguese accents and cursor stay visible')
for _=1,240 do w:tick('x') end
w:draw()
shown=table.concat(w.texts,'|')
check(shown:find('…',1,true) and shown:find('x_',1,true),'long draft scrolls to the cursor')
local r=w:scrollTo('announcement_send')
w:pressAt(r.x+2,r.y+2);w:releaseAt(r.x+2,r.y+2)
check(#w.sent==1 and w.sent[1].args[4]=='atenção'..string.rep('x',240-#'atenção'),'sent announcement respects server byte limit')
w:ack()
w:clickControl('announcement_field');w:tick('á');w:tick('backspace');w:tick('enter')
check(#w.sent==1,'backspace removes a complete accented character')
w:tick('n');w:tick(string.char(204,131));w:tick('enter')
check(w.sent[2].args[4]=='ñ','compose separate accent events')
print('PASS announcement Unicode input, cursor preview and byte limit')
