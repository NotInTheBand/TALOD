-- The ten-minute roster reads (GuildTrack.lua) and the End of day export's TRACK block (TALOD-TRACK v1,
-- Export.TrackBlock, D-2401): off by default; for officers only; every ten minutes TALOD asks for the roster and keeps
-- one read from Guild.lua's own member list once the game has sent it (online members only, sorted, the reader in it);
-- reads closer than five minutes are not kept; the block sits between the guild bank gifts and the guild chat, reads in
-- server time, oldest first; a read the format can't carry is left out and counted; the receipt's T part drops the
-- reads the bundle carried (a read kept after the build stays); Export.Validate's track rules; the tab's lines. The
-- bundles go through tests/session_check.py (written from the spec) as well.
local scenarios, T = ...
local check, boot = T.check, T.boot

local NOW = 1800000000
local KEY = "Brave Souls-Mockrealm"

local ROSTER = {
    { name = "Tester", rank = 1, level = 60, classFile = "PALADIN", zone = "Orgrimmar", online = true },
    { name = "Bravo", rank = 3, level = 30, classFile = "MAGE", zone = "Ragefire Chasm", online = true },
    { name = "Charlie", rank = 3, level = 20, classFile = "PRIEST", zone = "Durotar", offline = { 0, 0, 3, 0 } },
}

local function setup()
    MOCK.now = NOW
    GetServerTime = function() return time() + 125 end
    MOCK.SetGuild({ roster = ROSTER })
    local ns = boot(11509)
    TALODDB.guildTrackRecord = false    -- on by default; off until a scenario turns it on
    MOCK.FireEvent("GUILD_ROSTER_UPDATE")
    MOCK.Tick(2.1)
    MOCK.RosterSettle()
    return ns
end

local function track() return TALODDB.guild.guilds[KEY].track end

-- One roster read as the game would send it after TALOD asked: the roster event, Guild.lua reads it, the next tick
-- keeps it.
local function answer()
    MOCK.now = MOCK.now + 1
    MOCK.FireEvent("GUILD_ROSTER_UPDATE")
    MOCK.Tick(2.1)
    MOCK.RosterSettle()
    MOCK.Tick(0.3)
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

-- Three reads kept by hand, ten minutes apart, as the module keeps them.
local function reads(ns)
    local g = ns.Guild.Data()
    local Tr = ns.GuildTrack
    for k = 3, 1, -1 do
        local r = Tr.Snapshot(g, time() - k * 600)
        check(r ~= nil, "a read")
        check(Tr.Keep(g, r), "kept " .. k)
    end
    return g
end

scenarios.export_track_recording = function()
    local ns = setup()
    local Tr = ns.GuildTrack
    local asked = MOCK.rosterRequests
    MOCK.Tick(700)
    check(MOCK.rosterRequests == asked and track() == nil, "off: no request, nothing kept")
    TALODDB.guildTrackRecord = true
    Tr.Reset()
    MOCK.Tick(0.3)
    check(MOCK.rosterRequests == asked + 1, "on: asks for the roster")
    answer()
    local t = track()
    check(t and #t.reads == 1 and t.seq == 1 and t.reads[1].q == 1, "one read kept")
    local r = t.reads[1]
    check(r.n == 3 and #r.p == 2, "members 3, two online: " .. tostring(r.n) .. " " .. tostring(#r.p))
    check(r.p[1] == "Bravo^Mockrealm^MAGE^30^Ragefire Chasm" and r.p[2] == "Tester^Mockrealm^PALADIN^60^Orgrimmar",
        "online members, sorted: " .. tostring(r.p[1]))
    check(r.c ~= nil, "who read it")
    -- No second request before ten minutes; a roster event in between keeps nothing.
    answer()
    check(#track().reads == 1 and MOCK.rosterRequests == asked + 1, "nothing between asks")
    MOCK.now = MOCK.now + 600
    MOCK.Tick(600)
    check(MOCK.rosterRequests == asked + 2, "asks again after ten minutes")
    answer()
    check(#track().reads == 2 and track().reads[2].q == 2, "second read")
end

scenarios.export_track_keep = function()
    local ns = setup()
    local Tr = ns.GuildTrack
    local g = ns.Guild.Data()
    local r1 = Tr.Snapshot(g, time())
    check(Tr.Keep(g, r1), "kept")
    check(not Tr.Keep(g, Tr.Snapshot(g, time() + 299)), "under five minutes: not kept")
    check(Tr.Keep(g, Tr.Snapshot(g, time() + 300)), "five minutes: kept")
    -- The reader not online in it: no read.
    local me = ns.Guild.Me()
    g.members[me].online = false
    local none, why = Tr.Snapshot(g, time() + 900)
    check(none == nil and why == "me", "the reader must be in it")
    g.members[me].online = true
    -- Past MAX_WAIT the oldest go, counted.
    local keep = Tr.MAX_WAIT
    Tr.MAX_WAIT = 3
    check(Tr.Keep(g, Tr.Snapshot(g, time() + 600)) and Tr.Keep(g, Tr.Snapshot(g, time() + 900)), "two more")
    Tr.MAX_WAIT = keep
    local t = track()
    check(#t.reads == 3 and t.dropped == 1 and t.reads[1].q == 2, "oldest let go: " .. tostring(t.dropped))
    check(Tr.UnsentCount() == 3, "three wait")
    check(Tr.MarkSent(KEY, 3) == 2 and Tr.UnsentCount() == 1, "receipt drops up to 3")
    check(Tr.MarkSent(KEY, 3) == 0, "again: nothing")
    check(Tr.MarkSent("Other-Realm", 9) == 0, "another guild: nothing")
end

scenarios.export_track_block = function()
    local ns = setup()
    reads(ns)
    local g = ns.Guild.Data()
    -- A read the format can't carry: the reader not in it.
    g.track.reads[#g.track.reads + 1] = { t = time() - 60, n = 3, p = { "Bravo^Mockrealm^MAGE^30^" }, c = "x", q = 4 }
    g.track.seq = 4
    local so = ns.Groups.Offset()
    local now = time()
    local blk, info = ns.Export.TrackBlock(so)
    check(blk ~= nil, "a block: " .. tostring(info))
    local want = { "TALOD-TRACK^1", "V^3^0" }
    for k = 3, 1, -1 do
        want[#want + 1] = "T^" .. (now - k * 600 + so) .. "^3^2"
        want[#want + 1] = "P^Bravo^Mockrealm^MAGE^30^Ragefire Chasm"
        want[#want + 1] = "P^Tester^Mockrealm^PALADIN^60^Orgrimmar"
    end
    check(#blk == #want, "line count " .. #blk)
    for i = 1, #want do check(blk[i] == want[i], "line " .. i .. ": " .. tostring(blk[i])) end
    check(info.reads == 3 and info.seen == 6 and info.skipped == 1 and info.more == 0 and info.key == KEY, "info")
    check(info.upTo == 4, "carried up to read 4 (the skipped one too): " .. tostring(info.upTo))
    -- The block's own cap: the oldest go first, the rest wait.
    local L = ns.Export.LIMITS
    local cap = L.trackReads
    L.trackReads = 2
    local b2, i2 = ns.Export.TrackBlock(so)
    L.trackReads = cap
    check(b2 and i2.reads == 2 and i2.more == 2 and i2.upTo == 2 and b2[2] == "V^2^2", "two reads, two wait")
    -- Nothing waiting: no block.
    g.track.reads = {}
    check(ns.Export.TrackBlock(so) == nil and select(2, ns.Export.TrackBlock(so)) == "none", "none waiting")
end

scenarios.export_track_compose = function()
    local ns = setup()
    local E = ns.Export
    reads(ns)
    local plain = E.Compose({ chat = false })
    check(plain == nil, "groups-only export carries no roster reads")
    local r, rep = E.Compose({ roster = true, chat = false })
    check(r and r.track and r.track.reads == 3, "track in the bundle")
    check(r.text:find("\nTALOD-ROSTER^1\n", 1, true) < r.text:find("\nTALOD-TRACK^1\nV^3^0\n", 1, true), "after the roster")
    check(rep.track and rep.track.reads == 3, "reported")
    local ok, _, why = E.Validate(r.text)
    check(ok == true, "valid: " .. tostring(why))
    dump(ns, "track", r, { "R", "RT", "T" })
    local off = E.Compose({ roster = true, track = false, chat = false })
    check(off and off.track == nil and not off.text:find("TALOD-TRACK", 1, true), "opts.track = false leaves it out")
    local carried
    for _, e in ipairs(ns.Groups.Store().exports) do if e.crc == r.crc then carried = e end end
    check(carried and carried.track and carried.track.g == KEY and carried.track.q == 3 and carried.track.n == 3,
        "remembered for the receipt")
    -- A read kept after the build: not in that bundle, so it stays.
    local g = ns.Guild.Data()
    check(ns.GuildTrack.Keep(g, ns.GuildTrack.Snapshot(g, time())), "a later read, number 4")
    local res = E.CheckReceipt(E.ReceiptCode(r.crc, 0, r.rows, "R"))
    check(res.ok and res.track == nil and #track().reads == 4, "R drops nothing")
    -- Tidy up (0.53.0) waits for the T receipt too: R alone leaves the export waiting for T.
    check(E.Carried(carried) == "RT", "carried R and T: " .. E.Carried(carried))
    check(carried.live == "R", "live R only, T still missing: " .. tostring(carried.live))
    res = E.CheckReceipt(E.ReceiptCode(r.crc, 0, r.rows, "RT"))
    check(res.ok and res.parts == "RT" and res.track == 3 and res.trackMarked == 3, "RT: " .. tostring(res.trackMarked))
    check(#track().reads == 1 and track().reads[1].q == 4, "the later read waits")
    check(carried.live == "RT", "live RT: every part it carried")
    check(E.PartsUnion("AR", "CBT") == "ACRBT", "the union keeps T")
    res = E.CheckReceipt(E.ReceiptCode(r.crc, 0, r.rows, "RT"))
    check(res.ok and res.trackMarked == 0, "again: nothing new")
    -- Every combination is a candidate, the T ones included (31).
    local c = E.ReceiptCandidates(carried)
    check(#E.PARTS == 31, "31 parts")
    for _, p in ipairs(E.PARTS) do check(c[p] ~= nil, "candidate " .. p) end
    for _, p in ipairs({ "T", "RT", "ACRBT", "BT", "CRBT" }) do check(c[p] ~= nil, "candidate " .. p) end
end

scenarios.export_track_validate = function()
    local ns = setup()
    local E = ns.Export
    reads(ns)
    local r = E.Compose({ roster = true, chat = false })
    local ls = lines(r.text)
    ls[#ls] = nil -- END
    local at
    for i, l in ipairs(ls) do if l == "TALOD-TRACK^1" then at = i end end
    check(at ~= nil, "track block found")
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
    local t1 = tonumber(ls[at + 2]:match("^T%^(%d+)"))
    refused("track V reads differs", with(at + 1, "V^2^0"))
    refused("track V fields", with(at + 1, "V^0^0"))
    refused("track V line", with(at + 1, "V^3"))
    refused("T reads too close together", with(at + 5, "T^" .. (t1 + 299) .. "^3^2"))
    refused("T counts", with(at + 2, "T^" .. t1 .. "^1^2"))
    refused("T online differs", with(at + 2, "T^" .. t1 .. "^3^1"))
    refused("no exporter P line", with(at + 4, "P^Charlie^Mockrealm^PRIEST^20^Durotar"))
    refused("track P twice", with(at + 4, "P^Bravo^Mockrealm^MAGE^30^"))
    refused("track P class / level", with(at + 3, "P^Bravo^Mockrealm^Mage^30^"))
    refused("track P class / level", with(at + 3, "P^Bravo^Mockrealm^MAGE^100^"))
    refused("track P zone", with(at + 3, "P^Bravo^Mockrealm^MAGE^30^" .. string.rep("z", 65)))
    refused("track P field count", with(at + 3, "P^Bravo^Mockrealm^MAGE^30"))
    refused("T time", with(at + 2, "T^1700000000^3^2"))
    -- The track block alone is a bundle.
    local alone = { ls[1], ls[2] }
    for k = at, #ls do alone[#alone + 1] = ls[k] end
    check(E.Validate(bundle(alone)) == true, "track alone is valid")
end

scenarios.export_track_ui = function()
    local ns = setup()
    local UI, E = ns.ExportUI, ns.Export
    check(UI.TrackLine(nil) == nil, "off and nothing waiting: no line")
    TALODDB.guildTrackRecord = true
    check(UI.TrackLine(nil):find("none waiting", 1, true), "on, nothing yet: " .. UI.TrackLine(nil))
    reads(ns)
    check(UI.TrackLine(nil):find("3 reads wait to be sent", 1, true), "before a build: " .. UI.TrackLine(nil))
    check(UI.NoteText(0, 0, false, false, false, true) == "No groups or chat: only roster reads go in.", "note, track")
    check(UI.NoteText(2, 2, false, false, true, true) == "No groups ticked: only guild bank gifts and roster reads go in.",
        "note, bank and track")
    check(UI.NoteText(0, 0, false, false, true) == "No groups or chat: only guild bank gifts go in.", "bank note unchanged")
    local r, rep = E.Compose({ roster = true, chat = false })
    local line = UI.TrackLine(rep)
    check(line:find("3 reads", 1, true) and line:find("dropped here when the receipt comes back", 1, true), "after: " .. line)
    local out = UI.CheckReceipt(E.ReceiptCode(r.crc, 0, r.rows, "RT"))
    local said
    for _, l in ipairs(out.lines) do if l[1]:find("^Roster reads") then said = l end end
    check(said and said[1] == "Roster reads confirmed: 3 reads sent and dropped from this computer." and said[2] == "good",
        "receipt line: " .. tostring(said and said[1]))
    out = UI.CheckReceipt(E.ReceiptCode(r.crc, 0, r.rows, "RT"))
    said = nil
    for _, l in ipairs(out.lines) do if l[1]:find("^Roster reads") then said = l end end
    check(said and said[1] == "Roster reads: already sent. Nothing changed." and said[2] == "plain", "again: plain")
    -- After the receipt the build's line says so, as the bank line does (J1 render RR-a).
    line = UI.TrackLine(rep)
    check(line:find("3 reads", 1, true) and line:find("confirmed, dropped from this computer", 1, true)
        and not line:find("when the receipt comes back", 1, true), "after the receipt: " .. line)
end
