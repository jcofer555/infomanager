-- InfoManager: hit rates for the Status tab (a column next to the /checkparam details).
-- Counts your own melee and ranged swings from the game's action packets: hits, critical hits and
-- misses against the last monster you attacked, and for this session. Also counts that monster's
-- attacks on you that you evaded (miss / dodge / shadows / parry), so you can see your evasion.
return function(info, ctx)
local imgui = require('imgui')
local C = info.C
local M = {}

local MELEE_HIT = { [1] = true, [67] = true }
local MELEE_CRIT = { [67] = true }
local MELEE_MISS = { [15] = true, [63] = true }
local RANGED_HIT = { [352] = true, [353] = true, [576] = true, [577] = true }
local RANGED_CRIT = { [353] = true }
local RANGED_MISS = { [354] = true }
local AVOID = { [15] = 'miss', [63] = 'miss', [31] = 'shadow', [32] = 'dodge', [70] = 'parry' }

local function New() return { mh = 0, mc = 0, mm = 0, rh = 0, rc = 0, rm = 0, th = 0, te = 0 } end
local S = { mob = nil, mobId = nil, last = New(), session = New(), since = os.time() }
local names = {}

local function MobName(id)
    if (names[id] == nil) then names[id] = C.EntityName(id) or ('#' .. id) end
    return names[id]
end
local function IsMob(id) return id >= 0x01000000 end

local function Target(id)
    if (S.mobId ~= id) then
        S.mobId, S.mob, S.last = id, MobName(id), New()
    end
end

function M.packet_in(e)
    if (e.id ~= 0x028) then return end
    if (not info.settings.Tab('Status')) then return end -- last mob is shown on the Status tab
    local me = C.MyServerId()
    if (me == 0) then return end
    local ok, a = pcall(C.ParseAction, e.data)
    if (not ok or a == nil) then return end
    if (a.actor == me and (a.cat == 1 or a.cat == 2)) then
        for _, t in ipairs(a.targets) do
            if (IsMob(t.id)) then
                Target(t.id)
                for _, r in ipairs(t.acts) do
                    for _, x in ipairs({ S.last, S.session }) do
                        if (a.cat == 1) then
                            if (MELEE_HIT[r.msg]) then x.mh = x.mh + 1 end
                            if (MELEE_CRIT[r.msg]) then x.mc = x.mc + 1 end
                            if (MELEE_MISS[r.msg]) then x.mm = x.mm + 1 end
                        else
                            if (RANGED_HIT[r.msg]) then x.rh = x.rh + 1 end
                            if (RANGED_CRIT[r.msg]) then x.rc = x.rc + 1 end
                            if (RANGED_MISS[r.msg]) then x.rm = x.rm + 1 end
                        end
                    end
                end
            end
        end
    elseif (a.cat == 1 and IsMob(a.actor)) then
        for _, t in ipairs(a.targets) do
            if (t.id == me) then
                for _, r in ipairs(t.acts) do
                    local hit = MELEE_HIT[r.msg]
                    local av = AVOID[r.msg]
                    if (hit or av) then
                        local lists = { S.session }
                        if (a.actor == S.mobId) then lists[2] = S.last end
                        for _, x in ipairs(lists) do
                            if (hit) then x.th = x.th + 1 else x.te = x.te + 1 end
                        end
                    end
                end
            end
        end
    end
end

local function Pct(a, total)
    if (total <= 0) then return '-' end
    return string.format('%d%%  (%d/%d)', math.floor(a / total * 100 + 0.5), a, total)
end

local function Rows(x)
    local m = x.mh + x.mm
    local r = x.rh + x.rm
    local t = x.th + x.te
    return {
        { 'Melee hit rate', Pct(x.mh, m) },
        { 'Melee crit rate', Pct(x.mc, x.mh) },
        { 'Ranged hit rate', Pct(x.rh, r) },
        { 'Ranged crit rate', Pct(x.rc, x.rh) },
        { 'Its attacks avoided', Pct(x.te, t) },
    }
end

-- For the Status tab's "Share to chat": the last mob's name and its numbers (nil before any mob).
function info.CombatShareItems()
    if (S.mob == nil) then return nil end
    local parts = {}
    for _, r in ipairs(Rows(S.last)) do
        if (r[2] ~= '-') then parts[#parts + 1] = r[1] .. ' ' .. r[2]:gsub('%s+', ' ') end
    end
    if (#parts == 0) then parts[1] = 'no swings counted yet' end
    return S.mob, parts
end

-- Drawn by the Status tab as its own column (only for the logged-in character's page).
function info.DrawCombatCol()
    imgui.TextColored({ 1.0, 0.85, 0.4, 1 }, 'Last mob: ' .. (S.mob or 'none yet'))
    if (S.mob ~= nil) then
        imgui.SameLine()
        C.ShareButton('Share', 'combatshare', function(prefix)
            local parts = {}
            for _, r in ipairs(Rows(S.last)) do
                if (r[2] ~= '-') then parts[#parts + 1] = r[1] .. ' ' .. r[2]:gsub('%s+', ' ') end
            end
            if (#parts == 0) then parts[1] = 'no swings counted yet' end
            C.Queue(prefix .. ' ' .. S.mob .. ': ' .. table.concat(parts, ', '))
        end)
        C.Tip('Say the last mob\'s numbers in a chat channel you pick.')
    end
    if (imgui.BeginTable('##combatlast', 2, ImGuiTableFlags_RowBg)) then
        for _, r in ipairs(Rows(S.last)) do
            imgui.TableNextRow()
            imgui.TableNextColumn(); imgui.Text(r[1])
            imgui.TableNextColumn(); imgui.Text(r[2])
        end
        imgui.EndTable()
    end
    imgui.TextColored({ 0.6, 0.9, 1.0, 1 }, 'This session (' .. C.FmtDuration(os.time() - S.since) .. ')')
    if (imgui.BeginTable('##combatsess', 2, ImGuiTableFlags_RowBg)) then
        for _, r in ipairs(Rows(S.session)) do
            imgui.TableNextRow()
            imgui.TableNextColumn(); imgui.Text(r[1])
            imgui.TableNextColumn(); imgui.Text(r[2])
        end
        imgui.EndTable()
    end
    if (imgui.SmallButton('Reset##combatreset')) then S.last, S.session, S.since = New(), New(), os.time() end
    C.Tip('Counted from your own swings since the addon loaded. Hit rate = hits / (hits + misses).')
end

return M
end
