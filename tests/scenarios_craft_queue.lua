-- Crafting queue (D-1980..1983): several recipes in order, one press = one
-- step (one game command with the entry's count), the materials the whole
-- queue still lacks, crafts counted from the game's own reports, and the
-- window. Never a step from an event, in combat or while one is running.
local scenarios, T = ...
local check, boot, printed = T.check, T.boot, T.printed

local LINEN, BOLT, THREAD = 2589, 2996, 2320
local BOLT_R, VEST_R = 2963, 2385

local function setup()
    MOCK.skillLines = { { "Professions", true, true }, { "Tailoring", false, nil, 60, 0, 0, 75 } }
    function GetItemInfo(id)
        if id == LINEN then return "Linen Cloth", nil, 1, 5, 0, "Trade Goods", "Cloth", 20, "", 132889, 13, 7, 5, 0 end
        if id == BOLT then return "Bolt of Linen Cloth", nil, 1, 5, 0, "Trade Goods", "Cloth", 20, "", 132890, 40, 7, 5, 0 end
        if id == THREAD then return "Coarse Thread", nil, 1, 5, 0, "Trade Goods", "Cloth", 20, "", 132891, 2, 7, 5, 0 end
    end
    local ns = boot(11509)
    MOCK.FireEvent("PLAYER_ENTERING_WORLD")
    MOCK.Tick(3.2) MOCK.Tick(0.3)
    return ns
end

local function Linen(n)
    MOCK.bags[0] = MOCK.bags[0] or {}
    for i = 1, n do MOCK.bags[0][i] = MOCK.ItemLink(LINEN, "Linen Cloth") end
    MOCK.FireEvent("BAG_UPDATE_DELAYED")
end

-- The Tailoring window open (Classic Era TradeSkill API) with `avail` bolts.
local function Window(avail, calls)
    function GetTradeSkillLine() return "Tailoring", 60, 75 end
    function GetNumTradeSkills() return 2 end
    function GetTradeSkillInfo(i)
        if i == 1 then return "Bolt of Linen Cloth", "optimal", avail end
        return "Brown Linen Vest", "optimal", 0
    end
    function DoTradeSkill(i, k) calls[#calls + 1] = { i, k } end
end

local function cast(id) MOCK.FireEvent("UNIT_SPELLCAST_SUCCEEDED", "player", "Cast-1", id) end

scenarios.craft_queue_list = function()
    local ns = setup()
    local Track, R = ns.CraftTrack, ns.ProfessionData.recipes
    local key = ns.Gear.CharKey()
    check(#Track.Queue() == 0 and ns.DB().craftQueue[key] == nil, "empty: nothing saved for a read")
    check(Track.QueueAdd(R[BOLT_R], 4), "bolts queued")
    check(Track.QueueAdd(R[BOLT_R], 2), "same recipe at the end")
    local q = Track.Queue()
    check(#q == 1 and q[1].n == 6, "merged into the last entry: " .. tostring(q[1] and q[1].n))
    Track.QueueAdd(R[VEST_R], 2)
    Track.QueueAdd(R[BOLT_R], 1)
    check(#Track.Queue() == 3, "a recipe again after another is its own entry")
    check(Track.QueueMove(3, -1) == 2 and Track.Queue()[2].id == BOLT_R, "moved up")
    check(Track.QueueMove(1, -1) == 1, "the first cannot move up")
    Track.QueueSetCount(2, 0)
    check(Track.Queue()[2].n == 1, "at least one craft")
    Track.QueueSetCount(2, 5000)
    check(Track.Queue()[2].n == 999, "at most 999")
    Track.QueueRemove(2)
    check(#Track.Queue() == 2 and Track.Queue()[2].id == VEST_R, "removed")
    -- A cap on the recipes: never a queue that grows without end.
    Track.QueueClear()
    check(ns.DB().craftQueue[key] == nil, "cleared: no trace left")
    for i = 1, 20 do Track.QueueAdd(R[i % 2 == 0 and BOLT_R or VEST_R], 1) end
    local ok, msg = Track.QueueAdd(R[2387], 1)
    check(not ok and msg:find("20 recipes"), "capped at 20: " .. tostring(msg))
    check(not Track.QueueAdd(nil, 1), "no recipe")
    Track.QueueClear()
end

scenarios.craft_queue_status = function()
    local ns = setup()
    local Track, R = ns.CraftTrack, ns.ProfessionData.recipes
    ns.Prices.Record(LINEN, 30, 200, time(), 10, "Linen Cloth")
    Linen(5)
    -- 3 bolts (6 linen), then 2 vests (2 bolts + 2 thread): the bolts the first step makes count for the vests.
    Track.QueueAdd(R[BOLT_R], 3)
    Track.QueueAdd(R[VEST_R], 2)
    local st = Track.QueueStatus()
    local bolts, vests = st.rows[1], st.rows[2]
    check(bolts.ready and bolts.canMake == 2 and bolts.left == 3, "bolts: bags make 2 of 3 now")
    check(#bolts.missing == 1 and bolts.missing[1].id == LINEN and bolts.missing[1].n == 1, "one linen short")
    check(not vests.ready, "vests wait for the bolts")
    local thread
    for _, m in ipairs(vests.missing) do
        check(m.id ~= BOLT, "the bolts come from the step before")
        if m.id == THREAD then thread = m end
    end
    check(thread and thread.n == 2, "two thread to get")
    check(#st.shop == 2 and st.shop[1].id == LINEN and st.shop[1].n == 1 and st.shop[1].cost == 30, "shop: 1 linen at 30")
    check(st.shop[2].id == THREAD and st.shop[2].src == "vendor", "thread from a vendor")
    check(st.buyCost == 30 + st.shop[2].cost, "the whole queue's cost: " .. tostring(st.buyCost))
    Track.QueueClear()
end

scenarios.craft_queue_step = function()
    local ns = setup()
    local Track, R = ns.CraftTrack, ns.ProfessionData.recipes
    local calls = {}
    local ok, msg = Track.QueueStep()
    check(not ok and msg:find("empty"), "empty queue: " .. tostring(msg))
    Linen(6)
    Track.QueueAdd(R[BOLT_R], 5)
    Track.QueueAdd(R[VEST_R], 1)
    -- Window closed: one command asks for it, nothing is made.
    ok, msg = Track.QueueStep()
    check(not ok and msg:find("Tailoring"), "needs the window: " .. tostring(msg))
    Window(3, calls)
    MOCK.units.player.combat = true
    ok, msg = Track.QueueStep()
    check(not ok and msg:find("combat") and #calls == 0, "never in combat")
    MOCK.units.player.combat = false
    ok, msg = Track.QueueStep()
    check(ok and #calls == 1 and calls[1][1] == 1 and calls[1][2] == 3, "one command, capped at what the bags make")
    check(msg:find("queue step") and msg:find("materials for 3 of 5"), "says so: " .. msg)
    -- A second press while the game repeats the step does nothing.
    cast(BOLT_R)
    ok, msg = Track.QueueStep()
    check(not ok and msg:find("still making") and #calls == 1, "busy: no second command")
    MOCK.units.player.casting = { "Bolt of Linen Cloth" }
    ok = Track.QueueStep()
    check(not ok and #calls == 1, "casting: no command")
    MOCK.units.player.casting = nil
    cast(BOLT_R) cast(BOLT_R)
    local e = Track.Queue()[1]
    check(e.id == BOLT_R and e.made == 3 and e.n == 5, "three made: " .. tostring(e.made))
    check(Track.QueuePending() == nil, "the step is over")
    -- The next press: the rest of the entry.
    ok = Track.QueueStep()
    check(ok and #calls == 2 and calls[2][2] == 2, "next press: the 2 left")
    -- A step the game did not finish stays: only made crafts count.
    MOCK.Tick(2)
    check(Track.Queue()[1].made == 3, "nothing counted that was not made")
    cast(BOLT_R) cast(BOLT_R)
    check(#Track.Queue() == 1 and Track.Queue()[1].id == VEST_R, "bolts done: the entry leaves")
    check(printed("queue: 5 x Bolt of Linen Cloth made. Next: Brown Linen Vest."), "one chat line")
    -- A craft outside the queue's recipes changes nothing.
    cast(2387)
    check(Track.Queue()[1].made == 0, "another recipe is not counted")
    -- Unknown is never acted on.
    Track.Queue()[1].id = 999999
    ok, msg = Track.QueueStep()
    check(not ok and msg:find("not one TALOD knows") and #calls == 2, "unknown recipe stops the queue")
    Track.QueueClear()
    -- Events never start a step (MOCK.blocked would fail the scenario).
    Track.QueueAdd(R[BOLT_R], 1)
    MOCK.FireEvent("BAG_UPDATE_DELAYED")
    MOCK.FireEvent("TRADE_SKILL_UPDATE")
    MOCK.Tick(5)
    check(#calls == 2, "no step from an event or a timer")
    Track.QueueClear()
end

scenarios.craft_queue_window = function()
    local ns = setup()
    local Track, R = ns.CraftTrack, ns.ProfessionData.recipes
    local UI, QUI = ns.CraftTrackUI, ns.CraftQueueUI
    local calls = {}
    Linen(4)
    -- From the tracker: Queue it adds the recipe and its count, and shows the queue.
    check(UI.Open(R[BOLT_R]), "tracker on a preview")
    UI.SetCount(2)
    UI.frame().queue:Fire("OnClick", "LeftButton")
    check(#Track.Queue() == 1 and Track.Queue()[1].n == 2, "queued from the tracker")
    check(QUI.IsShown(), "queue window shown")
    Track.QueueAdd(R[VEST_R], 1)
    local f = QUI.frame()
    QUI.Refresh()
    check(f.craft.label:GetText():find("Craft next: .*Bolt of Linen Cloth.* x2"), "Craft next names the first step: " .. tostring(f.craft.label:GetText()))
    -- The first is selected: move it down and back; only the list changes.
    f.down:Fire("OnClick", "LeftButton")
    check(Track.Queue()[1].id == VEST_R, "moved down")
    f.up:Fire("OnClick", "LeftButton")
    check(Track.Queue()[1].id == BOLT_R and #calls == 0, "moved back; nothing sent")
    f.plus:Fire("OnClick", "LeftButton")
    check(Track.Queue()[1].n == 3, "count up")
    -- Craft next: one command.
    Window(2, calls)
    f.craft:Fire("OnClick", "LeftButton")
    check(#calls == 1 and calls[1][2] == 2, "one press, one command")
    f.craft:Fire("OnClick", "LeftButton")
    check(#calls == 1, "a second press while it is made: nothing")
    -- Home, On screen: the queue piece.
    check(ns.Nav.SetPiece("queue", false) and not QUI.IsShown(), "piece hides it")
    check(ns.Nav.SetPiece("queue", true) and QUI.IsShown(), "piece shows it")
    f.remove:Fire("OnClick", "LeftButton")
    f.clear:Fire("OnClick", "LeftButton")
    check(#Track.Queue() == 0, "cleared")
    -- /talod queue opens it; /talod queue next is one step.
    T.slash("queue")
    check(QUI.IsShown(), "slash opens")
end
