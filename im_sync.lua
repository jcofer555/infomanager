--[[
    InfoManager: Settings > Sync settings.
    Share your settings (all, or the parts you pick) with another player who runs InfoManager:
      - Make a sync code: copy it to the clipboard, or save it as a file (sync_out.txt in
        config\addons\infomanager) to send as a file when it is too long for one Discord message.
      - The other player pastes it (or puts the file in as sync_in.txt), sees what is in it, picks
        what to take and clicks Import. Their files are backed up first (sync_backups\<time>), the
        addon reloads and the settings are applied before anything reads them. Undo puts the
        backup back.
    Nothing is sent by the game or a server: you pass the code yourself. A code is only read as
    data (C.ParseData), never run. Location keys, kill times, gil history, item reminders, window
    positions and per-character data are never in a code. Lists (friends, blacklist, to-do lists,
    timers, bindings, effects) are added to the other player's own, never replacing them.
]]--

local imgui = require('imgui')

return function(info, ctx)
local C = info.C
local M = {}

local PREFIX = 'IMSYNC1:'

-- What can be shared. keys = settings copied over (dotted paths), add = lists added to,
-- whole = the whole file. clean(e) strips what must not travel from each list entry.
local PARTS = {
    { id = 'layout', label = 'Tab layout (order, hidden tabs, combined tabs, order inside tabs)', file = 'window_settings.lua',
        keys = { 'tabOrder', 'hiddenTabs', 'tabGroups', 'sectionOrder', 'defaultGroups', 'tabLabels', 'startTab', 'tabsPerRow' } },
    { id = 'window', label = 'General, Checks, Aggro warning (with distances), Windows layers and grow direction, text sizes and theme', file = 'window_settings.lua',
        keys = { 'onTop', 'hideOverlays', 'aggroTint', 'off', 'aggroChoco', 'aggroHeight', 'aggroNames', 'aggroSound', 'aggroSight', 'aggroFacing', 'aggroDoors', 'layer', 'grow', 'textSize', 'barFree', 'theme', 'metricsDot', 'headerGil', 'battleTips' } },
    { id = 'bar', label = 'Show / Hide bar buttons', file = 'window_settings.lua', keys = { 'barCustom', 'barHide', 'barOrder', 'barAdd', 'barLabels', 'barTabs' } },
    { id = 'expbar', label = 'Exp Bar options (not where it is)', file = 'bar_settings.lua', keys = { 'hide', 'bg', 'own', 'colors', 'w', 'h', 'v' } },
    { id = 'panel', label = 'Items window panel rows', file = 'tally_items.lua', whole = true },
    { id = 'bags', label = 'Bags window options', file = 'panel_extras.lua',
        keys = { 'bags.on', 'bags.show', 'bags.t1', 'bags.t2', 'bags.c0', 'bags.c1', 'bags.c2', 'bags.free', 'bags.order' } },
    { id = 'gil', label = 'Gil session options and gil alerts', file = 'panel_extras.lua',
        keys = { 'gil.on', 'gil.perHour', 'gil.resetOnLoad', 'gilGoal.on', 'gilGoal.amount', 'gilGoal.chat', 'gilGoal.text', 'gilGoal.alert',
            'gilLow.on', 'gilLow.amount', 'gilLow.chat', 'gilLow.text', 'gilLow.alert' } },
    { id = 'remind', label = 'Reminder options (popup and dots, not the reminders themselves)', file = 'panel_extras.lua', keys = { 'remind.icons', 'remind.stay' } },
    { id = 'effects', label = 'Effects Reminders (added to theirs)', file = 'misc_settings.lua', add = { 'effects' },
        clean = function(e) e.tid = nil end }, -- tid = its timer's id on this computer
    { id = 'misc', label = 'Mouse & quick logout, TrueFont, TrueFPS, Outpost warps and Ding! options', file = 'misc_settings.lua',
        keys = { 'cursor', 'cursorDraw', 'quit', 'tfont', 'tfps', 'outpost', 'outpostFollow', 'dingOff' } },
    { id = 'clock', label = 'Clock look, and Highwind timer / share options (no kill times)', file = 'clock_settings.lua',
        keys = { 'clock', 'hwShare', 'hwWatchAuto', 'hwTimers' } },
    { id = 'ticks', label = 'HP/MP tick countdown options (not where it is)', file = 'ticks_settings.lua', keys = { 'on', 'always', 'label', 'bg', 'color', 'soon' } },
    { id = 'lowmp', label = 'Low MP alert options (not the name or where it is)', file = 'lowmp_settings.lua',
        keys = { 'on', 'low', 'ok', 'again', 'town', 'screen', 'chat', 'text', 'bg', 'color', 'alert' } },
    { id = 'loginwait', label = 'Login timer options (not where it is)', file = 'login_wait.lua', keys = { 'on', 'normal', 'secs', 'bg' } },
    { id = 'enm', label = 'ENM chat messages (Resets tab)', file = 'enm_settings.lua', whole = true },
    { id = 'binds', label = 'Bindings you made (added to theirs; built-in shortcuts go with General / Checks)', file = 'binds.lua', keys = { 'gap' }, add = { 'list' } },
    { id = 'timers', label = 'Timers you made (added to theirs; not Highwind ones)', file = 'timers.lua', add = { 'list' },
        keep = function(e) return e.auto == nil end,
        clean = function(e) e.ends, e.left, e.told, e.alerted = nil, nil, nil, nil end },
    { id = 'synth', label = 'Synthesis recipes (added to theirs) and Synthesis window options', file = 'synth.lua',
        keys = { 'win.have', 'win.ing', 'win.info' }, add = { 'list' } },
    { id = 'lists', label = 'To-Do lists (added to theirs)', file = 'lists.lua', add = { 'lists' } },
    { id = 'black', label = 'Blacklist names and notes (added to theirs) and its reply options', file = 'social.lua',
        keys = { 'blackReply', 'blackReplyText' }, add = { 'black' } },
    { id = 'friends', label = 'Friends names and notes (added to theirs; no location keys)', file = 'social.lua', add = { 'friends' },
        clean = function(e) for k in pairs(e) do if (k ~= 'name' and k ~= 'note') then e[k] = nil end end end },
}
local BYID = {}
for _, p in ipairs(PARTS) do BYID[p.id] = p end

local F = { pick = {}, code = nil, msg = nil, inText = { '' }, got = nil, take = {}, err = nil }
for _, p in ipairs(PARTS) do F.pick[p.id] = true end

local function Copy(t)
    if (type(t) ~= 'table') then return t end
    local o = {}
    for k, v in pairs(t) do o[k] = Copy(v) end
    return o
end
local function GetPath(t, path)
    for seg in path:gmatch('[^%.]+') do
        if (type(t) ~= 'table') then return nil end
        t = t[seg]
    end
    return t
end

-- ----- making a code -----
local function Build()
    local data = { v = 1, from = C.PlayerName and C.PlayerName() or nil, made = os.date('%Y-%m-%d %H:%M'), parts = {}, files = {} }
    local cache = {}
    for _, p in ipairs(PARTS) do
        if (F.pick[p.id]) then
            if (cache[p.file] == nil) then cache[p.file] = C.Load(p.file) or false end
            local cur = cache[p.file] or {}
            local out = data.files[p.file] or {}
            local any = false
            if (p.whole and cache[p.file] and next(cur) ~= nil) then
                out.whole = Copy(cur); any = true
            end
            for _, k in ipairs(p.keys or {}) do
                local v = GetPath(cur, k)
                if (v ~= nil) then out.keys = out.keys or {}; out.keys[k] = Copy(v); any = true end
            end
            for _, k in ipairs(p.add or {}) do
                local list = {}
                for _, e in ipairs(GetPath(cur, k) or {}) do
                    if (type(e) == 'table' and (p.keep == nil or p.keep(e))) then
                        local c = Copy(e)
                        if (p.clean) then p.clean(c) end
                        list[#list + 1] = c
                    end
                end
                if (#list > 0) then out.add = out.add or {}; out.add[k] = list; any = true end
            end
            -- A part with nothing set yet (never changed from the defaults) isn't sent.
            if (any) then
                data.files[p.file] = out
                data.parts[#data.parts + 1] = p.id
            end
        end
    end
    if (#data.parts == 0) then return nil, 'Nothing to share in what you ticked yet.' end
    return PREFIX .. C.B64Enc(C.SerializeData(data))
end

-- ----- reading a code -----
local function Read(text)
    text = ((type(text) == 'string') and text or ''):gsub('%s+', '')
    local at = text:find(PREFIX, 1, true)
    if (at == nil) then return nil, 'That isn\'t an InfoManager sync code (it starts with ' .. PREFIX .. ').' end
    local raw = C.B64Dec(text:sub(at + #PREFIX))
    local data, err = C.ParseData(raw)
    if (type(data) ~= 'table' or type(data.files) ~= 'table') then return nil, 'The code is damaged (' .. tostring(err or 'no settings in it') .. '). Ask for it again.' end
    return data
end

local lastImport = nil -- read once (importing and undoing both reload the addon); false = none
local function Backups()
    if (lastImport == nil) then
        local last = C.Load('sync_last.lua')
        lastImport = (type(last) == 'table' and type(last.stamp) == 'string') and last or false
    end
    return lastImport or nil
end

local function Reload() AshitaCore:GetChatManager():QueueCommand(1, '/addon reload infomanager') end

-- Takes the picked parts of a read code: back up the files, leave the import for the next load, reload.
local function Accept()
    local data = F.got
    if (data == nil) then return end
    local files = {}
    local want = { files = {}, from = data.from }
    for _, id in ipairs(data.parts or {}) do
        local p = BYID[id]
        if (p ~= nil and F.take[id] and type(data.files[p.file]) == 'table') then
            local src = data.files[p.file]
            local dst = want.files[p.file] or {}
            want.files[p.file] = dst
            if (p.whole and type(src.whole) == 'table') then dst.whole = src.whole end
            for _, k in ipairs(p.keys or {}) do
                if (src.keys and src.keys[k] ~= nil) then dst.keys = dst.keys or {}; dst.keys[k] = src.keys[k] end
            end
            for _, k in ipairs(p.add or {}) do
                if (src.add and type(src.add[k]) == 'table') then dst.add = dst.add or {}; dst.add[k] = src.add[k] end
            end
            files[p.file] = true
        end
    end
    if (next(want.files) == nil) then F.err = 'Tick at least one part to import.'; return end
    local stamp = os.date('%Y%m%d-%H%M%S')
    local dir = C.Path('sync_backups\\' .. stamp)
    ashita.fs.create_dir(C.Path('sync_backups'))
    ashita.fs.create_dir(dir)
    local list = {}
    for name in pairs(files) do
        list[#list + 1] = name
        C.CopyFile(C.Path(name), dir .. '\\' .. name)
    end
    C.Save('sync_last.lua', { stamp = stamp, files = list, from = data.from, at = os.date('%Y-%m-%d %H:%M') })
    local f = io.open(C.Path('sync_pending.lua'), 'wb')
    if (f == nil) then F.err = 'Could not write the import file.'; return end
    f:write('return ' .. C.SerializeData(want))
    f:close()
    F.got = nil
    ctx.say('Importing settings: the addon reloads now.')
    Reload()
end

local function Undo()
    local last = Backups()
    if (last == nil) then return end
    local f = io.open(C.Path('sync_pending.lua'), 'wb')
    if (f == nil) then return end
    f:write('return ' .. C.SerializeData({ restore = last.stamp, files = last.files }))
    f:close()
    os.remove(C.Path('sync_last.lua'))
    ctx.say('Putting back your settings from before the import: the addon reloads now.')
    Reload()
end

local function DrawShare()
    imgui.Text('Share my settings')
    imgui.TextDisabled('Pick what to share, make a code and send it to the other player (Discord, etc.).')
    if (imgui.SmallButton('All##syall')) then for _, p in ipairs(PARTS) do F.pick[p.id] = true end end
    imgui.SameLine()
    if (imgui.SmallButton('None##synone')) then for _, p in ipairs(PARTS) do F.pick[p.id] = false end end
    for _, p in ipairs(PARTS) do
        local v = { F.pick[p.id] == true }
        if (imgui.Checkbox(p.label .. '##syp' .. p.id, v)) then F.pick[p.id] = v[1]; F.code = nil end
    end
    if (imgui.Button('Make the code##symake')) then
        local ok, code, why = pcall(Build)
        if (not ok) then F.msg = 'Could not make it: ' .. tostring(code)
        elseif (code == nil) then F.msg = why or 'Tick at least one part.'
        else F.code = code; F.msg = nil end
    end
    if (F.msg) then imgui.TextDisabled(F.msg) end
    if (F.code) then
        imgui.SameLine()
        if (imgui.Button('Copy to clipboard##sycopy')) then pcall(imgui.SetClipboardText, F.code); F.msg = 'Copied. Paste it to the other player.' end
        imgui.SameLine()
        if (imgui.Button('Save as a file##sysave')) then
            local f = io.open(C.Path('sync_out.txt'), 'wb')
            if (f) then f:write(F.code); f:close(); F.msg = 'Saved as config\\addons\\infomanager\\sync_out.txt. Send that file; they save it as sync_in.txt in the same folder.' end
        end
        imgui.TextDisabled(string.format('The code is %d characters.%s', #F.code, (#F.code > 1900) and ' That is too long for one Discord message: send it as a file.' or ''))
    end
end

local function DrawReceive()
    imgui.Text('Use settings from another player')
    imgui.TextDisabled('Copy their code, or put their file in config\\addons\\infomanager as sync_in.txt.')
    if (imgui.Button('Read code from clipboard##syclip')) then
        local ok, txt = pcall(imgui.GetClipboardText)
        F.got, F.err = Read(ok and txt or '')
    end
    imgui.SameLine()
    if (imgui.Button('Read sync_in.txt##syfile')) then
        local f = io.open(C.Path('sync_in.txt'), 'rb')
        if (f == nil) then F.got, F.err = nil, 'sync_in.txt isn\'t in config\\addons\\infomanager.'
        else local t = f:read('*a'); f:close(); F.got, F.err = Read(t) end
    end
    if (F.got ~= nil) then F.take = F.take or {} end
    if (F.err) then C.Orange(F.err) end
    local data = F.got
    if (data ~= nil) then
        imgui.Text('From ' .. tostring(data.from or 'someone') .. (data.made and (', made ' .. tostring(data.made)) or '') .. '. Tick what to take:')
        for _, id in ipairs(data.parts or {}) do
            local p = BYID[id]
            if (p ~= nil) then
                if (F.take[id] == nil) then F.take[id] = true end
                local v = { F.take[id] == true }
                if (imgui.Checkbox(p.label .. '##syt' .. id, v)) then F.take[id] = v[1] end
            end
        end
        imgui.TextDisabled('Your files are backed up first, then the addon reloads with them. Lists are added to yours.')
        if (imgui.Button('Import these##syimport')) then imgui.OpenPopup('syconfirm') end
        imgui.SameLine()
        if (imgui.Button('Cancel##sycancel')) then F.got = nil end
        if (imgui.BeginPopup('syconfirm')) then
            imgui.Text('Import the ticked settings from ' .. tostring(data.from or 'this code') .. '?')
            imgui.TextDisabled('The addon reloads. Undo is here afterwards.')
            if (imgui.Button('Yes, import##syyes')) then imgui.CloseCurrentPopup(); Accept() end
            imgui.SameLine()
            if (imgui.Button('No##syno')) then imgui.CloseCurrentPopup() end
            imgui.EndPopup()
        end
    end
    local last = Backups()
    if (last ~= nil) then
        imgui.Spacing()
        imgui.TextDisabled('Last import: ' .. tostring(last.at or last.stamp) .. (last.from and (' from ' .. tostring(last.from)) or '') .. '.')
        imgui.SameLine()
        if (imgui.SmallButton('Undo it##syundo')) then imgui.OpenPopup('syundopop') end
        if (imgui.BeginPopup('syundopop')) then
            imgui.Text('Put back your settings from before that import?')
            imgui.TextDisabled('Changes you made since then to those settings are lost. The addon reloads.')
            if (imgui.Button('Yes, undo##syuy')) then imgui.CloseCurrentPopup(); Undo() end
            imgui.SameLine()
            if (imgui.Button('No##syun')) then imgui.CloseCurrentPopup() end
            imgui.EndPopup()
        end
    end
end

local function Draw()
    imgui.TextWrapped('Share your settings with another player who uses InfoManager. Nothing is sent by the game: you pass them a code (or a file) yourself. Location keys, kill times, gil history, your item reminders, window positions and character data are never in it.')
    imgui.Separator()
    DrawShare()
    imgui.Spacing()
    imgui.Separator()
    DrawReceive()
end

M.settings = { { name = 'Sync settings', draw = Draw } }
return M
end
