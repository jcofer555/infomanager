-- InfoManager: updates the addon itself from GitHub (jcofer555/infomanager, main).
-- Check now (at the top of the window, or /info update check) lists the versions newer than yours; then a
-- dropdown picks one of them and Update (or /info update [version]) installs it. The work is done by tools\update_addon.ps1, hidden and in the background: it backs up the files it
-- replaces, and a copy that is a git clone is updated with git instead. The new version runs after a reload.
-- Once logged in it also looks by itself, at most every 6 hours, and says so in chat when there is
-- a newer version, like Check now does (Settings > General > Check for addon updates turns that off).
return function(info, ctx)
local imgui = require('imgui')
local C = info.C
local M = {}

local FILE = 'update_check.lua'     -- { at = unix time of the last look }
local EVERY = 6 * 3600
local FIRST = 30                    -- seconds in game before the first look
local TIMEOUT = { check = 180, update = 600 }

local U = { job = nil, msg = nil, msgUntil = 0, versions = {}, pick = 1, reload = false, readyAt = nil, nextLook = 0 }

local function Off() return (info.windowSettings or {}).noUpdateCheck == true end
local function ResultFile(run) return C.Path('update_addon_' .. run .. '.result') end
-- The message's color in the window: yellow while busy, green when all is well, red for newer versions and problems.
local YELLOW, GREEN, RED = { 1.0, 0.9, 0.3, 1 }, { 0.45, 1.0, 0.45, 1 }, { 1.0, 0.4, 0.4, 1 }
-- color: red when left out. short: a shorter text for the window; the whole one is then its tooltip.
local function Say(msg, quiet, color, short)
    if (quiet) then return end
    U.color = color or RED
    U.msg, U.tip, U.msgUntil = short or msg, short ~= nil and msg or nil, os.clock() + 20
    ctx.say(msg)
end
local function Reload() AshitaCore:GetChatManager():QueueCommand(1, '/addon reload infomanager') end

-- mode 'check', or 'update' with the version to install (one that a check found).
-- quiet: the look the addon does by itself; it only speaks up when there is something new.
local function Start(mode, quiet, to)
    if (U.job ~= nil) then
        -- Check now while the addon's own look is running: that one's answer is shown.
        if (mode == 'check' and not quiet and U.job.quiet) then U.job.quiet = false; Say('Looking for newer versions...', false, YELLOW)
        elseif (not quiet) then ctx.say('Still busy with the last update check.') end
        return
    end
    local run = string.format('%d_%d', os.time(), math.random(100000, 999999))
    local ok, err = C.StartHelper('update_addon.ps1', 'update_addon',
        string.format('-Mode %s -Run %s -Config "%s"', mode, run, (ctx.dir:gsub('\\+$', ''))) .. (to ~= nil and (' -To ' .. to) or ''))
    if (not ok) then Say(err, quiet); return end
    U.job = { mode = mode, quiet = quiet, run = run, at = os.clock(), look = 0 }
    Say(mode == 'update' and ('Getting version ' .. to .. ' from GitHub...') or 'Looking for newer versions...', quiet, YELLOW)
end
-- Update only carries on from a check: without a version found by one it does nothing.
local function Install(name)
    for i, v in ipairs(U.versions) do
        if (v.name == name or (name == nil and i == U.pick)) then Start('update', false, v.name); return end
    end
    if (#U.versions == 0) then ctx.say('Click Check now (or type /info update check) first, to see if there is a newer version.')
    else ctx.say('Version ' .. name .. ' is not one of the newer versions that were found.') end
end

local function Finish(job, r)
    if (r.status == 'error') then
        Say('Could not ' .. (job.mode == 'update' and 'update' or 'look for updates') .. ': ' .. (r.error or 'unknown error'), job.quiet)
        return
    end
    pcall(C.Save, FILE, { at = os.time() })
    if (r.status == 'available') then
        U.versions, U.pick = {}, 1 -- newest first
        while (r['version' .. (#U.versions + 1)] ~= nil) do
            local name, date, what = r['version' .. (#U.versions + 1)]:match('^([%d%.]+)|([^|]*)|(.*)$')
            if (name == nil) then break end
            U.versions[#U.versions + 1] = { name = name, date = date, what = what }
        end
        local n = #U.versions
        if (n == 0) then Say('The update check gave no usable answer.', job.quiet); return end
        Say('InfoManager ' .. U.versions[1].name .. ' is available' .. (n > 1 and (' (' .. n .. ' newer versions to pick from)') or '') ..
            '. Click Update at the top of the window, or type /info update.', false, RED, 'Version ' .. U.versions[1].name .. ' is available.')
    elseif (r.status == 'updated') then
        -- Versions newer than the installed one can still be picked.
        local left = {}
        for _, v in ipairs(U.versions) do
            if (v.name == r.installed) then break end
            left[#left + 1] = v
        end
        U.versions, U.pick, U.reload = left, 1, true
        Say('InfoManager was updated to ' .. (r.installed or '?') .. ' (files changed: ' .. (r.files or '?') .. '). Type /addon reload infomanager to start using it.', false, GREEN,
            'Updated to ' .. (r.installed or '?') .. '. Reload to use it.')
        if (r.backup ~= nil) then ctx.say('Your old files are in ' .. r.backup) end
    elseif (r.status == 'current') then
        U.versions, U.pick = {}, 1
        Say(U.reload and 'You have the newest version. Type /addon reload infomanager to start using it.' or 'You have the newest version.', job.quiet, GREEN,
            U.reload and 'Reload to use the newest version.' or nil)
    else
        Say('The update check gave no usable answer.', job.quiet)
    end
end

local function Poll()
    local job = U.job
    if (job == nil or os.clock() - job.look < 0.5) then return end
    job.look = os.clock()
    local path = ResultFile(job.run)
    local f = io.open(path, 'rb')
    if (f == nil) then
        if (os.clock() - job.at > TIMEOUT[job.mode]) then
            U.job = nil
            Say('The update check did not answer. Try again later.', job.quiet)
        end
        return
    end
    local text = f:read('*a') or ''
    f:close()
    os.remove(path)
    U.job = nil
    local r = {}
    for k, v in text:gmatch('([%w_]+)=([^\r\n]*)') do r[k] = v end
    Finish(job, r)
end

M.present = function()
    Poll()
    if (Off() or U.job ~= nil or os.clock() < U.nextLook) then return end
    if (not C.InGame()) then U.readyAt = nil; return end
    U.readyAt = U.readyAt or os.clock() + FIRST
    if (os.clock() < U.readyAt) then return end
    -- The time is read from the file, so two game windows share it. After a failed look: again in 30 minutes.
    U.nextLook = os.clock() + 1800
    local at = tonumber((C.Load(FILE) or {}).at) or 0
    if (os.time() - at >= EVERY or at > os.time()) then Start('check', true) end
end

M.command = function(cmd, args)
    if (cmd ~= 'info' or (args[2] or ''):lower() ~= 'update') then return false end
    local sub = (args[3] or ''):lower()
    if (sub == 'check') then Start('check')
    elseif (sub == '') then Install()
    elseif (sub:match('^v?%d[%d%.]*$')) then Install((sub:gsub('^v', '')))
    else ctx.say('Usage: /info update check (looks for newer versions), then /info update [version]') end
    return true
end

local function DrawSettings()
    local v = { not Off() }
    if (imgui.Checkbox('Check for addon updates##updcheck', v)) then
        info.windowSettings = info.windowSettings or {}
        info.windowSettings.noUpdateCheck = (not v[1]) or nil
        info.SaveWindowSettings()
    end
    C.Tip('Looks on GitHub at most every 6 hours and says in chat when there is a newer InfoManager.\nNothing is installed until you ask for it.')
end

-- The version that is running and the update buttons, at the right edge of the Character box's row in the
-- Character Info window. Called right after the last thing on that row (the Hide button). They follow the edge
-- when the window is resized and are never cut off: with too little room the name goes first, then they
-- move to a row of their own, and in a very narrow window they wrap.
local GAP, SPACE = 8, 12 -- pixels between them, and at least this many after the Hide button
local function X(fn)
    local v = fn()
    if (type(v) == 'table') then v = v.x or v[1] end
    return tonumber(v) or 0
end
local function RowItems()
    local ver = 'v' .. tostring(addon ~= nil and addon.version or '?')
    local pad = 4
    pcall(function() pad = tonumber(imgui.GetStyle().FramePadding.x) or pad end)
    local list = {}
    local function Text(t, dim, short)
        list[#list + 1] = { w = math.ceil(C.TextW(t)), short = short, draw = function(it)
            imgui.AlignTextToFramePadding()
            if (dim) then imgui.TextDisabled(t) else imgui.Text(it.useShort and short or t) end
        end }
    end
    local function Button(label, id, tip, click, off)
        list[#list + 1] = { w = math.ceil(C.TextW(label) + pad * 2), draw = function()
            local grey = off and imgui.BeginDisabled ~= nil and imgui.EndDisabled ~= nil
            if (grey) then imgui.BeginDisabled(true) end
            if (imgui.Button(label .. '###' .. id) and not off) then click() end
            if (grey) then imgui.EndDisabled() end
            if (tip ~= nil) then C.Tip(off and 'Click Check now first.' or tip) end
        end }
    end
    -- The dropdown with the versions a check found.
    local function Versions()
        local w = 0
        for _, v in ipairs(U.versions) do w = math.max(w, C.TextW(v.name)) end
        local arrow = 20
        pcall(function() arrow = tonumber(imgui.GetFrameHeight()) or arrow end)
        w = math.ceil(w + pad * 2 + arrow)
        list[#list + 1] = { w = w, draw = function()
            imgui.SetNextItemWidth(w)
            if (imgui.BeginCombo('##updversion', U.versions[U.pick].name)) then
                for i, v in ipairs(U.versions) do
                    if (imgui.Selectable(v.name .. '  ' .. v.date .. '  ' .. v.what .. '###updv' .. i, i == U.pick)) then U.pick = i end
                end
                imgui.EndCombo()
            else
                C.Tip('The version Update installs')
            end
        end }
    end
    Text('InfoManager ' .. ver, false, ver)
    if (U.job ~= nil) then
        Text('Working...', true)
    else
        Button('Check now', 'updnow', 'Looks on GitHub for newer versions. Nothing is installed.', function() Start('check') end)
        if (#U.versions > 0) then Versions() end
        Button('Update', 'updinstall', 'Installs the picked version. The files it replaces are backed up first\n(config\\addons\\infomanager\\update_backups). A git clone is updated with git.',
            function() Install() end, #U.versions == 0)
        if (U.reload) then Button('Reload the addon', 'updreload', nil, Reload) end
    end
    return list
end
local function RowWidth(list)
    local w = GAP * (#list - 1)
    for _, it in ipairs(list) do w = w + it.w end
    return w
end
function info.DrawUpdateRow()
    local list = RowItems()
    local width = X(imgui.GetContentRegionAvail) -- of a whole row
    local left = width - (X(imgui.GetItemRectMax) - X(imgui.GetCursorScreenPos)) - SPACE -- after the Hide button
    local total = RowWidth(list)
    if (total > left) then
        local first = list[1]
        local full = first.w
        first.w, first.useShort = math.ceil(C.TextW(first.short)), true
        if (RowWidth(list) > left and total <= width) then first.w, first.useShort = full, false end -- a row of its own has room for the name
        total = RowWidth(list)
    end
    if (total <= left) then
        imgui.SameLine(0, SPACE + math.floor(left - total))
    elseif (total < width) then
        imgui.SetCursorPosX(imgui.GetCursorPosX() + math.floor(width - total))
    end
    local used = 0
    for i, it in ipairs(list) do
        if (i > 1) then
            if (total <= width or used + GAP + it.w <= width) then imgui.SameLine(0, GAP); used = used + GAP else used = 0 end
        end
        it:draw()
        used = used + it.w
    end
end
-- What the last check said, for a while (until the reload or the install when there is something to do): at the
-- right edge, under the buttons. sameRow: something was just drawn on that row (Last updated). A text that
-- doesn't fit next to it goes under it, split over as many lines as it needs.
function info.DrawUpdateMsg(sameRow)
    if (U.msg == nil or not (U.job ~= nil or #U.versions > 0 or U.reload or os.clock() < U.msgUntil)) then return end
    local width = X(imgui.GetContentRegionAvail)
    -- An error text can have a % in it, which imgui would read as a format.
    local function Line(t)
        imgui.TextColored(U.color, (t:gsub('%%', '%%%%')))
        if (U.tip ~= nil) then C.Tip((U.tip:gsub('%%', '%%%%'))) end
    end
    local w = math.ceil(C.TextW(U.msg))
    if (sameRow) then
        local left = width - (X(imgui.GetItemRectMax) - X(imgui.GetCursorScreenPos)) - SPACE
        if (w <= left) then
            imgui.SameLine(0, SPACE + math.floor(left - w))
            Line(U.msg)
            return
        end
    end
    local lines, cur = {}, nil
    for word in U.msg:gmatch('%S+') do
        local try = (cur ~= nil) and (cur .. ' ' .. word) or word
        if (cur ~= nil and C.TextW(try) > width) then lines[#lines + 1] = cur; cur = word else cur = try end
    end
    lines[#lines + 1] = cur
    for _, t in ipairs(lines) do
        imgui.SetCursorPosX(imgui.GetCursorPosX() + math.max(math.floor(width - C.TextW(t)), 0))
        Line(t)
    end
end
M.settings = { { name = 'Addon updates', draw = DrawSettings } }

return M
end
