-- The game's own globals stay the game's. In the client, a value an addon
-- assigns is marked as the addon's (taint), even when it is the same value
-- ("X = X or {}"): every game function that reads it then runs as the addon,
-- and the game refuses its protected calls there (a dialog's OnAccept, the
-- Escape key's handlers) and hides secret values from it. Every global the
-- mock defines stands for one the game owns: an addon file assigning one, or
-- a field of a C_ namespace, fails here. Writing our own entries into the
-- game's tables (StaticPopupDialogs.TALOD_X, UISpecialFrames) is the
-- documented way and is not counted.
local scenarios, T = ...
local check, boot = T.check, T.boot
local rawset, rawget, setmetatable, pairs, type, tostring, debug = rawset, rawget, setmetatable, pairs, type, tostring, debug

local function fromAddon(level)
    local info = debug.getinfo(level, "Sl")
    local src = info and info.source or ""
    if src:sub(1, 1) ~= "@" or src:find("tests", 1, true) then return nil end
    return src:match("[^/\\]+$") .. ":" .. tostring(info.currentline)
end

-- Moves the game's globals behind a guard; returns the list of assignments
-- addon files made and the function that puts _G back.
local function guard()
    local store, hits = {}, {}
    for k, v in pairs(_G) do
        if type(k) == "string" and k ~= "_G" and not k:find("^TALOD") then store[k] = v end
    end
    for k in pairs(store) do rawset(_G, k, nil) end
    local proxies = {}
    for k, v in pairs(store) do
        if k:find("^C_") and type(v) == "table" then
            local inner = v
            proxies[k] = setmetatable({}, {
                __index = inner,
                __newindex = function(_, key, value)
                    local where = fromAddon(3)
                    if where and inner[key] ~= nil then hits[#hits + 1] = k .. "." .. tostring(key) .. " at " .. where end
                    inner[key] = value
                end,
                __pairs = function() return pairs(inner) end,
            })
        end
    end
    for k, p in pairs(proxies) do store[k] = p end
    setmetatable(_G, {
        __index = store,
        __newindex = function(t, k, v)
            if store[k] ~= nil then
                local where = fromAddon(3)
                if where then hits[#hits + 1] = tostring(k) .. " at " .. where end
                store[k] = v
            else
                rawset(t, k, v)
            end
        end,
    })
    return hits, function()
        setmetatable(_G, nil)
        for k, v in pairs(store) do
            if rawget(_G, k) == nil then rawset(_G, k, v) end
        end
    end
end

local function run(iface)
    MOCK.SetGuild()
    local hits, restore = guard()
    local ok, err = pcall(function()
        local ns = boot(iface)
        MOCK.FireEvent("PLAYER_ENTERING_WORLD")
        for _ = 1, 40 do MOCK.Tick(0.1) end
        for _, page in ipairs(ns.Nav.PAGES) do
            ns.Nav.Go(page.key)
            for _, tab in ipairs(page.tabs or {}) do ns.Nav.Go(page.key, tab.key) end
        end
        T.slash("members export")
        if ns.ExportUI and ns.ExportUI.AskClear then pcall(ns.ExportUI.AskClear) end
    end)
    restore()
    check(ok, "the walk ran: " .. tostring(err))
    check(#hits == 0, (iface == 11509 and "era" or "forever") .. ": the addon assigned the game's globals: "
        .. table.concat(hits, "; "))
end

scenarios.taint_no_game_global_assigned = function() run(16001) end
scenarios.taint_no_game_global_assigned_era = function() run(11509) end
