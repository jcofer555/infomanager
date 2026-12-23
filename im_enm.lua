-- InfoManager: Test Your Mite, Pulling the Strings and Pulling the Plug from their key items.
--   * Each needs a key item to enter: Astral Covenant (Test Your Mite), Shaft Gate Operating Dial
--     (Pulling the Strings), Censer of Acrimony (Pulling the Plug). Having it shows that one as
--     ready on the Resets tab.
--   * Test Your Mite: a Florid Stone (dropped in Pso'Xja) is traded to Ghebi Damomohe in Lower
--     Jeuno (I-7) for the Astral Covenant. Holding a Florid Stone without the key item shows a
--     reminder (once in chat each time you zone, and on the Resets tab).
--   * Done: the fight's boss being defeated ("... defeats the Pasuk." etc.) or the key item being
--     used up records it, like typing /testyourmite.
-- Key items are read from the server's key item list packets (0x055). Sources: HorizonXI wiki
-- pages for the three ENMs.
return function(info, ctx)
local imgui = require('imgui')
local C = info.C
local M = {}
-- Chat lines on/off (Resets tab, under the ENM key items): done = "... recorded as done", florid = Florid Stone reminder.
local S = C.Load('enm_settings.lua') or {}
if (S.chatDone == nil) then S.chatDone = true end
if (S.chatFlorid == nil) then S.chatFlorid = true end
local function Save() C.Save('enm_settings.lua', S) end

local ENMS = {
    { key = 'testyourmite', label = 'Test Your Mite', ki = 'Astral Covenant', boss = { 'Pasuk' },
      get = 'Trade a Florid Stone to Ghebi Damomohe in Lower Jeuno (I-7) (needs a Pso\'Xja pass).' },
    { key = 'pullingthestrings', label = 'Pulling the Strings', ki = 'Shaft Gate Operating Dial', boss = { 'Fantoccini' },
      get = 'Trade gil to Twinkbrix in Oldton Movalpolos (E-13).' },
    { key = 'pullingtheplug', label = 'Pulling the Plug', ki = 'Censer of Acrimony', boss = { 'Memory Receptacle' },
      get = 'Ask Venessa in Ru\'Lude Gardens (H-10) for the Spire of Vahzl.' },
}

-- Key item ids by name (looked up once from the game's own list).
local kiId = nil
local function KiIds()
    if (kiId ~= nil) then return kiId end
    kiId = {}
    local want = {}
    for _, e in ipairs(ENMS) do want[e.ki:lower()] = e end
    pcall(function()
        local rm = AshitaCore:GetResourceManager()
        for id = 1, 3500 do
            local n = rm:GetString('keyitems.names', id)
            if (type(n) == 'string' and want[n:lower()] ~= nil) then kiId[want[n:lower()].key] = id end
        end
    end)
    return kiId
end

-- Held key items, from 0x055 (each packet covers 512 ids: type * 512 + bit).
local held, known = {}, {}
local function Has(e)
    local id = KiIds()[e.key]
    if (id == nil) then return nil end
    if (not known[math.floor(id / 512)]) then return nil end
    return held[id] == true
end

local function Record(e, why)
    if (info.RecordReset ~= nil) then
        pcall(info.RecordReset, e.key, true)
        if (S.chatDone) then ctx.say(e.label .. ' recorded as done (' .. why .. ').') end
    end
end

local floridTold = false
local function FloridReminder()
    local tym = ENMS[1]
    if (Has(tym) ~= false) then return false end -- have it already (or not known yet)
    local it = C.ItemByName('Florid Stone')
    if (it == nil) then return false end
    local n = C.CountItem(it.Id)
    return (n or 0) > 0
end

M.packet_in = function(e)
    if (not info.settings.Tab('Resets')) then return end
    if (e.id == 0x055) then
        local data = e.data_modified or e.data
        local t = data:byte(0x84 + 1)
        if (t == nil) then return end
        local before = {}
        for _, en in ipairs(ENMS) do before[en.key] = Has(en) end
        for byte = 0, 63 do
            local v = data:byte(0x04 + byte + 1) or 0
            for b = 0, 7 do
                held[t * 512 + byte * 8 + b] = (bit.band(v, bit.lshift(1, b)) ~= 0) or nil
            end
        end
        known[t] = true
        -- A key item that was there and now isn't: it was used to enter the fight.
        for _, en in ipairs(ENMS) do
            if (before[en.key] == true and Has(en) == false) then Record(en, en.ki .. ' used') end
        end
    elseif (e.id == 0x00A) then
        floridTold = false
    end
end

local lastBoss = {}
M.text_in = function(e)
    if (not info.settings.Tab('Resets')) then return end
    local msg = e.message_modified or e.message
    if (type(msg) ~= 'string' or not msg:find('defeats the ', 1, true)) then return end
    local line = C.CleanText(msg)
    for _, en in ipairs(ENMS) do
        for _, b in ipairs(en.boss) do
            if (line:find('defeats the ' .. b, 1, true) and os.time() - (lastBoss[en.key] or 0) > 600) then
                lastBoss[en.key] = os.time()
                Record(en, b .. ' defeated')
            end
        end
    end
end

M.present = function()
    if (not info.settings.Tab('Resets')) then return end
    if (floridTold or not C.InGame() or os.clock() - (M.checkAt or -10) < 5) then return end
    M.checkAt = os.clock() -- check every 5 seconds
    if (FloridReminder()) then
        floridTold = true
        if (S.chatFlorid) then ctx.say('You have a Florid Stone: trade it to Ghebi Damomohe in Lower Jeuno (I-7) for the Astral Covenant (Test Your Mite).') end
    end
end

-- Resets tab: which of the three you can enter now.
function info.DrawEnmStatus()
    imgui.Spacing()
    imgui.Text('ENM key items:')
    for _, en in ipairs(ENMS) do
        imgui.SameLine()
        local h = Has(en)
        if (h == true) then C.Green(en.label .. ': ready')
        elseif (h == false) then imgui.TextDisabled(en.label .. ': no ' .. en.ki)
        else imgui.TextDisabled(en.label .. ': ?') end
        -- Click one to list it as available in the table above (e.g. after clearing it by mistake).
        local clicked = imgui.IsItemClicked ~= nil and imgui.IsItemClicked(0)
        C.Tip(((h == true) and ('You have the ' .. en.ki .. '.') or ('Needs the ' .. en.ki .. '. ' .. en.get)) ..
            (h == nil and '\n(Key items not read yet: they arrive after zoning.)' or '') ..
            '\nClick to list ' .. en.label .. ' as available in the table above.')
        if (clicked and info.ReadyReset ~= nil) then pcall(info.ReadyReset, en.key) end
    end
    if (FloridReminder()) then
        C.Orange('You have a Florid Stone: trade it to Ghebi Damomohe in Lower Jeuno (I-7) for the Astral Covenant.')
    end
    -- The chat message options (were Settings > ENM messages), right under the key items (user's ask).
    local v = { S.chatDone == true }
    if (imgui.Checkbox('Say "<ENM> recorded as done" in chat##enmcd', v)) then S.chatDone = v[1]; Save() end
    C.Tip('When a used-up key item records Test Your Mite, Pulling the Strings or Pulling the Plug on the Resets tab.\nIt is still recorded; this only turns the chat line off.')
    imgui.SameLine()
    v = { S.chatFlorid == true }
    if (imgui.Checkbox('Remind me in chat when I have a Florid Stone##enmcf', v)) then S.chatFlorid = v[1]; Save() end
    C.Tip('Once each time you zone, while you hold a Florid Stone without the Astral Covenant.\nThe Resets tab still shows the reminder.')
end

local function DrawSettings()
    imgui.Text('Chat messages')
    local v = { S.chatDone == true }
    if (imgui.Checkbox('Say "<ENM> recorded as done" in chat##enmcd', v)) then S.chatDone = v[1]; Save() end
    C.Tip('When a used-up key item records Test Your Mite, Pulling the Strings or Pulling the Plug on the Resets tab.\nIt is still recorded; this only turns the chat line off.')
    v = { S.chatFlorid == true }
    if (imgui.Checkbox('Remind me in chat when I have a Florid Stone##enmcf', v)) then S.chatFlorid = v[1]; Save() end
    C.Tip('Once each time you zone, while you hold a Florid Stone without the Astral Covenant.\nThe Resets tab still shows the reminder.')
    C.ResetButton('enm', function() S.chatDone, S.chatFlorid = true, true; Save() end)
end
M.settings = { { name = 'ENM messages', draw = DrawSettings } }

return M
end
