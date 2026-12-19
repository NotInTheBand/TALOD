-- TALOD - Craft tracker: one recipe you want to make, its cheapest route
-- (buy each material, or make it when you can and that is cheaper), and your
-- progress as materials reach your bags or your mailbox.
--
-- Route: an item is bought (Professions.BuyCost: along the listings you saw,
-- a vendor when cheaper, else Professions.BuyCost's profit rule) or made
-- by a recipe this character can make (the profession at its skill and, once
-- the profession window was read, the recipe known), whichever is cheaper for
-- the amount needed; a part with no price is never counted as one. What you
-- hold counts first (bags, then the mailbox), from the top of the tree down.
--
-- Purchases: a buyout on the Auction House (PlaceAuctionBid at the buyout,
-- C_AuctionHouse.ConfirmCommoditiesPurchase) is held until money leaves
-- (PLAYER_MONEY) or the game says "You won an auction" (CHAT_MSG_SYSTEM),
-- then counted as "in the mailbox (Auction House)" until the mailbox is read.
-- An open mailbox is read whole (MAIL_INBOX_UPDATE): its counts replace the
-- purchases made before it. The won message alone (C_AuctionHouse.PlaceBid,
-- whose item is not known at the bid) counts one; the next mailbox read gives
-- the true count. [VERIFY] the won message and the letter arriving at once.
--
-- Crafting: one click = one game command (Professions.Craft: the step's count,
-- like the Create button with a count). The addon never queues or chains the
-- steps: after one finishes, the next click starts the next.
--
-- Saved per character: TALODDB.craftTrack[char] = { id = recipe spell ID,
-- n = crafts wanted, t = started, done0 = crafts logged before, mail = {
-- [itemID] = { a = from the Auction House, o = other letters } }, mailT,
-- buys = { { id, n, t } } (confirmed, after mailT) }.

local ADDON_NAME, ns = ...
local S = ns.Secret

local Track = {}
ns.CraftTrack = Track

local MAX_DEPTH = 6
local CONFIRM_SECONDS = 15     -- a buyout counts once money leaves within this
local BUY_KEEP = 7 * 86400     -- purchases never seen in a mailbox read are dropped after this

local function db() return ns.DB() end
local function P() return ns.Professions end
local function DATA() return ns.ProfessionData or { recipes = {}, items = {} } end
local function Num(x) return type(x) == "number" and x == x and x or nil end

local function Store()
    if type(db().craftTrack) ~= "table" then db().craftTrack = {} end
    return db().craftTrack
end

function Track.Current(charKey)
    charKey = charKey or ns.Gear.CharKey()
    local t = charKey and Store()[charKey]
    if t and not DATA().recipes[t.id] then return nil end
    return t
end

local function Changed() ns.Data.Changed("crafttrack") end

---------------------------------------------------------------------------
-- What this character can make
---------------------------------------------------------------------------
-- ok, why: why = "skill" (rank too low or no profession), "unlearned" (the
-- profession window says not known), "unread" (skill allows it, window never
-- read: maybe not learned). The game's spell list wins over both: the saved
-- recipe list misses what was learned since the window was last read.
function Track.CanCraft(r, charKey)
    if charKey == ns.Gear.CharKey() and P().KnowsSpell(r) then return true end
    local c = charKey and db().skills and db().skills[charKey]
    local s = c and c.current and c.current[r.prof]
    if not s or (s.rank or 0) < (r.skill or 0) then return false, "skill" end
    local known = P().Known(charKey, r.prof)
    if known then
        if known[r.name] then return true end
        return false, "unlearned"
    end
    return true, "unread"
end

-- The recipes this character can make an item with, and those it cannot
-- (shown as "you can't make it"): { can = { r }, cannot = { r } | nil }.
local function Makers(id, ctx)
    local m = ctx.makers[id]
    if m then return m end
    m = { can = {} }
    for _, r in ipairs(ns.Market.MadeBy(id)) do
        if Track.CanCraft(r, ctx.char) then
            m.can[#m.can + 1] = r
        else
            m.cannot = m.cannot or {}
            m.cannot[#m.cannot + 1] = r
        end
    end
    ctx.makers[id] = m
    return m
end

-- One node: { id, need, have, mailA, mailO, left, how, unit (copper each:
-- the buying average, or the materials when made; nil = no price), buy,
-- cost (nil when part has no price), short (units without a price), src, r,
-- crafts, children, cannot }.
-- Make or buy is decided for the whole amount: buying 20 walks up the
-- listings (after what other parts of the tree already bought), so a cheap
-- first tier that wins for one unit can lose for twenty.
local function Expand(id, need, ctx, depth)
    local node = { id = id, need = need }
    local have = math.min(ctx.bags[id] or 0, need)
    ctx.bags[id] = (ctx.bags[id] or 0) - have
    local rest = need - have
    local m = ctx.mail[id]
    local a = m and math.min(m.a, rest) or 0
    if m then m.a = m.a - a end
    rest = rest - a
    local o = m and math.min(m.o, rest) or 0
    if m then m.o = m.o - o end
    rest = rest - o
    node.have, node.mailA, node.mailO, node.left = have, a, o, rest
    local makers = Makers(id, ctx)
    node.cannot = makers.cannot
    local unit, src = P().ItemPrice(id)
    node.src = src
    node.unit = src ~= "unknown" and unit or nil
    node.how = node.unit and "buy" or nil
    if rest > 0 then
        local from = ctx.bought[id] or 0
        local cost, r
        if depth < MAX_DEPTH and makers.can[1] then
            -- Reagents priced after what the tree already bought of them.
            cost, r = P().RouteCost(id, rest, ctx.MakersOf, 0, MAX_DEPTH - depth, nil, from, ctx.bought)
        end
        if r then
            node.r, node.crafts, node.children, node.how = r, math.ceil(rest / math.max(r.makes or 1, 1)), {}, "craft"
            node.unit = cost / rest
            for _, rg in ipairs(r.reagents or {}) do
                node.children[#node.children + 1] = Expand(rg[1], rg[2] * node.crafts, ctx, depth + 1)
            end
            ctx.steps[#ctx.steps + 1] = node
        else
            local c, info = P().BuyCost(id, rest, from)
            ctx.bought[id] = from + rest
            local priced = rest - info.short
            node.buy, node.cost, node.src = rest, c, info.src
            node.short = info.short > 0 and info.short or nil
            node.estimated = info.estimated or nil
            node.unit = priced > 0 and info.partial / priced or nil
            ctx.shop[#ctx.shop + 1] = node
            ctx.buyCost = ctx.buyCost + info.partial
            if info.short > 0 then ctx.unpriced = ctx.unpriced + 1 end
        end
    end
    return node
end

-- Mailbox counts: the last read plus purchases confirmed since.
function Track.Mail(t)
    local out = {}
    for id, m in pairs(t and t.mail or {}) do out[id] = { a = m.a or 0, o = m.o or 0 } end
    for _, b in ipairs(t and t.buys or {}) do
        out[b.id] = out[b.id] or { a = 0, o = 0 }
        out[b.id].a = out[b.id].a + b.n
    end
    return out
end

-- Crafts of the recipe logged since tracking began.
function Track.Done(t, charKey)
    local n = 0
    for _, e in ipairs(P().Crafts(charKey)) do if e.id == t.id then n = n + (e.n or 0) end end
    return math.max(0, n - (t.done0 or 0))
end

-- The whole plan for the tracked recipe (or `r`, `count` to preview one).
-- { r, count, done, left, root, steps (crafts, deepest first), shop (to
-- buy), buyCost, unpriced, value, canCraft, why }.
function Track.Plan(r, count, charKey)
    charKey = charKey or ns.Gear.CharKey()
    local t = Track.Current(charKey)
    if not r then
        if not t then return nil end
        r, count = DATA().recipes[t.id], t.n
    end
    local tracked = t and DATA().recipes[t.id] == r
    local done = tracked and Track.Done(t, charKey) or 0
    local left = math.max(0, (count or 1) - done)
    local bags = {}
    for id, b in pairs(ns.Data.Bags()) do bags[id] = b.n end
    local ctx = { char = charKey, makers = {}, bought = {}, bags = bags, mail = tracked and Track.Mail(t) or {}, steps = {}, shop = {},
        buyCost = 0, unpriced = 0 }
    function ctx.MakersOf(id) return Makers(id, ctx).can end
    local root = { id = r.creates, need = left * (r.makes or 1), r = r, crafts = left, children = {}, how = "craft", root = true,
        have = 0, mailA = 0, mailO = 0, left = left }
    for _, rg in ipairs(r.reagents or {}) do
        root.children[#root.children + 1] = Expand(rg[1], rg[2] * left, ctx, 1)
    end
    if left > 0 then ctx.steps[#ctx.steps + 1] = root end
    local ok, why = Track.CanCraft(r, charKey)
    local plan = { r = r, count = count or 1, done = done, left = left, root = root, steps = ctx.steps, shop = ctx.shop,
        buyCost = ctx.buyCost, unpriced = ctx.unpriced, canCraft = ok, why = why, tracked = tracked }
    -- What the products bring, by the planner's rule: the AH value only for as
    -- many as the market listed at your last look, the rest at the vendor.
    if r.creates then
        local v, src, _, vendor, listed = P().SellValue(r.creates)
        if src then
            local units = left * (r.makes or 1)
            local atAH = src == "ah" and math.min(units, listed or 0) or units
            plan.value = atAH * v + (units - atAH) * (vendor or 0)
            -- Where the money comes from, for the window's words: "vendor" when
            -- no unit goes to the AH, else "ah" (atVendor: units left at the vendor).
            plan.valueSrc = (src == "ah" and atAH > 0) and "ah" or "vendor"
            plan.atVendor = src == "ah" and (units - atAH) or 0
            -- Supply unknown: the vendor part is all that is sure (at least).
            plan.valueAtLeast = (src == "ah" and listed == nil) or nil
        end
    end
    -- Each step ready when every material it needs is in your bags.
    for _, step in ipairs(plan.steps) do
        step.ready = true
        for _, ch in ipairs(step.children) do
            if ch.have < ch.need then step.ready = false end
        end
        if step.ready and not plan.next then plan.next = step end
    end
    return plan
end

---------------------------------------------------------------------------
-- Tracking
---------------------------------------------------------------------------
function Track.Start(r, count, charKey)
    charKey = charKey or ns.Gear.CharKey()
    if not (r and r.id and charKey) then return false end
    local done0 = 0
    for _, e in ipairs(P().Crafts(charKey)) do if e.id == r.id then done0 = done0 + (e.n or 0) end end
    local old = Store()[charKey]
    Store()[charKey] = { id = r.id, n = math.max(1, math.floor(count or 1)), t = time(), done0 = done0,
        mail = old and old.mail or {}, mailT = old and old.mailT or nil, buys = old and old.buys or {} }
    Changed()
    return true
end

function Track.SetCount(n, charKey)
    local t = Track.Current(charKey)
    if not t then return end
    t.n = math.max(1, math.min(999, math.floor(n)))
    Changed()
end

-- Max: the most crafts of the recipe your bags cover now, from its own
-- materials only (not the mailbox, not what you could make or buy first).
-- The count is a total, so a tracked recipe's crafts already done are added.
-- Returns the count to set (1..999), or nil when the bags cover none.
function Track.MaxCount(r, charKey)
    if not (r and r.reagents and #r.reagents > 0) then return nil end
    local canMake = ns.Market.CraftPlan(r).canMake or 0
    if canMake <= 0 then return nil end
    local t = Track.Current(charKey)
    local done = (t and DATA().recipes[t.id] == r) and Track.Done(t, charKey or ns.Gear.CharKey()) or 0
    return math.min(999, done + canMake)
end

-- Recipes the game makes one per click whatever the count: Enchanting in the
-- Classic Era Craft window (an enchant asks for its target).
function Track.OnePerClick(r)
    local T = C_TradeSkillUI
    return r ~= nil and r.prof == "Enchanting" and not (type(T) == "table" and type(T.CraftRecipe) == "function")
end

function Track.Stop(charKey)
    charKey = charKey or ns.Gear.CharKey()
    local t = charKey and Store()[charKey]
    if not t then return end
    -- The mailbox counts stay: they are still true for the next craft.
    Store()[charKey] = { mail = t.mail, mailT = t.mailT, buys = t.buys }
    Changed()
end

-- Items the tracked plan still has to buy: { { id, n } } (AH helper's list).
function Track.Missing(charKey)
    local plan = Track.Plan(nil, nil, charKey)
    local out = {}
    for _, node in ipairs(plan and plan.shop or {}) do
        if node.src ~= "vendor" then out[#out + 1] = { id = node.id, n = node.buy } end
    end
    return out
end

-- One click: the next step that has its materials, as one game command.
function Track.CraftNext(charKey)
    local plan = Track.Plan(nil, nil, charKey)
    if not plan then return false, "nothing tracked." end
    if plan.left <= 0 then return false, plan.r.name .. ": done." end
    local step = plan.next
    if not step then return false, "no step has all its materials in your bags yet." end
    -- No check of our own here: the saved recipe list and rank can be stale,
    -- and Professions.Craft asks the open profession window, which knows.
    return P().Craft(step.r, step.crafts)
end

---------------------------------------------------------------------------
-- Crafting queue (D-1980): several recipes, each with a count, made in the
-- order the player set. The player builds it and sees all of it (what, how
-- many, what is still missing and what that costs) before the first press.
-- One press = one step = one game command for the first entry, with its
-- count (Professions.Craft, like the Create button with a count): the game
-- repeats the craft, not the addon. The next press starts the next step.
-- Never from a timer or an event; never in combat; a press while a step is
-- still being made does nothing; a step the game did not take stays in the
-- queue (only crafts the game reports made count). The queue never refills:
-- an entry leaves it when its count is made, or when the player removes it.
--
-- Saved per character: TALODDB.craftQueue[char] = { { id = recipe spell ID,
-- n = crafts wanted, made = crafts made since it was queued } }.
---------------------------------------------------------------------------
local QUEUE_MAX = 20        -- recipes in one queue
local COUNT_MAX = 999       -- crafts in one entry
local STEP_GAP = 1.5        -- seconds between the game's repeats of one step

local pending               -- { id, left, at }: the step the last press started

-- The character's queue, or nil when it has none (read only).
local function QGet(charKey)
    charKey = charKey or ns.Gear.CharKey()
    local all = db().craftQueue
    local q = charKey and type(all) == "table" and all[charKey]
    return type(q) == "table" and q or nil
end

-- The character's queue, made when missing (to add to it).
local function QStore(charKey)
    charKey = charKey or ns.Gear.CharKey()
    if not charKey then return nil end
    if type(db().craftQueue) ~= "table" then db().craftQueue = {} end
    local q = QGet(charKey)
    if not q then
        q = {}
        db().craftQueue[charKey] = q
    end
    return q
end

-- An emptied queue leaves no trace in the saved data.
local function Tidy(charKey)
    charKey = charKey or ns.Gear.CharKey()
    local q = QGet(charKey)
    if q and #q == 0 then db().craftQueue[charKey] = nil end
end

-- The queue's entries, in order (a copy of the list, the entries themselves).
function Track.Queue(charKey)
    local q = QGet(charKey) or {}
    local out = {}
    for i, e in ipairs(q) do out[i] = e end
    return out
end

-- Adds `n` crafts of `r` at the end (to the last entry when it is the same
-- recipe). Returns ok, message.
function Track.QueueAdd(r, n, charKey)
    local q = QStore(charKey)
    if not (q and r and r.id and DATA().recipes[r.id]) then return false, "no recipe." end
    n = math.max(1, math.min(COUNT_MAX, math.floor(Num(n) or 1)))
    local last = q[#q]
    if last and last.id == r.id then
        last.n = math.min(COUNT_MAX, last.n + n)
    else
        if #q >= QUEUE_MAX then return false, "the queue holds " .. QUEUE_MAX .. " recipes: make or remove one first." end
        q[#q + 1] = { id = r.id, n = n, made = 0 }
    end
    Changed()
    return true, string.format("queued %d x %s (%d in the queue).", n, r.name, #q)
end

function Track.QueueRemove(i, charKey)
    local q = QGet(charKey)
    if not (q and q[i]) then return end
    table.remove(q, i)
    if i == 1 then pending = nil end
    Tidy(charKey)
    Changed()
end

-- Moves entry i by delta (-1 up, 1 down); returns its new place.
function Track.QueueMove(i, delta, charKey)
    local q = QGet(charKey)
    local j = i and delta and i + delta
    if not (q and q[i] and q[j]) then return i end
    q[i], q[j] = q[j], q[i]
    if i == 1 or j == 1 then pending = nil end
    Changed()
    return j
end

-- The entry's count (crafts wanted in all, at least one more than made).
function Track.QueueSetCount(i, n, charKey)
    local q = QGet(charKey)
    local e = q and q[i]
    if not e then return end
    e.n = math.max((e.made or 0) + 1, math.min(COUNT_MAX, math.floor(n)))
    Changed()
end

function Track.QueueClear(charKey)
    local q = QGet(charKey)
    if not q then return end
    for i = #q, 1, -1 do q[i] = nil end
    pending = nil
    Tidy(charKey)
    Changed()
end

-- A craft the game reports made (Professions, UNIT_SPELLCAST_SUCCEEDED of a
-- recipe): it counts for the first entry of that recipe still short. An
-- entry made in full leaves the queue with one chat line.
function Track.QueueCrafted(spellID, charKey)
    local q = QGet(charKey)
    if not q then return end
    if pending and pending.id == spellID then
        pending.left, pending.at = pending.left - 1, GetTime()
        if pending.left <= 0 then pending = nil end
    end
    for i, e in ipairs(q) do
        if e.id == spellID and (e.made or 0) < e.n then
            e.made = (e.made or 0) + 1
            if e.made >= e.n then
                table.remove(q, i)
                local r = DATA().recipes[spellID]
                local nxt = q[1] and DATA().recipes[q[1].id]
                ns.Print(string.format("queue: %d x %s made.%s", e.n, r and r.name or "?",
                    nxt and (" Next: " .. nxt.name .. ".") or " The queue is done."))
                Tidy(charKey)
            end
            Changed()
            return
        end
    end
end

-- The queue as the window shows it: { rows = { { e, r, left, canMake,
-- ready, missing = { { id, n } } } }, shop = { { id, n, cost, short, src } },
-- buyCost, unpriced, unknown }. Materials come from the bags in queue order;
-- what an earlier entry makes counts for the later ones. The shop is what
-- the whole queue still lacks, priced by Professions.BuyCost (a part with no
-- price is never counted as one).
function Track.QueueStatus(charKey)
    local q = QGet(charKey) or {}
    local bags = {}
    for id, b in pairs(ns.Data.Bags()) do bags[id] = b.n end
    local out = { rows = {}, shop = {}, buyCost = 0, unpriced = 0, unknown = 0 }
    local short, order = {}, {}
    for i, e in ipairs(q) do
        local r = DATA().recipes[e.id]
        local left = math.max(0, e.n - (e.made or 0))
        local row = { i = i, e = e, r = r, left = left, canMake = 0, missing = {} }
        if not r then
            out.unknown = out.unknown + 1
        else
            local can = left
            for _, rg in ipairs(r.reagents or {}) do
                can = math.min(can, math.floor((bags[rg[1]] or 0) / math.max(rg[2], 1)))
            end
            row.canMake = math.max(0, can)
            row.ready = row.canMake > 0
            for _, rg in ipairs(r.reagents or {}) do
                local need = rg[2] * left
                local use = math.min(bags[rg[1]] or 0, need)
                bags[rg[1]] = (bags[rg[1]] or 0) - use
                if need > use then
                    row.missing[#row.missing + 1] = { id = rg[1], n = need - use }
                    if not short[rg[1]] then order[#order + 1] = rg[1] end
                    short[rg[1]] = (short[rg[1]] or 0) + need - use
                end
            end
            if r.creates then bags[r.creates] = (bags[r.creates] or 0) + left * (r.makes or 1) end
        end
        out.rows[#out.rows + 1] = row
    end
    local bought = {}
    for _, id in ipairs(order) do
        local n = short[id]
        local c, info = P().BuyCost(id, n, bought[id] or 0)
        bought[id] = (bought[id] or 0) + n
        local priced = n - info.short
        out.shop[#out.shop + 1] = { id = id, n = n, cost = info.short == 0 and c or nil, partial = info.partial,
            short = info.short > 0 and info.short or nil, src = info.src, unit = priced > 0 and info.partial / priced or nil }
        out.buyCost = out.buyCost + info.partial
        if info.short > 0 then out.unpriced = out.unpriced + 1 end
    end
    return out
end

-- Whether a step is still being made: the player is casting, or the game's
-- repeats of the last step are still coming.
function Track.QueueBusy()
    if S.Call(UnitCastingInfo, "player") ~= nil then return true end
    if pending and pending.left > 0 and GetTime() - pending.at < STEP_GAP then return true end
    return false
end

-- One press: the first entry, as one game command with what is left of its
-- count (capped by the game at what the bags make). Returns ok, message.
function Track.QueueStep(charKey)
    local q = QGet(charKey)
    local e = q and q[1]
    if not e then return false, "the crafting queue is empty." end
    if ns.InCombat() then return false, "not in combat." end
    local r = DATA().recipes[e.id]
    -- Unknown is never acted on: a recipe this version does not know stops the queue.
    if not r then return false, "the first recipe in the queue is not one " .. ns.NAME .. " knows: remove it." end
    if Track.QueueBusy() then return false, "still making the last step: press again when it ends." end
    local left = math.max(1, e.n - (e.made or 0))
    local ok, msg, k = P().Craft(r, left)
    if ok then
        pending = { id = r.id, left = Num(k) or 1, at = GetTime() }
        msg = "queue step: " .. msg
    end
    return ok, msg
end
Track.QueuePending = function() return pending end

---------------------------------------------------------------------------
-- Purchases and the mailbox
---------------------------------------------------------------------------
local tentative = {}       -- { { id, n, at (GetTime) } } buyouts not yet confirmed
local recent = {}          -- { { id, at } } buyouts just confirmed by the money leaving

local function Hold(id, n)
    id, n = Num(id), Num(n) or 1
    if not id then return end
    tentative[#tentative + 1] = { id = id, n = n, at = GetTime() }
end

local function Confirm(entry)
    local t = Store()
    local key = ns.Gear.CharKey()
    if not key then return end
    t[key] = t[key] or {}
    local c = t[key]
    c.buys = c.buys or {}
    c.buys[#c.buys + 1] = { id = entry.id, n = entry.n, t = time() }
    Changed()
end

local function Prune()
    local now = GetTime()
    for i = #tentative, 1, -1 do
        if now - tentative[i].at > CONFIRM_SECONDS then table.remove(tentative, i) end
    end
    for i = #recent, 1, -1 do
        if now - recent[i].at > CONFIRM_SECONDS then table.remove(recent, i) end
    end
end

local function ItemIDFromLink(link)
    return type(link) == "string" and tonumber(link:match("item:(%d+)")) or nil
end

local function HookBuys()
    if type(PlaceAuctionBid) == "function" then
        hooksecurefunc("PlaceAuctionBid", function(listType, index, bid)
            local _, _, count, _, _, _, _, _, _, buyout = S.CallMulti(10, GetAuctionItemInfo, listType, index)
            bid, buyout = Num(bid), Num(buyout)
            -- Only a buyout is yours at once; a bid can still be outbid.
            if not (bid and buyout and buyout > 0 and bid >= buyout) then return end
            local link = type(GetAuctionItemLink) == "function" and S.Call(GetAuctionItemLink, listType, index) or nil
            Hold(ItemIDFromLink(link), count)
        end)
    end
    local AH = C_AuctionHouse
    if type(AH) == "table" and type(AH.ConfirmCommoditiesPurchase) == "function" then
        hooksecurefunc(AH, "ConfirmCommoditiesPurchase", function(itemID, quantity) Hold(itemID, quantity) end)
    end
end

-- "You won an auction for %s" as a pattern.
local function WonPattern()
    local f = type(ERR_AUCTION_WON_S) == "string" and ERR_AUCTION_WON_S or "You won an auction for %s"
    local escaped = f:gsub("([%(%)%.%+%-%*%?%[%]%^%$])", "%%%1")
    return "^" .. escaped:gsub("%%s", "(.+)") .. "$"
end

local function IdByName(name)
    for _, h in ipairs(tentative) do
        if ns.Market.ItemInfo(h.id) == name then return h.id, h end
    end
    local plan = Track.Plan()
    local found
    local function Walk(node)
        if found then return end
        if ns.Market.ItemInfo(node.id) == name then found = node.id return end
        for _, ch in ipairs(node.children or {}) do Walk(ch) end
    end
    if plan then Walk(plan.root) end
    return found
end

function Track.OnWon(msg)
    if type(msg) ~= "string" then return end
    local name = msg:match(WonPattern())
    if not name then return end
    local id, held = IdByName(name)
    if held then
        for i, h in ipairs(tentative) do if h == held then table.remove(tentative, i) break end end
        Confirm(held)
    elseif id then
        -- The money may leave before the line comes: that buyout is already counted.
        Prune()
        for i, r in ipairs(recent) do
            if r.id == id then table.remove(recent, i) return end
        end
        Confirm({ id = id, n = 1 })
    end
end

-- Money left: every buyout held in the last seconds went through.
function Track.OnMoney(before, after)
    Prune()
    if not (before and after and after < before) then return end
    local now = GetTime()
    for _, h in ipairs(tentative) do
        Confirm(h)
        recent[#recent + 1] = { id = h.id, at = now }
    end
    tentative = {}
end

-- The open mailbox, read whole: { [itemID] = { a, o } }.
function Track.ReadInbox()
    local n = Num(S.Call(GetInboxNumItems))
    if not n then return nil end
    local out = {}
    local max = Num(ATTACHMENTS_MAX_RECEIVE) or 16
    for i = 1, n do
        local _, kind, info = ns.Economy.DescribeMail(i)
        local fromAH = kind == "auction" and type(info) == "table" and info.status == "won"
        for j = 1, max do
            local name, itemID, _, count = S.CallMulti(4, GetInboxItem, i, j)
            if name or itemID then
                local id = Num(itemID)
                if not id and type(GetInboxItemLink) == "function" then id = ItemIDFromLink(S.Call(GetInboxItemLink, i, j)) end
                count = Num(count) or 1
                if id then
                    out[id] = out[id] or { a = 0, o = 0 }
                    if fromAH then out[id].a = out[id].a + count else out[id].o = out[id].o + count end
                end
            end
        end
    end
    return out
end

function Track.OnInbox()
    local key = ns.Gear.CharKey()
    local mail = Track.ReadInbox()
    -- The same read is what you hold in the mailbox (Holdings.lua).
    if ns.Holdings then ns.Holdings.FromInbox(mail) end
    if not key or not mail then return end
    local c = Store()[key] or {}
    Store()[key] = c
    c.mail, c.mailT, c.buys = mail, time(), {}
    Changed()
end

local lastMoney

ns.RegisterModule("CraftTrack", {
    defaults = { craftTrack = {}, craftQueue = {} },
    init = function()
        HookBuys()
        lastMoney = Num(S.Call(GetMoney))
        -- Purchases never seen in a mailbox read go after a week.
        for _, c in pairs(Store()) do
            if type(c) == "table" and type(c.buys) == "table" then
                for i = #c.buys, 1, -1 do
                    if type(c.buys[i]) ~= "table" or time() - (c.buys[i].t or 0) > BUY_KEEP then table.remove(c.buys, i) end
                end
            end
        end
    end,
    -- /talod queue: the window; /talod queue next: one step (a typed command is a press).
    slash = function(command, rest)
        if command ~= "queue" then return false end
        if (rest or ""):match("^%s*next%s*$") then
            local _, msg = Track.QueueStep()
            if msg then ns.Print(msg) end
        elseif ns.CraftQueueUI then
            ns.CraftQueueUI.Open()
        end
        return true
    end,
    -- MAIL_SHOW comes before the letters do: only MAIL_INBOX_UPDATE is read.
    events = { "PLAYER_MONEY", "CHAT_MSG_SYSTEM", "MAIL_INBOX_UPDATE" },
    onEvent = function(event, ...)
        if event == "PLAYER_MONEY" then
            local now = Num(S.Call(GetMoney))
            Track.OnMoney(lastMoney, now)
            lastMoney = now
        elseif event == "CHAT_MSG_SYSTEM" then
            Track.OnWon(S.Value((...)))
        elseif event == "MAIL_INBOX_UPDATE" then
            Track.OnInbox()
        end
    end,
})

Track.tentative = function() return tentative end
