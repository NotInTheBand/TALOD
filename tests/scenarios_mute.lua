-- The Overview bar while enemy alerts are muted: a "Muted" tag beside the
-- count in both looks, with the colorblind palette and without the texture
-- files (text is the cue, not the bell's colour); the title gives way, never
-- the count; the other floating bars render as before; the tooltips say that
-- kill-on-sight alerts are muted too. Muting changes nothing in the list or
-- the count, and silences every alert, kill-on-sight included.
local scenarios, T = ...
local check, boot, plateAdd = T.check, T.boot, T.plateAdd

local MEDIA = { "Glyphs.tga", "Hatch.tga", "Shadow.tga" }

local function plain(text) return (tostring(text or ""):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")) end

-- The tooltip lines the game would show, as plain text.
local function tipLines()
    local out = {}
    for i = 1, GameTooltip:NumLines() do
        local l = _G["GameTooltipTextLeft" .. i]
        out[i] = plain(l and l:GetText())
    end
    return out
end

local function anchoredTo(w, rel)
    for _, p in ipairs(w._points or {}) do
        if p[1] == "RIGHT" and p[2] == rel then return true end
    end
    return false
end

-- A piece's RIGHT offset from the bar's right edge (SetPoint("RIGHT", x, 0)).
local function rightX(w)
    for _, p in ipairs(w._points or {}) do
        if p[1] == "RIGHT" and type(p[2]) == "number" then return p[2] end
    end
end

-- The mock does not pass a frame's width to a bar anchored across it, and its
-- strings are all 100 px wide: give the bar a width the game would.
local function sized(P, w)
    P._width = w
    P:Fire("OnSizeChanged")
end

-- Every widget in the mock starts 100 px wide, so a width cap shows only as a
-- call: the count must never get one.
local function watchWidth(fs)
    local seen = { set = false }
    local orig = fs.SetWidth
    fs.SetWidth = function(self, ...) seen.set = true return orig(self, ...) end
    return seen
end

-- The bar reads title, count, tag, buttons: the tag right after the
-- leftmost button, the count right before the tag, the title up to the count.
local function order(P)
    local x = rightX(P.switch) - 18 - 2
    local tagX, countX = rightX(P.offTag), rightX(P.count)
    return tagX == x - 2 and countX == x - 2 - math.ceil(P.offTag:GetWidth()) - 4 and anchoredTo(P.title, P.count),
        string.format("switch %s, tag %s, count %s", tostring(rightX(P.switch)), tostring(tagX), tostring(countX))
end

scenarios.mute_tag_text_both_looks_and_colorblind = function()
    for _, c in ipairs({
        { classic = false, colorblind = false, media = true },
        { classic = true, colorblind = false, media = true },
        { classic = false, colorblind = true, media = true },
        { classic = true, colorblind = true, media = false },
    }) do
        local label = (c.classic and "classic" or "ledger") .. (c.colorblind and ", colorblind" or "")
            .. (c.media and "" or ", no texture files")
        MOCK.missingFiles = {}
        if not c.media then
            for _, f in ipairs(MEDIA) do
                MOCK.missingFiles["Interface\\AddOns\\" .. ADDON_NAME .. "\\media\\textures\\" .. f] = true
            end
        end
        local ns = boot(11509, { db = { classicLook = c.classic or nil, colorblind = c.colorblind or nil } })
        local P = TALODPanel.floatBar
        local countCap = watchWidth(P.count)
        sized(P, 600)
        check(P.offTag and not P.offTag:IsShown(), label .. ": alerts on, no tag")
        check(anchoredTo(P.title, P.count) and rightX(P.count) == rightX(P.switch) - 18 - 2 - 2,
            label .. ": alerts on, the count by the buttons, the title runs to it")
        check(P.switch.glyph.tone == "t2", label .. ": the bell in plain text tone: " .. tostring(P.switch.glyph.tone))

        P.switch:Fire("OnClick", "LeftButton")
        check(TALODDB.alertsEnabled == false and P.switch.glyph.glyph == "belloff" and P.switch.glyph.tone == "muted",
            label .. ": muted, belloff in grey: " .. tostring(P.switch.glyph.tone))
        local tag = P.offTag
        check(tag:IsShown() and tag.value == "Muted" and plain(tag.text:GetText()) == "Muted", label .. ": the tag says Muted: "
            .. tostring(tag.text:GetText()))
        check(tag.tone == "muted", label .. ": grey, never a safety tone or unknown: " .. tostring(tag.tone))
        local col = ns.Style.ToneColor(tag.tone)
        local r, g, b = tag.text:GetTextColor()
        check(math.abs(r - col[1]) < 0.002 and math.abs(g - col[2]) < 0.002 and math.abs(b - col[3]) < 0.002,
            label .. ": the tag in its tone's colour for this palette")
        check(not (tag.shape and tag.shape:IsShown()), label .. ": no glyph inside the tag")
        local ok, where = order(P)
        check(ok, label .. ": title, count, Muted, buttons: " .. where)
        check(not countCap.set and P.title:IsShown(), label .. ": the count has no width cap; room for the title")

        P.switch:Fire("OnEnter")
        local t = tipLines()
        check(t[1] == "Enemy alerts muted", label .. ": muted tooltip title: " .. tostring(t[1]))
        check(t[2] and t[2]:find("kill-on-sight players and vanished stealthers included", 1, true)
            and t[2]:find("The list and count still show every enemy.", 1, true), label .. ": says KoS is muted too: " .. tostring(t[2]))
        check(t[#t] == "Click: turn alerts on", label .. ": hint: " .. tostring(t[#t]))
        P.switch:Fire("OnLeave")

        P.switch:Fire("OnClick", "LeftButton")
        check(TALODDB.alertsEnabled == true and not P.offTag:IsShown() and anchoredTo(P.title, P.count)
            and rightX(P.count) == rightX(P.switch) - 18 - 2 - 2 and P.switch.glyph.tone == "t2",
            label .. ": back on: no tag, the count by the buttons again")
        P.switch:Fire("OnEnter")
        t = tipLines()
        check(t[1] == "Enemy alerts on" and t[#t] == "Click: mute", label .. ": on tooltip: " .. table.concat(t, " / "))
        P.switch:Fire("OnLeave")

        -- Muted at load (the saved setting): the tag is there from the start.
        TALODDB.alertsEnabled = false
        ns.Refresh()
        P:Refresh()
        check(P.offTag:IsShown(), label .. ": a muted save shows the tag")
        TALODDB.alertsEnabled = true
        P:Refresh()
    end
    MOCK.missingFiles = {}

    -- The other floating bars carry no tag and anchor as before.
    local ns = T.fishingSetup(11509, {})

    for _, name in ipairs({ "TALODFishingHUD" }) do
        local f = _G[name]
        local bar = f and f.floatBar
        check(bar and bar.offTag == nil and anchoredTo(bar.title, bar.count), name .. ": no tag, the title runs to the count")
    end
end

scenarios.mute_list_and_count_unchanged = function()
    local function run(muted)
        local ns = boot(11509)
        sized(TALODPanel.floatBar, 600)
        ns.Journal.SetList("Shadowfang", "kos")
        TALODDB.alertsEnabled = not muted
        ns.Refresh()
        MOCK.prints, MOCK.sounds = {}, {}
        if TALODAlertText then TALODAlertText:Hide() end
        plateAdd("nameplate1", MOCK.Enemy({ level = 20, distance = 22 }))
        plateAdd("nameplate2", MOCK.Enemy({ guid = "Player-4372-0ABCDEF1", name = "Grimtooth", level = 21, distance = 30 }))
        plateAdd("nameplate3", MOCK.Enemy({ guid = "Player-4372-0ABCDEF2", name = "Hushed", level = 22, enemy = nil, canAttack = nil }))
        MOCK.Tick(1.1)
        local rows = 0
        for _, r in ipairs(TALODPanel.rows or {}) do if r:IsShown() then rows = rows + 1 end end
        local alert = TALODAlertText and TALODAlertText:IsShown() and TALODAlertText.text:GetText() or nil
        return { count = TALODPanel.count:GetText(), rows = rows, alert = alert, sounds = #MOCK.sounds,
            chat = #MOCK.prints, tag = TALODPanel.floatBar.offTag:IsShown() }
    end
    local on, off = run(false), run(true)
    check(on.count == off.count and on.count ~= nil and on.count ~= "", "the count is the same muted: "
        .. tostring(on.count) .. " / " .. tostring(off.count))
    check(on.rows == off.rows and on.rows >= 2, "the list is the same muted: " .. on.rows .. " / " .. off.rows)
    check(on.alert and on.sounds >= 1, "on: the KoS player alerts with a sound: " .. tostring(on.alert))
    check(off.alert == nil and off.sounds == 0, "muted: no centre text or sound, KoS included: " .. tostring(off.alert))
    check(not on.tag and off.tag, "the tag only while muted")
end

-- Narrow bars: the count is never cut and stays by the tag; the tag is drawn
-- whole or not at all; the title shortens, then hides, before the tag drops.
scenarios.mute_tag_narrow_width = function()
    local ns = boot(11509)
    local P = TALODPanel.floatBar
    local countCap = watchWidth(P.count)
    TALODPanel.count:SetText("")
    P:SetCount(ns.Panel.CountText({}))
    local count = P.count:GetText()
    P.switch:Fire("OnClick", "LeftButton")
    local x = rightX(P.switch) - 18 - 2
    local countW, tagW = math.ceil(P.count:GetStringWidth()), math.ceil(P.offTag:GetWidth())
    -- The bar's width for a given room left of the buttons (after the home button).
    local function widthFor(room) return room - x + 2 + 2 + 18 + 4 end
    local function at(room)
        P._width = widthFor(room)
        P:Fire("OnSizeChanged")
        return P.offTag:IsShown(), P.title:IsShown(), rightX(P.count)
    end
    local need = countW + 4 + tagW
    local tag, title = at(need + 4 + 200)
    check(tag and title and order(P), "wide: title, count, Muted, buttons")
    tag, title = at(need + 4 + 23)
    check(tag and not title and order(P), "no room for a readable title: the title hides, the tag stays")
    tag, title = at(need)
    check(tag and not title and order(P), "just room for count and tag: both whole, no title")
    local countX
    tag, title, countX = at(need - 1)
    check(not tag and title and countX == x - 2, "one pixel short: the tag drops whole, the count moves to the buttons, "
        .. "the title gets the room back: " .. tostring(countX))
    check(P.switch.glyph.glyph == "belloff", "the bell still shows muted")
    tag, title, countX = at(10)
    check(not tag and countX == x - 2 and P.count:GetText() == count and not countCap.set,
        "narrower than the count: its text whole, never capped")
    tag, title = at(need + 4 + 200)
    check(tag and title and order(P), "wide again: all back")
    P.switch:Fire("OnClick", "LeftButton")
    tag = at(10)
    check(not tag and rightX(P.count) == x - 2, "on: no tag at any width")
end

-- The bar lays out again only when something it reads moved; that must never
-- hold back a change: the tag shows on the click itself, and a new count moves
-- the tag in the same update that brings the new rows (no extra tick).
scenarios.mute_tag_same_update_as_rows = function()
    local ns = boot(11509)
    local P = TALODPanel.floatBar
    sized(P, 600)
    -- A stand-in for the font (the mock's strings are all 100 px): as wide as
    -- the plain text, and wider as the number grows, as a count does past 9.
    P.count.GetStringWidth = function(self)
        local text = plain(self:GetText())
        return 7 * #text + 7 * (tonumber(text:match("%d+")) or 0)
    end
    P:SetCount(ns.Panel.CountText({}))
    P.switch:Fire("OnClick", "LeftButton")
    check(P.offTag:IsShown(), "the tag shows on the click, before any update")
    local x = rightX(P.switch) - 18 - 2
    local before, w0 = P.count:GetText(), math.ceil(P.count:GetStringWidth())
    local tagW = math.ceil(P.offTag:GetWidth())
    -- Just room for this count and the tag.
    sized(P, w0 + 4 + tagW - x + 2 + 2 + 18 + 4)
    check(P.offTag:IsShown() and rightX(P.count) == x - 2 - tagW - 4, "just room: count and tag")
    plateAdd("nameplate1", MOCK.Enemy({ level = 20, distance = 22 }))
    plateAdd("nameplate2", MOCK.Enemy({ guid = "Player-4372-0ABCDEF1", name = "Grimtooth", level = 21, distance = 30 }))
    MOCK.Tick(1.1)
    local rows = 0
    for _, r in ipairs(TALODPanel.rows or {}) do if r:IsShown() then rows = rows + 1 end end
    local after = P.count:GetText()
    check(after ~= before and math.ceil(P.count:GetStringWidth()) > w0, "a longer count: " .. tostring(before) .. " -> "
        .. tostring(after))
    check(rows >= 2 and not P.offTag:IsShown() and rightX(P.count) == x - 2,
        "the same update: rows " .. rows .. ", the tag dropped, the count by the buttons: " .. tostring(rightX(P.count)))
    P.switch:Fire("OnClick", "LeftButton")
    P.switch:Fire("OnClick", "LeftButton")
    check(not P.offTag:IsShown() and P.switch.glyph.glyph == "belloff", "muted again, still no room: the bell says it")
    sized(P, 600)
    check(P.offTag:IsShown() and order(P), "room again: the tag is back at once")
end
