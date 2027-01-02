-- InfoManager: shared helpers for the extra modules (im_*.lua). Loaded first; sets info.C.
return function(info, ctx)
local imgui = require('imgui')
local C = {}
info.C = C

function C.Mem() return AshitaCore:GetMemoryManager() end
function C.Res() return AshitaCore:GetResourceManager() end

-- ----- player -----
function C.PlayerName()
    local ok, n = pcall(function() return C.Mem():GetParty():GetMemberName(0) end)
    if (ok and n ~= nil and n ~= '') then return n end
    return nil
end
function C.InGame()
    local ok, r = pcall(function()
        local p = C.Mem():GetPlayer()
        return p:GetLoginStatus() == 2 and p:GetIsZoning() == 0
    end)
    return ok and r or false
end
-- main job id, main level, sub job id (0 = none), sub level
function C.Jobs()
    local ok, a, b, c, d = pcall(function()
        local p = C.Mem():GetPlayer()
        return p:GetMainJob(), p:GetMainJobLevel(), p:GetSubJob(), p:GetSubJobLevel()
    end)
    if (not ok) then return 0, 0, 0, 0 end
    return a or 0, b or 0, c or 0, d or 0
end
C.JOB = { 'WAR', 'MNK', 'WHM', 'BLM', 'RDM', 'THF', 'PLD', 'DRK', 'BST', 'BRD', 'RNG', 'SAM', 'NIN', 'DRG', 'SMN',
    'BLU', 'COR', 'PUP' } -- DNC, SCH, GEO and RUN don't exist on HorizonXI
function C.JobAbbr(id) return C.JOB[id] or '' end
function C.ZoneId()
    local ok, z = pcall(function() return C.Mem():GetParty():GetMemberZone(0) end)
    return ok and z or 0
end
function C.ZoneName(id)
    local ok, n = pcall(function() return C.Res():GetString('zones.names', id) end)
    return (ok and n) or ('Zone ' .. tostring(id))
end
function C.MyServerId()
    local ok, v = pcall(function() return C.Mem():GetParty():GetMemberServerId(0) end)
    return ok and v or 0
end
-- Server id of the character in a zone-in packet (0x00A). It arrives before that character's key item
-- lists (0x055), so modules use it to forget the last character's when another one logs in.
function C.ZoneInId(data)
    local a, b, c, d = data:byte(0x04 + 1, 0x04 + 4)
    if (d == nil) then return 0 end
    return a + b * 256 + c * 65536 + d * 16777216
end
function C.HasSpell(id)
    local ok, v = pcall(function() return C.Mem():GetPlayer():HasSpell(id) end)
    return ok and v or false
end
-- Town zones (no adventuring there): the nations, Jeuno, the outpost towns, Norg, Tavnazian
-- Safehold and the ships/airships.
C.TOWNS = {}
for _, z in ipairs({ 26, 48, 50, 53, 220, 221, 223, 224, 225, 226, 227, 230, 231, 232, 233, 234, 235, 236, 237, 238, 239,
    240, 241, 242, 243, 244, 245, 246, 247, 248, 249, 250, 252, 256, 257, 280, 284 }) do C.TOWNS[z] = true end
function C.InTown(z) return C.TOWNS[z or C.ZoneId()] == true end

-- ----- items -----
C.BAGS = {
    { id = 0, name = 'Inventory' }, { id = 1, name = 'Safe' }, { id = 2, name = 'Storage' },
    { id = 3, name = 'Temporary' }, { id = 4, name = 'Locker' }, { id = 5, name = 'Satchel' },
    { id = 6, name = 'Sack' }, { id = 7, name = 'Case' }, { id = 8, name = 'Wardrobe' },
    { id = 9, name = 'Safe 2' }, { id = 10, name = 'Wardrobe 2' }, { id = 11, name = 'Wardrobe 3' },
    { id = 12, name = 'Wardrobe 4' }, { id = 13, name = 'Wardrobe 5' }, { id = 14, name = 'Wardrobe 6' },
    { id = 15, name = 'Wardrobe 7' }, { id = 16, name = 'Wardrobe 8' },
}
function C.Item(id)
    local ok, it = pcall(function() return C.Res():GetItemById(id) end)
    if (ok) then return it end
    return nil
end
function C.ItemName(id)
    local it = C.Item(id)
    if (it ~= nil and it.Name ~= nil) then return it.Name[1] or ('Item #' .. id) end
    return 'Item #' .. tostring(id)
end
local nameCache = {}
function C.ItemByName(name)
    if (name == nil or name == '') then return nil end
    local key = name:lower()
    if (nameCache[key] ~= nil) then return nameCache[key] or nil end
    local ok, it = pcall(function() return C.Res():GetItemByName(name, 0) end)
    if (ok and it ~= nil and it.Id ~= nil and it.Id > 0) then nameCache[key] = it; return it end
    nameCache[key] = false
    return nil
end
-- Live count of an item on this character: total, { [bagName] = n }
function C.CountItem(id)
    local total, per = 0, {}
    pcall(function()
        local inv = C.Mem():GetInventory()
        for _, b in ipairs(C.BAGS) do
            for j = 0, inv:GetContainerCountMax(b.id) do
                local e = inv:GetContainerItem(b.id, j)
                if (e ~= nil and e.Id == id) then
                    local n = (e.Count ~= nil and e.Count > 0) and e.Count or 1
                    total = total + n
                    per[b.name] = (per[b.name] or 0) + n
                end
            end
        end
    end)
    return total, per
end
-- Buffs on you right now, as a set: { [buffId] = true }. 251 = Food.
function C.Buffs()
    local set = {}
    pcall(function()
        for _, b in pairs(C.Mem():GetPlayer():GetBuffs()) do
            if (b ~= nil and b >= 0 and b ~= 255) then set[b] = true end
        end
    end)
    return set
end
C.BUFF_FOOD = 251
C.BUFF_MOUNTED = 252 -- riding a chocobo
-- Seconds left on one of your status effects (nil = you don't have it, -1 = never wears off).
-- Status timers count from the game's own UTC clock (the same way XIUI reads them).
local utcStruct = nil
local function GameUtc()
    if (utcStruct == nil) then
        utcStruct = 0
        pcall(function()
            local p = ashita.memory.find('FFXiMain.dll', 0, '8B0D????????8B410C8B49108D04808D04808D04808D04C1C3', 2, 0)
            if (p ~= nil and p ~= 0) then
                local a = ashita.memory.read_uint32(p)
                if (a ~= nil and a ~= 0) then utcStruct = ashita.memory.read_uint32(a) or 0 end
            end
        end)
    end
    if (utcStruct == 0) then return nil end
    local ok, v = pcall(ashita.memory.read_uint32, utcStruct + 0x0C)
    return ok and v or nil
end
function C.BuffSeconds(id)
    local left = nil
    pcall(function()
        local pl = C.Mem():GetPlayer()
        local buffs, timers = pl:GetBuffs(), pl:GetStatusTimers()
        for i, b in pairs(buffs) do -- buffs and timers share the same keys
            if (b == id) then
                local raw = timers[i]
                if (raw == nil) then return end
                if (raw == 0x7FFFFFFF) then left = -1; return end
                local stamp = GameUtc()
                if (stamp == nil) then left = -1; return end
                local r = raw - ((stamp - 0x3C307D70) * 60)
                while (r < -2147483648) do r = r + 0x100000000 end
                left = math.max(r, 0) / 60
                return
            end
        end
    end)
    return left
end
-- used, max for a bag (max 0 = not available)
function C.BagUsage(bagId)
    local used, max = 0, 0
    pcall(function()
        local inv = C.Mem():GetInventory()
        max = inv:GetContainerCountMax(bagId) or 0
        -- Slot 0 is the gil slot in the inventory; the game counts 1..max as usable.
        for j = 1, max do
            local e = inv:GetContainerItem(bagId, j)
            if (e ~= nil and e.Id ~= 0 and e.Id ~= 65535) then used = used + 1 end
        end
    end)
    return used, max
end
-- Item id equipped in a slot (0 main, 1 sub, 2 range, 3 ammo, ...), or 0.
function C.Equipped(slot)
    local ok, id = pcall(function()
        local inv = C.Mem():GetInventory()
        local eq = inv:GetEquippedItem(slot)
        if (eq == nil or eq.Index == 0) then return 0 end
        local idx = bit.band(eq.Index, 0xFF)
        local cont = bit.rshift(bit.band(eq.Index, 0xFF00), 8)
        local it = inv:GetContainerItem(cont, idx)
        return (it and it.Id) or 0
    end)
    return (ok and id) or 0
end
function C.Gil()
    local ok, g = pcall(function()
        local e = C.Mem():GetInventory():GetContainerItem(0, 0)
        return e and e.Count or 0
    end)
    return (ok and g) or 0
end

-- Saved bag contents of every character (from the Items tab files): { [char] = { [itemId] = count } }.
local ownCache, ownAt = nil, -999
function C.OwnedAll()
    if (ownCache ~= nil and os.clock() - ownAt < 30) then return ownCache end
    ownCache, ownAt = {}, os.clock()
    local dir = ctx.dir .. '\\items\\'
    local f = io.open(dir .. 'characters.txt', 'r')
    if (f == nil) then return ownCache end
    local names = {}
    for line in f:lines() do if (line ~= '') then names[#names + 1] = line end end
    f:close()
    for _, n in ipairs(names) do
        local t = {}
        local g = io.open(dir .. n .. '.txt', 'r')
        if (g ~= nil) then
            for line in g:lines() do
                local _, id, cnt = line:match('^([^\t]*)\t(%d+)\t(%d+)\t')
                if (id ~= nil) then t[tonumber(id)] = (t[tonumber(id)] or 0) + tonumber(cnt) end
            end
            g:close()
        end
        ownCache[n] = t
    end
    return ownCache
end
-- "You: 3   Alt: 1" style text for an item id (live count for this character), or nil.
function C.OwnedText(id)
    if (id == nil) then return nil end
    local me = C.PlayerName()
    local parts = {}
    local mine = C.CountItem(id)
    if (mine > 0) then parts[#parts + 1] = 'You: ' .. mine end
    for n, t in pairs(C.OwnedAll()) do
        if (n ~= me and (t[id] or 0) > 0) then parts[#parts + 1] = n .. ': ' .. t[id] end
    end
    if (#parts == 0) then return nil end
    table.sort(parts)
    return table.concat(parts, '   ')
end

-- ----- files -----
local LUA_WORDS = {}
for w in ('and break do else elseif end false for function goto if in local nil not or repeat return then true until while'):gmatch('%a+') do LUA_WORDS[w] = true end
local function ser(v, ind)
    ind = ind or ''
    local t = type(v)
    if (t == 'string') then return string.format('%q', v) end
    if (t == 'number') then
        if (v ~= v or v == math.huge or v == -math.huge) then return '0' end -- nan / inf would break the file
        return tostring(v)
    end
    if (t == 'boolean') then return tostring(v) end
    if (t ~= 'table') then return 'nil' end
    local keys = {}
    for k in pairs(v) do keys[#keys + 1] = k end
    table.sort(keys, function(a, b)
        if (type(a) == type(b)) then return a < b end
        return type(a) == 'number'
    end)
    local out = { '{\n' }
    local ni = ind .. '    '
    for _, k in ipairs(keys) do
        local ks = (type(k) == 'string' and k:match('^[%a_][%w_]*$') and not LUA_WORDS[k]) and k or ('[' .. ser(k) .. ']')
        out[#out + 1] = ni .. ks .. ' = ' .. ser(v[k], ni) .. ',\n'
    end
    out[#out + 1] = ind .. '}'
    return table.concat(out)
end
function C.Path(name) return ctx.dir .. '\\' .. name end
-- Loads a settings file. If it is missing or broken (a save cut short, a file locked by another
-- program), the last good copy (.bak) or the unfinished new one (.tmp) is used instead, so a bad
-- moment never starts you over with empty settings.
function C.Load(name)
    local p = C.Path(name)
    for _, path in ipairs({ p, p .. '.bak', p .. '.tmp' }) do
        local f = loadfile(path)
        if (f ~= nil) then
            local ok, t = pcall(f)
            if (ok and type(t) == 'table') then return t end
        end
    end
    return nil
end
-- Puts a finished new file in place of p. Keeps the previous file as .bak until then.
local function Swap(p, tmp)
    os.remove(p .. '.bak')
    os.rename(p, p .. '.bak')
    if (os.rename(tmp, p) == nil) then
        os.rename(p .. '.bak', p) -- could not swap: keep the old file
        return false
    end
    return true
end
function C.Save(name, t)
    ashita.fs.create_dir(ctx.dir)
    local p = C.Path(name)
    local f = io.open(p .. '.tmp', 'w')
    if (f == nil) then return false end
    f:write('return ' .. ser(t) .. '\n')
    f:close()
    return Swap(p, p .. '.tmp')
end
-- Saves a big history file ({ [character] = { rows = {...}, ... } }) a little each frame: written
-- in one go, thousands of rows froze the game for a moment every time. Start(t) begins, Step() goes
-- on (call it every frame while Busy()): true when the file is in place, false when it failed.
function C.RowSaver(name)
    local S, PER_STEP = {}, 250
    local job = nil
    function S.Busy() return job ~= nil end
    function S.Cancel()
        if (job == nil) then return end
        pcall(function() job.f:close() end)
        os.remove(job.tmp)
        job = nil
    end
    function S.Start(t)
        S.Cancel()
        ashita.fs.create_dir(ctx.dir)
        local tmp = C.Path(name) .. '.part'
        local f = io.open(tmp, 'w')
        if (f == nil) then return false end
        job = { f = f, tmp = tmp, boxes = {}, b = 1, i = 0 }
        for char, box in pairs(t) do
            -- The row list is copied (not the rows): new rows push old ones out while this runs.
            local b = { head = '    [' .. ser(char) .. '] = {\n', rows = {} }
            for k, v in pairs(box) do
                if (k ~= 'rows') then b.head = b.head .. '        [' .. ser(k) .. '] = ' .. ser(v, '        ') .. ',\n' end
            end
            for i, r in ipairs(box.rows or {}) do b.rows[i] = r end
            job.boxes[#job.boxes + 1] = b
        end
        f:write('return {\n')
        return true
    end
    function S.Step()
        if (job == nil) then return true end
        local box = job.boxes[job.b]
        if (box == nil) then
            local ok = job.f:write('}\n')
            local closed = job.f:close()
            local tmp = job.tmp
            job = nil
            if (not ok or not closed) then os.remove(tmp); return false end
            return Swap(C.Path(name), tmp)
        end
        local out = {}
        if (job.i == 0) then out[1] = box.head .. '        rows = {\n' end
        local last = math.min(job.i + PER_STEP, #box.rows)
        for i = job.i + 1, last do out[#out + 1] = '            [' .. i .. '] = ' .. ser(box.rows[i], '            ') .. ',\n' end
        job.i = last
        if (last >= #box.rows) then
            out[#out + 1] = '        },\n    },\n'
            job.b, job.i = job.b + 1, 0
        end
        if (not job.f:write(table.concat(out))) then S.Cancel(); return false end
        return nil
    end
    return S
end
-- Wiki data files (rebuilt weekly from the HorizonXI wiki). With "Keep my wiki data as it is"
-- (Settings > General) they load from frozen copies in the config folder, so neither
-- the download button nor an addon update changes what you see.
C.WIKI_FILES = { 'guides_data.lua', 'log_guides.lua', 'battles_data.lua', 'sc_data.lua', 'aggro_mobs.lua', 'synth_data.lua' }
function C.AddonDir()
    if (addon ~= nil and type(addon.path) == 'string' and ashita.fs.exists(addon.path .. 'infomanager.lua')) then return addon.path end
    return AshitaCore:GetInstallPath() .. 'addons\\infomanager\\'
end
function C.WikiFrozen() return (info.windowSettings or {}).wikiFrozen == true end
function C.Frozen(name)
    if (not C.WikiFrozen()) then return nil end
    local p = C.Path('data_frozen\\' .. name)
    return ashita.fs.exists(p) and p or nil
end
-- Copies the current wiki data files into config\addons\infomanager\data_frozen (true, count).
function C.FreezeWiki()
    pcall(ashita.fs.create_dir, ctx.dir)
    pcall(ashita.fs.create_dir, C.Path('data_frozen'))
    local n = 0
    for _, f in ipairs(C.WIKI_FILES) do
        local src = io.open(C.AddonDir() .. f, 'rb')
        if (src ~= nil) then
            local data = src:read('*a'); src:close()
            local dst = io.open(C.Path('data_frozen\\' .. f), 'wb')
            if (dst ~= nil) then dst:write(data); dst:close(); n = n + 1 end
        end
    end
    return n
end
function C.UnfreezeWiki()
    for _, f in ipairs(C.WIKI_FILES) do os.remove(C.Path('data_frozen\\' .. f)) end
end

function C.LoadData(name)
    local paths = {}
    local fz = C.Frozen(name)
    if (fz ~= nil) then paths[#paths + 1] = fz end
    if (addon ~= nil and type(addon.path) == 'string') then paths[#paths + 1] = addon.path .. name end
    paths[#paths + 1] = AshitaCore:GetInstallPath() .. 'addons\\infomanager\\' .. name
    for _, p in ipairs(paths) do
        local f = loadfile(p)
        if (f ~= nil) then
            local ok, t = pcall(f)
            if (ok and type(t) == 'table') then return t end
        end
    end
    return nil
end

-- ----- chat -----
function C.Queue(cmd)
    if (info.NoteCommand ~= nil) then pcall(info.NoteCommand, cmd) end
    pcall(function() AshitaCore:GetChatManager():QueueCommand(1, cmd) end)
end
-- Strips FFXI colour / auto-translate control bytes from a chat line.
function C.CleanText(s)
    if (s == nil) then return '' end
    s = s:gsub('\30.', ''):gsub('\31.', ''):gsub('\127\49', ''):gsub('\239[\39\40]', ''):gsub('[%z\1-\8\11\12\14-\31]', '')
    return s
end

-- ----- ui -----
-- Our module windows: selected theme colors, and kept in front when Always on top is on.
local themeStack = {}
function C.Begin(name, open, flags)
    themeStack[#themeStack + 1] = info.theme.Push()
    pcall(info.KeepOnTop)
    -- (Not the centered Log out? / Shut down? box: it stays where it is put.)
    local snapKey = (not tostring(name):find('##imquit', 1, true)) and ('infomanager:' .. tostring(name)) or nil
    if (snapKey) then pcall(info.snap.Before, snapKey) end
    local r
    if (flags ~= nil) then r = imgui.Begin(name, open, flags) else r = imgui.Begin(name, open) end
    if (r and snapKey) then pcall(info.snap.After, snapKey) end
    pcall(info.NoteFocus)
    return r
end
function C.End()
    imgui.End()
    info.theme.Pop(table.remove(themeStack))
end

-- Help tooltips can be turned off in Settings (General > Help tooltips). Every
-- imgui.SetTooltip in the addon goes through this; item tooltips (BeginTooltip) and C.DataTip don't.
if (C.DataTip == nil) then
    local rawTip = imgui.SetTooltip
    -- The game's imgui reads % in a tooltip as a format code, which shows garbage: write it as %%.
    -- (Text that already has %% stays as it is.)
    C.DataTip = function(s, ...)
        if (type(s) == 'string' and select('#', ...) == 0) then s = s:gsub('%%%%', '%%'):gsub('%%', '%%%%') end
        return rawTip(s, ...)
    end
    imgui.SetTooltip = function(...)
        if (info.settings ~= nil and info.settings.On ~= nil and info.settings.On('tips') == false) then return end
        return C.DataTip(...)
    end
    -- The same for wrapped text (wiki pages have plenty of % in them).
    imgui.TextWrapped = function(s)
        imgui.PushTextWrapPos(0)
        imgui.TextUnformatted(tostring(s))
        imgui.PopTextWrapPos()
    end
end
-- Width of a piece of text in pixels (for lining up columns across several tables).
function C.TextW(t)
    local ok, w = pcall(imgui.CalcTextSize, tostring(t or ''))
    if (not ok) then return 50 end
    if (type(w) == 'table') then w = w.x or w[1] end
    return tonumber(w) or 50
end
-- ----- text size of each window (user's ask) -----
-- Every window has its own text size, set on Settings > Show / Hide bar and saved in
-- window_settings.lua as textSize[key] (the keys of C.LAYER_WINDOWS). C.TextBegin(key) goes before a
-- window's Begin and C.TextEnd() after its End. info.textScale is the size being drawn with right now;
-- info.Px(n) sizes a fixed width or column spot (n pixels at normal size) to it.
-- C.textFallback[key]() gives the size from an older setting when none was picked here yet.
C.textFallback = {}
for _, k in ipairs({ 'gilwin', 'itemswin', 'coolwin' }) do -- these three used to share the Items panel's "Panel text size"
    C.textFallback[k] = function() return info.tallycfg.Settings().size end
end
function C.TextScale(key)
    local ws = info.windowSettings or {}
    local v = type(ws.textSize) == 'table' and tonumber(ws.textSize[key]) or nil
    if (v == nil and C.textFallback[key] ~= nil) then
        local ok, f = pcall(C.textFallback[key])
        v = ok and tonumber(f) or nil
    end
    return math.max(0.5, math.min(3, v or 1))
end
function C.SetTextScale(key, v)
    local ws = info.windowSettings or {}
    info.windowSettings = ws
    if (type(ws.textSize) ~= 'table') then ws.textSize = {} end
    ws.textSize[key] = math.max(0.5, math.min(3, tonumber(v) or 1))
    info.SaveWindowSettings()
    if (key == 'lvlbar' and info.BarFit ~= nil) then info.BarFit() end -- the Exp Bar grows with its text
end
local textStack = {}
function C.TextBegin(key)
    local s = C.TextScale(key)
    local e = { old = info.textScale or 1 }
    textStack[#textStack + 1] = e
    if (math.abs(s - 1) < 0.005) then info.textScale = 1; return end
    local okF, font = pcall(imgui.GetFont)
    if (not okF or font == nil) then return end
    -- Newer Ashita: PushFont takes the size to draw at. Older: the font itself is scaled for the time being.
    local okB, base = pcall(function() return imgui.GetStyle().FontSizeBase end)
    if (okB and type(base) == 'number' and base > 0) then
        e.pushed = pcall(imgui.PushFont, font, base * s)
    else
        local okS, was = pcall(function() return font.Scale end)
        if (okS and type(was) == 'number' and pcall(function() font.Scale = was * s end)) then
            e.font, e.was = font, was
            e.pushed = pcall(imgui.PushFont, font)
        end
    end
    info.textScale = e.pushed and s or 1
end
function C.TextEnd()
    local e = table.remove(textStack)
    if (e == nil) then return end
    if (e.font ~= nil) then pcall(function() e.font.Scale = e.was end) end
    if (e.pushed) then imgui.PopFont() end
    info.textScale = e.old
end
-- Start of every frame: forget anything a window that stopped on an error left behind.
function C.TextFrame() textStack = {}; info.textScale = 1 end
-- The slider for one window's text size.
function C.TextSlider(key, label)
    local v = { C.TextScale(key) }
    imgui.SetNextItemWidth(info.Px(220))
    if (imgui.SliderFloat(label .. '##txsz' .. key, v, 0.6, 2.5, '%.2f')) then C.SetTextScale(key, v[1]) end
end

-- ----- the row under the mouse lights up (user's ask) -----
-- Tables listed here light up the whole row under the mouse. It goes by mouse position, not by a
-- full-width Selectable, so tooltips, buttons and checkboxes in the row keep working, and every table
-- lights up on its own. A row's height is known once it is drawn, so it is colored right before the
-- next row starts. The table's own spot comes from the frame before.
C.HOVER_TABLES = {
    ['combat'] = true, ['magic'] = true, ['crafts'] = true,                                        -- Skills
    ['status'] = true, ['checkparam'] = true, ['resist'] = true, ['##combatlast'] = true, ['##combatsess'] = true, -- Status
    ['jobs'] = true, ['##trials'] = true, ['##expcamps'] = true, ['##scrows'] = true, ['##scmake'] = true,
    ['##vtdays'] = true, ['##vtguild'] = true, ['##vtair'] = true, ['##wxtbl'] = true, ['##hwtbl'] = true, -- Vana Time, Weather
    ['##gilhist'] = true, ['##exphist'] = true, ['##itemhist'] = true, ['##chathist'] = true,       -- History
    ['##cblog'] = true, ['##abhist'] = true, ['##ptpeople'] = true, ['##ptevents'] = true,
    -- Currencies, Quests, Missions and Battlefields add theirs with C.HoverTable(id).
}
function C.HoverTable(id) C.HOVER_TABLES[id] = true; return id end
-- While Metrics draws, all its tables of numbers light up (the ones that only lay out settings have no
-- table flags and don't). C.HoverAll(name) before it draws, C.HoverAll(nil) after. Metrics uses some table
-- names more than once, so there each table is known by its name and how many times it came up.
local hoverAll, hoverSeen = nil, {}
function C.HoverAll(name) hoverAll, hoverSeen = name, {} end
-- Tables with a header row: their columns can be resized by dragging the lines between them (user's ask).
C.HEADER_TABLES = {}
for _, id in ipairs({ 'combat', 'magic', 'crafts', 'jobs', 'warps', 'outposts', 'resets', 'famep', 'kiquests',
    '##loglist2quests', '##loglist2missions', '##kilist', 'cur3', '##bindtbl', '##optbl', '##scrows', '##scmake', '##frtbl', '##bltbl',
    '##frbltbl', '##vtdays', '##vtguild', '##vtair', '##wxtbl', '##hwtbl', '##timers', '##trials' }) do C.HEADER_TABLES[id] = true end
for i = 1, 20 do C.HEADER_TABLES['##haapt' .. i] = true; C.HoverTable('##haapt' .. i) end -- one per section
local HOVER_COLOR = { 0.5, 0.65, 0.9, 0.30 }
local function XY(fn)
    local ok, x, y = pcall(fn)
    if (not ok) then return nil end
    if (type(x) == 'table') then x, y = x.x or x[1], x.y or x[2] end
    return tonumber(x), tonumber(y)
end
if (C.rawBeginTable == nil) then
    C.rawBeginTable = imgui.BeginTable
    local rawEnd, rawRow, rawCol, rawNext, rawHead = imgui.EndTable, imgui.TableNextRow, imgui.TableSetColumnIndex, imgui.TableNextColumn, imgui.TableHeadersRow
    local rects = {} -- [table id] = { x0, y0, x1, y1 } where it was last frame
    local stack = {} -- tables being drawn, innermost last (false = one that doesn't light up)
    -- The lowest point drawn so far in the row the mouse may be in.
    local function Track(t)
        if (t.top == nil or t.my < t.top) then return end
        local _, b = XY(imgui.GetItemRectMax)
        if (b ~= nil and b > t.bot) then t.bot = b end
    end
    local function RowDone(t)
        if (t.top == nil) then return end
        Track(t)
        if (t.my >= t.top and t.my < t.bot + t.pad) then
            local okH, over = pcall(imgui.IsWindowHovered)
            if (okH and over) then pcall(function() imgui.TableSetBgColor(ImGuiTableBgTarget_RowBg1 or 2, imgui.GetColorU32(HOVER_COLOR)) end) end
        end
        t.top = nil
    end
    -- Just moved into a cell: the first one of a row tells where the row starts.
    local function CellStart(t)
        if (not t.row or t.top ~= nil) then return end
        local _, y = XY(imgui.GetCursorScreenPos)
        if (y ~= nil) then t.top, t.bot = y - t.pad, y + t.line end
        t.row = false
    end
    -- A column with a set width is never narrower than its header name (user's ask), with room for the sort mark.
    local rawSetup = imgui.TableSetupColumn
    imgui.TableSetupColumn = function(label, flags, width, ...)
        if (flags == nil) then return rawSetup(label) end
        if (width == nil) then return rawSetup(label, flags) end
        if (type(width) == 'number' and width > 0 and type(label) == 'string' and bit.band(flags, ImGuiTableColumnFlags_WidthStretch or 8) == 0) then
            width = math.max(width, C.TextW(label:gsub('##.*$', '') .. ' v'))
        end
        return rawSetup(label, flags, width, ...)
    end
    imgui.BeginTable = function(id, cols, flags, ...)
        if (C.HEADER_TABLES[id]) then flags = bit.bor(flags or 0, ImGuiTableFlags_Resizable or 1) end
        local r
        if (flags == nil) then r = C.rawBeginTable(id, cols) else r = C.rawBeginTable(id, cols, flags, ...) end
        if (not r) then return r end
        local t = false
        local lit = C.HOVER_TABLES[id]
        if (hoverAll ~= nil) then
            lit = type(flags) == 'number' and flags ~= 0
            hoverSeen[id] = (hoverSeen[id] or 0) + 1
            id = hoverAll .. '|' .. tostring(id) .. '|' .. hoverSeen[id]
        end
        if (lit) then
            t = { id = id, cols = tonumber(cols) or 1 }
            local rc = rects[id]
            local mx, my = XY(imgui.GetMousePos)
            if (rc ~= nil and mx ~= nil and mx >= rc[1] and mx < rc[3] and my >= rc[2] and my < rc[4]) then
                t.hot, t.my, t.pad, t.line = true, my, 2, 14
                pcall(function() t.pad = tonumber(imgui.GetStyle().CellPadding.y) or 2 end)
                pcall(function() t.line = tonumber(imgui.GetTextLineHeight()) or 14 end)
            end
        end
        if (#stack > 40) then stack = {} end -- left over from tables cut short by an error
        stack[#stack + 1] = t
        return r
    end
    imgui.TableNextRow = function(flags, ...)
        local t = stack[#stack]
        if (t and t.hot) then
            RowDone(t)
            t.any = true
            t.row = not (type(flags) == 'number' and flags % 2 == 1) -- 1 = a header row
        end
        if (flags == nil) then return rawRow() end
        return rawRow(flags, ...)
    end
    imgui.TableHeadersRow = function()
        local t = stack[#stack]
        if (t and t.hot) then RowDone(t); t.any, t.row = true, false end
        return rawHead()
    end
    imgui.TableSetColumnIndex = function(i)
        local t = stack[#stack]
        if (not t or not t.hot) then return rawCol(i) end
        Track(t)
        local r = rawCol(i)
        CellStart(t)
        return r
    end
    imgui.TableNextColumn = function()
        local t = stack[#stack]
        if (not t or not t.hot) then return rawNext() end
        -- After the last column it starts a new row by itself.
        local okC, c = pcall(imgui.TableGetColumnIndex)
        -- (So does the very first one, in a table that never calls TableNextRow.)
        if (not t.any or (okC and type(c) == 'number' and c >= t.cols - 1)) then RowDone(t); t.any, t.row = true, true else Track(t) end
        local r = rawNext()
        CellStart(t)
        return r
    end
    imgui.EndTable = function()
        local t = table.remove(stack)
        if (t and t.hot) then RowDone(t) end
        rawEnd()
        if (t) then
            local x0, y0 = XY(imgui.GetItemRectMin)
            local x1, y1 = XY(imgui.GetItemRectMax)
            rects[t.id] = (x0 ~= nil and x1 ~= nil) and { x0, y0, x1, y1 } or nil
        end
    end
end
-- The same for a line that isn't in a table: call right before drawing it. h = its height (a line of text by default).
-- Returns true when the mouse is on it.
function C.HoverLine(h)
    local on = false
    pcall(function()
        if (not imgui.IsWindowHovered()) then return end
        local mx, my = XY(imgui.GetMousePos)
        local x, y = XY(imgui.GetCursorScreenPos)
        local w = XY(imgui.GetContentRegionAvail)
        h = h or imgui.GetTextLineHeight()
        if (mx >= x - 4 and mx < x + w and my >= y - 2 and my < y + h + 2) then
            on = true
            imgui.GetWindowDrawList():AddRectFilled({ x - 4, y - 2 }, { x + w, y + h + 2 }, imgui.GetColorU32(HOVER_COLOR), 0)
        end
    end)
    return on
end

-- Every number in the addon (user's ask): - and + buttons on the sides step it, drag the middle to
-- change it, click it to type one (Enter or clicking elsewhere sets it). A slider stays inside its
-- range; tmax (optional) lets - / + and typing go higher than the slider does. Number boxes without a
-- range (InputInt / InputFloat) and Metrics' drag boxes (DragInt / DragFloat) work the same way.
if (C.rawSliderInt == nil) then
    C.rawSliderInt, C.rawSliderFloat = imgui.SliderInt, imgui.SliderFloat
    C.rawInputInt, C.rawInputFloat = imgui.InputInt, imgui.InputFloat
    C.rawDragInt, C.rawDragFloat = imgui.DragInt, imgui.DragFloat
    local press, typing = {}, {} -- by label: a mouse press on the slider / the number being typed
    local function Active() local ok, a = pcall(imgui.IsItemActive); return ok and a == true end
    -- The slider itself. A press that doesn't move is a click: the value stays and typing starts.
    -- grid (numbers without a range): every 8 pixels dragged is one step of this size.
    local function Slide(raw, isFloat, label, v, vmin, vmax, fmt, flags, grid)
        local e = typing[label]
        if (e ~= nil and os.clock() - e.at > 1) then typing[label], e = nil, nil end -- its window was closed
        if (e ~= nil) then
            if (e.frames == 0) then pcall(imgui.SetKeyboardFocusHere) end
            e.frames, e.at = e.frames + 1, os.clock()
            local sel = ImGuiInputTextFlags_AutoSelectAll or 4096
            local ch
            if (isFloat) then ch = C.rawInputFloat('##t', e.v, 0, 0, fmt or '%.2f', sel)
            else ch = C.rawInputInt('##t', e.v, 0, 0, sel) end
            if (ch) then e.edited = true end
            if (Active()) then e.was = true; return false end
            if (not e.was and e.frames < 10) then return false end -- not focused yet
            typing[label] = nil
            local n = tonumber(e.v[1])
            if (not e.edited or n == nil or n == v[1]) then return false end
            v[1] = isFloat and n or math.floor(n)
            return true
        end
        local before = v[1]
        local moved
        if (grid ~= nil) then moved = raw('##s', v, 1, 0, 0, fmt or (isFloat and '%.2f' or '%d'))
        elseif (fmt == nil) then moved = raw('##s', v, vmin, vmax)
        elseif (flags == nil) then moved = raw('##s', v, vmin, vmax, fmt)
        else moved = raw('##s', v, vmin, vmax, fmt, flags) end
        local p = press[label]
        if (p ~= nil and os.clock() - p.at > 1) then press[label], p = nil, nil end
        if (Active()) then
            if (p == nil) then
                -- Ctrl+click is ImGui's own typing; leave that alone.
                local okC, ctrl = pcall(function() return imgui.GetIO().KeyCtrl end)
                p = { drag = okC and ctrl == true, x0 = XY(imgui.GetMousePos), v0 = before }
                p.own = p.drag
                press[label] = p
            end
            p.at = os.clock()
            if (not p.drag) then
                local okD, d = pcall(imgui.IsMouseDragging, 0, 3)
                if (not okD or d) then p.drag = true else v[1] = before; return false end
            end
            if (grid ~= nil and not p.own) then
                local mx = XY(imgui.GetMousePos)
                v[1] = before
                if (mx ~= nil and p.x0 ~= nil) then v[1] = p.v0 + math.floor((mx - p.x0) / 8 + 0.5) * grid end
                return v[1] ~= before
            end
        elseif (p ~= nil) then
            press[label] = nil
            if (grid ~= nil and not p.own) then v[1] = before; moved = false end
            if (not p.drag) then
                v[1] = before
                typing[label] = { v = { before }, frames = 0, at = os.clock() }
                return false
            end
        end
        return moved
    end
    local function Wrap(raw, isFloat)
        return function(label, v, vmin, vmax, fmt, flags, tmax, grid)
            label = tostring(label or '')
            local shown = label:gsub('##.*$', '')
            local step
            if (grid ~= nil) then step = grid
            elseif (isFloat) then
                local dec = tonumber((type(fmt) == 'string' and fmt or '%.2f'):match('%.(%d)f')) or 2
                step = (dec <= 1) and 0.1 or 0.05
            else
                step = (((tonumber(vmax) or 0) - (tonumber(vmin) or 0)) > 200) and 10 or 1
            end
            local okW, w = pcall(imgui.CalcItemWidth)
            if (not okW or type(w) ~= 'number') then w = 200 end
            local okH, bh = pcall(imgui.GetFrameHeight)
            if (not okH or type(bh) ~= 'number') then bh = 20 end
            local changed = false
            imgui.PushID(label)
            if (imgui.Button('-', { bh, bh })) then v[1] = math.floor(((tonumber(v[1]) or 0) - step) * 1000 + 0.5) / 1000; changed = true end
            imgui.SameLine(0, 2)
            imgui.SetNextItemWidth(math.max(40, w - 2 * (bh + 2)))
            if (Slide(raw, isFloat, label, v, vmin, vmax, fmt, flags, grid)) then changed = true end
            if (imgui.IsItemHovered() and typing[label] == nil) then C.DataTip('Drag to change it, click to type a number') end
            imgui.SameLine(0, 2)
            if (imgui.Button('+', { bh, bh })) then v[1] = math.floor(((tonumber(v[1]) or 0) + step) * 1000 + 0.5) / 1000; changed = true end
            imgui.PopID()
            if (shown ~= '') then imgui.SameLine(); imgui.TextUnformatted(shown) end -- (a % in Text is read as a format code)
            local n = tonumber(v[1]) or vmin or 0
            if (vmin ~= nil and n < vmin) then n = vmin end
            local top = tmax or vmax
            if (top ~= nil and n > top) then n = top end
            if (n ~= v[1]) then v[1] = n; changed = true end
            return changed
        end
    end
    imgui.SliderInt = Wrap(C.rawSliderInt, false)
    imgui.SliderFloat = Wrap(C.rawSliderFloat, true)
    local boxInt, boxFloat = Wrap(C.rawDragInt, false), Wrap(C.rawDragFloat, true)
    local function Step(s, def) s = tonumber(s) or 0; return (s > 0) and s or def end
    imgui.InputInt = function(label, v, step) return boxInt(label, v, nil, nil, '%d', nil, nil, Step(step, 1)) end
    imgui.InputFloat = function(label, v, step, _, fmt) return boxFloat(label, v, nil, nil, fmt or '%.2f', nil, nil, Step(step, 0.1)) end
    -- A drag box with a range becomes a slider over that range.
    imgui.DragInt = function(label, v, _, vmin, vmax, fmt)
        if (vmin ~= nil and vmax ~= nil and vmax > vmin) then return imgui.SliderInt(label, v, vmin, vmax, fmt or '%d') end
        return boxInt(label, v, vmin, vmax, fmt or '%d', nil, nil, 1)
    end
    imgui.DragFloat = function(label, v, speed, vmin, vmax, fmt)
        if (vmin ~= nil and vmax ~= nil and vmax > vmin) then return imgui.SliderFloat(label, v, vmin, vmax, fmt or '%.2f') end
        return boxFloat(label, v, vmin, vmax, fmt or '%.2f', nil, nil, Step(speed, 0.1))
    end
end
function C.Tip(text) if (imgui.IsItemHovered()) then imgui.SetTooltip(text) end end
-- A button that pops up where to send a chat line: Party, Linkshell, Linkshell 2, Say, Shout,
-- Yell or a tell to a typed name. send(prefix) is called with e.g. '/p' or '/t Name'.
C.SHARE_CHANNELS = { { 'Party', '/p' }, { 'Linkshell', '/l' }, { 'Linkshell 2', '/l2' }, { 'Say', '/s' },
    { 'Shout', '/sh' }, { 'Yell', '/yell' } }
local shareTo = { '' }
-- "Reset to defaults" for a settings page: asks first, then calls reset(). Only settings are reset,
-- never your own data (lists, friends, history...).
function C.ResetButton(id, reset, what)
    imgui.Spacing()
    imgui.Separator()
    local pid = 'imresetpop##' .. id
    if (imgui.SmallButton('Reset to defaults##' .. id)) then imgui.OpenPopup(pid) end
    if (imgui.BeginPopup(pid)) then
        imgui.Text('Reset ' .. (what or 'this page\'s settings') .. ' to their defaults?')
        imgui.TextDisabled('Your own lists and data are kept.')
        if (imgui.Button('Yes, reset##' .. id)) then pcall(reset); imgui.CloseCurrentPopup() end
        imgui.SameLine()
        if (imgui.Button('No##' .. id)) then imgui.CloseCurrentPopup() end
        imgui.EndPopup()
    end
end

-- Moves t[from] to position `to` (the others shift); returns true if it moved.
function C.MoveTo(t, from, to)
    to = math.max(1, math.min(#t, to))
    if (from == to or t[from] == nil) then return false end
    local v = table.remove(t, from)
    table.insert(t, to, v)
    return true
end
-- Up / Down / Top / Bottom buttons for row i of n. Returns the new position, or nil.
-- ids must be unique in the window.
function C.MoveButtons(i, n, id)
    local to = nil
    if (i > 1) then
        if (imgui.SmallButton('Top##mvt' .. id)) then to = 1 end
        imgui.SameLine()
        if (imgui.SmallButton('Up##mvu' .. id)) then to = i - 1 end
    else
        imgui.TextDisabled('Top'); imgui.SameLine(); imgui.TextDisabled('  Up')
    end
    imgui.SameLine()
    if (i < n) then
        if (imgui.SmallButton('Down##mvd' .. id)) then to = i + 1 end
        imgui.SameLine()
        if (imgui.SmallButton('Bottom##mvb' .. id)) then to = n end
    else
        imgui.TextDisabled('Down'); imgui.SameLine(); imgui.TextDisabled('Bottom')
    end
    return to
end

function C.ShareButton(label, id, send)
    local pid = 'imsharepop##' .. id
    if (imgui.SmallButton(label .. '##' .. id)) then imgui.OpenPopup(pid) end
    if (imgui.BeginPopup(pid)) then
        imgui.TextDisabled('Send to:')
        for ci, c in ipairs(C.SHARE_CHANNELS) do
            if (imgui.Selectable(c[1] .. '##' .. id .. 'c' .. ci)) then pcall(send, c[2]); imgui.CloseCurrentPopup() end
        end
        imgui.Separator()
        imgui.SetNextItemWidth(info.Px(120))
        imgui.InputText('##' .. id .. 'to', shareTo, 20)
        imgui.SameLine()
        if (imgui.SmallButton('Tell##' .. id .. 'tell')) then
            local to = (shareTo[1] or ''):gsub('%s', '')
            if (to ~= '') then pcall(send, '/t ' .. to) end
            imgui.CloseCurrentPopup()
        end
        imgui.EndPopup()
    end
end
-- Per-window layer (Settings > General > Windows): 'normal', 'top' (kept in front of other windows)
-- or 'back' (never comes forward, so other windows cover it). Call right before Begin; it returns
-- the window flags to add. Saved in window_settings.lua as layer[key].
C.LAYER_WINDOWS = {
    { 'main', 'Character Info (/info)', 'normal' }, { 'bar', 'Show / Hide bar', 'normal' },
    { 'bags', 'Bags window', 'normal' }, { 'timers', 'Timers window', 'normal' },
    { 'synth', 'Synthesis window', 'normal' }, { 'synfind', 'Recipe finder', 'normal' },
    { 'clock', 'Clock', 'back' }, { 'lvlbar', 'Exp Bar', 'normal' },
    -- Gil / Items / Cooldowns are drawn on the screen itself: Normal and Behind both keep them under
    -- the windows, Always on top draws them over everything.
    { 'gilwin', 'Gil window', 'normal' }, { 'itemswin', 'Items window', 'normal' }, { 'coolwin', 'Cooldowns window', 'normal' },
    { 'remind', 'Item reminder popup', 'normal' }, { 'efpend', 'Effect wore off popup', 'normal' },
    { 'ding', 'Ding! button', 'top' }, { 'outpost', 'Outpost warps popup', 'normal' },
    { 'trial', 'Trial counter window', 'normal' }, { 'ticks', 'HP/MP tick countdown', 'normal' }, { 'lowmp', 'Low MP alert', 'normal' }, { 'loginwait', 'Login timer', 'normal' },
    { 'guide', 'Walkthrough window', 'normal' }, { 'keyitem', 'Key item window', 'normal' },
    { 'quit', 'Log out / Shut down prompt', 'top' },
}
function C.LayerOf(key)
    local ws = info.windowSettings or {}
    local v = type(ws.layer) == 'table' and ws.layer[key] or nil
    if (key == 'main') then -- "Always on top" above the tabs is the same switch
        if (ws.onTop) then return 'top' end
        if (v == 'top') then v = 'normal' end
    end
    if (v == nil) then
        for _, w in ipairs(C.LAYER_WINDOWS) do if (w[1] == key) then v = w[3] end end
    end
    return v or 'normal'
end
function C.Layer(key)
    local mode = C.LayerOf(key)
    if (mode == 'back') then return bit.bor(ImGuiWindowFlags_NoBringToFrontOnFocus or 8192, ImGuiWindowFlags_NoFocusOnAppearing or 4096) end
    if (mode == 'top' and key ~= 'main' and not info.topYield and imgui.SetNextWindowFocus ~= nil
        and not imgui.IsMouseDown(0) and not imgui.IsMouseDown(1)
        and not (imgui.IsAnyItemActive ~= nil and imgui.IsAnyItemActive())) then
        -- Focusing closes popups above it, so leave it alone while any popup is open.
        local any = (ImGuiPopupFlags_AnyPopupId or 128) + (ImGuiPopupFlags_AnyPopupLevel or 256)
        local ok, open = pcall(imgui.IsPopupOpen, '', any)
        if (ok and not open) then imgui.SetNextWindowFocus() end
    end
    return 0
end
function C.SetLayer(key, mode)
    info.windowSettings = info.windowSettings or {}
    local ws = info.windowSettings
    ws.layer = type(ws.layer) == 'table' and ws.layer or {}
    ws.layer[key] = mode
    if (key == 'main') then ws.onTop = (mode == 'top') end
    if (info.SaveWindowSettings ~= nil) then pcall(info.SaveWindowSettings) end
end
function C.LayerSettings()
    imgui.TextDisabled('For each window: Normal, Always on top (kept in front of other windows)')
    imgui.TextDisabled('or Always behind (never comes forward, so other windows cover it).')
    imgui.TextDisabled('The Gil, Items and Cooldowns windows are drawn on the screen itself: Normal and Always behind')
    imgui.TextDisabled('keep them under the other windows, Always on top draws them over everything.')
    local names = { 'Normal', 'Always on top', 'Always behind' }
    local modes = { 'normal', 'top', 'back' }
    for _, w in ipairs(C.LAYER_WINDOWS) do
        local cur = C.LayerOf(w[1])
        local idx = 1
        for i, m in ipairs(modes) do if (m == cur) then idx = i end end
        imgui.SetNextItemWidth(info.Px(140))
        if (imgui.BeginCombo(w[2] .. '##layer' .. w[1], names[idx])) then
            for i, n in ipairs(names) do
                if (imgui.Selectable(n .. '##layer' .. w[1] .. i, i == idx)) then C.SetLayer(w[1], modes[i]) end
            end
            imgui.EndCombo()
        end
    end
end
-- Which way a list window grows as rows come and go (Settings > General > Windows): up (the default,
-- its bottom edge stays put) or down (its top edge stays put). Saved in window_settings.lua as
-- grow[key] = 'up' / 'down'; the keys are the same as in C.LAYER_WINDOWS. A third value here is a
-- window's own default (the Clock always grew down).
C.GROW_WINDOWS = {
    { 'bags', 'Bags window' }, { 'gilwin', 'Gil window' }, { 'itemswin', 'Items window' }, { 'coolwin', 'Cooldowns window' },
    { 'clock', 'Clock window', 'down' },
}
local function GrowDefault(key)
    for _, w in ipairs(C.GROW_WINDOWS) do if (w[1] == key) then return w[3] or 'up' end end
    return 'up'
end
function C.GrowsDown(key)
    local g = (info.windowSettings or {}).grow
    return ((type(g) == 'table' and g[key]) or GrowDefault(key)) == 'down'
end
function C.SetGrow(key, down)
    info.windowSettings = info.windowSettings or {}
    local ws = info.windowSettings
    ws.grow = type(ws.grow) == 'table' and ws.grow or {}
    local v = down and 'down' or 'up'
    if (v == GrowDefault(key)) then v = nil end
    ws.grow[key] = v
    if (info.SaveWindowSettings ~= nil) then pcall(info.SaveWindowSettings) end
end
function C.GrowCombo(key, label)
    local down = C.GrowsDown(key)
    imgui.SetNextItemWidth(info.Px(140))
    if (imgui.BeginCombo(label .. '##grow' .. key, down and 'Down' or 'Up')) then
        if (imgui.Selectable('Up##grow' .. key, not down)) then C.SetGrow(key, false) end
        if (imgui.Selectable('Down##grow' .. key, down)) then C.SetGrow(key, true) end
        imgui.EndCombo()
    end
end
function C.GrowSettings()
    imgui.TextDisabled('Which way each window grows when it gets more rows.')
    imgui.TextDisabled('Up: the bottom edge stays where you put it. Down: the top edge does.')
    for _, w in ipairs(C.GROW_WINDOWS) do C.GrowCombo(w[1], w[2]) end
end
function C.Green(text) imgui.TextColored({ 0.45, 1.0, 0.45, 1.0 }, text) end
function C.Red(text) imgui.TextColored({ 1.0, 0.45, 0.45, 1.0 }, text) end
function C.Orange(text) imgui.TextColored({ 1.0, 0.75, 0.3, 1.0 }, text) end
-- Combo from a list of strings; returns the new index (or the same).
-- A whole number on one slider: drag up to mx, type or - / + up to hi. Returns the new value or nil.
function C.NumSlider(label, cur, lo, mx, hi, width)
    local v = { cur }
    imgui.SetNextItemWidth(info.Px(width or 160))
    if (imgui.SliderInt(label, v, lo, mx, nil, nil, hi) and v[1] ~= cur) then return v[1] end
    return nil
end
function C.Combo(id, cur, list, width)
    if (width) then imgui.SetNextItemWidth(info.Px(width)) end
    local nc = cur
    if (imgui.BeginCombo(id, list[cur] or '')) then
        for _, p in ipairs(info.ABC(list, nil, true)) do local i, v = p[1], p[2]
            if (imgui.Selectable(v .. '##' .. id .. i, i == cur)) then nc = i end
        end
        imgui.EndCombo()
    end
    return nc
end
-- Width that fits the longest string plus a little padding (for character pickers and the like).
function C.FitWidth(list, extra)
    local w = 60
    for _, s in ipairs(list) do
        local ok, tw = pcall(imgui.CalcTextSize, s)
        if (ok) then
            if (type(tw) == 'table') then tw = tw.x or tw[1] end
            if (type(tw) == 'number' and tw > w) then w = tw end
        end
    end
    return w + (extra or 40)
end

-- ----- action packet (0x028) -----
-- Bits are read least significant first, starting at byte 5 (the actor id).
function C.ParseAction(data)
    local pos = 5 * 8
    local function rd(n)
        local v, mul = 0, 1
        for _ = 1, n do
            local byte = data:byte(math.floor(pos / 8) + 1) or 0
            if (math.floor(byte / 2 ^ (pos % 8)) % 2 == 1) then v = v + mul end
            mul = mul * 2
            pos = pos + 1
        end
        return v
    end
    local a = { actor = rd(32), tcount = rd(6), rescount = rd(4), cat = rd(4), param = rd(32), info = rd(32), targets = {} }
    for _ = 1, a.tcount do
        local t = { id = rd(32), n = rd(4), acts = {} }
        for _ = 1, t.n do
            local r = { miss = rd(3), kind = rd(2), sub = rd(12), info = rd(5), scale = rd(5), value = rd(17), msg = rd(10), bits = rd(31) }
            if (rd(1) == 1) then r.addKind = rd(6); r.addInfo = rd(4); r.addValue = rd(17); r.addMsg = rd(10) end
            if (rd(1) == 1) then r.spKind = rd(6); r.spInfo = rd(4); r.spValue = rd(14); r.spMsg = rd(10) end
            t.acts[#t.acts + 1] = r
        end
        a.targets[#a.targets + 1] = t
    end
    return a
end
function C.U32(data, off) -- off is 0-based
    local b1, b2, b3, b4 = data:byte(off + 1, off + 4)
    return (b1 or 0) + (b2 or 0) * 256 + (b3 or 0) * 65536 + (b4 or 0) * 16777216
end
function C.U16(data, off)
    local b1, b2 = data:byte(off + 1, off + 2)
    return (b1 or 0) + (b2 or 0) * 256
end
function C.EntityName(serverId)
    local ok, n = pcall(function()
        local em = C.Mem():GetEntity()
        for i = 0, 2303 do
            if (em:GetServerId(i) == serverId) then return em:GetName(i) end
        end
        return nil
    end)
    return ok and n or nil
end

-- ----- Vana'diel time -----
-- Vana'diel time runs 25x real time. Epoch used by most tools: 2002-06-23 15:00 UTC (unix
-- 1024844400). One Vana'diel day = 3456 real seconds.
C.VANA_EPOCH = 1024844400
C.DAYS = { 'Firesday', 'Earthsday', 'Watersday', 'Windsday', 'Iceday', 'Lightningday', 'Lightsday', 'Darksday' }
C.DAY_COLORS = {
    { 1.0, 0.35, 0.3, 1 }, { 0.85, 0.75, 0.35, 1 }, { 0.35, 0.6, 1.0, 1 }, { 0.4, 0.95, 0.45, 1 },
    { 0.6, 0.9, 1.0, 1 }, { 0.8, 0.5, 1.0, 1 }, { 1.0, 1.0, 0.85, 1 }, { 0.6, 0.55, 0.7, 1 },
}
function C.Vana(now)
    now = now or os.time()
    local vsec = (now - C.VANA_EPOCH) * 25 + ((898 * 360 + 30) * 86400) -- same base as pyogenes' timer
    local vday = math.floor(vsec / 86400)
    local t = {}
    t.secOfDay = vsec % 86400
    t.hour = math.floor(t.secOfDay / 3600)
    t.min = math.floor((t.secOfDay % 3600) / 60)
    t.weekday = (vday % 8) + 1
    t.year = math.floor(vday / 360)
    t.month = math.floor((vday % 360) / 30) + 1
    t.day = (vday % 30) + 1
    t.vday = vday
    -- Moon: 84 Vana'diel day cycle; 0% (new) at cycle day 0... phase percent as the game shows.
    local md = (vday + 26) % 84 -- 0 = full moon (100%), 42 = new moon (0%)
    t.moonDay = md
    local pct
    if (md <= 42) then pct = 100 - math.floor(md * 100 / 42 + 0.5) else pct = math.floor((md - 42) * 100 / 42 + 0.5) end
    t.moonPct = pct
    local waxing = md > 42
    local name
    if (pct >= 90) then name = 'Full Moon'
    elseif (pct <= 10) then name = 'New Moon'
    elseif (waxing) then name = (pct >= 60) and 'Waxing Gibbous' or ((pct >= 40) and 'First Quarter' or 'Waxing Crescent')
    else name = (pct >= 60) and 'Waning Gibbous' or ((pct >= 40) and 'Last Quarter' or 'Waning Crescent') end
    t.moonName = name
    t.waxing = waxing
    t.realPerVanaDay = 3456
    return t
end
-- Real seconds until the next Vana'diel time of day (hour, min).
function C.SecondsUntilVana(hour, min, now)
    local v = C.Vana(now)
    local target = hour * 3600 + (min or 0) * 60
    local diff = target - v.secOfDay
    if (diff <= 0) then diff = diff + 86400 end
    return diff / 25
end
function C.FmtDuration(sec)
    sec = math.max(0, math.floor(sec))
    local h, m, s = math.floor(sec / 3600), math.floor((sec % 3600) / 60), sec % 60
    if (h > 0) then return string.format('%dh %02dm', h, m) end
    return string.format('%dm %02ds', m, s)
end

-- ----- Alerts: screen flash and sound (used by Timers and Highwind) -----
-- cfg = { flash = bool, flashLen = seconds per flash, flashCount = n, flashColor = {r,g,b,a},
--         sound = bool, volume = 0-100, beeps = n }
-- The sound is a short beep written as a .wav in the config folder (one per volume, so the
-- volume is in the sound itself and the game's own volume isn't touched) and played by Windows.
C.ALERT_DEF = { flash = true, flashLen = 0.4, flashCount = 3, flashColor = { 1.0, 0.85, 0.2, 0.45 }, sound = true, volume = 60, beeps = 2 }
function C.AlertDefaults(cfg)
    cfg = cfg or {}
    for k, v in pairs(C.ALERT_DEF) do
        if (cfg[k] == nil) then
            if (type(v) == 'table') then cfg[k] = { v[1], v[2], v[3], v[4] } else cfg[k] = v end
        end
    end
    return cfg
end
local alert = { flashes = {}, winmm = nil, tried = false, frame = -1 }
local function Wav(volume, beeps)
    local path = C.Path(string.format('alert_beep_%d_%d.wav', volume, beeps))
    if (ashita.fs.exists(path)) then return path end
    local rate, freq = 22050, 880
    local amp = math.floor(32767 * 0.9 * volume / 100)
    local parts = {}
    local function Sample(v)
        if (v < 0) then v = v + 65536 end
        parts[#parts + 1] = string.char(v % 256, math.floor(v / 256))
    end
    for b = 1, beeps do
        local n = math.floor(rate * 0.18)
        for i = 0, n - 1 do
            local env = math.min(1, i / 200, (n - i) / 200) -- soft edges, no clicks
            Sample(math.floor(amp * env * math.sin(2 * math.pi * freq * i / rate)))
        end
        if (b < beeps) then for _ = 1, math.floor(rate * 0.12) do Sample(0) end end
    end
    local data = table.concat(parts)
    local function U32(v) return string.char(v % 256, math.floor(v / 256) % 256, math.floor(v / 65536) % 256, math.floor(v / 16777216) % 256) end
    local function U16(v) return string.char(v % 256, math.floor(v / 256) % 256) end
    local hdr = 'RIFF' .. U32(36 + #data) .. 'WAVEfmt ' .. U32(16) .. U16(1) .. U16(1) .. U32(rate) .. U32(rate * 2) .. U16(2) .. U16(16) .. 'data' .. U32(#data)
    pcall(ashita.fs.create_dir, ctx.dir)
    local f = io.open(path, 'wb')
    if (f == nil) then return nil end
    f:write(hdr .. data)
    f:close()
    return path
end
function C.PlaySound(volume, beeps)
    volume = math.max(0, math.min(100, math.floor(tonumber(volume) or 60)))
    beeps = math.max(1, math.min(5, math.floor(tonumber(beeps) or 2)))
    if (volume == 0) then return end
    if (not alert.tried) then
        alert.tried = true
        pcall(function()
            local ffi = require('ffi')
            pcall(ffi.cdef, 'int PlaySoundA(const char* pszSound, void* hmod, uint32_t fdwSound);')
            alert.winmm = ffi.load('winmm')
        end)
    end
    if (alert.winmm == nil) then return end
    local path = Wav(volume, beeps)
    if (path ~= nil) then pcall(alert.winmm.PlaySoundA, path, nil, 0x00020003) end -- SND_FILENAME | SND_ASYNC | SND_NODEFAULT
end
function C.Alert(cfg)
    cfg = C.AlertDefaults(cfg)
    if (cfg.sound) then C.PlaySound(cfg.volume, cfg.beeps) end
    if (cfg.flash and (tonumber(cfg.flashCount) or 0) > 0) then
        alert.flashes[#alert.flashes + 1] = { start = os.clock(), len = math.max(0.05, tonumber(cfg.flashLen) or 0.4),
            count = math.floor(tonumber(cfg.flashCount) or 3), color = cfg.flashColor }
    end
end
-- Called every frame (by any module; only the first call each frame draws).
function C.AlertPresent()
    if (#alert.flashes == 0) then return end
    local okF, frame = pcall(imgui.GetFrameCount)
    if (okF and frame == alert.frame) then return end
    alert.frame = frame
    local io = imgui.GetIO()
    local okD, dw, dh = pcall(function() local d = io.DisplaySize; return d.x or d[1], d.y or d[2] end)
    if (not okD or dw == nil) then dw, dh = 4000, 3000 end
    local now, keep = os.clock(), {}
    for _, f in ipairs(alert.flashes) do
        local t = now - f.start
        if (t < f.len * 2 * f.count) then
            keep[#keep + 1] = f
            if ((t % (f.len * 2)) < f.len) then
                local c = f.color or C.ALERT_DEF.flashColor
                pcall(function() imgui.GetForegroundDrawList():AddRectFilled({ 0, 0 }, { dw, dh }, imgui.GetColorU32(c)) end)
            end
        end
    end
    alert.flashes = keep
end
-- Settings for one alert (id makes the labels unique). Returns true if something changed.
-- withChat: also show "Message in chat" (cfg.chat; nil counts as on). The caller checks C.AlertChat(cfg).
function C.AlertChat(cfg) return cfg == nil or cfg.chat ~= false end
function C.AlertSettings(cfg, id, withChat)
    local changed = false
    local v
    if (withChat) then
        v = { cfg.chat ~= false }
        if (imgui.Checkbox('Message in chat##ach' .. id, v)) then cfg.chat = v[1]; changed = true end
        C.Tip('Untick to get only the flash / sound (or nothing) and no chat line.')
    end
    v = { cfg.flash == true }
    if (imgui.Checkbox('Flash the screen##af' .. id, v)) then cfg.flash = v[1]; changed = true end
    if (cfg.flash) then
        imgui.SameLine(); imgui.SetNextItemWidth(info.Px(110))
        local n = { math.floor(tonumber(cfg.flashCount) or 3) }
        if (imgui.SliderInt('times##afc' .. id, n, 1, 10)) then cfg.flashCount = n[1]; changed = true end
        imgui.SameLine(); imgui.SetNextItemWidth(info.Px(130))
        local l = { tonumber(cfg.flashLen) or 0.4 }
        if (imgui.SliderFloat('seconds each##afl' .. id, l, 0.1, 3.0, '%.1f')) then cfg.flashLen = l[1]; changed = true end
        imgui.SameLine()
        if (imgui.ColorEdit4('Color##afcol' .. id, cfg.flashColor, ImGuiColorEditFlags_NoInputs or 32)) then changed = true end
    end
    v = { cfg.sound == true }
    if (imgui.Checkbox('Play a sound##as' .. id, v)) then cfg.sound = v[1]; changed = true end
    if (cfg.sound) then
        imgui.SameLine(); imgui.SetNextItemWidth(info.Px(130))
        local vol = { math.floor(tonumber(cfg.volume) or 60) }
        if (imgui.SliderInt('volume##asv' .. id, vol, 0, 100, '%d%%')) then cfg.volume = vol[1]; changed = true end
        imgui.SameLine(); imgui.SetNextItemWidth(info.Px(100))
        local b = { math.floor(tonumber(cfg.beeps) or 2) }
        if (imgui.SliderInt('beeps##asb' .. id, b, 1, 5)) then cfg.beeps = b[1]; changed = true end
    end
    imgui.SameLine()
    if (imgui.SmallButton('Test##at' .. id)) then C.Alert(cfg) end
    return changed
end

-- ----- helper scripts in tools\ (PowerShell, started hidden) -----
-- A helper writes <name>.alive (unix time) in the config folder while it runs, stops when
-- <name>.stop appears or when the game (GamePid) closes.
local helperAt = {}
function C.HelperAlive(name)
    local h = helperAt[name]
    if (h ~= nil and os.clock() - h.at < 1) then return h.alive end
    local f = io.open(C.Path(name .. '.alive'), 'rb')
    local t = nil
    if (f ~= nil) then t = tonumber((f:read('*a') or ''):match('%d+')); f:close() end
    local alive = t ~= nil and math.abs(os.time() - t) <= 6
    helperAt[name] = { at = os.clock(), alive = alive }
    return alive
end
-- extra: more arguments for the script, already quoted.
function C.StartHelper(script, name, extra)
    local ps = nil
    for _, d in ipairs({ (addon ~= nil and type(addon.path) == 'string') and addon.path or nil, AshitaCore:GetInstallPath() .. 'addons\\infomanager\\' }) do
        if (d ~= nil and ashita.fs.exists(d .. 'tools\\' .. script)) then ps = d .. 'tools\\' .. script; break end
    end
    if (ps == nil) then return false, 'tools\\' .. script .. ' is missing from the addon folder.' end
    local ok, err = pcall(function()
        local ffi = require('ffi')
        pcall(ffi.cdef, [[
            uint32_t GetCurrentProcessId(void);
            void* ShellExecuteA(void* hwnd, const char* op, const char* file, const char* params, const char* dir, int show);
        ]])
        local shell = ffi.load('shell32')
        local params = string.format('-NoProfile -WindowStyle Hidden -ExecutionPolicy Bypass -File "%s" -GamePid %d', ps, tonumber(ffi.C.GetCurrentProcessId()))
        if (extra ~= nil) then params = params .. ' ' .. extra end
        os.remove(C.Path(name .. '.stop'))
        shell.ShellExecuteA(nil, 'open', 'powershell.exe', params, nil, 0)
    end)
    helperAt[name] = nil
    if (not ok) then return false, 'Could not start it: ' .. tostring(err) end
    return true
end
function C.StopHelper(name)
    helperAt[name] = nil
    local f = io.open(C.Path(name .. '.stop'), 'w')
    if (f) then f:write('stop'); f:close() end
end

-- ----- Keeping secrets (friend location keys) encrypted on disk -----
-- Windows DPAPI (CryptProtectData, "current user"): only your own Windows account can read them
-- back. Saved as "d:<base64>". If DPAPI isn't available it falls back to "p:<text>".
local B64 = 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/'
local function B64Enc(data)
    return ((data:gsub('.', function(x)
        local r, b = '', x:byte()
        for i = 8, 1, -1 do r = r .. (b % 2 ^ i - b % 2 ^ (i - 1) > 0 and '1' or '0') end
        return r
    end) .. '0000'):gsub('%d%d%d?%d?%d?%d?', function(x)
        if (#x < 6) then return '' end
        local c = 0
        for i = 1, 6 do c = c + (x:sub(i, i) == '1' and 2 ^ (6 - i) or 0) end
        return B64:sub(c + 1, c + 1)
    end) .. ({ '', '==', '=' })[#data % 3 + 1])
end
local function B64Dec(data)
    data = data:gsub('[^' .. B64 .. '=]', '')
    return (data:gsub('.', function(x)
        if (x == '=') then return '' end
        local r, f = '', (B64:find(x, 1, true) - 1)
        for i = 6, 1, -1 do r = r .. (f % 2 ^ i - f % 2 ^ (i - 1) > 0 and '1' or '0') end
        return r
    end):gsub('%d%d%d?%d?%d?%d?%d?%d?', function(x)
        if (#x ~= 8) then return '' end
        local c = 0
        for i = 1, 8 do c = c + (x:sub(i, i) == '1' and 2 ^ (8 - i) or 0) end
        return string.char(c)
    end))
end
local dpapi = nil
local function Dpapi()
    if (dpapi == nil) then
        dpapi = false
        pcall(function()
            local ffi = require('ffi')
            pcall(ffi.cdef, [[
                typedef struct { uint32_t cbData; uint8_t* pbData; } IM_DATA_BLOB;
                int CryptProtectData(IM_DATA_BLOB* pIn, const uint16_t* desc, IM_DATA_BLOB* ent, void* r, void* prompt, uint32_t flags, IM_DATA_BLOB* pOut);
                int CryptUnprotectData(IM_DATA_BLOB* pIn, uint16_t** desc, IM_DATA_BLOB* ent, void* r, void* prompt, uint32_t flags, IM_DATA_BLOB* pOut);
                void* LocalFree(void* p);
            ]])
            dpapi = { ffi = ffi, lib = ffi.load('crypt32') }
        end)
    end
    return dpapi or nil
end
local function Blob(d, str)
    local buf = d.ffi.new('uint8_t[?]', #str + 1, str)
    local b = d.ffi.new('IM_DATA_BLOB')
    b.cbData, b.pbData = #str, buf
    return b, buf
end
function C.Protect(plain)
    if (plain == nil or plain == '') then return nil end
    local d = Dpapi()
    if (d ~= nil) then
        local ok, res = pcall(function()
            local inb, keep = Blob(d, plain)
            local out = d.ffi.new('IM_DATA_BLOB')
            if (d.lib.CryptProtectData(inb, nil, nil, nil, nil, 1, out) == 0) then return nil end
            local bytes = d.ffi.string(out.pbData, out.cbData)
            d.ffi.C.LocalFree(out.pbData)
            local _ = keep
            return 'd:' .. B64Enc(bytes)
        end)
        if (ok and res) then return res end
    end
    return 'p:' .. plain
end
function C.Unprotect(s)
    if (type(s) ~= 'string') then return nil end
    if (s:sub(1, 2) == 'p:') then return s:sub(3) end
    if (s:sub(1, 2) ~= 'd:') then return s end
    local d = Dpapi()
    if (d == nil) then return nil end
    local ok, res = pcall(function()
        local inb, keep = Blob(d, B64Dec(s:sub(3)))
        local out = d.ffi.new('IM_DATA_BLOB')
        if (d.lib.CryptUnprotectData(inb, nil, nil, nil, nil, 1, out) == 0) then return nil end
        local plain = d.ffi.string(out.pbData, out.cbData)
        d.ffi.C.LocalFree(out.pbData)
        local _ = keep
        return plain
    end)
    return ok and res or nil
end
C.B64Enc, C.B64Dec = B64Enc, B64Dec

-- ----- Sync settings (Settings > Sync settings, im_sync.lua) -----
C.SerializeData = function(v) return ser(v) end

-- Reads data written by C.SerializeData (tables, strings, numbers, booleans) without running it:
-- a code pasted from another player is only ever parsed, never executed. Returns value or nil, err.
function C.ParseData(str)
    local pos, n = 1, #str
    local function ws()
        while (pos <= n) do
            local c = str:sub(pos, pos)
            if (c == ' ' or c == '\n' or c == '\r' or c == '\t' or c == ',' or c == ';') then pos = pos + 1 else break end
        end
    end
    local value
    local function str_lit()
        local q = str:sub(pos, pos); pos = pos + 1
        local out = {}
        while (pos <= n) do
            local c = str:sub(pos, pos)
            if (c == q) then pos = pos + 1; return table.concat(out) end
            if (c == '\\') then
                local d = str:sub(pos + 1, pos + 1)
                if (d:match('%d')) then
                    local num = str:match('^%d%d?%d?', pos + 1)
                    out[#out + 1] = string.char(tonumber(num) % 256); pos = pos + 1 + #num
                elseif (d == 'n' or d == '\n') then out[#out + 1] = '\n'; pos = pos + 2
                elseif (d == 'r') then out[#out + 1] = '\r'; pos = pos + 2
                elseif (d == 't') then out[#out + 1] = '\t'; pos = pos + 2
                else out[#out + 1] = d; pos = pos + 2 end
            else
                out[#out + 1] = c; pos = pos + 1
            end
        end
        error('unfinished text')
    end
    local depth = 0
    function value()
        ws()
        local c = str:sub(pos, pos)
        if (c == '{') then
            depth = depth + 1
            if (depth > 30) then error('too deep') end
            pos = pos + 1
            local t, i = {}, 1
            while (true) do
                ws()
                local d = str:sub(pos, pos)
                if (d == '}') then pos = pos + 1; depth = depth - 1; return t end
                if (pos > n) then error('unfinished table') end
                local key
                if (d == '[') then
                    pos = pos + 1; key = value(); ws()
                    if (str:sub(pos, pos) ~= ']') then error('bad key') end
                    pos = pos + 1; ws()
                    if (str:sub(pos, pos) ~= '=') then error('missing =') end
                    pos = pos + 1
                    t[key] = value()
                else
                    local name = str:match('^[%a_][%w_]*', pos)
                    local after = name and str:match('^%s*=', pos + #name)
                    if (name and after and name ~= 'true' and name ~= 'false' and name ~= 'nil') then
                        pos = pos + #name + #after
                        t[name] = value()
                    else
                        t[i] = value(); i = i + 1
                    end
                end
            end
        elseif (c == '"' or c == "'") then return str_lit()
        elseif (str:sub(pos, pos + 3) == 'true') then pos = pos + 4; return true
        elseif (str:sub(pos, pos + 4) == 'false') then pos = pos + 5; return false
        elseif (str:sub(pos, pos + 2) == 'nil') then pos = pos + 3; return nil
        else
            local num = str:match('^-?%d+%.?%d*[eE]?[-+]?%d*', pos)
            if (num == nil or num == '') then error('unexpected "' .. c .. '"') end
            pos = pos + #num
            return tonumber(num) or 0
        end
    end
    local ok, v = pcall(function()
        ws()
        if (str:sub(pos, pos + 5) == 'return') then pos = pos + 6 end
        return value()
    end)
    if (not ok) then return nil, tostring(v) end
    return v
end

local function CopyFile(from, to)
    local f = io.open(from, 'rb')
    if (f == nil) then return false end
    local data = f:read('*a'); f:close()
    local o = io.open(to, 'wb')
    if (o == nil) then return false end
    o:write(data); o:close()
    return true
end
C.CopyFile = CopyFile

local function SetPath(t, path, v)
    local parts = {}
    for p in path:gmatch('[^%.]+') do parts[#parts + 1] = p end
    for i = 1, #parts - 1 do
        if (type(t[parts[i]]) ~= 'table') then t[parts[i]] = {} end
        t = t[parts[i]]
    end
    t[parts[#parts]] = v
end
C.SetPath = SetPath

-- Runs at load, before the other modules read their files: applies an accepted import
-- (sync_pending.lua = { files = { [file] = { whole = table } or { keys = { [path] = value } } } })
-- or puts back the files of the last import's backup (sync_pending.lua = { restore = folder }).
function C.ApplySyncPending()
    local p = C.Path('sync_pending.lua')
    local f = io.open(p, 'rb')
    if (f == nil) then return end
    local txt = f:read('*a'); f:close()
    os.remove(p)
    local data = C.ParseData(txt)
    if (type(data) ~= 'table') then return end
    if (type(data.restore) == 'string' and data.restore:match('^%d+%-%d+$')) then
        local dir = C.Path('sync_backups\\' .. data.restore)
        for _, name in ipairs(data.files or {}) do
            if (type(name) == 'string' and name:match('^[%w_]+%.lua$')) then
                if (not CopyFile(dir .. '\\' .. name, C.Path(name))) then os.remove(C.Path(name)) end
            end
        end
        ctx.say('Settings from before the last import are back.')
        return
    end
    local n = 0
    for name, part in pairs(data.files or {}) do
        if (type(name) == 'string' and name:match('^[%w_]+%.lua$') and type(part) == 'table') then
            if (type(part.whole) == 'table') then
                C.Save(name, part.whole)
            else
                local cur = C.Load(name) or {}
                for path, v in pairs(part.keys or {}) do
                    if (type(path) == 'string') then SetPath(cur, path, v) end
                end
                -- Lists are added to, never replaced: an entry already there (same name, or the
                -- same entry) is kept as it is.
                for path, list in pairs(part.add or {}) do
                    if (type(path) == 'string' and type(list) == 'table') then
                        local t = cur
                        for seg in path:gmatch('[^%.]+') do
                            if (type(t[seg]) ~= 'table') then t[seg] = {} end
                            t = t[seg]
                        end
                        local have = {}
                        for _, e in ipairs(t) do
                            if (type(e) == 'table') then have[(type(e.name) == 'string') and ('n:' .. e.name:lower()) or ('s:' .. ser(e))] = true end
                        end
                        for _, e in ipairs(list) do
                            if (type(e) == 'table') then
                                local k = (type(e.name) == 'string') and ('n:' .. e.name:lower()) or ('s:' .. ser(e))
                                if (not have[k]) then t[#t + 1] = e; have[k] = true end
                            end
                        end
                    end
                end
                C.Save(name, cur)
            end
            n = n + 1
        end
    end
    ctx.say('Imported settings' .. (data.from and (' from ' .. tostring(data.from)) or '') .. ' are in (' .. n .. ' files). Settings > Sync settings can undo it.')
end

return { }
end
