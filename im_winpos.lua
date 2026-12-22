-- InfoManager: window positions per character (user's ask). Every window that registered its
-- position with info.RegisterPos (Character Info, bottom bar, Gil / Items windows, Show / Hide bar,
-- Bags, Timers, Clock, Effect popup, Outpost window) is remembered separately for each of your
-- characters in window_pos.lua. Logging in on another character puts that character's windows
-- where you left them; a character seen for the first time starts from where they are now.
return function(info, ctx)
local C = info.C
local M = {}

local store = C.Load('window_pos.lua') or {} -- { [char] = { [key] = { numbers... } } }
local cur, checkAt, dirty, saveAt = nil, 0, false, 0

local function Same(a, b)
    if (type(a) ~= 'table' or type(b) ~= 'table' or #a ~= #b) then return false end
    for i = 1, #a do if (a[i] ~= b[i]) then return false end end
    return true
end
local function Get(f)
    local ok, t = pcall(f.get)
    if (not ok or type(t) ~= 'table') then return nil end
    local out = {}
    for i = 1, #t do
        local v = t[i]
        out[i] = (type(v) == 'number') and math.floor(v + 0.5) or false
    end
    return out
end

M.present = function()
    if (os.clock() < checkAt) then return end
    checkAt = os.clock() + 2
    if (not C.InGame()) then return end
    local me = C.PlayerName()
    if (me == nil or me == '') then return end
    local fields = info.posFields or {}
    if (me ~= cur) then
        cur = me
        local mine = store[me]
        if (type(mine) == 'table') then
            -- This character has its own spots: move every window there.
            for _, f in ipairs(fields) do
                local t = mine[f.key]
                if (type(t) == 'table' and not Same(t, Get(f))) then pcall(f.set, t) end
            end
        else
            store[me] = {}
        end
    end
    -- Keep this character's current spots (only windows that moved are rewritten).
    local mine = store[me]
    for _, f in ipairs(fields) do
        local t = Get(f)
        if (t ~= nil and not Same(t, mine[f.key])) then mine[f.key] = t; dirty = true end
    end
    if (dirty and os.clock() >= saveAt) then
        dirty, saveAt = false, os.clock() + 10
        pcall(C.Save, 'window_pos.lua', store)
    end
end

M.unload = function()
    if (dirty) then pcall(C.Save, 'window_pos.lua', store) end
end

return M
end
