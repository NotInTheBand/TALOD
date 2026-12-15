-- A sampling profile of the Loot page's first open (run by hand: --only loot_ui_profile).
local scenarios, T = ...
scenarios.loot_ui_profile = function()
    if not PROFILE then return end
    local c0 = os.clock()
    debugprofilestop = function() return (os.clock() - c0) * 1000 end
    local ns = T.boot(16001, { playerLevel = 38 })
    MOCK.units.player.level = 38
    for _ = 1, 400 do MOCK.Tick(0.05) end
    if PROFILE_VIEW then ns.LootUI.ShowPage("foryou", "Overview") for _ = 1, 50 do MOCK.Tick(0.05) end end
    local hist = {}
    local function hook()
        local parts = {}
        for lvl = 2, 7 do
            local info = debug.getinfo(lvl, "Sl")
            if not info then break end
            parts[#parts + 1] = tostring(info.short_src):match("[^/]+$") .. ":" .. tostring(info.currentline)
        end
        local k = table.concat(parts, " < ")
        hist[k] = (hist[k] or 0) + 1
    end
    local t0 = os.clock()
    debug.sethook(hook, "", 100)
    ns.LootUI.ShowPage(PROFILE_TAB or "foryou", PROFILE_VIEW)
    debug.sethook()
    local ms = (os.clock() - t0) * 1000
    local list = {}
    for k, n in pairs(hist) do list[#list + 1] = { k, n } end
    table.sort(list, function(a, b) return a[2] > b[2] end)
    PROFILE_OUT = { "first frame ms (with hook) " .. ms }
    for i = 1, math.min(40, #list) do PROFILE_OUT[i + 1] = list[i][2] .. "  " .. list[i][1] end
end
