-- InfoManager: Vana'diel clock / compass window, Vana Time tab (pyogenes-style timers: days, moon,
-- guild hours, airships and ferry), Weather tab and the Highwind section of the Resets tab.
return function(info, ctx)
local imgui = require('imgui')
local C = info.C
local M = {}

local S = C.Load('clock_settings.lua') or {}
S.clock = S.clock or { on = false, compass = true, earth = true, moon = true, scale = 1.0, x = 300, y = 60, offset = 0, flip = false, bg = 0.55 }
S.highwind = S.highwind or {} -- [airship] = os.time() of the last kill you recorded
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
local DIRS = { 'N', 'NE', 'E', 'SE', 'S', 'SW', 'W', 'NW' }
local function Heading()
    local ok, h = pcall(function()
        local idx = C.Mem():GetParty():GetMemberTargetIndex(0)
        return C.Mem():GetEntity():GetHeading(idx)
    end)
    if (not ok or h == nil) then return nil end
    local deg = (90 + h * 180 / math.pi) % 360
    if (S.clock.flip) then deg = (360 - deg) % 360 end
    deg = (deg + (S.clock.offset or 0)) % 360
    return deg
end
local function DrawClock()
    local c = S.clock
    if (not c.on) then return end
    imgui.SetNextWindowPos({ c.x or 300, c.y or 60 }, M.clockMoved and ImGuiCond_FirstUseEver or ImGuiCond_Always)
    M.clockMoved = true
    local th = info.theme.Push()
    imgui.SetNextWindowBgAlpha(c.bg or 0.55)
    local flags = bit.bor(ImGuiWindowFlags_NoTitleBar, ImGuiWindowFlags_NoResize, ImGuiWindowFlags_AlwaysAutoResize,
        ImGuiWindowFlags_NoScrollbar, ImGuiWindowFlags_NoCollapse, ImGuiWindowFlags_NoSavedSettings, ImGuiWindowFlags_NoFocusOnAppearing)
    if (imgui.Begin('Vana Clock##imclock', { true }, flags)) then
        pcall(imgui.SetWindowFontScale, c.scale or 1.0)
        local v = C.Vana()
        imgui.Text(VanaClock(v))
        imgui.SameLine()
        imgui.TextColored(C.DAY_COLORS[v.weekday], C.DAYS[v.weekday])
        if (c.moon) then
            imgui.Text(string.format('%s %d%%', v.moonName, v.moonPct))
        end
        if (c.compass and C.InGame()) then
            local deg = Heading()
            if (deg ~= nil) then
                local dir = DIRS[math.floor(((deg + 22.5) % 360) / 45) + 1]
                imgui.Text(string.format('Facing %-2s %3d', dir, math.floor(deg)))
                -- A small compass needle.
                local ok = pcall(function()
                    local dl = imgui.GetWindowDrawList()
                    local px, py = imgui.GetCursorScreenPos()
                    if (type(px) == 'table') then px, py = px.x or px[1], px.y or px[2] end
                    local r = 18 * (c.scale or 1)
                    local cx, cy = px + r + 4, py + r + 2
                    dl:AddCircle({ cx, cy }, r, 0xAAFFFFFF, 24, 1.5)
                    local a = (deg - 90) * math.pi / 180
                    dl:AddLine({ cx, cy }, { cx + math.cos(a) * (r - 3), cy + math.sin(a) * (r - 3) }, 0xFF40E0FF, 2.5)
                    dl:AddText({ cx - 4, cy - r - 1 }, 0xFFFF8080, 'N')
                    imgui.Dummy({ r * 2 + 8, r * 2 + 6 })
                end)
                if (not ok) then imgui.Dummy({ 1, 1 }) end
            end
        end
        if (c.earth) then imgui.TextDisabled(os.date('%H:%M') .. ' local') end
        -- Remember where it was dragged to.
        if (not imgui.IsMouseDown(0)) then
            local okP, wx, wy = pcall(imgui.GetWindowPos)
            if (okP) then
                if (type(wx) == 'table') then wx, wy = wx.x or wx[1], wx.y or wx[2] end
                if (wx ~= nil and (math.abs(wx - (c.x or 0)) > 0.5 or math.abs(wy - (c.y or 0)) > 0.5)) then
                    c.x, c.y = wx, wy
                    Save()
                end
            end
        end
    end
    imgui.End()
    info.theme.Pop(th)
end
M.present = DrawClock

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
            imgui.TableHeadersRow()
            for i = 0, 15 do
                local t = dayStart + i * 3456
                local vv = C.Vana(t + 1)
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
            imgui.TableHeadersRow()
            for _, g in ipairs(GUILDS) do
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
        for _, r in ipairs(ROUTES) do
            imgui.Text(r.name)
            imgui.Indent(12)
            for _, e in ipairs(r.ev) do
                local s = NextEvent(e[2], r.cycle, now)
                imgui.Text(string.format('%-28s %02d:%02d  in %s (%s)', e[1], math.floor((e[2] % (r.cycle * 60)) / 60), e[2] % 60, C.FmtDuration(s), os.date('%H:%M', now + s)))
            end
            imgui.Unindent(12)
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
    imgui.SetNextItemWidth(220)
    if (imgui.BeginCombo('Zone##wxzone', W.all and 'All zones' or cur)) then
        if (imgui.Selectable('All zones (search by weather)##wxall', W.all)) then W.all = true end
        if (imgui.Selectable('My zone##wxmine', false)) then W.all = false; W.zone = C.ZoneId() end
        for _, z in ipairs(zones) do
            if (imgui.Selectable(z.name .. '##wxz' .. z.id, (not W.all) and z.id == W.zone)) then W.zone = z.id; W.all = false end
        end
        imgui.EndCombo()
    end
    imgui.SameLine()
    imgui.SetNextItemWidth(80)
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
    if (imgui.BeginTable('##wxtbl', W.all and 5 or 4, bit.bor(ImGuiTableFlags_RowBg, ImGuiTableFlags_Borders, ImGuiTableFlags_ScrollY), { 0, 0 })) then
        if (W.all) then imgui.TableSetupColumn('Zone') end
        imgui.TableSetupColumn('Day'); imgui.TableSetupColumn('Starts (local)'); imgui.TableSetupColumn('Moon'); imgui.TableSetupColumn('Weather')
        imgui.TableHeadersRow()
        local list = W.all and zones or { { id = W.zone, name = cur } }
        local rows = 0
        for i = 0, W.days[1] - 1 do
            local vday = v.vday + i
            local t = dayStart + i * 3456
            local vv = C.Vana(t + 1)
            for _, z in ipairs(list) do
                local wx = WeatherOn(z.id, vday)
                if (wx ~= nil and (wantEl == nil or hasEl(wx)) and (not W.all or wantEl ~= nil) and rows < 600) then
                    rows = rows + 1
                    imgui.TableNextRow()
                    if (W.all) then imgui.TableNextColumn(); imgui.Text(z.name) end
                    imgui.TableNextColumn(); imgui.TextColored(C.DAY_COLORS[vv.weekday], C.DAYS[vv.weekday])
                    imgui.TableNextColumn(); imgui.Text(i == 0 and 'now' or LocalTime(t))
                    imgui.TableNextColumn(); imgui.Text(string.format('%d%%', vv.moonPct))
                    imgui.TableNextColumn(); imgui.Text(WeatherText(wx))
                end
            end
        end
        imgui.EndTable()
        if (W.all and wantEl == nil) then imgui.TextDisabled('Pick an element to search every zone for it.') end
    end
end

-- ----- Resets tab: Highwind -----
-- Highwind (HorizonXI custom NM) rides the airships; each airship has its own spawn that respawns
-- 4 hours after it was killed. Record a kill to see when that airship can have it again.
function info.DrawResetsExtra(d)
    imgui.Separator()
    imgui.Text('Highwind on the airships')
    imgui.TextDisabled('Respawns 4 hours after a kill, separately on each airship. Click Killed when you see it die.')
    local now = os.time()
    if (imgui.BeginTable('##hwtbl', 4, bit.bor(ImGuiTableFlags_RowBg, ImGuiTableFlags_Borders))) then
        imgui.TableSetupColumn('Airship'); imgui.TableSetupColumn('Can spawn'); imgui.TableSetupColumn('Next departure from Jeuno'); imgui.TableSetupColumn('')
        imgui.TableHeadersRow()
        for i, a in ipairs(AIRSHIPS) do
            imgui.TableNextRow()
            imgui.TableNextColumn(); imgui.Text(a)
            imgui.TableNextColumn()
            local k = S.highwind[a]
            if (k == nil) then imgui.TextDisabled('unknown')
            elseif (now >= k + 4 * 3600) then C.Green('yes (since ' .. os.date('%H:%M', k + 4 * 3600) .. ')')
            else C.Orange('in ' .. C.FmtDuration(k + 4 * 3600 - now) .. ' (' .. os.date('%H:%M', k + 4 * 3600) .. ')') end
            imgui.TableNextColumn()
            local r = ROUTES[i]
            local s = NextEvent(r.ev[4][2], r.cycle, now)
            imgui.Text(string.format('in %s (%s)', C.FmtDuration(s), os.date('%H:%M', now + s)))
            imgui.TableNextColumn()
            if (imgui.SmallButton('Killed##hw' .. i)) then S.highwind[a] = now; Save() end
            imgui.SameLine()
            if (imgui.SmallButton('Clear##hw' .. i)) then S.highwind[a] = nil; Save() end
        end
        imgui.EndTable()
    end
end

-- ----- settings -----
local function DrawSettings()
    local c = S.clock
    local function chk(label, key, tip)
        local v = { c[key] == true }
        if (imgui.Checkbox(label, v)) then c[key] = v[1]; Save() end
        if (tip) then C.Tip(tip) end
    end
    chk('Show the Vana\'diel clock window##clkon', 'on', 'A small window with Vana\'diel time, day and moon phase. It stays on the character select screen too.\nDrag it to move it.')
    chk('Compass (facing direction)##clkcmp', 'compass')
    chk('Moon phase##clkmoon', 'moon')
    chk('Local (earth) time##clkearth', 'earth')
    local sc = { c.scale or 1.0 }
    imgui.SetNextItemWidth(160)
    if (imgui.SliderFloat('Text size##clkscale', sc, 0.8, 2.5, '%.1f')) then c.scale = sc[1]; Save() end
    local bg = { c.bg or 0.55 }
    imgui.SetNextItemWidth(160)
    if (imgui.SliderFloat('Background##clkbg', bg, 0.0, 1.0, '%.2f')) then c.bg = bg[1]; Save() end
    imgui.Separator()
    imgui.TextDisabled('If the compass points the wrong way in game, fix it here:')
    chk('Mirror the compass##clkflip', 'flip')
    local off = { c.offset or 0 }
    imgui.SetNextItemWidth(160)
    if (imgui.SliderInt('Rotate (degrees)##clkoff', off, -180, 180)) then c.offset = off[1]; Save() end
end

M.tabs = { { name = 'Vana Time', draw = DrawTimers }, { name = 'Weather', draw = DrawWeather } }
M.settings = { { name = 'Clock', draw = DrawSettings } }
M.command = function(cmd, args)
    if (cmd == 'clock') then
        S.clock.on = not S.clock.on
        Save()
        ctx.say('Clock window ' .. (S.clock.on and 'on' or 'off') .. '.')
        return true
    end
end
return M
end
