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
for _,case in ipairs({{'pt','opacidade','background','appearance_opacity_value'},
    {'es','idioma','language','language_es'},{'en','collective actions','collective','collective_future_off'}}) do
    local w,state=search(case[1],case[2])
    check(state.controls.action_search_result_1,'find '..case[2])
    w:tick('enter');w:draw()
    check(w:draw().controls[case[4]],'reveal '..case[3])
    check(not w.api.OSP.SettingsSections.expanded(case[3]),'search leaves saved preference unchanged')
    w:clickControl('settings_section_'..case[3])
    check(not w:draw().controls[case[4]],'temporary expansion can be closed')
    check(#w.sent==0,'opening a section cannot change gameplay')
end
do
    local w=world(1024,768,{['savegame.mod.osp_beta.language']='en'})
    w.api.IsPlayerHost=function() return false end
    w:tick('p');w:clickControl('action_search_open')
    for key in ('collective'):gmatch('.') do w:tick(key) end
    check(not w:draw().controls.action_search_result_1,'host-only options stay out of delegated search')
end
print('PASS localized action search synonyms: '..checks..' assertions')
