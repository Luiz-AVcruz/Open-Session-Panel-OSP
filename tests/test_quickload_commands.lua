-- Copyright (C) 2026 Luiz-AVcruz
-- AGPL-3.0-or-later; see LICENSE and ADDITIONAL-PERMISSION.
-- Keep the Lua closures alive while restoring an earlier game clock.
local function fixture(side)
    local f=assert(loadfile('tests/test_'..side..'.lua'))
    setfenv(f,setmetatable({arg={arg[1],'fixture'}},{__index=_G}))
    return f()
end
local server=fixture('server')()
local client=fixture('client')(1920,1080,{})
local api=server.api.server
local ui=client.api.client
client:tick('p')
for i=1,6 do
    server.now=300+i
    server.tick()
    assert(server.command(11,'god',11,true))
    client.now=server.now
    client:clickControl('player_action_heal')
    local old=assert(client:draw().pendingId)
    if i%2==1 then
        server.now=3
        client.now=3
    end
    if i%2==0 then
        api.handleCommand('quickload')
        ui.handleCommand('quickload')
    end
    server.players[11].health=.5
    server.tick()
    local refreshed=server.api.shared.osp.players[1].health
    local ok,reason=server.command(11,'god',11,false)
    assert(ok and not server.players[11].params.godMode,'first command after rewind: '..reason)
    assert(refreshed==.5,'stale shared state')
    api.ospCommand(11,'heal',11,nil,77,server.context(11))
    assert(server.calls[#server.calls].args[2]=='rate_limited','same-frame throttle still applies')
    client:tick()
    assert(#client.sent==i*2-1,'Quickload must never replay an interrupted action')
    assert(not client:draw().requestPending,'interrupted command blocks the panel')
    if not client:draw().open then client:tick('p') end
    client:clickControl('player_action_heal')
    local current=assert(client:draw().pendingId)
    assert(current~=old)
    client:ack(true,'ok',old)
    assert(client:draw().pendingId==current,'late reply cleared a new command')
    client:ack()
end
local guest=fixture('client')(1280,720,{})
guest.api.IsPlayerHost=function() return false end
guest.now=120
guest:tick()
local state=guest.api.shared.osp
guest.api.client.ospIdentity(state.profileHost,state.players[1].profileChallenge,'p9')
state.players[1].profileReady=false
guest.now=1
guest:tick()
assert(#guest.identitySent==2 and guest.identitySent[2].args[4]=='p9','retry with saved identity')
guest:tick()
assert(#guest.identitySent==2,'identity retries remain throttled')
print('PASS repeated Quickload, state refresh, command throttling and late replies')
