-- InfoManager: watches the game's own synthesis menu, for the Recipe finder (im_synth.lua). Read only:
-- it never writes to the game, presses anything or sends anything.
--   info.synthMenu.IsOpen()   the game's synthesis menu is up
--   info.synthMenu.Items()    item ids put in so far (nil = can't tell yet)
--   info.synthMenu.Crystal()  the crystal's item id (nil = can't tell yet)
-- The game's name for the menu starts with "cmb" (combine). Where that menu keeps the items put in isn't
-- documented, so it is learned: while the menu is up its memory is copied a few times a second, and when
-- you start a synth yourself the game's packet (0x096) says what was in it. The spot in the copy that held
-- exactly those items is remembered (S.read in synth_menu.lua) and checked again with every later synth.
return function(info, ctx)
local C = info.C
local M = {}
local S = C.Load('synth_menu.lua') or {}
S.items = S.items or {}       -- places the items may be: { r = region, o = offset, s = step, w = bytes, k = 'id' | 'idx' }
S.crystal = S.crystal or {}   -- places the crystal may be: { r, o }
S.names = S.names or {}       -- other menu names learned from a synth
local function Save() C.Save('synth_menu.lua', S) end

-- ----- safe reads -----
-- Windows copies the bytes and just says no for a bad address, where reading it directly could crash.
local ffi, buf, got = nil, nil, nil
local SIZE = 0x400
pcall(function()
    local f = require('ffi')
    pcall(f.cdef, 'int __stdcall ReadProcessMemory(void* process, const void* address, void* buffer, size_t size, size_t* read);')
    local b, g = f.new('uint8_t[?]', SIZE), f.new('size_t[1]')
    local _ = f.C.ReadProcessMemory
    ffi, buf, got = f, b, g
end)
local function Copy(addr, size)
    if (ffi == nil or addr == nil or addr < 0x10000) then return nil end
    local ok, s = pcall(function()
        while (size >= 0x20) do
            if (ffi.C.ReadProcessMemory(ffi.cast('void*', -1), ffi.cast('const void*', ffi.cast('uintptr_t', addr)), buf, size, got) ~= 0) then return ffi.string(buf, size) end
            size = size / 2
        end
        return nil
    end)
    return ok and s or nil
end
M.Copy = Copy
local function Num(s, off, w)
    local a, b, c, d = s:byte(off + 1, off + w)
    if (w == 1) then return a end
    if (w == 2) then return b and (a + b * 256) or nil end
    return d and (a + b * 256 + c * 65536 + d * 16777216) or nil
end
local function U32(addr)
    local s = Copy(addr, 0x20)
    return s and Num(s, 0, 4) or 0
end

-- ----- open menus -----
-- The game's list of open windows (signature from sruon's Ashita4-MenuManager); the focused one alone
-- (the signature im_time.lua uses) isn't enough, since picking an item puts the item list in front.
local manager, focus = nil, nil
pcall(function()
    local p = ashita.memory.find('FFXiMain.dll', 0, '32DBB9????????E8????????85C08944240C743A', 3, 0)
    if (p ~= nil and p ~= 0) then manager = p end
end)
pcall(function()
    local p = ashita.memory.find('FFXiMain.dll', 0, '8B480C85C974??8B510885D274??3B05', 16, 0)
    if (p ~= nil and p ~= 0) then focus = p end
end)
local function WinName(ctrl)
    local hdr = U32(ctrl + 4)
    local s = (hdr ~= 0) and Copy(hdr + 0x40, 0x20) or nil
    local n = s and s:sub(7, 22):match('^menu%s+([%w_]+)') or nil
    return n
end
local function Windows()
    local list, seen = {}, {}
    local function Add(ctrl)
        if (ctrl == 0 or seen[ctrl]) then return end
        seen[ctrl] = true
        local n = WinName(ctrl)
        if (n ~= nil) then list[#list + 1] = { name = n, ctrl = ctrl } end
    end
    if (focus ~= nil) then
        local p = U32(focus)
        if (p ~= 0) then Add(U32(p)) end
    end
    if (manager ~= nil) then
        local mng = U32(manager)
        local node = (mng ~= 0) and U32(mng) or 0
        for _ = 1, 64 do
            local s = Copy(node, 0x20)
            if (s == nil) then break end
            if (s:byte(0x14 + 1) == 0) then Add(Num(s, 0x10, 4)) end
            node = Num(s, 0, 4)
            if (node == 0) then break end
        end
    end
    return list
end
-- Menus that are up for other reasons; never taken for the synthesis menu.
local COMMON = {}
for n in ('menuwind inventor iuse playermo query comyn sortyn itmsortw itemctrl iteminfo helpwind titlewin logwindo inline fulllog ' ..
    'equip magic ability abiselec magselec mount emote map0 handover trade loot lootope money compass casttime buff partywin targetwi ' ..
    'netstat netbar chatctrl bank mogcont mnstorag delivery post1 post2 storage itmstora fep'):gmatch('%S+') do COMMON[n] = true end
local function IsSynth(n)
    if (n:sub(1, 3) == 'cmb') then return true end
    for _, k in ipairs(S.names) do if (k == n) then return true end end
    return false
end

-- ----- what the menu holds -----
-- A copy: { ['cmbmenu|i'] = bytes of the menu's own object, ['cmbmenu|40'] = what its pointer at 0x40 leads to }.
local function Snapshot(wins, only)
    local snap = {}
    for _, w in ipairs(wins) do
        if (IsSynth(w.name)) then
            local inst = U32(w.ctrl + 0x0C)
            local s = Copy(inst, SIZE)
            if (s ~= nil) then
                snap[w.name .. '|i'] = s
                local kids = 0
                for o = 4, math.min(#s, 0x200) - 4, 4 do
                    local key = w.name .. '|' .. string.format('%x', o)
                    if (only == nil or only[key]) then
                        local p = Num(s, o, 4)
                        if (p > 0x10000 and p < 4294901760 and p % 4 == 0 and p ~= inst and p ~= w.ctrl) then
                            local t = Copy(p, 0x200)
                            if (t ~= nil) then snap[key] = t; kids = kids + 1 end
                            if (kids >= 32) then break end
                        end
                    end
                end
            end
            if (only == nil or only[w.name .. '|c']) then snap[w.name .. '|c'] = Copy(w.ctrl, 0x100) end
        end
    end
    return snap
end
local FULL = { [1] = 0xFF, [2] = 0xFFFF, [4] = 0xFFFFFFFF }
-- The up to 8 slots at a place, empty ones skipped: a list of numbers, or nil when it runs off the copy.
local function Slots(c, snap)
    local s = snap[c.r]
    if (s == nil) then return nil end
    local t = {}
    for i = 0, 7 do
        local v = Num(s, c.o + i * c.s, c.w)
        if (v == nil) then return nil end
        if (v ~= 0 and v ~= FULL[c.w]) then t[#t + 1] = v end
    end
    return t
end
local function Same(a, b)
    if (#a ~= #b) then return false end
    for i, v in ipairs(a) do if (v ~= b[i]) then return false end end
    return true
end
-- A synth's items, as the menu may hold them: a slot for each one, or a slot for each stack.
local function Shapes(l)
    local t = { id = { l.ids, {} }, idx = { l.idx, {} } }
    for i, v in ipairs(l.idx) do
        if (v ~= l.idx[i - 1]) then table.insert(t.idx[2], v); table.insert(t.id[2], l.ids[i]) end
    end
    return t
end
local function Fits(c, snap, shapes)
    local got2 = Slots(c, snap)
    return got2 ~= nil and (Same(got2, shapes[c.k][1]) or Same(got2, shapes[c.k][2]))
end
local MAXPLACES = 60
local function FindItems(snap, l)
    local shapes, found = Shapes(l), {}
    -- Item ids first (a chance match is very unlikely), then bag slot numbers.
    for _, k in ipairs({ { 'id', 2 }, { 'id', 4 }, { 'idx', 4 }, { 'idx', 2 }, { 'idx', 1 } }) do
        local kind, w = k[1], k[2]
        local firstV = shapes[kind][1][1]
        for r, s in pairs(snap) do
            for o = 0, #s - w, w do
                if (Num(s, o, w) == firstV) then
                    for step = w, 64, (w == 1) and 1 or w do
                        local c = { r = r, o = o, s = step, w = w, k = kind }
                        if (#found < MAXPLACES and Fits(c, snap, shapes)) then found[#found + 1] = c end
                    end
                end
            end
        end
        if (#found > 0) then break end
    end
    table.sort(found, function(a, b)
        if (a.r ~= b.r) then return a.r > b.r end -- "|i", the menu's own object, before what it points to
        if (a.s ~= b.s) then return a.s < b.s end
        return a.o < b.o
    end)
    return found
end
local function FindCrystal(snap, id)
    local found = {}
    for r, s in pairs(snap) do
        for o = 0, #s - 2, 2 do
            if (#found < MAXPLACES and Num(s, o, 2) == id) then found[#found + 1] = { r = r, o = o } end
        end
    end
    table.sort(found, function(a, b) if (a.r ~= b.r) then return a.r > b.r end return a.o < b.o end)
    return found
end

-- ----- watching -----
local st = { open = false, wins = {}, seenAt = -10, snaps = {}, items = nil, crystal = nil, hover = nil, unknown = {}, unknownAt = -10 }
local function InvItem(idx)
    local ok, id = pcall(function()
        local e = C.Mem():GetInventory():GetContainerItem(0, idx)
        return e ~= nil and e.Id or 0
    end)
    return ok and id ~= 0 and id ~= 65535 and id or nil
end
local function Owned()
    local t = {}
    pcall(function()
        local inv = C.Mem():GetInventory()
        for j = 1, inv:GetContainerCountMax(0) do
            local e = inv:GetContainerItem(0, j)
            if (e ~= nil and e.Id ~= 0 and e.Id ~= 65535) then t[e.Id] = true end
        end
    end)
    return t
end
local function IsCrystal(id) return id ~= nil and ((id >= 4096 and id <= 4103) or (id >= 4238 and id <= 4245)) end
local function ReadItems(snap)
    local owned, best = nil, nil
    for _, c in ipairs(S.items) do
        local t = Slots(c, snap)
        if (t ~= nil) then
            owned = owned or Owned()
            local out, good = {}, true
            for i, v in ipairs(t) do
                local id = v
                if (c.k == 'idx') then id = (v >= 1 and v <= 80) and InvItem(v) or nil end
                if (id == nil or not owned[id]) then good = false; break end
                out[i] = id
            end
            if (good and (best == nil or #out > #best)) then best = out end
        end
    end
    return best
end
local function ReadCrystal(snap)
    for _, c in ipairs(S.crystal) do
        local v = snap[c.r] and Num(snap[c.r], c.o, 2)
        if (IsCrystal(v)) then return v end
    end
    return nil
end
local function Needed()
    if (#S.items == 0 or #S.crystal == 0) then return nil end
    local t = {}
    for _, l in ipairs({ S.items, S.crystal }) do for _, c in ipairs(l) do t[c.r] = true end end
    return t
end
local function Poll()
    local wins = Windows()
    st.wins = wins
    local up, unknown = false, {}
    for _, w in ipairs(wins) do
        if (IsSynth(w.name)) then
            up = true
            if (w.name:sub(1, 3) == 'cmb' and not S.cmb) then S.cmb = true; Save() end
        elseif (not COMMON[w.name]) then unknown[#unknown + 1] = w.name end
    end
    if (#unknown > 0) then st.unknown, st.unknownAt = unknown, os.clock() end
    if (not up) then
        if (st.open) then st.open, st.items, st.crystal, st.hover = false, nil, nil, nil end
        return
    end
    if (not st.open) then st.open, st.snaps = true, {} end
    st.seenAt = os.clock()
    local snap = Snapshot(wins, Needed())
    table.insert(st.snaps, 1, snap)
    st.snaps[4] = nil
    st.items = ReadItems(snap)
    st.crystal = ReadCrystal(snap)
    if (st.crystal == nil and #S.crystal == 0) then
        -- Not learned yet: the crystal last picked in the item list.
        local ok, id = pcall(function() return C.Mem():GetInventory():GetSelectedItemId() end)
        if (ok and IsCrystal(id)) then st.hover = id end
    end
end

-- Keeps the places that held this synth's items; looks for new ones when none did.
local function Learn(l)
    if (os.clock() - st.seenAt > 3 or #st.snaps == 0) then
        -- A synth with no menu we know by name: remember the one that was up, for the next time.
        if (not S.cmb and os.clock() - st.unknownAt < 1 and #st.unknown == 1) then S.names = { st.unknown[1] }; Save() end
        return
    end
    local shapes = Shapes(l)
    local keep = {}
    for _, snap in ipairs(st.snaps) do
        for _, c in ipairs(S.items) do if (Fits(c, snap, shapes)) then keep[#keep + 1] = c end end
        if (#keep > 0) then break end
    end
    local had = #S.items
    if (#keep == 0 and #l.ids >= 2) then
        for _, snap in ipairs(st.snaps) do
            keep = FindItems(snap, l)
            if (#keep > 0) then break end
        end
    elseif (#keep == 0) then keep = S.items end -- one item alone says too little to start over
    S.items = keep
    local ck = {}
    for _, snap in ipairs(st.snaps) do
        for _, c in ipairs(S.crystal) do if (snap[c.r] and Num(snap[c.r], c.o, 2) == l.crystal) then ck[#ck + 1] = c end end
        if (#ck == 0) then ck = FindCrystal(snap, l.crystal) end
        if (#ck > 0) then break end
    end
    S.crystal = ck
    S.tried = #S.items == 0 and (S.tried or 0) + 1 or nil
    if (had ~= #S.items or #S.items == 0 or #ck > 0) then Save() end
end
function M.packet_out(e)
    if (e.id ~= 0x096 or e.blocked) then return end
    local d = e.data
    local n = (d ~= nil) and d:byte(0x09 + 1) or nil
    if (n == nil or n < 1 or n > 8 or #d < 0x1A + 8) then return end
    local l = { crystal = C.U16(d, 0x06), ids = {}, idx = {} }
    for i = 0, n - 1 do l.ids[i + 1] = C.U16(d, 0x0A + i * 2); l.idx[i + 1] = d:byte(0x1A + i + 1) end
    local ok, err = pcall(Learn, l)
    if (not ok) then info.modErrors['im_synthmenu.lua:learn'] = tostring(err) end
end

local nextAt = 0
function M.present()
    if (os.clock() < nextAt) then return end
    nextAt = os.clock() + 0.15
    if (not info.settings.Tab('Synthesis') or not C.InGame()) then st.open = false; return end
    local ok, err = pcall(Poll)
    if (not ok) then st.open = false; info.modErrors['im_synthmenu.lua:poll'] = tostring(err) end
end

info.synthMenu = {
    IsOpen = function() return st.open end,
    Items = function() return st.items end,
    Crystal = function() return st.crystal or st.hover end,
    Learned = function() return #S.items > 0 end,
    Tried = function() return S.tried or 0 end, -- synths the items couldn't be found for
    Works = function() return ffi ~= nil and (manager ~= nil or focus ~= nil) end,
    Forget = function() S.items, S.crystal, S.names, S.tried = {}, {}, {}, nil; Save() end,
    -- /info recipes debug
    Describe = function()
        local t = { 'reads: ' .. (ffi and 'ok' or 'no') .. ', window list: ' .. (manager and 'ok' or 'not found') .. ', focus: ' .. (focus and 'ok' or 'not found') }
        local n = {}
        for i, w in ipairs(Windows()) do n[i] = w.name end
        t[2] = 'open menus: ' .. (#n > 0 and table.concat(n, ', ') or 'none') .. '; synthesis menu ' .. (st.open and 'open' or 'closed')
        local c, x = S.items[1], S.crystal[1]
        t[3] = 'items: ' .. (c and string.format('%s +0x%X step %d (%s%d), %d places', c.r, c.o, c.s, c.k, c.w, #S.items) or ('not learned, ' .. (S.tried or 0) .. ' tries'))
            .. '; crystal: ' .. (x and string.format('%s +0x%X, %d places', x.r, x.o, #S.crystal) or 'not learned')
        t[4] = 'now: ' .. (st.items and (#st.items .. ' items ' .. table.concat(st.items, ' ')) or 'items unknown') .. ', crystal ' .. tostring(st.crystal or st.hover)
        return t
    end,
}
return M
end
