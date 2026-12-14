-- Copyright (C) 2026 Luiz-AVcruz
-- AGPL-3.0-or-later; see LICENSE and ADDITIONAL-PERMISSION.
local factory=assert(loadfile('tests/test_client.lua'))
setfenv(factory,setmetatable({arg={arg[1],'fixture'}},{__index=_G}))
local world=factory()
local checks=0
local function check(value,message) assert(value,message);checks=checks+1 end
local function search(language,query)
    local w=world(1920,1080,{['savegame.mod.osp_beta.language']=language})
    w:tick('p');w:clickControl('action_search_open')
    for key in query:gmatch('.[\128-\191]*') do w:tick(key==' ' and 'space' or key) end
    return w,w:draw()
end
for _,case in ipairs({
    {'en','invincible','god_mode'}, { 'pt','invencivel','god_mode'}, {'es','invencible','god_mode'},
    {'en','extinguish','clear_fire'}, {'pt','apagar fogo','clear_fire'}, {'es','apagar fuego','clear_fire'},
    {'pt','câmera lenta','time_scale'}, {'pt','histórico','activity_search'},
    {'en','flight','fly'}, {'pt','voar','fly'}, {'es','volar','fly'},
    {'en','find tool','tools_search'}, {'pt','buscar ferramenta','tools_search'}, {'es','buscar herramienta','tools_search'},
}) do
    local w,state=search(case[1],case[2])
    check(state.controls.action_search_result_1~=nil,'synonym finds action in '..case[1]..': '..case[2])
    check(not state.controls.action_search_result_2,'unique match for '..case[2])
    check(table.concat(w.texts,'|'):find(w.api.OSP.L(case[3])..' · ',1,true),'expected destination for '..case[2])
    check(#w.sent==0,'search sends no action')
end
do
    local w=world(1920,1080,{['savegame.mod.osp_beta.language']='pt'})
    w.api.OSP.Navigation.setVisible('players',false)
    w:tick('p');w:clickControl('action_search_open')
    for key in ('invencivel'):gmatch('.') do w:tick(key) end
    check(w:draw().controls.action_search_result_1==nil,'synonym respects hidden destination tabs')
end
print('PASS localized action search synonyms: '..checks..' assertions')
