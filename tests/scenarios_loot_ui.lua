-- The Loot page against its build spec: sizes and
-- anchors of every screen at the default window (940 x 620) and the minimum
-- (860 x 520), measured with the anchors resolved (tests/layout.lua); the
-- states (loading, ?, empty, Release A without the simulator); the frame
-- budget of each screen's first open, scroll and refresh on the CPU clock;
-- and the layout traces (tests/trace_loot.py runs loot_ui_trace with
-- TRACE_OUT set and writes them).
local scenarios, T = ...
local check, boot = T.check, T.boot
-- The helpers sit beside this file (a built package, run with --root, has no tests/ of its own).
local HERE = ((debug.getinfo(1, "S").source or ""):gsub(string.char(92), "/"):match("^@(.*)/[^/]+$")) or (ADDON_DIR .. "/tests")
local Layout = dofile(HERE .. "/layout.lua")
local Trace = loadfile(HERE .. "/trace.lua")(Layout)
local Gains = dofile(HERE .. "/fixture_loot_signoff.lua")   -- opts.gains: the sign-off warrior with gains
local SaveFixture = dofile(HERE .. "/fixture_save.lua")     -- opts.large: a large real save's size and shape

local function realMs() return os.clock() * 1000 end
local cpuBase = TALOD_CPU_MS or realMs
local cpuReads = 0   -- reads of the CPU clock (loot_ui_alloc_no_cpu_clock: none in an allocation run)
local function cpuMs() cpuReads = cpuReads + 1 return cpuBase() end
local function plain(s) return (tostring(s or ""):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")) end
local function find(list, fn) for _, v in ipairs(list or {}) do if fn(v) then return v end end end
local function click(b, button) b:Fire("OnClick", button or "LeftButton") end
local function near(a, b, tol) return a and b and math.abs(a - b) <= (tol or 0.51) end

local SIZES = { { 940, 620 }, { 860, 520 } }
local SIM_FILES = { "SimData.lua", "Sim.lua", "SimClassesWarrior.lua", "SimClassesHybrids.lua", "SimClassesCasters.lua",
    "SimClassesPhysical.lua", "SimSets.lua", "SimBuffs.lua", "LootBis.lua" }

-- A clock of Lua instructions (100 per count, 60,000 a "ms", the work gate's rate), counted on the
-- main thread and in every coroutine made while it runs: the same reads on any machine at any
-- load. Sets debugprofilestop; returns the function that takes the hooks off again.
local function BootClock()
    local n, create0 = 0, coroutine.create
    local function hook() n = n + 1 end
    debug.sethook(hook, "", 100)
    coroutine.create = function(f)
        local co = create0(f)
        debug.sethook(co, hook, "", 100)
        return co
    end
    debugprofilestop = function() return n / 600 end
    return function()
        debug.sethook()
        coroutine.create = create0
    end
end

-- The allocation runs hold the collector: stopped from before the boot to the end of the run, it
-- collects in full only where the run says (Collect), never by the heap's size.
-- Lua 5.1's full collection re-arms a stopped collector (collectgarbage("collect") ends by setting
-- a new threshold), so "stop" held only until the next "collect": after the first fixed collection
-- the collector ran by itself again through the setup (the boot, the save's fill, the warm-up), its
-- work landed where the heap's size put it, and the heap's size follows the folder's path (path
-- strings, the test files' chunk names). Weak caches emptied at other points and the exact figures
-- followed the length of the checkout's path (For you's job by 8.9 KB with a path 29 characters
-- longer). Collect stops it again after each collection while held.
local GCHeld = { on = false }
local function Collect()
    collectgarbage("collect")
    if GCHeld.on then collectgarbage("stop") end
end
local function HoldCollector(on)
    GCHeld.on = on and true or false
    if on then Collect() else collectgarbage("restart") end
end

-- Lua's string table (every interned string has a slot in it) doubles when it holds more strings
-- than it has buckets: a new bucket array of twice the size, the old one freed, 512 KB more at once
-- at 64K buckets. The step that made the string that crossed the edge paid for it, so a step's
-- figure followed where the table's edge happened to be: a change that added a few dozen strings
-- anywhere before moved the doubling into or out of a step (the small fixture's search-results open
-- carried one, +524,288 bytes). The allocation runs grow the table first (StrtGrow, outside the
-- measured window): new strings, kept, until it doubles to at least 2^17 buckets' worth of bytes.
-- It then holds just over half of its buckets, the same fill from any start (the folder's path, a
-- few more strings in the addon): no step reaches the next doubling, and a full collection never
-- halves it (Lua halves the table only below a quarter full). StrtCheck at the end of the run
-- makes sure: the next doubling must still be the one after ours (a run that grew past it fails
-- there, rather than carrying a doubling in some step's figure).
-- The doubling is seen in the heap's size: one new string adds its own few bytes, and the bucket
-- array's growth on top when it crosses the edge (the collector is held, nothing else moves it).
local Strt = { n = 0 }
local STRT_JUMP = 128 * 1024     -- bytes: a new string that adds this much doubled the table
local STRT_GROWN = 1024 * 1024   -- grown until a doubling adds this much (2^17 buckets of 8 bytes)
local function StrtNew()
    local m0 = collectgarbage("count")
    local s = string.format("strt~grow~%d", Strt.n + 1)
    local d = (collectgarbage("count") - m0) * 1024
    Strt.n = Strt.n + 1
    Strt[Strt.n] = s
    return d
end
local function StrtGrow()
    if Strt.jump then return end
    local d
    repeat d = StrtNew() until d >= STRT_GROWN
    Strt.jump = d
end
local function StrtCheck(check)
    if not Strt.jump then return end
    local d
    repeat d = StrtNew() until d >= STRT_JUMP
    -- Twice ours: the table is the size it was grown to (four times or more: it doubled in the
    -- run; about ours: it was halved).
    -- The room left is about as many strings as the table had buckets before it was grown
    -- (Strt.jump / 8): only a run that interned that many new strings while measured trips this.
    check(d > 1.5 * Strt.jump and d < 3 * Strt.jump, string.format(
        "the string table resized while the run was measured (its next doubling adds %d bytes, %d expected): the addon "
        .. "interned about %d new strings or more in the measured steps, past the room the run starts with, so a "
        .. "step's figure holds a doubling again", d, 2 * Strt.jump, math.floor(Strt.jump / 8)))
    for i = 1, Strt.n do Strt[i] = nil end
    Strt.n, Strt.jump = 0, nil
end

-- A level 38 Alliance hunter, a few wishes, kills seen.
-- opts.large: a level 60 warrior on a save of a large real save's size (tests/fixture_save.lua).
local function fixture(opts)
    opts = opts or {}
    local o = { playerLevel = opts.large and 60 or 38 }
    if opts.releaseA then o.without = SIM_FILES end
    if opts.classic then o.db = { classicLook = true } end
    -- The game's clock (debugprofilestop) on the CPU clock: background jobs and list fills run in
    -- per-frame steps as in the game, instead of all at once.
    -- opts.noClock (the allocation runs): the setup runs on a pinned clock, the count of Lua
    -- instructions (BootClock), and the caller then measures with no clock at all. The login
    -- warm-up the setup starts is split into frames as in the game, the same way on any machine:
    -- on the CPU clock its split, and so the state the steps start from, moved with the machine's
    -- load (All upgrades' refresh once 157.1 KB against 152.5 while another suite ran).
    -- noClock: the collector is stopped from here on and collects in full at fixed points only (after
    -- the boot, after the save's fill, every 25 frames of the warm-up): run by itself, its work
    -- landed where the heap's size put it, weak caches emptied at other points, the instruction
    -- clock (and so the warm-up's split) moved, and the first measured screen with it (For you's
    -- first open by 13-113 bytes under an address pad).
    local pinned
    if opts.noClock then
        HoldCollector(true)
        pinned = BootClock()
    else
        debugprofilestop = function() return cpuMs() end
    end
    local ns = boot(opts.iface or 16001, o)
    if opts.noClock then Collect() end
    MOCK.class = opts.large and "WARRIOR" or "HUNTER"
    MOCK.units.player.level = opts.level or (opts.large and 60) or 38
    MOCK.units.player.name = "Tavish"
    if opts.large then SaveFixture.Fill(ns, HERE) end
    if opts.noClock then Collect() end
    Layout.Enable()
    -- Seen kills: three loot windows of Herod.
    local L = ns.Loot
    local herod = L.Bosses(1893)[1]
    for i = 1, 3 do
        MOCK.loot = { { 7719, "Raging Berserker's Helm", 1 } }
        GetLootSlotInfo = function(slot) if slot == 1 then return 134000, "Raging Berserker's Helm", 1, nil, 3, false end end
        GetLootSourceInfo = function(slot) if slot == 1 then return "Creature-0-4372-0-1-" .. herod.id .. "-00000" .. i, 1 end end
        MOCK.FireEvent("LOOT_READY", false)
        MOCK.FireEvent("LOOT_OPENED", false)
        MOCK.loot = nil
        MOCK.FireEvent("LOOT_CLOSED")
    end
    if not opts.noWishes then
        local n = 0
        for _, r in ipairs(L.Drops("instance", 1893)) do
            if n < 3 then L.SetWish(r.item, true) n = n + 1 end
        end
        local q = L.Quests(1893)[1]
        if q and q.choice and q.choice[1] then L.SetWish(q.choice[1], true) end
    end
    -- The fixture's gains: the level 38 warrior, his gear, real stats and icons, a finished run.
    if opts.gains then
        Gains.ApplyMock(ns)
        Gains.SaveRun(ns)
    end
    MOCK.Tick(1)
    if pinned then
        pinned()
        debugprofilestop = nil
        ns.LootUI.SetClock(nil)
    end
    return ns, ns.LootUI
end

-- Opens a screen at a size with the window as the layout's root.
local SCREENS = {
    ["for-you-overview"] = function(UI) UI.ShowPage("foryou", "Overview") end,
    ["for-you-all-upgrades"] = function(UI) UI.ShowPage("foryou", "All upgrades") end,
    ["journal-grid"] = function(UI) UI.ShowPage("journal", "Dungeons", { grid = true }) end,
    ["journal-instance"] = function(UI) UI.ShowInstance(1893, { 1891, 1892, 1893, 1894 }) end,
    ["journal-instance-uldaman"] = function(UI) UI.ShowInstance(70) end,
    ["journal-instance-razorfen-downs"] = function(UI) UI.ShowInstance(129) end,
    ["open-world"] = function(UI) UI.ShowZone(1434) end,
    ["wishlist"] = function(UI) UI.ShowPage("wishlist") end,
    ["search-results"] = function(UI) UI.ShowAll("scarlet") UI.state.chip = "item" UI.Refresh() end,
    ["item-pane"] = function(UI, ns)
        UI.ShowInstance(1893, { 1891, 1892, 1893, 1894 })
        local r = ns.Loot.Drops("instance", 1893)[1]
        UI.ShowItem(r.item)
    end,
    ["bis-sheet"] = function(UI) UI.ShowPage("bis", "Sheet") end,
    ["bis-gear"] = function(UI) UI.ShowPage("bis", "Your gear") end,
    ["bis-planner"] = function(UI) UI.ShowPage("bis", "Planner") end,
}
local ORDER = { "for-you-overview", "for-you-all-upgrades", "journal-grid", "journal-instance", "journal-instance-uldaman",
    "journal-instance-razorfen-downs", "open-world", "wishlist", "search-results", "item-pane", "bis-sheet", "bis-gear", "bis-planner" }

local function Settle(UI)
    local D = MOCK.ns.Data
    for _ = 1, 3 do
        for _ = 1, 3000 do
            if not (D.Busy and D.Busy()) then break end
            MOCK.Tick(0.02)
        end
        Layout.Settle()
        UI.Refresh()
        for _ = 1, 20 do
            MOCK.Tick(0.02)
            local busy = UI.LaterBusy and UI.LaterBusy()
            local cv = UI.Views()[UI.state.view] if cv and cv.scroll and cv.scroll.building then busy = true end
            if not busy then break end
        end
    end
    Layout.Settle()
end

local function Open(ns, UI, name, w, h)
    SCREENS[name](UI, ns)
    local f = UI.Frame()
    f:ClearAllPoints()
    f:SetPoint("CENTER", UIParent, "CENTER", 0, 0)
    f:SetSize(w, h)
    Layout.Root(f, w, h)
    Settle(UI)
    SCREENS[name](UI, ns)
    Settle(UI)
    return f
end

local function R(f) local r = Layout.Rect(f) return r and { x = r.l, y = r.t, w = r.r - r.l, h = r.t - r.b, r = r.r, b = r.b } end

-- Every shown part of C inside C (scrolled parts aside); the window's own edge and the page list sit outside by design.
local function NothingOutside(win, w, h, what)
    local bad = {}
    local c = Layout.Rect(win.c)
    for _, e in ipairs(Layout.Tree(win.c)) do
        local f = e.f
        local inScroll = false
        local x = f._parent
        while x and x ~= win do if x._kind == "ScrollFrame" then inScroll = true break end x = x._parent end
        if not inScroll and Layout.Visible(f) and f._kind ~= "FontString" then
            local r = Layout.Rect(f)
            if r and (r.l < c.l - 0.5 or r.r > c.r + 0.5 or r.b < c.b - 0.5 or r.t > c.t + 0.5) and (r.r - r.l) > 0 and (r.t - r.b) > 0 then
                bad[#bad + 1] = (f._kind or "?") .. string.format(" %.0f,%.0f %.0fx%.0f", r.l, h - r.t, r.r - r.l, r.t - r.b)
            end
        end
    end
    check(#bad == 0, what .. ": nothing outside C (" .. table.concat(bad, "; ", 1, math.min(#bad, 4)) .. ")")
end

---------------------------------------------------------------------------
-- Sizes and anchors per screen, at both sizes
---------------------------------------------------------------------------
local function LayoutChecks(classic)
    local ns, UI = fixture({ classic = classic })
    for _, size in ipairs(SIZES) do
        local w, h = size[1], size[2]
        local tag = w .. "x" .. h .. (classic and " classic" or "")
        -- C: TOPLEFT (10, -72), BOTTOMRIGHT (-10, 10).
        local f = Open(ns, UI, "for-you-overview", w, h)
        local c = R(f.c)
        check(near(c.x, 10) and near(c.y, h - 72) and near(c.w, w - 20) and near(c.h, h - 82), tag .. ": C is " .. c.w .. "x" .. c.h)
        local sw = ns.LootGoals and 176 or 226   -- the Goal button takes room from the search box (D-2020)
        check(near(f.search:GetWidth(), sw), tag .. ": search box " .. sw)
        -- For you: two columns.
        local v = UI.Views().overview
        check(near(R(v.left).w, 286) and near(R(v.left).h, R(f.content).h), tag .. ": left column 286 x " .. R(v.left).w .. "," .. R(v.left).h .. " full height")
        check(near(R(v.card).h, 122), tag .. ": character card 122")
        check(near(R(v.card.portrait).w, 64) and not v.card.portrait.round, tag .. ": portrait 64, square")
        -- The band gives way (150 under 480 of view, down to 112) so Next upgrades holds two rows at least.
        local bandH = R(v.banner).h
        check(h == 620 and near(bandH, 176) or (bandH >= 112 and bandH <= 150), tag .. ": banner " .. bandH)
        check(v:RowsFit() >= 2, tag .. ": Next upgrades fits " .. v:RowsFit() .. " rows")
        check(near(R(v.right).x, R(v.left).r + 8) and near(R(v.right).r, c.x + c.w), tag .. ": right column to C's right edge")
        check(near(R(v.more).h, 129), tag .. ": More dungeons 129")
        for _, t in ipairs(v.tiles) do if t:IsShown() then check(near(R(t).h, 110), tag .. ": tile 110") end end
        check(not v.banner.rule, tag .. ": no accent rule under the band")
        check(v.banner.shade1.gradient.orientation == "HORIZONTAL" and near(R(v.banner.shade1).w, math.floor((R(v.banner).w - 2) * 0.68 + 0.5)),
            tag .. ": shade 1 is a 68% horizontal gradient")
        check(v.banner.name.roleSize == 30 and v.banner.name.role == "display", tag .. ": band name in display 30")
        for _, r in ipairs(v.scroll:Used("drop")) do
            check(near(R(r).h, 44) and near(R(r.iconEdge).w, 34) and r.star:IsShown(), tag .. ": item row 44, icon 34, star")
            check(near(R(r.next and r or r).x, R(v.next.content).x), tag .. ": rows fill the card")
        end
        local nextBottom = R(v.next).b
        check(nextBottom >= R(v.more).y + 8 - 0.5, tag .. ": Next upgrades ends 8 above the tiles")
        NothingOutside(f, w, h, tag .. " For you")
        -- All upgrades: the list with a star column.
        Open(ns, UI, "for-you-all-upgrades", w, h)
        local up = UI.Views().upgrades
        check(near(R(up.card).y, R(f.content).y - 30), tag .. ": All upgrades card 8 under the 22 toolbar")
        NothingOutside(f, w, h, tag .. " All upgrades")
        -- Journal grid: toolbar 28, band 112, tiles 96, 4 columns (3 under 880).
        Open(ns, UI, "journal-grid", w, h)
        local j = UI.Views().journal
        check(near(R(j.toolbar).h, 28) and near(R(j.banner).h, 112), tag .. ": toolbar 28, band 112")
        check(j.banner.name.roleSize == 24, tag .. ": band name 24")
        local cards = j.scroll:Used("card")
        check(#cards > 0 and near(R(cards[1]).h, 96), tag .. ": tiles 96 high")
        local cols = 0
        for _, t in ipairs(cards) do if near(R(t).y, R(cards[1]).y) then cols = cols + 1 end end
        check(cols == (c.w < 880 and 3 or 4), tag .. ": " .. cols .. " tile columns")
        check(cards[1].topShade.gradient and cards[1].footShade.gradient, tag .. ": tile gradients, no flat bars")
        NothingOutside(f, w, h, tag .. " Journal")
        -- One instance: list 132, band 96, mode bar 22, quests 250, boss headings 34 with round portraits 28.
        Open(ns, UI, "journal-instance", w, h)
        local iv = UI.Views().instance
        check(near(R(iv.list).w, 132) and near(R(iv.head).h, 96) and near(R(iv.mode).h, 22), tag .. ": list 132, band 96, mode bar 22")
        check(near(R(iv.quests).w, 250) and near(R(iv.quests).r, c.x + c.w), tag .. ": quests column 250 at C's right")
        local heads = iv.scroll:Used("boss")
        check(#heads > 0 and near(R(heads[1]).h, 34), tag .. ": boss heading 34")
        local hb = find(heads, function(x) return x.display end)
        if hb then check(near(R(hb.portrait).w, 28) and hb.portrait.shape == true, tag .. ": boss portrait 28, round") end
        -- No face the client can draw: the square form with its level tag, never an empty ring (spec 3.3).
        local face = SetPortraitTextureFromCreatureDisplayID
        SetPortraitTextureFromCreatureDisplayID = nil
        local fp = ns.Style.Portrait(UIParent, 28, true)
        fp:SetDisplay(4321, 30)
        check(fp.shape == false and fp.badge:IsShown() and not fp.face:IsShown(), tag .. ": no face, square portrait with its level tag")
        SetPortraitTextureFromCreatureDisplayID = face
        local tiles = iv.places:Used("place")
        -- Tiles 40; a name too long for one line wraps to two in a 54 high tile, never cut.
        check(#tiles > 0, tag .. ": instance list tiles")
        for _, t in ipairs(tiles) do
            local th, long = R(t).h, Layout.TextWidth(t.name) > R(t).w - 16
            check(near(th, long and 54 or 40), tag .. ": place tile " .. tostring(t.inst and t.inst.name) .. " " .. th .. " high")
        end
        NothingOutside(f, w, h, tag .. " instance")
        -- The item pane beside it: 250 in an instance; the quests column hides.
        Open(ns, UI, "item-pane", w, h)
        check(near(R(f.pane).w, 250) and not iv.quests:IsShown(), tag .. ": pane 250 beside the instance, quests hidden")
        check(near(R(iv.bosses).r, R(f.pane).x - 8), tag .. ": the list ends 8 left of the pane")
        UI.CloseItem()
        -- Open world: zones 220, band 84, cards with portraits 44 and compact drops 38.
        Open(ns, UI, "open-world", w, h)
        local wv = UI.Views().world
        check(near(R(wv.left).w, 220) and near(R(wv.band).h, 84), tag .. ": zones 220, band 84")
        local rc = find(wv.scroll:Used("rare"), function(x) return x.creature end)
        if rc then
            check(near(R(rc.portrait).w, 44), tag .. ": rare portrait 44")
            for _, r in ipairs(rc.rows) do if r:IsShown() then check(near(R(r).h, 38) and near(R(r.iconEdge).w, 26), tag .. ": compact drop 38, icon 26") end end
        end
        for _, z in ipairs(wv.zones:Used("zone")) do check(near(R(z).h, 26), tag .. ": zone rows 26") break end
        NothingOutside(f, w, h, tag .. " Open world")
        -- Wishlist: Where to go 200 with 54 tiles, toolbar 28, strips 34.
        Open(ns, UI, "wishlist", w, h)
        local wl = UI.Views().wishlist
        check(near(R(wl.left).w, 200) and near(R(wl.toolbar).h, 28), tag .. ": Where to go 200, toolbar 28")
        local wt = wl.where:Used("where")
        check(#wt > 0 and near(R(wt[1]).h, 54), tag .. ": Where to go tiles 54")
        local st = wl.scroll:Used("strip")
        check(#st > 0 and near(R(st[1]).h, 34), tag .. ": group strips 34")
        NothingOutside(f, w, h, tag .. " Wishlist")
        -- An item pane elsewhere: 270.
        UI.ShowItem(wl.scroll:Entries("drop")[1].data.item)
        Settle(UI)
        check(near(R(f.pane).w, 270), tag .. ": pane 270")
        UI.CloseItem()
        -- Search results: a card with the list under a two-line toolbar.
        Open(ns, UI, "search-results", w, h)
        local rv = UI.Views().results
        -- The title bar's box is the search; the toolbar keeps only "‹ Back" (the chips beside it).
        check(rv.box == nil and near(R(rv.chips).x, R(rv.back).r + 8), tag .. ": no second search box, the chips beside Back")
        NothingOutside(f, w, h, tag .. " search")
    end
end

scenarios.loot_ui_layout = function() LayoutChecks(false) end
scenarios.loot_ui_layout_classic = function() LayoutChecks(true) end

-- Best in Slot: at both sizes, with and without the item pane beside it,
-- no string in the view is cut, the toolbar's parts never overlap, the count line sits 6 above
-- the model, an empty cell says "empty" or ? (never the slot twice), a cell under 120 wide is
-- its icon alone (40 square), and Simulate / Export are the toolbar's only.
local function CutIn(root, what)
    local bad = {}
    for _, e in ipairs(Layout.Tree(root)) do
        local x = e.f
        if x._kind == "FontString" and Layout.Visible(x) and not x._wrap and (x._text or "") ~= "" then
            local inScroll = false
            local p = x._parent
            while p and p ~= root do if p._kind == "ScrollFrame" then inScroll = true break end p = p._parent end
            local r = Layout.Rect(x)
            if not inScroll and r and Layout.TextWidth(x) > (r.r - r.l) + 1.5 then bad[#bad + 1] = plain(x._text) end
        end
    end
    check(#bad == 0, what .. ": nothing cut (" .. table.concat(bad, "; ", 1, math.min(#bad, 5)) .. ")")
end
local function Apart(a, b, what)
    local ra, rb = Layout.Rect(a), Layout.Rect(b)
    if not (ra and rb) or not Layout.Visible(a) or not Layout.Visible(b) then return end
    local ix = math.min(ra.r, rb.r) - math.max(ra.l, rb.l)
    local iy = math.min(ra.t, rb.t) - math.max(ra.b, rb.b)
    check(ix <= 0.5 or iy <= 0.5, what .. ": no overlap")
end
local function BisLayout(classic)
    local ns, UI = fixture({ classic = classic })
    if not ns.LootBis then return end
    local B = ns.LootBis
    for _, size in ipairs(SIZES) do
        for _, pane in ipairs({ false, true }) do
            for _, name in ipairs({ "bis-sheet", "bis-gear", "bis-planner" }) do
                local w, h = size[1], size[2]
                local tag = name .. " " .. w .. "x" .. h .. (pane and " pane" or "") .. (classic and " classic" or "")
                local f = Open(ns, UI, name, w, h)
                if pane then
                    UI.ShowItem(ns.Loot.Drops("instance", 1893)[1].item)
                    Settle(UI)
                else
                    UI.CloseItem()
                    Settle(UI)
                end
                local v = B.View()
                local parts = { v.title, v.filterBtn, v.setLabel, v.sets, v.export, v.run }
                for i = 1, #parts do for j = i + 1, #parts do Apart(parts[i], parts[j], tag .. " toolbar " .. i .. "/" .. j) end end
                CutIn(v, tag)
                if name ~= "bis-gear" then
                    check(Layout.Rect(v.model).t <= Layout.Rect(v.found).b - 6 + 0.5, tag .. ": the count line 6 above the model")
                end
                for slot, c in pairs(v.cells) do
                    if not c.itemId and not c.compact then
                        local l2 = plain(c.gain:GetText())
                        check(l2 == "empty" or l2 == "?", tag .. ": empty cell line 2 is empty or ?, not " .. l2)
                    end
                    if not c.index then
                        local cw = Layout.Rect(c).r - Layout.Rect(c).l
                        check((cw < 120) == (c.compact and true or false), tag .. ": a cell " .. cw .. " wide is icon-only under 120")
                        if c.compact then check(near(R(c.iconEdge).w, 40) and not c.name:IsShown(), tag .. ": icon-only 40") end
                    end
                end
                if name == "bis-gear" then
                    check(#v.scroll:Used("bbuttons") == 0, tag .. ": no Simulate / Export in the panel")
                    check(v.export:IsShown() and v.run:IsShown(), tag .. ": the toolbar's Simulate and Export")
                end
                if name == "bis-planner" then check(v.compare.sim == nil, tag .. ": the card has no Simulate of its own") end
            end
        end
    end
    UI.CloseItem()
end
scenarios.loot_ui_layout_bis = function() BisLayout(false) end
scenarios.loot_ui_layout_bis_classic = function() BisLayout(true) end

-- All upgrades and search (with the instant results):
-- item rows of 44 (icon 34, two lines, a source tag that fits, chance, gain, star) under
-- the group lines; never "-"; nothing cut in the toolbars, chips and tags; the results
-- light no tab, show no level 0 and name their columns; the instant results are the
-- 420 menu with its 30 query line, label lines and rows of 34.
local function UpSearchLayout(classic)
    local ns, UI = fixture({ classic = classic })
    for _, size in ipairs(SIZES) do
        local w, h = size[1], size[2]
        local tag = w .. "x" .. h .. (classic and " classic" or "")
        local f = Open(ns, UI, "for-you-all-upgrades", w, h)
        local up = UI.Views().upgrades
        CutIn(up, tag .. " All upgrades")
        local rows = up.scroll:Used("drop")
        check(#rows > 3, tag .. ": item rows drawn (" .. #rows .. ")")
        local srcOf = {}
        for _, e in ipairs(up.scroll:Entries("drop")) do if e.frame then srcOf[e.frame] = e.data.up.c.source end end
        for _, r in ipairs(rows) do
            check(near(R(r).h, 44) and near(R(r.iconEdge).w, 34), tag .. ": a 44 row with a 34 icon")
            check(r.star:IsShown() and r.sub:IsShown(), tag .. ": the star and the second line")
            local t = r.tagPool and r.tagPool[1]
            -- One source tag a row: a quest reward's chance cell says "quest", no "Quest" tag.
            if srcOf[r] == "quest" then
                check(not (t and t:IsShown() and plain(t.text:GetText()) == "Quest"), tag .. ": a quest row has one source mark")
            else
                check(t and t:IsShown(), tag .. ": the source tag")
            end
            if t and t.text then check(Layout.TextWidth(t.text) <= R(t).w + 0.5, tag .. ": the source tag fits: " .. plain(t.text:GetText())) end
            for _, fs in ipairs({ r.sub, r.chanceText, r.gainText }) do
                local s = plain(fs:GetText() or "")
                check(not s:find("^%-") and not s:find(" %- ") and s ~= "-", tag .. ": never - (" .. s .. ")")
            end
        end
        check(#up.scroll:Used("title") >= 1, tag .. ": the group lines")
        -- "Not for you" is never under "You can wear these now"; it is the last group.
        local group, sawNot = nil, false
        for _, it in ipairs(up.list.items) do
            local arg = it._arg
            local text = it.text or (arg and arg.text)
            if it.header or (arg and arg.header) then
                group = plain(text or "")
                check(not sawNot, tag .. ": Not for you is the last group (" .. group .. " after it)")
                if group:find("^Not for you") then sawNot = true end
            elseif it.up and group and group:find("^You can wear") then
                check(ns.Loot.Usable(it.up.c.item) ~= false, tag .. ": no not-for-you row among those you can wear now")
            end
        end
        -- A source chip with nothing is hidden.
        for _, b in ipairs(up.chips.chips) do
            local n = tonumber(plain(b.count:GetText() or ""))
            if b.key ~= "all" and n == 0 and UI.state.source ~= b.key then check(not b:IsShown(), tag .. ": the empty chip " .. b.key .. " hidden") end
        end
        -- Search results: no tab lit, no second box, columns named, never level 0.
        Open(ns, UI, "search-results", w, h)
        local rv = UI.Views().results
        check(UI.Frame().tabs.selected == nil, tag .. ": the results light no tab")
        -- The toolbar, chips, filters and column titles (a long name in the dense list may end in "…").
        for _, part in ipairs({ rv.back, rv.chips, rv.list.head, rv.filterBtns[1], rv.filterBtns[2], rv.filterBtns[3], rv.filterBtns[4] }) do
            CutIn(part, tag .. " results")
        end
        local heads = {}
        for _, c in ipairs(rv.list.head and rv.list.head.cols or {}) do
            if c:IsShown() and (c:GetText() or "") ~= "" then heads[#heads + 1] = plain(c:GetText()) end
        end
        local named = table.concat(heads, ",")
        -- The gain column is named after a goal other than Damage (D-2026): Leveling below level 60.
        local goal = ns.LootGoals.Main()
        for _, want in ipairs({ goal == "damage" and "Gain" or ns.LootGoals.Short(goal), "Chance", "Level", "From", "Slot" }) do
            check(named:find(want, 1, true), tag .. ": the column " .. want .. " named (" .. named .. ")")
            for _, c in ipairs(rv.list.head.cols) do
                if plain(c:GetText()) == want then check(R(c).w >= Layout.TextWidth(c) - 0.5, tag .. ": " .. want .. " not cut") end
            end
        end
        local itemRows = 0
        for _, it in ipairs(rv.list.items) do
            if it.result and it.cols then
                itemRows = itemRows + 1
                check(plain(it.cols[3]) ~= "0", tag .. ": no level 0 (" .. tostring(it.result.label) .. ")")
                -- The gain is a plain figure (or the unknown tag), never a boxed figure.
                local g = it.cols[1]
                check(g == ns.UNKNOWN or type(g) == "string", tag .. ": the gain is a plain figure")
            end
        end
        -- The count is the rows listed.
        check(plain(rv.what:GetText() or "") == itemRows .. (itemRows == 1 and " item" or " items"), tag .. ": the count " .. plain(rv.what:GetText() or "") .. " for " .. itemRows .. " rows")
        -- With the item pane open the filters stay in the view (wrapping), the card
        -- starts under them, the Item column keeps 150 (From goes first; Slot under 560 of list).
        local first = rv.list.items[1]
        if first and first.itemId then UI.ShowItem(first.itemId) Settle(UI) end
        check(UI.Frame().pane and UI.Frame().pane:IsShown(), tag .. ": the item pane is open")
        local vr = Layout.Rect(rv)
        local low = 0
        for _, b in ipairs(rv.filterBtns) do
            if b:IsShown() then
                local br = Layout.Rect(b)
                check(br.r <= vr.r + 0.5, tag .. ": with the pane, the filter " .. plain(b.label:GetText()) .. " stays in the view")
                low = math.max(low, vr.t - br.b)
            end
        end
        check(vr.t - Layout.Rect(rv.holder).t >= low + 0.5, tag .. ": the card starts under the filters")
        local cw = rv.list.colWidths
        local lw = R(rv.holder).w
        check((cw[5] ~= false) == (lw - 8 >= 560), tag .. ": Slot only from 560 of list (" .. lw .. ")")
        for _, r in ipairs(rv.list.rows) do
            if r:IsShown() and r.item and r.item.itemId then
                check(R(r.text).w >= 150 - 0.5, tag .. ": the Item column keeps 150 (" .. R(r.text).w .. ")")
                break
            end
        end
        UI.CloseItem()
    end
    -- Instant results: the 420 menu under the title bar's box.
    UI.ShowPage("wishlist")
    local box = UI.Frame().search
    box:SetText("scarlet")
    box:Fire("OnTextChanged")
    MOCK.Tick(0.3)
    local quick = _G[ns.FRAME .. "LootSearchResults"]
    check(quick and quick:IsShown(), "the instant results show")
    Layout.Root(UIParent, 1920, 1080)
    check(near(R(quick).w, 420), "420 wide")
    check(near(R(quick.query).h, 30) and quick.showAll:IsShown() and plain(quick.showAll.text:GetText()):find("^Show all %d+"), "the query line with Show all n")
    check(near(R(quick).r, R(box).r), "right edges aligned with the box")
    local shown = 0
    for _, b in ipairs(quick.rows) do
        if b:IsShown() then
            shown = shown + 1
            check(near(R(b).h, 34), "rows of 34")
        end
    end
    check(shown > 0 and shown <= 12, "up to three per group: " .. shown)
    local labels = 0
    for _, l in ipairs(quick.labels) do if l:IsShown() then labels = labels + 1 end end
    check(labels >= 1, "label lines")
    UI.CloseQuick()
end
scenarios.loot_ui_layout_upsearch = function() UpSearchLayout(false) end
scenarios.loot_ui_layout_upsearch_classic = function() UpSearchLayout(true) end
-- Open world and Wishlist: at both sizes, a zone row's name and
-- "here" tag end before its rare count; a card's "2 camps" sits on the header's second line
-- after the kind tag, above the first drop; a drop's chance is never cut; the Wishlist's
-- "n places" counts the Where to go tiles and "from n sources" the group cards; a disabled
-- "Add my Best in Slot" says why beside it.
local function WorldWishLayout(classic)
    local ns, UI = fixture({ classic = classic })
    local function Cut(fs) local r = Layout.Rect(fs) return r and Layout.TextWidth(fs) > (r.r - r.l) + 1.5 end
    for _, size in ipairs(SIZES) do
        local w, h = size[1], size[2]
        local tag = w .. "x" .. h .. (classic and " classic" or "")
        Open(ns, UI, "open-world", w, h)
        local wv = UI.Views().world
        -- The zone you are in, with a long name: its "here" tag and name stay left of the count.
        local zs = wv.zones:Used("zone")
        check(#zs > 0, tag .. ": zone rows")
        for _, z in ipairs(zs) do
            local rr = Layout.Rect(z.rares)
            local right = Layout.Rect(z.here:IsShown() and z.here or z.name)
            check(rr and right and right.r <= rr.l + 0.5, tag .. ": zone row " .. plain(z.name:GetText()) .. " ends before its rare count")
            check(not Cut(z.rares) and not Cut(z.level), tag .. ": rare count and level not cut")
        end
        local cards = wv.scroll:Used("rare")
        check(#cards > 0, tag .. ": cards")
        for _, c in ipairs(cards) do
            local t, sub = Layout.Rect(c.tag), Layout.Rect(c.sub)
            check(sub and t and math.abs((sub.t + sub.b) / 2 - (t.t + t.b) / 2) <= 1 and sub.l >= t.r, tag .. ": " .. plain(c.sub:GetText()) .. " after the kind tag, on its line")
            local first = c.rows[1]
            if first and first:IsShown() then
                check(sub.b >= Layout.Rect(first).t - 0.5, tag .. ": the header's second line above the first drop")
                for _, r in ipairs(c.rows) do
                    if r:IsShown() and r.chanceText:IsShown() then check(not Cut(r.chanceText), tag .. ": chance " .. plain(r.chanceText:GetText()) .. " not cut") end
                end
            end
        end
        Open(ns, UI, "wishlist", w, h)
        local wl = UI.Views().wishlist
        local tiles = #wl.where:Entries("where")
        local groups = #wl.scroll:Entries("groupcard")
        check(plain(wl.left.sub:GetText()) == tiles .. (tiles == 1 and " place" or " places"), tag .. ": places = tiles (" .. plain(wl.left.sub:GetText()) .. ", " .. tiles .. ")")
        check(plain(wl.sources:GetText()) == "from " .. groups .. (groups == 1 and " source" or " sources"), tag .. ": sources = group cards (" .. plain(wl.sources:GetText()) .. ", " .. groups .. ")")
        if wl.extra and wl.extra.whyText then
            local b = wl.extra
            if not b:IsEnabled() then
                check(b.whyText:IsShown() and (b.whyText:GetText() or "") ~= "" and b.why, tag .. ": a disabled Add my Best in Slot says why")
                local wr, br, qr = Layout.Rect(b.whyText), Layout.Rect(b), Layout.Rect(wl.quickTag)
                check(wr.r <= br.l and wr.l >= qr.r, tag .. ": the reason sits between the quick switch tag and the button")
            else
                check(not b.whyText:IsShown(), tag .. ": no reason while enabled")
            end
        end
    end
end
scenarios.loot_ui_layout_world_wish = function() WorldWishLayout(false) end
scenarios.loot_ui_layout_world_wish_classic = function() WorldWishLayout(true) end

---------------------------------------------------------------------------
-- States: Release A, unknown, loading, empty, hidden level
---------------------------------------------------------------------------
scenarios.loot_ui_states = function()
    -- Release A: no Best in Slot tab, every gain the unknown tag, one sentence about the simulator.
    local ns, UI = fixture({ releaseA = true })
    check(not ns.Sim and not ns.LootBis, "Release A: no simulator files")
    local f = Open(ns, UI, "for-you-overview", 940, 620)
    check(not UI.TabKeys():find("bis", 1, true), "no Best in Slot tab")
    local v = UI.Views().overview
    check(plain(v.set.note:GetText()) == "Best in Slot arrives with the simulator", "the set card's one line")
    check(plain(v.banner.line2:GetText()) == "ranked by level and drop chance", "the band says how it ranks")
    check(not f.run:IsShown(), "no run strip")
    for _, r in ipairs(v.scroll:Used("drop")) do check(r.gainTag:IsShown() and r.gainTag.tone == "unknown", "gain: the unknown tag") end
    Open(ns, UI, "journal-instance", 940, 620)
    for _, r in ipairs(UI.Views().instance.scroll:Used("drop")) do check(r.gain.tone == "unknown", "instance gains ?") end
    -- Loading: a row of an item nothing knows yet; ? once the client says it has none.
    local s = UI.Views().instance.scroll
    local r = s:Used("drop")[1]
    UI.FillDrop(r, { item = 999998 })
    check(plain(r.name:GetText()):find("Loading", 1, true) and not r.gainTag:IsShown() and not r.icon:IsShown(), "loading row")
    -- Empty wishlist: one line, a third of the way down.
    for _, w in ipairs(ns.Loot.Wishes()) do ns.Loot.SetWish(w.id, false) end
    MOCK.Tick(1)
    Open(ns, UI, "wishlist", 940, 620)
    local wl = UI.Views().wishlist
    check(wl.empty:IsShown() and plain(wl.empty:GetText()) == "Your wishlist is empty. Star an item anywhere in Loot.", "empty wishlist line")
    -- Search with nothing found.
    UI.ShowAll("zzzzqqq")
    Settle(UI)
    local items = UI.Views().results.list.items
    check(items[1] and plain(items[1].text):find("Nothing found for", 1, true), "nothing found line")
    -- Hidden level: the band says so; nothing filtered by level.
    UnitLevel = function() return nil end
    Open(ns, UI, "for-you-overview", 940, 620)
    check(plain(v.banner.meta:GetText()):find("Your level is hidden", 1, true), "hidden level: the band's line")
end

-- No safety tone and no GameFont template on the page (checklist 8, 12).
scenarios.loot_ui_tones = function()
    local ns, UI = fixture()
    local Style = ns.Style
    local safety = {}
    for _, tone in ipairs({ "safe", "threshold", "danger" }) do
        local c = ns.GetColor(tone)
        safety[#safety + 1] = c
    end
    local templates = {}
    for _, name in ipairs(ORDER) do
        if SCREENS[name] and (name:sub(1, 3) ~= "bis" or ns.LootBis) then
            local f = Open(ns, UI, name, 940, 620)
            for _, e in ipairs(Layout.Tree(f)) do
                local x = e.f
                if x._kind == "FontString" and Layout.Visible(x) then
                    local o = x._fontObject
                    local which = (type(o) == "table" and o._name) or (type(o) == "string" and o) or x._template
                    if which and tostring(which):find("^GameFont") then templates[name .. ":" .. tostring(which)] = true end
                end
            end
        end
    end
    local list = {}
    for k in pairs(templates) do list[#list + 1] = k end
    table.sort(list)
    check(#list == 0, "no GameFont template on the page: " .. table.concat(list, ", "))
end

---------------------------------------------------------------------------
-- Frame budget: first open, scroll and refresh of every screen, worst frame
---------------------------------------------------------------------------
local BUDGET = 4.07
UI_BUDGET = UI_BUDGET or {}

-- How every budget test here measures a frame (the screens, scroll, refresh and For you's job):
-- * Time is the addon's own work. The collector is stopped for the frame and its pending work
--   is done between frames, outside the measurement (GC.Between: a full collection whenever the
--   heap grew by GC_EVERY_KB). The mock keeps every widget as a Lua table rewritten by each
--   SetPoint / SetText, so the end of a collection cycle in the mock costs several ms more than
--   the client's (widgets in C) and landed in whichever frame it fell on.
-- * The garbage is not hidden: the allocation runs below (loot_ui_alloc*) count what the addon
--   allocates on the same screens and job, the mock's own widget tables taken out
--   (MOCK.TrackAlloc), and cap it at today's figures (ALLOC). loot_ui_alloc_gate checks that a
--   wasteful variant fails that cap.
-- Collector control lives only here: shipped code never stops, steps or forces it (run.py checks).
local GC_EVERY_KB = 8 * 1024
local GC = { base = nil, clock = cpuMs }   -- clock: the work gate swaps in its instruction clock
function GC.Frame(fn)
    if GC.watching then GC.inFrame = {} end
    collectgarbage("stop")
    local m0 = collectgarbage("count")
    local t0 = GC.clock()
    fn()
    local ms = GC.clock() - t0
    local kb = collectgarbage("count") - m0
    collectgarbage("restart")
    if GC.watching then GC.what = table.concat(GC.inFrame, ", ") end
    GC.Between()
    return ms, kb > 0 and kb or 0
end
-- What ran in a measured frame (Data's own timings of the pieces), for the reports: on while a
-- budget fixture runs (Data.Time wrapped).
-- Only the time gates watch: the work and allocation runs measure GC.Frame's own code too.
function GC.Watch(D)
    GC.watching = true
    local time0 = D.Time
    D.Time = function(kind, name, ms)
        if ms and ms >= 0.5 and GC.watching and GC.inFrame then
            GC.inFrame[#GC.inFrame + 1] = string.format("%s %s %.2f", kind, type(name) == "string" and name or "window", ms)
        end
        return time0(kind, name, ms)
    end
end
-- GC.every (the work runs): a full collection every that many frames instead, whatever the
-- heap: the heap's size follows the text of these files too (the string table), and a collection
-- that came a frame earlier or later emptied the weak caches at another point, so the work figures
-- moved with an edit of a test file.
-- Lua's concatenation buffer (the global state's Mbuffer) grows to the longest concatenation made
-- so far and each full collection halves it: its regrowth inside a measured step followed the
-- longest string concatenated before, and the harness concatenates the checkout's path (chunk
-- names, file paths), so the exact figures followed the folder's path length. After every
-- collection the buffer is set to one fixed size (a 64 KB concatenation, made outside the
-- measured window), so a step regrows it the same way from any folder.
-- The same for the thread's Lua stack: a full collection halves a thread's stack and call list
-- when less than a quarter is in use, and the next deep call grows them again (2-3 KB a time,
-- counted in that step). Which step paid for the regrowth followed the order the calls came in,
-- and that order follows the order of tables keyed by tables (frames, rows), which is the order of
-- their addresses: the same tree came out in one of two states with the folder's path or an
-- address pad (login 9,093,611 or 9,093,483 bytes; For you's job 28,492,521 or 28,492,201). After
-- every collection the stack is grown again to a fixed depth (Deep: 300 calls, outside the
-- measured window), deeper than any step's own calls, so no step grows it.
local FIX_A, FIX_B = string.rep("a", 32768), string.rep("b", 32768)
local FIX_DEPTH = 300
local function Deep(n, a, b, c, d, e, f, g, h)
    if n <= 0 then return 0 end
    return Deep(n - 1, a, b, c, d, e, f, g, h) + 1
end
function GC.FixBuffer()
    local s = FIX_A .. FIX_B
    s = nil
    -- Only while the collector is held (the allocation runs): the work runs count every
    -- instruction on their clock, and these calls would move where their slices fall.
    if GCHeld.on then Deep(FIX_DEPTH) end
end

function GC.Between()
    if GC.every then
        GC.n = (GC.n or 0) + 1
        if GC.base and GC.n < GC.every then return end
        GC.n = 0
        Collect()
        GC.FixBuffer()
        GC.base = collectgarbage("count")
        return
    end
    local now = collectgarbage("count")
    if not GC.base or now - GC.base > GC_EVERY_KB then
        Collect()
        GC.base = collectgarbage("count")
    end
end


-- What happens to an open screen besides opening, scrolling and redrawing it: a group chat line
-- and a group loot line (Groups records both; the item pane's groups index follows them), a bag
-- change and an equipment change (both move the "bags" source and the gains).
local EVENT_ORDER = { "chat", "loot", "bag", "equip" }
local EVENTS = {
    chat = function() MOCK.FireEvent("CHAT_MSG_PARTY", "fixture says hi", "Buddy-Mockrealm") end,
    loot = function()
        MOCK.FireEvent("CHAT_MSG_LOOT", "Buddy receives loot: |cff1eff00|Hitem:7719::::::::60:::::::|h[Fixture Item 7719]|h|r.")
    end,
    bag = function() MOCK.FireEvent("BAG_UPDATE", 0) MOCK.FireEvent("BAG_UPDATE_DELAYED") end,
    equip = function() MOCK.FireEvent("PLAYER_EQUIPMENT_CHANGED", 1, false) end,
}

-- The first few shown frames of the open view (and the item pane) that react to the mouse, in
-- creation order: rows, tiles, cells, chips. A hover is OnEnter (its tooltip, with the item
-- tooltip's sections run as the game's post-call does: MOCK.itemTooltips), then OnLeave.
local HOVERS = 4
local function HoverTargets(UI)
    local roots = {}
    local v = UI.Views()[UI.state.view]
    if v then roots[v] = true end
    local f = UI.Frame()
    if f and f.pane and f.pane:IsShown() then roots[f.pane] = true end
    local out = {}
    for _, w in ipairs(MOCK.frames) do
        if w._scripts and w._scripts.OnEnter and w:IsShown() then
            local x, shown, under = w._parent, true, false
            while x do
                if not x:IsShown() then shown = false break end
                if roots[x] then under = true end
                x = x._parent
            end
            if shown and under then
                out[#out + 1] = w
                if #out >= HOVERS then break end
            end
        end
    end
    return out
end
local function Hover(targets)
    for _, w in ipairs(targets) do
        w:Fire("OnEnter")
        w:Fire("OnLeave")
    end
end

local function Busy(UI)
    local D = MOCK.ns.Data
    if (UI.LaterBusy and UI.LaterBusy()) or (D.Busy and D.Busy()) then return true end
    local cv = UI.Views()[UI.state.view]
    return cv and cv.scroll and cv.scroll.building and true or false
end

local function Frames(UI, first, firstKb, acc)
    local worst, worstKb = first, firstKb or 0
    GC.worstWhat = "the call: " .. (GC.what or "")
    for _ = 1, 60 do
        local busy = Busy(UI)
        local used, kb = GC.Frame(function() MOCK.Tick(0.02) end)
        if used > worst then worst, GC.worstWhat = used, GC.what end
        if kb > worstKb then worstKb = kb end
        if acc then acc.kb = acc.kb + kb end
        if not busy then break end
    end
    return worst, worstKb
end

-- One screen: first open (the open call, its staged frames, 100 background ticks), six scrolls
-- and the scroll back to the top, a refresh, a hover over its first rows, and each event.
-- Worst frame in ms of each step.
local function MeasureScreen(ns, UI, name)
    local f = UI.Frame()
    if f then f:Hide() end
    local acc = { kb = 0 }
    local open, openKb = GC.Frame(function() SCREENS[name](UI, ns) end)
    acc.kb = acc.kb + openKb
    local first = Frames(UI, open, openKb, acc)
    local firstWhat = GC.worstWhat
    local worstTick, at = 0, 0
    for i = 1, 100 do
        local used, kb = GC.Frame(function() MOCK.Tick(0.05) end)
        acc.kb = acc.kb + kb
        if used > worstTick then worstTick, at = used, i end
        if used > first then first = used end
    end
    local v = UI.Views()[UI.state.view]
    local scroll = 0
    if v and v.scroll then
        for i = 1, 7 do
            local to = i <= 6 and i * 300 or 0
            local used = GC.Frame(function() v.scroll:ScrollTo(to) end)
            local fw = Frames(UI, used)
            if fw > scroll then scroll = fw end
        end
    end
    local rused = GC.Frame(function() UI.Refresh() end)
    local refresh = Frames(UI, rused)
    -- A sort: the view's list sorted by its first column (a title clicked), then put back.
    local sort = 0
    if v and v.list and v.list.SortBy then
        local sused = GC.Frame(function() v.list:SortBy("*", 1) end)
        sort = Frames(UI, sused)
        v.list:SortBy("*", 1) v.list:SortBy("*", 1)
        Frames(UI, 0)
    end
    -- Each hover in its own frame (a mouse is over one thing at a time; four in one frame was
    -- four tooltips no player can show at once).
    local targets = HoverTargets(UI)
    local hused = 0
    for _, w in ipairs(targets) do hused = math.max(hused, (GC.Frame(function() Hover({ w }) end))) end
    local hover = Frames(UI, hused)
    local events, byEvent = 0, {}
    for _, ev in ipairs(EVENT_ORDER) do
        local used = GC.Frame(EVENTS[ev])
        local fw = Frames(UI, used)
        -- A redraw the event asked for comes within a second (Data.Window coalesces).
        for _ = 1, 3 do
            local u2 = GC.Frame(function() MOCK.Tick(0.4) end)
            fw = math.max(fw, (Frames(UI, u2)))
        end
        if fw > events then events = fw end
        byEvent[#byEvent + 1] = string.format("%s %.2f", ev, fw)
    end
    -- Again: the screen opened a second time (its views, memos and the item pane built), as the
    -- same click does later in a session. The item pane is ShowInstance and ShowItem in one call.
    local aused = GC.Frame(function() SCREENS[name](UI, ns) end)
    local again = Frames(UI, aused)
    return { byEvent = table.concat(byEvent, ", "), name = name, first = first, scroll = scroll, refresh = refresh, sort = sort, hover = hover, events = events, open = open,
        again = again, worstTick = worstTick, at = at, openKb = acc.kb, hovered = #targets, firstWhat = firstWhat }
end

-- The screens' fixture, in a group (group lines are recorded), with item tooltips' sections run.
-- large: the save of a large real save's size (tests/fixture_save.lua), a level 60 warrior.
local function BudgetFixture(releaseA, large, noClock, iface)
    local ns, UI = fixture({ releaseA = releaseA, large = large, noClock = noClock, iface = iface })
    if noClock then
        debugprofilestop = nil
        UI.SetClock(nil)
    end
    local L = ns.Loot
    -- Large fixtures: 300 wishes, every drop of three instances seen.
    local n = 0
    for _, inst in ipairs(L.Instances()) do
        for _, r in ipairs(L.Drops("instance", inst.id)) do
            if n < 300 then L.SetWish(r.item, true) n = n + 1 end
        end
    end
    MOCK.itemTooltips = true
    MOCK.SetGroup({ MOCK.Friend({ name = "Buddy", guid = "Player-1-B" }) })
    -- Warm-ups the page asks for at login are background jobs: let them finish first.
    local D = ns.Data
    if not noClock then GC.Watch(D) end
    for i = 1, 8000 do
        MOCK.Tick(0.05)
        if noClock and i % 25 == 0 then Collect() end
        if i >= 400 and not D.Busy() and not UI.LaterBusy() then break end
    end
    GC.base = nil
    GC.Between()
    return ns, UI
end

local BUDGET_STEPS = { "first", "scroll", "refresh", "sort", "hover", "events", "again" }
local function BudgetRun(releaseA, large)
    local ns, UI = BudgetFixture(releaseA, large)
    local out = {}
    local tag = (releaseA and " (A)" or "") .. (large and " [large]" or "")
    for _, name in ipairs(ORDER) do
        if name:sub(1, 3) ~= "bis" or ns.LootBis then
            local r = MeasureScreen(ns, UI, name)
            out[#out + 1] = r
            UI_BUDGET[#UI_BUDGET + 1] = string.format("  %s: the open call %.2f, worst later frame %.2f (tick %d); the first open's worst frame ran: %s", name, r.open,
                r.worstTick, r.at, tostring(r.firstWhat))
            UI_BUDGET[#UI_BUDGET + 1] = string.format("%s%s  first %.2f  scroll %.2f  refresh %.2f  sort %.2f  hover %.2f (%d)  events %.2f (%s)  again %.2f", name, tag,
                r.first, r.scroll, r.refresh, r.sort, r.hover, r.hovered, r.events, r.byEvent, r.again)
        end
    end
    return out, tag
end

-- Held to the frame rule by T.frameRuns: three to five fresh loads, each screen's step (first open,
-- scroll, refresh, sort, hover, events, opened again) its own measurement: the first load's worst,
-- the median of the loads' worsts and the frame at its cheapest, each within 4.07 ms.
local function Budget(releaseA, large)
    T.frameRuns(function(run)
        for k in pairs(UI_BUDGET) do UI_BUDGET[k] = nil end
        local out, tag = BudgetRun(releaseA, large)
        for _, l in ipairs(UI_BUDGET) do print("budget: " .. l) end
        local fr = {}
        for _, r in ipairs(out) do
            for _, step in ipairs(BUDGET_STEPS) do fr[r.name .. tag .. ": " .. step] = r[step] end
        end
        return fr
    end, BUDGET)
end

-- The first item pane of a session opened in the same click as its place (a link, the item
-- menu: ShowInstance, then ShowItem), with the groups index not read yet: the index's slice and
-- the page's staged redraw must not share a frame. Each frame from the click
-- until the page is idle, on the CPU clock, both clients, both fixtures.
local function ItemPaneColdRun(large, iface)
    local ns, UI = BudgetFixture(false, large, nil, iface)
    local D = ns.Data
    local frames = 0
    -- What ran in each frame (Data's own timings), for the report.
    local time0, inFrame, worstWhat = D.Time, {}, "the click"
    D.Time = function(kind, name, ms)
        if ms then inFrame[#inFrame + 1] = string.format("%s %s %.2f", kind, type(name) == "string" and name or "window", ms) end
        return time0(kind, name, ms)
    end
    local worst = GC.Frame(function() SCREENS["item-pane"](UI, ns) end)
    local sawIndex = false
    for _ = 1, 400 do
        if D.JobState and D.JobState("memo:lootui:groupsSeen") then sawIndex = true end
        inFrame = {}
        local ms = GC.Frame(function() MOCK.Tick(0.02) end)
        if ms > worst then worst, worstWhat = ms, "frame " .. (frames + 1) .. ": " .. table.concat(inFrame, ", ") end
        frames = frames + 1
        if frames > 3 and not Busy(UI) then break end
    end
    D.Time = time0
    print(string.format("budget: item pane with its place in one click, groups index cold%s %d: worst frame %.2f ms over %d frames (index read in the background: %s); in it: %s",
        large and " [large]" or "", iface or 16001, worst, frames, tostring(sawIndex), worstWhat))
    return worst, sawIndex
end
local function ItemPaneCold(large, iface)
    return T.frameRuns(function(run)
        local fr = {}
        local worst, sawIndex = ItemPaneColdRun(large, iface)
        -- On the large save the read is a background job (on the small one it is read at once).
        if large then check(sawIndex, "the groups index was read in the background (cold)") end
        fr["ItemPaneCold: item pane with its place in one click, index cold: worst frame"] = worst
        return fr
    end)
end
scenarios.loot_ui_budget_item_pane_cold = function() ItemPaneCold(false) end
scenarios.loot_ui_budget_item_pane_cold_large = function() ItemPaneCold(true) end
scenarios.loot_ui_budget_item_pane_cold_era = function() ItemPaneCold(false, 11509) end
scenarios.loot_ui_budget_item_pane_cold_large_era = function() ItemPaneCold(true, 11509) end

-- Item after item on a large place's page (a player reading the drops), on the large save, the CPU
-- clock: every click, not only the first. The window at its default size (940 x 620) is the layout's
-- root, so the boss list has its width in the game (unresolved, every list in the mock read as a
-- narrow one). A click is measured together with the frame after it (what the page staged for the
-- next frame, such as the item pane's fill, counts with the click: the strict reading), then each
-- later frame until the page is idle. Two ways through the items: one after another with the pane
-- open, and each from a closed pane (its close button, then the next item: the pane opens again
-- each time; the close counts with that item's click). Run 1 is a fresh load: a one-time build a
-- click needs (crafted sources, the place's lists) lands there and is held by the first run's rule.
-- Places: Uldaman (70, a long boss list, world drops of 49 sources) and Scholomance (289, the place
-- with the most drop rows besides Uldaman: 380 rows, 239 items).
local CLICKS = 24
local function ItemClicksRun(place)
    local ns, UI = BudgetFixture(false, true)
    local L = ns.Loot
    UI.ShowInstance(place)
    local f = UI.Frame()
    f:ClearAllPoints()
    f:SetPoint("CENTER", UIParent, "CENTER", 0, 0)
    f:SetSize(940, 620)
    Layout.Root(f, 940, 620)
    Layout.Settle()
    UI.Refresh()
    Frames(UI, 0)
    Frames(UI, 0)
    local items, seen = {}, {}
    local function add(rows)
        for _, r in ipairs(rows or {}) do
            if r.item and not seen[r.item] then seen[r.item] = true items[#items + 1] = r.item end
        end
    end
    for _, b in ipairs(L.Bosses(place)) do add(UI.DropList("creature", b.id)) end
    add(UI.DropList("trash", place))
    local n = math.min(#items, CLICKS)
    check(n >= 12, "place " .. place .. " has at least 12 items to click (" .. n .. ")")
    local out = {}
    for _, mode in ipairs({ "open", "closed" }) do
        local frames, worst, at = {}, 0, 0
        for i = 1, n do
            -- The pane's close is a click too: its frames count with the next item's.
            local closing = 0
            if mode == "closed" and UI.state.item then
                closing = Frames(UI, (GC.Frame(function()
                    UI.CloseItem()
                    MOCK.Tick(1 / 60)
                end)))
            end
            local used = GC.Frame(function()
                UI.ShowItem(items[i])
                MOCK.Tick(1 / 60)
            end)
            local w = math.max(Frames(UI, used), closing)
            frames[#frames + 1] = w
            if w > worst then worst, at = w, i end
        end
        local t = {}
        for i, w in ipairs(frames) do t[i] = string.format("%.2f", w) end
        print(string.format("budget: item clicks on place %d [large], pane %s: %d items, %d clicked, worst click %.2f ms (click %d, item %d); clicks: %s",
            place, mode, #items, n, worst, at, items[at] or 0, table.concat(t, " ")))
        out["ItemClicks: place " .. place .. " [large], pane " .. mode .. ": each click's worst frame"] = frames
    end
    Layout.Root(nil)
    return out
end
local function ItemClicks(place)
    return T.frameRuns(function() return ItemClicksRun(place) end)
end
scenarios.loot_ui_budget_item_clicks_uldaman = function() ItemClicks(70) end
scenarios.loot_ui_budget_item_clicks_scholomance = function() ItemClicks(289) end

-- The item-only redraw of a place (an item selected or closed: the drop rows stay as drawn) and the
-- rows put back from the pool must show what a fresh fill shows. A drawn row's state: the texts,
-- colours and textures of its shown parts.
local function RowState(f)
    local parts = {}
    for _, e in ipairs(Layout.Tree(f)) do
        local x = e.f
        if x._kind == "FontString" then
            local c = x._color
            parts[#parts + 1] = "T" .. e.depth .. ":" .. tostring(x._text) .. (c and string.format("@%.2f,%.2f,%.2f", c[1] or 0, c[2] or 0, c[3] or 0) or "")
        elseif x._kind == "Texture" then
            -- A colour texture's tint is not compared: a tag that was unknown keeps the hatch's tint on its
            -- background when it shows another tone (frames are pooled across items: older than the
            -- item-only redraw, and not what these checks are about).
            local c = x._texture ~= nil and x._vertex or nil
            parts[#parts + 1] = "X" .. e.depth .. ":" .. tostring(x._texture) .. (c and string.format("@%.2f,%.2f,%.2f,%.2f", c[1] or 0, c[2] or 0, c[3] or 0, c[4] or 0) or "")
        end
    end
    return table.concat(parts, "|")
end
-- Every drawn drop row of the place against a fresh row filled with the same entry.
local function RowsCurrent(UI, what)
    local s = UI.Views().instance.scroll
    local stale, n = {}, 0
    for _, e in ipairs(s.drawn) do
        if e.kind == "drop" and e.frame then
            n = n + 1
            local fresh = UI.MakeDropRow(s.child)
            fresh:SetSize(e.w, e.h)
            fresh:Show()
            e.fill(fresh, e.data)
            local want, have = RowState(fresh), RowState(e.frame)
            if want ~= have then
                -- The first part that differs, for the report.
                local i = 1
                while i <= #want and want:sub(i, i) == have:sub(i, i) do i = i + 1 end
                stale[#stale + 1] = tostring(e.data.item) .. " [" .. want:sub(i, i + 40) .. " / " .. have:sub(i, i + 40) .. "]"
            end
            fresh:Hide()
        end
    end
    check(n > 0, what .. ": drop rows drawn")
    check(#stale == 0, what .. ": rows as a fresh fill shows them (stale: " .. table.concat(stale, ", ") .. ")")
end
-- Every entry in the scroll's view has its frame.
local function RowsInView(UI, what)
    local s = UI.Views().instance.scroll
    local off, h = s:GetVerticalScroll() or s.scrollOff or 0, s:GetHeight() or 0
    local blank, n = 0, 0
    for _, e in ipairs(s.lazy) do
        if e.top + e.h > off and e.top < off + h then
            n = n + 1
            if not e.frame then blank = blank + 1 end
        end
    end
    check(n > 0, what .. ": rows in view")
    check(blank == 0, string.format("%s: %d of %d rows in view drawn blank", what, blank, n))
end
-- A place at the window's default size (the layout's root).
local function PlaceAt(UI, place)
    UI.ShowInstance(place)
    local f = UI.Frame()
    f:ClearAllPoints()
    f:SetPoint("CENTER", UIParent, "CENTER", 0, 0)
    f:SetSize(940, 620)
    Layout.Root(f, 940, 620)
    Layout.Settle()
    UI.Refresh()
end
local function Ticks(n) for _ = 1, n or 30 do MOCK.Tick(0.02) end end

-- Back to a place through ShowInstance (its scroll back at the top) after another item was picked or
-- the pane closed on another page: every row in view is drawn.
scenarios.loot_ui_item_select_place_again = function()
    for k, how in ipairs({ "another item", "pane closed" }) do
        if k > 1 then
            MOCK.ClearFrames()
            for ev in pairs(MOCK.events) do MOCK.events[ev] = nil end
            MOCK.timers = {}
            TALODDB = nil
        end
        local ns, UI = fixture({})
        PlaceAt(UI, 289)
        Ticks()
        local rows = UI.DropList("trash", 289)
        local a, b = rows[1].item, rows[2].item
        UI.ShowItem(a)
        Ticks()
        UI.Views().instance.scroll:ScrollTo(4000)
        Ticks()
        UI.ShowPage("wishlist")
        Ticks()
        if how == "another item" then UI.ShowItem(b) else UI.CloseItem() end
        Ticks()
        UI.ShowInstance(289)
        Ticks()
        RowsInView(UI, "back to the place, " .. how)
        RowsCurrent(UI, "back to the place, " .. how)
        Layout.Root(nil)
    end
end

-- The rows after an item click (the item-only redraw), after an item answer that came unasked
-- (no data change recorded), after a wish (a data change), and after a level change no event told
-- the page about: each drawn row as a fresh fill shows it. Uldaman's trash rows (one list kept
-- between redraws, so their frames come back from the pool).
scenarios.loot_ui_item_select_rows_current = function()
    local ns, UI = fixture({ noWishes = true })
    local L = ns.Loot
    PlaceAt(UI, 70)
    Ticks()
    local s = UI.Views().instance.scroll
    local head
    for _, e in ipairs(s.lazy) do if e.kind == "boss" and e.data.boss == nil then head = e end end
    check(head ~= nil, "Uldaman has its trash rows")
    s:ScrollTo(head.top)
    Ticks()
    local trash = UI.DropList("trash", 70)
    check(#trash >= 3, "three trash rows at least")
    UI.ShowItem(trash[1].item)
    Ticks()
    RowsCurrent(UI, "an item selected")
    -- The client's answers: names the test sets, cached once set.
    local names = {}
    local cached0, info0 = C_Item.IsItemDataCachedByID, C_Item.GetItemInfo
    C_Item.IsItemDataCachedByID = function(id) return names[id] ~= nil end
    C_Item.GetItemInfo = function(id)
        local n = names[id]
        if n then return n, "|cffa335ee|Hitem:" .. id .. "::::::::60:::::::|h[" .. n .. "]|h|r", 4, 50, 1 end
    end
    local x = trash[2].item
    names[x] = "Renamed " .. x
    MOCK.FireEvent("GET_ITEM_INFO_RECEIVED", x, true)
    UI.Refresh()
    Ticks()
    RowsCurrent(UI, "an unasked item answer, then a redraw")
    L.SetWish(trash[3].item, true)
    UI.Refresh()
    Ticks()
    RowsCurrent(UI, "a wish added, then a redraw")
    MOCK.units.player.level = 20
    UI.ShowItem(trash[2].item)
    Ticks()
    RowsCurrent(UI, "the level changed, then another item")
    C_Item.IsItemDataCachedByID, C_Item.GetItemInfo = cached0, info0
    Layout.Root(nil)
end

-- Counts the fills of the place's drop row frames from here on: a frame put back from the pool
-- without its fill keeps 0.
local function CountFills(s)
    local function wrap(f)
        f._fills = 0
        if not f._counting then
            f._counting = true
            local set = f.Set
            f.Set = function(self, ...)
                self._fills = (self._fills or 0) + 1
                return set(self, ...)
            end
        end
    end
    for _, f in ipairs(s.lazyPool.drop or {}) do wrap(f) end
    for _, e in ipairs(s.drawn) do if e.kind == "drop" and e.frame then wrap(e.frame) end end
end
-- The drawn drop rows put back from the pool without a fill since CountFills.
local function Reused(s)
    local n = 0
    for _, e in ipairs(s.drawn) do
        local f = e.frame
        if e.kind == "drop" and f and f._counting and f._fills == 0 then n = n + 1 end
    end
    return n
end
-- The place's list (each entry's kind and item or boss), and the same against a whole redraw.
local function Entries(s)
    local t = {}
    for _, e in ipairs(s.lazy) do
        local d = e.data
        t[#t + 1] = e.kind .. ":" .. tostring(type(d) == "table" and (d.item or (d.boss and d.boss.id)) or "")
    end
    return table.concat(t, ",")
end
local function EntriesCurrent(UI, what)
    local v = UI.Views().instance
    local now = Entries(v.scroll)
    v.dropsKey = nil
    UI.Refresh()
    Ticks()
    check(now == Entries(v.scroll), what .. ": the place's list as a whole redraw lists it")
end
local function FindPlace(L, pattern)
    for _, inst in ipairs(L.Instances()) do
        if tostring(inst.name):find(pattern) then return inst.id end
    end
end
-- The page's item requests give up (no answer within their time): an answer after that is late.
local function GiveUp()
    MOCK.Tick(11)
    Ticks(5)
end
-- The client's answers in a test: names the test sets, cached once set.
local function FakeAnswers()
    local names = {}
    local cached0, info0 = C_Item.IsItemDataCachedByID, C_Item.GetItemInfo
    C_Item.IsItemDataCachedByID = function(id) return names[id] ~= nil end
    C_Item.GetItemInfo = function(id)
        local n = names[id]
        if n then return n, "|cffa335ee|Hitem:" .. id .. "::::::::60:::::::|h[" .. n .. "]|h|r", 4, 50, 1 end
    end
    return names, function() C_Item.IsItemDataCachedByID, C_Item.GetItemInfo = cached0, info0 end
end

-- Rows put back from the pool (a redraw with nothing changed in them fills none of them) and what
-- must still be filled: after a wish (a data change), after an item answer that came unasked (no
-- data change), and after one that came late, followed by an item click (the item-only redraw).
-- Sunken Temple, the view on its trash rows only (one list kept between redraws, so their frames
-- can come back from the pool; boss rows are new tables on every list).
scenarios.loot_ui_item_select_rows_pooled = function()
    local ns, UI = fixture({ noWishes = true })
    local L = ns.Loot
    local place = FindPlace(L, "Sunken Temple") or FindPlace(L, "Atal")
    check(place ~= nil, "Sunken Temple is in the data")
    PlaceAt(UI, place)
    Ticks()
    local s = UI.Views().instance.scroll
    local trash = UI.DropList("trash", place)
    check(#trash >= 30, "Sunken Temple has a long trash list (" .. #trash .. ")")
    s:ScrollTo(s.y)
    Ticks()
    -- Every drawn row of the view is a trash row.
    local inView = {}
    for _, e in ipairs(s.drawn) do
        if e.kind == "drop" then
            local isTrash = false
            for _, r in ipairs(trash) do if r == e.data then isTrash = true end end
            check(isTrash, "the view holds trash rows only")
            inView[#inView + 1] = e.data.item
        end
    end
    check(#inView >= 6, "six trash rows drawn at least (" .. #inView .. ")")
    UI.ShowItem(inView[1])
    Ticks()
    RowsCurrent(UI, "an item selected")
    -- A redraw with nothing changed: the rows come back from the pool unfilled.
    CountFills(s)
    UI.Refresh()
    Ticks()
    check(Reused(s) >= #inView - 2, string.format("a redraw with nothing changed puts rows back unfilled (%d of %d)", Reused(s), #inView))
    RowsCurrent(UI, "a redraw with nothing changed")
    -- A wish: a data change; the wished row is filled again.
    L.SetWish(inView[2], true)
    UI.Refresh()
    Ticks()
    RowsCurrent(UI, "a wish added, then a redraw")
    -- The rows' requests give up (no answer in time); an answer that comes after that records no
    -- data change. One for a row in view, then a redraw: that row is filled again.
    GiveUp()
    local names, restore = FakeAnswers()
    names[inView[3]] = "Renamed " .. inView[3]
    local serial = ns.Data.Serial()
    MOCK.FireEvent("GET_ITEM_INFO_RECEIVED", inView[3], true)
    check(ns.Data.Serial() == serial, "a late answer records no data change")
    CountFills(s)
    UI.Refresh()
    Ticks()
    RowsCurrent(UI, "a late item answer, then a redraw")
    -- An answer for an item not on the page (bags, tooltips, other addons ask all the time): the rows
    -- still come back from the pool unfilled.
    names[2589] = "Linen Cloth"
    MOCK.FireEvent("GET_ITEM_INFO_RECEIVED", 2589, true)
    CountFills(s)
    UI.Refresh()
    Ticks()
    check(Reused(s) >= #inView - 2, string.format("an answer for another item: rows still put back unfilled (%d of %d)", Reused(s), #inView))
    RowsCurrent(UI, "an answer for another item, then a redraw")
    restore()
    Layout.Root(nil)
end

-- A late item answer (its request gave up: no data change recorded), then another item clicked (the
-- item-only redraw): the answered row shows the client's name. Scholomance's trash rows.
scenarios.loot_ui_item_select_late_answer = function()
    local ns, UI = fixture({ noWishes = true })
    PlaceAt(UI, 289)
    Ticks()
    local s = UI.Views().instance.scroll
    local inView = {}
    for _, e in ipairs(s.drawn) do if e.kind == "drop" then inView[#inView + 1] = e.data.item end end
    check(#inView >= 4, "four rows drawn at least")
    UI.ShowItem(inView[1])
    Ticks()
    GiveUp()
    local names, restore = FakeAnswers()
    names[inView[3]] = "Late " .. inView[3]
    local serial = ns.Data.Serial()
    MOCK.FireEvent("GET_ITEM_INFO_RECEIVED", inView[3], true)
    check(ns.Data.Serial() == serial, "a late answer records no data change")
    UI.ShowItem(inView[2])
    Ticks()
    RowsCurrent(UI, "a late item answer, then another item")
    restore()
    Layout.Root(nil)
end

-- The window grown taller with no redraw (its grip), then another item clicked: the rows the click
-- draws in the new room are drawn and ask the client for their items, as a scroll's rows do.
scenarios.loot_ui_item_select_view_grew = function()
    local ns, UI = fixture({ noWishes = true })
    PlaceAt(UI, 289)
    Ticks()
    local s = UI.Views().instance.scroll
    local items = {}
    for _, e in ipairs(s:Entries("drop")) do items[#items + 1] = e.data.item end
    UI.ShowItem(items[1])
    Ticks()
    local f = UI.Frame()
    f:SetSize(940, 1000)
    Layout.Root(f, 940, 1000)
    Layout.Settle()
    UI.ShowItem(items[2])
    -- In the click itself (a later frame's work could ask for them on its own): each row drawn in
    -- view is asked for, or waits in the request queue, or the client has it.
    local st, want = UI.WantState(), {}
    for id in pairs(st.asked) do want[id] = true end
    for _, id in ipairs(st.queue) do want[id] = true end
    local missing, n = {}, 0
    local off, h = s:GetVerticalScroll() or s.scrollOff or 0, s:GetHeight() or 0
    for _, e in ipairs(s.drawn) do
        local id = e.kind == "drop" and e.frame and e.data.item
        if id and e.top + e.h > off and e.top < off + h then
            n = n + 1
            if not want[id] and not UI.ItemShown(id).loaded then missing[#missing + 1] = tostring(id) end
        end
    end
    check(n > 0, "rows drawn in view")
    check(#missing == 0, "the window grown, then another item: every row in view asked for its item (not: " .. table.concat(missing, ", ") .. ")")
    Ticks()
    RowsInView(UI, "the window grown, then another item")
    Layout.Root(nil)
end

-- The faction the game did not say at first, then says (no event the page counts, no data change):
-- the next item click lists the place again without the other faction's rows. Scholomance (its
-- set pieces are one faction's).
scenarios.loot_ui_item_select_filters_change = function()
    local ns, UI = fixture({ noWishes = true })
    MOCK.units.player.faction = nil
    PlaceAt(UI, 289)
    Ticks()
    local s = UI.Views().instance.scroll
    local both = #s:Entries("drop")
    local items = {}
    for _, e in ipairs(s:Entries("drop")) do if e.data.side == nil then items[#items + 1] = e.data.item end end
    check(#items >= 2, "two rows of both factions")
    UI.ShowItem(items[1])
    Ticks()
    MOCK.units.player.faction = "Horde"
    UI.ShowItem(items[2])
    Ticks()
    check(#s:Entries("drop") < both, "the other faction's rows left out after the click")
    EntriesCurrent(UI, "the faction said, then another item")
    Layout.Root(nil)
end

-- A weapon skill learned while a place is shown (the skill events, no data change): the next item
-- click shows the weapon's row as yours; with Only what I can use on, the newly usable weapon is
-- listed. Scholomance, a character who knows cloth and leather and no weapon at first.
local WEAPON_SKILL = { [0] = 196, [1] = 197, [2] = 264, [3] = 266, [4] = 198, [5] = 199, [6] = 200, [7] = 201, [8] = 202,
    [10] = 227, [13] = 15590, [15] = 1180, [16] = 2567, [18] = 5011, [19] = 5009 }
local function SkillLearned(fire)
    for k, usableOnly in ipairs({ false, true }) do
        if k > 1 then
            MOCK.ClearFrames()
            for ev in pairs(MOCK.events) do MOCK.events[ev] = nil end
            MOCK.timers = {}
            TALODDB = nil
        end
        local ns, UI = fixture({ noWishes = true })
        local L = ns.Loot
        local known = { [9078] = true, [9077] = true }
        local isSpell0 = IsPlayerSpell
        IsPlayerSpell = function(id) return known[id] == true end
        -- A weapon of the place this character may use once the skill is known.
        local weapon, skill
        for _, b in ipairs(L.Bosses(289)) do
            for _, r in ipairs(UI.DropList("creature", b.id)) do
                local it = L.Item(r.item)
                local sp = it and it.class == 2 and WEAPON_SKILL[it.subclass]
                if not weapon and sp and L.Usable(r.item) == false then
                    known[sp] = true
                    if L.Usable(r.item) == true then weapon, skill = r.item, sp end
                    known[sp] = nil
                end
            end
        end
        check(weapon ~= nil, "Scholomance has a weapon this character may learn to use")
        if usableOnly then L.PageOption("usable", true) end
        PlaceAt(UI, 289)
        Ticks()
        local s = UI.Views().instance.scroll
        local function entry()
            for _, e in ipairs(s.lazy) do if e.kind == "drop" and e.data.item == weapon then return e end end
        end
        local others = {}
        for _, e in ipairs(s:Entries("drop")) do if e.data.item ~= weapon then others[#others + 1] = e.data.item end end
        if usableOnly then
            check(entry() == nil, "Only what I can use: the weapon hidden before the skill")
        else
            s:Reveal(entry())
            Ticks()
            check(entry().frame and entry().frame.notForYou, "the weapon's row: not for you before the skill")
        end
        UI.ShowItem(others[1])
        Ticks()
        known[skill] = true
        fire(skill)
        UI.ShowItem(others[2])
        Ticks()
        local e = entry()
        if usableOnly then
            check(e ~= nil, "Only what I can use: the newly usable weapon listed after the next item click")
        else
            check(e and e.frame and not e.frame.notForYou, "the weapon's row is yours after the next item click")
            RowsCurrent(UI, "a weapon skill learned, then another item")
        end
        IsPlayerSpell = isSpell0
        Layout.Root(nil)
    end
end
scenarios.loot_ui_item_select_skill_learned = function()
    SkillLearned(function(skill)
        MOCK.FireEvent("LEARNED_SPELL_IN_TAB", skill, 1)
        MOCK.FireEvent("SKILL_LINES_CHANGED")
    end)
end
-- A proficiency that arrives with SPELLS_CHANGED alone (no skill-line or spell-tab event).
scenarios.loot_ui_item_select_skill_spells_changed = function()
    SkillLearned(function() MOCK.FireEvent("SPELLS_CHANGED") end)
end

-- The crafted-sources index is built by the login warm-up, before any item pane asks for it.
-- Also with your level not known yet at login (the warm-up's lists for your level wait for it, and
-- nothing else of the warm-up reads crafted sources): an item pane opened then must not build it.
scenarios.loot_ui_crafted_index_warm = function()
    local ns = BudgetFixture(false, false)
    check(ns.Data.Peek("lootCrafted") ~= nil, "the crafted index is built in the warm-up")
    MOCK.ClearFrames()
    for ev in pairs(MOCK.events) do MOCK.events[ev] = nil end
    MOCK.timers = {}
    TALODDB = nil
    local ns2, UI = fixture({ level = 0 })
    local D = ns2.Data
    for i = 1, 8000 do
        MOCK.Tick(0.05)
        if i >= 400 and not D.Busy() and not UI.LaterBusy() then break end
    end
    local idx = D.Peek("lootCrafted")
    check(idx ~= nil, "level unknown at login: the crafted index is built in the warm-up all the same")
    -- An item pane on a crafted item then reads that index: the click builds nothing.
    local crafted = idx and next(idx)
    check(crafted ~= nil, "the data has crafted items")
    UI.ShowItem(crafted)
    check(D.Peek("lootCrafted") == idx, "an item pane on a crafted item: the crafted index is not built in the click")
    Ticks()
    check(D.Peek("lootCrafted") == idx, "an item pane on a crafted item: nor in the frames after it")
end

---------------------------------------------------------------------------
-- Allocation runs: the garbage the ADDON makes on each screen and in For you's job.
-- * No clock: every background job runs to its end in the frame it starts and lists
--   fill whole, so the figures do not depend on the machine's speed (the same work
--   every run).
-- * The collector is stopped while a step is measured; the mock's own allocations
--   (its widget tables, CreateFrame) are taken out (MOCK.TrackAlloc, tests/wowmock.lua),
--   the scripts the mock runs for the addon are kept in. TrackAlloc over-counts a little
--   on the addon's side, never under: about 100 B per script the mock fires (its argument
--   table), hooksecurefunc's result table, and GameTooltip's item post-call here.
-- * ALLOC holds today's figures, no margin: a change that makes more garbage fails here
--   and the figure is raised only on purpose (with the measured number in the comment).
--   Steps per screen: open = the open call, the frames it stages and 100 background ticks;
--   s1..s6 = each of six scrolls, top = the scroll back to the top (each with the frames it
--   stages); refresh = one refresh; sort = the view's list sorted by a column; hover = OnEnter / OnLeave over the first rows with the
--   item tooltip's sections; chat, loot, bag, equip = each event and the redraw it asks for.
--   Every step is capped on its own (a step's own frames included), never as the worst of a few.
-- * A full collection before each measured step (FirstStep; login / llogin and the job runs have
--   one before their run): a step's figure never depends on where the collector stood, which
--   followed the garbage of everything before it (how the login warm-up was split, any code
--   change). Without it one step moved by 5 KB between two states with no new garbage.
--   Every ceiling was measured again once under this method; the code before and after the
--   fixes of that time gives the same bytes on every step.
-- * Two fixtures: the small one (B, A) and a save of a large real save's size (LB, LA:
--   tests/fixture_save.lua, a level 60 warrior). login / llogin: the warm-up after login on each.
---------------------------------------------------------------------------
local STEPS = { "open", "s1", "s2", "s3", "s4", "s5", "s6", "top", "refresh", "sort", "hover", "chat", "loot", "bag", "equip" }
-- The ceilings are read after a run, never before: their own text would sit in the Lua state's
-- string table while the run is measured and move where its resizes land.
local ALLOC = setmetatable({}, { __index = function(t, k)
    local all = dofile(HERE .. "/alloc_loot_ui.lua")
    for key, v in pairs(all) do rawset(t, key, v) end
    setmetatable(t, nil)
    return rawget(t, k)
end })
UI_ALLOC = UI_ALLOC or {}

-- While an allocation run measures, the collector never runs by itself: it is stopped for the
-- whole run and collects in full at fixed points only (before each measured step, FirstStep, and
-- every 25 steps, GC.every). Restarted between steps, its incremental work landed where the
-- heap's size put it, and the heap's size follows things outside the addon (the folder's path in
-- every chunk name, the process): a weak cache emptied a step earlier or later, and a few steps
-- came out in one of two states (the tree's figure against the built package's).
local function AllocTrack(on)
    if on then
        HoldCollector(true)
        StrtGrow()
        GC.FixBuffer()
        GC.alloc, GC.every, GC.n, GC.base = true, 25, 0, collectgarbage("count")
    else
        GC.alloc, GC.every = nil, nil
        StrtCheck(check)
        HoldCollector(false)
    end
    MOCK.TrackAlloc(on)
end

local function AllocStep(fn)
    local st = MOCK.alloc
    collectgarbage("stop")
    local m0, mock0 = collectgarbage("count"), st.mockKB
    fn()
    local kb = (collectgarbage("count") - m0) - (st.mockKB - mock0)
    if not GC.alloc then collectgarbage("restart") end
    GC.Between()
    return kb > 0 and kb or 0
end

-- The first frame of a measured step, after a full collection.
local function FirstStep(fn)
    Collect()
    GC.FixBuffer()
    GC.base = collectgarbage("count")
    return AllocStep(fn)
end

local function AllocIdle(UI)
    local kb = 0
    for _ = 1, 200 do
        local busy = Busy(UI)
        kb = kb + AllocStep(function() MOCK.Tick(0.02) end)
        if not busy then break end
    end
    return kb
end

local function AllocScreen(ns, UI, name)
    local f = UI.Frame()
    if f then f:Hide() end
    local r = { name = name }
    r.open = FirstStep(function() SCREENS[name](UI, ns) end) + AllocIdle(UI)
    for _ = 1, 100 do r.open = r.open + AllocStep(function() MOCK.Tick(0.05) end) end
    local v = UI.Views()[UI.state.view]
    for i = 1, 7 do
        local key = i <= 6 and ("s" .. i) or "top"
        if v and v.scroll then
            local to = i <= 6 and i * 300 or 0
            r[key] = FirstStep(function() v.scroll:ScrollTo(to) end) + AllocIdle(UI)
        else
            r[key] = 0
        end
    end
    r.refresh = FirstStep(function() UI.Refresh() end) + AllocIdle(UI)
    r.sort = 0
    if v and v.list and v.list.SortBy then
        r.sort = FirstStep(function() v.list:SortBy("*", 1) end) + AllocIdle(UI)
        v.list:SortBy("*", 1) v.list:SortBy("*", 1)
        AllocIdle(UI)
    end
    local targets = HoverTargets(UI)
    r.hover = FirstStep(function() Hover(targets) end) + AllocIdle(UI)
    for _, ev in ipairs(EVENT_ORDER) do
        r[ev] = FirstStep(EVENTS[ev]) + AllocIdle(UI)
        for _ = 1, 3 do r[ev] = r[ev] + AllocStep(function() MOCK.Tick(0.4) end) + AllocIdle(UI) end
    end
    return r
end

-- The allocation gates run on a fixed date and time: the save's data sits relative to "now",
-- and its day and hour buckets moved the exact figures by a few hundred bytes with the hour.
local function PinAllocClock() MOCK.PinClock(os.time({ year = 2026, month = 11, day = 11, hour = 12, min = 0, sec = 0 })) end

-- TALOD_ALLOC_PAD=<n>: n small tables made and kept before the boot, so every later table sits
-- at other addresses (finding a figure that follows addresses: the two-state steps).
ALLOC_PAD = {}
local function AllocPad()
    local n = tonumber(os.getenv and os.getenv("TALOD_ALLOC_PAD") or "")
    for i = 1, n or 0 do ALLOC_PAD[i] = { i } end
    -- and one block of a size that follows n (the allocator's arena moves with it)
    if n then ALLOC_PAD.block = string.rep("x", n * 4099 + 13) end
    -- TALOD_ALLOC_STRINGS=<n>: n new strings kept as well, as a change that adds strings to the
    -- addon does (the string table's fill moves with it).
    local s = tonumber(os.getenv and os.getenv("TALOD_ALLOC_STRINGS") or "")
    ALLOC_PAD.strings = {}
    for i = 1, s or 0 do ALLOC_PAD.strings[i] = string.format("alloc~strings~%d", i) end
end
local function AllocFixture(releaseA, large)
    AllocPad()
    PinAllocClock()
    local ns, UI = BudgetFixture(releaseA, large, true)
    for _ = 1, 50 do MOCK.Tick(0.05) end
    AllocTrack(true)
    return ns, UI
end

-- Bytes, for the ceilings file (exact: KB = bytes / 1024).
local function Bytes(kb) return math.floor(kb * 1024 + 0.5) end

-- Every step over its ceiling is collected (into `over`), not only the first: a run shows the
-- whole list.
local function AllocCheck(cap, r, label, over)
    check(cap ~= nil, label .. ": has allocation ceilings (ALLOC)")
    for _, step in ipairs(STEPS) do
        local c = cap and cap[step]
        check(c ~= nil, label .. ": a ceiling for " .. step)
        if (r[step] or 0) > (c or -1) / 1024 then
            over[#over + 1] = string.format("%s: %s allocated %.3f KB (ceiling %.3f, +%.3f)", label, step, r[step] or 0,
                (c or 0) / 1024, (r[step] or 0) - (c or 0) / 1024)
        end
    end
end

local function AllocLine(set, r)
    local parts = {}
    for _, step in ipairs(STEPS) do parts[#parts + 1] = step .. " = " .. Bytes(r[step] or 0) end
    return string.format('        ["%s"] = { %s },', r.name, table.concat(parts, ", ")), set
end

local function Alloc(releaseA, large)
    local set = (large and "L" or "") .. (releaseA and "A" or "B")
    local ns, UI = AllocFixture(releaseA, large)
    local out = {}
    for _, name in ipairs(ORDER) do
        if name:sub(1, 3) ~= "bis" or ns.LootBis then
            out[#out + 1] = AllocScreen(ns, UI, name)
        end
    end
    AllocTrack(false)
    for _, r in ipairs(out) do
        local line = AllocLine(set, r)
        UI_ALLOC[#UI_ALLOC + 1] = set .. " " .. line
        print("alloc " .. set .. ": " .. line)
    end
    local over = {}
    for _, r in ipairs(out) do AllocCheck(ALLOC[set][r.name], r, r.name .. " (" .. set .. ")", over) end
    check(#over == 0, #over .. " step(s) over their ceilings:\n     " .. table.concat(over, "\n     "))
end
-- The allocation runs never read the CPU clock, from the boot on: what a step allocates must not
-- depend on how fast the machine ran (a busy machine once moved a figure over its ceiling).
scenarios.loot_ui_alloc_no_cpu_clock = function()
    cpuReads = 0
    local ns, UI = AllocFixture(false)
    AllocScreen(ns, UI, "for-you-all-upgrades")
    AllocTrack(false)
    check(cpuReads == 0, "the allocation run read the CPU clock " .. cpuReads .. " times")
    check(debugprofilestop == nil, "no game clock while steps are measured")
end
scenarios.loot_ui_alloc = function() Alloc(false) end
scenarios.loot_ui_alloc_release_a = function() Alloc(true) end
scenarios.loot_ui_alloc_large = function() Alloc(false, true) end
scenarios.loot_ui_alloc_release_a_large = function() Alloc(true, true) end

-- The warm-up after login (every module's, not only the Loot page's): from the boot until the
-- background is idle, no clock (each job runs whole in the frame it starts).
local function AllocLogin(large)
    PinAllocClock()
    debugprofilestop = nil
    HoldCollector(true)
    local ns = boot(16001, { playerLevel = large and 60 or 38 })
    Collect()
    MOCK.class = large and "WARRIOR" or "HUNTER"
    MOCK.units.player.level = large and 60 or 38
    MOCK.units.player.name = "Tavish"
    ns.LootUI.SetClock(nil)
    if large then SaveFixture.Fill(ns, HERE) Collect() end
    MOCK.SetGroup({ MOCK.Friend({ name = "Buddy", guid = "Player-1-B" }) })
    GC.base = nil
    GC.Between()
    AllocTrack(true)
    local total, frames = 0, 0
    for i = 1, 3000 do
        total = total + AllocStep(function() MOCK.Tick(0.05) end)
        frames = frames + 1
        if i > 200 and not ns.Data.Busy() and not ns.LootUI.LaterBusy() then break end
    end
    AllocTrack(false)
    local key = large and "llogin" or "login"
    print(string.format("alloc: login warm-up%s: %d bytes over %d frames", large and " [large]" or "", Bytes(total), frames))
    check(not ns.Data.Busy(), "the warm-up finished")
    check(ALLOC[key] ~= nil, "the login warm-up has a ceiling (ALLOC." .. key .. ")")
    check(total <= (ALLOC[key] or -1) / 1024, string.format("login warm-up allocated %.3f KB (ceiling %.3f)", total, (ALLOC[key] or 0) / 1024))
end
scenarios.loot_ui_alloc_login = function() AllocLogin(false) end
scenarios.loot_ui_alloc_login_large = function() AllocLogin(true) end


-- The large save's For you job the way it comes in play (measured as on the real save):
-- logged in at 59 with the save loaded, the login warm-up settled, then a level up to 60, so
-- For you's memos are cold and nothing else is warming up.
local function LargeAt60(iface)
    local ns = boot(iface, { playerLevel = 59 })
    if GCHeld.on then Collect() end
    MOCK.class = "WARRIOR"
    MOCK.units.player.level = 59
    SaveFixture.Fill(ns, HERE)
    if GCHeld.on then Collect() end
    for i = 1, 8000 do
        MOCK.Tick(0.05)
        if GCHeld.on and i % 25 == 0 then Collect() end
        if i >= 200 and not ns.Data.Busy() and not ns.LootUI.LaterBusy() then break end
    end
    MOCK.units.player.level = 60
    MOCK.FireEvent("PLAYER_LEVEL_UP", 60)
    return ns
end

-- A save shaped like a real one at login: the data is in the save when the addon
-- loads (ADDON_LOADED), as a played account's is, never filled after the boot, and the newest
-- records are still tables as a session leaves them (econLive / gearLive: the save's counts), so
-- the work a real login does runs here: the packing jobs and every page's
-- warm-up over the whole save. Built on a first boot (the large fixture, live), copied as plain
-- data, then loaded by a second boot, as a /reload does. Made-up data only (tests/fixture_save.lua).
local function PlainCopy(v, seen)
    if type(v) ~= "table" then
        local t = type(v)
        return (t == "string" or t == "number" or t == "boolean") and v or nil
    end
    seen = seen or {}
    if seen[v] then return seen[v] end
    local out = {}
    seen[v] = out
    for k, x in pairs(v) do
        local ck, cx = PlainCopy(k, seen), PlainCopy(x, seen)
        if ck ~= nil and cx ~= nil then out[ck] = cx end
    end
    return out
end
local function RealShapeBoot(iface, level)
    local ns0 = boot(iface, { playerLevel = level })
    MOCK.class = "WARRIOR"
    MOCK.units.player.level = level
    SaveFixture.Fill(ns0, HERE, { live = true })
    local saved = PlainCopy(TALODDB)
    -- The first copy goes as at a /reload: its frames, events and timers.
    MOCK.ClearFrames()
    if MOCK.updList then for i = #MOCK.updList, 1, -1 do MOCK.updList[i] = nil end end
    if MOCK.updaters then for f in pairs(MOCK.updaters) do MOCK.updaters[f] = nil end end
    for k in pairs(MOCK.events) do MOCK.events[k] = nil end
    MOCK.timers = {}
    ns0 = nil
    collectgarbage("collect")
    local ns = boot(iface, { playerLevel = level, db = saved })
    MOCK.class = "WARRIOR"
    MOCK.units.player.level = level
    return ns
end

-- The login warm-up on the real-shaped save, every frame on the CPU clock (collector work outside
-- the frame, as in the other budget gates), both clients: within the rule; the target is 3.5 ms
-- (printed). It also asserts the login's own jobs ran: the packing jobs.
local LOGIN_TARGET = 3.5
local function RealLogin(iface)
    return T.frameRuns(function(run)
        local fr = {}
        debugprofilestop = function() return cpuMs() end
        local ns = RealShapeBoot(iface, 60)
        local D = ns.Data
        local ran, worst, worstAt, frames = {}, 0, 0, 0
        local time0, inFrame, worstWhat = D.Time, {}, ""
        D.Time = function(kind, name, ms)
            if kind == "background" and ms then inFrame[#inFrame + 1] = string.format("%s %.2f", tostring(name), ms) end
            return time0(kind, name, ms)
        end
        GC.base = nil
        GC.Between()
        for i = 1, 8000 do
            inFrame = {}
            local ms = GC.Frame(function() MOCK.Tick(0.05) end)
            local job = D.Running and D.Running()
            if job then ran[job] = true end
            for _, name in ipairs({ "economy:pack", "gear:pack" }) do
                if D.JobState(name) then ran[name] = true end
            end
            if ms > worst then worst, worstAt, worstWhat = ms, i, table.concat(inFrame, ", ") end
            frames = i
            if i > 200 and not D.Busy() and not ns.LootUI.LaterBusy() then break end
        end
        D.Time = time0
        print(string.format("budget: login warm-up, real-shaped save %d: worst frame %.2f ms (frame %d of %d, target %.1f); in it: %s",
            iface, worst, worstAt, frames, LOGIN_TARGET, worstWhat))
        check(not D.Busy(), "the login warm-up finished")
        check(ran["economy:pack"] and ran["gear:pack"], "the packing jobs ran at login (the save's newest records were tables)")
        fr["RealLogin: login warm-up on the real-shaped save: worst frame"] = worst
        debugprofilestop = nil
        return fr
    end)
end
scenarios.loot_ui_login_real_shape = function() RealLogin(16001) end
scenarios.loot_ui_login_real_shape_era = function() RealLogin(11509) end

-- For you's job at level 60 (both clients): everything it allocates, no clock.
-- large: on the save of a large real save's size (LargeAt60).
local function AllocJob(iface, large)
    PinAllocClock()
    debugprofilestop = nil
    HoldCollector(true)
    local ns
    if large then ns = LargeAt60(iface) else
        ns = boot(iface, { playerLevel = 60 })
        Collect()
        MOCK.units.player.level = 60
    end
    local UI, D = ns.LootUI, ns.Data
    UI.SetClock(nil)
    AllocTrack(true)
    GC.base = nil
    GC.Between()
    local total, frames = AllocStep(function() UI.ShowPage("foryou", "Overview") end), 0
    for _ = 1, 3000 do
        total = total + AllocStep(function() MOCK.Tick(0.02) end)
        frames = frames + 1
        if not D.Busy() and not (UI.LaterBusy and UI.LaterBusy()) then break end
    end
    AllocTrack(false)
    local key = (large and "ljob" or "job")
    print(string.format("alloc: For you's job %d%s: %d bytes over %d frames", iface, large and " [large]" or "", Bytes(total), frames))
    check(not D.Busy(), "For you's job finished")
    local cap = ALLOC[key] and ALLOC[key][iface]
    check(cap ~= nil, "For you's job " .. iface .. " has an allocation ceiling (ALLOC." .. key .. ")")
    check(total <= (cap or -1) / 1024, string.format("For you's job %d allocated %.3f KB (ceiling %.3f)", iface, total, (cap or 0) / 1024))
end
scenarios.loot_ui_alloc_job_forever = function() AllocJob(16001) end

-- A setup built with an aura up (Forever: Might of Stormwind, 460939, up on most characters there):
-- the aura's answer is a table per build. One step, built after a first build has warmed the caches;
-- its own exact ceiling (ALLOC.aura). The same build with no aura is printed beside it.
scenarios.loot_ui_alloc_setup_aura = function()
    PinAllocClock()
    debugprofilestop = nil
    HoldCollector(true)
    local ns = boot(16001, { playerLevel = 60 })
    Collect()
    MOCK.class = "WARRIOR"
    MOCK.units.player.level = 60
    UnitDamage = function() return 300, 400, nil, nil, 0, 0, 1 end
    UnitAttackSpeed = function() return 3.6 end
    UnitAttackPower = function() return 900, 0, 0 end
    UnitFactionGroup = function() return "Alliance", "Alliance" end
    MOCK.items[990621] = { classID = 2, subclassID = 8, equipLoc = "INVTYPE_2HWEAPON", stats = { ITEM_MOD_STRENGTH_SHORT = 20 } }
    MOCK.equipped[16] = MOCK.ItemLink(990621, "Big Sword")
    local Sim = ns.Sim
    local MOS = { { spellId = 460939, name = "Might of Stormwind" } }
    local function build(buffs)
        MOCK.units.player.buffs = buffs
        Sim.Invalidate()
        local s
        local kb = AllocStep(function() s = Sim.CurrentSetup() end)
        return kb, s
    end
    AllocTrack(true)
    GC.base = nil
    GC.Between()
    build(MOS)
    local none = build({})
    local up, s = build(MOS)
    AllocTrack(false)
    print(string.format("alloc: a setup built with Might of Stormwind up: %d bytes (no aura: %d)", Bytes(up), Bytes(none)))
    check(s ~= nil, "a setup was built")
    local cap = ALLOC.aura
    check(cap ~= nil, "the aura build has an allocation ceiling (ALLOC.aura)")
    check(up <= (cap or -1) / 1024, string.format("a setup with the aura up allocated %.3f KB (ceiling %.3f)", up, (cap or 0) / 1024))
end
scenarios.loot_ui_alloc_job_era = function() AllocJob(11509) end
scenarios.loot_ui_alloc_job_forever_large = function() AllocJob(16001, true) end
scenarios.loot_ui_alloc_job_era_large = function() AllocJob(11509, true) end

-- The gate catches waste: the same allocation run with a refresh that throws away 4,000
-- tables must go over the Journal grid's refresh ceiling. Here the grid is the run's first screen
-- (third in loot_ui_alloc), so its honest refresh has its own exact ceiling (ALLOC.gate).
scenarios.loot_ui_alloc_gate = function()
    local ns, UI = AllocFixture(false)
    local honest = AllocScreen(ns, UI, "journal-grid")
    local cap = ALLOC.B["journal-grid"]
    check(cap ~= nil, "the Journal grid has allocation ceilings")
    print(string.format("alloc gate: as built, the grid's refresh as the first screen: %d bytes", Bytes(honest.refresh)))
    check(ALLOC.gate ~= nil and honest.refresh <= ALLOC.gate.refresh / 1024,
        string.format("as built: refresh %.3f KB within %.3f", honest.refresh, (ALLOC.gate and ALLOC.gate.refresh or 0) / 1024))
    local refresh = UI.Refresh
    UI.Refresh = function(...)
        local junk = {}
        for i = 1, 4000 do junk[i] = { i, tostring(i) } end
        return refresh(...)
    end
    local wasteful = AllocScreen(ns, UI, "journal-grid")
    UI.Refresh = refresh
    AllocTrack(false)
    check(wasteful.refresh > cap.refresh / 1024, string.format("a wasteful refresh (%.1f KB) goes over the ceiling %s", wasteful.refresh, tostring(cap.refresh / 1024)))
    check(not pcall(AllocCheck, cap, wasteful, "wasteful journal-grid"), "the allocation check fails the wasteful variant")
end

scenarios.loot_ui_budget = function() Budget(false) end
scenarios.loot_ui_budget_release_a = function() Budget(true) end
scenarios.loot_ui_budget_large = function() Budget(false, true) end
scenarios.loot_ui_budget_release_a_large = function() Budget(true, true) end

---------------------------------------------------------------------------
-- Layout traces (tests/trace_loot.py sets TRACE_OUT; run here they only
-- have to build)
---------------------------------------------------------------------------
local function Traces(opts, suffix)
    local ns, UI = fixture(opts)
    local made = 0
    for _, name in ipairs(ORDER) do
        if name:sub(1, 3) ~= "bis" or ns.LootBis then
            for _, size in ipairs(SIZES) do
                local f = Open(ns, UI, name, size[1], size[2])
                local t = Trace.Window(f, name .. suffix, size[1], size[2], (opts.releaseA and "Release A (no simulator), " or "")
                    .. "level 38 Alliance hunter, " .. #ns.Loot.Wishes() .. " wishes, 3 Herod kills seen")
                check(#t.frames > 20, name .. ": traced")
                made = made + 1
                if TRACE_OUT then TRACE_OUT[#TRACE_OUT + 1] = { name = name .. suffix .. "-" .. size[1] .. "x" .. size[2], json = t, text = Trace.Text(t) } end
            end
        end
    end
    return made
end

scenarios.loot_ui_trace = function()
    check(Traces({}, "") > 0, "traces made")
end
scenarios.loot_ui_trace_release_a = function()
    check(Traces({ releaseA = true }, "-release-a") > 0, "Release A traces made")
end
scenarios.loot_ui_trace_gains = function()
    check(Traces({ gains = true }, "-gains") > 0, "traces with the fixture's gains made")
end
scenarios.loot_ui_trace_classic = function()
    check(Traces({ classic = true }, "-classic") > 0, "classic look traces made")
end

---------------------------------------------------------------------------
-- Roll advice: four stacked notes (need with the wishlist badge,
-- need, greed, pass), then the unknown and loading states; never a roll API.
---------------------------------------------------------------------------
local function RollScene(ns, states)
    local L = ns.Loot
    local rolled = 0
    RollOnLoot = function() rolled = rolled + 1 end
    ConfirmLootRoll = function() rolled = rolled + 1 end
    local area = CreateFrame("Frame", "MockRollArea", UIParent)
    area:SetSize(560, 4 * 90 + 20)
    area:SetPoint("CENTER")
    local byRoll = {}
    for i, st in ipairs(states) do
        local id = 990700 + i
        MOCK.items[id] = { classID = 4, subclassID = 0, equipLoc = "INVTYPE_FINGER", stats = { ITEM_MOD_STRENGTH_SHORT = 5 } }
        byRoll[i] = { id = id, st = st }
        local f = CreateFrame("Frame", "GroupLootFrame" .. i, area)
        f:SetSize(243, 84)
        f:SetPoint("TOPLEFT", area, "TOPLEFT", 10, -10 - (i - 1) * 90)
        f.rollID = i
        f.placeholder = "the game's roll frame " .. i
        f:Show()
    end
    local gain, usable, wish = L.Gain, L.Usable, L.Wish
    L.Gain = function(id)
        for _, e in ipairs(byRoll) do
            if e.id == id then
                local st = e.st
                if st == "unknown" then return ns.UNKNOWN, "run" end
                if st == "loading" then return ns.UNKNOWN, "loading" end
                if st == "greed" then return { pct = -2.1, err = 0.3, slot = 11 } end
                if st == "pass" then return { pct = 1.0, err = 0.3, slot = 11 } end
                return { pct = st == "needwish" and 11.0 or 4.0, err = 0.4, slot = 11 }
            end
        end
        return gain(id)
    end
    L.Usable = function(id)
        for _, e in ipairs(byRoll) do if e.id == id then return e.st ~= "pass" end end
        return usable(id)
    end
    L.Wish = function(id)
        for _, e in ipairs(byRoll) do if e.id == id and e.st == "needwish" then return { at = 1 } end end
        return wish(id)
    end
    GetLootRollItemLink = function(r) local e = byRoll[r] return e and MOCK.ItemLink(e.id, "Ring " .. e.st) or nil end
    GetLootRollItemInfo = function(r) local e = byRoll[r] return 0, "Ring", 1, 3, e and e.st == "pass", e and e.st ~= "pass", true, false, e and e.st == "pass" and 1 or nil end
    for i = 1, #states do MOCK.FireEvent("START_LOOT_ROLL", i) end
    MOCK.RunTimers()
    return area, function() L.Gain, L.Usable, L.Wish = gain, usable, wish end, function() return rolled end
end

local function NoteOf(ns, i) return ns.Loot.RollNoteFor(_G["GroupLootFrame" .. i]) end

-- Each verdict and suggestion: four stacked (upgrade + wishlist, upgrade, not an upgrade,
-- not for you + binds when picked up), then unknown, reading and Release A; 300 wide, at least 72
-- high, LEFT to the frame's RIGHT +4; the edge in the suggestion's colour ("Greed or pass": gold
-- over t4); never a plain Pass; the x; never a roll API; no OnUpdate.
scenarios.loot_ui_roll_advice = function()
    local ns = fixture({})
    local L = ns.Loot
    local area, restore, rolled = RollScene(ns, { "needwish", "need", "greed", "pass" })
    local want = { "need", "need", "greed", "either" }
    local verdict = { "UPGRADE", "UPGRADE", "NOT AN UPGRADE", "NOT FOR YOU" }
    local suggest = { "NEED", "NEED", "GREED", "GREED OR PASS" }
    for i = 1, 4 do
        local n = NoteOf(ns, i)
        check(n and n:IsShown() and n.state == want[i], "note " .. i .. ": " .. tostring(n and n.state))
        check(n:GetWidth() == 300 and n:GetHeight() >= 72, "300 wide, at least 72 high")
        local p = n._points[1]
        check(p and p[1] == "LEFT" and p[3] == "RIGHT" and p[4] == 4, "LEFT of the note to RIGHT of the roll frame +4")
        check(plain(n.verdict:GetText()) == verdict[i], "verdict " .. i .. ": " .. plain(n.verdict:GetText()))
        check(plain(n.suggest:GetText()) == suggest[i], "suggestion " .. i .. ": " .. plain(n.suggest:GetText()))
        check(not plain(n.suggest:GetText()):find("^PASS"), "never a plain Pass")
    end
    check(NoteOf(ns, 1).badge:IsShown() and not NoteOf(ns, 2).badge:IsShown(), "the wishlist badge on the wished one only")
    check(NoteOf(ns, 1).figure:IsShown() and plain(NoteOf(ns, 1).figure:GetText()) == "+11.0%", "the figure")
    local n4 = NoteOf(ns, 4)
    check(n4.reason:IsShown() and plain(n4.bind:GetText()):find("binds when picked up", 1, true), "not for you: the reason and the bind")
    check(n4.edgeLow:IsShown() and n4.edgeTone == "brass/t4", "greed or pass: the edge gold over t4")
    -- The x: lootRollAdvice off, every note hides.
    NoteOf(ns, 1).off:Fire("OnClick", "LeftButton")
    check(TALODDB.lootRollAdvice == false and not NoteOf(ns, 2):IsShown(), "x: every note off")
    TALODDB.lootRollAdvice = true
    check(rolled() == 0, "never a roll API")
    -- Unknown and reading.
    for i = 1, 4 do _G["GroupLootFrame" .. i]:Hide() end
    restore()
    local _, restore2 = RollScene(ns, { "unknown", "loading" })
    local u, r = NoteOf(ns, 1), NoteOf(ns, 2)
    check(u.state == "call" and u.tag:GetText() == "?" and plain(u.suggest:GetText()) == "YOUR CALL", "unknown: ?, your call")
    check(plain(u.verdict:GetText()) == "GAIN UNKNOWN", "unknown: gain unknown")
    check(r.state == "reading" and plain(r.verdict:GetText()) == "READING THE ITEM" and plain(r.suggest:GetText()) == "",
        "reading: no suggestion yet")
    check(r.figure:IsShown() and plain(r.figure:GetText()) == "\226\128\166" and r.figure.roleSize == 22 and not r.tag:IsShown()
        and not r.reason:IsShown(), "reading: the ellipsis at the figure's size")
    -- Without the simulator (Release A): gain not measured, your call.
    local sim = ns.Sim
    ns.Sim = nil
    local a = L.RollAdvice(1)
    check(a.verdict.text == L.ROLL_TEXT.notMeasured and a.state == "call" and a.label == L.ROLL_TEXT.noFigure, "Release A: gain not measured")
    ns.Sim = sim
    restore2()
    -- Cost: a note is filled at START_LOOT_ROLL; no OnUpdate.
    for _, n in ipairs(L.RollNotes()) do check(not n._scripts.OnUpdate, "no OnUpdate on a note") end
end

-- Both wording tables render: the default (v26) and the other set (v28).
scenarios.loot_ui_roll_wording = function()
    local ns = fixture({})
    local L = ns.Loot
    local seen = {}
    for _, key in ipairs({ "ROLL_TEXT_V26", "ROLL_TEXT_V28" }) do
        L.ROLL_TEXT = L[key]
        local area, restore = RollScene(ns, { "needwish", "need", "greed", "pass" })
        for i = 1, 4 do
            local n = NoteOf(ns, i)
            check(n and n:IsShown() and plain(n.verdict:GetText()) ~= "" and plain(n.suggest:GetText()) ~= "", key .. ": note " .. i)
        end
        seen[key] = plain(NoteOf(ns, 4).reason:GetText())
        for i = 1, 4 do _G["GroupLootFrame" .. i]:Hide() end
        restore()
    end
    L.ROLL_TEXT = L.ROLL_TEXT_V26
    check(L.ROLL_TEXT == L.ROLL_TEXT_V26, "the default is the v26 table")
    check(seen.ROLL_TEXT_V26 ~= seen.ROLL_TEXT_V28, "the two tables word the reason differently")
end

-- Placement: GroupLootContainer's own list, else its children with the roll id, else
-- GroupLootFrame1..4, else no note (and no error); no room on the right: the note flips left.
scenarios.loot_ui_roll_placement = function()
    local ns = fixture({})
    local L = ns.Loot
    GetLootRollItemLink = function(r) return MOCK.ItemLink(990701, "Ring") end
    GetLootRollItemInfo = function() return 0, "Ring", 1, 3, false, true, true, false end
    MOCK.items[990701] = { classID = 4, subclassID = 0, equipLoc = "INVTYPE_FINGER", stats = { ITEM_MOD_STRENGTH_SHORT = 5 } }
    for i = 1, 4 do _G["GroupLootFrame" .. i] = nil end
    -- Nothing there: no note, no error.
    GroupLootContainer = nil
    check(not L.ShowRollNote(11), "no frame anywhere: no note")
    local c = CreateFrame("Frame", "GroupLootContainer", UIParent)
    c:SetSize(256, 1)
    c:SetPoint("BOTTOM", UIParent, "BOTTOM", 0, 160)
    c:Show()
    -- The container's own list.
    local a = CreateFrame("Frame", nil, c)
    a:SetSize(243, 84) a:SetPoint("BOTTOM", c, "BOTTOM") a.rollID = 11 a:Show()
    c.rollFrames = { a }
    check(L.ShowRollNote(11) and L.RollNoteFor(a) and L.RollNoteFor(a):IsShown(), "the container's own list")
    -- Its children by roll id (no list).
    c.rollFrames = nil
    local b = CreateFrame("Frame", nil, c)
    b:SetSize(243, 84) b:SetPoint("BOTTOM", a, "TOP", 0, 6) b.rollID = 12 b:Show()
    c.GetChildren = function() return a, b end
    check(L.ShowRollNote(12) and L.RollNoteFor(b), "the container's children")
    -- A container whose list is not a table and whose children cannot be read: the fixed frames.
    c.rollFrames = 7
    c.GetChildren = function() error("no children here") end
    local g = CreateFrame("Frame", "GroupLootFrame1", UIParent)
    g:SetSize(243, 84) g:SetPoint("BOTTOM", UIParent, "BOTTOM", 0, 160) g.rollID = 13 g:Show()
    check(L.ShowRollNote(13) and L.RollNoteFor(g), "GroupLootFrame1..4")
    check(not L.ShowRollNote(99), "a roll no frame shows: no note")
    GroupLootContainer = nil
    -- No room on the right: the note's RIGHT to the frame's LEFT, -4.
    local edge = CreateFrame("Frame", "GroupLootFrame2", UIParent)
    edge:SetSize(243, 84) edge.rollID = 14
    edge:SetPoint("BOTTOMRIGHT", UIParent, "BOTTOMRIGHT", -10, 300)
    edge:Show()
    Layout.Enable()
    Layout.Root(UIParent, 1920, 1080)
    Layout.Settle()
    edge.GetRight = function() return 1910 end
    UIParent.GetRight = function() return 1920 end
    check(L.ShowRollNote(14), "a note beside the frame at the edge")
    local n = L.RollNoteFor(edge)
    local p = n._points[1]
    check(n.flipped and p and p[1] == "RIGHT" and p[3] == "LEFT" and p[4] == -4, "flipped: RIGHT of the note to LEFT of the frame -4")
    UIParent.GetRight = nil
end

local function RollTrace(states, name)
    local ns = fixture({})
    local area, restore = RollScene(ns, states)
    Layout.Root(UIParent, 1920, 1080)
    Layout.Settle()
    local t = Trace.Window(UIParent, name, 1920, 1080, "roll frames GroupLootFrameN stacked; notes: " .. table.concat(states, ", "),
        function(f) local x = f while x do local n = x._name or "" if n:find("^GroupLootFrame") or n:find("RollNote") then return true end x = x._parent end return false end)
    if TRACE_OUT then TRACE_OUT[#TRACE_OUT + 1] = { name = name, json = t, text = Trace.Text(t) } end
    restore()
    -- The next trace boots again in this Lua state: this scene's frames and notes go away,
    -- or they would be drawn under the next scene's (same names, same places).
    area:Hide()
    for _, n in pairs(ns.Loot.RollNotes()) do n:Hide() end
    return t
end

scenarios.loot_ui_trace_roll = function()
    local t = RollTrace({ "needwish", "need", "greed", "pass" }, "roll-advice")
    check(#t.frames > 20, "roll notes traced")
    RollTrace({ "unknown", "loading" }, "roll-advice-unknown-loading")
end

---------------------------------------------------------------------------
-- For you's background job at level 60 (both clients): every frame of it
-- inside the budget, the quest rewards of each place stepped.
---------------------------------------------------------------------------
-- large: on the save of a large real save's size (tests/fixture_save.lua). The job's target is
-- 3.5 ms (JOB_TARGET, a margin under the rule); the check is the rule itself, 4.07.
local JOB_TARGET = 3.5
local function ForYouJob(iface, large)
    return T.frameRuns(function(run)
        local fr = {}
        debugprofilestop = function() return cpuMs() end
        local ns
        if large then ns = LargeAt60(iface) else
            ns = boot(iface, { playerLevel = 60 })
            MOCK.units.player.level = 60
        end
        local UI, D = ns.LootUI, ns.Data
        UI.ShowPage("foryou", "Overview")
        local worst, frames, worstKb, totalKb = 0, 0, 0, 0
        -- What ran in the worst frame (Data's own per-slice timings, 1 ms and up): for the report.
        local time0, inFrame, worstWhat = D.Time, {}, ""
        D.Time = function(kind, name, ms)
            if kind == "background" and ms then inFrame[#inFrame + 1] = string.format("%s %.2f", tostring(name), ms) end
            return time0(kind, name, ms)
        end
        GC.base = nil
        GC.Between()
        for _ = 1, 3000 do
            inFrame = {}
            local used, kb = GC.Frame(function() MOCK.Tick(0.02) end)
            if used > worst then worst, worstWhat = used, table.concat(inFrame, ", ") end
            if kb > worstKb then worstKb = kb end
            totalKb = totalKb + kb
            frames = frames + 1
            if not D.Busy() and not (UI.LaterBusy and UI.LaterBusy()) then break end
        end
        D.Time = time0
        print(string.format("job: For you's job %d%s: worst frame %.2f ms over %d frames (target %.1f); in it: %s", iface,
            large and " [large]" or "", worst, frames, JOB_TARGET, worstWhat))
        check(not D.Busy(), "For you's job finished (" .. frames .. " frames)")
        fr["ForYouJob: For you's job at level 60"] = worst
        debugprofilestop = nil
        return fr
    end)
end
scenarios.loot_ui_foryou_job_forever = function() ForYouJob(16001) end
scenarios.loot_ui_foryou_job_era = function() ForYouJob(11509) end
scenarios.loot_ui_foryou_job_forever_large = function() ForYouJob(16001, true) end
scenarios.loot_ui_foryou_job_era_large = function() ForYouJob(11509, true) end


---------------------------------------------------------------------------
-- The classic look and the rail: no arrow
-- character the classic face lacks; one-line Next upgrades and Quests
-- headings with whole rows under them; the rail's character line never over
-- its rows; at both sizes, both looks.
---------------------------------------------------------------------------
local function R2Classic(classic)
    local ns, UI = fixture({ classic = classic })
    local missing = { "\226\150\190", "\226\150\188", "\226\134\146" }
    for _, size in ipairs(SIZES) do
        local w, h = size[1], size[2]
        local tag = w .. "x" .. h .. (classic and " classic" or "")
        for _, name in ipairs({ "for-you-overview", "journal-instance", "open-world", "bis-sheet" }) do
            if name:sub(1, 3) ~= "bis" or ns.LootBis then
                local f = Open(ns, UI, name, w, h)
                -- C1: the classic face has no such characters; the arrows are textures there.
                if classic then
                    for _, e in ipairs(Layout.Tree(f)) do
                        local x = e.f
                        if x._kind == "FontString" and Layout.Visible(x) then
                            local t = tostring(x._text or "")
                            for _, ch in ipairs(missing) do
                                check(not t:find(ch, 1, true), tag .. " " .. name .. ": no character the classic face lacks in \"" .. t:gsub("[\128-\255]", "?") .. "\"")
                            end
                        end
                    end
                end
                -- G3: the rail's character line, when shown, sits under the last row.
                local rail = f.navRail
                if rail and rail.foot:IsShown() then
                    local last
                    for _, b in pairs(rail.buttons) do
                        if b:IsShown() then local r = Layout.Rect(b) if r and (not last or r.b < last) then last = r.b end end
                    end
                    local fr = Layout.Rect(rail.foot)
                    local top = fr and (fr.b + Layout.TextHeight(rail.foot))
                    check(last and top and top <= last - 2, tag .. " " .. name .. ": the rail's foot clears its last row (" .. tostring(top) .. " / " .. tostring(last) .. ")")
                end
            end
        end
        -- C2: Next upgrades: title and counts on one line, whole rows only.
        Open(ns, UI, "for-you-overview", w, h)
        local v = UI.Views().overview
        local tr, sr = Layout.Rect(v.next.title), Layout.Rect(v.next.sub)
        check(tr and sr and math.abs((tr.t + tr.b) / 2 - (sr.t + sr.b) / 2) < 1.5, tag .. ": Next upgrades heading on one line")
        local c = Layout.Rect(v.next.content)
        check(c and v:RowsFit() * 44 <= (c.t - c.b) + 0.5, tag .. ": Next upgrades rows fit whole")
        -- C3: Quests and its sub on one line.
        Open(ns, UI, "journal-instance", w, h)
        local iv = UI.Views().instance
        local qt, qs = Layout.Rect(iv.quests.title), Layout.Rect(iv.quests.sub)
        check(qt and qs and math.abs((qt.t + qt.b) / 2 - (qs.t + qs.b) / 2) < 1.5, tag .. ": Quests heading on one line")
    end
end
scenarios.loot_ui_layout_r2_rail = function() R2Classic(false) end
scenarios.loot_ui_layout_r2_classic = function() R2Classic(true) end

-- Search results offer no kind with nothing in it: "Zones 0" is not shown.
scenarios.loot_ui_results_empty_chips = function()
    local ns, UI = fixture({})
    UI.ShowAll("scarlet")
    UI.state.chip = "item"
    UI.Refresh()
    for _ = 1, 200 do MOCK.Tick(0.05) end
    UI.Refresh()
    MOCK.Tick(0.05)
    local v = UI.Views().results
    local shown = {}
    for _, b in ipairs(v.chips.chips) do shown[b.key] = not b.hidden end
    check(shown.all and shown.item, "All and the chip you are on stay")
    check(not shown.zone, "no zone matches scarlet: the Zones chip is hidden")
end

-- Search rows and the item pane's pairs (with the "You saw it drop" pair): no two strings of a row
-- are drawn over each other, at both sizes, with the item pane open and closed, on the fixture's
-- longest names. A string's drawn extent is its text inside its box: from the side it is justified
-- to, cut at the box.
local function Extent(fs)
    local r = Layout.Rect(fs)
    if not r then return nil end
    local tw, bw = Layout.TextWidth(fs), r.r - r.l
    if tw <= 0 then return nil end
    if tw >= bw then return r.l, r.r, r end
    local j = fs._justifyH or "LEFT"
    if j == "RIGHT" then return r.r - tw, r.r, r end
    if j == "CENTER" then local m = (r.l + r.r) / 2 return m - tw / 2, m + tw / 2, r end
    return r.l, r.l + tw, r
end

local function NoOverlap(strings, what)
    local spans = {}
    for _, fs in ipairs(strings) do
        if fs and fs:IsShown() and Layout.Visible(fs) and (fs:GetText() or "") ~= "" then
            local l, rr, box = Extent(fs)
            if l then spans[#spans + 1] = { l = l, r = rr, t = box.t, b = box.b, text = plain(fs:GetText()) } end
        end
    end
    for i = 1, #spans do
        for k = i + 1, #spans do
            local a, b = spans[i], spans[k]
            local vert = a.b < b.t - 0.5 and b.b < a.t - 0.5
            local horiz = a.l < b.r - 0.5 and b.l < a.r - 0.5
            check(not (vert and horiz), string.format("%s: \"%s\" and \"%s\" overlap", what, a.text, b.text))
        end
    end
end

local function SearchRowsNoOverlap(classic)
    local ns, UI = fixture({ classic = classic })
    for _, size in ipairs(SIZES) do
        local w, h = size[1], size[2]
        for _, pane in ipairs({ false, true }) do
            local tag = w .. "x" .. h .. (pane and " pane" or "") .. (classic and " classic" or "")
            Open(ns, UI, "search-results", w, h)
            local v = UI.Views().results
            if pane then
                local first
                for _, it in ipairs(v.list.items or {}) do if it.itemId then first = it.itemId break end end
                check(first ~= nil, tag .. ": an item to open")
                UI.ShowItem(first)
                Settle(UI)
            else
                UI.CloseItem()
                Settle(UI)
            end
            local rows = 0
            for _, r in ipairs(v.list.rows or {}) do
                if r:IsShown() and r.item and not r.item.header then
                    rows = rows + 1
                    local strings = { r.text, r.label }
                    for _, fs in pairs(r.cols or {}) do strings[#strings + 1] = fs end
                    NoOverlap(strings, tag .. " search row")
                end
            end
            check(rows >= 5, tag .. ": search rows drawn (" .. rows .. ")")
            -- The toolbar row: no filter button within 8 of the Upgrades only switch or its label
            -- (classic, 860, pane open, "Source: Any source" against the switch), and no two
            -- of its strings over each other.
            local upR = Layout.Rect(v.up)
            local labL = Extent(v.upLabel)
            local left = math.min(upR and upR.l or math.huge, labL or math.huge)
            local tb = { v.upLabel, v.what }
            for _, b in ipairs(v.filterBtns) do
                if b:IsShown() then
                    local br = Layout.Rect(b)
                    tb[#tb + 1] = b.label
                    if br and upR and br.b < upR.t - 0.5 and upR.b < br.t - 0.5 then
                        check(br.r + 8 <= left + 0.5, string.format("%s: the filter \"%s\" ends %.1f from the Upgrades only switch (8 wanted)",
                            tag, plain(b.label:GetText()), left - br.r))
                    end
                end
            end
            NoOverlap(tb, tag .. " toolbar")
            if pane then
                local p = UI.Frame().pane
                for _, f in ipairs(p.pairs or {}) do
                    if f:IsShown() then NoOverlap({ f.label, f.value }, tag .. " item pane pair") end
                end
            end
        end
    end
end
scenarios.loot_ui_layout_no_overlap = function() SearchRowsNoOverlap(false) end
scenarios.loot_ui_layout_no_overlap_classic = function() SearchRowsNoOverlap(true) end

-- The item pane's "You saw it drop" pair with its longest value: cut inside the pane, never over the label.
scenarios.loot_ui_layout_pair_long_value = function()
    local ns, UI = fixture({})
    for _, size in ipairs(SIZES) do
        local w, h = size[1], size[2]
        Open(ns, UI, "item-pane", w, h)
        local p = UI.Frame().pane
        local f = p.pairs[1]
        check(f ~= nil, "a pair")
        f.label:SetText("You saw it drop")
        f.value:SetText("not yet: no loot window has named its source yet")
        Layout.Settle()
        NoOverlap({ f.label, f.value }, w .. "x" .. h .. " long pair value")
        local r = Layout.Rect(f.value)
        local pr = Layout.Rect(p)
        check(r and pr and r.r <= pr.r + 0.5, "the value ends inside the pane")
    end
end

---------------------------------------------------------------------------
-- Work gate: pause points and per-frame work on a clock made of Lua instructions.
-- The time gates above run on the CPU clock: a regression of a millisecond is
-- inside their noise, and a pause point removed from a loop can pass them (a
-- Data.Step taken out of Gear.List was 8 ms frames on a real save, every time
-- test green). Here the clock is the number of Lua instructions run (WORK_PER_MS
-- = 1 "ms"), counted by a hook on the main thread and on every coroutine, with the
-- collector stopped in measured frames as above: the same figures every run, on
-- any machine. On the large save (tests/fixture_save.lua), from login:
--   login  the warm-up after login, every frame until idle;
--   job    For you's job after a level up to 60;
--   gear   the Gear page's Gear, Ledger and Progress views (their packed logs), each frame
--          counted by its slice (WorkFrames' bySlice): a bound that does not move with how
--          the job's steps line up against the deadline;
--   <screen> every Loot screen as the time gates measure it (open, scrolls, refresh, hover, events).
-- Two kinds of exact ceiling (WORK in tests/work_loot_ui.lua, counts of 100 instructions):
--   frames[section]  the worst frame of the section;
--   stretch[job]     the most work a background job does between two pause points (a
--                    Data.Step, or a slice's start and end): a Data.Step taken out of a
--                    loop makes one stretch of the whole loop and fails here at once.
-- The rule itself (4.07 ms) is the CPU-clock gates' business: an instruction is not a fixed
-- time (a widget call in the mock is many, a string op few), so work-ms only approximate ms.
-- What it cannot see: work done inside C functions counts as the one instruction that called
-- them (table.sort without a Lua comparator, string.rep / format / gsub / find, table.concat),
-- and neither do table resizes, the allocator or the collector. A loop of such calls is caught
-- by the time gates (the CPU clock) and its garbage by the allocation gates, not here.
-- Deterministic: the date and hour are pinned (MOCK.PinClock, time() then moves with the
-- frames), the random stream is seeded, the clock is the instruction count, so the slices fall
-- on the same instructions every run. What still moves a figure by up to about 1% is the
-- order of pairs() over tables keyed by tables or functions (their addresses differ per run),
-- which changes how many comparisons a sort makes: the ceilings are the highest of several
-- runs, and WorkCheck allows 0.5% + 2 counts over them (the spread of those runs).
-- loot_ui_work_mutation_* check the gate catches a removed pause point (Gear.List, For
-- you's candidate walk) and rows formatted again on every sort.
---------------------------------------------------------------------------
local WORK_HOOK = 100
local WORK_PER_MS = 60000
local Work = { n = 0 }
local function WorkHook() Work.n = Work.n + 1 end
local function WorkClock() return Work.n * (WORK_HOOK / WORK_PER_MS) end
local WORK = setmetatable({}, { __index = function(t, k)
    local all = dofile(HERE .. "/work_loot_ui.lua")
    for key, v in pairs(all) do rawset(t, key, v) end
    setmetatable(t, nil)
    return rawget(t, k)
end })

local function WorkOn()
    Work.n = 0
    debug.sethook(WorkHook, "", WORK_HOOK)
    local create, resume = coroutine.create, coroutine.resume
    Work.create, Work.resume = create, resume
    coroutine.create = function(f)
        local co = create(f)
        debug.sethook(co, WorkHook, "", WORK_HOOK)
        return co
    end
    Work.lastAt = setmetatable({}, { __mode = "k" })
    Work.stretch = {}
    coroutine.resume = function(co, ...)
        Work.lastAt[co] = Work.n
        local out = { resume(co, ...) }
        Work.Stretch(co)
        return unpack(out)
    end
end
local function WorkOff()
    debug.sethook()
    if Work.create then coroutine.create, coroutine.resume = Work.create, Work.resume end
    Work.create, Work.resume = nil, nil
end

-- Background job names without table addresses (a list's sort job names its list).
-- (and without a list's number: "list:sort:12", ns.ObjectId).
local function JobKey(name)
    return (tostring(name or "?"):gsub("0x%x+", "*"):gsub("%x%x%x%x%x%x%x%x+", "*"):gsub("^(list:%a+:)%d+$", "%1*"))
end

function Work.Stretch(co)
    local D = MOCK.ns and MOCK.ns.Data
    local at = Work.lastAt[co]
    if not (D and at and D.Running) then return end
    local name = D.Running()
    if not name then return end
    local key = JobKey(name)
    local s = Work.n - at
    if s > (Work.stretch[key] or 0) then Work.stretch[key] = s end
end

-- A frame measured by its slice (Work.frame, WorkFrames' bySlice): the work done inside a
-- background job's coroutine this frame, and which jobs it was. Put around coroutine.resume for
-- those sections only: the other sections run the same instructions as before it existed.
local function WorkInJob(resume)
    return function(co, ...)
        local f, n0 = Work.frame, Work.n
        if not f then return resume(co, ...) end
        f.depth = f.depth + 1
        local out = { resume(co, ...) }
        f.depth = f.depth - 1
        if f.depth == 0 then
            local D = MOCK.ns and MOCK.ns.Data
            local name = D and D.Running and D.Running()
            if name then
                f.job = f.job + Work.n - n0
                f.keys[JobKey(name)] = true
            end
        end
        return unpack(out)
    end
end

-- Data.Step as the jobs reach it: the stretch since the last pause point of this coroutine.
local function WorkWrapStep(D)
    local step = D.Step
    D.Step = function(...)
        local co = coroutine.running()
        if co and D.InJob() then
            Work.Stretch(co)
            step(...)
            Work.lastAt[co] = Work.n
            return
        end
        return step(...)
    end
end

-- A job's slice in counts: Data's per-frame budget for a job (BUDGET_MS, 2 ms) on this clock.
local WORK_SLICE = 2 * WORK_PER_MS / WORK_HOOK

-- bySlice: the section's figure is not the worst frame as it fell but the most a frame of it can
-- take however its pieces line up. A frame that runs a job runs one slice: the slice ends at the
-- first pause point past its budget, so it lasts the budget plus however far the step running at
-- the deadline crosses it, and that depends on how the steps happen to line up (a long step after
-- a short one crosses by more). The addon's periodic tick (Main.lua's OnUpdate, every
-- TICK_INTERVAL: 120-210 counts when its modules have work) lands in a frame with a slice or in
-- one without, as the clock falls, and what it does depends on where the run's clock stands.
-- Measured as it fell, the Gear section's worst frame moved by a few hundred counts with an edit
-- to an unrelated fixture or to the harness, with no change in any step.
-- Here every OnUpdate call is measured on its own (wrapped for the section). The frame whose
-- calls run the jobs is the scheduler (Data's driver); its turn in a frame is either a slice
-- (work inside the job plus the scheduler's own) or, with nothing to build, a redraw of what
-- landed. The figure is
--     max(WORK_SLICE + the longest step + the scheduler's most beside a slice,
--         the scheduler's largest turn without a slice)
--   + the most the rest of the frame (other OnUpdates, timers, the frame itself) did in any
--     frame of the section,
-- each piece the largest of its kind over the section: none of them moves with the alignment.
-- The periodic tick is left out of it: what the tick does depends on where the run's clock
-- stands, not on the alignment of the slices, and it is not taken off the slice's budget (Main's
-- tick is not counted in Data.FrameUsed). The section's largest tick call has its own ceiling
-- instead (<section>:tick), and so do the parts the max() and the sum could hide:
--   <section>:redraw  the scheduler's largest turn without a slice (a redraw under the slice's
--                     figure would not move it);
--   <section>:extra   the scheduler's most beside a slice + the rest of the frame (the parts of the
--                     figure besides the budget and the longest step, a few counts each: a growth
--                     there fails here long before it reaches the figure's ceiling).
-- A frame of the section as it fell is within the figure plus the tick's ceiling. The slices
-- themselves are checked against the budget (out.slices): a budget raised, or a slice that ran
-- on past its deadline, fails.
local function WorkFrames(section, out, ns, UI, ticks, dt, bySlice, slice)
    -- slice: the job's budget in counts (WORK_SLICE, the default pace; a faster pace its own).
    slice = slice or WORK_SLICE
    local worst = out.frames[section] or 0
    local seen, orig, wraps = {}, {}, {}
    local resume0 = coroutine.resume
    if bySlice then coroutine.resume = WorkInJob(resume0) end
    local function Wrap()
        for _, fr in ipairs(MOCK.updList) do
            local fn = fr._scripts.OnUpdate
            if fn and fn ~= wraps[fr] then
                local tick = (debug.getinfo(fn, "S").source or ""):match("/Main%.lua$") ~= nil
                local w = function(self, ...)
                    local f = Work.frame
                    if not f then return fn(self, ...) end
                    local a, j = Work.n, f.job
                    fn(self, ...)
                    f.calls[#f.calls + 1] = { fr = self, n = Work.n - a, job = f.job - j, tick = tick }
                end
                orig[fr], wraps[fr] = fn, w
                fr._scripts.OnUpdate = w
            end
        end
    end
    for i = 1, ticks do
        if bySlice then Wrap() end
        local n0 = Work.n
        local f = bySlice and { depth = 0, job = 0, keys = {}, calls = {} } or nil
        Work.frame = f
        GC.Frame(function() MOCK.Tick(dt) end)
        Work.frame = nil
        local w = Work.n - n0
        if f then
            f.w = w
            seen[#seen + 1] = f
        elseif w > worst then worst = w end
        if i > 3 and not ns.Data.Busy() and not UI.LaterBusy() then break end
    end
    if bySlice then
        coroutine.resume = resume0
        for fr, w in pairs(wraps) do
            if fr._scripts.OnUpdate == w then fr._scripts.OnUpdate = orig[fr] end
        end
        local driver = {}
        for _, f in ipairs(seen) do
            for _, c in ipairs(f.calls) do if c.job > 0 then driver[c.fr] = true end end
        end
        local sched, idle, rest, tickMax, asRun = 0, 0, 0, 0, 0
        for _, f in ipairs(seen) do
            local mine = 0
            for _, c in ipairs(f.calls) do
                if c.tick then
                    mine = mine + c.n
                    tickMax = math.max(tickMax, c.n)
                elseif driver[c.fr] then
                    mine = mine + c.n
                    if c.job > 0 then
                        local step = 0
                        for key in pairs(f.keys) do step = math.max(step, Work.stretch[key] or 0) end
                        sched = math.max(sched, c.n - c.job)
                        if c.job > slice + step + 2 then
                            out.slices[#out.slices + 1] = string.format("%s: a slice of %d (budget %d + longest step %d)", section, c.job, slice, step)
                        end
                    else
                        idle = math.max(idle, c.n)
                    end
                end
            end
            rest = math.max(rest, f.w - mine)
            asRun = math.max(asRun, f.w)
        end
        local step = 0
        for _, f in ipairs(seen) do
            for key in pairs(f.keys) do step = math.max(step, Work.stretch[key] or 0) end
        end
        local turn = next(driver) and slice + step + sched or 0
        local c = math.max(turn, idle) + rest
        print(string.format("work %s: %d = max(slice %d + longest step %d + scheduler %d, redraw %d) + rest of the frame %d; periodic tick %d; worst frame as run %d",
            section, c, next(driver) and slice or 0, step, sched, idle, rest, tickMax, asRun))
        out.asRun = math.max(out.asRun or 0, asRun)
        if c > worst then worst = c end
        for key, v in pairs({ tick = tickMax, redraw = idle, extra = sched + rest }) do
            key = section .. ":" .. key
            if v > (out.frames[key] or 0) then out.frames[key] = v end
        end
    end
    out.frames[section] = worst
end

-- The gate's run; opts.sections (optional) = { login = true, ... } runs only those (a mutation
-- check needs only the part it touches). Returns { frames = {}, stretch = {} } in counts.
local function WorkRun(opts)
    opts = opts or {}
    local want = opts.sections
    local function On(s) return not want or want[s] end
    local out = { frames = {}, stretch = {}, slices = {} }
    -- Pinned: the date and hour (the save's day and hour buckets) and the random stream (the version
    -- check's waits), so the same instructions run every time.
    -- time() starts at the pinned stamp and moves with the frames (a clock that never moves keeps
    -- waits waiting).
    PinAllocClock()
    MOCK.FollowClock(0)
    math.randomseed(60001)
    GC.every, GC.n = 25, 0
    debugprofilestop = WorkClock
    WorkOn()
    local ok, err = pcall(function()
        local ns = boot(16001, { playerLevel = 59 })
        WorkWrapStep(ns.Data)
        MOCK.class = "WARRIOR"
        MOCK.units.player.level = 59
        MOCK.units.player.name = "Tavish"
        Layout.Enable()
        SaveFixture.Fill(ns, HERE)
        local UI = ns.LootUI
        MOCK.itemTooltips = true
        MOCK.SetGroup({ MOCK.Friend({ name = "Buddy", guid = "Player-1-B" }) })
        GC.base = nil
        GC.Between()
        local clock0 = GC.clock
        GC.clock = WorkClock
        -- The warm-up after login (it starts a few seconds in).
        WorkFrames("login", out, ns, UI, opts.cap or 8000, 0.05)
        if not On("login") then out.frames.login = nil end
        MOCK.units.player.level = 60
        MOCK.FireEvent("PLAYER_LEVEL_UP", 60)
        if On("job") then
            UI.ShowPage("foryou", "Overview")
            WorkFrames("job", out, ns, UI, opts.cap or 3000, 0.02)
        end
        if On("gear") then
            for _, view in ipairs({ "gear", "ledger", "progress" }) do
                ns.GearUI.Show(view)
                WorkFrames("gear", out, ns, UI, opts.cap or 3000, 0.02, true)
            end
            if ns.Nav and ns.Nav.CloseAll then ns.Nav.CloseAll() end
        end
        if On("screens") then
            for i = 1, 400 do MOCK.Tick(0.05) if i > 3 and not ns.Data.Busy() and not UI.LaterBusy() then break end end
            for _, name in ipairs(ORDER) do
                local r = MeasureScreen(ns, UI, name)
                local worst = 0
                for _, k in ipairs({ "first", "scroll", "refresh", "sort", "hover", "events", "again" }) do
                    local c = math.floor(r[k] * WORK_PER_MS / WORK_HOOK + 0.5)
                    if c > worst then worst = c end
                end
                out.frames[name] = worst
            end
        end
        GC.clock = clock0
    end)
    WorkOff()
    GC.every = nil
    debugprofilestop = nil
    out.stretch = Work.stretch
    if not ok then error(err, 0) end
    return out
end

-- The checks; returns the list of what went over (empty: the gate passes). caps: the ceilings
-- (default WORK; the real-shaped login has its own, WORK.real).
local function WorkCheck(out, caps)
    caps = caps or WORK
    local over = {}
    for section, c in pairs(out.frames) do
        local cap = caps.frames[section]
        -- A frame's figure can move a count or two between runs (the hook's step on each thread, a
        -- weak cache the collector emptied): 0.5% and 2 counts over the ceiling still pass. Every
        -- mutation the checks below try moves it by far more.
        if not cap then over[#over + 1] = section .. ": no frame ceiling (WORK.frames)"
        elseif c > cap + 2 + math.floor(cap / 200) then over[#over + 1] = string.format("%s: worst frame %d (ceiling %d)", section, c, cap) end
    end
    for _, s in ipairs(out.slices or {}) do over[#over + 1] = s end
    for job, c in pairs(out.stretch) do
        local cap = caps.stretch[job]
        if not cap then over[#over + 1] = job .. ": no stretch ceiling (WORK.stretch)"
        elseif c > cap + 2 + math.floor(cap / 200) then over[#over + 1] = string.format("%s: %d between two pause points (ceiling %d)", job, c, cap) end
    end
    table.sort(over)
    return over
end

local function WorkPrint(out)
    local keys = {}
    for k in pairs(out.frames) do keys[#keys + 1] = k end
    table.sort(keys)
    for _, k in ipairs(keys) do print(string.format('work frames ["%s"] = %d,', k, out.frames[k])) end
    keys = {}
    for k in pairs(out.stretch) do keys[#keys + 1] = k end
    table.sort(keys)
    for _, k in ipairs(keys) do print(string.format('work stretch ["%s"] = %d,', k, out.stretch[k])) end
end

scenarios.loot_ui_work_large = function()
    local out = WorkRun()
    WorkPrint(out)
    local over = WorkCheck(out)
    check(#over == 0, "work gate: " .. table.concat(over, "; "))
end

-- A Best in Slot search on the large save (Forever, level 60, the real candidates, a short tune):
-- its worst frame (bis-search) and the longest stretch between two pause points of each job it runs
-- (WORK.bisSearch), each with its own ceiling. Only the search is measured: the warm-up runs before.
local function BisSearchWork(mutate)
    local out = { frames = {}, stretch = {} }
    PinAllocClock()
    MOCK.FollowClock(0)
    math.randomseed(60001)
    GC.every, GC.n = 25, 0
    debugprofilestop = WorkClock
    WorkOn()
    local finished, why
    local ok, err = pcall(function()
        local ns = boot(16001, { playerLevel = 60 })
        WorkWrapStep(ns.Data)
        MOCK.class = "WARRIOR"
        MOCK.units.player.level = 60
        SaveFixture.Fill(ns, HERE)
        -- A two-hander in hand (the search needs a main hand to simulate).
        UnitDamage = function() return 300, 400, nil, nil, 0, 0, 1 end
        UnitAttackSpeed = function() return 3.6 end
        UnitAttackPower = function() return 900, 0, 0 end
        MOCK.items[990604] = { classID = 2, subclassID = 8, equipLoc = "INVTYPE_2HWEAPON", stats = { ITEM_MOD_STRENGTH_SHORT = 20 } }
        MOCK.equipped[16] = MOCK.ItemLink(990604, "Big Sword")
        local UI = ns.LootUI
        for i = 1, 2000 do MOCK.Tick(0.05) if i > 3 and not ns.Data.Busy() and not UI.LaterBusy() then break end end
        if mutate then mutate(ns) end
        Work.stretch = {}
        local clock0 = GC.clock
        GC.clock = WorkClock
        local started, serr = ns.LootBis.Search({ tune = { short = 10, full = 30, rounds = 1 }, save = false,
            onDone = function(_, w) finished, why = true, w or "done" end })
        check(started, "the search started: " .. tostring(serr))
        local worst = 0
        for _ = 1, 60000 do
            local n0 = Work.n
            GC.Frame(function() MOCK.Tick(0.02) end)
            local w = Work.n - n0
            if w > worst then worst = w end
            if finished then break end
        end
        out.frames["bis-search"] = worst
        GC.clock = clock0
    end)
    WorkOff()
    GC.every = nil
    debugprofilestop = nil
    -- The search's own jobs (the simulator's runs, the search's steps); the login's jobs still
    -- finishing beside it are gated by loot_ui_work_large.
    out.stretch = { sim = Work.stretch.sim, lootbis = Work.stretch.lootbis }
    if not ok then error(err, 0) end
    check(finished and why == "done", "the search finished: " .. tostring(why))
    return out
end
scenarios.loot_ui_work_bis_search = function()
    local out = BisSearchWork()
    WorkPrint(out)
    local over = WorkCheck(out, WORK.bisSearch)
    check(#over == 0, "BiS search work gate: " .. table.concat(over, "; "))
end
-- The gate catches a search step that works on without a pause: a loop of plain work added where
-- each simulator run hands its result back to the search.
scenarios.loot_ui_work_mutation_bis_search = function()
    local out = BisSearchWork(function(ns)
        local run0 = ns.Sim.Run
        ns.Sim.Run = function(s, opts, cb)
            return run0(s, opts, function(...)
                local x = 0
                for i = 1, 30000 do x = x + i % 7 end
                return cb(...)
            end)
        end
    end)
    local over = WorkCheck(out, WORK.bisSearch)
    check(#over > 0, "the BiS search gate catches the extra work (" .. table.concat(over, "; ") .. ")")
end

-- The login on the real-shaped save (RealShapeBoot: the data there at ADDON_LOADED, the newest
-- records still tables): the worst frame of the warm-up (rlogin) and every job's longest stretch,
-- each with its own exact ceiling (WORK.real). Every login job is gated here: the packing jobs
-- and each page's warm-up over a save loaded whole (the Loot search index is built when the
-- search box is first used, not at login: loot_ui_work_large's screens gate it).
scenarios.loot_ui_work_real_login = function()
    local out = { frames = {}, stretch = {} }
    PinAllocClock()
    MOCK.FollowClock(0)
    math.randomseed(60001)
    GC.every, GC.n = 25, 0
    debugprofilestop = WorkClock
    WorkOn()
    local ok, err = pcall(function()
        local ns = RealShapeBoot(16001, 60)
        WorkWrapStep(ns.Data)
        Work.stretch = {}
        GC.base = nil
        GC.Between()
        local clock0 = GC.clock
        GC.clock = WorkClock
        WorkFrames("rlogin", out, ns, ns.LootUI, 8000, 0.05)
        GC.clock = clock0
        check(not ns.Data.Busy(), "the real-shaped login warm-up finished")
    end)
    WorkOff()
    GC.every = nil
    debugprofilestop = nil
    out.stretch = Work.stretch
    if not ok then error(err, 0) end
    WorkPrint(out)
    for _, job in ipairs({ "economy:pack", "gear:pack" }) do
        check(out.stretch[job] ~= nil, "the real-shaped login ran " .. job)
    end
    local over = WorkCheck(out, WORK.real)
    check(#over == 0, "work gate, real-shaped login: " .. table.concat(over, "; "))
end

-- The simulator's own job on the instruction clock (WORK.sim): Run my gains with For you open,
-- then the top items it queues (lootGainsTop and their runs), to the end. Gated: the worst frame
-- (bySlice, as the Gear section: the simulator's slice is its own budget, 2 ms at the default
-- pace) and every job's longest stretch between two pause points (the simulator's job "sim").
-- The page stays open: a job that changes data redraws its watchers on the next frame, never inside
-- its own thread (a redraw's Data.Step would yield through xpcall), which shows as an error here.
local SIM_SWORD, SIM_RING_A, SIM_RING_B, SIM_BOOTS = 990611, 990612, 990613, 990614
local function WorkSim(opts)
    opts = opts or {}
    local out = { frames = {}, stretch = {}, slices = {} }
    PinAllocClock()
    MOCK.FollowClock(0)
    math.randomseed(60001)
    GC.every, GC.n = 25, 0
    debugprofilestop = WorkClock
    WorkOn()
    local ns
    local ok, err = pcall(function()
        ns = boot(16001, { playerLevel = 60 })
        WorkWrapStep(ns.Data)
        -- opts.speed: the simulator's pace (Settings: lootSimSpeed); its slice is its own budget.
        if opts.speed then ns.DB().lootSimSpeed = opts.speed end
        MOCK.class = "WARRIOR"
        MOCK.units.player.level = 60
        UnitDamage = function() return 300, 400, nil, nil, 0, 0, 1 end
        UnitAttackSpeed = function() return 3.6 end
        UnitAttackPower = function() return 900, 0, 0 end
        MOCK.items[SIM_SWORD] = { classID = 2, subclassID = 8, equipLoc = "INVTYPE_2HWEAPON", stats = { ITEM_MOD_STRENGTH_SHORT = 20 } }
        MOCK.items[SIM_RING_A] = { classID = 4, subclassID = 0, equipLoc = "INVTYPE_FINGER", stats = { ITEM_MOD_STRENGTH_SHORT = 4 } }
        MOCK.items[SIM_RING_B] = { classID = 4, subclassID = 0, equipLoc = "INVTYPE_FINGER", stats = { ITEM_MOD_STRENGTH_SHORT = 8 } }
        MOCK.items[SIM_BOOTS] = { classID = 4, subclassID = 4, equipLoc = "INVTYPE_FEET", stats = { ITEM_MOD_AGILITY_SHORT = 5, ITEM_MOD_STRENGTH_SHORT = 5 } }
        MOCK.equipped[16] = MOCK.ItemLink(SIM_SWORD, "Big Sword")
        MOCK.equipped[11] = MOCK.ItemLink(SIM_RING_A, "Ring A")
        MOCK.equipped[12] = MOCK.ItemLink(SIM_RING_B, "Ring B")
        ns.Sim.Invalidate()
        local UI = ns.LootUI
        -- The login warm-up first (its own gate is loot_ui_work_large's).
        for i = 1, 8000 do MOCK.Tick(0.05) if i > 3 and not ns.Data.Busy() and not UI.LaterBusy() then break end end
        UI.ShowPage("foryou", "Overview")
        for i = 1, 400 do MOCK.Tick(0.05) if i > 3 and not ns.Data.Busy() and not UI.LaterBusy() then break end end
        Work.stretch = {}
        GC.base = nil
        GC.Between()
        local clock0 = GC.clock
        GC.clock = WorkClock
        ns.Loot.RunGains("mine")
        local slice = opts.speed and math.floor(ns.Sim.Budget() * WORK_PER_MS / WORK_HOOK + 0.5) or nil
        out.slice = slice or WORK_SLICE
        WorkFrames("sim", out, ns, UI, opts.cap or 40000, 0.02, true, slice)
        GC.clock = clock0
    end)
    WorkOff()
    GC.every = nil
    debugprofilestop = nil
    out.stretch = Work.stretch
    if not ok then error(err, 0) end
    return out, ns
end

scenarios.loot_ui_work_sim = function()
    debugstack = function() return debug.traceback("", 2) end
    local out, ns = WorkSim()
    WorkPrint(out)
    local log = TALODDB and TALODDB.errorLog or {}
    check(#log == 0, "no errors (no redraw inside a job's thread): " .. tostring(log[1] and (log[1].message or log[1].stack)))
    local L = ns.Loot
    check(L.SimStatus().kind == "done", "the gains finished: " .. tostring(L.SimStatus().text))
    check(not ns.Data.Busy() and not ns.Sim.State().running and #(L.GainQueue()) == 0, "the run and the top items' queue ended")
    check(out.stretch.sim ~= nil and out.stretch.lootGainsTop ~= nil, "the run reached the simulator's job and the top items' job")
    -- A cache cleanup is timer-driven: which ones fall inside the run moves with the run's own
    -- length (a few instructions more per item swap brought memo:clean:groups in, 2 counts, a
    -- sweep the size of its family's). One that falls in takes its family's ceiling, as at turbo.
    local caps = { frames = WORK.sim.frames, stretch = {} }
    local clean = 0
    for k, v in pairs(WORK.sim.stretch) do
        caps.stretch[k] = v
        if k:find("^memo:clean:") then clean = math.max(clean, v) end
    end
    for k in pairs(out.stretch) do
        if not caps.stretch[k] and k:find("^memo:clean:") then caps.stretch[k] = clean end
    end
    local over = WorkCheck(out, caps)
    check(#over == 0, "work gate, the simulator's job: " .. table.concat(over, "; "))
end

-- The same job at the turbo pace (3.5 ms slices): every slice within its own budget (the slice
-- check at the turbo budget), every stretch and the section's other parts under the default pace's
-- own ceilings (WORK.sim, none raised); the section's figure is the default ceiling with the
-- default slice swapped for the turbo one (the figure's other pieces keep their ceilings).
scenarios.loot_ui_work_sim_turbo = function()
    debugstack = function() return debug.traceback("", 2) end
    local out, ns = WorkSim({ speed = "turbo" })
    WorkPrint(out)
    print(string.format("work sim turbo: slice budget %d, worst frame as run %d", out.slice, out.asRun or 0))
    check(ns.Sim.SpeedName() == "turbo" and out.slice > WORK_SLICE, "run at the turbo pace: slice " .. tostring(out.slice))
    local L = ns.Loot
    check(L.SimStatus().kind == "done", "the gains finished: " .. tostring(L.SimStatus().text))
    check(out.stretch.sim ~= nil, "the run reached the simulator's job")
    local caps = { frames = {}, stretch = {} }
    for k, v in pairs(WORK.sim.frames) do caps.frames[k] = v end
    caps.frames.sim = WORK.sim.frames.sim - WORK_SLICE + out.slice
    -- A cache cleanup that falls into the run at this pace (another clock) takes its family's ceiling.
    local clean = 0
    for k, v in pairs(WORK.sim.stretch) do
        caps.stretch[k] = v
        if k:find("^memo:clean:") then clean = math.max(clean, v) end
    end
    for k in pairs(out.stretch) do
        if not caps.stretch[k] and k:find("^memo:clean:") then caps.stretch[k] = clean end
    end
    local over = WorkCheck(out, caps)
    check(#over == 0, "work gate, the simulator's job at turbo: " .. table.concat(over, "; "))
    -- And every frame as it fell within the frame budget (4 ms).
    check((out.asRun or 0) <= 4 * WORK_PER_MS / WORK_HOOK, string.format("worst frame as run at turbo: %d counts (4 ms = %d)",
        out.asRun or 0, 4 * WORK_PER_MS / WORK_HOOK))
end

-- A source change for one mutation run: the file's text with `old` replaced by `new` once.
local function Mutated(file, old, new)
    MOCK.sourceEdits = { [file] = function(text)
        text = text:gsub("\r\n", "\n")
        local a, b = text:find(old, 1, true)
        check(a ~= nil, "mutation anchor found in " .. file)
        return text:sub(1, a - 1) .. new .. text:sub(b + 1)
    end }
end

-- cap: a mutated build may never settle; the frames up to the cap are enough to see it.
-- 1500 (the default): the login warm-up (2 ms slices) must be over before the job a section
-- waits for runs at all; at 400 frames For you's job was still queued behind it. A mutation
-- whose code runs only once the whole warm-up is over passes a larger cap.
-- ran(out), optional: true when the mutated code ran in the run (checked before the gate, so a
-- run that never reaches it fails for that reason, not as a gate that missed it).
local function Caught(what, sections, cap, ran)
    local out = WorkRun({ sections = sections, cap = cap or 1500 })
    MOCK.sourceEdits = nil
    WorkPrint(out)
    if ran then check(ran(out), what .. ": the run reaches the mutated code") end
    local over = WorkCheck(out)
    print("work mutation " .. what .. ": " .. table.concat(over, "; "))
    check(#over > 0, what .. ": the work gate catches it")
    return over
end

-- Gear.List without its pause point: one stretch decodes the whole packed log.
scenarios.loot_ui_work_mutation_gear_list = function()
    Mutated("Gear.lua", [[
            if type(r) == "table" then out[#out + 1] = r end
            -- Up to 1000 decoded: a step each in a background build.
            ns.Data.Step()]], [[
            if type(r) == "table" then out[#out + 1] = r end]])
    Caught("Gear.List without Data.Step", { gear = true })
end

-- The Gear section's own ceilings beside its figure (WorkFrames' bySlice): work added to Gear's
-- periodic tick (Main's tick, every 0.25 s, left out of the figure), to a redraw of landed data
-- (under the slice in the figure's max), and to the scheduler's own turn (a few counts of the
-- figure, inside its ceiling's tolerance) each fail. The login warm-up runs to its end first (8000
-- frames) and For you's job before the section, so the Gear section is measured as in
-- loot_ui_work_large and only the mutation moves it (the scheduler's 25 counts leave the figure
-- itself under its ceiling).
scenarios.loot_ui_work_mutation_gear_tick = function()
    Mutated("Gear.lua", [[
    if not db().gearEnabled then return end
    local now = GetTime()]], [[
    if not db().gearEnabled then return end
    for _ = 1, 40000 do end
    local now = GetTime()]])
    local over = Caught("Gear's tick with 400 counts more", { job = true, gear = true }, 8000)
    check(table.concat(over, ";"):find("gear:tick", 1, true) ~= nil, "the tick's own ceiling catches it")
end
scenarios.loot_ui_work_mutation_gear_redraw = function()
    Mutated("Data.lua", [[
        local ok, drew = pcall(windows[i])]], [[
        for _ = 1, 32000 do end
        local ok, drew = pcall(windows[i])]])
    local over = Caught("each redraw of landed data with 320 counts more", { job = true, gear = true }, 8000)
    check(table.concat(over, ";"):find("gear:redraw", 1, true) ~= nil, "the redraw's own ceiling catches it")
end
scenarios.loot_ui_work_mutation_gear_scheduler = function()
    Mutated("Data.lua", [[
    workDepth, held, workT0 = 0, 0, nil
    local now = GetTime()]], [[
    workDepth, held, workT0 = 0, 0, nil
    for _ = 1, 2500 do end
    local now = GetTime()]])
    local over = Caught("the scheduler's turn with 25 counts more", { job = true, gear = true }, 8000)
    check(table.concat(over, ";"):find("gear:extra", 1, true) ~= nil, "the variable part's own ceiling catches it")
end

-- The simulator's job with a 55 ms loop that never pauses (3.3 million instructions at 60,000 a ms),
-- once per run, in its setup.
scenarios.loot_ui_work_mutation_sim_loop = function()
    Mutated("Sim.lua", [[
    state.phase = "setup"
    local Step = ns.Data.Step]], [[
    state.phase = "setup"
    for _ = 1, 3300000 do end
    local Step = ns.Data.Step]])
    local out = WorkSim({ cap = 3000 })
    MOCK.sourceEdits = nil
    WorkPrint(out)
    check(out.stretch.sim ~= nil, "the run reaches the mutated code")
    local over = WorkCheck(out, WORK.sim)
    print("work mutation the simulator's 55 ms loop: " .. table.concat(over, "; "))
    check(table.concat(over, ";"):find("sim: ", 1, true) ~= nil, "the simulator's stretch ceiling catches it")
end

-- For you's candidate walk without its per-row pause point.
scenarios.loot_ui_work_mutation_loot_job = function()
    Mutated("LootUI.lua", [[
    local function considerStep(...)
        consider(...)
        Data.Step()
    end]], [[
    local function considerStep(...)
        consider(...)
    end]])
    -- The walk runs in the Loot warm-up, the last of the login warm-up, and in For you's job after
    -- the level up: 1500 login frames on the large save (a real-size guild) end before either.
    Caught("For you's candidate walk without Data.Step", { job = true }, 8000, function(out)
        return out.stretch["job:lootUpgrades:all:all"] ~= nil
    end)
end

-- Every row formatted again on each sort (a list sort, in a frame or as a job).
scenarios.loot_ui_work_mutation_sort_reformat = function()
    Mutated("Style.lua", [[
        for n, item in ipairs(run) do
            Ready(item)]], [[
        for n, item in ipairs(run) do
            Ready(item)
            if item._fmt then for k, v in pairs(item._fmt[1](item._fmt[2])) do item[k] = v end end]])
    MOCK.sourceEdits["Data.lua"] = function(text)
        local old = [[    local make, arg = self._make, self._arg]]
        text = text:gsub("\r\n", "\n")
        local a, b = text:find(old, 1, true)
        check(a ~= nil, "mutation anchor found in Data.lua")
        return text:sub(1, b) .. "\n    self._fmt = { make, arg }" .. text:sub(b + 1)
    end
    Caught("rows formatted again on every sort", { gear = true, screens = true })
end

-- The daily cleanup on the large save (cleanAuto on, the last run two days ago): every frame from
-- login until the run has finished stays within the frame rule (CPU clock, the collector's work
-- outside the frame, as in the other budget gates). Each rule counts and removes in steps.
scenarios.loot_ui_cleanup_large = function()
    return T.frameRuns(function(run)
        local fr = {}
        local ns = fixture({ large = true })
        TALODDB.cleanAuto = true
        TALODDB.cleanLast = time() - 2 * 86400
        local C, D = ns.Cleanup, ns.Data
        local worst, worstAt, ran, doneAt = 0, 0, false, nil
        for i = 1, 12000 do
            local ms = GC.Frame(function() MOCK.Tick(0.05) end)
            if ms > worst then worst, worstAt = ms, i end
            if C.Running() then ran = true end
            if ran and not C.Running() and not D.Busy() then doneAt = i break end
        end
        print(string.format("budget: daily cleanup [large]: worst frame %.2f ms (frame %d), finished at frame %s",
            worst, worstAt, tostring(doneAt)))
        check(ran, "the daily cleanup ran")
        check(doneAt ~= nil, "the daily cleanup finished")
        check(TALODDB.cleanLast > time() - 3600, "cleanLast written by the run")
        fr["loot_ui_cleanup_large: every frame within the rule: worst"] = worst
        return fr
    end)
end
