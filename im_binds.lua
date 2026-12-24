-- InfoManager: Bindings tab. Your own shortcuts: press a controller button or a keyboard key a set
-- number of times quickly (like the built-in B x3 / X x3), optionally while holding another button
-- or key, and InfoManager runs a command or toggles one of its windows.
--   * Presses still reach the game (nothing is blocked), so pick combinations the game and other
--     addons (xmacro uses LB / RB and, while its bar is open, A / B / D-pad) don't need.
--   * One pattern = one command, only when you press it (HorizonXI's no-automation rule).
--   * Keyboard bindings don't fire while you're typing in chat or in an addon text box.
-- Saved for all characters in binds.lua.
return function(info, ctx)
local imgui = require('imgui')
local C = info.C
local M = {}

local S = C.Load('binds.lua') or {}
S.list = S.list or {} -- { { dev = 'pad'|'key', btn, hold (nil or { dev, btn }), count, gap, action = 'cmd'|'win', cmd, win, label } }
S.gap = tonumber(S.gap) or 0.5
local function Save() C.Save('binds.lua', S) end

local PAD = { [0] = 'D-pad Up', 'D-pad Down', 'D-pad Left', 'D-pad Right', 'Start', 'Back', 'Left stick click', 'Right stick click',
    'LB', 'RB', [12] = 'A', [13] = 'B', [14] = 'X', [15] = 'Y' }
local KEYS = { [0x08] = 'Backspace', [0x09] = 'Tab', [0x0D] = 'Enter', [0x10] = 'Shift', [0x11] = 'Ctrl', [0x12] = 'Alt',
    [0x13] = 'Pause', [0x14] = 'Caps Lock', [0x1B] = 'Esc', [0x20] = 'Space', [0x21] = 'Page Up', [0x22] = 'Page Down',
    [0x23] = 'End', [0x24] = 'Home', [0x25] = 'Left', [0x26] = 'Up', [0x27] = 'Right', [0x28] = 'Down', [0x2D] = 'Insert',
    [0x2E] = 'Delete', [0x5B] = 'Win', [0xA0] = 'Shift', [0xA1] = 'Shift', [0xA2] = 'Ctrl', [0xA3] = 'Ctrl', [0xA4] = 'Alt',
    [0xA5] = 'Alt', [0xBA] = ';', [0xBB] = '=', [0xBC] = ',', [0xBD] = '-', [0xBE] = '.', [0xBF] = '/', [0xC0] = '`',
    [0xDB] = '[', [0xDC] = '\\', [0xDD] = ']', [0xDE] = '\'' }
for i = 0, 9 do KEYS[0x30 + i] = tostring(i); KEYS[0x60 + i] = 'Numpad ' .. i end
for i = 0, 25 do KEYS[0x41 + i] = string.char(65 + i) end
for i = 1, 12 do KEYS[0x6F + i] = 'F' .. i end
-- Left / right Shift, Ctrl and Alt count as the same key.
local SAME = { [0xA0] = 0x10, [0xA1] = 0x10, [0xA2] = 0x11, [0xA3] = 0x11, [0xA4] = 0x12, [0xA5] = 0x12 }
local function KeyName(vk) return KEYS[vk] or string.format('Key 0x%02X', vk) end
local function BtnName(dev, b) return (dev == 'pad') and (PAD[b] or ('Button ' .. b)) or KeyName(b) end

local WINDOWS = { { 'main', 'Character Info window (/info)' }, { 'metrics', 'Metrics window' }, { 'gil', 'Gil window' },
    { 'bags', 'Bags window' }, { 'items', 'Items window' }, { 'cooldowns', 'Cooldowns window' }, { 'timers', 'Timers window' }, { 'synth', 'Synthesis window' }, { 'synfind', 'Recipe finder' }, { 'clock', 'Clock' },
    { 'efparty', 'Send the wore-off party message (Effects Reminders)' } }
local function WinName(k) for _, w in ipairs(WINDOWS) do if (w[1] == k) then return w[2] end end return k end

-- Buttons and keys that also move around menus (see Navigating).
local NAV_PAD = { [0] = true, [1] = true, [2] = true, [3] = true, [12] = true, [13] = true }
local NAV_KEY = { [0x0D] = true, [0x1B] = true, [0x25] = true, [0x26] = true, [0x27] = true, [0x28] = true }

-- Built-in shortcuts, to warn about clashes.
local function BuiltIn(b)
    if (b.hold ~= nil) then return nil end
    if (b.dev == 'pad' and b.btn == 13 and b.count == 3) then return 'B x3 already hides the Character Info window' end
    if (b.dev == 'pad' and b.btn == 14 and b.count == 3) then return 'X x3 already shows the Character Info window' end
    if (b.dev == 'pad' and (b.btn == 8 or b.btn == 9) and b.count == 3) then return 'LB / RB x3 is the quick logout / shutdown prompt (if it\'s on)' end
    if (b.dev == 'key' and b.btn == 0x1B and b.count == 3) then return 'Esc x3 already hides the Character Info window' end
    if (b.dev == 'key' and (b.btn == 0x11 or b.btn == 0x12) and b.count == 3) then return 'Ctrl / Alt x3 is the quick logout / shutdown prompt (if it\'s on)' end
    if (b.dev == 'pad' and (b.btn == 8 or b.btn == 9) and b.count == 1) then return 'xmacro opens its bar with LB / RB' end
    if ((b.dev == 'pad' and NAV_PAD[b.btn]) or (b.dev == 'key' and NAV_KEY[b.btn])) then return 'this one also moves around menus, so on its own it is ignored while a game menu (or, on a controller, xmacro\'s editor) is open. Hold another button with it to avoid that' end
    return nil
end
local function Describe(b)
    local t = (b.hold and ('Hold ' .. BtnName(b.hold.dev, b.hold.btn) .. ' + ') or '') .. BtnName(b.dev, b.btn)
    if ((b.count or 1) > 1) then t = t .. ' x' .. b.count end
    return t
end

-- ----- input -----
local held = { pad = {}, key = {} }
local seq = nil   -- { dev, btn, n, last, hold }
local rec = nil   -- recording: { idx } (nil = adding a new one)
local F = { cmd = { '' }, count = { 3 }, label = { '' }, win = 1, action = 'cmd', pending = nil, msg = nil }

local function Run(b)
    if (b.action == 'win' and b.win == 'efparty') then
        if (info.SendEffectParty ~= nil) then pcall(info.SendEffectParty) end
    elseif (b.action == 'win') then
        if (info.ToggleWindow ~= nil) then pcall(info.ToggleWindow, b.win) end
    elseif ((b.cmd or '') ~= '') then
        for part in (b.cmd .. ';'):gmatch('([^;]+);') do
            local c = part:gsub('^%s+', ''):gsub('%s+$', '')
            if (c ~= '') then
                if (c:sub(1, 1) ~= '/') then c = '/' .. c end
                C.Queue(c)
            end
        end
    end
end

-- Is that key really down right now? A key's release can be missed (eaten by the game or another
-- addon, or let go while the game wasn't in focus), and then it stayed "held" forever: that's how
-- a binding got recorded as "Hold Space + X". Windows is asked directly before a key counts as held.
local KeyDown = nil
do
    local okF, ffi = pcall(require, 'ffi')
    if (okF) then
        pcall(ffi.cdef, 'short __stdcall GetAsyncKeyState(int vKey);')
        local okU, user32 = pcall(ffi.load, 'user32')
        if (okU) then
            KeyDown = function(vk)
                local ok, r = pcall(user32.GetAsyncKeyState, vk)
                if (not ok) then return true end -- can't tell: trust what we saw
                return bit.band(r, 0x8000) ~= 0
            end
        end
    end
end
local function OtherHeld(dev, btn)
    if (KeyDown ~= nil) then
        for k, v in pairs(held.key) do if (v and not KeyDown(k)) then held.key[k] = nil end end
    end
    for d, t in pairs(held) do
        for k, v in pairs(t) do
            if (v and not (d == dev and k == btn)) then return { dev = d, btn = k } end
        end
    end
    return nil
end

-- Buttons that also move around menus. Pressed on their own while something is being navigated with
-- them, they are not a shortcut: scrolling a menu with D-pad Down kept setting off a "D-pad Down x3"
-- binding, which opened and closed its window over and over. Holding another button still counts.
local function Navigating(dev, btn, blocked)
    if (not ((dev == 'pad') and NAV_PAD or NAV_KEY)[btn]) then return false end
    if (blocked) then return true end -- another addon took this press (e.g. xmacro's bar)
    local m = info.MenuShort and info.MenuShort() or ''
    if (m ~= '' and m ~= 'inline') then return true end
    if (dev ~= 'pad') then return false end
    -- xmacro's editor is worked with the controller.
    if (info.BarCustomShown ~= nil) then
        local ok, up = pcall(info.BarCustomShown, { cmd = '/xmacro' })
        if (ok and up == true) then return true end
    end
    -- D-pad Left / Right picks a tab while the Character Info window is showing.
    if ((btn == 2 or btn == 3) and info.settings.On('padtabs') and info.WindowBarStates ~= nil) then
        local ok, st = pcall(info.WindowBarStates)
        if (ok and st[1] ~= nil and st[1].key == 'main' and st[1].shown) then return true end
    end
    return false
end

local function Press(dev, btn, blocked)
    if (rec ~= nil) then
        -- Keep listening a moment: holding LB and then pressing A records "Hold LB + A".
        F.pending = { dev = dev, btn = btn, hold = OtherHeld(dev, btn) }
        rec.at = os.clock()
        return
    end
    if (#S.list == 0) then return end
    local other = OtherHeld(dev, btn)
    if (other == nil and Navigating(dev, btn, blocked)) then seq = nil; return end
    local now = os.clock()
    if (seq ~= nil and seq.dev == dev and seq.btn == btn and now - seq.last <= S.gap) then
        seq.n, seq.last = seq.n + 1, now
    else
        seq = { dev = dev, btn = btn, n = 1, last = now, hold = other }
    end
end

-- After the presses stop, run the binding with exactly that many presses.
local function Tick()
    if (rec ~= nil and rec.at ~= nil and os.clock() - rec.at > 0.8) then rec = nil end
    if (seq == nil or os.clock() - seq.last <= S.gap) then return end
    local s = seq
    seq = nil
    for _, b in ipairs(S.list) do
        if (b.dev == s.dev and b.btn == s.btn and (b.count or 1) == s.n) then
            local hOk = (b.hold == nil and s.hold == nil) or
                (b.hold ~= nil and s.hold ~= nil and b.hold.dev == s.hold.dev and b.hold.btn == s.hold.btn)
            if (hOk) then Run(b) end
        end
    end
end

local function Typing()
    local ok, w = pcall(function() return imgui.GetIO().WantTextInput end)
    if (ok and w) then return true end
    return info.MenuShort ~= nil and info.MenuShort() == 'inline'
end

M.key = function(e)
    if (not info.settings.Tab('Bindings')) then return end
    local vk = SAME[e.wparam] or e.wparam
    local lp = tonumber(e.lparam) or 0
    if (lp < 0) then lp = lp + 4294967296 end
    local up = lp >= 2147483648
    local wasDown = (lp % 2147483648) >= 1073741824
    if (up) then held.key[vk] = nil; return end
    if (wasDown) then return end -- held-key repeat
    if (rec == nil and Typing()) then held.key[vk] = true; return end
    Press('key', vk, e.blocked)
    held.key[vk] = true
end
M.xinput_button = function(e)
    if (not info.settings.Tab('Bindings')) then return end
    local b, down = e.button, (e.state == 1)
    if (not down) then held.pad[b] = nil; return end
    if (held.pad[b]) then return end
    Press('pad', b, e.blocked)
    held.pad[b] = true
end
-- DirectInput controllers: buttons from 48 (128 = pressed), D-pad as an angle on 32.
local DBTN = { [48] = 12, [49] = 13, [50] = 14, [51] = 15, [52] = 8, [53] = 9, [54] = 5, [55] = 4, [56] = 6, [57] = 7 }
local DPAD = { [0] = 0, [9000] = 3, [18000] = 1, [27000] = 2 }
local dpad = nil
M.dinput_button = function(e)
    if (not info.settings.Tab('Bindings')) then return end
    if (e.button == 32) then
        local dir = DPAD[e.state]
        if (dpad ~= nil and dpad ~= dir) then M.xinput_button({ button = dpad, state = 0 }) end
        if (dir ~= nil and dir ~= dpad) then M.xinput_button({ button = dir, state = 1, blocked = e.blocked }) end
        dpad = dir
        return
    end
    if (DBTN[e.button] ~= nil) then M.xinput_button({ button = DBTN[e.button], state = (e.state == 128) and 1 or 0, blocked = e.blocked }) end
end
M.present = function() if (info.settings.Tab('Bindings')) then pcall(Tick) end end

-- ----- tab -----
local function ClearForm()
    F.edit, F.pending, F.cmd[1], F.label[1] = nil, nil, '', ''
end
-- Puts a binding into the form below the list; Save changes writes it back in the same place.
local function StartEdit(b)
    rec = nil
    F.edit = b
    F.pending = { dev = b.dev, btn = b.btn, hold = b.hold and { dev = b.hold.dev, btn = b.hold.btn } or nil }
    F.count[1] = b.count or 1
    F.action = b.action or 'cmd'
    F.cmd[1] = b.cmd or ''
    F.label[1] = b.label or ''
    F.win = 1
    for i, w in ipairs(WINDOWS) do if (w[1] == b.win) then F.win = i end end
    F.msg = nil
end

local function DrawTab()
    imgui.TextWrapped('Press a controller button or key a number of times quickly (optionally while holding another one) to run a command or show / hide a window. Presses still reach the game, so pick ones the game and xmacro don\'t need.')
    if (#S.list == 0) then
        imgui.TextDisabled('No bindings yet.')
        info.EmptyTable('##bindtbl', 'bindtbl', { 'Press', 'Does', '' })
    elseif (imgui.BeginTable('##bindtbl', 3, bit.bor(ImGuiTableFlags_RowBg, ImGuiTableFlags_Borders))) then
        imgui.TableSetupColumn('Press'); imgui.TableSetupColumn('Does'); imgui.TableSetupColumn('')
        local function Does(b)
            return (b.label ~= nil and b.label ~= '') and b.label or ((b.action == 'win') and ((b.win == 'efparty') and WinName(b.win) or ('Show / hide ' .. WinName(b.win))) or b.cmd)
        end
        local rows = {}
        for i, b in ipairs(S.list) do rows[i] = { i = i, b = b } end
        info.SortRows(rows, info.SortHeader('bindtbl', { 'Press', 'Does', '' }),
            { function(r) return Describe(r.b) end, function(r) return Does(r.b) end })
        local del = nil
        for _, r in ipairs(rows) do
            local i, b = r.i, r.b
            imgui.TableNextRow()
            imgui.TableNextColumn(); imgui.Text(Describe(b))
            local warn = BuiltIn(b)
            if (warn) then imgui.SameLine(); C.Orange('!'); C.Tip(warn) end
            imgui.TableNextColumn()
            imgui.TextUnformatted(tostring(Does(b) or ''))
            imgui.TableNextColumn()
            if (imgui.SmallButton('Test##bindt' .. i)) then Run(b) end
            imgui.SameLine()
            if (imgui.SmallButton('Edit##binde' .. i)) then StartEdit(b) end
            imgui.SameLine()
            if (imgui.SmallButton('Delete##bindd' .. i)) then del = i end
        end
        imgui.EndTable()
        if (del) then
            if (F.edit == S.list[del]) then ClearForm(); rec = nil end
            table.remove(S.list, del); Save()
        end
    end

    imgui.Separator()
    if (F.edit ~= nil) then C.Orange('Editing: ' .. Describe(F.edit)) else imgui.Text('New binding') end
    if (rec ~= nil) then
        C.Orange(F.pending and ('Got ' .. Describe({ dev = F.pending.dev, btn = F.pending.btn, hold = F.pending.hold, count = 1 }) .. '...') or 'Press the button or key now (hold another one first for a combination)...')
        imgui.SameLine()
        if (imgui.SmallButton('Cancel##bindrc')) then rec = nil end
    else
        if (imgui.Button((F.pending and 'Record again' or 'Record a button or key') .. '##bindrec')) then rec = {}; F.pending = nil end
        if (F.pending) then imgui.SameLine(); C.Green(Describe({ dev = F.pending.dev, btn = F.pending.btn, hold = F.pending.hold, count = 1 })) end
    end
    imgui.SetNextItemWidth(info.Px(120))
    imgui.SliderInt('Presses##bindcnt', F.count, 1, 5)
    if (imgui.RadioButton('Run a command##bindac', F.action == 'cmd')) then F.action = 'cmd' end
    imgui.SameLine()
    if (imgui.RadioButton('Show / hide a window##bindaw', F.action == 'win')) then F.action = 'win' end
    if (F.action == 'cmd') then
        imgui.SetNextItemWidth(info.Px(320))
        imgui.InputText('Command##bindcmd', F.cmd, 200)
        C.Tip('Any slash command, e.g. /xmacro or /ma "Cure" <me>. Several: separate with ;')
    else
        imgui.SetNextItemWidth(info.Px(260))
        if (imgui.BeginCombo('Window##bindwin', WINDOWS[F.win][2])) then
            for _, p in ipairs(info.ABC(WINDOWS, function(w) return w[2] end)) do local i, w = p[1], p[2]; if (imgui.Selectable(w[2], i == F.win)) then F.win = i end end
            imgui.EndCombo()
        end
    end
    imgui.SetNextItemWidth(info.Px(200))
    imgui.InputText('Name (optional)##bindlbl', F.label, 60)
    local nb = F.pending and { dev = F.pending.dev, btn = F.pending.btn, hold = F.pending.hold, count = F.count[1] } or nil
    if (nb) then
        local warn = BuiltIn(nb)
        if (warn) then C.Orange('Heads up: ' .. warn .. '.') end
        for _, b in ipairs(S.list) do
            if (b ~= F.edit and Describe(b) == Describe(nb)) then C.Orange('You already have a binding for ' .. Describe(nb) .. '.') break end
        end
    end
    if (imgui.Button((F.edit and 'Save changes' or 'Add binding') .. '##bindadd')) then
        if (nb == nil) then F.msg = 'Record a button or key first.'
        elseif (F.action == 'cmd' and (F.cmd[1] or ''):gsub('%s', '') == '') then F.msg = 'Type a command first.'
        else
            nb.action = F.action
            if (F.action == 'cmd') then nb.cmd = F.cmd[1] else nb.win = WINDOWS[F.win][1] end
            nb.label = (F.label[1] ~= '') and F.label[1] or nil
            local at = nil
            for i, b in ipairs(S.list) do if (b == F.edit) then at = i end end
            S.list[at or (#S.list + 1)] = nb
            Save()
            ClearForm()
            rec, seq = nil, nil
            F.msg = (at and 'Saved ' or 'Added ') .. Describe(nb) .. '.'
        end
    end
    if (F.edit ~= nil) then
        imgui.SameLine()
        if (imgui.Button('Cancel edit##bindce')) then ClearForm(); rec = nil; F.msg = nil end
    end
    if (F.msg) then imgui.SameLine(); imgui.TextDisabled(F.msg) end
    imgui.Spacing()
    local g = { math.floor(S.gap * 1000 + 0.5) }
    imgui.SetNextItemWidth(info.Px(160))
    if (imgui.SliderInt('Max time between presses (ms)##bindgap', g, 200, 1000)) then S.gap = g[1] / 1000; Save() end
    C.Tip('Presses closer together than this count as one pattern. The binding runs this long after your last press.')
end

-- Built-in shortcuts (moved here from Settings > Checks, user's ask): Esc x3 and the controller ones.
local BUILTIN = {
    { 'eschide', 'Keyboard: Esc x3 hides the window', 'Press Esc three times quickly to hide the Character Info window (Esc still reaches the game)' },
    { 'padtabs', 'Controller: D-pad picks a tab', 'While the Character Info window is showing, D-pad Left / Right moves a highlight over the tabs (shown at the top of the window) and A opens that tab. Only those presses are kept from the game, and A only while the highlight is up.' },
    { 'padhide', 'Controller: B x3 hides, X x3 shows the window', 'On an Xbox controller, press B three times quickly to hide the Character Info window, or X three times quickly to show it (the presses still reach the game)' },
}
local function DrawBuiltin()
    for _, c in ipairs(BUILTIN) do
        local v = { info.settings.On(c[1]) }
        if (imgui.Checkbox(c[2] .. '##bindbi' .. c[1], v)) then info.settings.Set('off', c[1], v[1]) end
        C.Tip(c[3])
    end
end
M.tabs = { { name = 'Bindings', draw = function()
    DrawTab()
    imgui.Spacing()
    if (imgui.CollapsingHeader('Built-in shortcuts##bindbuiltin', ImGuiTreeNodeFlags_DefaultOpen or 32)) then
        local ok, err = pcall(DrawBuiltin)
        if (not ok) then imgui.TextDisabled(tostring(err)) end
    end
    if (info.DrawPadSettings ~= nil) then
        imgui.Spacing()
        if (imgui.CollapsingHeader('Mouse & quick logout##bindpad', ImGuiTreeNodeFlags_DefaultOpen or 32)) then
            local ok, err = pcall(info.DrawPadSettings)
            if (not ok) then imgui.TextDisabled(tostring(err)) end
        end
    end
end } }
return M
end
