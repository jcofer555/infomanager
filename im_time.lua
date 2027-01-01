-- InfoManager: Vana'diel clock / compass window, Vana Time tab (pyogenes-style timers: days, moon,
-- guild hours, airships and ferry), Weather tab and the Highwind section of the Resets tab.
return function(info, ctx)
local imgui = require('imgui')
local C = info.C
local M = {}

local S = C.Load('clock_settings.lua') or {}
S.clock = S.clock or { on = false, compass = true, earth = true, moon = true, scale = 1.0, x = 300, y = 60, offset = 0, flip = false, bg = 0.55 }
S.highwind = S.highwind or {} -- [airship] = os.time() of the last kill you recorded
-- (The AM / PM fix is removed: re-import the last helper file once so times are as reported.)
if (S.hwFixed ~= nil) then S.hwLastFile = nil end
S.hwFixed = nil
local function Save() C.Save('clock_settings.lua', S) end

local WEATHER = { [0] = 'Clear', 'Sunshine', 'Clouds', 'Fog', 'Hot Spell', 'Heat Wave', 'Rain', 'Squall', 'Dust Storm',
    'Sand Storm', 'Wind', 'Gales', 'Snow', 'Blizzards', 'Thunder', 'Thunderstorms', 'Auroras', 'Stellar Glare', 'Gloom', 'Darkness' }
local WEATHER_ELEMENT = { [4] = 'Fire', [5] = 'Fire', [6] = 'Water', [7] = 'Water', [8] = 'Earth', [9] = 'Earth', [10] = 'Wind',
    [11] = 'Wind', [12] = 'Ice', [13] = 'Ice', [14] = 'Thunder', [15] = 'Thunder', [16] = 'Light', [17] = 'Light', [18] = 'Dark', [19] = 'Dark' }

-- Guild hours (Vana'diel time) and holidays, from LandSandBoat's guild shop data.
local GUILDS = {
    { 'Alchemy', 8, 23, 7 }, { 'Bonecraft', 8, 23, 4 }, { 'Clothcraft', 6, 21, 1 }, { 'Cooking', 5, 20, 8 },
    { 'Fishing', 3, 18, 6 }, { 'Goldsmithing', 8, 23, 5 }, { 'Leathercraft', 3, 18, 5 }, { 'Smithing', 8, 23, 3 },
    { 'Woodworking', 6, 21, 1 }, { 'Tenshodo', 1, 23, 5 },
}
-- Transport schedules (Vana'diel time) from the HorizonXI wiki; each repeats every `cycle` hours.
local function T(h, m) return h * 60 + m end
local ROUTES = {
    { name = 'Airship Bastok - Jeuno', cycle = 6, ev = { { 'Arrives Bastok', T(0, 13) }, { 'Departs Bastok', T(1, 12) }, { 'Arrives Jeuno', T(3, 11) }, { 'Departs Jeuno', T(4, 14) } } },
    { name = 'Airship San d\'Oria - Jeuno', cycle = 6, ev = { { 'Arrives San d\'Oria', T(3, 10) }, { 'Departs San d\'Oria', T(4, 12) }, { 'Arrives Jeuno', T(6, 11) }, { 'Departs Jeuno', T(7, 13) } } },
    { name = 'Airship Windurst - Jeuno', cycle = 6, ev = { { 'Arrives Windurst', T(4, 47) }, { 'Departs Windurst', T(5, 43) }, { 'Arrives Jeuno', T(7, 41) }, { 'Departs Jeuno', T(8, 43) } } },
    { name = 'Airship Kazham - Jeuno', cycle = 6, ev = { { 'Arrives Kazham', T(1, 48) }, { 'Departs Kazham', T(2, 42) }, { 'Arrives Jeuno', T(4, 49) }, { 'Departs Jeuno', T(5, 37) } } },
    { name = 'Ferry Selbina - Mhaura', cycle = 8, ev = { { 'Arrives (boarding) both ports', T(22, 40) }, { 'Departs Selbina and Mhaura', T(0, 0) } } },
}
local AIRSHIPS = { 'Bastok', 'San d\'Oria', 'Windurst', 'Kazham' }

-- Real seconds until the next occurrence of a repeating Vana'diel event.
local function NextEvent(minuteOfDay, cycleHours, now)
    local v = C.Vana(now)
    local cur = v.secOfDay / 60
    local cyc = cycleHours * 60
    local diff = (minuteOfDay % cyc) - (cur % cyc)
    while (diff <= 0) do diff = diff + cyc end
    return diff * 60 / 25
end
local function VanaClock(v) return string.format('%02d:%02d', v.hour, v.min) end
local function LocalTime(t) return os.date('%a %H:%M', t) end

-- ----- weather -----
local W = { data = nil, err = nil, zone = nil, days = { 16 }, kind = 0, all = false }
local function WeatherData()
    if (W.data == nil and W.err == nil) then
        W.data = C.LoadData('weather_data.lua')
        if (W.data == nil) then W.err = 'weather_data.lua was not found next to infomanager.lua.' end
    end
    return W.data
end
local function WeatherOn(zone, vday)
    local wd = WeatherData()
    local z = wd and wd[zone]
    if (z == nil) then return nil end
    local idx = ((vday + 720) % 2160) + 1
    local c = z[2]:byte(idx)
    if (c == nil) then return nil end
    return z[1][c - 47]
end
M.WeatherOn = WeatherOn

-- ----- clock window -----
-- Options (Settings > Clock): layout, which lines show, 12 / 24 hour local time, coordinates,
-- compass style and size, colors. It drops behind other windows (never pulls itself to the
-- front) and hides while a game menu, the map or a cutscene is up, so it never covers them.
-- At the character select screen it keeps showing (Vana'diel time needs no character).
local DIRS = { 'N', 'NE', 'E', 'SE', 'S', 'SW', 'W', 'NW' }
local DAY_ELEMENT = { 'Fire', 'Earth', 'Water', 'Wind', 'Ice', 'Lightning', 'Light', 'Dark' }
local CDEF = { layout = 'stacked', vdate = false, dayElement = false, sec = false, h12 = false, coords = false, xyz = false, cfollow = false,
    zone = false, cstyle = 'ring', csize = 22, ctext = true, cneedle = { 1.0, 0.85, 0.25, 1 }, cring = { 1, 1, 1, 0.65 },
    cnorth = { 1.0, 0.45, 0.45, 1 }, text = { 1, 1, 1, 1 }, hideMenus = true, hideSmall = true, lock = false, mwater = true }
for k, v in pairs(CDEF) do if (S.clock[k] == nil) then S.clock[k] = v end end

-- Game menu / cutscene detection (memory signatures by Velyn, as used by XIUI).
local G = { menu = nil, event = nil }
pcall(function()
    G.menu = ashita.memory.find('FFXiMain.dll', 0, '8B480C85C974??8B510885D274??3B05', 16, 0)
    G.event = ashita.memory.find('FFXiMain.dll', 0, 'A0????????84C0741AA1????????85C0741166A1????????663B05????????0F94C0C3', 0, 0)
end)
local IGNORED_MENUS = { inline = true, playermo = true, chatctrl = true, magselec = true, magic = true, abiselec = true,
    ability = true, mount = true, mcr1pall = true, mcr2pall = true, mcr1long = true, mcr2long = true }
local function MenuShort()
    if (G.menu == nil or G.menu == 0) then return '' end
    local sub = ashita.memory.read_uint32(G.menu)
    if (sub == 0) then return '' end
    local v = ashita.memory.read_uint32(sub)
    if (v == 0) then return '' end
    local hdr = ashita.memory.read_uint32(v + 4)
    if (hdr == 0) then return '' end
    local n = ashita.memory.read_string(hdr + 0x46, 16):gsub('%z', ''):gsub('%s+$', '')
    return n:match('^menu%s+(.+)') or n
end
info.MenuShort = function() local ok, m = pcall(MenuShort); return ok and m or '' end
local function GameUiUp()
    local ok, r = pcall(function()
        local m = MenuShort()
        -- Every game menu counts (the target menu with Chat / Magic / Abilities too), except the chat
        -- input line. "Not for small menus" goes back to XIUI's list, which skips the combat menus.
        if (m ~= '' and m ~= 'inline' and (S.clock.hideSmall ~= false or not IGNORED_MENUS[m])) then return true end
        if (G.event ~= nil and G.event ~= 0) then
            local ptr = ashita.memory.read_uint32(G.event + 1)
            if (ptr ~= 0 and ashita.memory.read_uint8(ptr) == 1) then return true end
        end
        return false
    end)
    return ok and r == true
end
M.GameUiUp = GameUiUp

local function MyIndex()
    local ok, idx = pcall(function() return C.Mem():GetParty():GetMemberTargetIndex(0) end)
    return ok and idx or nil
end
local function Heading()
    local ok, h = pcall(function() return C.Mem():GetEntity():GetHeading(MyIndex()) end)
    if (not ok or h == nil) then return nil end
    local deg = (90 + h * 180 / math.pi) % 360
    if (S.clock.flip) then deg = (360 - deg) % 360 end
    deg = (deg + (S.clock.offset or 0)) % 360
    return deg
end
local function Coords()
    local ok, x, y, z = pcall(function()
        local e, i = C.Mem():GetEntity(), MyIndex()
        return e:GetLocalPositionX(i), e:GetLocalPositionY(i), e:GetLocalPositionZ(i)
    end)
    if (not ok or x == nil) then return nil end
    return x, y, z
end
-- Map grid square like the game's <pos> ("J-5"). Uses the game's own map table and floor
-- check (the same way the boussole map addon does), so it matches the in-game map.
local GRID = { tried = false, tbl = 0, ffn = nil, fthis = 0, zone = -1, floors = nil, t = 0, txt = nil }
pcall(function()
    local ffi = require('ffi')
    pcall(ffi.cdef, 'typedef int32_t (__thiscall* imFloorFn)(void* pThis, float X, float Y, float Z);')
    GRID.ffi = ffi
end)
local function GridInit()
    GRID.tried = true
    local a = ashita.memory.find('FFXiMain.dll', 0, '8A0D????????5333C05684C95774??8A5424188B7424148B7C2410B9', 0, 0)
    if (a ~= nil and a ~= 0) then GRID.tbl = ashita.memory.read_uint32(a + 0x1C) end
    local f = ashita.memory.find('FFXiMain.dll', 0, '8B542408568D4424108BF18B4C2410508B44240C', 0, 0)
    local t = ashita.memory.find('FFXiMain.dll', 0, '8B7424148B4424108B7C240C8B0D', 0x0E, 0)
    if (GRID.ffi and f ~= nil and f ~= 0 and t ~= nil and t ~= 0) then
        GRID.ffn = GRID.ffi.cast('imFloorFn', f)
        GRID.fthis = t
    end
end
local function S8(v, half) if (v >= half) then return v - half * 2 end return v end
local function GridEntry(i)
    local b = GRID.tbl + i * 0x0E
    return { zone = ashita.memory.read_uint16(b), floor = ashita.memory.read_uint8(b + 2),
        scale = S8(ashita.memory.read_uint8(b + 5), 0x80),
        ox = S8(ashita.memory.read_uint16(b + 0x0A), 0x8000), oy = S8(ashita.memory.read_uint16(b + 0x0C), 0x8000) }
end
-- All map entries for one zone, by floor id (built once per zone).
local function GridFloors(zone)
    if (GRID.zone == zone and GRID.floors) then return GRID.floors end
    local floors, first, bad = {}, nil, 0
    for i = 0, 4000 do
        local e = GridEntry(i)
        if (e.zone > 1023) then bad = bad + 1; if (bad > 3) then break end else bad = 0 end
        if (e.zone == zone and floors[e.floor] == nil) then
            floors[e.floor] = e
            first = first or e
        end
    end
    floors.first = first
    GRID.zone, GRID.floors = zone, floors
    return floors
end
local function GridText(x, y, z)
    if (not GRID.tried) then pcall(GridInit) end
    if (GRID.tbl == 0) then return nil end
    local zone = C.ZoneId()
    if (zone == nil) then return nil end
    local floors = GridFloors(zone)
    local e
    if (GRID.ffn and GRID.fthis ~= 0) then
        local okF, fl = pcall(function()
            local this = ashita.memory.read_uint32(ashita.memory.read_uint32(GRID.fthis))
            if (this == 0) then return nil end
            return tonumber(GRID.ffn(GRID.ffi.cast('void*', this), x, z, y)) -- game order: x, height, y
        end)
        if (okF and fl ~= nil) then e = floors[fl] end
    end
    e = e or floors.first
    if (e == nil or e.scale == 0) then return nil end
    local k = 512.0 * math.abs(e.scale) / 2560.0
    local mx, my = x * k, -(y * k)
    local gx = math.floor((mx - e.ox - 16) / 32)
    local gy = math.floor((my - e.oy - 16) / 32) + 1
    gx = math.max(0, math.min(25, gx))
    return string.format('%s-%d', string.char(65 + gx), gy)
end
local function Grid(x, y, z)
    local now = os.clock()
    if (now - GRID.t < 0.25 and GRID.txt ~= nil) then return GRID.txt end
    GRID.t = now
    local ok, t = pcall(GridText, x, y, z)
    GRID.txt = ok and t or nil
    return GRID.txt
end
M.Grid = Grid
info.MapGrid = Grid -- used by the Friends tab (shared locations)
local function U32(c) return imgui.GetColorU32(c) end
local function Cursor()
    local px, py = imgui.GetCursorScreenPos()
    if (type(px) == 'table') then px, py = px.x or px[1], px.y or px[2] end
    return px, py
end
local function TextSize(t)
    local w, h = imgui.CalcTextSize(t)
    if (type(w) == 'table') then w, h = w.x or w[1], w.y or w[2] end
    return w or 0, h or 14
end

-- Compass drawings. deg = facing, 0 = north, clockwise.
local function DrawRing(c, deg)
    local dl = imgui.GetWindowDrawList()
    local px, py = Cursor()
    local r = c.csize or 22
    local cx, cy = px + r + 6, py + r + 6
    dl:AddCircleFilled({ cx, cy }, r + 2, U32({ 0, 0, 0, 0.35 }), 32)
    dl:AddCircle({ cx, cy }, r, U32(c.cring), 32, 1.5)
    -- Ticks every 45 degrees (longer at N / E / S / W) and the four letters. North up: they stay
    -- fixed and the arrow turns. Turn with me: the ring turns and the arrow always points up.
    local rot = c.cfollow and -deg or 0
    for i = 0, 7 do
        local a = (i * 45 + rot - 90) * math.pi / 180
        local inner = (i % 2 == 0) and r * 0.72 or r * 0.84
        dl:AddLine({ cx + math.cos(a) * inner, cy + math.sin(a) * inner }, { cx + math.cos(a) * r, cy + math.sin(a) * r }, U32(c.cring), 1.2)
    end
    for i, l in ipairs({ 'N', 'E', 'S', 'W' }) do
        local a = ((i - 1) * 90 + rot - 90) * math.pi / 180
        local tw, th = TextSize(l)
        local lr = r + 9 * (info.textScale or 1)
        dl:AddText({ cx + math.cos(a) * lr - tw / 2, cy + math.sin(a) * lr - th / 2 }, U32(l == 'N' and c.cnorth or c.cring), l)
    end
    -- Arrow for where you face.
    local a = ((c.cfollow and 0 or deg) - 90) * math.pi / 180
    local tip = { cx + math.cos(a) * (r - 3), cy + math.sin(a) * (r - 3) }
    local wing = r * 0.28
    local back = { cx - math.cos(a) * r * 0.35, cy - math.sin(a) * r * 0.35 }
    local l = { cx + math.cos(a + 2.5) * wing, cy + math.sin(a + 2.5) * wing }
    local rr = { cx + math.cos(a - 2.5) * wing, cy + math.sin(a - 2.5) * wing }
    dl:AddTriangleFilled(tip, l, back, U32(c.cneedle))
    dl:AddTriangleFilled(tip, back, rr, U32(c.cneedle))
    dl:AddCircleFilled({ cx, cy }, 2.5, U32(c.cneedle), 12)
    imgui.Dummy({ r * 2 + 12 + 10 * (info.textScale or 1), r * 2 + 12 + 10 * (info.textScale or 1) })
end
local function DrawNeedle(c, deg)
    local dl = imgui.GetWindowDrawList()
    local px, py = Cursor()
    local r = c.csize or 22
    local cx, cy = px + r + 4, py + r + 2
    dl:AddCircle({ cx, cy }, r, U32(c.cring), 24, 1.5)
    local a = ((c.cfollow and 0 or deg) - 90) * math.pi / 180
    dl:AddLine({ cx, cy }, { cx + math.cos(a) * (r - 3), cy + math.sin(a) * (r - 3) }, U32(c.cneedle), 2.5)
    local na = ((c.cfollow and -deg or 0) - 90) * math.pi / 180
    local tw, th = TextSize('N')
    dl:AddText({ cx + math.cos(na) * (r - th * 0.6) - tw / 2, cy + math.sin(na) * (r - th * 0.6) - th / 2 }, U32(c.cnorth), 'N')
    imgui.Dummy({ r * 2 + 8, r * 2 + 6 })
end
-- A strip like a modern game's heading bar: the letters slide past a center mark.
local function DrawTape(c, deg)
    local dl = imgui.GetWindowDrawList()
    local px, py = Cursor()
    local sc = info.textScale or 1
    local w, h = (c.csize or 22) * 8, 22 * sc
    dl:AddRectFilled({ px, py }, { px + w, py + h }, U32({ 0, 0, 0, 0.35 }), 3)
    local perDeg = w / 180 -- show 180 degrees across
    local mid = px + w / 2
    for mark = -180, 540, 15 do
        local d = mark - deg
        while (d < -180) do d = d + 360 end
        while (d > 180) do d = d - 360 end
        local x = mid + d * perDeg
        if (x >= px + 2 and x <= px + w - 2 and mark % 15 == 0 and mark >= 0 and mark < 360) then
            local idx = (mark % 45 == 0) and (mark / 45 + 1) or nil
            if (idx) then
                local l = DIRS[idx]
                local tw = TextSize(l)
                dl:AddText({ x - tw / 2, py + 2 }, U32(l == 'N' and c.cnorth or c.cring), l)
            else
                dl:AddLine({ x, py + h - 7 * sc }, { x, py + h - 2 }, U32(c.cring), 1)
            end
        end
    end
    dl:AddTriangleFilled({ mid - 5 * sc, py + h }, { mid + 5 * sc, py + h }, { mid, py + h - 7 * sc }, U32(c.cneedle))
    imgui.Dummy({ w, h + 2 })
end

-- The old option that unloaded Ashita's "clock" addon is gone (the user asked to stop it). If it
-- had unloaded that addon, load it back once.
local otherChecked = false
local function RestoreOtherClock()
    otherChecked = true
    S.clock.otherClock = nil
    if (not S.otherUnloaded) then return end
    S.otherUnloaded = nil
    Save()
    if (ashita.fs.exists(AshitaCore:GetInstallPath() .. 'addons\\clock\\clock.lua')) then C.Queue('/addon load clock') end
end

if (info.RegisterPos ~= nil) then
    info.RegisterPos('clock', function() return { S.clock.x, S.clock.y, S.clock.b or false } end, function(t)
        if (not tonumber(t[1]) or not tonumber(t[2])) then return end
        S.clock.x, S.clock.y = t[1], t[2]
        S.clock.b = tonumber(t[3]) or nil
        M.clockMoved = false
        Save()
    end)
end
-- The text size used to be c.scale, which also made the compass bigger (and on newer Ashita versions
-- changed nothing but the compass). Now the compass has its own size and the text size is one of the
-- windows' text sizes, so the clock keeps looking the way it did.
C.textFallback['clock'] = function() return S.clock.oldText end
-- Lightsday's Movalpolos Water: how many can be used right now, or 0 and why not. One in your inventory,
-- MP percent below the moon percent (the wiki's own tests are in percent: 689/810 MP worked), no food
-- on, and standing or fighting (items can't be used while resting, mounted or dead).
-- By id: the game's own name for it is "Moval. Water", which is also what /item needs.
local MWATER_ID, MWATER_NAME = 5165, 'Moval. Water'
local function WaterCount(moonPct)
    local okMax, max = pcall(function() return C.Mem():GetPlayer():GetMPMax() end)
    if (okMax and max == 0) then return 0, 'you have no MP on this job.' end
    local okMp, mpp = pcall(function() return C.Mem():GetParty():GetMemberMPPercent(0) end)
    if (not okMp or type(mpp) ~= 'number') then return 0, 'your MP can\'t be read.' end
    if (mpp >= moonPct) then return 0, string.format('your MP is at %d%%, it has to be below %d%%.', mpp, moonPct) end
    if (C.Buffs()[C.BUFF_FOOD]) then return 0, 'you already have a food effect on.' end
    local okSt, st = pcall(function() return C.Mem():GetEntity():GetStatus(MyIndex()) end)
    if (okSt and type(st) == 'number' and st ~= 0 and st ~= 1) then return 0, 'you can\'t use items right now (resting, mounted or knocked out).' end
    local _, per = C.CountItem(MWATER_ID)
    local n = per['Inventory'] or 0
    return n, (n == 0) and 'there is no Movalpolos Water in your inventory.' or nil
end
-- Growing up (Settings > General > Windows), the clock's bottom edge (c.b) stays put instead of its top.
local clockFrames, clockWasDown = 0, nil
local function DrawClock()
    local c = S.clock
    if (not otherChecked) then pcall(RestoreOtherClock) end
    if (tonumber(c.scale) and c.scale ~= 1) then
        if (imgui.SetWindowFontScale ~= nil) then c.oldText = c.scale end
        c.csize = math.max(12, math.min(150, math.floor((c.csize or 22) * c.scale + 0.5)))
        c.scale = 1
        Save()
    end
    if (not c.on) then return end
    local inGame = C.InGame()
    if (inGame and c.hideMenus and GameUiUp()) then return end
    local v = C.Vana()
    local water = (c.mwater ~= false and v.weekday == 7)
    local waters, whyNot = 0, nil
    if (water and inGame) then waters, whyNot = WaterCount(v.moonPct) end
    local down = C.GrowsDown('clock')
    if (not M.clockMoved) then clockFrames = 0 end
    clockFrames = clockFrames + 1
    if (not down and not M.clockDrag) then
        -- Held at its bottom edge every frame (by its top until the bottom is known).
        if (c.b ~= nil) then imgui.SetNextWindowPos({ c.x or 300, c.b }, ImGuiCond_Always, { 0, 1 })
        else imgui.SetNextWindowPos({ c.x or 300, c.y or 60 }, ImGuiCond_Always) end
    else
        imgui.SetNextWindowPos({ c.x or 300, c.y or 60 }, M.clockMoved and ImGuiCond_FirstUseEver or ImGuiCond_Always)
    end
    M.clockMoved = true
    local th = info.theme.Push()
    imgui.SetNextWindowBgAlpha(c.bg or 0.55)
    local flags = bit.bor(ImGuiWindowFlags_NoTitleBar, ImGuiWindowFlags_NoResize, ImGuiWindowFlags_AlwaysAutoResize,
        ImGuiWindowFlags_NoScrollbar, ImGuiWindowFlags_NoCollapse, ImGuiWindowFlags_NoSavedSettings, ImGuiWindowFlags_NoFocusOnAppearing,
        ImGuiWindowFlags_NoNav or 0)
    flags = bit.bor(flags, C.Layer('clock')) -- behind other windows by default (Settings > General > Windows)
    if (c.lock) then
        flags = bit.bor(flags, ImGuiWindowFlags_NoMove or 4)
        -- Clicks go through a locked clock, except while the water's Use button is up.
        if (waters == 0) then flags = bit.bor(flags, ImGuiWindowFlags_NoInputs or 0) end
    end
    pcall(info.snap.Before, 'infomanager:clock')
    C.TextBegin('clock')
    if (imgui.Begin('Vana Clock##imclock', { true }, flags)) then
        pcall(info.snap.After, 'infomanager:clock')
        imgui.PushStyleColor(ImGuiCol_Text, c.text)
        local compact = (c.layout == 'compact')
        local function Next() if (compact) then imgui.SameLine(); imgui.TextDisabled('|'); imgui.SameLine() end end
        imgui.Text(VanaClock(v))
        imgui.SameLine()
        imgui.TextColored(C.DAY_COLORS[v.weekday], C.DAYS[v.weekday] .. (c.dayElement and (' (' .. DAY_ELEMENT[v.weekday] .. ')') or ''))
        if (c.vdate) then Next(); imgui.Text(string.format('%d/%02d/%02d', v.year, v.month, v.day)) end
        if (c.moon) then Next(); imgui.Text(string.format('%s %d%%', v.moonName, v.moonPct)) end
        if (c.earth) then
            Next()
            local fmt = c.h12 and (c.sec and '%I:%M:%S %p' or '%I:%M %p') or (c.sec and '%H:%M:%S' or '%H:%M')
            imgui.TextDisabled((os.date(fmt):gsub('^0', '')) .. ' local')
        end
        if (inGame and c.zone) then Next(); imgui.Text(C.ZoneName(C.ZoneId()) or '') end
        if (inGame and (c.coords or c.xyz)) then
            local x, y, z = Coords()
            if (x ~= nil) then
                if (c.coords) then
                    local g = Grid(x, y, z)
                    if (g ~= nil) then Next(); imgui.Text('(' .. g .. ')') end
                end
                if (c.xyz) then Next(); imgui.Text(string.format('X %.1f  Y %.1f  Z %.1f', x, y, z)) end
            end
        end
        if (c.compass and inGame) then
            local deg = Heading()
            if (deg ~= nil) then
                local dir = DIRS[math.floor(((deg + 22.5) % 360) / 45) + 1]
                if (c.ctext or c.cstyle == 'text') then Next(); imgui.Text(string.format('Facing %-2s %3d', dir, math.floor(deg))) end
                if (c.cstyle ~= 'text') then
                    if (compact) then imgui.SameLine() end
                    local f = (c.cstyle == 'needle' and DrawNeedle) or (c.cstyle == 'tape' and DrawTape) or DrawRing
                    if (not pcall(f, c, deg)) then imgui.Dummy({ 1, 1 }) end
                end
            end
        end
        -- Lightsday: Movalpolos Water's Refresh works while your MP % is below the moon phase % (HorizonXI
        -- wiki). On its own rows under everything else, so the clock never gets wider for it.
        if (water) then
            C.Green('Movalpolos Water (Lightsday)')
            C.Tip('On Lightsday, Movalpolos Water (30 min) gives Refresh while your MP percent is\nbelow the current moon phase (' .. v.moonPct .. '%). HorizonXI wiki: "Refresh will proc when your MP is\nless than the current moon phase on Lightsday."')
            C.Green(string.format('MP < %d%%', v.moonPct))
            if (whyNot ~= nil) then C.Tip('No Use button now: ' .. (whyNot:gsub('%%', '%%%%'))) end
            -- A small Use button, only while one can be used (WaterCount).
            if (waters > 0) then
                imgui.SameLine()
                if (imgui.SmallButton('Use##clkmwuse')) then C.Queue('/item "' .. MWATER_NAME .. '" <me>') end
                C.Tip('Drink a Movalpolos Water now (you have ' .. waters .. ' in your inventory).')
            end
        end
        imgui.PopStyleColor(1)
        -- Remember where it was dragged to (only after a mouse press on the clock itself, so
        -- nothing else can move it between reloads).
        if (imgui.IsMouseDown(0) and info.HoveredHere ~= nil and info.HoveredHere()) then M.clockDrag = true end
        local dropped = M.clockDrag and not imgui.IsMouseDown(0)
        if (dropped or (not M.clockDrag and clockFrames > 3)) then
            local okP, wx, wy = pcall(imgui.GetWindowPos)
            local okH, wh = pcall(imgui.GetWindowHeight)
            if (okP and type(wx) == 'table') then wx, wy = wx.x or wx[1], wx.y or wx[2] end
            if (okP and okH and wx ~= nil and type(wh) == 'number') then
                local b = wy + wh
                if (dropped) then
                    if (math.abs(wx - (c.x or 0)) > 0.5 or math.abs(wy - (c.y or 0)) > 0.5) then
                        c.x, c.y, c.b = wx, wy, b
                        Save()
                    end
                else
                    -- The edge that moves is kept current, so changing the direction leaves the clock in place.
                    local first = (c.b == nil)
                    if (down or first) then c.b = b end
                    if (not down) then c.y = wy end
                    if (first or (clockWasDown ~= nil and clockWasDown ~= down)) then Save() end
                    clockWasDown = down
                end
            end
        end
        if (dropped) then M.clockDrag = false end
    end
    imgui.End()
    C.TextEnd()
    info.theme.Pop(th)
end
-- (There used to be an alert here for when Highwind can spawn; removed at the user's ask.)
S.hwAlert, S.hwAlerted = nil, nil
if (S.hwWatchAuto == nil) then S.hwWatchAuto = true end -- clipboard helper starts with the addon

-- Seconds until an airship's Highwind can spawn (0 or less = now), nil = no kill time. For the To-Do lists.
info.HighwindLeft = function(a)
    local k = S.highwind[a]
    return k and (k + 4 * 3600 - os.time()) or nil
end
-- Each airship's "can spawn" countdown can also be a timer (Timers tab and its on-screen list): only
-- with S.hwTimers on (Resets tab, off by default; user's ask). Off, or the Resets tab hidden: removed.
local hwSyncAt = -10
local function SyncHighwindTimers(on)
    if (info.timers == nil or os.clock() - hwSyncAt < 2) then return end
    hwSyncAt = os.clock()
    for _, a in ipairs(AIRSHIPS) do
        local k = S.highwind[a]
        if (on and S.hwTimers and k ~= nil) then info.timers.Set('hw:' .. a, 'Highwind ' .. a, k + 4 * 3600, 4 * 3600)
        else info.timers.Remove('hw:' .. a) end
    end
end
local resetsWas = nil
M.present = function()
    DrawClock()
    -- Highwind belongs to the Resets tab: with it off, no imports, timers or clipboard helper.
    local on = info.settings.Tab('Resets')
    if (on ~= resetsWas) then
        if (resetsWas ~= nil) then
            if (not on and M.StopWatch ~= nil) then pcall(function() if (M.WatchAlive()) then M.StopWatch() end end)
            elseif (on and S.hwWatchAuto and M.StartWatch ~= nil) then pcall(function() if (not M.WatchAlive()) then M.StartWatch() end end) end
        elseif (not on and M.StopWatch ~= nil) then
            pcall(function() if (M.WatchAlive()) then M.StopWatch() end end) -- started with the addon, but the tab is off
        end
        resetsWas = on
    end
    if (on) then
        if (M.CheckHighwindFile) then pcall(M.CheckHighwindFile) end
    end
    pcall(SyncHighwindTimers, on)
    pcall(C.AlertPresent)
end

-- Game time and local time at the top of the Character Info window, on their own row under the Character picker, so they show on
-- every tab (user's ask). 12 hour and Seconds on Settings > Clock are used here too.
info.DrawHeaderTime = function()
    local v, c = C.Vana(), S.clock
    imgui.Text('Game ' .. VanaClock(v))
    imgui.SameLine()
    imgui.TextColored(C.DAY_COLORS[v.weekday], C.DAYS[v.weekday])
    imgui.SameLine(0, 16)
    local t = os.date(c.h12 and (c.sec and '%I:%M:%S %p' or '%I:%M %p') or (c.sec and '%H:%M:%S' or '%H:%M'))
    imgui.Text('Local ' .. (c.h12 and t:gsub('^0', '') or t))
    C.Tip('Your computer\'s time. 12 hour and seconds are on Settings > Clock.')
end

-- ----- Vana Time tab -----
local function DrawTimers()
    local now = os.time()
    local v = C.Vana(now)
    imgui.Text(string.format('Vana\'diel: %d/%02d/%02d  %s', v.year, v.month, v.day, VanaClock(v)))
    imgui.SameLine()
    imgui.TextColored(C.DAY_COLORS[v.weekday], C.DAYS[v.weekday])
    imgui.Text(string.format('Moon: %s %d%% (%s)', v.moonName, v.moonPct, v.waxing and 'waxing' or 'waning'))
    local nextDay = (86400 - v.secOfDay) / 25
    imgui.TextDisabled(string.format('Next day in %s  |  local time %s', C.FmtDuration(nextDay), os.date('%H:%M:%S')))
    -- Next full / new moon (start of the 90%+ / 10%- window).
    local dayStart = now - v.secOfDay / 25
    local fullIn, newIn
    for i = 1, 84 do
        local t = dayStart + i * 3456
        local vv = C.Vana(t + 1)
        if (fullIn == nil and vv.moonName == 'Full Moon') then fullIn = t end
        if (newIn == nil and vv.moonName == 'New Moon') then newIn = t end
    end
    if (v.moonName ~= 'Full Moon' and fullIn) then imgui.Text('Next Full Moon: ' .. LocalTime(fullIn) .. ' (in ' .. C.FmtDuration(fullIn - now) .. ')') end
    if (v.moonName ~= 'New Moon' and newIn) then imgui.Text('Next New Moon: ' .. LocalTime(newIn) .. ' (in ' .. C.FmtDuration(newIn - now) .. ')') end
    imgui.Separator()
    if (imgui.CollapsingHeader('Upcoming days', ImGuiTreeNodeFlags_DefaultOpen)) then
        if (imgui.BeginTable('##vtdays', 4, bit.bor(ImGuiTableFlags_RowBg, ImGuiTableFlags_Borders))) then
            imgui.TableSetupColumn('Day'); imgui.TableSetupColumn('Moon'); imgui.TableSetupColumn('Starts (local)'); imgui.TableSetupColumn('In')
            local rows = {}
            for i = 0, 15 do
                local t = dayStart + i * 3456
                rows[#rows + 1] = { i = i, t = t, vv = C.Vana(t + 1) }
            end
            local function ByTime(r) return r.t end
            info.SortRows(rows, info.SortHeader('vtdays', { 'Day', 'Moon', 'Starts (local)', 'In' }),
                { function(r) return r.vv.weekday end, function(r) return r.vv.moonPct end, ByTime, ByTime })
            for _, r in ipairs(rows) do
                local i, t, vv = r.i, r.t, r.vv
                imgui.TableNextRow()
                imgui.TableNextColumn(); imgui.TextColored(C.DAY_COLORS[vv.weekday], C.DAYS[vv.weekday])
                imgui.TableNextColumn(); imgui.Text(string.format('%s %d%%', vv.moonName, vv.moonPct))
                imgui.TableNextColumn(); imgui.Text(LocalTime(t))
                imgui.TableNextColumn(); imgui.Text(i == 0 and 'now' or C.FmtDuration(t - now))
            end
            imgui.EndTable()
        end
    end
    if (imgui.CollapsingHeader('Guild hours', ImGuiTreeNodeFlags_DefaultOpen)) then
        if (imgui.BeginTable('##vtguild', 4, bit.bor(ImGuiTableFlags_RowBg, ImGuiTableFlags_Borders))) then
            imgui.TableSetupColumn('Guild'); imgui.TableSetupColumn('Hours'); imgui.TableSetupColumn('Holiday'); imgui.TableSetupColumn('Now')
            local rows = {}
            for i, g in ipairs(GUILDS) do rows[i] = g end
            info.SortRows(rows, info.SortHeader('vtguild', { 'Guild', 'Hours', 'Holiday', 'Now' }), { function(g) return g[1] end,
                function(g) return g[2] * 100 + g[3] end, function(g) return g[4] end,
                function(g) -- open ones first (closing soonest), then by when they open, then the ones on holiday
                    if (v.weekday == g[4]) then return 2e6 end
                    if (v.hour >= g[2] and v.hour < g[3]) then return C.SecondsUntilVana(g[3], 0, now) end
                    return 1e6 + C.SecondsUntilVana(g[2], 0, now)
                end })
            for _, g in ipairs(rows) do
                imgui.TableNextRow()
                imgui.TableNextColumn(); imgui.Text(g[1])
                imgui.TableNextColumn(); imgui.Text(string.format('%02d:00-%02d:00', g[2], g[3]))
                imgui.TableNextColumn(); imgui.Text(C.DAYS[g[4]])
                imgui.TableNextColumn()
                local holiday = v.weekday == g[4]
                local open = (not holiday) and v.hour >= g[2] and v.hour < g[3]
                if (open) then
                    C.Green('Open, closes in ' .. C.FmtDuration(C.SecondsUntilVana(g[3], 0, now)))
                elseif (holiday) then
                    C.Red('Holiday (' .. C.FmtDuration(nextDay) .. ' left)')
                else
                    local s = C.SecondsUntilVana(g[2], 0, now)
                    local tomorrowHoliday = (v.weekday % 8) + 1 == g[4] and v.hour >= g[3]
                    if (tomorrowHoliday) then C.Red('Closed (holiday next)') else C.Orange('Closed, opens in ' .. C.FmtDuration(s)) end
                end
            end
            imgui.EndTable()
        end
    end
    if (imgui.CollapsingHeader('Airships and ferry', ImGuiTreeNodeFlags_DefaultOpen)) then
        if (imgui.BeginTable('##vtair', 5, bit.bor(ImGuiTableFlags_RowBg, ImGuiTableFlags_Borders))) then
            imgui.TableSetupColumn('Route'); imgui.TableSetupColumn('Event'); imgui.TableSetupColumn('Vana\'diel time')
            imgui.TableSetupColumn('In'); imgui.TableSetupColumn('Local time')
            local rows = {}
            for _, r in ipairs(ROUTES) do
                for _, e in ipairs(r.ev) do rows[#rows + 1] = { r = r, e = e, s = NextEvent(e[2], r.cycle, now) } end
            end
            local function BySoon(x) return x.s end
            info.SortRows(rows, info.SortHeader('vtair', { 'Route', 'Event', 'Vana\'diel time', 'In', 'Local time' }), { function(x) return x.r.name end,
                function(x) return x.e[1] end, function(x) return x.e[2] % (x.r.cycle * 60) end, BySoon, BySoon })
            for _, x in ipairs(rows) do
                local r, e, s = x.r, x.e, x.s
                imgui.TableNextRow()
                imgui.TableNextColumn(); imgui.Text(r.name)
                imgui.TableNextColumn(); imgui.Text(e[1])
                imgui.TableNextColumn(); imgui.Text(string.format('%02d:%02d', math.floor((e[2] % (r.cycle * 60)) / 60), e[2] % 60))
                imgui.TableNextColumn(); imgui.Text(C.FmtDuration(s))
                imgui.TableNextColumn(); imgui.Text(os.date('%H:%M', now + s))
            end
            imgui.EndTable()
        end
        imgui.TextDisabled('Vana\'diel times from the HorizonXI wiki schedules; they repeat every 6 hours (ferry every 8).')
    end
end

-- ----- Weather tab -----
local function ZoneList()
    if (W.zones ~= nil) then return W.zones end
    local wd = WeatherData()
    W.zones = {}
    if (wd == nil) then return W.zones end
    for id in pairs(wd) do
        local n = C.ZoneName(id)
        if (n ~= nil and n ~= '' and n ~= 'unknown' and not n:find('^Zone ')) then W.zones[#W.zones + 1] = { id = id, name = n } end
    end
    table.sort(W.zones, function(a, b) return a.name < b.name end)
    return W.zones
end
local function WeatherText(t)
    if (t == nil) then return '-' end
    local function n(i) return WEATHER[i] or '?' end
    if (t[1] == t[2] and t[2] == t[3]) then return n(t[1]) end
    return string.format('%s / %s / %s', n(t[1]), n(t[2]), n(t[3]))
end
local function DrawWeather()
    if (WeatherData() == nil) then imgui.TextColored({ 1, 0.4, 0.4, 1 }, W.err or 'No weather data'); return end
    local zones = ZoneList()
    if (W.zone == nil) then W.zone = C.ZoneId() end
    local cur = C.ZoneName(W.zone)
    imgui.SetNextItemWidth(info.Px(220))
    if (imgui.BeginCombo('Zone##wxzone', W.all and 'All zones' or cur)) then
        if (imgui.Selectable('All zones (search by weather)##wxall', W.all)) then W.all = true end
        if (imgui.Selectable('My zone##wxmine', false)) then W.all = false; W.zone = C.ZoneId() end
        for _, p in ipairs(info.ABC(zones)) do local z = p[2]
            if (imgui.Selectable(z.name .. '##wxz' .. z.id, (not W.all) and z.id == W.zone)) then W.zone = z.id; W.all = false end
        end
        imgui.EndCombo()
    end
    imgui.SameLine()
    imgui.SetNextItemWidth(info.Px(80))
    imgui.SliderInt('Days##wxdays', W.days, 1, 60)
    local kinds = { 'Any weather', 'Fire', 'Ice', 'Wind', 'Earth', 'Thunder', 'Water', 'Light', 'Dark' }
    W.kind = C.Combo('Element##wxkind', (W.kind or 0) + 1, kinds, 140) - 1
    local wantEl = W.kind > 0 and kinds[W.kind + 1] or nil
    imgui.TextDisabled('Each day shows normal / common / rare weather (about 50% / 35% / 15%). Data: LandSandBoat, as on the wiki.')
    local now = os.time()
    local v = C.Vana(now)
    local dayStart = now - v.secOfDay / 25
    local function hasEl(t)
        if (wantEl == nil) then return true end
        for _, x in ipairs(t) do if (WEATHER_ELEMENT[x] == wantEl) then return true end end
        return false
    end
    local cols = { 'Day', 'Starts (local)', 'Moon', 'Weather' }
    local keys = { function(r) return r.vv.weekday end, function(r) return r.t end, function(r) return r.vv.moonPct end, function(r) return WeatherText(r.wx) end }
    if (W.all) then table.insert(cols, 1, 'Zone'); table.insert(keys, 1, function(r) return r.z.name end) end
    local list = W.all and zones or { { id = W.zone, name = cur } }
    local rows = {}
    for i = 0, W.days[1] - 1 do
        local vday = v.vday + i
        local t = dayStart + i * 3456
        local vv = C.Vana(t + 1)
        for _, z in ipairs(list) do
            local wx = WeatherOn(z.id, vday)
            if (wx ~= nil and (wantEl == nil or hasEl(wx)) and (not W.all or wantEl ~= nil) and #rows < 600) then
                rows[#rows + 1] = { i = i, t = t, vv = vv, z = z, wx = wx }
            end
        end
    end
    if (#rows == 0) then
        info.EmptyTable('##wxtbl', W.all and 'wxall' or 'wxone', cols)
        if (W.all and wantEl == nil) then imgui.TextDisabled('Pick an element to search every zone for it.') end
    elseif (imgui.BeginTable('##wxtbl', W.all and 5 or 4, bit.bor(ImGuiTableFlags_RowBg, ImGuiTableFlags_Borders, ImGuiTableFlags_ScrollY), { 0, 0 })) then
        if (W.all) then imgui.TableSetupColumn('Zone') end
        imgui.TableSetupColumn('Day'); imgui.TableSetupColumn('Starts (local)'); imgui.TableSetupColumn('Moon'); imgui.TableSetupColumn('Weather')
        local st = info.SortHeader(W.all and 'wxall' or 'wxone', cols)
        info.SortRows(rows, st, keys)
        for _, r in ipairs(rows) do
            imgui.TableNextRow()
            if (W.all) then imgui.TableNextColumn(); imgui.Text(r.z.name) end
            imgui.TableNextColumn(); imgui.TextColored(C.DAY_COLORS[r.vv.weekday], C.DAYS[r.vv.weekday])
            imgui.TableNextColumn(); imgui.Text(r.i == 0 and 'now' or LocalTime(r.t))
            imgui.TableNextColumn(); imgui.TextUnformatted(string.format('%d%%', r.vv.moonPct))
            imgui.TableNextColumn(); imgui.Text(WeatherText(r.wx))
        end
        imgui.EndTable()
    end
end

-- ----- Highwind import from the Highwind TOD Bot (Discord) -----
-- Copy the bot's /tod reply in Discord (select it, Ctrl+C) and click Import: each airship's
-- "Last: 12:58 PM" becomes that airship's kill time. A time with no date is taken as the most
-- recent time it was that clock time (today, or yesterday if that's still ahead). A date written
-- out ("December 16, 2026 12:58 PM" or "12/16/2026 12:58 PM") is used as is.
local MONTHS = { january = 1, february = 2, march = 3, april = 4, may = 5, june = 6, july = 7, august = 8,
    september = 9, october = 10, november = 11, december = 12 }
local SHIP_KEYS = { { 'bastok', 'Bastok' }, { 'kazham', 'Kazham' }, { 'san doria', 'San d\'Oria' }, { 'windurst', 'Windurst' } }
local function ParseWhen(txt, now)
    local h, mi, ap = txt:match('(%d%d?):(%d%d)%s*([AaPp])%.?[Mm]')
    local h24 = false
    if (h == nil) then h, mi = txt:match('(%d%d?):(%d%d)'); h24 = true end
    if (h == nil) then return nil end
    h, mi = tonumber(h), tonumber(mi)
    if (not h24) then
        ap = ap:lower()
        if (ap == 'p' and h < 12) then h = h + 12 elseif (ap == 'a' and h == 12) then h = 0 end
    end
    local mon, day, yr = txt:match('(%a+)%s+(%d%d?),%s*(%d%d%d%d)')
    local mnum = mon and MONTHS[mon:lower()]
    if (mnum == nil) then
        local m2, d2, y2 = txt:match('(%d%d?)/(%d%d?)/(%d%d%d%d)')
        if (m2) then mnum, day, yr = tonumber(m2), d2, y2 end
    end
    if (mnum ~= nil) then
        return os.time({ year = tonumber(yr), month = mnum, day = tonumber(day), hour = h, min = mi, sec = 0 })
    end
    local t = os.date('*t', now)
    t.hour, t.min, t.sec = h, mi, 0
    local ts = os.time(t)
    if (ts > now + 60) then ts = ts - 86400 end
    if (txt:lower():find('yesterday', 1, true)) then ts = ts - 86400 end
    return ts
end
function M.ImportHighwind(text)
    if (type(text) ~= 'string' or text == '') then return 0, 'Nothing to import: copy the bot\'s message first.' end
    local now = os.time()
    -- Discord's Copy Text gives timestamps as <t:1797716743:t> (exact Unix time): keep the number.
    local flat = text:gsub('\r', ''):gsub('<t:(%d+)[^>]*>', ' epoch%1 ')
    local low = flat:lower():gsub('[^%w:/,%s]', '')
    local found = 0
    for _, sk in ipairs(SHIP_KEYS) do
        local s1 = low:find(sk[1], 1, true)
        if (s1 ~= nil) then
            -- The part after this airship's name, up to the next airship's name.
            local stop = #low + 1
            for _, o in ipairs(SHIP_KEYS) do
                local s2 = low:find(o[1], s1 + #sk[1], true)
                if (s2 ~= nil and s2 < stop) then stop = s2 end
            end
            local seg = low:sub(s1, stop - 1)
            local last = seg:match('last%s*:?%s*(.-)%s*next') or seg:match('last%s*:?%s*(.*)')
            local ep = last and tonumber(last:match('epoch(%d+)'))
            local ts = ep or (last and ParseWhen(last, now))
            -- A time read from text that is in the future (AM / PM swapped, say) is left out.
            -- An exact Discord time is kept as reported, even a future one (the TOD Bot shows it that way too).
            if (ts ~= nil and (ep ~= nil or ts <= now + 60)) then
                S.highwind[sk[2]] = ts
                found = found + 1
            end
        end
    end
    if (found > 0) then Save(); return found, nil end
    return 0, 'No "Last:" times found. Copy the Highwind TOD Bot\'s reply (the one listing Bastok, Kazham, San d\'Oria and Windurst).'
end
local HW = { paste = { '' }, msg = nil }

-- ----- Share Highwind spawn times in a chat channel -----
-- Relative times only ("in 1h 20m", "open 35m"), since other players can be in other time zones.
local HW_CHANNELS = {
    { 'Party', '/p' }, { 'Linkshell', '/l' }, { 'Linkshell 2', '/l2' }, { 'Say', '/s' },
    { 'Shout', '/sh' }, { 'Yell', '/yell' }, { 'Tell', '/t' },
}
S.hwShare = S.hwShare or {}
if (S.hwShare.ch == nil) then S.hwShare.ch = 1 end
if (S.hwShare.to == nil) then S.hwShare.to = '' end
-- Available = 4 hours since the last reported kill (or no kill known yet is NOT counted).
local function HwPrefix(ch, toName)
    local c = HW_CHANNELS[ch or S.hwShare.ch] or HW_CHANNELS[1]
    if (c[2] == '/t') then
        local to = (toName or S.hwShare.to or ''):gsub('%s', '')
        if (to == '') then return nil, 'Type a name to send the tell to.' end
        return '/t ' .. to
    end
    return c[2]
end
-- a = one airship, or nil for all of them in one line. ch = channel index (nil = the chosen one).
function M.ShareHighwind(a, ch, toName)
    local pre, err = HwPrefix(ch, toName)
    if (pre == nil) then return false, err end
    -- "HW {Bastok} available in 1h 20m" / "in 34m" (the user's wording; the airship as auto-translate),
    -- or "timer unknown" when no kill is recorded or 4 hours have passed with no newer kill reported
    -- (the same cases the Resets tab shows as unknown).
    local function When(n)
        local k = S.highwind[n]
        local left = (k ~= nil) and (k + 4 * 3600 - os.time()) or 0
        if (left <= 0) then return 'timer unknown' end
        left = math.max(left, 60) -- the last minute says "in 1m"
        local h, m = math.floor(left / 3600), math.floor((left % 3600) / 60)
        if (h > 0) then return string.format('available in %dh %02dm', h, m) end
        return string.format('available in %dm', m)
    end
    local msg
    if (a ~= nil) then
        msg = 'HW {' .. a .. '} ' .. When(a)
    else
        -- Running timers first, soonest leading the line, then the unknown ones.
        local order, unknown, now = {}, {}, os.time()
        for _, n in ipairs(AIRSHIPS) do
            local k = S.highwind[n]
            if (k ~= nil and k + 4 * 3600 > now) then order[#order + 1] = n else unknown[#unknown + 1] = n end
        end
        table.sort(order, function(x, y) return S.highwind[x] < S.highwind[y] end)
        for _, n in ipairs(unknown) do order[#order + 1] = n end
        local parts = {}
        for _, n in ipairs(order) do parts[#parts + 1] = '{' .. n .. '} ' .. When(n) end
        msg = 'HW ' .. table.concat(parts, ', ')
    end
    msg = msg:gsub('%s+', ' ') -- before converting: an auto-translate phrase can hold bytes that look like spaces
    if (info.autotrans ~= nil) then
        local ok, conv = pcall(info.autotrans.Convert, msg)
        if (ok and type(conv) == 'string') then msg = conv end
    end
    C.Queue(pre .. ' ' .. msg)
    return true
end
-- A Share button for one airship that pops up where to send it (Party, Linkshell, ... or a tell).
-- Share all keeps using the channel picked on the Resets tab. id keeps each button's popup apart.
local sharePop = { to = { '' } }
function M.ShareButton(a, id, onErr)
    local pid = 'hwshpop##' .. id
    if (imgui.SmallButton('Share##' .. id)) then
        sharePop.to[1] = S.hwShare.to or ''
        imgui.OpenPopup(pid)
    end
    C.Tip('Pick where to say "HW {' .. a .. '} available in ..."')
    if (imgui.BeginPopup(pid)) then
        imgui.TextDisabled('Share ' .. a .. ' in:')
        for ci, c in ipairs(HW_CHANNELS) do
            if (c[2] ~= '/t' and imgui.Selectable(c[1] .. '##' .. id .. 'c' .. ci)) then
                local ok, err = M.ShareHighwind(a, ci); if (not ok and onErr) then onErr(err) end
                imgui.CloseCurrentPopup()
            end
        end
        imgui.Separator()
        imgui.SetNextItemWidth(info.Px(120))
        imgui.InputText('##' .. id .. 'to', sharePop.to, 20)
        imgui.SameLine()
        if (imgui.SmallButton('Tell##' .. id .. 'tell')) then
            local ok, err = M.ShareHighwind(a, 7, sharePop.to[1]); if (not ok and onErr) then onErr(err) end
            if (ok) then S.hwShare.to = sharePop.to[1]; Save() end
            imgui.CloseCurrentPopup()
        end
        C.Tip('Type a name, then Tell sends it to them.')
        imgui.EndPopup()
    end
end
local function ChannelByName(w)
    w = (w or ''):lower():gsub('^/', '')
    local alias = { p = 1, party = 1, l = 2, ls = 2, linkshell = 2, l2 = 3, ls2 = 3, linkshell2 = 3, s = 4, say = 4, sh = 5, shout = 5, yell = 6, y = 6, t = 7, tell = 7 }
    return alias[w]
end

-- ----- Resets tab: Highwind -----
-- Highwind (HorizonXI custom NM) rides the airships; each airship has its own spawn that respawns
-- 4 hours after it was killed. Record a kill to see when that airship can have it again.
function info.DrawResetsExtra(d)
    imgui.Separator()
    imgui.Text('Highwind on the airships')
    imgui.TextDisabled('Respawns 4 hours after a kill, separately on each airship. Recorded from the "defeats the Highwind" chat line and imports.')
    local now = os.time()
    if (imgui.BeginTable('##hwtbl', 4, bit.bor(ImGuiTableFlags_RowBg, ImGuiTableFlags_Borders))) then
        imgui.TableSetupColumn('Airship'); imgui.TableSetupColumn('Can spawn'); imgui.TableSetupColumn('Next departure from Jeuno'); imgui.TableSetupColumn('')
        local rows = {}
        for i, a in ipairs(AIRSHIPS) do rows[i] = { i = i, a = a } end
        info.SortRows(rows, info.SortHeader('hwtbl', { 'Airship', 'Can spawn', 'Next departure from Jeuno', '' }), { function(x) return x.a end,
            function(x) return S.highwind[x.a] end,
            function(x) return NextEvent(ROUTES[x.i].ev[4][2], ROUTES[x.i].cycle, now) end })
        for _, x in ipairs(rows) do
            local i, a = x.i, x.a
            imgui.TableNextRow()
            imgui.TableNextColumn(); imgui.Text(a)
            imgui.TableNextColumn()
            local k = S.highwind[a]
            if (k == nil) then imgui.TextDisabled('unknown')
            elseif (now >= k + 4 * 3600) then
                -- Same as the TOD Bot's shrug: 4 hours are up and no newer kill was reported, so it
                -- can pop any time (or already has).
                C.Green('Unknown')
                C.Tip('The TOD Bot shows \194\175\\_(\227\131\132)_/\194\175 here: 4 hours have passed since the last reported kill (' .. os.date('%H:%M', k) .. ')\nand no newer kill was reported, so nobody knows. It can spawn any time, or may already be up.')
            else C.Orange('in ' .. C.FmtDuration(k + 4 * 3600 - now) .. ' (' .. os.date('%H:%M', k + 4 * 3600) .. ')') end
            imgui.TableNextColumn()
            local r = ROUTES[i]
            local s = NextEvent(r.ev[4][2], r.cycle, now)
            imgui.Text(string.format('in %s (%s)', C.FmtDuration(s), os.date('%H:%M', now + s)))
            imgui.TableNextColumn()
            if (k ~= nil) then
                if (imgui.SmallButton('Clear##hw' .. i)) then S.highwind[a] = nil; Save() end
                C.Tip('Removes this kill time (if it was added by mistake).')
                imgui.SameLine()
                M.ShareButton(a, 'hwsh' .. i, function(err) HW.msg = err end)
            end
        end
        imgui.EndTable()
    end
    local tv = { S.hwTimers == true }
    if (imgui.Checkbox('Make timers from the spawn times##hwtimers', tv)) then S.hwTimers = tv[1] or nil; hwSyncAt = -10; Save() end
    C.Tip('Adds a countdown for each airship with a kill time to the Timers tab and the on-screen timers.\nEach one has its own Options button there (chat message, flash, sound).\nUnticking it removes them again; the kill times stay here.')
    -- Share in game: one line with every airship that has a time, in the chosen channel.
    if (imgui.Button('Share all in chat##hwshall')) then
        local ok, err = M.ShareHighwind(nil); if (not ok) then HW.msg = err end
    end
    C.Tip('Sends one line with every airship, like\n"HW {Bastok} available in 1h 20m, {Kazham} timer unknown". Also: /hwshare [p|l|l2|s|sh|yell|t name]')
    imgui.SameLine()
    imgui.SetNextItemWidth(info.Px(110))
    local cur = HW_CHANNELS[S.hwShare.ch] or HW_CHANNELS[1]
    if (imgui.BeginCombo('##hwshch', cur[1])) then
        for _, p in ipairs(info.ABC(HW_CHANNELS)) do local ci, c = p[1], p[2]
            if (imgui.Selectable(c[1] .. '##hwc' .. ci, ci == S.hwShare.ch)) then S.hwShare.ch = ci; Save() end
        end
        imgui.EndCombo()
    end
    if (cur[2] == '/t') then
        imgui.SameLine()
        local to = { S.hwShare.to or '' }
        imgui.SetNextItemWidth(info.Px(130))
        if (imgui.InputText('Name##hwshto', to, 20)) then S.hwShare.to = to[1]; Save() end
    end
    -- Import from the Highwind TOD Bot in the HorizonXI Highwind Discord (#highwind-todos).
    if (imgui.Button('Import from clipboard##hwclip')) then
        local ok, txt = pcall(imgui.GetClipboardText)
        local n, err = M.ImportHighwind(ok and txt or '')
        HW.msg = err or ('Imported ' .. n .. ' airship time' .. (n == 1 and '' or 's') .. '.')
    end
    C.Tip('In Discord, run /tod in #highwind-todos (or find the Highwind TOD Bot\'s latest reply),\nselect the whole reply, press Ctrl+C, then click this. Each airship\'s "Last:" time becomes its kill time.')
    imgui.SameLine()
    if (imgui.SmallButton('Paste box##hwpaste')) then HW.showPaste = not HW.showPaste end
    if (HW.showPaste) then
        imgui.InputTextMultiline('##hwpastebox', HW.paste, 4000, { 420, 90 })
        if (imgui.SmallButton('Import pasted text##hwimp')) then
            local n, err = M.ImportHighwind(HW.paste[1])
            HW.msg = err or ('Imported ' .. n .. ' airship time' .. (n == 1 and '' or 's') .. '.')
            if (err == nil) then HW.paste[1] = '' end
        end
    end
    if (HW.msg) then imgui.TextDisabled(HW.msg) end

    -- A file written by the optional helper on your PC (tools\highwind_import.ps1) is picked up too.
    pcall(M.CheckHighwindFile)
end

-- Optional: highwind_paste.txt in this addon's config folder (written by tools\highwind_import.ps1
-- from your clipboard) is imported once each time it changes.
local hwFile = { t = 0, size = nil }
function M.CheckHighwindFile()
    if (os.clock() - hwFile.t < 5) then return end
    hwFile.t = os.clock()
    local f = io.open(C.Path('highwind_paste.txt'), 'rb')
    if (f == nil) then return end
    local txt = f:read('*a')
    f:close()
    if (txt == nil or txt == '' or txt == S.hwLastFile or txt == hwFile.failed) then return end
    local n, err = M.ImportHighwind(txt)
    -- A file that failed is only remembered until reload, so it is tried again after an update.
    if (n > 0) then S.hwLastFile = txt else hwFile.failed = txt end
    HW.msg = err or ('Imported ' .. n .. ' airship time' .. (n == 1 and '' or 's') .. ' from the helper.')
    Save()
end

-- ----- settings -----
local function DrawSettings()
    local c = S.clock
    local function chk(label, key, tip)
        local v = { c[key] == true }
        if (imgui.Checkbox(label, v)) then c[key] = v[1]; Save() end
        if (tip) then C.Tip(tip) end
    end
    local function radio(label, key, value)
        if (imgui.RadioButton(label, c[key] == value)) then c[key] = value; Save() end
    end
    chk('Show the Vana\'diel clock window##clkon', 'on', 'A small window with Vana\'diel time, day and moon phase. It stays on the character select screen too.\nDrag it to move it. Also: /clock')
    imgui.SameLine()
    chk('Lock it in place##clklock', 'lock', 'Locked: it can\'t be dragged and clicks go through it (except while the\nMovalpolos Water Use button is showing).')
    imgui.Text('Layout:'); imgui.SameLine(); radio('Stacked##clklay1', 'layout', 'stacked'); imgui.SameLine(); radio('One line##clklay2', 'layout', 'compact')
    C.GrowCombo('clock', 'Grow direction')
    C.Tip('Up: the bottom edge stays where you put it when rows come and go (like the Movalpolos Water rows).\nDown: the top edge does. Also on Settings > General > Windows.')
    imgui.Separator()
    imgui.Text('Show')
    chk('Vana\'diel date##clkvdate', 'vdate')
    imgui.SameLine(); chk('Day\'s element##clkdel', 'dayElement')
    imgui.SameLine(); chk('Moon phase##clkmoon', 'moon')
    imgui.SameLine()
    do
        local mw = { c.mwater ~= false }
        if (imgui.Checkbox('Movalpolos Water on Lightsday##clkmw', mw)) then c.mwater = mw[1]; Save() end
        C.Tip('On Lightsday the clock shows when Movalpolos Water gives Refresh (MP percent below the moon phase percent), with a Use button\nwhile you can drink one. On Lightsday the reason shows here\nwhen the button isn\'t there.')
        if (c.mwater ~= false and C.InGame()) then
            local v = C.Vana()
            if (v.weekday == 7) then
                local _, why = WaterCount(v.moonPct)
                imgui.TextDisabled(why and ('No Use button on the clock now: ' .. why:gsub('%%', '%%%%')) or 'The Use button is on the clock now.')
            end
        end
    end
    chk('Local (earth) time##clkearth', 'earth')
    imgui.SameLine(); chk('12 hour##clk12', 'h12')
    imgui.SameLine(); chk('Seconds##clksec', 'sec')
    chk('Zone name##clkzone', 'zone')
    imgui.SameLine(); chk('Map grid square (like J-5)##clkgrid', 'coords', 'The map square you are in, the same as the game\'s <pos> and the in-game map.')
    imgui.SameLine(); chk('X / Y / Z##clkxyz', 'xyz', 'Your raw position numbers in the zone.')
    imgui.Separator()
    imgui.Text('Compass')
    chk('Show the compass (facing direction)##clkcmp', 'compass')
    imgui.Text('Style:'); imgui.SameLine(); radio('Ring##cst1', 'cstyle', 'ring'); imgui.SameLine(); radio('Heading strip##cst2', 'cstyle', 'tape')
    imgui.SameLine(); radio('Needle##cst3', 'cstyle', 'needle'); imgui.SameLine(); radio('Text only##cst4', 'cstyle', 'text')
    imgui.Text('Turn:'); imgui.SameLine()
    if (imgui.RadioButton('North up (the arrow turns)##cfol0', not c.cfollow)) then c.cfollow = false; Save() end
    imgui.SameLine()
    if (imgui.RadioButton('Turn with me (where I face is always up)##cfol1', c.cfollow == true)) then c.cfollow = true; Save() end
    if (imgui.IsItemHovered()) then imgui.SetTooltip('For the Ring and Needle styles. The Heading strip always turns with you.') end
    chk('Also show "Facing NE 45" text##clkctext', 'ctext')
    local cs = { c.csize or 22 }
    imgui.SetNextItemWidth(info.Px(160))
    if (imgui.SliderInt('Compass size##clkcsize', cs, 12, 150)) then c.csize = cs[1]; Save() end
    local cf = ImGuiColorEditFlags_NoInputs or 32
    if (imgui.ColorEdit4('Arrow##clkcn', c.cneedle, cf)) then Save() end
    imgui.SameLine(); if (imgui.ColorEdit4('Ring##clkcr', c.cring, cf)) then Save() end
    imgui.SameLine(); if (imgui.ColorEdit4('North##clkcno', c.cnorth, cf)) then Save() end
    imgui.SameLine(); if (imgui.ColorEdit4('Text##clktxt', c.text, cf)) then Save() end
    imgui.Separator()
    C.TextSlider('clock', 'Text size')
    C.Tip('The same as Clock on Settings > Show / Hide bar.')
    local bg = { c.bg or 0.55 }
    imgui.SetNextItemWidth(info.Px(160))
    if (imgui.SliderFloat('Background##clkbg', bg, 0.0, 1.0, '%.2f')) then c.bg = bg[1]; Save() end
    chk('Hide while a game menu, the map or a cutscene is up##clkhm', 'hideMenus', 'Addon windows are always drawn on top of the game\'s own windows, so the clock steps aside\ninstead. It also never pulls itself in front of other addon windows.')
    imgui.SameLine()
    chk('Small menus too##clkhs', 'hideSmall', 'Also hide for the small menus: the target menu (Chat, Magic, Abilities, Trust...), the magic and\nability lists, chat mode and macro palettes. Only typing in chat keeps it showing.')
    imgui.Separator()
    imgui.TextDisabled('If the compass points the wrong way in game, fix it here:')
    chk('Mirror the compass##clkflip', 'flip')
    local off = { c.offset or 0 }
    imgui.SetNextItemWidth(info.Px(160))
    if (imgui.SliderInt('Rotate (degrees)##clkoff', off, -180, 180)) then c.offset = off[1]; Save() end
end

M.tabs = { { name = 'Vana Time', draw = DrawTimers }, { name = 'Weather', draw = DrawWeather } }
local function DrawHwHelperSettings()
    imgui.TextWrapped('The clipboard helper imports Highwind kill times: any Highwind TOD Bot reply you copy in Discord (#highwind-todos) shows up on the Resets tab within a few seconds. It only reads your clipboard and never signs in to Discord.')
    local alive = M.WatchAlive and M.WatchAlive() or false
    if (imgui.SmallButton((alive and 'Stop' or 'Start') .. ' clipboard helper##hwwatch')) then
        if (alive) then M.StopWatch() else local ok, err = M.StartWatch(); if (not ok) then HW.msg = err end end
    end
    C.Tip('Runs tools\\highwind_import.ps1 hidden: any Highwind TOD Bot reply you copy in Discord is\nimported here within a few seconds. It stops when the game closes. Also: /hwwatch')
    imgui.SameLine()
    if (alive) then C.Green('helper running') else imgui.TextDisabled('helper off') end
    imgui.SameLine()
    local au = { S.hwWatchAuto == true }
    if (imgui.Checkbox('Start it with the addon##hwwauto', au)) then S.hwWatchAuto = au[1] == true; Save() end
    if (HW.msg) then imgui.TextDisabled(HW.msg) end
end
local function DrawClockR()
    DrawSettings()
    C.ResetButton('clock', function()
        for k, v in pairs(CDEF) do
            if (type(v) == 'table') then local t = {}; for i, x in ipairs(v) do t[i] = x end; S.clock[k] = t else S.clock[k] = v end
        end
        S.clock.oldText = nil
        C.SetTextScale('clock', 1)
        C.SetGrow('clock', true)
        Save()
    end, 'the clock\'s look and options')
end
-- The clipboard helper's settings are drawn on the Helpers page (im_social).
info.DrawHwHelperSettings = DrawHwHelperSettings
info.ResetHwHelper = function() S.hwWatchAuto = true; Save() end
M.settings = { { name = 'Clock', draw = DrawClockR } }
-- ----- Highwind helper: start / stop tools\highwind_import.ps1 from the game -----
-- It runs hidden, saves any copied Highwind TOD Bot reply for the import above, and stops when the
-- game closes or on /hwwatch again. It only reads the clipboard; it never touches Discord.
local hwWatch = { at = -10, alive = false }
local function WatchAlive()
    if (os.clock() - hwWatch.at < 1) then return hwWatch.alive end
    hwWatch.at = os.clock()
    local f = io.open(C.Path('highwind_watch.alive'), 'rb')
    local t = nil
    if (f ~= nil) then t = tonumber((f:read('*a') or ''):match('%d+')); f:close() end
    hwWatch.alive = t ~= nil and math.abs(os.time() - t) <= 6
    return hwWatch.alive
end

M.WatchAlive = WatchAlive
local function ScriptPath()
    for _, d in ipairs({ (addon ~= nil and type(addon.path) == 'string') and addon.path or nil, AshitaCore:GetInstallPath() .. 'addons\\infomanager\\' }) do
        if (d ~= nil and ashita.fs.exists(d .. 'tools\\highwind_import.ps1')) then return d .. 'tools\\highwind_import.ps1' end
    end
    return nil
end
function M.StartWatch()
    local ps = ScriptPath()
    if (ps == nil) then return false, 'tools\\highwind_import.ps1 is missing from the addon folder.' end
    local ok, err = pcall(function()
        local ffi = require('ffi')
        pcall(ffi.cdef, [[
            uint32_t GetCurrentProcessId(void);
            void* ShellExecuteA(void* hwnd, const char* op, const char* file, const char* params, const char* dir, int show);
        ]])
        local shell = ffi.load('shell32')
        local pid = ffi.C.GetCurrentProcessId()
        local params = string.format('-NoProfile -WindowStyle Hidden -ExecutionPolicy Bypass -File "%s" -GamePid %d', ps, tonumber(pid))
        os.remove(C.Path('highwind_watch.stop'))
        shell.ShellExecuteA(nil, 'open', 'powershell.exe', params, nil, 0) -- 0 = hidden
    end)
    if (not ok) then return false, 'Could not start it: ' .. tostring(err) end
    return true
end
function M.StopWatch()
    hwWatch.at = -10
    local f = io.open(C.Path('highwind_watch.stop'), 'w')
    if (f) then f:write('stop'); f:close() end
end
if (S.hwWatchAuto) then pcall(function() if (not WatchAlive()) then M.StartWatch() end end) end

-- Chat: "<name> defeats the Highwind." (anyone on the airship). Records the weekly Highwind reset
-- (same as /highwind or its button on the Resets tab) and, when the zone is one of the four
-- airships, that airship's kill time (same as its Killed button).
local hwSeen = 0
M.text_in = function(e)
    if (not info.settings.Tab('Resets')) then return end
    local msg = e.message_modified or e.message
    if (type(msg) ~= 'string' or not msg:find('defeats the Highwind', 1, true)) then return end
    if (info.ChatModes[(e.mode or 0) % 256]) then return end -- players talking
    local low = msg:gsub('[\30\31].', '')
    if (not low:find('defeats the Highwind%.')) then return end
    if (os.time() - hwSeen < 60) then return end -- one kill can print more than once
    hwSeen = os.time()
    if (info.RecordReset ~= nil) then pcall(info.RecordReset, 'highwind', true) end
    local zn = (C.ZoneName(C.ZoneId()) or ''):lower()
    if (zn:find('airship', 1, true)) then
        for _, a in ipairs(AIRSHIPS) do
            local key = a:lower():gsub('\'', '')
            if (zn:gsub('\'', ''):find(key, 1, true)) then S.highwind[a] = os.time(); Save(); break end
        end
    end
end
M.command = function(cmd, args)
    if ((cmd == 'hwshare' or cmd == 'hwwatch') and not info.settings.Tab('Resets')) then
        ctx.say('The Resets tab is turned off, so Highwind is off too.')
        return true
    end
    if (cmd == 'hwshare') then
        -- /hwshare [channel] [name]: share every airship's Highwind spawn time in chat.
        local ch = nil
        if (args ~= nil and args[2] ~= nil) then
            ch = ChannelByName(args[2])
            if (ch == nil) then ctx.say('Usage: /hwshare [p|l|l2|s|sh|yell|t name]'); return true end
            if (ch == 7 and args[3] ~= nil) then S.hwShare.to = args[3] end
        end
        local ok, err = M.ShareHighwind(nil, ch)
        if (not ok) then ctx.say(err) end
        return true
    end
    if (cmd == 'hwwatch') then
        if (WatchAlive()) then
            M.StopWatch()
            ctx.say('Highwind helper stopping.')
        else
            local ok, err = M.StartWatch()
            ctx.say(ok and 'Highwind helper started: copy the Highwind TOD Bot\'s /tod reply in Discord and it is imported.' or err)
        end
        return true
    end
    if (cmd == 'clock') then
        S.clock.on = not S.clock.on
        Save()
        ctx.say('Clock window ' .. (S.clock.on and 'on' or 'off') .. '.')
        return true
    end
end
-- For the on-screen Timers window: its Share buttons on Highwind rows.
info.shareHighwind = function(a) return M.ShareHighwind(a) end
-- For the Show / Hide bar's Clock button.
info.clockWin = { IsShown = function() return S.clock.on == true end,
    Toggle = function() S.clock.on = not S.clock.on; Save() end }
info.hwShareButton = function(a, id, onErr) return M.ShareButton(a, id, onErr) end
return M
end
