-- The guild bank block of the End of day export (TALOD-BANK v1, Export.BankBlock, D-2100): the gifts not sent yet,
-- in server time, how exact each time is (window reads to the hour or the day, letters and trades exact, window
-- records kept before 0.47 to the day), money or an item, gifts the format can't carry left out and counted; the
-- block between the roster and the guild chat; the receipt's B part marks what the bundle carried as sent (a gift
-- recorded after the build stays unsent, nothing is deleted); Export.Validate's bank rules; the tab's lines. The
-- bundles go through tests/session_check.py (written from the spec) as well.
local scenarios, T = ...
local check, boot = T.check, T.boot

local NOW = 1800000000
local KEY = "Brave Souls-Mockrealm"

local ROSTER = {
    { name = "Tester", rank = 1, level = 60, classFile = "PALADIN", online = true },
    { name = "Bravo", rank = 3, level = 30, classFile = "MAGE", online = true },
    { name = "Charlie", rank = 3, level = 20, classFile = "PRIEST", offline = { 0, 0, 3, 0 } },
}

local LOG = { money = {}, tabs = { {} } }
local function bankApi()
    LOG.money, LOG.tabs = {}, { {} }
    function GetNumGuildBankMoneyTransactions() return #LOG.money end
    function GetGuildBankMoneyTransaction(i)
        local e = LOG.money[i]
        return e[1], e[2], e[3], e[4], e[5], e[6], e[7]
    end
    function GetNumGuildBankTabs() return #LOG.tabs end
    function GetNumGuildBankTransactions(tab) return #LOG.tabs[tab] end
    function GetGuildBankTransaction(tab, i)
        local e = LOG.tabs[tab][i]
        return e[1], e[2], e[3], e[4], 1, nil, e[5], e[6], e[7], e[8]
    end
    function QueryGuildBankLog() end
    MAX_GUILDBANK_TABS = 8
end

local function setup()
    MOCK.now = NOW
    GetServerTime = function() return time() + 125 end
    bankApi()
    MOCK.SetGuild({ roster = ROSTER })
    local ns = boot(11509)
    MOCK.FireEvent("GUILD_ROSTER_UPDATE")
    MOCK.Tick(2.1)
    MOCK.RosterSettle()
    TALODDB.guildBankRecord = true
    return ns
end

local function bank() return TALODDB.guild.guilds[KEY].bank end

-- Two window gifts read now (2 hours ago: to the hour; 3 days 5 hours ago: to the day), then three records as 0.46
-- kept them (no p, no q): a window gift, a letter, and a trade of more of one item than the format carries.
local function gifts(ns)
    LOG.money[1] = { "deposit", "Bravo", 5000, 0, 0, 0, 2 }
    LOG.tabs[1][1] = { "deposit", "Charlie-Mockrealm", MOCK.ItemLink(2589, "Linen Cloth"), 20, 0, 0, 3, 5 }
    MOCK.FireEvent("GUILDBANKFRAME_OPENED")
    local b = bank()
    check(#b.gifts == 2 and b.gifts[1].p == "h" and b.gifts[2].p == "d", "window reads keep how exact they are")
    check(b.gifts[1].q == 1 and b.gifts[2].q == 2 and b.seq == 2, "numbered as made")
    local me = ns.Store.Me()
    b.gifts[#b.gifts + 1] = { t = time() - 5 * 86400, who = "Bravo-Mockrealm", r = "w", m = 777, c = me }
    b.gifts[#b.gifts + 1] = { t = time() - 4 * 86400, who = "Charlie-Mockrealm", r = "m", m = 12345, c = me }
    b.gifts[#b.gifts + 1] = { t = time() - 86400, who = "Bravo-Mockrealm", r = "t", i = 7, n = 20000, c = me }
    return b
end

local function lines(text)
    local out = {}
    for l in text:gmatch("([^\n]*)\n") do out[#out + 1] = l end
    return out
end

local function dump(ns, name, r, parts)
    local dir = os.getenv and os.getenv("TALOD_BUNDLE_DIR")
    if not dir or dir == "" then return end
    local E = ns.Export
    local f = assert(io.open(dir .. "/" .. name .. ".txt", "wb"))
    f:write(r.text)
    f:close()
    f = assert(io.open(dir .. "/" .. name .. ".codes", "wb"))
    for _, p in ipairs(parts) do f:write(p .. " " .. E.ShowCode(E.ReceiptCode(r.crc, r.to or 0, r.rows, p)) .. "\n") end
    f:close()
end

scenarios.export_bank_block = function()
    local ns = setup()
    gifts(ns)
    local so = ns.Groups.Offset()
    check(so == 120, "server offset " .. tostring(so))
    local now = time()
    local blk, info = ns.Export.BankBlock(so)
    check(blk ~= nil, "a block: " .. tostring(info))
    local want = {
        "TALOD-BANK^1", "V^4",
        "D^" .. (now - 5 * 86400 + so) .. "^D^W^Bravo^Mockrealm^777^^",
        "D^" .. (now - 4 * 86400 + so) .. "^E^M^Charlie^Mockrealm^12345^^",
        "D^" .. (now - (3 * 24 + 5) * 3600 + so) .. "^D^W^Charlie^Mockrealm^^2589^20",
        "D^" .. (now - 2 * 3600 + so) .. "^H^W^Bravo^Mockrealm^5000^^",
    }
    check(#blk == #want, "line count " .. #blk)
    for i = 1, #want do check(blk[i] == want[i], "line " .. i .. ": " .. tostring(blk[i])) end
    check(info.gifts == 4 and info.skipped == 1 and info.more == 0 and info.key == KEY, "info")
    check(info.upTo == 5, "carried up to record 5: " .. tostring(info.upTo))
    local b = bank()
    check(b.gifts[3].q == 3 and b.gifts[4].q == 4 and b.gifts[5].q == 5 and b.seq == 5, "older records numbered in list order")
    check(b.gifts[1].s == nil, "nothing marked by a build")
    -- Nothing waiting: no block.
    for _, g in ipairs(b.gifts) do g.s = true end
    check(ns.Export.BankBlock(so) == nil and select(2, ns.Export.BankBlock(so)) == "none", "none waiting")
end

scenarios.export_bank_compose = function()
    local ns = setup()
    local E = ns.Export
    gifts(ns)
    -- Not the End of day export (no roster): no bank block. With it: roster, then bank.
    local plain = E.Compose({ chat = false })
    check(plain == nil, "groups-only export carries no bank gifts")
    local r, rep = E.Compose({ roster = true, chat = false })
    check(r and r.bank and r.bank.gifts == 4, "bank in the bundle")
    check(r.text:find("\nTALOD-ROSTER^1\n", 1, true) < r.text:find("\nTALOD-BANK^1\nV^4\n", 1, true), "after the roster")
    check(rep.byWhy.bank_skipped and rep.byWhy.bank_skipped.n == 1, "the one it can't carry is counted")
    local ok, _, why = E.Validate(r.text)
    check(ok == true, "valid: " .. tostring(why))
    dump(ns, "bank", r, { "R", "RB", "B" })
    local off = E.Compose({ roster = true, bank = false, chat = false })
    check(off and off.bank == nil and not off.text:find("TALOD-BANK", 1, true), "opts.bank = false leaves it out")
    local entry = ns.Groups.Store().exports[#ns.Groups.Store().exports]
    -- The newest entry is the one without bank; the bank one is kept for its receipt.
    local carried
    for _, e in ipairs(ns.Groups.Store().exports) do if e.crc == r.crc then carried = e end end
    check(entry.bank == nil and carried and carried.bank and carried.bank.g == KEY and carried.bank.q == 5
        and carried.bank.n == 4, "remembered for the receipt")

    -- A gift recorded after the build: not in that bundle, so its receipt leaves it unsent.
    LOG.money[2] = { "deposit", "Charlie", 900, 0, 0, 0, 0 }
    MOCK.FireEvent("GUILDBANKLOG_UPDATE")
    local b = bank()
    check(#b.gifts == 6 and b.gifts[6].q == 6, "a later gift, record 6")
    -- R alone: the roster, no bank mark.
    local res = E.CheckReceipt(E.ReceiptCode(r.crc, 0, r.rows, "R"))
    check(res.ok and res.bank == nil and b.gifts[1].s == nil, "R marks no gift")
    res = E.CheckReceipt(E.ReceiptCode(r.crc, 0, r.rows, "RB"))
    check(res.ok and res.parts == "RB" and res.bank == 4 and res.bankMarked == 5, "RB: " .. tostring(res.bankMarked))
    for i = 1, 5 do check(b.gifts[i].s == true, "gift " .. i .. " sent") end
    check(b.gifts[6].s == nil and #b.gifts == 6, "the later gift waits; nothing deleted")
    -- The same receipt again changes nothing.
    res = E.CheckReceipt(E.ReceiptCode(r.crc, 0, r.rows, "RB"))
    check(res.ok and res.bankMarked == 0, "again: nothing new")
    -- The next export carries only the later gift.
    local r2 = E.Compose({ roster = true, chat = false })
    check(r2 and r2.bank and r2.bank.gifts == 1 and r2.bank.upTo == 6, "next export: the one gift")
    check(r2.text:find("\nTALOD-BANK^1\nV^1\nD^" .. (time() + 120) .. "^H^W^Charlie^Mockrealm^900^^\n", 1, true) ~= nil,
        "its line")
    -- Every combination is a candidate, B ones included.
    local c = E.ReceiptCandidates(carried)
    for _, p in ipairs({ "A", "C", "AC", "R", "AR", "CR", "ACR", "B", "AB", "CB", "ACB", "RB", "ARB", "CRB", "ACRB" }) do
        check(c[p] ~= nil, "candidate " .. p)
    end
end

-- More waiting than the bundle has room for: the block stays out whole, and says so.
scenarios.export_bank_full = function()
    local ns = setup()
    local E = ns.Export
    gifts(ns)
    local L = E.LIMITS
    local keep = L.bundleBytes
    -- Room for the roster, not for the gifts.
    local r0 = E.Compose({ roster = true, bank = false, chat = false })
    L.bundleBytes = r0.bytes + 64 + 40
    local r, rep = E.Compose({ roster = true, chat = false })
    L.bundleBytes = keep
    check(r and r.bank == nil and rep.byWhy.bank_big and rep.byWhy.bank_big.n == 4, "left out whole, counted")
    check(ns.ExportUI.BankLine(rep):find("Guild bank gifts not all added", 1, true), "the tab says so")
    -- The block's own cap: the oldest records go first, the rest wait.
    local cap = L.bankGifts
    L.bankGifts = 2
    local blk, info = E.BankBlock(ns.Groups.Offset())
    L.bankGifts = cap
    check(blk and info.gifts == 2 and info.more == 3 and info.upTo == 2, "two records, three wait: " .. tostring(info and info.more))
    -- The tab says how many wait for the next export (they are not "Left out").
    L.bankGifts = 2
    local _, rep2 = E.Compose({ roster = true, chat = false })
    L.bankGifts = cap
    local line = ns.ExportUI.BankLine(rep2)
    check(line:find("2 gifts", 1, true) and line:find("3 more wait for the next export", 1, true), "the rest wait: " .. line)
end

scenarios.export_bank_validate = function()
    local ns = setup()
    local E = ns.Export
    gifts(ns)
    local r = E.Compose({ roster = true, chat = false })
    local ls = lines(r.text)
    ls[#ls] = nil -- END
    local at
    for i, l in ipairs(ls) do if l == "TALOD-BANK^1" then at = i end end
    check(at ~= nil, "bank block found")
    local function bundle(copy)
        local body = table.concat(copy, "\n") .. "\n"
        return body .. "END^" .. (#copy - 1) .. "^" .. E.Crc(body) .. "\n"
    end
    local function with(i, v)
        local copy = {}
        for k, l in ipairs(ls) do copy[k] = l end
        copy[i] = v
        return E.Validate(bundle(copy))
    end
    check(E.Validate(bundle(ls)) == true, "rebuilt bundle valid")
    local function refused(wantWhy, ok, _, why)
        check(ok == false and type(why) == "string" and why:find(wantWhy, 1, true), wantWhy .. ": " .. tostring(why))
    end
    local d1, t1 = ls[at + 2], ls[at + 2]:match("^D%^(%d+)")
    refused("bank V gifts differs", with(at + 1, "V^3"))
    refused("bank V gifts", with(at + 1, "V^0"))
    refused("bank V line", with(at + 1, "V^4^1"))
    refused("D lines not in time order", with(at + 3, "D^" .. (tonumber(t1) - 1) .. "^E^M^Charlie^Mockrealm^12345^^"))
    refused("D precision", with(at + 2, (d1:gsub("%^D%^W%^", "^E^W^"))))
    refused("D precision", with(at + 3, (ls[at + 3]:gsub("%^E%^M%^", "^H^M^"))))
    refused("D route", with(at + 2, (d1:gsub("%^D%^W%^", "^D^X^"))))
    refused("D copper", with(at + 2, (d1:gsub("%^777%^%^$", "^777^5^1"))))
    refused("D copper", with(at + 2, (d1:gsub("%^777%^%^$", "^0^^"))))
    refused("D item", with(at + 4, (ls[at + 4]:gsub("%^20$", "^10001"))))
    refused("D item", with(at + 4, (ls[at + 4]:gsub("%^2589%^20$", "^^20"))))
    refused("D field count", with(at + 2, d1 .. "^"))
    refused("D time", with(at + 2, (d1:gsub("^D%^%d+", "D^1700000000"))))
    refused("D name / realm", with(at + 2, (d1:gsub("%^Bravo%^", "^B^"))))
    -- A bank block after the chat, or a second one: an unknown line where END should be.
    local moved = {}
    for k, l in ipairs(ls) do moved[k] = l end
    moved[#moved + 1] = "TALOD-BANK^1"
    moved[#moved + 1] = "V^1"
    moved[#moved + 1] = d1
    refused("unknown line", E.Validate(bundle(moved)))
    -- The bank block alone is a bundle.
    local alone = { ls[1], ls[2] }
    for k = at, #ls do alone[#alone + 1] = ls[k] end
    check(E.Validate(bundle(alone)) == true, "bank alone is valid")
end

scenarios.export_bank_ui = function()
    local ns = setup()
    local UI, E = ns.ExportUI, ns.Export
    check(UI.BankLine(nil):find("none waiting", 1, true), "nothing yet: " .. UI.BankLine(nil))
    gifts(ns)
    check(UI.BankLine(nil):find("5 gifts wait to be sent", 1, true), "before a build: " .. UI.BankLine(nil))
    -- Step 1's note says the bank gifts go in when nothing else does (the button is on).
    check(UI.NoteText(0, 0, false, false, true) == "No groups or chat: only guild bank gifts go in.", "note, no groups")
    check(UI.NoteText(2, 2, false, false, true) == "No groups ticked: only guild bank gifts go in.", "note, none ticked")
    check(select(1, UI.NoteText(0, 0, false, false, false)) == "No closed groups or new chat since your last export.", "note, nothing")
    -- Design BK-5: chat (or events) and bank gifts both waiting: the note names both.
    check(UI.NoteText(2, 2, true, false, true) == "No groups ticked: only the chat below and guild bank gifts go in.", "note, chat and bank")
    check(UI.NoteText(2, 2, true, false, false) == "No groups ticked: only the chat below goes in.", "note, chat alone")
    check(UI.NoteText(0, 0, true, false, true) == "No groups: only the new chat below and guild bank gifts go in.", "note, no groups, chat and bank")
    check(UI.NoteText(0, 0, false, true, true) == "No groups or chat: only guild events and guild bank gifts go in.", "note, events and bank")
    check(select(1, UI.NoteText(1, 0, true, false, true)) == "The 1 group listed can't go in yet; only the chat below and guild bank gifts go in.", "note, none can, chat and bank")
    local r, rep = E.Compose({ roster = true, chat = false })
    local line = UI.BankLine(rep)
    check(line:find("4 gifts", 1, true) and line:find("marked sent when the receipt comes back", 1, true), "after: " .. line)
    local out = UI.CheckReceipt(E.ReceiptCode(r.crc, 0, r.rows, "RB"))
    local said
    for _, l in ipairs(out.lines) do if l[1]:find("^Guild bank") then said = l end end
    check(said and said[1] == "Guild bank gifts confirmed: 5 gifts marked sent." and said[2] == "good",
        "receipt line: " .. tostring(said and said[1]))
    local last = ns.Groups.Store().exports[#ns.Groups.Store().exports]
    check(UI.LastState(last) == "confirmed", "no groups in it: confirmed, " .. UI.LastState(last))
    line = UI.BankLine(rep)
    check(line:find("4 gifts", 1, true) and line:find("confirmed sent", 1, true)
        and not line:find("when the receipt comes back", 1, true), "after the receipt: " .. line)
    out = UI.CheckReceipt(E.ReceiptCode(r.crc, 0, r.rows, "RB"))
    said = nil
    for _, l in ipairs(out.lines) do if l[1]:find("^Guild bank") then said = l end end
    check(said and said[1] == "Guild bank gifts: already marked sent. Nothing changed." and said[2] == "plain", "again: plain text, not the success colour (Design)")
    check(UI.BankLine(nil):find("none waiting", 1, true), "all sent: " .. UI.BankLine(nil))
end
