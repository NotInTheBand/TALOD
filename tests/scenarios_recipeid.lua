-- TALOD 0.38.1: a known recipe saves its spell ID (the built-in data's key) in
-- place of true, where TALOD knows it (contract TC01, agreed with TALOA):
-- skills[char].recipes[profession][recipe name] = spellID, else true. Every
-- reader only tests the value for truth, so older versions read it unchanged.
local scenarios, T = ...
local check, boot = T.check, T.boot

local function start(client)
    local ns = boot(client or 11509)
    MOCK.FireEvent("PLAYER_ENTERING_WORLD")
    MOCK.Tick(3.2) MOCK.Tick(0.3)
    return ns
end

-- Classic window (TradeSkill API): a name the data knows saves its ID, one it
-- does not saves true; headers are skipped as before.
scenarios.recipeid_classic_window = function()
    local ns = start(11509)
    function GetTradeSkillLine() return "Tailoring", 1, 75 end
    function GetNumTradeSkills() return 3 end
    function GetTradeSkillInfo(i)
        if i == 1 then return "Cloth", "header" end
        if i == 2 then return "Bolt of Linen Cloth", "optimal" end
        return "A Pattern Not In The Data", "easy"
    end
    MOCK.FireEvent("TRADE_SKILL_SHOW")
    local known = ns.Professions.Known(ns.Gear.CharKey(), "Tailoring")
    check(known and known["Bolt of Linen Cloth"] == 2963, "a data recipe saves its spell ID: " .. tostring(known and known["Bolt of Linen Cloth"]))
    check(known["A Pattern Not In The Data"] == true, "a name the data lacks stays true")
    check(known["Cloth"] == nil, "headers skipped")
end

-- Forever window (C_TradeSkillUI): the recipe ID is the data's key.
scenarios.recipeid_modern_window = function()
    local ns = start(16001)
    C_TradeSkillUI = {
        GetBaseProfessionInfo = function() return { professionName = "First Aid", skillLevel = 40, maxSkillLevel = 75 } end,
        GetAllRecipeIDs = function() return { 3275, 3276, 7928, 99999901 } end,
        GetRecipeInfo = function(id) return { name = id == 99999901 and "Game Only Bandage" or ("x" .. id), learned = id ~= 7928 } end,
    }
    MOCK.FireEvent("TRADE_SKILL_LIST_UPDATE")
    MOCK.Tick(0.6)
    local known = ns.Professions.Known(ns.Gear.CharKey(), "First Aid")
    check(known and known["Linen Bandage"] == 3275 and known["Heavy Linen Bandage"] == 3276, "spell IDs saved: "
        .. tostring(known and known["Linen Bandage"]))
    check(known["Silk Bandage"] == nil, "not learned: not saved")
    check(known["Game Only Bandage"] == true, "an ID the data lacks: true (the contract's data key only)")
end

-- Learned while the window was closed (NEW_RECIPE_LEARNED): the ID too.
scenarios.recipeid_learned_event = function()
    local ns = start(16001)
    MOCK.FireEvent("NEW_RECIPE_LEARNED", 2963)
    local known = ns.Professions.Known(ns.Gear.CharKey(), "Tailoring")
    check(known and known["Bolt of Linen Cloth"] == 2963, "learned event saves the ID: " .. tostring(known and known["Bolt of Linen Cloth"]))
end

-- A save from 0.38.0 holds true: the next window read turns data names into
-- IDs and leaves the rest true; nothing is dropped.
scenarios.recipeid_old_true_upgraded = function()
    local ns = start(11509)
    local c = ns.Skills.Char()
    c.recipes = { Tailoring = { ["Bolt of Linen Cloth"] = true, ["Old Unknown Pattern"] = true } }
    function GetTradeSkillLine() return "Tailoring", 1, 75 end
    function GetNumTradeSkills() return 1 end
    function GetTradeSkillInfo(i) return "Cloth", "header" end
    MOCK.FireEvent("TRADE_SKILL_SHOW")
    local known = ns.Professions.Known(ns.Gear.CharKey(), "Tailoring")
    check(known["Bolt of Linen Cloth"] == 2963, "old true upgraded to the ID: " .. tostring(known["Bolt of Linen Cloth"]))
    check(known["Old Unknown Pattern"] == true, "a name the data lacks stays true")
end

-- Readers: an ID counts as known everywhere a true did, and the store keeps it.
scenarios.recipeid_readers = function()
    local ns = start(11509)
    local c, key = ns.Skills.Char()
    c.recipes = { Tailoring = { ["Bolt of Linen Cloth"] = 2963 } }
    c.current.Tailoring = { rank = 60, max = 75, cat = "Professions" }
    local list = ns.Market.CraftList(key, "known")
    local found
    for _, pr in ipairs(list or {}) do if pr.r and pr.r.id == 2963 then found = pr end end
    check(found and found.known, "Profit list (known recipes) counts an ID as known")
    check(ns.CraftTrack.CanCraft(ns.Professions.DATA.recipes[2963], key) == true, "the craft tracker counts it")
    local plan = ns.Professions.Plan("Tailoring", 1, 30, { known = c.recipes.Tailoring })
    local boltStep, other
    for _, st in ipairs(plan.steps) do
        if st.recipe and st.recipe.id == 2963 then boltStep = boltStep or st elseif st.recipe then other = other or st end
    end
    check(boltStep == nil or boltStep.known, "the planner counts it as known")
    local plain = ns.Professions.Plan("Tailoring", 1, 30, { known = { ["Bolt of Linen Cloth"] = true } })
    local same = #plain.steps == #plan.steps
    for i, st in ipairs(plan.steps) do
        local b = plain.steps[i]
        same = same and b and (st.recipe and st.recipe.id) == (b.recipe and b.recipe.id) and st.known == b.known
    end
    check(same, "an ID plans exactly as true did")
    -- A reload keeps the numbers: the store's check passes them.
    MOCK.FireEvent("PLAYER_LOGOUT")
    ns = boot(11509, { db = TALODDB })
    MOCK.FireEvent("PLAYER_ENTERING_WORLD")
    MOCK.Tick(3.2) MOCK.Tick(0.3)
    local k2 = ns.Professions.Known(key, "Tailoring")
    check(k2 and k2["Bolt of Linen Cloth"] == 2963, "kept across a reload")
end
