-- TALOD - Market: what the auction prices you have seen (Prices.lua)
-- say. Per item: the price now against its usual price (the median of
-- your looks, overpriced ones marked and left out), lowest and highest, supply (auctions and units listed) and
-- its trend; what selling it brings on the AH (after the cut) or at a
-- vendor; your own sales of it (Economy's auction log); the recipes that
-- make or use it. Lists: what in your bags to sell where, which recipes
-- you can craft at a profit, and deals (well under the usual price).
--
-- Only numbers you have seen: an item you never looked at has no market
-- price here (Auctionator's or Wowhead's are shown apart, labeled).

local ADDON_NAME, ns = ...
local S = ns.Secret

local Market = {}
ns.Market = Market

-- The faction auction house keeps 5% of a sale (vanilla; the neutral one 15%).
Market.CUT = 0.05
local DEAL_FACTOR = 0.8       -- a deal: at most 80% of the usual price
local DEAL_LOOKS = 3          -- ... with at least this many looks to know "usual"
-- A deal seen longer ago than this is most likely bought or gone: not listed.
local DEAL_MAX_AGE = 2 * 86400

local function DATA() return ns.ProfessionData or { recipes = {}, items = {} } end

---------------------------------------------------------------------------
-- Items
---------------------------------------------------------------------------
-- name, icon, quality, vendor sell price, bind type (1 = on pickup), from the
-- game's item cache when it has the item, else the recipe data or the name
-- the auction house showed.
function Market.ItemInfo(id)
    local name, quality, sell, bind, icon
    local fn = (C_Item and C_Item.GetItemInfo) or GetItemInfo
    if type(fn) == "function" then
        local _
        name, _, quality, _, _, _, _, _, _, icon, sell, _, _, bind = S.CallMulti(14, fn, id)
    end
    local d = DATA().items[id]
    local e = ns.Prices.Entry(id)
    name = type(name) == "string" and name or (d and d.name) or (e and e.name) or ("item " .. tostring(id))
    if type(quality) ~= "number" then quality = d and d.q or 1 end
    if not icon then icon = (d and d.icon and ("Interface\\Icons\\" .. d.icon)) or 134400 end
    if type(sell) ~= "number" then sell = d and d.sell or nil end
    return name, icon, quality, sell, bind
end

local QUALITY_HEX = { [0] = "|cff9d9d9d", [1] = "|cffffffff", [2] = "|cff1eff00", [3] = "|cff0070dd", [4] = "|cffa335ee", [5] = "|cffff8000" }
function Market.ItemText(id)
    local name, _, quality = Market.ItemInfo(id)
    return (QUALITY_HEX[quality] or "|cffffffff") .. name .. "|r"
end

---------------------------------------------------------------------------
-- Statistics of one item's looks
---------------------------------------------------------------------------
-- Overpriced looks. A look's lowest price can sit far over what the item
-- really goes for: the cheap auctions just sold and one greedy listing is
-- left, or a browse row whose price was not per unit. Such a look stays in
-- the history and is marked (`over`), but the usual price, the trend, deals,
-- sale values and the desk's relist leave it out. Usual = the median of the
-- other looks: one odd look moves it little either way.
local OUTLIER_FACTOR = 2      -- a look over 2x the median is overpriced, under half of it underpriced
local OUTLIER_LOOKS = 3       -- marking needs this many looks
Market.OUTLIER_FACTOR, Market.OUTLIER_LOOKS = OUTLIER_FACTOR, OUTLIER_LOOKS
-- The usual price follows the market now: it comes from the days within
-- USUAL_DAYS of the newest look. A price held for months does not outvote a
-- week at a new level. With no kept day that recent, the older days stand in
-- and the price is marked stale (usualStale): it says what the market was.
local USUAL_DAYS = 14
Market.USUAL_DAYS = USUAL_DAYS

-- The low median: for an even count the lower middle value, never the mean
-- of the two. With two clusters (100c, 120c | 9999g, 9999g) the mean of the
-- middle pair is a price nobody ever asked; the lower one is a real price and
-- errs on the side of not overvaluing.
local function Median(list)
    if #list == 0 then return nil end
    local v = {}
    for i, x in ipairs(list) do v[i] = x end
    table.sort(v)
    return v[math.floor((#v + 1) / 2)]
end
Market.Median = Median

-- A look under half the yardstick is a throwaway only when it is thin: one
-- auction, or units well under the usual supply. A cheap look with normal or
-- more supply is the market price now (a real drop): selling must reckon
-- with it, never with the higher price before it.
local THIN_SHARE = 0.25
Market.THIN_SHARE = THIN_SHARE

-- Thin is about supply: with the units known they decide (one commodity price
-- row can hold 200 units: a = 1 says how the server grouped them, not how
-- many there are); a single auction counts as thin only when the units are unknown.
local function Thin(n, a, medN)
    if type(n) == "number" then return medN ~= nil and n <= medN * THIN_SHARE end
    return a == 1
end

-- A high look that is the market, not a greedy listing: an exact look with a
-- known, normal supply (not thin). Two of them in a row are a price level
-- that held: a lasting rise is the price to sell at, never "overpriced".
local function Solid(p, n, a, browse, ref)
    return p > ref.base * OUTLIER_FACTOR and not browse and type(n) == "number" and n > 0 and not Thin(n, a, ref.medN)
end
Market.SolidLook = Solid

-- How one look stands against the yardstick `ref` ({ base, medN, keepExact }):
-- "over", "under" or nil. keepExact: only one exact look exists, so the base
-- comes from browse rows (maybe not per unit) and never judges an exact look.
-- A look over 2x the base is overpriced when it is thin, a browse row (its
-- price may not be per unit), of unknown supply, or alone: neither look next
-- to it (prevSolid / nextSolid: Market.SolidLook of the neighbours) held the
-- same high level with a normal supply. The low side the same way: under
-- half the base only when thin.
function Market.OddLook(p, n, a, browse, ref, prevSolid, nextSolid)
    local base = ref and ref.base
    if not base then return nil end
    if ref.keepExact and not browse then return nil end
    if p > base * OUTLIER_FACTOR then
        if Solid(p, n, a, browse, ref) and (prevSolid or nextSolid) then return nil end
        return "over"
    end
    if p * OUTLIER_FACTOR < base and Thin(n, a, ref.medN) then return "under" end
    return nil
end
local OddLook = Market.OddLook

-- Marks the overpriced points (pt.over = true) and the thin underpriced
-- ones (pt.under) and returns the usual price of the rest, the yardstick
-- they were measured with, how many were marked over, and the yardstick
-- as a table for Market.OddLook. The yardstick is the median of the exact
-- looks (auction lists, scans) when there are 2+, else of every look: browse
-- rows (pt.b) may not be per unit, so they never set it while exact looks
-- exist, and never mark a lone exact look. The usual price comes from the
-- exact looks kept, when any.
function Market.MarkOverpriced(points)
    local all, exact, units = {}, {}, {}
    for _, pt in ipairs(points) do
        pt.over, pt.under = nil, nil
        all[#all + 1] = pt.p
        if not pt.b then exact[#exact + 1] = pt.p end
        if type(pt.n) == "number" and pt.n > 0 then units[#units + 1] = pt.n end
    end
    -- medN: the true median (as MarkColumns).
    table.sort(units)
    local medN = #units > 0 and ((#units % 2 == 0) and (units[#units / 2] + units[#units / 2 + 1]) / 2 or units[(#units + 1) / 2]) or nil
    -- The yardstick from the recent days when they hold enough looks (R10, as MarkColumns).
    local newestT
    for _, pt in ipairs(points) do newestT = math.max(newestT or pt.t, pt.t) end
    local rAll, rExact = {}, {}
    if newestT then
        local from = ns.Prices.DayKey(newestT) - Market.USUAL_DAYS
        for _, pt in ipairs(points) do
            if ns.Prices.DayKey(pt.t) > from then
                rAll[#rAll + 1] = pt.p
                if not pt.b then rExact[#rExact + 1] = pt.p end
            end
        end
    end
    if #rAll >= OUTLIER_LOOKS then all, exact = rAll, rExact end
    local ref = { base = Median(#exact >= 2 and exact or all), medN = medN, keepExact = #exact == 1 }
    local kept, keptExact, over = {}, {}, 0
    local solid = {}
    if ref.base then
        for i, pt in ipairs(points) do solid[i] = Solid(pt.p, pt.n, pt.a, pt.b, ref) end
    end
    -- One value per day (its lowest kept look), from the recent days only, as MarkColumns.
    local dayOf, dayOfX, keptD, keptXD = {}, {}, {}, {}
    local function Keep(list, days, index, pt)
        local d = ns.Prices.DayKey(pt.t)
        local k = index[d]
        if k then list[k] = math.min(list[k], pt.p)
        else list[#list + 1] = pt.p days[#list] = d index[d] = #list end
    end
    local newest
    for i, pt in ipairs(points) do
        newest = math.max(newest or pt.t, pt.t)
        local odd = #points >= OUTLIER_LOOKS and OddLook(pt.p, pt.n, pt.a, pt.b, ref, solid[i - 1], solid[i + 1]) or nil
        if odd == "over" then
            pt.over, over = true, over + 1
        elseif odd == "under" then
            pt.under = true
        else
            Keep(kept, keptD, dayOf, pt)
            if not pt.b then Keep(keptExact, keptXD, dayOfX, pt) end
        end
    end
    local list, days = kept, keptD
    if #keptExact > 0 then list, days = keptExact, keptXD end
    local recent = {}
    local from = newest and (ns.Prices.DayKey(newest) - Market.USUAL_DAYS) or nil
    for k, v in ipairs(list) do if days[k] > from then recent[#recent + 1] = v end end
    return Median(#recent > 0 and recent or list), ref.base, over, ref
end

-- { p, t, n, a, looks, usual, usualBefore, low, high, highAll, over, overNow,
--   prev, trend, avgN, supplyTrend }
-- usual: median of the looks not marked overpriced; usualBefore: the same
-- from the looks before the latest (today's price must not set the yardstick
-- it is measured with; nil with one look); low / high: of the kept looks
-- (highAll: of every look); over: looks marked; overNow: the latest is.
-- trend: price now vs trendBase, the true median of the earlier days' true
-- medians (-0.14 = 14% under; nil with one look); avgN: the usual units
-- listed (median over the earlier days of each day's most units, 2+ counted
-- looks); supplyTrend: units now vs avgN.
-- Memoized per item on what the entry holds (a look in the same session
-- changes p / t / n / a in place; a new look adds to h): the Prices and
-- Deals tabs ask for every item on each redraw. Callers must not change it.
-- No looks are kept here (a full scan is thousands of items, up to 31 looks
-- each): Market.Points(id) decodes one item's.
-- The memo's name and key are each one string.format: the old concatenation
-- made a short-lived string of every piece (the entry's address, each number)
-- on every call, hit or not. The warm-up asks for every item's statistics
-- several times, and on a big save those strings alone made Lua grow its
-- string table in the middle of a frame (a rehash of every string, ms long).
-- An entry is told apart from one that replaced it by a number of its own
-- (entryNo, weak: an entry that is gone takes its number with it).
local entryNo, entries = setmetatable({}, { __mode = "k" }), 0
local function Num(v) return type(v) == "number" and v or -1 end
function Market.Stats(id)
    local e = ns.Prices.Entry(id)
    if not e then return nil end
    local no = entryNo[e]
    if not no then
        entries = entries + 1
        no = entries
        entryNo[e] = no
    end
    local h = e.h
    local key = string.format("%d:%.17g:%.17g:%.17g:%.17g:%d:%d", no, Num(e.p), Num(e.t), Num(e.n), Num(e.a), e.b and 1 or 0,
        (type(h) == "table" or type(h) == "string") and #h or 0)
    local name = type(id) == "number" and string.format("market:stats:%.17g", id) or ("market:stats:" .. tostring(id))
    return ns.Data.Memo(name, key, function() return Market.BuildStats(e) end)
end

-- Scratch arrays for the walk over every item: the looks as columns and the
-- lists the medians sort. A build pauses (Data.Step) every few looks when it
-- runs in a background job, and another build may run meanwhile (a window's
-- redraw, another job): each build takes a set of its own from the spares and
-- gives it back at the end, so a handful of sets serve every build.
local STEP_LOOKS = 16         -- looks walked between two pauses
local function NewScratch()
    return { cols = { t = {}, p = {}, n = {}, a = {}, b = {} }, over = {}, under = {}, solid = {}, markRef = {},
        pool = { all = { len = 0 }, exact = { len = 0 }, kept = { len = 0 }, keptExact = { len = 0 }, units = { len = 0 },
            -- Per kept day: its day key, newest look and the day's true median (the trend's value).
            keptD = { len = 0 }, keptT = { len = 0 }, keptM = { len = 0 }, keptXD = { len = 0 }, keptXT = { len = 0 },
            keptXM = { len = 0 }, dayVals = { len = 0 }, dayValsX = { len = 0 }, selLow = { len = 0 }, selMid = { len = 0 },
            dayUnits = { len = 0 }, recentAll = { len = 0 }, recentExact = { len = 0 } } }
end
local spares = { NewScratch() }

local function Clear(list)
    for i = list.len, 1, -1 do list[i] = nil end
    list.len = 0
end

local function Push(list, v)
    local n = list.len + 1
    list[n], list.len = v, n
end

-- Median of a scratch list (sorted in place), as Median above. Second
-- return: the true median (the mean of the middle two for an even count),
-- the trend's yardstick: it must not lean one way (the low one hid every
-- drop seen in two looks and doubled every rise).
local function MedianOfList(list)
    local n = list.len
    if n == 0 then return nil end
    table.sort(list)
    local lo = list[math.floor((n + 1) / 2)]
    return lo, (n % 2 == 0) and (lo + list[n / 2 + 1]) / 2 or lo
end

-- A day's values close when the next day starts: its lowest (the usual
-- price's value), its newest look and its true median (the trend's).
local function Close(list, days, times, mids, vals, d, lo, t)
    Push(list, lo) Push(days, d) Push(times, t)
    local _, m = MedianOfList(vals)
    Push(mids, m)
    Clear(vals)
end

-- MarkOverpriced over the first n entries of the columns: over[i] / under[i]
-- for an odd look; returns the usual price of the rest, the yardstick, how
-- many were marked over, and the median units listed (the thin test).
-- The usual price takes one value per day (that day's lowest kept look), so
-- how often you looked does not weigh: twelve looks in one evening at the
-- old price must not outvote three days at the new one.
-- fromDay: only the days after it give the usual price and the trend's
-- yardstick (none of them: every day, marked stale), and the yardstick the
-- odd looks are marked with (Market.MarkBase: the recent days' looks when
-- there are enough of them).
local function MarkColumns(sc, T, P, B, N, A, n, fromDay)
    local pool, markRef, solid, over, under = sc.pool, sc.markRef, sc.solid, sc.over, sc.under
    local Step = ns.Data.Step
    local all, exact, kept, keptExact, units = pool.all, pool.exact, pool.kept, pool.keptExact, pool.units
    local rAll, rExact = pool.recentAll, pool.recentExact
    Clear(all) Clear(exact) Clear(kept) Clear(keptExact) Clear(units) Clear(rAll) Clear(rExact)
    -- In the window: past fromDay's end. DayKey only near that midnight (a
    -- daylight-saving day moves it by an hour), a compare elsewhere.
    local lowT, highT
    if fromDay then
        local edge = ns.Prices.DayNoon(fromDay + 1) - 43200
        lowT, highT = edge - 7200, edge + 7200
    end
    local DayKeyOf = ns.Prices.DayKey
    for i = 1, n do
        if i % STEP_LOOKS == 0 then Step() end
        local p, t = P[i], T[i]
        Push(all, p)
        if not B[i] then Push(exact, p) end
        if type(N[i]) == "number" and N[i] > 0 then Push(units, N[i]) end
        if lowT and t >= lowT and (t >= highT or DayKeyOf(t) > fromDay) then
            Push(rAll, p)
            if not B[i] then Push(rExact, p) end
        end
    end
    -- R10: the yardstick from the recent days when they hold enough looks to
    -- mark (OUTLIER_LOOKS), else from every look. A median of months of looks
    -- lags a market that moved: after a slide, the new level read as "under"
    -- and a look back at the old level as normal; after a rise, the new level
    -- read as "over".
    local bAll, bExact = all, exact
    if rAll.len >= OUTLIER_LOOKS then bAll, bExact = rAll, rExact end
    markRef.keepExact = bExact.len == 1
    markRef.base = MedianOfList(bExact.len >= 2 and bExact or bAll)
    -- The usual supply for the thin test is the true median: with half the
    -- looks single units at a joke price, the low median would be 1 unit and
    -- nothing would read as thin (Thin no longer takes one auction alone).
    local _, midN = MedianOfList(units)
    markRef.medN, markRef.midN = midN, midN
    local marked = 0
    local base = markRef.base
    for i = 1, n do
        if i % STEP_LOOKS == 0 then Step() end
        solid[i] = base ~= nil and Solid(P[i], N[i], A[i], B[i], markRef)
    end
    solid[n + 1] = false
    local DayKey = ns.Prices.DayKey
    local keptD, keptT, keptM, keptXD, keptXT, keptXM = pool.keptD, pool.keptT, pool.keptM, pool.keptXD, pool.keptXT, pool.keptXM
    local dayVals, dayValsX, dayUnits = pool.dayVals, pool.dayValsX, pool.dayUnits
    Clear(keptD) Clear(keptT) Clear(keptM) Clear(keptXD) Clear(keptXT) Clear(keptXM) Clear(dayVals) Clear(dayValsX) Clear(dayUnits)
    local day, low, lastT, dayX, lowX, lastX
    local unitDay, unitMax
    for i = 1, n do
        if i % STEP_LOOKS == 0 then Step() end
        over[i], under[i] = false, false
        -- The usual supply: one value per day too (its most units), so a dump
        -- looked at twelve times in one evening is one day, not twelve looks.
        if type(N[i]) == "number" and N[i] > 0 then
            local d = DayKey(T[i])
            if d ~= unitDay then
                if unitMax then Push(dayUnits, unitMax) end
                unitDay, unitMax = d, N[i]
            elseif N[i] > unitMax then unitMax = N[i] end
        end
        local odd = n >= OUTLIER_LOOKS and OddLook(P[i], N[i], A[i], B[i], markRef, solid[i - 1], solid[i + 1]) or nil
        if odd == "over" then
            over[i], marked = true, marked + 1
        elseif odd == "under" then
            under[i] = true
        else
            local d = DayKey(T[i])
            if d ~= day then
                if low then Close(kept, keptD, keptT, keptM, dayVals, day, low, lastT) end
                day, low = d, P[i]
            elseif P[i] < low then low = P[i] end
            lastT = T[i]
            Push(dayVals, P[i])
            if not B[i] then
                if d ~= dayX then
                    if lowX then Close(keptExact, keptXD, keptXT, keptXM, dayValsX, dayX, lowX, lastX) end
                    dayX, lowX = d, P[i]
                elseif P[i] < lowX then lowX = P[i] end
                lastX = T[i]
                Push(dayValsX, P[i])
            end
        end
    end
    if unitMax then Push(dayUnits, unitMax) end
    if low then Close(kept, keptD, keptT, keptM, dayVals, day, low, lastT) end
    if lowX then Close(keptExact, keptXD, keptXT, keptXM, dayValsX, dayX, lowX, lastX) end
    local list, days, times, mids = kept, keptD, keptT, keptM
    if keptExact.len > 0 then list, days, times, mids = keptExact, keptXD, keptXT, keptXM end
    -- The recent days only (fromDay on); none: every day, and the result is stale.
    local selLow, selMid = pool.selLow, pool.selMid
    Clear(selLow) Clear(selMid)
    local newestT, stale = nil, false
    for k = 1, list.len do
        if not fromDay or days[k] > fromDay then
            Push(selLow, list[k]) Push(selMid, mids[k])
            newestT = math.max(newestT or times[k], times[k])
        end
    end
    if selLow.len == 0 and list.len > 0 then
        stale = true
        for k = 1, list.len do
            Push(selLow, list[k]) Push(selMid, mids[k])
            newestT = math.max(newestT or times[k], times[k])
        end
    end
    local usual = MedianOfList(selLow)
    local _, mid = MedianOfList(selMid)
    local _, midN = MedianOfList(dayUnits)
    return usual, markRef.base, marked, markRef.medN, mid, newestT, stale, midN
end

function Market.BuildStats(e)
    local sc = spares[#spares]
    if sc then spares[#spares] = nil else sc = NewScratch() end
    local pool, markRef, over, under = sc.pool, sc.markRef, sc.over, sc.under
    -- The latest look as it is now: a look in the same session may change it
    -- in place while this build is paused.
    local eP, eT, eN, eA, eB = e.p, e.t, e.n, e.a, e.b
    local c = ns.Prices.LookColumns(e, sc.cols)
    local T, P, N, A, B = c.t, c.p, c.n, c.a, c.b
    local n = c.count + 1
    T[n], P[n], N[n], A[n], B[n] = eT, eP, eN, eA, eB and true or false
    -- The earlier looks on their own first (the marks are redone for all of them).
    -- Only from enough looks to have marked the odd ones: from two looks the
    -- "usual" could be a 9999g joke listing, and Deals and the desk measure
    -- against it.
    -- The trend's yardsticks come from the earlier looks too: the true median
    -- of the price (kept looks) and the median of the units listed (two counted
    -- looks at least: one is just that look). A median, not a mean: one dump
    -- of 2000 units among looks of 20 is not the usual supply.
    -- The trend's yardstick is the true median of each earlier day's true
    -- median: a single look now against days' lowest would read a rise
    -- whenever you look more than once a day (the least of k looks sits under
    -- one look).
    -- Recent days only (Market.USUAL_DAYS before the newest look): the window
    -- is measured from the latest look, not the clock, so the memo holds.
    local fromDay = ns.Prices.DayKey(eT) - USUAL_DAYS
    local usualBefore, trendBase, usualN, usualBeforeT, usualBeforeStale
    if n > 1 then
        local before, _, _, _, mid, beforeT, beforeStale, daysN = MarkColumns(sc, T, P, B, N, A, n - 1, fromDay)
        if n - 1 >= OUTLIER_LOOKS then usualBefore, usualBeforeT, usualBeforeStale = before, beforeT, beforeStale end
        trendBase = mid
        if pool.units.len >= 2 then usualN = daysN end
    end
    local usual, base, overCount, medN, _, usualT, usualStale = MarkColumns(sc, T, P, B, N, A, n, fromDay)
    local keepExact = markRef.keepExact
    -- The latest look a browse row (its price may not be per unit) while exact
    -- looks exist: it is not "now" against them. No trend, and selling counts
    -- the usual price (from the exact looks) instead.
    local roughNow = B[n] and pool.exact.len > 0 or false
    if roughNow then trendBase = nil end
    local low, high, highAll, countN = nil, nil, nil, 0
    for i = 1, n do
        if i % STEP_LOOKS == 0 then ns.Data.Step() end
        local p = P[i]
        if not over[i] and not under[i] then
            low = (not low or p < low) and p or low
            high = (not high or p > high) and p or high
        end
        highAll = (not highAll or p > highAll) and p or highAll
        local x = N[i]
        if type(x) == "number" and x > 0 then countN = countN + 1 end
    end
    local nowN = (type(eN) == "number" and eN > 0) and eN or nil
    local overNow, underNow, prev = over[n] or false, under[n] or false, n > 1 and P[n - 1] or nil
    spares[#spares + 1] = sc
    return {
        -- base / medN / keepExact: the yardstick the looks were marked with (the price graph marks the same way).
        base = base, medN = medN, keepExact = keepExact, countN = countN,
        p = eP, t = eT, n = eN, a = eA, looks = n, usual = usual, usualBefore = usualBefore,
        -- usualT: the newest look behind the usual price (its age when it stands
        -- in for the latest look); *Stale: no kept day within USUAL_DAYS, so it
        -- comes from older days.
        usualT = usualT, usualStale = usualStale, usualBeforeT = usualBeforeT, usualBeforeStale = usualBeforeStale,
        trendBase = trendBase,
        low = low, high = high, highAll = highAll, over = overCount, overNow = overNow, underNow = underNow,
        roughNow = roughNow,
        few = n < OUTLIER_LOOKS,
        prev = prev,
        trend = (trendBase and trendBase > 0) and (eP - trendBase) / trendBase or nil,
        -- avgN: the usual units listed (median of the earlier days).
        avgN = usualN, supplyTrend = (usualN and usualN > 0 and nowN) and (nowN - usualN) / usualN or nil,
    }
end

-- One item's looks, the latest included, as tables with the overpriced ones
-- marked (pt.over): { t, p, n, a, b } oldest first. New tables each call
-- (the Market window's "Every look" rows); nil without an entry.
function Market.Points(id)
    local e = ns.Prices.Entry(id)
    if not e then return nil end
    local points = ns.Prices.Looks(e)
    for _, x in ipairs(points) do x.c, x.b = nil, x.b and true or nil end
    points[#points + 1] = { t = e.t, p = e.p, n = e.n, a = e.a, b = e.b and true or nil }
    Market.MarkOverpriced(points)
    return points
end

-- The price to reckon with when selling: the lowest at your last look,
-- unless that look is overpriced, then the usual price. Returns price, stats,
-- and true when the usual price stood in.
-- In a falling market the usual price stands in at the recent level when
-- that is lower (Market.Lag, as Deals and the desk; D-2271): a two-week
-- median would value what you sell at a price the market has left.
function Market.FairPrice(id)
    local s = Market.Stats(id)
    if not s then return nil, nil end
    if (s.overNow or s.underNow or s.roughNow) and s.usual then
        local lag = Market.Lag(id, s)
        local recent = lag and lag.recent
        if recent and recent < s.usual then return recent, s, true end
        return s.usual, s, true
    end
    return s.p, s, false
end

-- What one unit sells for on the AH after the cut, at price p: not rounded.
-- The cut is taken from a whole auction's price, so a per-unit figure is
-- multiplied by the count first and rounded once (Market.NetTotal): floored
-- per unit, 20 units at 2c netted 20c instead of 38c and 1c a unit nothing.
function Market.Net(p) return p and p * (1 - Market.CUT) or nil end

-- What one auction (or one sale) of `total` copper brings after the cut, in
-- whole copper. Floored: never more than the seller is paid.
-- [VERIFY] the game's own rounding of the cut on Forever.
function Market.NetTotal(total) return total and math.floor(total * (1 - Market.CUT) + 1e-6) or nil end

---------------------------------------------------------------------------
-- Your sales (Economy's auction log, every character)
---------------------------------------------------------------------------
-- An item's name from a link (or a plain name): a link read without its name
-- (a cold item cache) is named by the game (ns.LinkItemName), nil while that is unknown too.
local function ShortName(link)
    if type(link) ~= "string" then return nil end
    if not link:find("|h[", 1, true) then return link end
    return ns.LinkItemName(link)
end

local function LinkID(link) return type(link) == "string" and tonumber(link:match("item:(%d+)")) or nil end

-- Ended auctions before your sell rate counts. 2 of 2 sold is not "100%":
-- its 95% interval is 34-100%. From 5 the estimate (smoothed, below) is a
-- usable guide.
local SELL_MIN_ENDED = 5
local STALE_PRICE = 7 * 86400  -- a price older than this is marked stale
Market.STALE_PRICE = STALE_PRICE
local HARD_RATE = 0.5          -- under this (with 2+ failures): "hard to sell"
local HALF_LIFE_DAYS = 14      -- markets change: an auction counts half as much every 14 days
local RECENT_DAYS = 30
local FAST_RATE = 0.75         -- at or over this: "sells well" / "moves fast"
Market.SELL_MIN_ENDED, Market.HARD_RATE, Market.HALF_LIFE_DAYS, Market.RECENT_DAYS = SELL_MIN_ENDED, HARD_RATE, HALF_LIFE_DAYS, RECENT_DAYS
Market.FAST_RATE = FAST_RATE

-- A sell rate as a whole percent that stays on the side of the verdict it is
-- shown with: 0.745 is "74%" next to "moves" (rounded, 75% would read as
-- "sells well"), 0.495 is "49%" next to "hard to sell".
function Market.RatePct(rate)
    if not rate then return nil end
    local pct = math.floor(rate * 100 + 0.5)
    if rate < FAST_RATE then pct = math.min(pct, FAST_RATE * 100 - 1) end
    if rate < HARD_RATE then pct = math.min(pct, HARD_RATE * 100 - 1) end
    if rate >= HARD_RATE then pct = math.max(pct, HARD_RATE * 100) end
    return pct
end

local function NewSales()
    return { sold = 0, units = 0, pricedUnits = 0, received = 0, proceeds = 0, listed = 0, overdue = 0, expired = 0, cancelled = 0, failed = 0, depositLost = 0,
        wSold = 0, wEnded = 0, wEnded2 = 0, recentSold = 0, recentEnded = 0, sellTimes = {} }
end

-- A commodity sold in parts (Economy.SettleListing) is one posting kept as
-- several rows, each with `of` (the posting). The posting is one trial of
-- the sell rate, sold when any part sold: four part-sale letters of one
-- posting are not four sold auctions.
local function PostingKey(a) return a.of end

local function AddTrial(out, sold, closed)
    local days = math.max(0, (time() - (closed or time())) / 86400)
    local w = 0.5 ^ (days / HALF_LIFE_DAYS)
    out.wEnded, out.wEnded2 = out.wEnded + w, out.wEnded2 + w * w
    if sold then out.wSold = out.wSold + w end
    if days <= RECENT_DAYS then
        out.recentEnded = out.recentEnded + 1
        if sold then out.recentSold = out.recentSold + 1 end
    end
end

local function AddSale(out, a)
    -- One listing is one auction (Economy splits multi-stack posts); older
    -- data may still carry stacks with count = all of them.
    local units = a.count or 1
    local key = PostingKey(a)
    if key and (a.status == "sold" or a.status == "expired") then
        out.postings = out.postings or {}
        local g = out.postings[key] or {}
        out.postings[key] = g
        if a.status == "sold" then g.sold = true else g.expired = true end
        local ct = a.closedAt or a.ended or a.t
        if ct then g.closed = math.max(g.closed or 0, ct) end
        -- Time to sell: one per posting (its first part sold), as one trial.
        if a.status == "sold" and a.closedAt and a.t then
            g.sellTime = math.min(g.sellTime or math.huge, a.closedAt - a.t)
        end
    end
    -- A cancelled auction is your choice (often to undercut), not the market
    -- saying no: it is not a trial of the sell rate (its deposit is still lost).
    if not key and (a.status == "sold" or a.status == "expired") then
        AddTrial(out, a.status == "sold", a.closedAt or a.ended or a.t)
    end
    if a.status == "sold" then
        if not key then out.sold = out.sold + 1 end
        out.units = out.units + (a.count or 1)
        out.received = out.received + (a.received or 0)
        -- The sale letter pays your deposit back with the sale: your own money,
        -- not what the item sold for. The price per unit counts only sales
        -- whose payment is known (an unknown payment is not 0c).
        if a.received then
            out.proceeds = out.proceeds + (a.received - (a.deposit or 0))
            out.pricedUnits = out.pricedUnits + (a.count or 1)
        end
        out.last = math.max(out.last or 0, a.closedAt or a.ended or a.t or 0)
        -- Time to sell: only when the letter told when it sold.
        if not key and a.closedAt and a.t then out.sellTimes[#out.sellTimes + 1] = a.closedAt - a.t end
    elseif a.status == "listed" then
        -- Past its end with no letter yet: it has ended (sold, expired or not
        -- known), so not "listed now". With no known length it may still be up.
        local hours = ns.Economy and ns.Economy.DurationHours and ns.Economy.DurationHours(a.duration)
        if hours and a.t and time() > a.t + hours * 3600 then
            out.overdue = out.overdue + units
        else
            out.listed = out.listed + units
        end
    elseif a.status == "expired" or a.status == "cancelled" then
        if not (key and a.status == "expired") then
            out[a.status] = out[a.status] + 1
            out.failed = out.failed + 1
        end
        out.depositLost = out.depositLost + (a.deposit or 0)
        out.lastFailed = math.max(out.lastFailed or 0, a.closedAt or a.ended or a.t or 0)
    end
end

-- The sell rate: the share sold weighted to recent auctions (wSold / wEnded),
-- smoothed by Laplace's rule of succession over the effective number of
-- auctions behind that share, (nEff x share + 1) / (nEff + 2). Small samples
-- pull toward one half instead of reading 2 of 2 as certain or 0 of 2 as
-- never. nEff = wEnded^2 / sum(w^2) (Kish): auctions of one age count in
-- full (50 expired long ago is still "doesn't sell", not a coin flip), but
-- one recent auction among old ones is one auction: it sets the share, so
-- it must not borrow the old ones' confidence (one sale yesterday after ten
-- old failures is not "92%, sells well").
local function EffectiveN(wEnded, wEnded2)
    return (wEnded2 or 0) > 0 and wEnded * wEnded / wEnded2 or 0
end

local function Smoothed(wSold, wEnded, nEff)
    nEff = nEff or wEnded
    local share = wEnded > 0 and wSold / wEnded or 0
    return (nEff * share + 1) / (nEff + 2)
end
Market.SmoothedRate, Market.EffectiveN = Smoothed, EffectiveN

-- Enough evidence for a rate: SELL_MIN_ENDED auctions, still about that many
-- once their ages are weighed (rounded: five auctions over a few days weigh
-- 4.99, not five; one recent among ten old ones weighs about one).
local function RateKnown(ended, nEff)
    return ended >= SELL_MIN_ENDED and nEff >= SELL_MIN_ENDED - 0.5
end

-- Sell rate and verdict from what you counted.
local function FinishSales(out)
    -- Postings sold in parts: one trial each.
    for _, g in pairs(out.postings or {}) do
        if g.sold then
            out.sold = out.sold + 1
        else
            out.expired, out.failed = out.expired + 1, out.failed + 1
        end
        AddTrial(out, g.sold, g.closed)
        if g.sold and g.sellTime and g.sellTime < math.huge then out.sellTimes[#out.sellTimes + 1] = g.sellTime end
    end
    out.postings = nil
    out.unsold = out.expired                    -- expired only: the market's no
    out.expired = out.expired + out.cancelled   -- older callers: every auction that did not sell
    -- After the cut, without the refunded deposit; nil when no sale's payment is known.
    out.perUnit = out.pricedUnits > 0 and out.proceeds / out.pricedUnits or nil
    -- Trials of the sell rate: sold or expired (a cancel is not one).
    out.ended = out.sold + out.unsold
    -- Weighted to recent auctions: what sold last month says more than last year.
    out.rawRate = out.ended > 0 and out.sold / out.ended or nil
    out.nEff = EffectiveN(out.wEnded, out.wEnded2)
    out.rate = RateKnown(out.ended, out.nEff) and Smoothed(out.wSold, out.wEnded, out.nEff) or nil
    -- Enough auctions, but of such different ages that too few weigh on the share.
    out.rateOld = out.rate == nil and out.ended >= SELL_MIN_ENDED or nil
    -- Hard to sell: recent failures, not last year's.
    out.hard = out.rate ~= nil and out.rate < HARD_RATE and (out.recentEnded - out.recentSold) >= 2
    -- Median time from posting to sale (seconds), when known.
    table.sort(out.sellTimes)
    out.sellTime = #out.sellTimes > 0 and out.sellTimes[math.floor((#out.sellTimes + 1) / 2)] or nil
    return out
end

-- Source "economy.auctions" (stamp: Economy.AuctionStamp). Declared here, before
-- MarketUI (it loads before Economy.lua): this watcher must run before the
-- window's, so a redraw after an auction change already sees the new version.
local auctionStamp
ns.Data.Source("economy.auctions", { sig = function()
    -- Writes without Economy.Changed: the log's length still shows.
    local n = 0
    for _, c in pairs(ns.DB().economy or {}) do n = n + (type(c) == "table" and type(c.auctions) == "table" and #c.auctions or 0) end
    return n
end })
ns.Data.Watch("economy", function()
    local stamp = ns.Economy and ns.Economy.AuctionStamp() or 0
    if stamp ~= auctionStamp then
        auctionStamp = stamp
        ns.Data.Changed("economy.auctions")
    end
end)

-- Your auctions of one item, every character (Economy's auction log, closed
-- by the auction letters): { sold, units, received, perUnit, listed,
-- expired (expired + cancelled), cancelled, failed, depositLost, ended,
-- rate (sold / ended, each auction weighted 0.5 per 14 days of age; nil
-- under 2 ended), rawRate, recentSold / recentEnded (last 30 days), hard,
-- last (sold), lastFailed }.
-- The planner asks for many items in one go: the auction log is indexed by
-- item ID and name, kept until the economy data changes.
local function SalesIndex()
    return ns.Data.Memo("market:sales", ns.Data.Key("economy.auctions"), Market.BuildSalesIndex)
end

function Market.SalesIndex() return SalesIndex() end

function Market.BuildSalesIndex()
    local salesIndex = { byID = {}, byName = {} }
    for _, c in pairs(ns.DB().economy or {}) do
        for _, a in ipairs(c.auctions or {}) do
            local aid, name = LinkID(a.name), ShortName(a.name)
            local list
            if aid then
                list = salesIndex.byID[aid] or {}
                salesIndex.byID[aid] = list
            elseif name then
                list = salesIndex.byName[name] or {}
                salesIndex.byName[name] = list
            end
            if list then list[#list + 1] = a end
        end
    end
    return salesIndex
end

-- For writes that bypass Economy (tests): rebuilt on the next read.
function Market.InvalidateSales() ns.Data.Forget("market:sales") end

function Market.MySales(id)
    local index = SalesIndex()
    local out = NewSales()
    for _, a in ipairs(index.byID[id] or {}) do AddSale(out, a) end
    local name = Market.ItemInfo(id)
    for _, a in ipairs(name and index.byName[name] or {}) do AddSale(out, a) end
    return FinishSales(out)
end

-- Your sales of one item (every character): { { t = when it sold, units } },
-- oldest first. The price graph's "you sold" bars.
function Market.SoldList(id)
    local index = SalesIndex()
    local out = {}
    local name = Market.ItemInfo(id)
    for _, list in ipairs({ index.byID[id] or {}, name and index.byName[name] or {} }) do
        for _, a in ipairs(list) do
            if a.status == "sold" then out[#out + 1] = { t = a.closedAt or a.ended or a.t or 0, units = a.count or 1 } end
        end
    end
    table.sort(out, function(a, b) return a.t < b.t end)
    return out
end

-- Every item you ever put up, worst sellers first: { id, name, sales }.
function Market.SellThroughList()
    local by = {}
    -- Each auction reads its item: a pause point every 16 in a background build (the warm-up).
    local Step, walked = ns.Data.Step, 0
    -- Records with only a name join the item whose name it is (as MySales
    -- counts them): one item, one tally everywhere.
    local idOfName = {}
    for _, c in pairs(ns.DB().economy or {}) do
        for _, a in ipairs(c.auctions or {}) do
            walked = walked + 1
            if walked % 16 == 0 then Step() end
            local id = LinkID(a.name)
            local n = ShortName(a.name)
            if id and n and not idOfName[n] then
                idOfName[n] = id
                local own = Market.ItemInfo(id)
                if own then idOfName[own] = idOfName[own] or id end
            end
        end
    end
    for _, c in pairs(ns.DB().economy or {}) do
        for _, a in ipairs(c.auctions or {}) do
            walked = walked + 1
            if walked % 16 == 0 then Step() end
            local n = ShortName(a.name)
            local key = LinkID(a.name) or (n and idOfName[n]) or n
            if key then
                by[key] = by[key] or { id = type(key) == "number" and key or nil, name = ShortName(a.name), sales = NewSales() }
                AddSale(by[key].sales, a)
            end
        end
    end
    local out = {}
    for _, e in pairs(by) do
        walked = walked + 1
        if walked % 16 == 0 then Step() end
        FinishSales(e.sales)
        if e.id then e.name = Market.ItemInfo(e.id) end
        out[#out + 1] = e
    end
    table.sort(out, function(a, b)
        local ra, rb = a.sales.rate or 2, b.sales.rate or 2
        if ra ~= rb then return ra < rb end
        if a.sales.failed ~= b.sales.failed then return a.sales.failed > b.sales.failed end
        return (a.name or "") < (b.name or "")
    end)
    return out
end

-- How many of an item go in one stack (1 when the game does not say).
local function MaxStack(id)
    local fn = (C_Item and C_Item.GetItemInfo) or GetItemInfo
    local n = type(fn) == "function" and select(8, S.CallMulti(8, fn, id)) or nil
    return type(n) == "number" and n >= 1 and math.floor(n) or 1
end

-- What one unit really brings when you sell it — the one rule the Market
-- window, the profession planner and fishing all use:
--   soulbound or grey: a vendor only;
--   else the Auction House after the cut (your last look, or Auctionator
--   when newer) times the share of your own auctions of it that sold (once
--   SELL_MIN_ENDED have ended), against the vendor: the better wins. An item
--   that keeps expiring drops to the vendor by itself.
-- Returns copper per unit (not rounded; 0 unknown), how ("ah" / "vendor" / nil) and info:
-- { p, t, src, net, expected, vendor, rate, sales, unseen (could go to the
-- AH but never seen there), hard (your auctions of it mostly fail), bound,
-- over (your last look was overpriced: p is the usual price instead) }.
-- opts.grey: grey items get their Auction House price too (Sell junk weighs
-- a grey the same way: one that sells well there is kept).
-- opts.units: how many go up in one listing (default a full stack).
-- opts.price / priceT / priceSrc, opts.noAH: see Market.ProfitSaleValue.
function Market.SaleValue(id, opts)
    local _, _, quality, sell, bind = Market.ItemInfo(id)
    local d = DATA().items[id]
    local vendor = (type(sell) == "number" and sell > 0 and sell) or (d and d.sell) or 0
    local info = { vendor = vendor, bound = bind == 1 }
    if bind == 1 or (quality == 0 and not (opts and opts.grey)) then return vendor, vendor > 0 and "vendor" or nil, info end
    -- opts.price: the profit rule's price stands in for your last look
    -- (priceT / priceSrc with it); opts.noAH: the rule found none.
    local p, t, src
    if opts and opts.price then p, t, src = opts.price, opts.priceT, opts.priceSrc or "seen"
    elseif not (opts and opts.noAH) then p, t, src = ns.Prices.Get(id) end
    local sales = Market.MySales(id)
    info.sales, info.rate, info.hard = sales, sales.rate, sales.hard
    if not p then
        info.unseen = true
        return vendor, vendor > 0 and "vendor" or nil, info
    end
    if src == "seen" and not (opts and opts.price) then
        local fair, s, over = Market.FairPrice(id)
        -- The usual price stands in: it is as old as the looks it comes from,
        -- not as new as the odd look it replaces.
        if over then p, t, info.over = fair, s.usualT or t, true end
        info.few = s and s.few or nil
    end
    info.p, info.t, info.src, info.net = p, t, src, Market.Net(p)
    -- An old price, or one of unknown age, is never shown as today's.
    info.stale = (not t or (time() - t) > STALE_PRICE) or nil
    -- Posting once, with your sell rate r: r * net + (1 - r) * (what an unsold
    -- one is still worth: the vendor price, less the deposit you lost). The
    -- unsold item comes back, so it is not worth 0; the deposit is gone either
    -- way, so that outcome can be below 0 (a deposit over the vendor price).
    -- Without a known rate the AH value is what it brings IF it sells
    -- (info.rateUnknown says so).
    -- Per unit and not rounded (the deposit's share too): callers multiply by
    -- the units and round the total once, as the desk does for a whole stack.
    -- The deposit's floor is per listing: a unit carries its share of the
    -- listing it would go up in (opts.units, else a full stack; never more
    -- than a stack), as Sell junk counts it.
    local r = sales.rate
    if r then
        local stack = MaxStack(id)
        local units = math.min(math.max(1, math.floor(opts and opts.units or stack)), stack)
        local dep = ns.AuctionDesk and ns.AuctionDesk.DepositUnit and ns.AuctionDesk.DepositUnit(id, units) or 0
        info.deposit = dep
        info.expected = r * info.net + (1 - r) * (vendor - (dep or 0))
    else
        info.expected, info.rateUnknown = info.net, true
    end
    if info.expected > vendor and info.expected > 0 then return info.expected, "ah", info end
    return vendor, vendor > 0 and "vendor" or nil, info
end

-- What Market.SaleValue counted, in words (how, info as it returned them):
-- the one label every window uses, so the number can be checked from it.
function Market.SaleValueText(how, info)
    if how == "vendor" then return "the vendor price" end
    if how ~= "ah" or not info then return "no price" end
    local Money = ns.Professions and ns.Professions.Money or tostring
    if info.rateUnknown then
        if info.sales and info.sales.rateOld then
            return "the Auction House after the cut, if it sells (your auctions of it are too old to know your sell rate now)"
        end
        return "the Auction House after the cut, if it sells (too few of your auctions ended to know your sell rate)"
    end
    return string.format("%s each if it sells on the Auction House (after the cut), %d%% sell rate; the unsold share at the "
        .. "vendor price less %s deposit", Money(info.net), Market.RatePct(info.rate) or 0, Money(info.deposit or 0))
end

-- "sold 3 of 5 (60%)", "2 expired, none sold", or nil without ended auctions.
function Market.SellRateText(sales)
    if not sales or sales.ended == 0 then return nil end
    -- The same trials as "sold X of Y": expired auctions (a cancel is your choice, said apart).
    if sales.sold == 0 then
        local n = sales.unsold or sales.ended
        return n .. " expired, none sold" .. ((sales.cancelled or 0) > 0 and (", " .. sales.cancelled .. " cancelled") or "")
    end
    return string.format("sold %d of %s (%d%%)", sales.sold, ns.Plural(sales.ended, "auction"), math.floor(sales.sold / sales.ended * 100 + 0.5))
end

local function DaysAgo(t)
    if not t then return nil end
    local d = math.floor((time() - t) / 86400)
    return d <= 0 and "today" or (d == 1 and "yesterday" or (d .. " days ago"))
end
Market.DaysAgo = DaysAgo

-- Likelihood to sell, for tooltips: the weighted rate as a word and %,
-- plus how fresh the evidence is. nil without ended auctions.
-- Returns line, detail line, r, g, b.
function Market.SellChanceLines(sales)
    if not sales or sales.ended == 0 then return nil end
    -- The word from the rate itself (as Movement decides), the % kept on its side.
    local pct = Market.RatePct(sales.rate)
    local word, r, g, b
    if not pct then
        word, r, g, b = sales.rateOld and "too few recent auctions to tell" or "too few auctions to tell", 0.62, 0.62, 0.62
    elseif sales.hard then word, r, g, b = "hard to sell", 1, 0.31, 0.31
    elseif sales.rate >= FAST_RATE then word, r, g, b = "sells well", 0.25, 1, 0.25
    else word, r, g, b = "sells sometimes", 1, 0.82, 0 end
    local line = (pct and (pct .. "% likely to sell — ") or "") .. word
    local parts = { string.format("%d of %d sold", sales.sold, sales.ended) }
    if sales.recentEnded > 0 and sales.recentEnded < sales.ended then
        parts[#parts + 1] = string.format("last %d days: %d of %d", RECENT_DAYS, sales.recentSold, sales.recentEnded)
    elseif sales.recentEnded == 0 then
        parts[#parts + 1] = "none in the last " .. RECENT_DAYS .. " days: may be out of date"
    end
    if sales.last then parts[#parts + 1] = "last sold " .. DaysAgo(sales.last) end
    if sales.lastFailed then parts[#parts + 1] = "last unsold " .. DaysAgo(sales.lastFailed) end
    return line, table.concat(parts, "  ·  "), r, g, b
end

---------------------------------------------------------------------------
-- Movement: does it sell, or is posting it a waste of time?
---------------------------------------------------------------------------
-- Two kinds of evidence, both your own:
--   you:    your auctions of it (sell rate, never sold, time to sell);
--   market: your looks at it: the drop in units listed between two looks
--           (sold, cancelled or expired, less what was newly posted: neither
--           a lower nor an upper bound on sales), per day, against the units
--           listed. "Doesn't sell" from the market alone needs the listings to
--           stand still: the same units at the same price for days (new posts
--           hide sales, so a flat count is not proof).
-- Your auctions decide when SELL_MIN_ENDED have ended recently enough to
-- give a rate (Market.MySales); else the market (under
-- HARD_RATE is "slow", as the tooltip calls it "hard to sell": one scale).
local MOVE = {
    fast = { label = "moves fast", r = 0.25, g = 1, b = 0.25, hex = "|cff40ff40" },
    moves = { label = "moves", r = 0.6, g = 0.9, b = 0.35, hex = "|cff99e659" },
    slow = { label = "slow", r = 1, g = 0.82, b = 0, hex = "|cffffd100" },
    dead = { label = "doesn't sell", r = 1, g = 0.31, b = 0.31, hex = "|cffff4f4f" },
    unknown = { label = "not enough data", r = 0.62, g = 0.62, b = 0.62, hex = "|cff9e9e9e" },
}
Market.MOVE = MOVE
local MOVE_MIN_SPAN = 12 * 3600     -- market evidence needs looks spanning this
local MOVE_DEAD_SPAN = 2 * 86400    -- nothing leaving for this long = doesn't sell
local MOVE_FAST, MOVE_SLOW = 0.3, 0.1   -- share of the listed units leaving per day
local PAIR_MIN, PAIR_MAX = 1800, 3 * 86400
-- "Moves" or "moves fast" from the market needs this many units gone: one
-- unit gone in 12 h may be one cancel (a drop is not a sale), and a rate
-- from one event says almost nothing. Fewer can still say "slow" (few gone
-- of many listed).
local MOVE_MIN_GONE = 3
Market.MOVE_MIN_GONE = MOVE_MIN_GONE

-- The market verdict from turnover, units gone and stuck (both paths).
local function MarketKey(turnover, gone, stuck)
    if stuck then return "dead" end
    if not turnover then return "unknown" end
    if turnover >= MOVE_SLOW and (gone or 0) < MOVE_MIN_GONE then return "unknown" end
    if turnover >= MOVE_FAST then return "fast" end
    if turnover >= MOVE_SLOW then return "moves" end
    return "slow"
end

-- The market's evidence is recent or it says nothing about now: only looks
-- from the last MOVE_WINDOW count (a burst of sales weeks ago must not veto a
-- recent stretch where nothing left, nor old stillness stand for today), and
-- when the newest look in a pair is older than STALE_PRICE the verdict is
-- unknown. asOf (the newest look used) says how old the evidence is.
local MOVE_WINDOW = 14 * 86400
Market.MOVE_WINDOW = MOVE_WINDOW

-- Units leaving the AH from your looks: { gonePerDay, avgListed, turnover
-- (share of supply leaving per day), lasts (days the supply lasts), span
-- (seconds covered), pairs, stuck (nothing left over span), asOf } or nil.
function Market.MarketMovement(id)
    local now = time()
    local pts = {}
    for _, pt in ipairs(ns.Prices.History(id, "looks")) do
        if pt.t >= now - MOVE_WINDOW then pts[#pts + 1] = pt end
    end
    local asOf
    local gone, span, pairs, listed, nListed, moved, lastUsed = 0, 0, 0, 0, 0, false, nil
    -- Any change between two looks in reach is movement, however close they are.
    for i = 2, #pts do
        local a, b = pts[i - 1], pts[i]
        if b.t - a.t <= PAIR_MAX and type(a.n) == "number" and type(b.n) == "number" and (a.n ~= b.n or a.p ~= b.p) then moved = true end
    end
    -- Pairs: each look with the first look at least PAIR_MIN later (then on
    -- from that one), so looks every 15 minutes still pair up.
    local i = 1
    while i < #pts do
        local j = i + 1
        while j <= #pts and pts[j].t - pts[i].t < PAIR_MIN do j = j + 1 end
        if j > #pts then break end
        local a, b = pts[i], pts[j]
        local dt = b.t - a.t
        if dt <= PAIR_MAX and type(a.n) == "number" and type(b.n) == "number" then
            gone = gone + math.max(0, a.n - b.n)
            span, pairs = span + dt, pairs + 1
            -- Listed: from the same looks as what left (each look once), as the
            -- daily path does: looks in no pair (weeks old) are not this rate's supply.
            if a.n > 0 and lastUsed ~= i then listed, nListed = listed + a.n, nListed + 1 end
            if b.n > 0 then listed, nListed = listed + b.n, nListed + 1 end
            lastUsed = j
            asOf = math.max(asOf or b.t, b.t)
        end
        i = j
    end
    -- Too few close looks: the daily summary (one point per day, consecutive days).
    -- Movement seen between looks still counts: a day keeps only its most units.
    local daily = span < MOVE_MIN_SPAN
    local seen = span   -- time the "nothing moved" verdict rests on
    if daily then
        local days = {}
        local fromDay = ns.Prices.DayKey(now - MOVE_WINDOW)
        for _, x in ipairs(ns.Prices.History(id, "days")) do
            if x.day >= fromDay then days[#days + 1] = x end
        end
        asOf = nil
        -- When each day's count was seen (the look with the day's most units)
        -- and its first and last look: a pair of days is the real time
        -- between them (23:50 and 00:10 are 20 minutes, not a day). A day
        -- known only from the daily summary has no time: its pairs count a
        -- day for the rate but never for "doesn't sell".
        local at = {}
        for _, pt in ipairs(pts) do
            local d = ns.Prices.DayKey(pt.t)
            local x = at[d]
            if not x then x = { first = pt.t, last = pt.t } at[d] = x end
            x.first, x.last = math.min(x.first, pt.t), math.max(x.last, pt.t)
            if type(pt.n) == "number" and (not x.n or pt.n > x.n) then x.n, x.t = pt.n, pt.t end
        end
        gone, span, pairs, listed, nListed = 0, 0, 0, 0, 0
        local used, untimed, firstT, lastT = {}, false, nil, nil
        for k = 2, #days do
            local a, b = days[k - 1], days[k]
            -- A day whose looks never said how many were listed is skipped, not 0.
            if b.day - a.day == 1 and type(a.n) == "number" and type(b.n) == "number" then
                local ta, tb = at[a.day], at[b.day]
                local dt = 86400
                if ta and tb and ta.t and tb.t then
                    dt = math.min(PAIR_MAX, math.max(0, tb.t - ta.t))
                    firstT = math.min(firstT or ta.first, ta.first)
                    lastT = math.max(lastT or tb.last, tb.last)
                    asOf = math.max(asOf or tb.last, tb.last)
                else
                    untimed = true
                    asOf = math.max(asOf or b.t, b.t)
                end
                gone = gone + math.max(0, a.n - b.n)
                span, pairs = span + dt, pairs + 1
                if a.n ~= b.n or a.p ~= b.p then moved = true end
                used[k - 1], used[k] = true, true
            end
        end
        seen = (not untimed and firstT and lastT) and (lastT - firstT) or 0
        -- Listed: from the same days as what left.
        for k in next, used do
            if days[k].n > 0 then listed, nListed = listed + days[k].n, nListed + 1 end
        end
    end
    if pairs == 0 or span < MOVE_MIN_SPAN then return nil end
    if not asOf or now - asOf > STALE_PRICE then return nil end
    local out = { span = span, pairs = pairs, gone = gone, gonePerDay = gone / (span / 86400), avgListed = nListed > 0 and listed / nListed or nil,
        asOf = asOf }
    -- Nothing says how many were listed: the turnover is unknown, not 0.
    out.turnover = out.avgListed and out.gonePerDay / out.avgListed or nil
    out.lasts = (out.avgListed and out.gonePerDay > 0) and out.avgListed / out.gonePerDay or nil
    out.stuck = not moved and seen >= MOVE_DEAD_SPAN
    if out.stuck then out.span = seen end
    return out
end

-- The verdict: { key ("fast" / "moves" / "slow" / "dead" / "unknown"),
-- label, r, g, b, hex, source ("you" / "market" / nil), sales, market }.
function Market.Movement(id)
    local sales = Market.MySales(id)
    local market = Market.MarketMovement(id)
    local key, source
    -- Your auctions decide while they give a rate and some ended lately; all
    -- of them older than RECENT_DAYS leave it to the market when your looks
    -- say something now (five auctions from last year do not outvote this
    -- week's AH), and still decide when nothing newer exists.
    if sales.rate and (sales.recentEnded > 0 or not market) then
        source = "you"
        if sales.sold == 0 then key = "dead"
        elseif (sales.rate or 0) >= FAST_RATE then key = "fast"
        elseif (sales.rate or 0) >= HARD_RATE then key = "moves"
        else key = "slow" end
    elseif market then
        source = "market"
        key = MarketKey(market.turnover, market.gone, market.stuck)
    else
        key = "unknown"
    end
    local m = MOVE[key]
    return { key = key, label = m.label, r = m.r, g = m.g, b = m.b, hex = m.hex, source = source, sales = sales, market = market }
end

-- Shared { key, hex, label } per verdict: what a list keeps of a movement.
local MOVE_BRIEF = {}
for key, m in pairs(MOVE) do MOVE_BRIEF[key] = { key = key, hex = m.hex, label = m.label } end
Market.MOVE_BRIEF = MOVE_BRIEF

-- Your sell rate, the way AddSale / FinishSales count it, without the tables:
-- returns auctions ended, auctions sold, weighted rate (nil under
-- SELL_MIN_ENDED effective auctions: RateKnown), units sold and auctions
-- ended in the last RECENT_DAYS, and when the first of those units was posted.
local NO_SALES = {}
local function SaleTally(byID, byName, now)
    local sold, failed, wSold, wEnded, wEnded2, recentUnits, recentEnded = 0, 0, 0, 0, 0, 0, 0
    local recentSince
    local postings
    for pass = 1, 2 do
        local list
        if pass == 1 then list = byID else list = byName end
        for _, a in ipairs(list or NO_SALES) do
            local status = a.status
            -- Units you sold lately (every part of a posting): what you have shown sells.
            if status == "sold" and now - (a.closedAt or a.ended or a.t or now) <= RECENT_DAYS * 86400 then
                recentUnits = recentUnits + (a.count or 1)
                -- Since when you were selling them (the earliest such post).
                local from = a.t or a.closedAt or a.ended or now
                recentSince = math.min(recentSince or from, from)
            end
            if status == "sold" or status == "expired" then
                local key = PostingKey(a)
                if key then
                    -- One posting sold in parts: one trial (as AddSale).
                    postings = postings or {}
                    local g = postings[key] or {}
                    postings[key] = g
                    if status == "sold" then g.sold = true end
                    local ct = a.closedAt or a.ended or a.t
                    if ct then g.closed = math.max(g.closed or 0, ct) end
                else
                    local days = math.max(0, (now - (a.closedAt or a.ended or a.t or now)) / 86400)
                    local w = 0.5 ^ (days / HALF_LIFE_DAYS)
                    wEnded, wEnded2 = wEnded + w, wEnded2 + w * w
                    if days <= RECENT_DAYS then recentEnded = recentEnded + 1 end
                    if status == "sold" then wSold = wSold + w sold = sold + 1 else failed = failed + 1 end
                end
            end
        end
    end
    for _, g in pairs(postings or NO_SALES) do
        local days = math.max(0, (now - (g.closed or now)) / 86400)
        local w = 0.5 ^ (days / HALF_LIFE_DAYS)
        wEnded, wEnded2 = wEnded + w, wEnded2 + w * w
        if days <= RECENT_DAYS then recentEnded = recentEnded + 1 end
        if g.sold then wSold = wSold + w sold = sold + 1 else failed = failed + 1 end
    end
    local ended = sold + failed
    local nEff = EffectiveN(wEnded, wEnded2)
    return ended, sold, RateKnown(ended, nEff) and Smoothed(wSold, wEnded, nEff) or nil, recentUnits, recentEnded, recentSince
end

local dayList, dayN, dayP, dayT, dayTN, dayFirst, dayLast = {}, {}, {}, {}, {}, {}, {}

-- Auctions ended, sold and the weighted sell rate of one item (the numbers of
-- Market.MySales without its tables); `index` as for MoveKey.
function Market.SaleCounts(id, index)
    index = index or SalesIndex()
    local byName
    if next(index.byName) then
        local name = Market.ItemInfo(id)
        byName = name and index.byName[name] or nil
    end
    return SaleTally(index.byID[id], byName, time())
end

-- Market.MarketMovement's turnover / stuck from the looks as columns:
-- returns turnover (nil: no evidence at all), stuck, units gone. Same pairs,
-- same daily fallback, no tables per look or per day. It never pauses
-- (no Data.Step), so one set of columns serves every call.
local turnoverCols = { t = {}, p = {}, n = {}, a = {}, b = {} }
local function MarketTurnover(e)
    local c = ns.Prices.LookColumns(e, turnoverCols)
    local T, N, P = c.t, c.n, c.p
    local n = c.count + 1
    T[n], N[n], P[n] = e.t, e.n, e.p
    -- The recent looks only (MOVE_WINDOW), as Market.MarketMovement: the
    -- columns from the first recent look on.
    local now = time()
    local first = 1
    while first <= n and T[first] < now - MOVE_WINDOW do first = first + 1 end
    if first > 1 then
        local k = 0
        for i = first, n do
            k = k + 1
            T[k], N[k], P[k] = T[i], N[i], P[i]
        end
        n = k
    end
    local asOf
    local gone, span, pairsN, moved = 0, 0, 0, false
    local listed, nListed, lastUsed = 0, 0, nil
    for i = 2, n do
        if T[i] - T[i - 1] <= PAIR_MAX and type(N[i - 1]) == "number" and type(N[i]) == "number"
            and (N[i - 1] ~= N[i] or P[i - 1] ~= P[i]) then moved = true end
    end
    local i = 1
    while i < n do
        local j = i + 1
        while j <= n and T[j] - T[i] < PAIR_MIN do j = j + 1 end
        if j > n then break end
        if T[j] - T[i] <= PAIR_MAX and type(N[i]) == "number" and type(N[j]) == "number" then
            gone = gone + math.max(0, N[i] - N[j])
            span, pairsN = span + (T[j] - T[i]), pairsN + 1
            -- Listed: the looks of the counted pairs only, each once.
            if N[i] > 0 and lastUsed ~= i then listed, nListed = listed + N[i], nListed + 1 end
            if N[j] > 0 then listed, nListed = listed + N[j], nListed + 1 end
            lastUsed = j
            asOf = math.max(asOf or T[j], T[j])
        end
        i = j
    end
    local seen = span
    if span < MOVE_MIN_SPAN then
        listed, nListed = 0, 0
        -- The daily summary merged with the looks: most units listed and the
        -- lowest price per day (false: no look that day said how many), and
        -- from the looks the time of the day's count and its first / last
        -- look (Market.MarketMovement: real time, not a day per pair).
        local days = 0
        local fromDay = ns.Prices.DayKey(now - MOVE_WINDOW)
        asOf = nil
        if type(e.d) == "string" then
            for day, lo, _, units in e.d:gmatch("(%d+):([%d%.]+):([%d%.]+):(%d*)") do
                day = tonumber(day)
                if day < fromDay then
                    -- Older than the window: not this rate's evidence.
                elseif dayN[day] == nil then days = days + 1 dayList[days] = day end
                if day >= fromDay then dayN[day], dayP[day] = tonumber(units) or false, tonumber(lo) end
            end
        end
        for i = 1, n do
            local day = ns.Prices.DayKey(T[i])
            local x = dayN[day]
            if x == nil then
                days = days + 1 dayList[days] = day
                dayN[day], dayP[day] = N[i] or false, P[i]
            else
                if N[i] then dayN[day] = x and math.max(x, N[i]) or N[i] end
                dayP[day] = math.min(dayP[day] or P[i], P[i])
            end
            dayFirst[day] = math.min(dayFirst[day] or T[i], T[i])
            dayLast[day] = math.max(dayLast[day] or T[i], T[i])
            if N[i] and (not dayTN[day] or N[i] > dayTN[day]) then dayTN[day], dayT[day] = N[i], T[i] end
        end
        for i = #dayList, days + 1, -1 do dayList[i] = nil end
        table.sort(dayList)
        gone, span, pairsN = 0, 0, 0
        local prevUsed = false
        local untimed, firstT, lastT = false, nil, nil
        for k = 2, days do
            local a, b = dayList[k - 1], dayList[k]
            if b - a == 1 and dayN[a] and dayN[b] then
                local dt = 86400
                if dayT[a] and dayT[b] then
                    dt = math.min(PAIR_MAX, math.max(0, dayT[b] - dayT[a]))
                    firstT = math.min(firstT or dayFirst[a], dayFirst[a])
                    lastT = math.max(lastT or dayLast[b], dayLast[b])
                    asOf = math.max(asOf or dayLast[b], dayLast[b])
                else
                    untimed = true
                    local noon = ns.Prices.DayNoon(b)
                    asOf = math.max(asOf or noon, noon)
                end
                gone = gone + math.max(0, dayN[a] - dayN[b])
                span, pairsN = span + dt, pairsN + 1
                if dayN[a] ~= dayN[b] or dayP[a] ~= dayP[b] then moved = true end
                -- Listed: from the same days as what left (each day once).
                if prevUsed ~= a and dayN[a] > 0 then listed, nListed = listed + dayN[a], nListed + 1 end
                if dayN[b] > 0 then listed, nListed = listed + dayN[b], nListed + 1 end
                prevUsed = b
            end
        end
        seen = (not untimed and firstT and lastT) and (lastT - firstT) or 0
        for k = 1, days do
            local d = dayList[k]
            dayN[d], dayP[d], dayT[d], dayTN[d], dayFirst[d], dayLast[d] = nil, nil, nil, nil, nil, nil
        end
    end
    if pairsN == 0 or span < MOVE_MIN_SPAN then return nil end
    if not asOf or now - asOf > STALE_PRICE then return nil end
    -- Nothing says how many were listed: false (some evidence, turnover unknown).
    local gonePerDay = gone / (span / 86400)
    return nListed > 0 and gonePerDay / (listed / nListed) or false, not moved and seen >= MOVE_DEAD_SPAN, gone, gonePerDay
end

-- Units a day the market has shown it takes: the larger of what you sold in
-- the last RECENT_DAYS (per day over the time you were selling them, at
-- least one listing period: twenty sold today are not twenty a month) and
-- what left the AH between your recent looks. nil when neither says anything
-- (no sale of yours lately and no market evidence): unknown, never a number.
local LISTING_DAYS = 2
function Market.Demand(id, index)
    local _, _, _, recentUnits, _, since = Market.SaleCounts(id, index)
    local own
    if recentUnits > 0 and since then
        local days = math.min(RECENT_DAYS, math.max(LISTING_DAYS, (time() - since) / 86400))
        own = recentUnits / days
    end
    local market
    local A = ns.Archive
    if A and A.Loaded and A.Loaded() then
        local m = Market.MarketMovement(id)
        market = m and m.gonePerDay
    else
        local e = ns.Prices.Entry(id)
        if e then market = select(4, MarketTurnover(e)) end
    end
    if own and market then return math.max(own, market) end
    return own or market
end

-- Market.Movement(id)'s verdict (key, hex, label) without its sales and
-- market tables: what a list of thousands keeps. `index` (optional) is the
-- sales index when the caller has it (a walk reads it once).
function Market.MoveKey(id, index)
    local A = ns.Archive
    if A and A.Loaded and A.Loaded() then
        -- Archived looks join the history (sorted by time): the full path.
        local mv = Market.Movement(id)
        local m = MOVE_BRIEF[mv.key]
        return m.key, m.hex, m.label
    end
    local _, sold, rate, _, recentEnded = Market.SaleCounts(id, index)
    local key
    -- As Market.Movement: old auctions of yours give way to market evidence.
    local turnover, stuck, gone
    if not rate or recentEnded == 0 then
        local e = ns.Prices.Entry(id)
        if e then turnover, stuck, gone = MarketTurnover(e) end
    end
    if rate and (recentEnded > 0 or turnover == nil) then
        if sold == 0 then key = "dead"
        elseif (rate or 0) >= FAST_RATE then key = "fast"
        elseif (rate or 0) >= HARD_RATE then key = "moves"
        else key = "slow" end
    else
        if turnover == nil then key = "unknown"
        else key = MarketKey(turnover or nil, gone, stuck) end
    end
    local m = MOVE_BRIEF[key]
    return m.key, m.hex, m.label
end

-- "  · slow" / "  · doesn't sell" for lists; "" when it moves or is unknown.
function Market.MoveTag(id)
    local mv = Market.Movement(id)
    if mv.key ~= "slow" and mv.key ~= "dead" then return "", mv end
    return mv.hex .. "  · " .. mv.label .. "|r", mv
end

function Market.Duration(secs)
    if not secs then return "?" end
    if secs < 3600 then return math.max(1, math.floor(secs / 60)) .. " min" end
    if secs < 2 * 86400 then return math.floor(secs / 3600 + 0.5) .. " h" end
    return ns.Plural(math.floor(secs / 86400 + 0.5), "day")
end

-- Tooltip / detail text: the verdict line and up to two evidence lines.
function Market.MovementLines(mv)
    local lines = {}
    local s = mv.sales
    if s.ended > 0 then
        local parts = { string.format("you sold %d of %d", s.sold, s.ended) }
        if s.sellTime then parts[#parts + 1] = "usually in " .. Market.Duration(s.sellTime) end
        if s.sold == 0 then parts[#parts + 1] = "none ever sold" end
        -- Recent auctions weigh more: say so when they differ from the total.
        if s.recentEnded > 0 and s.recentEnded < s.ended then
            parts[#parts + 1] = string.format("last %d days: %d of %d", RECENT_DAYS, s.recentSold, s.recentEnded)
        end
        if s.last then parts[#parts + 1] = "last sold " .. DaysAgo(s.last) end
        if s.recentEnded == 0 then parts[#parts + 1] = "none in " .. RECENT_DAYS .. " days" end
        lines[#lines + 1] = table.concat(parts, "  ·  ")
    end
    local m = mv.market
    if m then
        local listed = m.avgListed and tostring(math.floor(m.avgListed + 0.5)) or "?"
        if m.stuck then
            lines[#lines + 1] = string.format("market: nothing left the AH in %s (%s listed)", Market.Duration(m.span), listed)
        else
            -- At the precision measured: 1 unit in 3 days is ~0.3 a day, never "~0".
            local g = m.gonePerDay
            local rate = g >= 10 and tostring(math.floor(g + 0.5)) or (g > 0 and string.format("%.1f", math.max(0.1, g))) or "0"
            lines[#lines + 1] = string.format("market: ~%s a day leave of ~%s listed%s", rate, listed,
                m.lasts and ("  ·  supply lasts ~" .. Market.Duration(m.lasts * 86400)) or "")
        end
        -- How old the evidence is, once it is not from today.
        if m.asOf and time() - m.asOf >= 86400 then lines[#lines] = lines[#lines] .. "  ·  as of " .. DaysAgo(m.asOf) end
    end
    if #lines == 0 then lines[1] = "post it or look at it on the AH a few times to know" end
    return lines
end

---------------------------------------------------------------------------
-- Recipes
---------------------------------------------------------------------------
function Market.MadeBy(id)
    local d = DATA().items[id]
    local out = {}
    for _, sid in ipairs(d and d.made or {}) do
        if DATA().recipes[sid] then out[#out + 1] = DATA().recipes[sid] end
    end
    return out
end

local usedIndex
-- step (optional): Data.Step, when built ahead in a background job (a walk
-- over every recipe, some ms in the frame that first showed an item).
local function BuildUsedIn(step)
    local index = {}
    for _, r in pairs(DATA().recipes) do
        for _, rg in ipairs(r.reagents or {}) do
            index[rg[1]] = index[rg[1]] or {}
            table.insert(index[rg[1]], r)
        end
        if step then step() end
    end
    for _, list in pairs(index) do
        table.sort(list, function(a, b) return a.skill < b.skill end)
        if step then step() end
    end
    return index
end
function Market.UsedIn(id)
    if not usedIndex then usedIndex = BuildUsedIn() end
    return usedIndex[id] or {}
end
-- Built in steps ahead of the first item shown (Auction House › Prices).
function Market.WarmUsedIn()
    if usedIndex then return end
    local index = BuildUsedIn(ns.Data and ns.Data.Step)
    usedIndex = usedIndex or index
end

---------------------------------------------------------------------------
-- The profit price rule: which price a profit may count on, per role
---------------------------------------------------------------------------
-- Buying materials (Professions.BuyCost), selling what you craft
-- (Market.SellPrice) and the materials already in your bags
-- (Market.BagPrice) each take a price with a mark: "exact", "atMost" (only
-- part of the list was read: the real price cannot be higher), "about" (the
-- usual price or Auctionator: not today's listings) or nothing (unknown, ?).
-- A ladder counts while it is fresh: under a day old, and no newer look
-- replaced it (a browse row or a search without a ladder). The usual price
-- counts while its newest look is at most two weeks old, checked when read,
-- never inside the memo. Auctionator only from today or yesterday, and only
-- after the usual price. Wowhead's average is never a price: it is not this
-- realm's market.
local FRESH_LADDER = 86400
local USUAL_MAX_AGE = 14 * 86400
local LADDER_SCAN = 1800     -- a ladder this close to the full scan came from it
Market.FRESH_LADDER, Market.USUAL_MAX_AGE = FRESH_LADDER, USUAL_MAX_AGE

-- The usual price when it may still price something: price, its newest
-- look's time, the statistics. nil (with the time) when too old or missing.
function Market.UsualPrice(id)
    local s = Market.Stats(id)
    if not (s and s.usual and s.usual > 0) then return nil, s and s.usualT, s end
    local t = s.usualT
    if not t or time() - t > USUAL_MAX_AGE then return nil, t, s end
    return s.usual, t, s
end

-- Auctionator's price from today or yesterday: price, time, "today" / "yesterday".
function Market.AuctionatorPrice(id)
    local get = ns.Prices.FromAuctionator
    local p, t = nil, nil
    if get then p, t = get(id) end
    if not (p and t) then return nil end
    local word = ns.Prices.Age(t, "auctionator")
    if word ~= "today" and word ~= "yesterday" then return nil end
    return p, t, word
end

-- The item's ladder while it may price something (see above), else nil and
-- the ladder that was too old or replaced.
function Market.FreshLadder(id)
    local L = ns.Prices.Ladder(id)
    if not (L and L.t) or time() - L.t > FRESH_LADDER then return nil, L end
    local e = ns.Prices.Entry(id)
    if e and type(e.t) == "number" and e.t > L.t + 600 then return nil, L end
    return L
end

-- Where a ladder came from, in words: "full scan 20:14" / "your search Sat 5 Dec 20:14".
local function LookWord(id, t)
    local e = id and ns.Prices.Entry(id)
    local what = (e and type(e.scan) == "number" and math.abs(e.scan - t) <= LADDER_SCAN) and "full scan" or "your search"
    if date("%Y%m%d", t) == date("%Y%m%d", time()) then return what .. " " .. date("%H:%M", t) end
    return what .. " " .. date("%a ", t) .. tonumber(date("%d", t)) .. date(" %b %H:%M", t)
end

Market.LookWord = LookWord

function Market.Ordinal(n)
    local r = n % 100
    local suffix = (r >= 11 and r <= 13) and "th" or ({ "st", "nd", "rd" })[n % 10] or "th"
    return n .. suffix
end

-- The price of the q-th unit on other sellers' ladder L (now at depth):
-- unit price, "exact" ("atMost" on a partial ladder), true when cheap tiers
-- were skipped. Tiers under half the usual price are skipped only when the
-- units under that line, added together, are thin (THIN_SHARE of the usual
-- supply, or one auction when the supply is unknown), and only from
-- OUTLIER_LOOKS looks on. nil when the q-th unit is past the kept tiers.
function Market.DepthPrice(q, L, s)
    q = math.max(1, math.floor(q or 1))
    local line
    if s and s.usual and (s.looks or 0) >= OUTLIER_LOOKS then
        local under = s.usual / OUTLIER_FACTOR
        local units, auctions = 0, 0
        for _, t in ipairs(L.tiers) do
            local o = t.q - (t.m or 0)
            if t.u < under and o > 0 then
                units = units + o
                auctions = auctions + ((t.k and t.k > 0) and math.ceil(o / t.k) or 1)
            end
        end
        local thin
        if s.avgN and s.avgN > 0 then thin = units <= s.avgN * THIN_SHARE else thin = auctions <= 1 end
        if units > 0 and thin then line = under end
    end
    local got = 0
    for _, t in ipairs(L.tiers) do
        local o = t.q - (t.m or 0)
        if o > 0 and not (line and t.u < line) then
            got = got + o
            if got >= q then return t.u, L.partial and "atMost" or "exact", line ~= nil end
        end
    end
    return nil
end

-- Why an item has no price, in words for "? (...)".
local function UnknownWhy(id, s, usualT, L)
    if usualT and time() - usualT > USUAL_MAX_AGE then
        return "last seen " .. date("%a ", usualT) .. tonumber(date("%d", usualT)) .. date(" %b", usualT) .. ": older than 14 days"
    end
    if L and L.partial then return "only part of the list was read" end
    if not s then return "never seen on the Auction House" end
    return "no vendor or Auction House price"
end

-- A crafted item's price per unit before the cut, for q units: the lower of
-- the usual price and now at depth; a partial ladder may lower it ("at
-- most"), never raise it; else Auctionator. Returns { p, mark, kind
-- ("depth" / "usual" / "auctionator"), q, t, looks, few, day, skipped, id }
-- or nil and why.
function Market.SellPrice(id, q)
    q = math.max(1, math.floor(q or 1))
    local u, ut, s = Market.UsualPrice(id)
    local L, old = Market.FreshLadder(id)
    local d, dmark, skipped
    if L then d, dmark, skipped = Market.DepthPrice(q, L, s) end
    if d and (not u or d <= u) then
        return { p = d, mark = dmark, kind = "depth", q = q, t = L.t, skipped = skipped or nil, id = id, partial = L.partial or nil }
    end
    if u then return { p = u, mark = "about", kind = "usual", t = ut, looks = s.looks, few = s.few or nil, id = id } end
    local ap, at, word = Market.AuctionatorPrice(id)
    if ap then return { p = ap, mark = "about", kind = "auctionator", t = at, day = word, id = id } end
    return nil, UnknownWhy(id, s, ut, L or old)
end

-- Materials in your bags, per unit before the cut: now at depth when the
-- ladder is fresh and whole, else the usual price (not the lower of the two;
-- a partial ladder is ignored), else Auctionator. Same shape as SellPrice.
function Market.BagPrice(id, q)
    q = math.max(1, math.floor(q or 1))
    local u, ut, s = Market.UsualPrice(id)
    local L, old = Market.FreshLadder(id)
    if L and not L.partial then
        local d = Market.DepthPrice(q, L, s)
        if d then return { p = d, mark = "exact", kind = "depth", q = q, t = L.t, id = id } end
    end
    if u then return { p = u, mark = "about", kind = "usual", t = ut, looks = s.looks, few = s.few or nil, id = id } end
    local ap, at, word = Market.AuctionatorPrice(id)
    if ap then return { p = ap, mark = "about", kind = "auctionator", t = at, day = word, id = id } end
    return nil, UnknownWhy(id, s, ut, L or old)
end

-- What n of your own bag's materials would bring: after the cut, or the
-- vendor when it pays more. Returns copper (not rounded), mark, the price
-- table (nil: unknown, with why as the fourth return).
function Market.BagWorth(id, n)
    local _, _, _, sell = Market.ItemInfo(id)
    local d = DATA().items[id]
    local vendor = (type(sell) == "number" and sell > 0 and sell) or (d and d.sell) or 0
    local bp, why = Market.BagPrice(id, n)
    if not bp then
        if vendor > 0 then return vendor * n, "exact", { kind = "vendor", sell = true, id = id } end
        return nil, nil, nil, why
    end
    local net = Market.Net(bp.p)
    if vendor > net then return vendor * n, "exact", { kind = "vendor", sell = true, id = id } end
    return net * n, bp.mark, bp
end

-- What a crafted item brings per unit under the rule, for q units: the rule's
-- price through SaleValue (the cut, your sell rate, the vendor when it pays
-- more). Returns value, how, info (info.rule = the price, info.mark).
function Market.ProfitSaleValue(id, q)
    local sp, why = Market.SellPrice(id, q)
    local v, how, info
    if sp then
        v, how, info = Market.SaleValue(id, { price = sp.p, priceT = sp.t, priceSrc = sp.kind == "auctionator" and "auctionator" or "seen" })
    else
        v, how, info = Market.SaleValue(id, { noAH = true })
        info.why = why
    end
    info.rule = sp
    if how == "ah" then info.mark = sp.mark elseif how == "vendor" then info.mark = "exact" end
    return v, how, info
end

-- A total's mark from its two sides (Design's rule): any ? is ?; else any
-- about is about; a cost "at most" with an exact sale is "at least"; a sale
-- "at most" with an exact cost is "at most"; both "at most" pull opposite
-- ways: about.
function Market.TotalMark(sale, cost)
    if not sale or not cost or sale == "unknown" or cost == "unknown" then return "unknown" end
    if sale == "about" or cost == "about" then return "about" end
    if sale == "atMost" and cost == "atMost" then return "about" end
    if cost == "atMost" then return "atLeast" end
    if sale == "atMost" then return "atMost" end
    return "exact"
end

-- Good or bad colour only when the sign is certain.
function Market.SignSure(v, mark)
    if type(v) ~= "number" then return false end
    return mark == nil or mark == "exact" or (mark == "atLeast" and v > 0) or (mark == "atMost" and v < 0)
end

-- The basis of a price in words (Design's section 7), for a BuyCost info or a
-- SellPrice / BagPrice table: "20th cheapest listing, your search 20:14",
-- "first listings only, ...", "usual over 14 days" / "usual from 2 looks",
-- "vendor, built-in list", "Auctionator, today", "? (why)".
function Market.BasisText(b)
    if not b then return "?" end
    local kind = b.kind or b.src
    if kind == "vendor" then return b.sell and "vendor" or "vendor, built-in list" end
    if kind == "usual" then
        if b.few and b.looks then return "usual from " .. b.looks .. (b.looks == 1 and " look" or " looks") end
        return "usual over 14 days"
    end
    if kind == "auctionator" then return "Auctionator, " .. (b.day or "today") end
    if kind == "depth" or kind == "ladder" then
        local look = b.t and LookWord(b.id, b.t) or "your search"
        if b.partial or b.mark == "atMost" then return "first listings only, " .. look end
        if kind == "ladder" then
            return (b.n and b.n > 1 and ("cheapest " .. b.n .. " listed, ") or "cheapest listing, ") .. look
        end
        return ((b.q or 1) > 1 and (Market.Ordinal(b.q) .. " cheapest listing, ") or "cheapest listing, ") .. look
    end
    return "? (" .. (b.why or "no vendor or Auction House price") .. ")"
end

-- "about " / "at most " / "at least " / "" before a price in words.
function Market.MarkWord(mark)
    return (mark == "about" and "about ") or (mark == "atMost" and "at most ") or (mark == "atLeast" and "at least ") or ""
end

-- One craft's materials, bought by the profit rule (Professions.BuyCost),
-- against what the product brings: Market.ProfitSaleValue (the rule's
-- price after the cut and your sell rate, or the vendor when it pays more)
-- times what one craft makes.
-- { cost, value, profit, priced, seen, unknown, guessed, mark, costMark,
-- saleMark, why }: cost is the priced part; unknown = a material nobody has
-- a price for (then no profit, priced false: never a guess shown as a
-- number); priced = both sides known; mark = the profit's (TotalMark); why =
-- the inputs that made it about / at most, in words.
-- crafts (optional, default 1): the materials of that many crafts bought
-- together (one whole stack can serve them all). Returns cost, guessed,
-- unknown, spare (only whole stacks were for sale and some materials are
-- left over), the cost's mark and its inputs { { id, info } }.
local function MaterialsCost(r, P, crafts)
    crafts = crafts or 1
    local cost, guessed, unknown, spare = 0, false, false, false
    local about, atMost, inputs = false, false, {}
    for _, rg in ipairs(r.reagents or {}) do
        local c, info = P.BuyCost(rg[1], rg[2] * crafts)
        if c then
            cost = cost + c
        else
            unknown = true
            cost = cost + (info and info.partial or 0)
        end
        if info and info.mark == "about" then about = true end
        if info and info.mark == "atMost" then atMost = true end
        if info and info.estimated then guessed = true end
        if info and info.surplus then spare = true end
        inputs[#inputs + 1] = { id = rg[1], info = info }
    end
    local mark = unknown and "unknown" or (about and "about") or (atMost and "atMost") or "exact"
    return cost, guessed, unknown, spare, mark, inputs
end
Market.MaterialsCost = MaterialsCost

-- The inputs of a total that are not exact, in words: "Linen Cloth: about
-- (usual over 14 days)".
local function WhyLines(inputs, saleId, saleInfo)
    local out = {}
    for _, x in ipairs(inputs or {}) do
        local m = x.info and x.info.mark
        if m == "about" or m == "atMost" then
            out[#out + 1] = Market.ItemText(x.id) .. ": " .. Market.MarkWord(m) .. "(" .. Market.BasisText(x.info) .. ")"
        end
    end
    local rule = saleInfo and saleInfo.rule
    if saleInfo and (saleInfo.mark == "about" or saleInfo.mark == "atMost") and rule then
        out[#out + 1] = Market.ItemText(saleId) .. " sells " .. Market.MarkWord(saleInfo.mark) .. "(" .. Market.BasisText(rule) .. ")"
    end
    return out
end
Market.WhyLines = WhyLines

function Market.CraftProfit(r)
    local P = ns.Professions
    local cost, guessed, unknown, _, costMark, inputs = MaterialsCost(r, P)
    local out = { cost = cost, guessed = guessed, unknown = unknown or nil, costMark = costMark, inputs = inputs }
    if r.creates then
        local makes = r.makes or 1
        local v, how, info = Market.ProfitSaleValue(r.creates, makes)
        if how then
            out.value, out.how = v * makes, how
            out.seen, out.seenSrc, out.rate, out.hard = info.t, info.src, info.rate, info.hard
            out.rateUnknown, out.few, out.stale = info.rateUnknown, info.few, info.stale
            out.rule, out.saleMark = info.rule, info.mark
            if not unknown then out.profit, out.priced = out.value - cost, true end
        end
        out.saleWhy = info.why
        local _, _, _, sell = Market.ItemInfo(r.creates)
        out.vendor = sell and sell * makes or nil
        out.mark = out.priced and Market.TotalMark(out.saleMark, costMark) or "unknown"
        out.why = WhyLines(inputs, r.creates, info)
    end
    return out
end

-- `crafts` crafts of a recipe made from your bags: the products count by the
-- profit rule for that many units, worth the AH value only for as many as
-- the market listed at your last look and the rest the vendor price (a market
-- of 3 does not buy 30); the materials count at what they would bring if you
-- sold them instead (Market.BagWorth). Returns profit, its mark and, for an
-- Auction House sale, the split { units, atAH, atVendor, vendor, each } (so
-- the receipt can say why the batch is not crafts x one craft), or nil when
-- a material or the product has no price.
function Market.BatchProfit(r, crafts)
    if not r.creates or crafts <= 0 then return nil end
    local units = crafts * (r.makes or 1)
    local v, how, info = Market.ProfitSaleValue(r.creates, units)
    if not how then return nil end
    local worth = units * v
    local split
    if how == "ah" then
        local e = ns.Prices.Entry(r.creates)
        -- The supply of the look that gave the price; unknown (an Auctionator
        -- price, or a look that did not count them): only the vendor price is
        -- sure, so the profit is unknown, never a vendor-only number.
        local listed = info.src == "seen" and e and type(e.n) == "number" and e.n or nil
        if not listed then return nil end
        local atAH = math.min(units, listed)
        worth = atAH * v + (units - atAH) * (info.vendor or 0)
        split = { units = units, atAH = atAH, atVendor = units - atAH, vendor = info.vendor or 0, each = v }
    end
    local cost, about = 0, false
    for _, rg in ipairs(r.reagents or {}) do
        local c, mark = Market.BagWorth(rg[1], rg[2] * crafts)
        if not c then return nil end
        cost = cost + c
        if mark == "about" then about = true end
    end
    local mark = Market.TotalMark(info.mark or "exact", about and "about" or "exact")
    return math.floor(worth - cost + 0.5), mark, split
end

---------------------------------------------------------------------------
-- "Worth making?": make it, or sell the materials
---------------------------------------------------------------------------
-- One craft from your bags against selling its materials as they are. Both
-- sides by the profit rule, after the cut: the materials at what they would
-- bring (Market.BagWorth: depth on a fresh whole list, else the usual price,
-- else Auctionator; the vendor when it pays more), the product at
-- Market.ProfitSaleValue (with your sell rate and the vendor). A side with
-- an unknown input is unknown, never filled with a guess or a 0.
-- Returns {
--   mats = { { id, n, each (before the cut), cut, get, mark, info, why } },
--   matGross, matCut, matGet, matMark,
--   sale = { id, units, each, cut, get, mark, info, how, rate, deposit, why },
--   diff, mark (Market.TotalMark), missing = { id, why, side } or nil,
--   crafts, batch, batchMark, batchSplit (Market.BatchProfit for `crafts`), sure, sureTone }.
-- Each side's total is rounded to the copper once, and diff is the
-- difference of the two rounded totals, so the receipt adds up as shown.
local SURE_OLD = 7 * 86400
local function Round(x) return x and math.floor(x + 0.5) or nil end

function Market.WorthMaking(r, crafts)
    local out = { mats = {}, matGross = 0, matCut = 0, matGet = 0, crafts = math.max(0, math.floor(crafts or 0)) }
    local matUnknown, matAbout, oldest = false, false, nil
    local function Seen(t) if type(t) == "number" and (not oldest or t < oldest) then oldest = t end end
    for _, rg in ipairs(r.reagents or {}) do
        local id, n = rg[1], rg[2]
        local get, mark, info, why = Market.BagWorth(id, n)
        local line = { id = id, n = n, mark = mark or "unknown", info = info, why = why }
        if get then
            if info and info.kind == "vendor" then
                line.each, line.cut = get / n, 0
            else
                line.each = info.p
                line.cut = (info.p - Market.Net(info.p)) * n
                Seen(info.t)
            end
            line.get = get
            out.matGross = out.matGross + line.each * n
            out.matCut = out.matCut + line.cut
            out.matGet = out.matGet + get
            if mark == "about" then matAbout = true end
        else
            matUnknown = true
            out.missing = out.missing or { id = id, why = why or "never seen on the Auction House", side = "mats" }
        end
        out.mats[#out.mats + 1] = line
    end
    out.matMark = matUnknown and "unknown" or (matAbout and "about") or "exact"
    if matUnknown then out.matGross, out.matCut, out.matGet = nil, nil, nil
    else out.matGross, out.matCut, out.matGet = Round(out.matGross), Round(out.matCut), Round(out.matGet) end

    local sale = { id = r.creates, units = r.makes or 1, mark = "unknown" }
    out.sale = sale
    if r.creates then
        local v, how, info = Market.ProfitSaleValue(r.creates, sale.units)
        sale.how, sale.info, sale.why = how, info, info and info.why
        if how == "ah" then
            local rule = info.rule
            sale.each = rule and rule.p or info.p
            sale.cut = Round((sale.each - Market.Net(sale.each)) * sale.units)
            sale.get = Round(v * sale.units)
            sale.mark = info.mark or "exact"
            sale.rate = (not info.rateUnknown) and info.rate or nil
            sale.deposit = info.deposit
            Seen(rule and rule.t or info.t)
        elseif how == "vendor" then
            sale.each, sale.cut = v, 0
            sale.get = Round(v * sale.units)
            sale.mark = "exact"
        end
    end
    if not sale.get and not out.missing then
        out.missing = { id = r.creates, why = sale.why or "never seen on the Auction House", side = "sale" }
    end

    if sale.get and out.matGet then
        out.diff = sale.get - out.matGet
        out.mark = Market.TotalMark(sale.mark, out.matMark)
    else
        out.mark = "unknown"
    end
    if out.crafts > 0 and out.diff then out.batch, out.batchMark, out.batchSplit = Market.BatchProfit(r, out.crafts) end

    -- How sure the figure is, in one word for the list (Design's "Sure?").
    if out.mark == "unknown" then
        local s = out.missing and Market.Stats(out.missing.id)
        out.sure, out.sureTone = s and "no AH price" or "not seen", "unknown"
    elseif oldest and time() - oldest > SURE_OLD then
        out.sure, out.sureTone = "old price", "threshold"
    elseif out.mark == "exact" then
        out.sure, out.sureTone = "priced", "good"
    else
        out.sure, out.sureTone = Market.MarkWord(out.mark):gsub(" $", ""), "plain"
    end
    out.oldest = oldest
    return out
end

-- Plain words for the economy's terms, shown on hover where the word is
-- (one sentence each; no glossary page, no setting).
Market.TERMS = {
    usual = { "Usual price", "What this item normally sells for: the middle of the prices you saw over the last 14 days, "
        .. "leaving out the odd very cheap and very dear ones." },
    cut = { "After the cut", "The Auction House keeps a share of every sale (the cut); this is what reaches you." },
    deposit = { "Deposit", "Paid when you post. You get it back when the item sells; it is kept when it does not." },
    sellChance = { "Sell chance", "How many of your own auctions of this item sold, of those that ended, from your auction log." },
    lowestNow = { "Lowest now", "The cheapest listing by another seller at your last search or full scan, per item." },
}

-- What one unit costs to craft: the cheapest recipe that makes it, one
-- craft's materials bought along the ladders, divided by how many it makes.
-- { each, r, estimated } or nil. A recipe with a material nobody has a price
-- for is skipped (its cost is unknown, never a guess); estimated = a material
-- priced without a ladder (thin data). Cooldown recipes count too.
-- spare: only whole stacks of a material were for sale, so one craft pays
-- for more than it uses: `each` is then the price of making just one batch,
-- not a price per unit for more (Market.CraftPlan prices the whole amount).
function Market.CraftCost(id)
    local P = ns.Professions
    if not P then return nil end
    local best
    for _, r in ipairs(Market.MadeBy(id)) do
        if r.reagents and #r.reagents > 0 then
            local cost, estimated, unknown, spare = MaterialsCost(r, P)
            if not unknown then
                local each = cost / math.max(r.makes or 1, 1)
                if not best or each < best.each then best = { each = each, r = r, estimated = estimated, spare = spare or nil } end
            end
        end
    end
    return best
end

-- One craft's materials against your bags: { reagents = { { id, need, have,
-- unit, src, t, sub, info, craft } }, canMake, buyCost, unknown }. canMake = crafts
-- your bags cover now; buyCost = the materials one craft needs that your bags
-- lack, bought along the ladders (unknown = how many of them have no price;
-- buyCost is then the priced part). sub = all `need` bought (nil: unknown).
-- craft = Market.CraftCost of a material when making it beats buying.
function Market.CraftPlan(r, bags)
    local P = ns.Professions
    bags = bags or ns.Data.Bags()
    local out = { reagents = {}, buyCost = 0, unknown = 0 }
    local canMake
    for _, rg in ipairs(r.reagents or {}) do
        local id, need = rg[1], rg[2]
        local have = bags[id] and bags[id].n or 0
        local unit, src, t = P.ItemPrice(id)
        local sub, subInfo = P.BuyCost(id, need)
        local e = { id = id, need = need, have = have, unit = unit, src = src, t = t, sub = sub, info = subInfo }
        -- Making `need` takes whole crafts: 1 Silver Contact is a whole craft of
        -- 5 (one bar), not a fifth of one. craft.whole = what those crafts cost.
        local craft = Market.CraftCost(id)
        if craft then
            local makes = math.max(craft.r.makes or 1, 1)
            local crafts = math.ceil(need / makes)
            -- The materials of every craft bought together: one whole stack
            -- serves several crafts, never charged once per craft.
            local whole, _, unknown = MaterialsCost(craft.r, P, crafts)
            if not unknown and (not sub or whole < sub) then
                e.craft = { each = craft.each, r = craft.r, estimated = craft.estimated, whole = whole,
                    crafts = crafts, spare = crafts * makes - need }
            end
        end
        out.reagents[#out.reagents + 1] = e
        local n = math.floor(have / need)
        canMake = canMake and math.min(canMake, n) or n
        local lack = math.max(0, need - have)
        if lack > 0 then
            local c, info = P.BuyCost(id, lack)
            if c then out.buyCost = out.buyCost + c
            else
                out.buyCost = out.buyCost + (info and info.partial or 0)
                out.unknown = out.unknown + ((info and info.short) or lack)
            end
        end
    end
    out.canMake = canMake or 0
    return out
end

-- Recipes of your professions you can make now, best profit first.
-- mode "known": only recipes you know (read from the profession window).
-- opts.cooldowns: also the once-a-day recipes (transmutes, Mooncloth),
-- marked pr.cooldown; opts.bags: add canMake from your bags.
function Market.CraftList(charKey, mode, opts)
    opts = opts or {}
    local c = charKey and ns.DB().skills and ns.DB().skills[charKey]
    local bags = opts.bags and ns.Data.Bags() or nil
    local out = {}
    for prof, s in pairs(c and c.current or {}) do
        local known = ns.Professions.Known(charKey, prof)
        for _, r in ipairs(ns.Professions.Recipes(prof)) do
            if r.creates and r.skill <= s.rank and (opts.cooldowns or not r.cooldown) and (mode ~= "known" or (known and known[r.name])) then
                local pr = Market.CraftProfit(r)
                pr.r, pr.known, pr.cooldown = r, (known and known[r.name]) and true or false, r.cooldown and true or nil
                pr.margin = pr.profit and pr.cost > 0 and pr.profit / pr.cost or nil
                if bags then
                    local n
                    for _, rg in ipairs(r.reagents or {}) do
                        local k = math.floor((bags[rg[1]] and bags[rg[1]].n or 0) / rg[2])
                        n = n and math.min(n, k) or k
                    end
                    pr.canMake = n or 0
                end
                out[#out + 1] = pr
            end
        end
    end
    table.sort(out, function(a, b)
        if (a.priced or false) ~= (b.priced or false) then return a.priced and true or false end
        if a.priced then return a.profit > b.profit end
        return a.r.name < b.r.name
    end)
    return out
end

---------------------------------------------------------------------------
-- Selling: your bags
---------------------------------------------------------------------------
-- { id, n, link, p, t, src, net, vendor, bound, verdict } per item in your
-- bags. verdict: "ah", "vendor", "keep" (no price anywhere), "unseen".
function Market.SellList()
    local bags = ns.Economy and ns.Economy.ScanBags and ns.Economy.ScanBags() or {}
    local out = {}
    for id, b in pairs(bags) do
        local value, how, info = Market.SaleValue(id)
        local sell = info.vendor > 0 and info.vendor or nil
        -- Copies already bound to you (a bind-on-equip item you wore): a vendor only.
        local boundN = 0
        if not info.bound then
            for _, sl in ipairs(b.slots or {}) do
                if ns.Utils.SlotBound(sl.bag, sl.slot) then boundN = boundN + (sl.n or 1) end
            end
        end
        if boundN > 0 then
            out[#out + 1] = { id = id, n = boundN, link = b.link, vendor = sell, bound = true,
                verdict = sell and "vendor" or "keep" }
        end
        local e = { id = id, n = b.n - boundN, link = b.link, p = info.p, t = info.t, src = info.src, net = info.net, vendor = sell,
            bound = info.bound, expected = info.expected, rate = info.rate, sales = info.sales, hard = info.hard, over = info.over,
            deposit = info.deposit, stale = info.stale }
        if info.unseen then
            e.verdict = "unseen"
        elseif how == "ah" then
            e.verdict = "ah"
        elseif how == "vendor" then
            e.verdict = "vendor"
        else
            e.verdict = "keep"
        end
        if e.n > 0 then out[#out + 1] = e end
    end
    local ORDER = { ah = 1, unseen = 2, vendor = 3, keep = 4 }
    table.sort(out, function(a, b)
        if ORDER[a.verdict] ~= ORDER[b.verdict] then return ORDER[a.verdict] < ORDER[b.verdict] end
        -- By what the row is worth: the expected value the verdict used, not the price if it all sells.
        local va = a.verdict == "ah" and (a.expected or a.net) or (a.vendor or a.net)
        local vb = b.verdict == "ah" and (b.expected or b.net) or (b.vendor or b.net)
        return (va or 0) * a.n > (vb or 0) * b.n
    end)
    return out
end

---------------------------------------------------------------------------
-- Deals: listed now well under the usual price
---------------------------------------------------------------------------
-- The cheapest price per unit someone else asks at the look `s`: from the
-- ladder of that same look, your own units left out. Returns the price, or
-- false when every unit on that ladder is yours, or nil without a ladder of
-- that look (then the look's lowest is all there is, and may be yours).
-- Second return: that auction's stack size (whole-auction ladders only).
function Market.OthersLowest(id, s)
    local L = ns.Prices.Ladder(id)
    if not (L and s and math.abs((L.t or 0) - s.t) <= 600) then return nil end
    for _, t in ipairs(L.tiers) do
        if t.q - (t.m or 0) > 0 then return t.u, t.k end
    end
    return false
end

-- 1c under a price per unit `u`, as you can post it: for a stack of k (the
-- legacy list prices the whole stack) 1c under that stack's total, (u x k -
-- 1) / k each; by the unit (k unknown, a commodity) 1c a unit under, in whole
-- copper. 20 for 39c is undercut at 38c for 20, not 20c.
function Market.Undercut(u, k)
    if k and k > 1 then
        local total = math.floor(u * k + 0.5)
        if total > 1 then return (total - 1) / k end
        return u
    end
    return math.max(1, math.ceil(u - 1e-6) - 1)
end

-- A sliding market (Auditor, 2026-11-17). The usual price is a median over
-- USUAL_DAYS, so while an item slides it stays above every recent price, and
-- Deals listed items that were only following the market down. Deals now
-- count from the lower of the usual price and the recent level: the median of
-- the RECENT_LEVEL_N newest day values within RECENT_LEVEL_DAYS. The slide is
-- measured too (a Theil-Sen slope: the median of the day-to-day slopes of
-- every pair of days within USUAL_DAYS, one odd day moves it little) and
-- shown as "falling X% in 14 d" once it is FALL_TAG or more of the usual price.
-- Day values: each day's lowest look not marked overpriced or thin-cheap
-- (exact looks when any), from the earlier looks marked as for the usual
-- price before them (MarkColumns); days older than the kept looks come from
-- the daily summary. Columns throughout: no string per look or day (a big
-- save's warm-up builds Deals, and new strings grow Lua's string table).
local RECENT_LEVEL_DAYS, RECENT_LEVEL_N = 7, 4
local FALL_TAG = 0.10
local FALL_MIN_DAYS = 3        -- a slope needs this many days
Market.RECENT_LEVEL_DAYS, Market.RECENT_LEVEL_N, Market.FALL_TAG, Market.FALL_MIN_DAYS = RECENT_LEVEL_DAYS, RECENT_LEVEL_N, FALL_TAG, FALL_MIN_DAYS

-- The true median of a list of numbers (sorted in place).
local function TrueMedian(v)
    local n = #v
    if n == 0 then return nil end
    table.sort(v)
    if n % 2 == 1 then return v[(n + 1) / 2] end
    return (v[n / 2] + v[n / 2 + 1]) / 2
end

-- Theil-Sen: the median slope (price per day) over pairs of { day, value }.
function Market.TheilSen(pts)
    local slopes = {}
    for i = 1, #pts - 1 do
        for j = i + 1, #pts do
            local dd = pts[j][1] - pts[i][1]
            if dd ~= 0 then slopes[#slopes + 1] = (pts[j][2] - pts[i][2]) / dd end
        end
    end
    return TrueMedian(slopes)
end

-- { recent, slope, fall, days } for an item from its earlier looks; nil
-- without them. recent: the recent level (nil with no day in
-- RECENT_LEVEL_DAYS); slope: copper per day (nil under FALL_MIN_DAYS days);
-- fall: the slide over USUAL_DAYS as a share of `usual` (0 when not falling).
-- Kept per stats table: the same looks give the same answer.
local lagMemo = setmetatable({}, { __mode = "k" })
-- Reused columns (one local: Market.lua is near Lua's 200 locals).
local lagCols = { days = {}, lows = {}, k = {}, v = {}, recent = {}, slopes = {} }
-- The median of the first n values of a reused list (sorted in place, its
-- tail past n left as it is): true = the true median (the mean of the middle
-- two), false = the low one (as Median). nil when n is 0.
local function SortedPick(v, n, true_)
    if n == 0 then return nil end
    for i = 2, n do
        local x, j = v[i], i - 1
        while j >= 1 and v[j] > x do v[j + 1] = v[j] j = j - 1 end
        v[j + 1] = x
    end
    if n % 2 == 1 then return v[(n + 1) / 2] end
    if true_ then return (v[n / 2] + v[n / 2 + 1]) / 2 end
    return v[n / 2]
end
function Market.Lag(id, s)
    s = s or Market.Stats(id)
    if not s then return nil end
    local hit = lagMemo[s]
    if hit ~= nil then return hit or nil end
    local e = ns.Prices.Entry(id)
    if not e then return nil end
    -- The earlier looks as columns, marked as the usual price marks them
    -- (MarkColumns: its kept days are the day values); no string per look.
    local sc = spares[#spares]
    if sc then spares[#spares] = nil else sc = NewScratch() end
    local c = ns.Prices.LookColumns(e, sc.cols)
    local count = c.count
    if count == 0 then spares[#spares + 1] = sc lagMemo[s] = false return nil end
    local DayKey = ns.Prices.DayKey
    local today = DayKey(s.t)
    MarkColumns(sc, c.t, c.p, c.b, c.n, c.a, count, today - USUAL_DAYS)
    local pool = sc.pool
    local list, keys = pool.kept, pool.keptD
    if pool.keptExact.len > 0 then list, keys = pool.keptExact, pool.keptXD end
    local oldest
    for i = 1, count do
        local d = DayKey(c.t[i])
        oldest = math.min(oldest or d, d)
    end
    -- Day values in reused columns (dayK, dayV; m of them): a big save's
    -- warm-up runs this for every item with a ladder (the desk's relist
    -- value), so nothing here makes a table but the answer.
    local lagDays, lagLows, dayK, dayV = lagCols.days, lagCols.lows, lagCols.k, lagCols.v
    local recentV, slopeV = lagCols.recent, lagCols.slopes
    local m = 0
    for k = 1, list.len do
        local d = keys[k]
        if d > today - USUAL_DAYS and d <= today then m = m + 1 dayK[m], dayV[m] = d, list[k] end
    end
    spares[#spares + 1] = sc
    -- Older days than the kept looks: the daily summary's lows.
    for i = 1, ns.Prices.DayLowColumns(e, lagDays, lagLows) do
        local d = lagDays[i]
        if d < oldest and d > today - USUAL_DAYS then m = m + 1 dayK[m], dayV[m] = d, lagLows[i] end
    end
    -- By day (insertion sort: at most a few weeks of days).
    for i = 2, m do
        local k, v, j = dayK[i], dayV[i], i - 1
        while j >= 1 and dayK[j] > k do dayK[j + 1], dayV[j + 1] = dayK[j], dayV[j] j = j - 1 end
        dayK[j + 1], dayV[j + 1] = k, v
    end
    -- The recent level: the low median of the RECENT_LEVEL_N newest days within RECENT_LEVEL_DAYS.
    local r = 0
    for k = m, 1, -1 do
        if r >= RECENT_LEVEL_N or dayK[k] <= today - RECENT_LEVEL_DAYS then break end
        r = r + 1
        recentV[r] = dayV[k]
    end
    local out = { recent = SortedPick(recentV, r, false), days = m }
    if m >= FALL_MIN_DAYS then
        local n = 0
        for i = 1, m - 1 do
            for j = i + 1, m do
                local dd = dayK[j] - dayK[i]
                if dd ~= 0 then n = n + 1 slopeV[n] = (dayV[j] - dayV[i]) / dd end
            end
        end
        out.slope = SortedPick(slopeV, n, true)
    end
    local usual = s.usualBefore
    out.fall = (out.slope and out.slope < 0 and usual and usual > 0) and (-out.slope * USUAL_DAYS / usual) or 0
    lagMemo[s] = out
    return out
end

-- The price Deals count from: the lower of the usual price (earlier looks,
-- recent days) and the recent level. nil when there is no usual price.
function Market.DealUsual(id, s)
    local usual = s and not s.usualBeforeStale and s.usualBefore
    if not usual then return nil end
    local lag = Market.Lag(id, s)
    local recent = lag and lag.recent
    if recent and recent < usual then return recent, lag end
    return usual, lag
end

-- { id, s (stats), p (the price to buy at: the cheapest not yours), gain }
-- where gain = resell at the usual price after the cut, minus that price, per unit.
function Market.Deals()
    local out, ids = {}, {}
    -- The keys first: a paused walk (Data.Step) must not be inside `pairs`.
    for id in pairs(ns.Prices.All()) do ids[#ids + 1] = id end
    for i = 1, #ids do
        if i % 64 == 0 then ns.Data.Step() end
        local id = ids[i]
        local s = Market.Stats(id)
        -- "Usual" from the earlier looks: today's low price must not drag
        -- down the yardstick it is compared with.
        -- And from recent days: a level held months ago is not "usual" now.
        local usual = s and not s.usualBeforeStale and s.usualBefore
        if usual and s.looks >= DEAL_LOOKS and s.p <= usual * DEAL_FACTOR and time() - s.t <= DEAL_MAX_AGE then
            -- A falling market: count from the recent level when it is lower
            -- (Market.DealUsual), so an item only following the slide down is
            -- no deal. Read only for the few items under the usual price.
            local lag
            usual, lag = Market.DealUsual(id, s)
            -- Reading the looks again is the heavy part: a pause may follow each.
            ns.Data.Step()
            -- A deal is something you can buy: your own cheap listing is not one.
            local p = Market.OthersLowest(id, s)
            if p == nil then p = s.p end
            if s.p <= usual * DEAL_FACTOR and p and p <= usual * DEAL_FACTOR then
                local gain = Market.Net(usual) - p
                if gain > 0 then
                    out[#out + 1] = { id = id, s = s, p = p, gain = gain, usual = usual, usualAll = s.usualBefore,
                        recent = lag and lag.recent, fall = lag and lag.fall or 0 }
                end
            end
        end
    end
    -- Biggest gain for the money first (the ratio scaled: NumKey keeps two decimals).
    return ns.Utils.SortBy(out, function(d) return ns.Utils.NumKey(d.gain / math.max(1, d.p) * 1e6, true) end, true)
end
Market.DEAL_FACTOR, Market.DEAL_LOOKS, Market.DEAL_MAX_AGE = DEAL_FACTOR, DEAL_LOOKS, DEAL_MAX_AGE

-- Auctions to bid on: every auction still running (Prices.Bids) whose next
-- bid is under the item's price. Price = Market.FairPrice (the lowest buyout
-- at your last look, the usual price when that look was overpriced), else
-- the cheapest buyout at the bid look. No price at all: listed with
-- saving nil ("?"), never as a bargain. Soonest to end first, then the
-- biggest saving. { id, r = bid row, t, api, price, saving, pct, usual,
-- resale (usual after the cut x count − bid) }.
function Market.Bids(now)
    now = now or time()
    local out = {}
    for id in pairs(ns.Prices.AllBids()) do
        local b = ns.Prices.Bids(id, now)
        if b then
            local fair, s, odd = Market.FairPrice(id)
            -- The lowest at your look may be your own listing: what others ask instead.
            if fair and not odd then
                local others = Market.OthersLowest(id, s)
                if others then fair = others elseif others == false then fair = s.usual end
            end
            -- Prices per unit are kept exact (Prices.Exact): the saving is against what
            -- buying the same units costs, rounded once.
            -- The price compared with must be from about the bid look's time: a
            -- buyout from weeks ago (the bid look had only bid-only auctions,
            -- so no new price) is not a saving today; the look's own cheapest
            -- buyout (b.low) is.
            if fair and not (s and math.abs(s.t - b.t) <= 600) then fair = nil end
            local price = fair or b.low
            -- The bid's search had pages not read: the cheapest buyout may be on one
            -- of them. Only a complete look (a ladder of every auction, as new as the
            -- bids) gives a price to save against; else the saving is unknown.
            if b.partial then
                local L = ns.Prices.Ladder(id)
                local complete = L and not L.partial and (L.more or 0) == 0 and (L.t or 0) >= b.t - 600
                    and s and math.abs((L.t or 0) - s.t) <= 600
                if not complete then price = nil end
            end
            local usual = s and s.usual
            for _, r in ipairs(b.rows) do
                local saving = price and (price * r.count - r.next) or nil
                -- A bid at or over the cheapest buyout of its look is no bargain:
                -- buying out costs less and cannot be outbid.
                local dearer = b.low and r.next / r.count >= b.low
                if not dearer and (not saving or saving > 0.5) then
                    out[#out + 1] = { id = id, r = r, t = b.t, api = b.api, price = price, usual = usual,
                        saving = saving and math.floor(saving + 0.5) or nil,
                        pct = saving and price > 0 and saving / (price * r.count) or nil,
                        resale = usual and (Market.NetTotal(usual * r.count) - r.next) or nil }
                end
            end
        end
    end
    -- By the latest time each can end (look time + its band's longest): bands
    -- seen at looks hours apart do not compare.
    table.sort(out, function(a, b)
        if a.r.ends ~= b.r.ends then return a.r.ends < b.r.ends end
        if (a.pct ~= nil) ~= (b.pct ~= nil) then return a.pct ~= nil end
        if a.pct and b.pct and a.pct ~= b.pct then return a.pct > b.pct end
        return a.id < b.id
    end)
    return out
end

-- Suggested posting price per unit: just under the lowest at your last look
-- (1c under its stack: Market.Undercut); the usual price when that look was
-- overpriced (third return true); your own lowest when only your auctions
-- were listed (fourth return true). Fifth: the stack size it undercuts (the
-- price to type is the stack's total), nil when priced by the unit. Sixth:
-- the vendor price when it is at least what that post nets after the cut
-- (sell to a vendor instead), else nil.
local function VendorOver(id, post)
    local _, _, _, sell = Market.ItemInfo(id)
    if type(post) == "number" and type(sell) == "number" and sell > 0 and Market.Net(post) <= sell then return sell end
    return nil
end

local function Suggest(id)
    local s = Market.Stats(id)
    if not s then return nil end
    -- An odd look either way (one greedy or one thin throwaway auction) is not
    -- the price to post under: the usual price instead.
    if (s.overNow or s.underNow or s.roughNow) and s.usual then return s.usual, s, true end
    -- The lowest auction may be your own: with a ladder from the same look,
    -- go under the cheapest one that is not yours (1c under its stack).
    local others, stack = Market.OthersLowest(id, s)
    if others then return Market.Undercut(others, stack), s, false, nil, stack end
    -- Only yours listed: nobody to undercut (a cancel and repost would lose a deposit for nothing).
    if others == false then return s.p, s, false, true end
    -- No ladder: on the legacy list (stacks priced whole) the look's stack size
    -- when every auction held the same (units / auctions); the modern house
    -- prices commodities by the unit in whole copper.
    local legacy = not (C_AuctionHouse and C_AuctionHouse.PostCommodity)
    local k = (legacy and type(s.n) == "number" and type(s.a) == "number" and s.a > 0 and s.n % s.a == 0) and s.n / s.a or nil
    return Market.Undercut(s.p, k), s, false, nil, k
end

function Market.PostPrice(id)
    local post, s, atUsual, onlyMine, stack = Suggest(id)
    if post == nil then return nil end
    return post, s, atUsual, onlyMine, stack, VendorOver(id, post)
end

---------------------------------------------------------------------------
-- Item tooltips: your Auction House price on every item tooltip.
---------------------------------------------------------------------------
-- Lines under every item tooltip (Tooltip.lua owns the hook and the look).
local function PriceSection(t, id)
    if not ns.DB().tooltipPrices then return end
    local Money = ns.Professions.Money
    local p, at, src = ns.Prices.Get(id)
    if not p then
        t:Pair("Auction", "not seen yet", "muted")
        return
    end
    t:Pair("Auction", Money(p) .. " each  ·  " .. (src == "auctionator" and "Auctionator, " or "") .. ns.Prices.Age(at, src))
    local e = ns.Prices.Entry(id)
    if src == "seen" and e and e.scan then t:More("in the full scan " .. ns.Prices.Age(e.scan)) end
    local s = Market.Stats(id)
    if s then
        local parts = {}
        if s.a and s.a > 0 then parts[#parts + 1] = s.a .. " auctions" end
        if s.n and s.n > 0 then parts[#parts + 1] = ns.Plural(s.n, "unit") end
        -- The usual price with its own age: the day of its newest look, and
        -- "old" once that is past the 14 days the profit rule trusts.
        if s.looks > 1 and s.usual then
            local ut = s.usualT
            local old = ut and time() - ut > USUAL_MAX_AGE
            parts[#parts + 1] = "usual " .. Money(math.floor(s.usual + 0.5))
                .. (ut and (" (" .. s.looks .. " looks, newest " .. date("%a ", ut) .. tonumber(date("%d", ut)) .. date(" %b", ut)
                    .. (old and ": old" or "") .. ")") or "")
        end
        -- Under an Auctionator price these come from your own looks: said, so
        -- two sources never share one heading.
        if #parts > 0 then t:More((src == "auctionator" and "your looks: " or "") .. table.concat(parts, "  ·  ")) end
        if s.overNow then t:More("last look overpriced (over " .. OUTLIER_FACTOR .. "x usual): left out of the usual") end
    end
end

-- Does it sell: your auctions first, else how fast it leaves the AH.
local function SellsSection(t, id)
    if not ns.DB().tooltipMovement then return end
    local _, _, quality, _, bind = Market.ItemInfo(id)
    if bind == 1 or quality == 0 then return end
    local mv = Market.Movement(id)
    -- An item never seen nor posted: nothing to say.
    if mv.key == "unknown" and not ns.Prices.Get(id) and mv.sales.ended == 0 then return end
    local pct = mv.source == "you" and mv.sales.rate and ("  " .. Market.RatePct(mv.sales.rate) .. "%") or ""
    t:Pair("Sells", mv.label .. pct, mv)
    for _, l in ipairs(Market.MovementLines(mv)) do t:More(l) end
end

ns.Tooltip.AddItemSection("prices", 10, PriceSection)
ns.Tooltip.AddItemSection("sells", 20, SellsSection)

ns.RegisterModule("Market", {
    defaults = { tooltipPrices = true, tooltipMovement = true, tooltipGraph = true, tooltipGraphAlways = false },
})

---------------------------------------------------------------------------
-- Loot in chat: the vendor price and your Auction House price under your
-- loot lines ("You receive loot: [Heavy Leather]x3." then "  Vendor .. AH .."),
-- or to their right (setting lootChatPlace). Under it is a line break inside
-- the same message, never a second chat line, so nothing can come between
-- the item and its prices. [VERIFY] on both clients that the break shows as
-- a new line in the default chat frames and in chat addons (the same-line
-- setting is the fallback; /talod probe names it).
-- A chat filter on CHAT_MSG_LOOT: it runs once per chat frame per line, so
-- the result is kept per line id and the other frames reuse it.
---------------------------------------------------------------------------
local LootChat = {}
Market.LootChat = LootChat
LootChat.stats = { built = 0, hits = 0 }

-- The game's loot lines (its global strings, so every language): which
-- argument of the format is the item and which the count. Stacks first: the
-- single form would take "[Item]x3" whole.
local LOOT_FORMATS = {
    { "LOOT_ITEM_SELF_MULTIPLE", true, 1, 2 }, { "LOOT_ITEM_PUSHED_SELF_MULTIPLE", true, 1, 2 },
    { "LOOT_ITEM_CREATED_SELF_MULTIPLE", true, 1, 2 },
    { "LOOT_ITEM_SELF", true, 1 }, { "LOOT_ITEM_PUSHED_SELF", true, 1 }, { "LOOT_ITEM_CREATED_SELF", true, 1 },
    { "LOOT_ITEM_MULTIPLE", false, 2, 3 }, { "LOOT_ITEM_PUSHED_MULTIPLE", false, 2, 3 },
    { "LOOT_ITEM", false, 2 }, { "LOOT_ITEM_PUSHED", false, 2 },
}

local function Escape(s) return (s:gsub("([%^%$%(%)%.%[%]%*%+%-%?%%])", "%%%1")) end

-- "%s receives loot: %sx%d." -> "^(.+) receives loot: (.+)x(%d+)%.$" and the
-- format argument each capture holds (positional "%2$s" forms too).
function LootChat.Pattern(format)
    if type(format) ~= "string" or format == "" then return nil end
    local parts, args, i, n = { "^" }, {}, 1, 0
    while i <= #format do
        local s, e, pos, kind = format:find("%%(%d*)%$?([sd])", i)
        if not s then parts[#parts + 1] = Escape(format:sub(i)) break end
        parts[#parts + 1] = Escape(format:sub(i, s - 1))
        n = n + 1
        args[#args + 1] = tonumber(pos) or n
        parts[#parts + 1] = kind == "d" and "(%d+)" or "(.+)"
        i = e + 1
    end
    parts[#parts + 1] = "$"
    return table.concat(parts), args
end

local patterns
local function Patterns()
    if patterns then return patterns end
    patterns = {}
    for _, f in ipairs(LOOT_FORMATS) do
        local p, args = LootChat.Pattern(_G[f[1]])
        -- A client without that line simply has no pattern for it.
        if p and #args <= 3 then patterns[#patterns + 1] = { p = p, args = args, self = f[2], item = f[3], count = f[4] } end
    end
    return patterns
end

-- The line's item link and count, and whether it is yours; nil when it is no loot line.
function LootChat.Parse(text)
    for _, P in ipairs(Patterns()) do
        local a, b, c = text:match(P.p)
        if a then
            local v1, v2, v3
            local caps = P.args
            for k = 1, #caps do
                local val = (k == 1 and a) or (k == 2 and b) or c
                if caps[k] == 1 then v1 = val elseif caps[k] == 2 then v2 = val else v3 = val end
            end
            local item = P.item == 1 and v1 or (P.item == 2 and v2 or v3)
            local count = P.count and tonumber(P.count == 2 and v2 or v3) or 1
            return item, count, P.self
        end
    end
end

-- Your usual Auction House price for this realm-faction (Market.Stats),
-- else the last look's, else Auctionator's (Prices.Get); nil when unknown.
-- The second return names where it came from, short, for the chat line:
-- "usual", "usual, old" (newest look over 14 days), "last look" or "Auctionator".
function LootChat.AHPrice(id)
    local p, _, src = ns.Prices.Get(id)
    if not p then return nil end
    local word = src == "auctionator" and "Auctionator" or "last look"
    if src == "seen" then
        local s = Market.Stats(id)
        if s and s.usual then
            p = s.usual
            word = (s.usualT and time() - s.usualT > USUAL_MAX_AGE) and "usual, old" or "usual"
        end
    end
    return p, word
end

local WHITE = "|cffffffff"
local function Amount(copper) return copper and (WHITE .. ns.Coins(copper) .. "|r") or ns.UnknownText("?") end

-- What goes to the right of the line, or nil to leave it as it is.
function LootChat.Suffix(link, count, kind)
    local id = type(link) == "string" and tonumber(link:match("|Hitem:(%d+)"))
    if not id then return nil end
    count = count or 1
    local fn = (C_Item and C_Item.GetItemInfo) or GetItemInfo
    local name, quality, sell, bind
    if type(fn) == "function" then
        local ok, n, _, q, _, _, _, _, _, _, _, sp, _, _, b = pcall(fn, id)
        if ok then name, quality, sell, bind = S.Value(n), S.Value(q), S.Value(sp), S.Value(b) end
    end
    local cached = type(name) == "string"
    if not cached then
        local d = DATA().items[id]
        sell = d and d.sell or nil
    end
    local muted = ns.Style.HEX.muted
    local out = {}
    if kind ~= "ah" then
        -- An item a vendor will not buy says nothing about vendors.
        if type(sell) ~= "number" then out[#out + 1] = muted .. "Vendor|r " .. Amount(nil)
        elseif sell > 0 then out[#out + 1] = muted .. "Vendor|r " .. Amount(sell * count) end
    end
    -- Bound on pickup, a quest item or grey: the Auction House is not where it goes.
    if kind ~= "vendor" and not (cached and (bind == 1 or bind == 4 or quality == 0)) then
        local p, word = LootChat.AHPrice(id)
        out[#out + 1] = muted .. "AH|r " .. Amount(p and p * count) .. (word and (muted .. " (" .. word .. ")|r") or "")
    end
    if #out == 0 then return nil end
    return "  " .. table.concat(out, "  ")
end

-- Per line: the chat frames each run the filter, the first one does the work.
local CACHE = 64
local cacheKey, cacheVal, cacheAt, cacheSlot, cacheNext, cacheSig = {}, {}, {}, {}, 1, nil
local function CacheClear()
    for k in pairs(cacheSlot) do cacheSlot[k] = nil end
    for i = 1, CACHE do cacheKey[i], cacheVal[i], cacheAt[i] = nil, nil, nil end
end
LootChat.ClearCache = CacheClear

local function Build(msg, lineID)
    local db = ns.DB and ns.DB()
    if not (db and db.lootChatPrices) then return nil end
    -- A secret line (12.x chat) is left exactly as it is: never read or joined.
    if S.IsSecret(msg) or type(msg) ~= "string" then return nil end
    local kind, group = db.lootChatPriceKind or "both", db.lootChatGroup and true or false
    local inline = db.lootChatPlace == "inline"
    local sig = kind .. (group and "+" or "") .. (inline and "=" or "")
    if sig ~= cacheSig then CacheClear() cacheSig = sig end
    -- A line without an id is the same line only within the second.
    local key = S.Value(lineID)
    local now = GetTime()
    if type(key) ~= "number" then key = msg end
    local slot = cacheSlot[key]
    if slot and (type(key) == "number" or now - cacheAt[slot] <= 1) then
        LootChat.stats.hits = LootChat.stats.hits + 1
        return cacheVal[slot] or nil
    end
    local out = false
    if msg:find("|Hitem:", 1, true) then
        local link, count, mine = LootChat.Parse(msg)
        if link and (mine or group) then
            local suffix = LootChat.Suffix(link, count, kind)
            if suffix then out = msg .. (inline and "" or "\n") .. suffix end
        end
    end
    LootChat.stats.built = LootChat.stats.built + 1
    slot = cacheNext
    local old = cacheKey[slot]
    if old ~= nil and cacheSlot[old] == slot then cacheSlot[old] = nil end
    cacheKey[slot], cacheVal[slot], cacheAt[slot] = key, out, now
    cacheSlot[key] = slot
    cacheNext = slot % CACHE + 1
    return out or nil
end

-- The chat filter: (frame, event, text, ...) -> false, new text, the rest.
-- Any error leaves the line as the game wrote it.
function LootChat.Filter(_, _, msg, ...)
    local ok, out = pcall(Build, msg, (select(10, ...)))
    if ok and out then return false, out, ... end
    return false
end

function LootChat.Register()
    if LootChat.registered then return end
    local add = (ChatFrameUtil and type(ChatFrameUtil.AddMessageEventFilter) == "function" and ChatFrameUtil.AddMessageEventFilter)
        or ChatFrame_AddMessageEventFilter
    if type(add) ~= "function" then return end
    -- Counted in the addon's share of the frame (/talod perf frames).
    LootChat.registered = pcall(add, "CHAT_MSG_LOOT", ns.Data.Spending(LootChat.Filter))
end

local KINDS = { { value = "both", label = "Vendor and AH" }, { value = "vendor", label = "Vendor only" }, { value = "ah", label = "AH only" } }
LootChat.KINDS = KINDS
local PLACES = { { value = "below", label = "Under the loot line" }, { value = "inline", label = "On the same line" } }
LootChat.PLACES = PLACES

-- For /talod probe: where the prices go, and what to check.
function LootChat.ProbeNote()
    local db = ns.DB and ns.DB()
    if not (db and db.lootChatPrices) then return "Loot prices in chat: off" end
    if db.lootChatPlace == "inline" then return "Loot prices in chat: on the same line" end
    return "Loot prices in chat: under the loot line (check: the prices show on their own line right under the item; "
        .. "if they run on the same line, choose \"On the same line\")"
end

local function LootChatGroup(parent, y)
    local W = ns.Options.Widgets
    y = W.Checkbox(parent, y, "lootChatPrices", "Show prices after my loot in chat",
        "The vendor price and your Auction House price under each \"You receive loot\" line (or to its right), for the whole stack. "
        .. "AH ? = no price seen yet.")
    y = W.Cycle(parent, y, "lootChatPriceKind", "Prices to show", KINDS)
    y = W.Cycle(parent, y, "lootChatPlace", "Show loot prices", PLACES)
    y = W.Fine(parent, y)
    y = W.Checkbox(parent, y, "lootChatGroup", "Also for group members' loot",
        "The same prices after the lines about what other players in your group receive.")
    return y
end
ns.Options.AddSection("ah", { groups = { { label = "Loot in chat", build = LootChatGroup } } })

ns.RegisterModule("LootChat", {
    defaults = { lootChatPrices = true, lootChatPriceKind = "both", lootChatPlace = "below", lootChatGroup = false },
    init = function() LootChat.Register() end,
})

---------------------------------------------------------------------------
-- Sell junk: at a vendor, sell what brings more there than on the Auction
-- House after the cut and the listing deposit. The one thing the addon does
-- from an event (MERCHANT_SHOW): off by default, never in combat, skipped
-- with Shift held while the vendor opens, never an item of unknown value,
-- and only after a full Auction House scan of this realm-faction within
-- sellJunkScanHours (older prices could be wrong).
---------------------------------------------------------------------------
local Junk = {}
Market.Junk = Junk
local Style = ns.Style

-- Auction lengths of each client, shortest first. [VERIFY] Forever's
-- (12 / 24 / 48 h, the modern house) and Classic Era's (2 / 8 / 24 h).
local DURATIONS_MODERN, DURATIONS_LEGACY = { 12, 24, 48 }, { 2, 8, 24 }
-- The lowest deposit of one auction (a listing, whatever its stack):
-- AuctionDesk's floor, 1 silver on WoW Forever, 1 copper on Classic Era
-- (its minimum [VERIFY]).
function Junk.MinDeposit()
    local Desk = ns.AuctionDesk
    return Desk and Desk.MinDeposit and Desk.MinDeposit() or 1
end
-- Pacing: the server drops sales that come too fast and says nothing, so
-- a few per tick (4 ticks a second), then a re-count of what is left.
Junk.SELL_PER_TICK = 2
Junk.PASS_GAP = 1            -- seconds from the end of a pass to its re-count
Junk.MAX_GAP = 8             -- the gap grows by half each pass, doubles when nothing changed
Junk.FLAT_PASSES = 2         -- re-counts in a row with nothing gone: stop
Junk.MAX_TRIES = 3           -- times one slot is offered to the vendor at most
Junk.SESSION_MAX = 1000      -- every sale of a session (a few hundred at most in practice)

-- An item on Always sell: what its row, its tooltip, its menu and the junk line say.
Junk.HAND_WHY = "Sold whatever its kind or quality (a conjured item only once you confirm it, see chat). Applies to every copy. Never from quiver, ammo, soul or profession bags."
-- The same rule, short enough for a list row (the tooltip and menu carry HAND_WHY).
Junk.HAND_ROW = "Sold whatever its kind or quality (conjured: once you confirm)"

local function jdb() return ns.DB() end
local function Num(v) return type(v) == "number" and v == v and v or nil end

-- kept: item ids you bought back this session (never sold again until /reload).
Junk.state = { merchant = false, refused = false, waitingSaid = false, clashSaid = false, clashChecked = false, kept = {},
    -- Conjured items on Always sell the player confirmed this session, and those already named in chat this visit.
    conjuredOk = {}, conjuredSaid = {} }
Junk.session = {}             -- what Sell junk sold this session: { link, n, copper, at }

-- One paid sale into the session list (oldest dropped past SESSION_MAX);
-- the Sold list (Auction House › Sell junk) redraws from source "junk".
function Junk.AddSold(link, n, copper)
    local s = Junk.session
    s[#s + 1] = { link = link, n = n, copper = copper, at = time() }
    while #s > Junk.SESSION_MAX do table.remove(s, 1) end
    ns.Data.Changed("junk")
end

function Junk.Durations() return ns.IS_FOREVER and DURATIONS_MODERN or DURATIONS_LEGACY end
function Junk.DurationIndex()
    local i = Num(jdb().sellJunkDuration) or 1
    return math.max(1, math.min(#Junk.Durations(), math.floor(i)))
end
function Junk.DurationChoices()
    local out = {}
    for i, h in ipairs(Junk.Durations()) do out[i] = { value = i, label = h .. " h" .. (i == 1 and " (shortest)" or "") } end
    return out
end

-- The game's item facts: name, quality, max stack, sell price, class, bind
-- (nil: not in the item cache yet).
local function Facts(id)
    local fn = (C_Item and C_Item.GetItemInfo) or GetItemInfo
    if type(fn) ~= "function" then return nil end
    local v = { S.CallMulti(14, fn, id) }
    if type(v[1]) ~= "string" then return nil end
    local equip = type(v[9]) == "string" and v[9] ~= "" and v[9] ~= "INVTYPE_NON_EQUIP_IGNORE" and v[9] ~= "INVTYPE_NON_EQUIP"
    return { name = v[1], quality = Num(v[3]), stack = Num(v[8]) or 1, sell = Num(v[11]), class = Num(v[12]), sub = Num(v[13]),
        bind = Num(v[14]), slot = type(v[9]) == "string" and v[9] or nil,
        -- Gear: an equip slot, or a weapon / armor (class 2 / 4) when the slot is not said.
        gear = equip or Num(v[12]) == 2 or Num(v[12]) == 4 }
end
Junk.Facts = Facts

-- Deposit for one auction of `units` (copper) and where it came from: the
-- game's own figure when it gives one, else the share of the vendor price
-- learned from your posts (AuctionDesk), else the default share for this
-- length; none under Junk.MinDeposit() on WoW Forever (1 silver a listing,
-- whatever its stack: the game's figure is raised to it too), the last two
-- not under it on Classic Era (whose own figure is taken as it is).
function Junk.Deposit(id, units, bag, slot, facts)
    units = math.max(1, math.floor(units or 1))
    facts = facts or Facts(id)
    local idx = Junk.DurationIndex()
    local hours = Junk.Durations()[idx]
    local AH = C_AuctionHouse
    if type(AH) == "table" then
        local v
        -- [VERIFY] both answer for an item in your bags with the Auction House closed.
        if facts and (facts.stack or 1) > 1 and type(AH.CalculateCommodityDeposit) == "function" then
            v = S.Call(AH.CalculateCommodityDeposit, id, idx, units)
        elseif bag and slot and type(AH.CalculateItemDeposit) == "function" and type(ItemLocation) == "table"
            and type(ItemLocation.CreateFromBagAndSlot) == "function" then
            local ok, loc = pcall(ItemLocation.CreateFromBagAndSlot, ItemLocation, bag, slot)
            if ok and loc then v = S.Call(AH.CalculateItemDeposit, loc, idx, units) end
        end
        if Num(v) and v >= 0 then
            if ns.IS_FOREVER then v = math.max(v, Junk.MinDeposit()) end
            return v, "game"
        end
    end
    -- Classic Era: the game counts the deposit only for the item in the
    -- Auction House's sell slot, so only when that is this item.
    -- [VERIFY] the duration argument (1 / 2 / 3) on Classic Era.
    if type(CalculateAuctionDeposit) == "function" and type(GetAuctionSellItemInfo) == "function" then
        local name, _, _, _, _, _, _, _, _, sellId = S.CallMulti(10, GetAuctionSellItemInfo)
        if (Num(sellId) and sellId == id) or (not Num(sellId) and facts and name ~= nil and name == facts.name) then
            local v = S.Call(CalculateAuctionDeposit, idx, units, 1)
            if Num(v) and v >= 0 then return v, "game" end
        end
    end
    local floor = Junk.MinDeposit()
    local sell = facts and facts.sell
    if not sell or sell <= 0 then return floor, "minimum" end
    local Desk = ns.AuctionDesk
    local rate, n, hourly, source
    -- Learned without the posts that may have paid the game's minimum (AuctionDesk).
    if Desk and Desk.JunkDepositRate then rate, n, hourly = Desk.JunkDepositRate() end
    if (n or 0) > 0 then
        rate, source = hourly and hourly * hours or rate, "learned"
    else
        local fallback = Desk and Desk.DEPOSIT_FALLBACK or 0.15
        rate, source = fallback * hours / Junk.Durations()[2], "formula"
    end
    return math.max(floor, math.floor(sell * units * rate + 0.5)), source
end

-- Items the tracked craft or your profession plan uses (kept, whatever they
-- are worth). The plan is the one the AH helper searches for.
-- Built in a background job (Sell junk's sort, the tooltip's Data.Later),
-- where the plan pauses between skill points: a pause cannot cross pcall in
-- Lua 5.1, so there an error ends the job (and the sale) instead.
local function TryCall(fn, ...)
    if ns.Data.InJob() then return true, fn(...) end
    return pcall(fn, ...)
end
function Junk.BuildReagents()
    local set = {}
    local Track, P = ns.CraftTrack, ns.Professions
    local function Walk(node)
        if not node then return end
        if node.id then set[node.id] = true end
        for _, ch in ipairs(node.children or {}) do Walk(ch) end
    end
    if Track and Track.Plan then
        local ok, plan = TryCall(Track.Plan)
        if ok and plan then
            Walk(plan.root)
            for _, rg in ipairs(plan.r and plan.r.reagents or {}) do set[rg[1]] = true end
        end
    end
    if P and P.PlanFor and P.DATA then
        local prof = jdb().profPlanProf
        if not prof then
            local c = (jdb().skills or {})[ns.Gear.CharKey() or ""]
            for name in pairs(c and c.current or {}) do if P.DATA.ranks[name] then prof = name break end end
        end
        if prof then
            local ok, plan = TryCall(P.PlanFor, nil, prof)
            if ok and plan then
                for _, e in ipairs(plan.shopping or {}) do set[e.id] = true end
                for _, step in ipairs(plan.steps or {}) do
                    for _, m in ipairs(step.mats or {}) do if m.id then set[m.id] = true end end
                    for _, pr in ipairs(step.prep or {}) do if pr.item then set[pr.item] = true end end
                end
            end
        end
    end
    return set
end
-- What changes which items the plan and the tracked craft use: the craft,
-- your skills and recipes, the prices (a cheaper recipe), the chosen
-- profession and the planner's settings. Not your bags or money: a sale, a
-- loot or a vendor visit changes those and the items used stay the same.
local REAGENT_SOURCES = { "crafttrack", "prices", "skills", "crafts" }
local function SettingsKey()
    local d = jdb()
    local prof = d.profPlanProf
    local me = ns.Gear and ns.Gear.CharKey and ns.Gear.CharKey() or ""
    local from = type(d.profPlanFrom) == "table" and d.profPlanFrom[me or ""]
    local ex = {}
    for id, on in pairs(type(d.profPlanExcluded) == "table" and d.profPlanExcluded or {}) do
        if on then ex[#ex + 1] = tostring(id) end
    end
    table.sort(ex)
    return table.concat({ tostring(prof), tostring(me), tostring(d.profPlanPatterns), tostring(d.profPlanResale),
        tostring(d.profPlanBags), tostring(prof and type(d.profPlanTargets) == "table" and d.profPlanTargets[prof]),
        tostring(prof and type(from) == "table" and from[prof]), table.concat(ex, ",") }, "|")
end
function Junk.ReagentKey() return ns.Data.Key(REAGENT_SOURCES) .. "|" .. SettingsKey() end
-- The list for the current key, built here when it must be (inside a job it pauses).
function Junk.Reagents()
    return ns.Data.Memo("junk:reagents", Junk.ReagentKey(), Junk.BuildReagents)
end
-- Never built in the frame: the list for the current key, else nil and the
-- last one built (or nil) while a background job builds it; done() once it lands.
function Junk.ReagentsLater(done)
    -- The kept-ids set (built once a session) goes with it, off the hover's frame too.
    local function Build() Junk.KeepIds() return Junk.BuildReagents() end
    return ns.Data.Later("junk:reagents", Junk.ReagentKey(), Build, nil, done and function() done() end)
end

-- Item ids in any of your equipment sets.
function Junk.SetItems()
    local set, E = {}, C_EquipmentSet
    if type(E) ~= "table" or type(E.GetEquipmentSetIDs) ~= "function" or type(E.GetItemIDs) ~= "function" then return set end
    local ok, ids = pcall(E.GetEquipmentSetIDs)
    for _, sid in ipairs(ok and type(ids) == "table" and ids or {}) do
        local ok2, items = pcall(E.GetItemIDs, sid)
        for _, item in pairs(ok2 and type(items) == "table" and items or {}) do
            if Num(item) and item > 0 then set[item] = true end
        end
    end
    return set
end

-- Item ids you wear now (never sold, whatever a copy in your bags is worth).
function Junk.EquippedItems()
    local set = {}
    if type(GetInventoryItemID) ~= "function" then return set end
    for slot = 0, 19 do
        local item = Num(S.Call(GetInventoryItemID, "player", slot))
        if item and item > 0 then set[item] = true end
    end
    return set
end

-- Whether you wear this item now (20 slot reads, no list kept).
function Junk.WornNow(id)
    if type(GetInventoryItemID) ~= "function" then return false end
    for slot = 0, 19 do
        if Num(S.Call(GetInventoryItemID, "player", slot)) == id then return true end
    end
    return false
end

-- What kind of bag one bag id is (the game's bag family bits: 1 quiver,
-- 2 ammo pouch, 4 soul bag, 256 key ring, the rest profession bags; 0 a
-- plain bag); nil when the game does not say.
Junk.KEYRING = -2
function Junk.BagFamily(bag)
    if bag == Junk.KEYRING then return 256 end
    local fn = (C_Container and C_Container.GetContainerNumFreeSlots) or GetContainerNumFreeSlots
    if type(fn) ~= "function" or bag == nil then return nil end
    local _, fam = S.CallMulti(2, fn, bag)
    return Num(fam)
end

-- The item classes (Enum.ItemClass; the same numbers on both clients).
Junk.CLASS = { consumable = 0, container = 1, weapon = 2, gem = 3, armor = 4, reagent = 5, projectile = 6, tradegoods = 7,
    quiver = 11, quest = 12, key = 13, misc = 15 }
local SUB_FISHING_POLE = 20   -- weapon subclass
local SUB_MISC_REAGENT = 1    -- miscellaneous subclass "Reagent" (spell components on Classic Era)

-- Why nothing in this bag is sold, or nil: the key ring, a quiver, an ammo
-- pouch, a soul bag or any other special bag (any family bit). Not even an
-- item marked Always sell.
function Junk.BagRule(ctx)
    if not ctx then return nil end
    if ctx.bag == Junk.KEYRING then return "on your key ring" end
    local fam = ctx.bagFamily
    -- A bag slot whose bag kind the game does not say: it may be special.
    if fam == nil and ctx.bag ~= nil and ctx.slot ~= nil then
        fam = Junk.BagFamily(ctx.bag)
        if fam == nil then return "in a bag of unknown kind" end
    end
    if not fam or fam == 0 then return nil end
    if math.floor(fam / 256) % 2 == 1 then return "on your key ring" end
    if fam % 4 ~= 0 then return "in a quiver or ammo pouch" end
    if math.floor(fam / 4) % 2 == 1 then return "in a soul bag" end
    return "in a special bag"
end

-- Tools kept by item id wherever the client files them: gathering and
-- crafting tools, enchanting rods, fishing poles, and every tool a recipe in
-- the profession data needs. Built once (the data does not change).
Junk.TOOL_IDS = { 2901, 7005, 5956, 6219, 6218, 6339, 11130, 11145, 16207, 6256, 12225, 6365, 6366, 6367, 19022, 19970,
    5060,                          -- Thieves' Tools (Pick Lock)
    5175, 5176, 5177, 5178,        -- the shaman's Earth, Fire, Water and Air Totems
    6265 }                         -- Soul Shard
local toolSet
function Junk.Tools()
    if toolSet then return toolSet end
    local set = {}
    for _, id in ipairs(Junk.TOOL_IDS) do set[id] = true end
    local FG = ns.FishingGear
    for id in pairs(FG and FG.GEAR or {}) do set[id] = true end
    local P = ns.ProfessionData
    for _, r in pairs(P and P.recipes or {}) do
        for _, tid in ipairs(type(r) == "table" and r.tools or {}) do set[tid] = true end
    end
    toolSet = set
    return set
end

-- Never sold whatever its quality, by item id: what the client may file as
-- plain Miscellaneous › Junk although players use or turn it in. Light
-- Feather (a Mage and Priest spell reagent), the leatherworking scales and
-- the Darkmoon Faire turn-ins. Classic ids, the same on Forever [VERIFY].
Junk.NEVER_IDS = {
    17056,                                                          -- Light Feather
    5784, 5785, 6470, 6471, 7072, 7286, 7287, 7392, 8154, 8165, 8167, -- murloc, deviate, naga, whelp, scorpid, worn, turtle
    15408, 15412, 15414, 15415, 15416, 20498, 20500, 20501,          -- heavy scorpid, dragonscales, silithid chitin / carapaces
    4582, 5117, 5134, 11404, 11407, 19933,                          -- Darkmoon Faire: tail, plume, paw, bat eye, bear pelt, scorpid blood
}
-- Miscellaneous › Junk items a quest asks for (CMaNGOS Classic quest_template
-- ReqItemId / ReqSourceId of class 15 subclass 0, quality gray or white);
-- written by tools/gen_junk_keep.py, never edited by hand (docs/DATA.md).
-- BEGIN junk-quest-items
-- 31 items, from ClassicDB_1_12_1_z2815.sql.gz.
Junk.QUEST_IDS = {
    2725, 2728, 2730, 2732, 2734, 2735, 2738, 2740, 2742, 2744, 2745, 2748,
    2749, 2750, 2751, 2798, 4582, 4589, 5117, 5134, 8165, 8483, 9259, 11018,
    11404, 11407, 15408, 15416, 18945, 19933, 21939,
}
-- END junk-quest-items

local neverSet
function Junk.NeverSet()
    if not neverSet then
        neverSet = {}
        for _, id in ipairs(Junk.NEVER_IDS) do neverSet[id] = true end
    end
    return neverSet
end

-- Ids kept by id (built once: the data does not change), each with why:
-- the tools, the never-sell ids, every reagent of a recipe in the profession
-- data, and the quest items above. A long walk: it pauses in a job.
local keepIds
function Junk.KeepIds()
    if keepIds then return keepIds end
    local set = {}
    local P = ns.ProfessionData
    local n = 0
    for _, r in pairs(P and P.recipes or {}) do
        n = n + 1
        if n % 256 == 0 then ns.Data.Step() end
        for _, rg in ipairs(type(r) == "table" and r.reagents or {}) do
            if type(rg) == "table" and Num(rg[1]) then set[rg[1]] = "used in a recipe" end
        end
    end
    for _, id in ipairs(Junk.QUEST_IDS) do set[id] = "a quest asks for it" end
    for _, id in ipairs(Junk.NEVER_IDS) do set[id] = "used or turned in by players" end
    for id in pairs(Junk.Tools()) do set[id] = "a tool" end
    keepIds = set
    return set
end

-- What the item's tooltip says (the game's tooltip data, read only; no
-- tooltip frame is used): { use = a "Use:" line, open = locked or opens,
-- read = a readable page }, or nil when it cannot be read (no tooltip data on
-- this client, not loaded, a hidden line, only the name line).
local function Plain(t) return (t:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""):gsub("^%s+", "")) end
function Junk.TooltipFlags(id, bag, slot)
    local TI = C_TooltipInfo
    if type(TI) ~= "table" then return nil end
    local data
    if bag and slot and type(TI.GetBagItem) == "function" then
        data = S.Value(S.Call(TI.GetBagItem, bag, slot))
    elseif type(TI.GetItemByID) == "function" then
        data = S.Value(S.Call(TI.GetItemByID, id))
    end
    local lines = type(data) == "table" and data.lines or nil
    -- An item's tooltip always has more than its name (a vendor item at least
    -- its sell price): the name alone is data not all there yet.
    if type(lines) ~= "table" or #lines < 2 then return nil end
    local use = rawget(_G, "ITEM_SPELL_TRIGGER_ONUSE") or "Use:"
    local locked, opens = rawget(_G, "LOCKED") or "Locked", rawget(_G, "ITEM_OPENABLE") or "<Right Click to Open>"
    local reads = rawget(_G, "ITEM_READABLE") or "<Right Click to Read>"
    local conjured = rawget(_G, "ITEM_CONJURED") or "Conjured Item"
    local flags = {}
    for _, l in ipairs(lines) do
        if type(l) ~= "table" then return nil end
        local raw = l.leftText
        local t = S.Value(raw)
        if type(raw) ~= "nil" and type(t) ~= "string" then return nil end
        if t then
            t = Plain(t)
            if t:sub(1, #use) == use then flags.use = true end
            if t == locked or t == opens then flags.open = true end
            if t == reads then flags.read = true end
            if t == conjured then flags.conjured = true end
            -- Food and drink say so on their "Use:" line [VERIFY: the wording in other languages].
            if t:find("while eating", 1, true) or t:find("while drinking", 1, true) then flags.food = true end
        end
    end
    return flags
end

-- Whether an item is conjured (the game's tooltip says "Conjured Item"):
-- true / false, nil when the tooltip cannot be read.
function Junk.Conjured(id, bag, slot)
    local flags = Junk.TooltipFlags(id, bag, slot)
    if not flags then return nil end
    return flags.conjured == true
end

-- Food or drink: the game's class (consumable) and subclass (Food & Drink), or
-- its tooltip ("while eating" / "while drinking"). flags: TooltipFlags, read once.
local SUB_FOOD_DRINK = 5
function Junk.FoodOrDrink(f, flags)
    if f and f.class == Junk.CLASS.consumable and f.sub == SUB_FOOD_DRINK then return true end
    return flags ~= nil and flags.food == true
end

-- A white item is judged by its price only when it is plain vendor trash:
-- miscellaneous, subclass Junk, not gear, not kept by id (a tool, a recipe
-- reagent, a quest item, Light Feather, scales, Darkmoon turn-ins), nothing
-- that opens (a lockbox, a bag of loot), nothing to read, no "Use:" line, and
-- a tooltip that could be read. Returns why it is kept, or nil. Every other
-- white is kept: recipes, pets, toys, armor kits, glyphs, holiday items,
-- containers and any class the client numbers differently.
function Junk.WhiteKeep(id, f, sf, ctx)
    if f.class ~= Junk.CLASS.misc or f.sub ~= 0 or f.gear then return "white, but not vendor trash" end
    local byId = Junk.KeepIds()[id]
    if byId then return byId end
    if sf and sf.openable then return "it opens (a lockbox or a bag of loot)" end
    local tf = Junk.TooltipFlags(id, ctx and ctx.bag, ctx and ctx.slot)
    if not tf then return "white: its tooltip could not be read" end
    if tf.open then return "it opens (a lockbox or a bag of loot)" end
    if tf.read then return "white with a page to read" end
    if tf.use then return "white with a Use: effect" end
    return nil
end

-- A grey that opens (a junkbox, a lockbox): kept, read from the bag slot and
-- the same tooltip data as a white's. A grey whose tooltip has no such line
-- sells as before; one that cannot be read is kept only when it looks
-- openable: a container, or a box by its name (English names only; the slot's
-- own "has loot" flag above covers every language).
local BOX_WORDS = { "lockbox", "junkbox", "locked", "chest", "strongbox", "coffer", "crate", "footlocker" }
function Junk.LooksOpenable(f)
    if f.class == Junk.CLASS.container then return true end
    local name = type(f.name) == "string" and f.name:lower() or ""
    for _, w in ipairs(BOX_WORDS) do
        if name:find(w, 1, true) then return true end
    end
    return false
end
function Junk.GreyKeep(id, f, sf, ctx)
    if sf and sf.openable then return "it opens (a lockbox or a bag of loot)" end
    local tf = Junk.TooltipFlags(id, ctx and ctx.bag, ctx and ctx.slot)
    if tf then
        if tf.open then return "it opens (a lockbox or a bag of loot)" end
        return nil
    end
    if Junk.LooksOpenable(f) then return "grey that may open: its tooltip could not be read" end
    return nil
end

-- Can this class ever use this gear (once trained, at any level)? Weapon
-- skills and armor by class (Classic 1.12; WoW Forever adds druid polearms and
-- rogue one-handed axes, docs/DATA.md). true / false, or nil when the class or
-- the item kind is unknown: nil and true keep the item, only a known false lets
-- prices decide. Keyed by weapon / armor subclass.
local CLASS_WEAPONS = {
    WARRIOR = { [0]=1, [1]=1, [2]=1, [3]=1, [4]=1, [5]=1, [6]=1, [7]=1, [8]=1, [10]=1, [13]=1, [15]=1, [16]=1, [18]=1 },
    PALADIN = { [0]=1, [1]=1, [4]=1, [5]=1, [6]=1, [7]=1, [8]=1 },
    HUNTER  = { [0]=1, [1]=1, [2]=1, [3]=1, [6]=1, [7]=1, [8]=1, [10]=1, [13]=1, [15]=1, [16]=1, [18]=1 },
    ROGUE   = { [2]=1, [3]=1, [4]=1, [7]=1, [13]=1, [15]=1, [16]=1, [18]=1 },
    PRIEST  = { [4]=1, [10]=1, [15]=1, [19]=1 },
    SHAMAN  = { [0]=1, [1]=1, [4]=1, [5]=1, [10]=1, [13]=1, [15]=1 },
    MAGE    = { [7]=1, [10]=1, [15]=1, [19]=1 },
    WARLOCK = { [7]=1, [10]=1, [15]=1, [19]=1 },
    DRUID   = { [4]=1, [5]=1, [10]=1, [13]=1, [15]=1 },
}
local FOREVER_WEAPONS = { DRUID = { [6] = 1 }, ROGUE = { [0] = 1 } }
-- Armor subclass: 1 cloth (everyone), 2 leather, 3 mail, 4 plate, 6 shield, 7 libram, 8 idol, 9 totem.
local CLASS_ARMOR = {
    WARRIOR = { [2]=1, [3]=1, [4]=1, [6]=1 }, PALADIN = { [2]=1, [3]=1, [4]=1, [6]=1, [7]=1 },
    HUNTER = { [2]=1, [3]=1 }, ROGUE = { [2]=1 }, PRIEST = {}, SHAMAN = { [2]=1, [3]=1, [6]=1, [9]=1 },
    MAGE = {}, WARLOCK = {}, DRUID = { [2]=1, [8]=1 },
}
local ANY_WEAPON = { [14] = true, [20] = true }   -- miscellaneous, fishing pole
local ANY_ARMOR = { [0] = true, [1] = true, [5] = true }   -- rings, necks, trinkets, held items, cloth, cosmetic
local KNOWN_WEAPON = { [0]=1, [1]=1, [2]=1, [3]=1, [4]=1, [5]=1, [6]=1, [7]=1, [8]=1, [10]=1, [13]=1, [15]=1, [16]=1, [18]=1, [19]=1 }
local KNOWN_ARMOR = { [2]=1, [3]=1, [4]=1, [6]=1, [7]=1, [8]=1, [9]=1 }
Junk.CLASS_WEAPONS, Junk.CLASS_ARMOR, Junk.FOREVER_WEAPONS = CLASS_WEAPONS, CLASS_ARMOR, FOREVER_WEAPONS

local function MyClassFile()
    local _, file = S.CallMulti(2, UnitClass, "player")
    file = S.Value(file)
    return type(file) == "string" and file or nil
end
function Junk.ClassCanUse(f, classFile)
    local c, sub, C = f.class, f.sub, Junk.CLASS
    if c ~= C.weapon and c ~= C.armor then return true end
    if type(sub) ~= "number" then return nil end
    if c == C.weapon and ANY_WEAPON[sub] then return true end
    if c == C.armor and ANY_ARMOR[sub] then return true end
    local file = classFile or MyClassFile()
    if not file or not CLASS_WEAPONS[file] then return nil end
    if c == C.weapon then
        if not KNOWN_WEAPON[sub] then return nil end
        if CLASS_WEAPONS[file][sub] then return true end
        local extra = ns.IS_FOREVER and FOREVER_WEAPONS[file]
        return (extra and extra[sub]) and true or false
    end
    if not KNOWN_ARMOR[sub] then return nil end
    return CLASS_ARMOR[file][sub] and true or false
end

-- Why an item is of a kind players keep and use, whatever the prices say,
-- or nil: consumables, ammo, reagents, trade goods and every profession
-- material, keys, fishing gear, gear that is not grey. q: the item's quality.
function Junk.KeptKind(id, f, q, ctx)
    local c, sub, C = f.class, f.sub, Junk.CLASS
    if c == nil then return "item type unknown" end
    if c == C.projectile then return "ammo" end
    if c == C.consumable then return "food, drink, potion or other consumable" end
    if c == C.reagent or (c == C.misc and sub == SUB_MISC_REAGENT) then return "reagent" end
    if c == C.tradegoods or c == C.gem then return "trade goods (profession material)" end
    if c == C.key then return "key" end
    local FG = ns.FishingGear
    if (c == C.weapon and sub == SUB_FISHING_POLE) or (FG and ((FG.GEAR and FG.GEAR[id]) or (FG.LURES and FG.LURES[id]))) then
        return "fishing gear"
    end
    if c == C.quiver then return "quiver or ammo pouch" end
    -- Gear your class can never use is judged by price like anything else; unknown stays kept.
    if f.gear and q >= 1 and Junk.ClassCanUse(f) ~= false then return "gear you could use" end
    return nil
end

-- The best quality Sell junk may sell (sellJunkQuality): 0 = gray only
-- (the default since 0.34.4), 1 = gray and white; anything else gray only.
Junk.QUALITY_CHOICES = { { value = "white", label = "Gray and white" }, { value = "gray", label = "Gray only" } }
function Junk.QualityCap()
    return jdb().sellJunkQuality == "white" and 1 or 0
end

-- What one bag slot says about itself: quest item, in a set, refundable,
-- locked, no value, bound, stack size.
local function SlotFacts(bag, slot)
    local out = {}
    local C = C_Container or {}
    local info = S.Call(C.GetContainerItemInfo or GetContainerItemInfo, bag, slot)
    if type(info) == "table" then
        out.locked = S.Value(info.isLocked) == true
        out.noValue = S.Value(info.hasNoValue) == true
        out.n = Num(S.Value(info.stackCount))
        out.quality = Num(S.Value(info.quality))
        out.openable = S.Value(info.hasLoot) == true
    end
    -- Whether it is a quest item: true / false only from a readable yes or
    -- no; anything else is unknown (questHidden), so the item is kept, Always
    -- sell too. C_Container's call (always a table, isQuestItem a boolean):
    -- no answer, an error, a secret or a value that is not a yes / no is
    -- unknown. The old global call (only when C_Container has none) may give
    -- nil for an ordinary item [VERIFY]: nil and no quest ID count as "no"
    -- there (questSoft), except for an Always sell item of unknown class,
    -- which needs a readable no; an error, a secret or another value is
    -- unknown. A game with neither call gives no answer at all here.
    local function Answer(isQuest, questID)
        if S.IsSecret(isQuest) or S.IsSecret(questID) then return nil end
        if type(isQuest) ~= "boolean" then return nil end
        if questID ~= nil and type(questID) ~= "number" then return nil end
        return isQuest or Num(questID) ~= nil
    end
    local questFn = C.GetContainerItemQuestInfo
    if type(questFn) == "function" then
        local ok, q = pcall(questFn, bag, slot)
        local known
        if ok and type(q) == "table" then known = Answer(q.isQuestItem, q.questID) end
        if known == nil then out.questHidden = true else out.quest = known end
    elseif type(GetContainerItemQuestInfo) == "function" then
        local ok, isQuest, questID = pcall(GetContainerItemQuestInfo, bag, slot)
        local known
        if ok then
            known = Answer(isQuest, questID)
            if known == nil and isQuest == nil and questID == nil then known, out.questSoft = false, true end
        end
        if known == nil then out.questHidden = true else out.quest = known end
    end
    local setFn = C.GetContainerItemEquipmentSetInfo or GetContainerItemEquipmentSetInfo
    if type(setFn) == "function" then out.inSet = (S.Call(setFn, bag, slot)) == true end
    local buy = C.GetContainerItemPurchaseInfo or GetContainerItemPurchaseInfo
    if type(buy) == "function" then
        local a, _, c = S.CallMulti(3, buy, bag, slot, false)
        local refund = type(a) == "table" and Num(S.Value(a.refundSeconds)) or Num(c)
        out.refund = (refund or 0) > 0
    end
    local bound = ns.Utils.SlotBound(bag, slot)
    out.bound, out.boundKnown = bound == true, bound ~= nil
    return out
end
Junk.SlotFacts = SlotFacts

-- The random suffix of an item link (its 7th itemstring field), nil without one.
function Junk.RandomSuffix(link)
    local str = type(link) == "string" and link:match("item:([%-%d:]+)")
    if not str then return nil end
    local n = 0
    for field in (str .. ":"):gmatch("([^:]*):") do
        n = n + 1
        if n == 7 then
            local v = tonumber(field)
            return (v and v ~= 0) and v or nil
        end
    end
    return nil
end

-- How much older than the last full scan's end a price from that scan can
-- be (its read takes a while; the next full scan can go 15 min later).
Junk.SCAN_SLACK = 900
-- Whether an Auction House price (SaleValue's info) is too old to sell on:
-- older than the last full scan of this realm-faction (less SCAN_SLACK),
-- older than sellJunkScanHours, of unknown age, or stale.
function Junk.PriceTooOld(sv)
    local t = sv and Num(sv.t)
    if not t or sv.stale then return true end
    local H = ns.AHHelper
    local scan = H and type(H.LastFullScan) == "function" and H.LastFullScan() or nil
    local hours = Num(jdb().sellJunkScanHours) or 12
    if t < time() - hours * 3600 then return true end
    return scan ~= nil and t < scan - Junk.SCAN_SLACK
end

-- Whether one item is junk: "junk", "keep" or "unknown" (never sold), and
-- info { vendor, p, net (AH per unit after the cut and the deposit's share),
-- deposit, units, why, mark }. ctx (optional) for a bag slot: { bag, slot,
-- units (all you hold of it), facts = SlotFacts, reagents, sets }; without
-- it the item as a whole (tooltips).
function Junk.Classify(id, ctx)
    ctx = ctx or {}
    local d = jdb()
    local info = {}
    local mark = type(d.sellJunkMarks) == "table" and d.sellJunkMarks[id] or nil
    info.mark = mark
    if mark == "never" then info.why = "marked never sell" return "keep", info end
    if Junk.state.kept[id] then info.why = "you bought it back this session" return "keep", info end
    local f = Facts(id)
    if not f then info.why = "not loaded yet" return "unknown", info end
    local sf = ctx.facts or {}
    info.vendor = f.sell
    if not f.sell or f.sell <= 0 or sf.noValue then info.vendor = nil info.why = "no vendor price" return "keep", info end
    if f.bind == 4 or f.class == 12 or sf.quest then info.why = "quest item" return "keep", info end
    -- Whether it is a quest item cannot be told (the bag slot's answer hidden
    -- by the game; or no answer, and the bind or the class unknown): kept, an
    -- Always sell mark too.
    if sf.questHidden or (sf.quest == nil and (f.bind == nil or f.class == nil))
        or (mark == "always" and f.class == nil and sf.questSoft) then
        info.why = "may be a quest item (the game does not say)" return "keep", info
    end
    if sf.inSet or (ctx.sets or Junk.SetItems())[id] then info.why = "in an equipment set" return "keep", info end
    if sf.refund then info.why = "can still be returned for a refund" return "keep", info end
    if (ctx.reagents or Junk.Reagents())[id] then info.why = "used by your profession plan or tracked craft" return "keep", info end
    local Loot = ns.Loot
    if Loot and type(Loot.Wish) == "function" then
        local ok, wished = pcall(Loot.Wish, id)
        if ok and wished then info.why = "on your wishlist" return "keep", info end
    end
    if (ctx.equipped or Junk.EquippedItems())[id] then info.why = "you are wearing one" return "keep", info end
    -- Quality from the game; unknown is never sold, marked or not.
    local q = f.quality
    if q == nil then q = sf.quality end
    if q == nil then info.why = "quality unknown" return "unknown", info end
    if q >= 3 and not d.sellJunkRare then info.why = "Rare or better" return "keep", info end
    local bagWhy = Junk.BagRule(ctx)
    if bagWhy then info.why = bagWhy return "keep", info end
    -- "Always sell", set by hand for this very item (its menu, the list, the
    -- command), is the one thing that lets a kept kind or a better quality be sold.
    local hand = mark == "always"
    -- Conjured items and food or drink, whatever the class and quality read
    -- say: never sold without Always sell on that very item. A conjured one
    -- needs the player's confirm in chat too, each session. A tooltip that
    -- cannot be read (conjured unknown) counts as conjured for a consumable or
    -- an item of unknown class.
    local flags = Junk.TooltipFlags(id, ctx.bag, ctx.slot)
    local conjured
    if flags then conjured = flags.conjured == true
    elseif f.class ~= nil and f.class ~= Junk.CLASS.consumable then conjured = false end
    if conjured ~= false then
        if conjured and not hand then info.why = "conjured item" return "keep", info end
        if hand and not Junk.state.conjuredOk[id] then
            info.why, info.confirm = Junk.CONJURED_WHY, "conjured"
            return "keep", info
        end
    end
    if not hand and Junk.FoodOrDrink(f, flags) then info.why = "food or drink" return "keep", info end
    if not hand then
        local kind = Junk.KeptKind(id, f, q, ctx)
        if kind then info.why = kind return "keep", info end
        if q == 1 then
            local why = Junk.WhiteKeep(id, f, sf, ctx)
            if why then info.why = why return "keep", info end
        elseif q == 0 then
            local why = Junk.NeverSet()[id] and "used or turned in by players" or Junk.GreyKeep(id, f, sf, ctx)
            if why then info.why = why return "keep", info end
        end
        if q > Junk.QualityCap() then
            info.why = Junk.QualityCap() == 0 and "not grey (Sell junk: gray only)" or "better than white"
            return "keep", info
        end
    end
    local grey = q == 0
    -- Bound to you and not grey: no auction to weigh it against (a quest
    -- reward kept for later, say), so it stays; "Always sell" too.
    if not grey and (f.bind == 1 or sf.bound) then info.why = "bound to you: no auction to compare" return "keep", info end
    -- Gear that can be bound (bind on equip / use, or not said) when the game
    -- does not say whether this one is (Classic Era has no C_Item.IsBound):
    -- it may have been worn, so it stays.
    if not grey and f.gear and f.bind ~= 0 then
        local known
        if ctx.bag and ctx.slot then known = sf.boundKnown else known = ns.Utils.CanTellBound() end
        if not known then info.why = "may be bound to you (the game does not say)" return "keep", info end
    end
    if hand then info.why = Junk.HAND_WHY return "junk", info end
    -- A random suffix ("of the Monkey"): prices are kept per item, not per
    -- suffix, so a dear suffix would be weighed with a cheap one's price.
    if not grey and ctx.link and Junk.RandomSuffix(ctx.link) then
        info.why = "random enchantment: no price for this one" return "unknown", info
    end
    local _, _, sv = Market.SaleValue(id, { grey = true })
    if not (sv and sv.p) then
        if grey and d.sellJunkGrayNoData then info.why = "grey, never seen on the Auction House" return "junk", info end
        info.why = "no Auction House price" return "unknown", info
    end
    -- One auction of the stack you hold (at most a full stack) pays one deposit.
    local units = math.max(1, math.min(math.floor(ctx.units or 1), f.stack or 1))
    local dep, depFrom = Junk.Deposit(id, units, ctx.bag, ctx.slot, f)
    info.p, info.units, info.deposit, info.depositFrom, info.t = sv.p, units, dep, depFrom, sv.t
    info.net = sv.p * (1 - Market.CUT) - dep / units
    -- A price older than the last full scan (the item was not in it) or
    -- than sellJunkScanHours, of unknown age, or marked stale: the market
    -- may have moved, so its value is unknown. A grey follows the "never
    -- seen" setting, and only when even that old price says junk.
    -- The newest look is a partial scan's (read only in part: its lowest can
    -- be too high, and a cheaper one may not have been read): unknown, never
    -- sold on it, a grey too.
    local look = ns.Prices.Entry and ns.Prices.Entry(id)
    if type(look) == "table" and look.b == 2 then
        info.why = "price from a partial scan"
        return "unknown", info
    end
    if Junk.PriceTooOld(sv) then
        info.why = "price too old"
        if grey and d.sellJunkGrayNoData and f.sell >= info.net then return "junk", info end
        return "unknown", info
    end
    if f.sell >= info.net then info.why = "the vendor pays more" return "junk", info end
    info.why = "the Auction House pays more"
    return "keep", info
end

-- Your bags, slot by slot: junk to sell (cheapest stack first, so the
-- vendor's buyback keeps the dearest), and how many units were left out
-- because their value is unknown. { bag, slot, id, link, n, vendor, total }.
-- The lists a vendor visit keeps (plan and tracked-craft materials, set
-- items, worn items): the plan list is the memo keyed on what changes the
-- plan (Junk.ReagentKey: not bags or money, so a sale never rebuilds it);
-- the set and worn lists are read again when the game says your equipment or
-- sets changed (gearDirty, from the events). Built in the visit's background
-- job, where the plan pauses between skill points.
function Junk.VisitLists(old)
    local l = old or {}
    l.reagents = Junk.Reagents()
    Junk.KeepIds()
    if not old or l.gearDirty then l.sets, l.equipped, l.gearDirty = Junk.SetItems(), Junk.EquippedItems(), nil end
    return l
end

-- Your bags, slot by slot (see above). Each slot is one step of a job
-- (Data.Step): its tooltip data and price lookups take a while.
function Junk.List(lists)
    local reagents = lists and lists.reagents or Junk.Reagents()
    local sets = lists and lists.sets or Junk.SetItems()
    local equipped = lists and lists.equipped or Junk.EquippedItems()
    local units, slots, families = {}, {}, {}
    ns.Utils.EachBagSlot(function(bag, slot, link)
        local id = tonumber(link:match("item:(%d+)"))
        if not id then return end
        local n, counted = ns.Utils.SlotCount(bag, slot)
        units[id] = (units[id] or 0) + n
        if families[bag] == nil then families[bag] = Junk.BagFamily(bag) or false end
        slots[#slots + 1] = { bag = bag, slot = slot, id = id, link = link, n = n, counted = counted }
    end)
    local out, unknown = {}, 0
    for _, e in ipairs(slots) do
        ns.Data.Step()
        local sf = SlotFacts(e.bag, e.slot)
        local verdict, info = Junk.Classify(e.id, { bag = e.bag, slot = e.slot, link = e.link, units = units[e.id], facts = sf,
            reagents = reagents, sets = sets, equipped = equipped, bagFamily = families[e.bag] or nil })
        if verdict == "junk" then
            e.vendor, e.total = info.vendor, info.vendor * e.n
            out[#out + 1] = e
        elseif info.confirm == "conjured" then
            Junk.SayConjured(e.id, e.link)
        elseif verdict == "unknown" then
            unknown = unknown + e.n
            -- Not in the item cache: ask for it, a later re-count may find it junk.
            if info.why == "not loaded yet" and C_Item and type(C_Item.RequestLoadItemDataByID) == "function" then
                pcall(C_Item.RequestLoadItemDataByID, e.id)
            end
        end
    end
    table.sort(out, function(a, b)
        if a.total ~= b.total then return a.total < b.total end
        if a.bag ~= b.bag then return a.bag < b.bag end
        return a.slot < b.slot
    end)
    return out, unknown
end

-- The scan gate: true when a full scan of this realm-faction was read whole
-- within sellJunkScanHours; and its time (nil: none known).
function Junk.ScanGate()
    local H = ns.AHHelper
    local t = H and type(H.LastFullScan) == "function" and H.LastFullScan() or nil
    local hours = Num(jdb().sellJunkScanHours) or 12
    if not t then return false, nil end
    return time() - t <= hours * 3600, t
end

local function HoursAgo(t)
    local h = math.floor((time() - t) / 3600)
    return h < 1 and "under 1 h ago" or (h .. " h ago")
end
Junk.HoursAgo = HoursAgo

function Junk.StatusText()
    local d = jdb()
    local ok, t = Junk.ScanGate()
    local scan = t and ("last full scan " .. HoursAgo(t)) or "no full scan of this realm yet"
    if not d.sellJunk then return "Off  ·  " .. scan end
    if ok then return Style.HEX.good .. "Sells at the next vendor|r  ·  " .. scan end
    return Style.HEX.gold .. "Waiting for a full Auction House scan|r  ·  " .. scan .. " (needs one within "
        .. (Num(d.sellJunkScanHours) or 12) .. " h)"
end

function Junk.MerchantOpen() return Junk.state.merchant == true end

---------------------------------------------------------------------------
-- Selling
---------------------------------------------------------------------------
local run                       -- the sale in progress, nil when none
local selling, refusedNow       -- inside our own sale call; the game refused that call
local lastUseAt                 -- GetTime() of our last sale call
-- A refusal (ADDON_ACTION_BLOCKED / FORBIDDEN naming TALOD) up to this many
-- seconds after a sale call is that call's: the game may say it a frame later.
Junk.REFUSAL_WINDOW = 2

local MERCHANT_TYPE = (Enum and Enum.PlayerInteractionType and Enum.PlayerInteractionType.Merchant) or 5

-- One sale: true when the call went through (the money comes later, or not).
local function UseSlot(bag, slot)
    local use = (C_Container and C_Container.UseContainerItem) or UseContainerItem
    if type(use) ~= "function" then return false end
    selling, refusedNow = true, false
    lastUseAt = GetTime()
    local ok = pcall(use, bag, slot)
    selling = false
    return ok and not refusedNow
end

local function Money() return Num(S.Call(GetMoney)) end

-- Windows where using a bag item puts it somewhere (or that mean no vendor
-- is in front of you): while one is open nothing is sold.
local OTHER_WINDOWS = { "TradeFrame", "SendMailFrame", "MailFrame", "BankFrame", "GuildBankFrame", "AuctionFrame",
    "AuctionHouseFrame" }
local function Shown(name)
    local f = _G[name]
    if type(f) ~= "table" or type(f.IsShown) ~= "function" then return false end
    local ok, v = pcall(f.IsShown, f)
    return ok and S.Value(v) == true
end

-- The second gate, right before every sale (besides our MERCHANT_SHOW
-- flag): Sell junk still on, the game says a vendor is open (the merchant
-- interaction, else its window), nothing on the cursor, no spell waiting for
-- an item target, no trade, mail, bank or auction window. Otherwise a "use"
-- could equip or hand over an item, or put a spell (Disenchant, an enchant,
-- a stone, a poison) on it. Returns false and why.
function Junk.SafeToSell()
    if not Junk.state.merchant then return false, "closed" end
    if not jdb().sellJunk then return false, "off" end
    local PIM = C_PlayerInteractionManager
    if type(PIM) == "table" and type(PIM.IsInteractingWithNpcOfType) == "function" then
        if S.Value(S.Call(PIM.IsInteractingWithNpcOfType, MERCHANT_TYPE)) ~= true then return false, "no vendor" end
    elseif not Shown("MerchantFrame") then
        return false, "no vendor"
    end
    if type(CursorHasItem) == "function" and S.Value(S.Call(CursorHasItem)) then return false, "cursor" end
    -- An unknown answer (secret) counts as a spell waiting: never sell then.
    -- Each asked on its own (a missing one never skips the other).
    local function Waiting(fn)
        if type(fn) ~= "function" then return false end
        local v, secret = S.Call(fn)
        return secret or (v ~= false and v ~= nil)
    end
    if Waiting(SpellIsTargeting) then return false, "targeting" end
    if Waiting(CursorHasSpell) then return false, "targeting" end
    for _, name in ipairs(OTHER_WINDOWS) do
        if Shown(name) then return false, "window" end
    end
    return true
end

-- Whether a sold slot no longer holds what we sold (then the sale went through).
local function SlotGone(p)
    local C = C_Container or {}
    local link = S.Call(C.GetContainerItemLink or GetContainerItemLink, p.bag, p.slot)
    -- The same item read without its name (a cold item cache) is not gone.
    if not ns.SameItem(link, p.link) then return true end
    return ns.Utils.SlotCount(p.bag, p.slot) ~= p.n
end

-- Notes the sales whose slot has emptied (once gone, always gone: an item
-- bought back into that slot later is not our sale undone).
local function Watch(r)
    for _, p in ipairs(r.pending) do
        if not p.gone and SlotGone(p) then p.gone = true end
    end
end

-- The next pass: the junk in your bags now that was there when the vendor
-- opened (the same slot and item; an item that was not loaded yet then is
-- in it too), minus slots given up on. Never an item bought or bought back
-- during the visit: a slot we sold from that holds the item again was
-- bought back, and that item is kept for the session. Returns the junk
-- units left (of those slots).
local UNCOUNTED = "?"    -- run.present: the game did not say the slot's count
local function NewQueue(r, list, unknown)
    Watch(r)
    local sold = {}
    for _, p in ipairs(r.pending) do if p.gone then sold[p.key] = true end end
    r.queue, r.i, r.unknown = {}, 1, unknown
    local count = 0
    r.grown, r.uncounted = 0, 0
    for _, e in ipairs(list) do
        local key = e.bag .. ":" .. e.slot .. ":" .. ns.ItemKey(e.link)
        local start = r.present[key]
        if sold[key] then
            Junk.state.kept[e.id] = true
        elseif start and (start == UNCOUNTED or e.counted == false) then
            -- The game did not say how many (at the start or now): whether
            -- bought units merged in cannot be told, so the slot stays.
            r.uncounted = r.uncounted + e.n
        elseif type(start) == "number" and e.n > start then
            -- Units bought at this vendor stacked onto it: the whole stack stays.
            r.grown = r.grown + e.n
        elseif start then
            -- The lowest count seen is the one compared: a stack split and
            -- then grown again (bought units merged in) still stays.
            if type(start) == "number" and e.n < start then r.present[key] = e.n end
            count = count + e.n
            if (r.tries[key] or 0) < Junk.MAX_TRIES and not r.failed[key] then
                e.key = key
                r.queue[#r.queue + 1] = e
            end
        end
    end
    return count
end

function Junk.Running() return run ~= nil end
function Junk.Run() return run end

-- Sorting your bags (the plan list, then every slot) is a background job:
-- with a big profession plan or many items it takes tens of ms, more than a
-- frame may. Nothing is sold until the whole list is sorted; r.sorted holds
-- it then ({ list, unknown }), and the step builds the queue from it.
Junk.SORT_JOB = "junk:sort"
-- The first slice is short: it lands in or right after the frame the game
-- builds its own merchant window in. Later slices take the shared budget.
-- Keyed on the frame's time, so a slice in the open frame itself counts.
Junk.SORT_FIRST_MS = 1
local function SortBags(r)
    r.sorting, r.sorted, r.askedSort = true, nil, true
    local firstAt
    ns.Data.Background(Junk.SORT_JOB, function()
        if run ~= r then return end
        r.lists = Junk.VisitLists(r.lists)
        local list, unknown = Junk.List(r.lists)
        if run == r then r.sorted = { list = list, unknown = unknown } end
    end, nil, { early = true, done = function() r.sorting = nil end, budget = function()
        local now = GetTime()
        firstAt = firstAt or now
        if now == firstAt then return Junk.SORT_FIRST_MS end
        return nil
    end })
end
Junk.SortBags = SortBags

-- Starts a sale (at the vendor window): only what is in the bags is read
-- now, the rest in the background. Selling begins once that is done.
function Junk.Start(mode)
    if run then return false end
    run = { mode = mode, tries = {}, failed = {}, pending = {}, deltas = {}, present = {}, received = 0, units = 0,
        gap = Junk.PASS_GAP, flat = 0, money = Money(), started = GetTime(), first = true, queue = {}, i = 1 }
    -- What is in the bags now, with each slot's count: the only slots this
    -- visit may sell, and never once the stack has grown (bought units merged in).
    ns.Utils.EachBagSlot(function(bag, slot, link)
        local n, counted = ns.Utils.SlotCount(bag, slot)
        -- Keyed by the item string: the same item read with or without its name.
        run.present[bag .. ":" .. slot .. ":" .. ns.ItemKey(link)] = counted and n or UNCOUNTED
    end)
    SortBags(run)
    return true
end

local function Report(r)
    local stayed = r.stayed or 0
    if r.units > 0 then
        local line = string.format("%d junk item%s sold for %s", r.units, r.units == 1 and "" or "s", ns.Coins(r.received))
        if (r.unknown or 0) > 0 then line = line .. string.format(" (%d kept: value unknown)", r.unknown) end
        if (r.grown or 0) > 0 then line = line .. string.format(" (%d kept: you added to the stack)", r.grown) end
        if (r.uncounted or 0) > 0 then line = line .. string.format(" (%d kept: count unknown)", r.uncounted) end
        if stayed > 0 then line = line .. string.format(" (%d the vendor did not take)", stayed) end
        ns.Print(line .. "." .. Junk.ListLink() .. " " .. Junk.BUYBACK_NOTE)
    elseif stayed > 0 and r.attempted then
        ns.Print(string.format("Sell junk: the vendor took nothing (%d item%s stayed).", stayed, stayed == 1 and "" or "s"))
    end
end

-- Ends the sale; the chat line follows once the money for it is in (or
-- REPORT_WAIT s later: a sale the server dropped never pays).
local REPORT_WAIT = 1.5
local function Stop(why)
    local r = run
    if not r then return end
    run = nil
    if r.sorting then ns.Data.Cancel(Junk.SORT_JOB) r.sorting = nil end
    -- Stopped before its first sale: nothing to report (the last report stays).
    if r.first then return end
    r.stopped, r.endedAt = why, GetTime()
    r.reportAt = GetTime() + REPORT_WAIT
    Junk.last = r
end
Junk.Stop = Stop

-- Money in, matched to our own sales whose slot has emptied (one sale,
-- several, or all of them). Money that matches nothing yet waits (the bag
-- may show the item gone a moment after the money); money that never
-- matches (another addon selling, a refund) is never counted, and a sale
-- whose item is still in its slot is never paid.
local function Match(open, delta)
    for _, p in ipairs(open) do if p.expect == delta then return { p } end end
    if #open > 10 then return nil end
    for mask = 1, 2 ^ #open - 1 do
        local sum, set, m = 0, {}, mask
        for k = 1, #open do
            if m % 2 == 1 then sum = sum + open[k].expect set[#set + 1] = open[k] end
            m = math.floor(m / 2)
        end
        if sum == delta then return set end
    end
    return nil
end

local function Settle(r)
    if #r.deltas == 0 then return end
    Watch(r)
    local i = 1
    while i <= #r.deltas do
        local open = {}
        for _, p in ipairs(r.pending) do if p.gone and not p.paid then open[#open + 1] = p end end
        local pick = #open > 0 and Match(open, r.deltas[i]) or nil
        if pick then
            table.remove(r.deltas, i)
            for _, p in ipairs(pick) do
                p.paid = true
                Junk.state.confirmed = true
                r.received = r.received + p.expect
                r.units = r.units + p.n
                Junk.AddSold(p.link, p.n, p.expect)
            end
        else
            i = i + 1
        end
    end
end
Junk.Settle = Settle

-- At the report: money still unmatched against sales whose slots emptied
-- but that were paid less than their sell price (a damaged item: the repair
-- cost comes off). Smallest amounts first, each goes to the one emptied sale
-- it can only be (or to the several whose money came in one change), and
-- only when nothing else could be it: never more than the sales' sell
-- prices, never under SHORT_FLOOR of them, never a sale still in its slot.
-- When two different sales (or sets) fit, or another amount could be the
-- same sale's, nothing is claimed: money from another addon selling at the
-- same vendor is never counted as ours. Counted at what the game paid.
local SHORT_MAX = 10      -- emptied, unpaid sales weighed together at most
-- A damaged item still pays at least this share of its sell price
-- [VERIFY: the lowest payout of a broken item on Forever / Era].
local SHORT_FLOOR = 0.1
local function ShortFits(d, sum) return d < sum and d >= sum * SHORT_FLOOR end
-- Sales the game pays alike (same item, count and price): either is right.
local function SaleClass(p) return tostring(ns.ItemKey(p.link)) .. "|" .. tostring(p.n) .. "|" .. tostring(p.expect) end

local function ShortOpen(r)
    local open = {}
    for _, p in ipairs(r.pending) do
        if p.gone and not p.paid and #open < SHORT_MAX then open[#open + 1] = p end
    end
    return open
end

-- The sales amount d (at r.deltas[at]) can only be, or nil.
local function ShortPick(r, open, d, at)
    -- Other positive amounts that one sale of this class could also be.
    local function Rivals(class, expect)
        local n = 0
        for j, d2 in ipairs(r.deltas) do
            if j ~= at and d2 > 0 and ShortFits(d2, expect) then n = n + 1 end
        end
        return n
    end
    local class, first, count = nil, nil, 0
    for _, p in ipairs(open) do
        if ShortFits(d, p.expect) then
            local k = SaleClass(p)
            if class and k ~= class then return nil end        -- two different sales fit
            class, first = k, first or p
        end
    end
    if class then
        for _, p in ipairs(open) do if SaleClass(p) == class then count = count + 1 end end
        if Rivals(class, first.expect) + 1 > count then return nil end
        return { first }
    end
    -- Several sales paid in one change: one set of sales, alike or not.
    local found, sig
    for mask = 1, 2 ^ #open - 1 do
        local sum, set, keys, m = 0, {}, {}, mask
        for k = 1, #open do
            if m % 2 == 1 then
                sum = sum + open[k].expect
                set[#set + 1] = open[k]
                keys[#keys + 1] = SaleClass(open[k])
            end
            m = math.floor(m / 2)
        end
        if #set >= 2 and ShortFits(d, sum) then
            table.sort(keys)
            local this = table.concat(keys, "~")
            if sig and this ~= sig then return nil end
            found, sig = found or set, this
        end
    end
    if not found then return nil end
    for _, p in ipairs(found) do
        if Rivals(SaleClass(p), p.expect) > 0 then return nil end
    end
    return found
end

local function SettleShort(r)
    Watch(r)
    local claimed = true
    while claimed do
        claimed = false
        local order = {}
        for i, d in ipairs(r.deltas) do if d > 0 then order[#order + 1] = i end end
        table.sort(order, function(a, b) return r.deltas[a] < r.deltas[b] end)
        for _, i in ipairs(order) do
            local d = r.deltas[i]
            local set = ShortPick(r, ShortOpen(r), d, i)
            if set then
                table.remove(r.deltas, i)
                local total = 0
                for _, p in ipairs(set) do total = total + p.expect end
                r.received = r.received + d
                local left = d
                for k, p in ipairs(set) do
                    p.paid = true
                    r.units = r.units + p.n
                    -- What the game paid, shared by sell price (the rest on the last).
                    local copper = k == #set and left or math.floor(d * p.expect / total)
                    left = left - copper
                    Junk.AddSold(p.link, p.n, copper)
                end
                claimed = true
                break
            end
        end
    end
end

local function Unpaid(r)
    for _, p in ipairs(r.pending) do if not p.paid then return true end end
    return false
end

-- From the tick: the chat line of the last sale, once.
function Junk.ReportDue()
    local r = Junk.last
    if not r or r.reported or not r.reportAt then return end
    Settle(r)
    if Unpaid(r) and GetTime() < r.reportAt then return end
    r.reported = true
    SettleShort(r)
    Report(r)
end

function Junk.OnMoney()
    local r = run or (Junk.last and GetTime() - (Junk.last.endedAt or 0) < 5 and Junk.last) or nil
    if not r then return end
    local now = Money()
    if not now or not r.money then r.money = now return end
    local delta = now - r.money
    r.money = now
    if delta <= 0 then return end
    r.deltas[#r.deltas + 1] = delta
    Settle(r)
end

-- Right before a sale: the same item and count in that slot, still junk,
-- the vendor still open (both gates), out of combat.
local function StillJunk(e)
    if not Junk.SafeToSell() or InCombatLockdown() or ns.InCombat() then return false end
    local C = C_Container or {}
    local link = S.Call(C.GetContainerItemLink or GetContainerItemLink, e.bag, e.slot)
    if not ns.SameItem(link, e.link) then return false end
    local sf = SlotFacts(e.bag, e.slot)
    if sf.locked or (sf.n and sf.n ~= e.n) then return false end
    local start = run and run.present[e.key]
    if type(start) == "number" and type(sf.n) == "number" and sf.n > start then return false end
    local units = ns.Utils.ItemCount(e.id)
    local lists = run and run.lists or {}
    if lists.gearDirty then return false end   -- re-checked at the next pass with fresh lists
    -- Worn right now, read live: the bag change of equipping an item can come a
    -- frame before PLAYER_EQUIPMENT_CHANGED marks the visit's worn list stale.
    if Junk.WornNow(e.id) then return false end
    return Junk.Classify(e.id, { bag = e.bag, slot = e.slot, link = e.link, units = units, facts = sf,
        bagFamily = Junk.BagFamily(e.bag), reagents = lists.reagents, sets = lists.sets, equipped = lists.equipped }) == "junk"
end

local function SellNext(limit)
    local r = run
    local n = 0
    -- Until the game has paid for one sale this session, one at a time: a
    -- refusal that comes a frame later then stops it after one try.
    if not Junk.state.confirmed then limit = 1 end
    while r and run == r and n < limit and r.i <= #r.queue do
        local safe, why = Junk.SafeToSell()
        if not safe then Stop(why) return n end
        local e = r.queue[r.i]
        r.i = r.i + 1
        if StillJunk(e) then
            r.tries[e.key] = (r.tries[e.key] or 0) + 1
            r.attempted = true
            if UseSlot(e.bag, e.slot) then
                r.pending[#r.pending + 1] = { key = e.key, bag = e.bag, slot = e.slot, link = e.link, n = e.n,
                    expect = e.vendor * e.n, at = GetTime() }
            else
                -- The game refused or the call failed: never offered again.
                r.failed[e.key] = true
                if refusedNow then Stop("refused") return n end
            end
            n = n + 1
        end
    end
    return n
end

-- One step of the sale (every tick).
function Junk.Step(limit)
    local r = run
    if not r then return end
    if Junk.state.refused then Stop("refused") return end
    if not jdb().sellJunk then Stop("off") return end
    if not Junk.state.merchant then Stop("closed") return end
    if InCombatLockdown() or ns.InCombat() then Stop("combat") return end
    local safe, why = Junk.SafeToSell()
    if not safe then Stop(why) return end
    Watch(r)
    Settle(r)
    -- The bags are being sorted (at the start, or for a re-count): no sale
    -- until the whole list is in.
    if r.sorting then return end
    if r.first or r.waitUntil then
        if not r.sorted then
            if r.waitUntil and GetTime() < r.waitUntil then return end
            -- The sort ended without a list (an error): nothing more this visit.
            if r.askedSort then Stop("error") return end
            SortBags(r)
            return
        end
    end
    if r.first then
        local s = r.sorted
        r.first, r.sorted, r.askedSort = nil, nil, nil
        r.count = NewQueue(r, s.list, s.unknown)
        if #r.queue == 0 then
            -- Nothing to sell: ends quietly (no chat line, the last report kept).
            run = nil
            return
        end
    elseif r.waitUntil then
        local s = r.sorted
        r.waitUntil, r.sorted, r.askedSort = nil, nil, nil
        -- The re-count: falling = keep going (the gap grows); rising = items
        -- just loaded, keep going; flat = dropped or refused, wait longer,
        -- then stop.
        local count = NewQueue(r, s.list, s.unknown)
        if count == 0 then r.stayed = 0 Stop("done") return end
        if count < r.count then
            r.flat, r.gap = 0, math.min(Junk.MAX_GAP, r.gap * 1.5)
        elseif count > r.count then
            r.flat = 0
        else
            r.flat = r.flat + 1
            r.gap = math.min(Junk.MAX_GAP, r.gap * 2)
        end
        r.count = count
        if r.flat >= Junk.FLAT_PASSES or #r.queue == 0 then r.stayed = count Stop("done") return end
    end
    SellNext(limit or Junk.SELL_PER_TICK)
    if run == r and r.i > #r.queue then r.waitUntil = GetTime() + r.gap end
end

-- Buyback: whatever you buy back from a vendor is kept for the session
-- (the game's own button; TALOD only watches it). The list is read when it
-- changes, since the item may leave it as the button is pressed.
Junk.buyback = {}
function Junk.ReadBuyback()
    if type(GetNumBuybackItems) ~= "function" or type(GetBuybackItemLink) ~= "function" then return end
    local out = {}
    for i = 1, math.min(Num(S.Call(GetNumBuybackItems)) or 0, 12) do out[i] = S.Call(GetBuybackItemLink, i) end
    Junk.buyback = out
end
function Junk.OnBuyback(index)
    local link = type(GetBuybackItemLink) == "function" and S.Call(GetBuybackItemLink, index) or nil
    if type(link) ~= "string" then link = Junk.buyback[index] end
    local id = type(link) == "string" and tonumber(link:match("item:(%d+)")) or nil
    if id then Junk.state.kept[id] = true end
end
function Junk.HookBuyback()
    if type(BuybackItem) ~= "function" or Junk.hookedBuyback == BuybackItem then return end
    hooksecurefunc("BuybackItem", function(index) Junk.OnBuyback(index) end)
    Junk.hookedBuyback = BuybackItem
end

---------------------------------------------------------------------------
-- The vendor window
---------------------------------------------------------------------------
-- EllesmereUI's own auto-sell sells every grey: its one known setting
-- (EllesmereUIDB.autoSellJunk) is read, read only, to say so once (TALOD
-- works alongside it and never changes it). nil when it cannot be read.
function Junk.OtherAutoSell()
    local ok, v = pcall(function()
        local db = rawget(_G, "EllesmereUIDB")
        if type(db) ~= "table" then return nil end
        local on = rawget(db, "autoSellJunk")
        if type(on) ~= "boolean" then return nil end
        return on
    end)
    if not ok then return nil end
    return v
end

local function ClashNotice()
    if Junk.state.clashChecked then return end
    Junk.state.clashChecked = true
    if Junk.OtherAutoSell() == true then
        ns.Print("EllesmereUI's Auto Sell Junk is also on and sells every gray item; turn it off there to let " .. ns.NAME .. " decide.")
    end
end

function Junk.SayWaiting(force)
    if Junk.state.waitingSaid and not force then return end
    Junk.state.waitingSaid = true
    local _, t = Junk.ScanGate()
    ns.Print("Sell junk is waiting for a full Auction House scan (last: " .. (t and HoursAgo(t) or "never") .. ").")
end

function Junk.OnMerchantShow()
    Junk.state.merchant = true
    -- A new visit: a conjured item held back is named in chat again, once.
    Junk.state.conjuredSaid = {}
    Junk.HookBuyback()
    Junk.ReadBuyback()
    local d = jdb()
    if not d.sellJunk then return end
    ClashNotice()
    if InCombatLockdown() or ns.InCombat() then return end
    if IsShiftKeyDown and IsShiftKeyDown() then return end
    if not Junk.ScanGate() then Junk.SayWaiting() return end
    -- The game refused an addon sale this session: no more tries until /reload.
    if Junk.state.refused then return end
    Junk.Start("auto")
end

function Junk.OnMerchantClosed()
    Junk.state.merchant = false
    if run then Stop("closed") end
end

local function OnJunkEvent(event, ...)
    if event == "MERCHANT_SHOW" then
        Junk.OnMerchantShow()
    elseif event == "MERCHANT_CLOSED" then
        Junk.OnMerchantClosed()
    elseif event == "PLAYER_INTERACTION_MANAGER_FRAME_HIDE" then
        if S.Value((...)) == MERCHANT_TYPE then Junk.OnMerchantClosed() end
    elseif event == "PLAYER_MONEY" then
        Junk.OnMoney()
    elseif event == "PLAYER_REGEN_DISABLED" then
        if run then Stop("combat") end
    elseif event == "PLAYER_EQUIPMENT_CHANGED" or event == "EQUIPMENT_SETS_CHANGED" then
        if run and run.lists then run.lists.gearDirty = true end
    elseif event == "MERCHANT_UPDATE" then
        Junk.ReadBuyback()
    elseif event == "ADDON_ACTION_BLOCKED" or event == "ADDON_ACTION_FORBIDDEN" then
        -- A refusal naming TALOD inside our own sale call, or shortly after
        -- one (the game may say it a frame later): no more tries this session.
        if S.Value((...)) ~= ADDON_NAME then return end
        if not (selling or (lastUseAt and GetTime() - lastUseAt <= Junk.REFUSAL_WINDOW)) then return end
        if selling then refusedNow = true end
        Junk.state.refused = true
        if run then Stop("refused") end
        if not Junk.state.refusedSaid then
            Junk.state.refusedSaid = true
            ns.Print("Sell junk: the game does not let " .. ns.NAME .. " sell items at vendors here, so it stops "
                .. "trying until you reload. Nothing else was sold.")
        end
    end
end

---------------------------------------------------------------------------
-- Tooltip, item menu, settings, command
---------------------------------------------------------------------------
local function JunkSection(t, id)
    if not jdb().sellJunkTooltip then return end
    local f = Facts(id)
    if not f or not f.sell or f.sell <= 0 then return end   -- no line, as before
    local bags = ns.Data.Bags()
    -- The plan list is never built in the hover's frame: the last one built
    -- serves meanwhile, or "?" before the first; the tooltip is drawn again
    -- once the background build lands, if it still shows this item.
    local reagents, older = Junk.ReagentsLater(function() ns.Tooltip.RefreshItem(id) end)
    reagents = reagents or older
    if not reagents then
        t:Pair("Junk", "?", "unknown")
        t:More("reading your profession plan")
        return
    end
    local verdict, info = Junk.Classify(id, { units = bags[id] and bags[id].n or 1, reagents = reagents })
    if info.why == "no vendor price" or info.why == "not loaded yet" then return end
    local Money = ns.Money
    if verdict == "unknown" then
        t:Pair("Junk", "?", "unknown")
        t:More(info.why)
    elseif verdict == "junk" then
        if info.net then
            -- Rounded down: a net a fraction under the vendor price never reads as equal to it.
            t:Pair("Junk", "vendor " .. Money(info.vendor) .. " vs AH " .. Money(math.max(0, math.floor(info.net))) .. " net", "bad")
        else
            t:Pair("Junk", "vendor " .. Money(info.vendor) .. "  ·  " .. info.why, "bad")
        end
    elseif info.net then
        t:Pair("Keep", "AH " .. Money(info.net) .. " net vs vendor " .. Money(info.vendor), "good")
    else
        t:Pair("Keep", info.why, "good")
        -- Bought back: kept until /reload; Never sell keeps it for good.
        if Junk.state.kept[id] then t:More("to keep it for good: Never sell (right-click it in Auction House › Sell)") end
    end
    if info.net then
        local ok, at = Junk.ScanGate()
        if not ok then t:More(at and ("prices from a scan " .. HoursAgo(at)) or "no full scan yet", "gold") end
    end
end
Junk.TooltipSection = JunkSection
ns.Tooltip.AddItemSection("junk", 25, JunkSection)

---------------------------------------------------------------------------
-- Always sell / Never sell: one mark per item, account-wide.
-- sellJunkMarks[id] = "always" | "never" is what every 0.34 version reads;
-- the time an item went on its list is kept beside it in sellJunkMarkedAt
-- (Store.DEFS), so an older version still reads and keeps the marks.
---------------------------------------------------------------------------
Junk.MARK_LABEL = { always = "Always sell", never = "Never sell" }

local function MarkTable() local m = jdb().sellJunkMarks return type(m) == "table" and m or nil end
local function MarkTimes() local m = jdb().sellJunkMarkedAt return type(m) == "table" and m or nil end

-- mark ("always" / "never" / nil), the time it was set (nil: before times were kept).
-- Dates kept for an item on no list when this session began (an older
-- version took it off and left its date): kept in the save, never shown.
local orphanAt
local function Orphans()
    if orphanAt then return orphanAt end
    orphanAt = {}
    local m, at = MarkTable(), MarkTimes()
    for id in pairs(at or {}) do
        local mark = m and m[id]
        if mark ~= "always" and mark ~= "never" then orphanAt[id] = true end
    end
    return orphanAt
end
Junk.Orphans = Orphans

function Junk.Mark(id)
    local m = MarkTable()
    local mark = m and m[id]
    if mark ~= "always" and mark ~= "never" then return nil end
    local at = MarkTimes()
    if Orphans()[id] then return mark, nil end
    return mark, at and Num(at[id]) or nil
end

-- Never / always sell one item (nil: back to the rule). at: the time it went
-- on the list (an undo puts the old one back); now when it changes list.
-- undated: put back without a date (an undo of a mark kept from before dates).
-- Marked items not yet looked up by name (Junk.ExactIds reads only these besides its index).
Junk.unnamed = {}
local MarkListsSet   -- below (the kept lists follow every mark)
function Junk.SetMark(id, mark, at, undated)
    if type(id) ~= "number" then return end
    if mark then Junk.unnamed[id] = true end
    local d = jdb()
    if type(d.sellJunkMarks) ~= "table" then d.sellJunkMarks = {} end
    mark = (mark == "never" or mark == "always") and mark or nil
    Orphans()
    local was = d.sellJunkMarks[id]
    d.sellJunkMarks[id] = mark
    if mark ~= was or Num(at) or undated then
        if type(d.sellJunkMarkedAt) ~= "table" then d.sellJunkMarkedAt = {} end
        d.sellJunkMarkedAt[id] = mark and (Num(at) or (not undated and time()) or nil) or nil
        orphanAt[id] = nil
    end
    MarkListsSet(id)
    ns.Data.Changed("junk")
end

-- One click: on that list, or off it when it is there already.
function Junk.ToggleMark(id, mark)
    local cur = Junk.Mark(id)
    Junk.SetMark(id, cur ~= mark and mark or nil)
    return Junk.Mark(id)
end

-- Each list's entries, kept between calls and brought up to date by Junk.SetMark (the only writer),
-- so an add does not walk every mark again: [which] = { m, times, list, at = { [id] = place } }.
-- A new marks or times table (a reset, a delete) is read whole again.
local markLists = {}
local function MarkListKept(which)
    local m, times = MarkTable(), MarkTimes()
    local c = markLists[which]
    if c and c.m == m and c.times == times then return c end
    c = { m = m, times = times, list = {}, at = {} }
    for id, mark in pairs(m or {}) do
        if mark == which and type(id) == "number" then
            c.list[#c.list + 1] = { id = id, at = times and Num(times[id]) or nil }
            c.at[id] = #c.list
        end
    end
    markLists[which] = c
    return c
end

-- One mark changed (Junk.SetMark): the kept lists follow it.
function MarkListsSet(id)
    local m, times = MarkTable(), MarkTimes()
    local mark = m and m[id]
    for which, c in pairs(markLists) do
        if c.m == m and c.times == times then
            local k = c.at[id]
            if k then
                -- Out of this list (or its date moved): the last entry takes its place.
                local n = #c.list
                local last = c.list[n]
                c.list[n] = nil
                c.at[id] = nil
                if k < n then
                    c.list[k] = last
                    c.at[last.id] = k
                end
            end
            if mark == which then
                c.list[#c.list + 1] = { id = id, at = times and Num(times[id]) or nil }
                c.at[id] = #c.list
            end
        else
            markLists[which] = nil
        end
    end
end

-- { { id, at } } of one list, in no order (a new array each call: callers sort it).
function Junk.MarkList(which)
    local list, out = MarkListKept(which).list, {}
    for i = 1, #list do out[i] = list[i] end
    return out
end

-- How many items each list holds.
function Junk.MarkCounts()
    local a, n = 0, 0
    for _, mark in pairs(MarkTable() or {}) do
        if mark == "always" then a = a + 1 elseif mark == "never" then n = n + 1 end
    end
    return a, n
end

local ALWAYS_TIP = { "Always sell", Junk.HAND_WHY, "Click again to take it off the list." }
local NEVER_TIP = { "Never sell", "Sell junk always keeps it, whatever it is worth.", "Click again to take it off the list." }
Junk.ALWAYS_TIP, Junk.NEVER_TIP = ALWAYS_TIP, NEVER_TIP

-- The right-click menu of an item wherever it shows (Style.ContextMenu spec):
-- each list one click on and off (picking the other list moves it), and Clear.
function Junk.ItemMenu(id)
    if type(id) ~= "number" then return nil end
    local mark = Junk.Mark(id)
    return { title = Market.ItemText(id), sub = "Sell junk", items = {
        { label = "Always sell", selected = mark == "always", pick = function() Junk.ToggleMark(id, "always") end,
            notes = mark == "always" and { { "on the list", "muted" } } or nil, tooltip = ALWAYS_TIP },
        { label = "Never sell", selected = mark == "never", pick = function() Junk.ToggleMark(id, "never") end,
            notes = mark == "never" and { { "on the list", "muted" } } or nil, tooltip = NEVER_TIP },
        { label = "Clear", disabled = mark == nil, why = "it is on neither list", pick = function() Junk.SetMark(id, nil) end,
            tooltip = { "Clear", "Takes it off Always sell and Never sell: the junk rule decides again." } },
    } }
end

---------------------------------------------------------------------------
-- Finding an item from what a player typed: a link, an ID, or a name the
-- game has loaded or TALOD has seen (auction looks, recipe data, bags,
-- sales, the lists). A name is matched whole; a part only suggests.
---------------------------------------------------------------------------
local function Trim(s) return (tostring(s or ""):gsub("^%s+", ""):gsub("%s+$", "")) end
local function LinkName(link) return ns.LinkItemName(link) end

local function GameName(id)
    local fn = (C_Item and C_Item.GetItemInfo) or GetItemInfo
    local name = type(fn) == "function" and S.Call(fn, id) or nil
    if (type(name) ~= "string" or name == "") and C_Item and C_Item.GetItemNameByID then
        name = S.Call(C_Item.GetItemNameByID, id)
    end
    return type(name) == "string" and name ~= "" and name or nil
end
Junk.GameName = GameName

-- An item the game (or the data TALOD has) knows by this ID.
local function KnownId(id)
    if GameName(id) then return true end
    local instant = (C_Item and C_Item.GetItemInfoInstant) or GetItemInfoInstant
    if type(instant) == "function" and S.Call(instant, id) ~= nil then return true end
    if DATA().items[id] or ns.Prices.Entry(id) then return true end
    if ns.Loot and ns.Loot.ItemName and ns.Loot.ItemName(id) then return true end
    return false
end
Junk.KnownId = KnownId

-- Names from the auction looks and the recipe data: thousands, so kept
-- (memo "junk:names") and, once built, rebuilt in the background when the
-- prices change. { byName = { [lower] = id or { ids } }, low = { lower }, ids = { id } }.
local function AddName(idx, name, id)
    if type(name) ~= "string" or name == "" or type(id) ~= "number" then return end
    local low = name:lower()
    local have = idx.byName[low]
    if have == nil then
        idx.byName[low] = id
    elseif have == id then
        return
    else
        if type(have) ~= "table" then have = { have } idx.byName[low] = have end
        for _, x in ipairs(have) do if x == id then return end end
        have[#have + 1] = id
    end
    idx.low[#idx.low + 1], idx.ids[#idx.ids + 1] = low, id
end

local function BuildNames(key)
    local idx = { byName = {}, low = {}, ids = {}, key = key }
    local n = 0
    for id, e in pairs(ns.Prices.All()) do
        n = n + 1
        if n % 64 == 0 then ns.Data.Step() end
        if type(e) == "table" then AddName(idx, e.name, id) end
    end
    for id, it in pairs(DATA().items or {}) do
        n = n + 1
        if n % 64 == 0 then ns.Data.Step() end
        if type(it) == "table" then AddName(idx, it.name, id) end
    end
    return idx
end

function Junk.NameIndex()
    local key = ns.Data.Key("prices") .. "|" .. tostring(ns.Prices.RealmKey())
    local have = ns.Data.Peek("junk:names")
    if have and have.key ~= key then
        ns.Data.Background("junk:names", function()
            ns.Data.Memo("junk:names", key, function() return BuildNames(key) end)
        end, { "prices" })
        return have
    end
    return ns.Data.Memo("junk:names", key, function() return BuildNames(key) end)
end

-- An item's name never changes: each one lowercased once (a key in the add
-- box reads up to 2000 marked items and 1000 sales).
local lowNames = {}
-- And back: [lowercased name] = { [id] = true }, every item lowercased so far (marksNamed: every
-- marked item has been, Junk.WarmNames walked them all), so a whole name is found among the
-- marks without walking two thousand of them on each Enter.
local idsOfLow, marksNamed = {}, false
local function LowName(id, name)
    local l = lowNames[id]
    if l then return l end
    name = name or GameName(id)
    if not name then return nil end
    l = name:lower()
    lowNames[id] = l
    local set = idsOfLow[l]
    if not set then set = {} idsOfLow[l] = set end
    set[id] = true
    return l
end
Junk.LowName = LowName

-- Few or changing all the time, so read live: bags, this session's sales, the lists.
-- fn(lowercased name, id).
-- A sale's item ID, read from its link once (weak: the sale's entry holds it):
-- a key or an Enter in the add box walked every sale's link with two patterns.
local saleIds = setmetatable({}, { __mode = "k" })
function Junk.SaleId(e)
    local id = saleIds[e]
    if id == nil then
        id = tonumber(tostring(e.link):match("item:(%d+)")) or false
        saleIds[e] = id
    end
    return id or nil
end
local function EachLiveName(fn)
    for id, b in pairs(ns.Data.Bags()) do
        if type(id) == "number" then fn(lowNames[id] or LowName(id, LinkName(type(b) == "table" and b.link)), id) end
    end
    for _, e in ipairs(Junk.session) do
        local id = Junk.SaleId(e)
        if id then fn(lowNames[id] or LowName(id, LinkName(e.link)), id) end
    end
    local n = 0
    for id in pairs(MarkTable() or {}) do
        if type(id) == "number" then fn(LowName(id), id) end
        n = n + 1
        if n % 64 == 0 then ns.Data.Step() end
    end
end

-- Every name the add box reads, lowercased ahead (the page's background
-- work after a change), so the first key typed does not read them all.
function Junk.WarmNames()
    EachLiveName(function() end)
    -- The marks whose name the game has not sent yet stay to be read by name later.
    local un = {}
    for id in pairs(MarkTable() or {}) do
        if type(id) == "number" and not lowNames[id] then un[id] = true end
    end
    Junk.unnamed = un
    marksNamed = true
end

-- Every ID whose whole name is `text` (any case), lowest first.
function Junk.ExactIds(text)
    local low, out, seen = Trim(text):lower(), {}, {}
    local function Add(id) if type(id) == "number" and not seen[id] then seen[id] = true out[#out + 1] = id end end
    local fn = (C_Item and C_Item.GetItemInfo) or GetItemInfo
    if type(fn) == "function" then
        local _, link = S.CallMulti(2, fn, Trim(text))
        Add(tonumber(tostring(link or ""):match("item:(%d+)")))
    end
    local have = Junk.NameIndex().byName[low]
    if type(have) == "table" then for _, id in ipairs(have) do Add(id) end else Add(have) end
    if marksNamed then
        -- The bags and this session's sales (few) read live; the marks through the names index.
        for id, b in pairs(ns.Data.Bags()) do
            if type(id) == "number" and (lowNames[id] or LowName(id, LinkName(type(b) == "table" and b.link))) == low then Add(id) end
        end
        for _, e in ipairs(Junk.session) do
            -- The sale's item, read from its link once (the session is kept in memory only).
            local id = e.itemId
            if not id then
                id = tonumber(tostring(e.link):match("item:(%d+)"))
                e.itemId = id
            end
            if id and (lowNames[id] or LowName(id, LinkName(e.link))) == low then Add(id) end
        end
        local m = MarkTable() or {}
        for id in pairs(idsOfLow[low] or {}) do if m[id] then Add(id) end end
        -- A mark whose name the game sent only now, or one marked since (not in the index yet).
        for id in pairs(Junk.unnamed) do
            if m[id] and LowName(id) then
                Junk.unnamed[id] = nil
                if lowNames[id] == low then Add(id) end
            elseif not m[id] then
                Junk.unnamed[id] = nil
            end
        end
    else
        EachLiveName(function(name, id) if name == low then Add(id) end end)
    end
    table.sort(out)
    return out
end

-- Up to `max` items whose name holds `text` (2 letters or more): { { id, name } }, more.
function Junk.Suggest(text, max)
    local low = Trim(text):lower()
    max = max or 6
    if #low < 2 or low:find("|", 1, true) then return {}, false end
    local found, seen, more = {}, {}, false
    local function Try(name, id)
        if more or not name or seen[id] then return end
        if name:find(low, 1, true) then
            if #found >= max then more = true return end
            seen[id] = true
            found[#found + 1] = { id = id, low = name }
        end
    end
    EachLiveName(Try)
    local idx = Junk.NameIndex()
    local lows, ids = idx.low, idx.ids
    for i = 1, #lows do
        if more then break end
        Try(lows[i], ids[i])
    end
    for _, s in ipairs(found) do s.name = GameName(s.id) or s.low end
    return found, more
end

-- id, or nil + why (+ the IDs when a name fits several items). Never a guess.
function Junk.FindItem(text)
    text = Trim(text)
    if text == "" then return nil, "Type an item's name or ID, Shift-click an item, or drop one here." end
    local id = tonumber(text:match("item:(%d+)"))
    if id then return id end
    local n = tonumber(text:match("^#?(%d+)$"))
    if n then
        if KnownId(n) then return n end
        return nil, "Not found: no item " .. n .. " that the game or " .. ns.NAME .. " knows."
    end
    local ids = Junk.ExactIds(text)
    if #ids == 1 then return ids[1] end
    if #ids > 1 then
        local list = {}
        for i = 1, math.min(#ids, 6) do list[i] = tostring(ids[i]) end
        return nil, string.format('%d items are named "%s": type its ID (%s) or Shift-click it.', #ids, text,
            table.concat(list, ", ")), ids
    end
    return nil, 'Not found: "' .. text .. '". By name only items the game has loaded or ' .. ns.NAME
        .. " has seen: Shift-click it, drop it here or type its ID."
end

local function NameOf(id) return Market.ItemText(id) end

-- Puts an item on a list: ok, the line to show (picking the other list moves it).
function Junk.AddItem(which, id)
    if not Junk.MARK_LABEL[which] or type(id) ~= "number" then return false, "Nothing to add." end
    local was = Junk.Mark(id)
    if was == which then return true, NameOf(id) .. " is on " .. Junk.MARK_LABEL[which] .. " already." end
    Junk.SetMark(id, which)
    if was then return true, "Moved " .. NameOf(id) .. " from " .. Junk.MARK_LABEL[was] .. " to " .. Junk.MARK_LABEL[which] .. "." end
    return true, "Added " .. NameOf(id) .. " to " .. Junk.MARK_LABEL[which] .. "."
end

function Junk.AddFromText(which, text)
    local id, why = Junk.FindItem(text)
    if not id then return false, why end
    return Junk.AddItem(which, id)
end

function Junk.RemoveFromText(which, text)
    local id, why = Junk.FindItem(text)
    if not id then return false, why end
    if Junk.Mark(id) ~= which then return false, NameOf(id) .. " is not on " .. Junk.MARK_LABEL[which] .. "." end
    Junk.SetMark(id, nil)
    return true, "Took " .. NameOf(id) .. " off " .. Junk.MARK_LABEL[which] .. "."
end

-- One list as chat lines, newest first (the command).
function Junk.ListLines(which)
    local list = Junk.MarkList(which)
    ns.Utils.SortBy(list, function(e) return ns.Utils.NumKey(e.at, true) end)
    local out = {}
    for _, e in ipairs(list) do
        out[#out + 1] = NameOf(e.id) .. Style.HEX.muted .. "  #" .. e.id .. "  "
            .. (e.at and ("added " .. date("%Y-%m-%d", e.at)) or "added before dates were kept") .. "|r"
    end
    return out
end

-- The way back: the vendor's own Buyback tab (the game's, not TALOD's).
Junk.BUYBACK_NOTE = "The vendor's Buyback tab holds the last 12 until you log out."
Junk.BUYBACK_SHORT = "Buy back at a vendor (last 12, until logout)"

-- The lists on Auction House › Sell junk (view "Sold", "Always sell" or
-- "Never sell"); printed in chat when the page cannot open.
function Junk.OpenList(view)
    view = view or "Sold"
    if ns.Nav and ns.Nav.Go and ns.Nav.Go("ah", "junk", view) then return true end
    if view == "Sold" then Junk.PrintSession() else Junk.PrintMarks() end
    return false
end

-- After the chat line: a link that opens the Sold list (every item sold this
-- session), or the command that prints it where the client has no addon links.
function Junk.ListLink()
    local l = ns.Utils.ActionLink and ns.Utils.ActionLink("junklist", "what sold") or ""
    if l ~= "" then return l end
    return " What sold: " .. ns.Cmd.Text("ah", "junk") .. "."
end

local function SessionLines()
    local out = {}
    for i = #Junk.session, 1, -1 do
        local e = Junk.session[i]
        out[#out + 1] = string.format("%s x%d  %s  %s", e.link, e.n, ns.Money(e.copper, "text"), date("%H:%M", e.at))
    end
    return out
end
Junk.SessionLines = SessionLines

local function SellJunkGroup(parent, y)
    local W = ns.Options.Widgets
    y = W.Checkbox(parent, y, "sellJunk", "Sell junk at vendors",
        "Opening a vendor sells what the vendor pays more for than the Auction House would (after the cut and the "
        .. "deposit), cheapest first, then says in chat what it got. Never in combat, never an item of unknown value "
        .. "(a price older than the last full scan is unknown), quest items, equipment set items, plan or tracked-craft "
        .. "materials, wishlist items, items bound to you, gear that may be bound, items you bought back, or Rare and "
        .. "better. Never consumables, ammo, reagents, trade goods, keys, fishing gear or gear you could use either, "
        .. "unless you mark that item Always sell. Hold Shift while opening the vendor to skip it.")
    y = W.Cycle(parent, y, "sellJunkQuality", "Qualities it may sell", Junk.QUALITY_CHOICES,
        "Nothing better than this is ever sold, unless you mark that very item Always sell (right-click it in Auction House › Sell).")
    y = W.Slider(parent, y, "sellJunkScanHours", "Needs a full scan from the last", 1, 72, 1, "%d h",
        "Sells only when a full Auction House scan of this realm and faction finished within this many hours: "
        .. "older prices could be wrong.")
    y = W.Cycle(parent, y, "sellJunkDuration", "Auction length counted", Junk.DurationChoices,
        "The deposit grows with the auction's length: the junk rule counts the deposit for this length.")
    y = W.LiveText(parent, y, 18, function() return Junk.StatusText() end)
    y = W.Fine(parent, y)
    y = W.Checkbox(parent, y, "sellJunkGrayNoData", "Grey items never seen on the Auction House are junk",
        "A grey item with an Auction House price is weighed like any other; one never seen there is sold when this is on.")
    y = W.Checkbox(parent, y, "sellJunkRare", "Rare and better can be junk",
        "Off: Rare, Epic and better items are always kept. On: one you mark Always sell can be sold.")
    y = W.Checkbox(parent, y, "sellJunkTooltip", "Junk or keep on item tooltips",
        "A line under item tooltips: junk (vendor vs Auction House after the cut and deposit), keep, or ? when the value is unknown.")
    y = W.LiveText(parent, y, 32, function()
        local units, copper = 0, 0
        for _, e in ipairs(Junk.session) do units, copper = units + (e.n or 0), copper + (e.copper or 0) end
        local a, n = Junk.MarkCounts()
        return (units > 0 and string.format("Sold this session: %d for %s. ", units, ns.Money(copper))
                or "Sold this session: nothing yet. ") .. Style.HEX.muted .. Junk.BUYBACK_SHORT .. ".|r\n"
            .. string.format("Always sell: %d item%s  ·  Never sell: %d item%s", a, a == 1 and "" or "s", n, n == 1 and "" or "s")
    end)
    -- The lists live on the Auction House page: one click there from here.
    local rowY, b = y, {}
    y, b.sold = W.Button(parent, rowY, "What it sold", 120, function() Junk.OpenList("Sold") end,
        "Every item Sell junk sold this session and what each brought (Auction House › Sell junk). Also "
        .. ns.Cmd.Text("ah", "junk") .. ".", 22, { small = true })
    y, b.always = W.Button(parent, rowY, "Always sell list", 130, function() Junk.OpenList("Always sell") end,
        "Items Sell junk may sell even when the prices say keep: add, remove or move them (Auction House › Sell junk).",
        148, { small = true })
    y, b.never = W.Button(parent, rowY, "Never sell list", 130, function() Junk.OpenList("Never sell") end,
        "Items Sell junk never sells: add, remove or move them (Auction House › Sell junk).", 284, { small = true })
    Junk.settingsButtons = b
    return y
end
ns.Options.AddSection("ah", { groups = { { label = "Sell junk", build = SellJunkGroup } } })

-- Every item Sell junk sold this session, newest first, and the way back.
function Junk.PrintSession()
    local lines = SessionLines()
    ns.Print("Sell junk sold this session:" .. (#lines == 0 and " nothing." or ""))
    for _, l in ipairs(lines) do print("  " .. l) end
    if #lines > 0 then print("  " .. Junk.BUYBACK_NOTE) end
end
-- The chat line's [what sold]: the Sold list on the Auction House page.
ns.Utils.LINK_ACTIONS.junklist = function() Junk.OpenList("Sold") end

-- Both lists in chat.
function Junk.PrintMarks()
    for _, which in ipairs({ "always", "never" }) do
        local lines = Junk.ListLines(which)
        ns.Print(Junk.MARK_LABEL[which] .. string.format(" (%d):", #lines) .. (#lines == 0 and " nothing." or ""))
        for _, l in ipairs(lines) do print("  " .. l) end
    end
end


-- A conjured item on Always sell waits for the player's yes in chat.
Junk.CONJURED_WHY = "conjured: on Always sell, sold only after you confirm (see chat)"
-- The chat line, once a vendor visit per item (however many stacks), when
-- the visit holds one back. link: the bag slot's item link.
function Junk.SayConjured(id, link)
    if Junk.state.conjuredSaid[id] then return end
    Junk.state.conjuredSaid[id] = true
    if type(link) ~= "string" or link == "" then link = Market.ItemText(id) end
    ns.Print("Sell junk: " .. link .. " is conjured, so it stays even on Always sell. To sell it until you log out or reload, type "
        .. ns.Cmd.Text("ah", "junk conjured " .. id) .. ".")
end

-- The yes: sell that conjured item (Always sell) for the rest of this session.
function Junk.ConfirmConjured(text)
    local id, why = Junk.FindItem(text)
    if not id then return false, why end
    if Junk.Mark(id) ~= "always" then return false, NameOf(id) .. " is not on Always sell." end
    Junk.state.conjuredOk[id] = true
    return true, NameOf(id) .. " (conjured) will be sold at vendors until you log out or reload."
end

-- /talod ah junk [lists | always|never add|remove <item> | conjured <item>]
local function JunkSlash(command, rest)
    if command ~= "ah" then return false end
    local text = (rest or ""):gsub("^%s+", ""):gsub("%s+$", "")
    local first, more = text:match("^(%S*)%s*(.-)$")
    if (first or ""):lower() ~= "junk" then return false end
    local verb, tail = more:match("^(%S*)%s*(.-)$")
    verb = (verb or ""):lower()
    if verb == "" then
        ns.Print("Sell junk: " .. Junk.StatusText())
        local lines = SessionLines()
        if #lines == 0 then print("  nothing sold this session.") end
        for _, l in ipairs(lines) do print("  " .. l) end
        if #lines > 0 then print("  " .. Junk.BUYBACK_NOTE) end
        return true
    end
    if verb == "lists" or verb == "list" then
        Junk.PrintMarks()
        return true
    end
    if verb == "conjured" then
        local _, line = Junk.ConfirmConjured(tail)
        ns.Print("Sell junk: " .. line)
        return true
    end
    if verb == "always" or verb == "never" then
        local action, item = tail:match("^(%S*)%s*(.-)$")
        action = (action or ""):lower()
        local ok, line
        if action == "add" then
            ok, line = Junk.AddFromText(verb, item)
        elseif action == "remove" or action == "del" then
            ok, line = Junk.RemoveFromText(verb, item)
        end
        if line then
            ns.Print("Sell junk: " .. line)
            return true
        end
    end
    ns.Print("Sell junk: " .. ns.Cmd.Text("ah", "junk") .. "  ·  " .. ns.Cmd.Text("ah", "junk lists") .. "  ·  "
        .. ns.Cmd.Text("ah", "junk always|never add|remove <item: link, ID or name>"))
    return true
end

-- Gray only became the default in 0.34.4. Every setting is written into the
-- saved data at load (its default when untouched), so "Gray and white" set by
-- hand cannot be told from the old default: once per account, a "white" from
-- before is set to gray with one chat line; sellJunkGrayDefault records that
-- it happened (a fresh install just records it), so it never runs again.
Junk.GRAY_NOTE = "Sell junk now sells gray items only by default; turn on gray and white in Settings › Auction House › Sell junk."
function Junk.GrayDefault()
    local d = jdb()
    if d.sellJunkGrayDefault == true then return false end
    d.sellJunkGrayDefault = true
    if d.sellJunkQuality ~= "white" then return false end
    d.sellJunkQuality = "gray"
    ns.Print(Junk.GRAY_NOTE)
    return true
end

ns.RegisterModule("SellJunk", {
    defaults = { sellJunk = false, sellJunkDuration = 1, sellJunkRare = false, sellJunkGrayNoData = true,
        sellJunkTooltip = true, sellJunkScanHours = 12, sellJunkMarks = {}, sellJunkQuality = "gray" },
    events = { "MERCHANT_SHOW", "MERCHANT_CLOSED", "MERCHANT_UPDATE", "PLAYER_INTERACTION_MANAGER_FRAME_HIDE", "PLAYER_MONEY",
        "PLAYER_REGEN_DISABLED", "ADDON_ACTION_BLOCKED", "ADDON_ACTION_FORBIDDEN", "PLAYER_EQUIPMENT_CHANGED",
        "EQUIPMENT_SETS_CHANGED" },
    onEvent = OnJunkEvent,
    -- Orphan dates are told apart as the saved data loads (Junk.Mark).
    init = function() Junk.Orphans() Junk.GrayDefault() end,
    tick = function()
        if run then Junk.Step() end
        if Junk.last and not Junk.last.reported then Junk.ReportDue() end
    end,
    slash = JunkSlash,
})
