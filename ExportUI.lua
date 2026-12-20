-- TALOD - Guild › End of day (officers): the closed parties and raids that go
-- in the next session export, the three steps (build, copy, receipt) and the
-- "Clear exported chat" confirmation. The tab is GuildUI's; this file builds
-- its view and owns the export's screen state.
--
-- Nothing here sends anything: the build is a background job started by a
-- click, the copy box is the shared copy popup (the officer copies and
-- pastes), and the receipt is a code the officer types back.

local ADDON_NAME, ns = ...
local Style = ns.Style
local HEX = Style.HEX
local Groups, Export, Data = ns.Groups, ns.Export, ns.Data

local UI = {}
ns.ExportUI = UI

local L = Export.LIMITS
local POPUP = ns.POPUP .. "CLEAR_EXPORTED"
local TIDY = ns.POPUP .. "TIDY_UP"

-- What goes in is chosen, never assumed: event parties (Groups, flagged as
-- an event), guild parties (you and at least GUILD_MATES members of your
-- guild: guild metrics for the bot) and records put back with Include again
-- are ticked for you; any other party, raid or battleground (a pick-up group)
-- waits unticked until the officer ticks it. on: records the officer
-- ticked; off: records the officer unticked; again: records put back with
-- Include again this session (their header says "In the next export"). Weak
-- keys: a record removed by its cleanup rule leaves nothing behind.
local state = {
    chip = "new",
    on = setmetatable({}, { __mode = "k" }),
    off = setmetatable({}, { __mode = "k" }),
    again = setmetatable({}, { __mode = "k" }),
    ver = 0,
}
UI.state = state

local function Muted(s) return HEX.muted .. s .. "|r" end
local function White(s) return HEX.white .. s .. "|r" end
local function Tone(s, tone) return Style.ToneHex(tone) .. s .. "|r" end
local function When(t) return type(t) == "number" and date("%a %d %b %H:%M", t) or "?" end
local function Day(t) return type(t) == "number" and date("%a %d %b", t) or "?" end
local function Clock(t) return type(t) == "number" and date("%H:%M", t) or "?" end
-- A kept-chat time: the clock today, with the day otherwise (chat spans days).
local function KeptAt(t)
    if type(t) ~= "number" then return nil end
    return date("%Y%m%d", t) == date("%Y%m%d") and Clock(t) or date("%d %b %H:%M", t)
end
local function KB(n) return math.floor((n or 0) / 1024 + 0.5) .. " KB" end
local function Count(n) return ns.FormatNumber and ns.FormatNumber(n or 0) or tostring(n or 0) end

local function Dur(secs)
    secs = math.floor(secs or 0)
    if secs < 3600 then return math.floor(secs / 60) .. " min" end
    return string.format("%d h %02d", math.floor(secs / 3600), math.floor(secs % 3600 / 60))
end

local function Bump() state.ver = state.ver + 1 end

local function Officer()
    return ns.Guild and ns.Guild.Mine() ~= nil and ns.GuildActivity ~= nil and ns.GuildActivity.IAmOfficer() and true or false
end
UI.Officer = Officer

local function GC() return ns.GuildChat end

-- Members of your guild besides you that make a group a guild party.
local GUILD_MATES = 1
UI.GUILD_MATES = GUILD_MATES
-- Your guild's members in the record besides you, kept per record and guild
-- (a closed record's members do not change). Your guild is the one the
-- record saw while you were grouped; your guild now only for a record that
-- has none (Review OPT-1, OPT-2: no game call when the record knows it).
local mates = setmetatable({}, { __mode = "k" })
local function Mates(s)
    local guild = type(s.me) == "table" and s.me.g or nil
    if type(guild) ~= "string" or guild == "" then
        guild = ns.Guild and ns.Guild.Mine and (ns.Guild.Mine()) or nil
    end
    if type(guild) ~= "string" or guild == "" then return 0 end
    local c = mates[s]
    if c and c.g == guild and c.packed == s.packed then return c.n end
    local n = Groups.GuildMates(s, guild)
    mates[s] = { g = guild, n = n, packed = s.packed }
    return n
end
UI.Mates = Mates
local function GuildParty(s) return Mates(s) >= GUILD_MATES end

-- Ticked or not: the officer's own tick first, else ticked only for an
-- event party, a guild party or a record put back with Include again.
local function Wanted(s)
    if state.on[s] then return true end
    if state.off[s] then return false end
    return (Groups.IsEvent(s) or state.again[s] or GuildParty(s)) and true or false
end
UI.Wanted = Wanted
-- The unticked ones as Export.JudgeAll reads them (off[record] = true).
local offView = setmetatable({}, { __index = function(_, s) return not Wanted(s) end })

---------------------------------------------------------------------------
-- What the list knows of a record
---------------------------------------------------------------------------
local KIND = { party = "Party", raid = "Raid" }

local function Title(s)
    local kind = s.bg and "Battleground" or KIND[s.kind] or "Group"
    local zones = Groups.Zones(s)
    return kind .. (zones[1] and (" · " .. zones[1][1]) or "")
end
UI.Title = Title

local function Mine(s) return s.c == ns.Store.Me() end
local function Closed(s) return not Groups.IsOpen(s) end
-- Exportable now: closed, this character's, packed, not with the bot.
local function Candidate(s)
    return Closed(s) and Mine(s) and s.packed and not Groups.IsSubmitted(s)
        and type(s.start) == "number" and type(s.stop or s.last) == "number"
end
-- Store.Me() is nil on Forever until the surname is readable (or its wait is
-- over): until then whose records are whose is unknown, never "not exported".
local function MeKnown() return ns.Store.Me() ~= nil end
-- Three dots: the game font may not draw the ellipsis character.
UI.WAITING = "Waiting for your character's name..."
UI.WAITING_MORE = "This can take up to a minute after logging in or a reload. Nothing is marked as exported until then."
UI.WAITING_WHY = "Waiting for your character's name."
-- This character's, closed and packed, not with the bot, yet missing what
-- the writer needs: why it can never go in as it is (nil otherwise).
local function CantGo(s)
    if not MeKnown() or not Mine(s) or not Closed(s) or not s.packed or Groups.IsSubmitted(s) then return nil end
    if type(s.start) ~= "number" then return "it has no start time" end
    if type(s.stop or s.last) ~= "number" then return "it has no end time" end
    return nil
end
UI.CantGo = CantGo
-- The writer's own judgement of each candidate (Export.JudgeAll), kept until
-- the ticks or the groups change, or 30 s pass.
local jMap, jKey
local function Judgements()
    local me = ns.Guild and ns.Guild.Me and ns.Guild.Me()
    local key = state.ver .. "|" .. tostring(Data.Version and Data.Version("groups") or 0) .. "|" .. math.floor(GetTime() / 30)
        .. "|" .. tostring(me)
    if jMap and jKey == key then return jMap end
    jMap, jKey = Export.JudgeAll(offView), key
    return jMap
end
-- "ok", "skip" + why, or "unknown".
local function JudgeOf(s)
    local j = Judgements()[s]
    if j then return j[1], j[2] end
    return "unknown"
end
UI.JudgeOf = JudgeOf
local function Ready(s) return Candidate(s) and JudgeOf(s) == "ok" end
local function Ticked(s) return Ready(s) and Wanted(s) end

-- "2 bench · 3 late · 1 early", or "-".
local function MarksSummary(s)
    local bench, late, early = #Groups.Bench(s), 0, 0
    if type(s.marks) == "table" then
        for key in pairs(s.marks) do
            local m = "," .. Groups.Marks(s, key) .. ","
            if m:find(",BENCH,", 1, true) then bench = bench + 1 end
            if m:find(",LATE,", 1, true) then late = late + 1 end
            if m:find(",EARLY,", 1, true) then early = early + 1 end
        end
    end
    local out = {}
    if bench > 0 then out[#out + 1] = bench .. " bench" end
    if late > 0 then out[#out + 1] = late .. " late" end
    if early > 0 then out[#out + 1] = early .. " early" end
    -- "none" is known (no marks set), never an unknown.
    return #out > 0 and table.concat(out, " · ") or "none", bench, late, early
end
UI.MarksSummary = MarksSummary
-- The Marks cell: "none" as muted text (not a tag).
local function MarksCell(s)
    local text = MarksSummary(s)
    if text == "none" then return Muted(text) end
    return text
end
UI.MarksCell = MarksCell

-- The receipt an exported record was confirmed with ("9f0e-11ab"), or nil.
local function ReceiptOf(s)
    if not Groups.IsSubmitted(s) then return nil end
    local list = Groups.Store().exports
    for _, e in ipairs(type(list) == "table" and list or {}) do
        if type(e) == "table" and e.crc == s.sub and type(e.rc) == "string" then return Export.ShowCode(e.rc) end
    end
    return nil
end
UI.ReceiptOf = ReceiptOf

-- Ticked records in the order they go in (server start, oldest first).
local function TickedList()
    local out = {}
    for _, s in ipairs(Export.Candidates()) do
        if Wanted(s) and JudgeOf(s) == "ok" then out[#out + 1] = s end
    end
    table.sort(out, function(a, b)
        if a.start ~= b.start then return a.start < b.start end
        return (a.id or 0) < (b.id or 0)
    end)
    return out
end

-- Taken by the last build / ticked then but left out.
local function LastBuild()
    local r = state.result
    if not r then return nil end
    local taken = {}
    for _, s in ipairs(r.records or {}) do taken[s] = true end
    return taken
end

-- Another character's name in the State cell: the first name, with the realm
-- only when it is not yours (Guild.Target drops it); the tooltip keeps the key.
local function GatheredName(who)
    local G = ns.Guild
    local t = (G and G.Target) and G.Target(who) or who
    local name, realm = t, nil
    if G and G.Split then name, realm = G.Split(t) end
    local first = tostring(name or t):match("^(%S+)") or tostring(name or t)
    return realm and (first .. "-" .. realm) or first
end
UI.GatheredName = GatheredName

-- The state of a row: text, tone, and why (tooltip lines).
local function RowState(s)
    if not MeKnown() then
        return "?", "unknown", UI.WAITING_WHY .. " " .. UI.WAITING_MORE
    end
    if not Mine(s) then
        local who = tostring(ns.Store.CharName(s.c) or "another character")
        return "Gathered by " .. GatheredName(who), "muted",
            "Gathered by " .. who .. ": export it from that character."
    end
    if Groups.IsArchived(s) then
        -- Short enough for the State cell (Design T-3's words cut there); the chip says Archived.
        return "Kept until " .. date("%d %b", Export.ArchiveEnds(s.arc)), "muted",
            "Archived by Tidy up: removed from this computer on " .. Day(Export.ArchiveEnds(s.arc)) .. ". Restore puts it back under Exported."
    end
    if Groups.ChangedAfterExport(s) then
        return "Changed after export", "threshold", "Marks or notes changed after your guild's bot took it. Include again sends it once more."
    end
    if Groups.IsSubmitted(s) then
        local rc = ReceiptOf(s)
        return "Exported", "good", "Your guild's bot confirmed it" .. (rc and (" (receipt " .. rc .. ")") or "") .. "."
    end
    if not s.packed then return "Getting ready", "muted", "Saved a moment after the group ends; it can be ticked then." end
    -- Cleanup can still drop the oldest unsent groups (Groups.Trim's byte
    -- cap), so the tooltip promises nothing about keeping it.
    local cant = CantGo(s)
    if cant then return "Can't go in", "threshold", "Can't go in: " .. cant .. "." end
    if not Candidate(s) then return "Can't go in", "threshold", "Can't go in: the export can't read this group." end
    -- Never shown as ready when the writer would leave it out.
    local res, why = JudgeOf(s)
    if res == "skip" then
        return "Skipped", "threshold", "Skipped: " .. tostring(Export.WHY[why] or why or "left out") .. "."
    elseif res ~= "ok" then
        return "?", "unknown", "Can't be judged now, so it stays out of the export until it can."
    end
    local taken = LastBuild()
    if taken and state.builtTicked and state.builtTicked[s] and not taken[s] and not state.builtMore[s] then
        return "Skipped", "threshold", "Left out of the last build: see the foot of the list for why."
    end
    if state.off[s] then return "Left out", "muted", "Not ticked: it waits for a later export." end
    if state.again[s] and Wanted(s) then return "In the next export", "accent", "Put back with Include again." end
    if not Wanted(s) then
        return "Not ticked", "plain", "No other member of your guild was in it. Tick it to send it."
    end
    if not state.on[s] and Groups.IsEvent(s) then
        return "Event party", "accentHi", "Flagged as an event: goes in when you build the export."
    end
    if not state.on[s] and GuildParty(s) then
        local n = Mates(s)
        return "Guild party", "accentHi", "You and " .. n .. (n == 1 and " guild member" or " guild members")
            .. ": goes in when you build the export."
    end
    return "Ticked", "plain", "Ticked by you: goes in when you build the export."
end
UI.RowState = RowState

---------------------------------------------------------------------------
-- Guild chat kept for the export
---------------------------------------------------------------------------
-- Lines, hidden lines, the first line's time, the events kept.
-- Only what is past the cursor: chat a receipt confirmed waits for Tidy up
-- (D-2337) and is not new.
local function ChatFacts()
    local G = GC()
    local rec = G and G.Record and G.Record()
    if not rec then return nil end
    local cut = tonumber(rec.cursorL) or -math.huge
    local c = type(rec.c) == "table" and rec.c or {}
    local skip = 0
    if cut > -math.huge and G.LinesAfterCursor then skip = #c - G.LinesAfterCursor() end
    local lines = #c - skip
    local first = lines > 0 and tonumber(tostring(c[skip + 1]):match("^(%d+)")) or nil
    local hidden = 0
    if type(rec.h) == "table" then
        for _, v in pairs(rec.h) do
            if type(v) == "string" and v ~= "" then
                for t in v:gmatch("%d+") do
                    if tonumber(t) > cut then hidden = hidden + 1 end
                end
            end
        end
    end
    local events = 0
    for _, m in ipairs(type(rec.m) == "table" and rec.m or {}) do
        if (tonumber(tostring(m):match("^%d+|(%d+)|")) or 0) > cut then events = events + 1 end
    end
    return { lines = lines, first = first, hidden = hidden, events = events, rec = rec, lost = rec.lost }
end
UI.ChatFacts = ChatFacts

local function Usage()
    local G = GC()
    if not (G and G.Usage) then return 0, 1, 0 end
    return G.Usage()
end

-- The newest export of the chat and how many kept lines it covers (client
-- time: its end minus the offset it was built with).
local function ClearPlan()
    local G = GC()
    local rec = G and G.Record and G.Record()
    if not rec then return nil end
    local e
    for _, x in ipairs(G.Exports()) do
        if type(x) == "table" and type(x.to) == "number" and (not e or x.to > e.to) then e = x end
    end
    if not e then return nil end
    local upto = e.to - (e.off or 0)
    local c = type(rec.c) == "table" and rec.c or {}
    -- Lines are oldest first: the last one at or before upto, by halves.
    local lo, hi = 0, #c
    while lo < hi do
        local mid = math.floor((lo + hi + 1) / 2)
        local t = tonumber(tostring(c[mid]):match("^(%d+)")) or 0
        if t <= upto then lo = mid else hi = mid - 1 end
    end
    local first = lo > 0 and tonumber(tostring(c[1]):match("^(%d+)")) or nil
    return { n = lo, from = first, to = upto, crc = e.crc, export = e }
end
UI.ClearPlan = ClearPlan

---------------------------------------------------------------------------
-- Build, copy, receipt
---------------------------------------------------------------------------
local function Redraw()
    local G = ns.GuildUI
    if G and G.Refresh then G.Refresh() end
end

-- Step 1's note when no group is ticked: listed = this character's groups
-- not yet exported (those that can't go in too), ready = those that can go
-- now, chat / events = new guild chat or guild events kept, bank = guild bank
-- gifts wait to be sent (D-2100), track = ten-minute roster reads wait (D-2401). Text and tone.
function UI.NoteText(listed, ready, chat, events, bank, track)
    local only = bank and track and "guild bank gifts and roster reads" or bank and "guild bank gifts"
        or track and "roster reads" or nil
    -- Design BK-5: when guild bank gifts (or roster reads) wait beside the chat or events, the note names them too.
    local also = (bank and track) and ", guild bank gifts and roster reads" or only and (" and " .. only) or ""
    local goes = only and " go" or " goes"
    if listed == 0 then
        if chat then return "No groups: only the new chat below" .. also .. goes .. " in.", "muted" end
        if events then return "No groups or chat: only guild events" .. also .. " go in.", "muted" end
        if only then return "No groups or chat: only " .. only .. " go in.", "muted" end
        return "No closed groups or new chat since your last export.", "muted"
    end
    if ready > 0 then
        if chat or events then return "No groups ticked: only the chat below" .. also .. goes .. " in.", "muted" end
        if only then return "No groups ticked: only " .. only .. " go in.", "muted" end
        return "None ticked: only guild and event parties are ticked for you. Tick any other group that should go in.", "muted"
    end
    local none = listed == 1 and "The 1 group listed can't go in yet" or ("None of the " .. listed .. " groups can go in yet")
    if chat then return none .. "; only the chat below" .. also .. goes .. " in.", "muted" end
    if events then return none .. "; only guild events" .. also .. " go in.", "muted" end
    if only then return none .. "; only " .. only .. " go in.", "muted" end
    if listed == 1 then return "The 1 group listed can't go in yet. Point at its state to see why.", "threshold" end
    return listed .. " groups listed, none can go in yet. Point at a row's state to see why.", "threshold"
end

-- The roster's line in "What goes in": after a build what went in (or why
-- it didn't), before one the member count the game lists now; and when the
-- guild's bot or website last confirmed a roster.
function UI.RosterLine(rep)
    local text
    if rep and rep.roster then
        local r = rep.roster
        text = "Guild roster  " .. White(Count(r.members) .. (r.members == 1 and " member" or " members"))
            .. Muted(" · officer notes " .. (r.notes and "included" or "not readable at your rank"))
        if (r.skipped or 0) > 0 then
            text = text .. Muted(" · ") .. Tone(Count(r.skipped) .. " left out: your guild's bot or website can't take " .. (r.skipped == 1 and "it" or "them"), "threshold")
        end
    else
        local why
        for _, e in ipairs(rep and rep.left or {}) do
            if e.why:find("^roster_") and e.why ~= "roster_skipped" then why = e.text:gsub("^guild roster:? ?", "") end
        end
        if why then
            text = Tone("Guild roster not added", "threshold") .. Muted("  (" .. why .. ")")
        else
            local n = type(GetNumGuildMembers) == "function" and ns.Secret.Value(ns.Secret.Call(GetNumGuildMembers)) or nil
            text = "Guild roster  " .. Muted((type(n) == "number" and n > 0) and (Count(n) .. " members, read at the build")
                or "read at the build")
        end
    end
    local sent = Groups.Store().rosterSent
    if type(sent) == "table" and type(sent.at) == "number" then text = text .. Muted(" · last confirmed " .. When(sent.at)) end
    return text
end

-- The last export's state in the foot. A receipt without A (roster, chat or
-- bank only) leaves the groups it carried waiting for their own receipt
-- (the bot's, D-1586), so it does not read as all confirmed.
function UI.LastState(e)
    if not e.rc then return "not confirmed yet" end
    local starts = {}
    for _, t in ipairs(type(e.starts) == "table" and e.starts or {}) do starts[t] = true end
    for _, s in ipairs(Groups.Store().list or {}) do
        if type(s) == "table" and s.c == e.c and starts[s.start] and not Groups.IsSubmitted(s) then
            return "confirmed; its groups wait for their own receipt"
        end
    end
    return "confirmed"
end

-- The guild bank's line in "What goes in" (D-2100): after a build how many
-- gifts went in (or why not), before one how many wait to be sent.
-- Every gift a build carried (record numbers up to upTo) is marked sent: its
-- receipt came back.
local function BankSent(b)
    local B = ns.GuildBank
    if not (B and type(B.Unsent) == "function" and type(b.upTo) == "number") then return false end
    for _, rec in ipairs(B.Unsent()) do
        if type(rec.q) == "number" and rec.q <= b.upTo then return false end
    end
    return true
end

function UI.BankLine(rep)
    local B = ns.GuildBank
    if rep and rep.bank then
        local b = rep.bank
        local line = "Guild bank gifts  " .. White(Count(b.gifts) .. (b.gifts == 1 and " gift" or " gifts"))
            .. Muted(BankSent(b) and " · confirmed sent" or " · marked sent when the receipt comes back")
        -- More than one export carries: the rest wait (they are not "Left out").
        if (tonumber(b.more) or 0) > 0 then
            line = line .. Muted(" · ") .. Tone(Count(b.more) .. " more wait for the next export", "threshold")
        end
        return line
    end
    for _, e in ipairs(rep and rep.left or {}) do
        if e.why == "bank_big" then return Tone("Guild bank gifts not all added", "threshold") .. Muted("  (" .. e.text .. ")") end
    end
    local n = B and type(B.UnsentCount) == "function" and B.UnsentCount() or 0
    if n == 0 then return "Guild bank gifts  " .. Muted("none waiting") end
    return "Guild bank gifts  " .. Muted(Count(n) .. (n == 1 and " gift waits" or " gifts wait") .. " to be sent")
end

-- Every read a build carried (read numbers up to upTo) is gone from this
-- computer: its receipt came back (J1 render RR-a, as BankSent).
local function TrackSent(t)
    local T = ns.GuildTrack
    if not (T and type(T.Unsent) == "function" and type(t.upTo) == "number") then return false end
    for _, r in ipairs(T.Unsent()) do
        if type(r.q) == "number" and r.q <= t.upTo then return false end
    end
    return true
end

-- The ten-minute roster reads' line in "What goes in" (D-2401): after a build
-- how many reads went in, before one how many wait; nothing when the setting is
-- off and none wait.
function UI.TrackLine(rep)
    local T = ns.GuildTrack
    if rep and rep.track then
        local t = rep.track
        local line = "Roster reads  " .. White(Count(t.reads) .. (t.reads == 1 and " read" or " reads"))
            .. Muted(TrackSent(t) and " · confirmed, dropped from this computer" or " · dropped here when the receipt comes back")
        if (tonumber(t.more) or 0) > 0 then
            line = line .. Muted(" · ") .. Tone(Count(t.more) .. " more wait for the next export", "threshold")
        end
        return line
    end
    for _, e in ipairs(rep and rep.left or {}) do
        if e.why == "track_big" then return Tone("Roster reads not all added", "threshold") .. Muted("  (" .. e.text .. ")") end
    end
    local n = T and type(T.UnsentCount) == "function" and T.UnsentCount() or 0
    if n == 0 then
        if not (T and T.Recording and T.Recording()) then return nil end
        return "Roster reads  " .. Muted("none waiting (one every ten minutes while you play)")
    end
    return "Roster reads  " .. Muted(Count(n) .. (n == 1 and " read waits" or " reads wait") .. " to be sent")
end

local function TrackWaits()
    local T = ns.GuildTrack
    return T and type(T.UnsentCount) == "function" and T.UnsentCount() > 0 or false
end

local function NothingNew()
    if #TickedList() > 0 then return false end
    if TrackWaits() then return false end
    local B = ns.GuildBank
    if B and type(B.UnsentCount) == "function" and B.UnsentCount() > 0 then return false end
    local f = ChatFacts()
    return not (f and (f.lines > 0 or f.events > 0))
end

function UI.Build()
    if not Officer() then return false, "officer" end
    if not MeKnown() then return false, "me" end
    if ns.InCombat() then return false, "combat" end
    if Export.Busy() then return false, "busy" end
    local list = TickedList()
    local only = {}
    state.builtTicked, state.builtMore = {}, {}
    for i, s in ipairs(list) do
        only[s] = true
        state.builtTicked[s] = true
        if i > L.blocks then state.builtMore[s] = true end
    end
    state.building, state.stopped, state.result, state.report, state.refused = true, false, nil, nil, nil
    -- The End of day export carries the guild roster too (whole, or not at all).
    local ok, why = Export.Build({ only = only, validate = true, roster = true }, function(result, report)
        state.building = false
        state.result, state.report = result, report
        state.refused = not result and report and report.refused or nil
        state.builtAt = time()
        Bump()
        -- The box opens from the officer's own click, once the build lands.
        if result and result.valid and not ns.InCombat() then UI.Copy() end
        Redraw()
    end)
    if not ok then state.building = false end
    Bump()
    Redraw()
    return ok, why
end

function UI.Copy()
    local r = state.result
    if not (r and r.valid) or ns.InCombat() or state.building then return false end
    return ns.Utils.Copy(r.text, "export")
end

-- A fight starts: a build under way stops and starts over on the next click.
function UI.OnCombat()
    if state.building or Export.Busy() then
        if Data.Cancel then Data.Cancel(Export.JOB) end
        state.building, state.stopped = false, true
        Bump()
    end
    Redraw()
end

local CHAT_WHY = {
    already = "Chat: this receipt was taken before. Nothing changed.",
    earlier = "Chat: type the receipt of the earlier export first.",
    order = "Chat: made before a newer receipt. Build and paste again.",
    nomatch = "Chat: not found for this receipt.",
    nochat = "Chat: this export carried none.",
    error = "Chat: could not be read.",
}

-- The receipt as typed: { lines = { { text, tone } }, ok } for the screen.
function UI.CheckReceipt(code)
    local res = Export.CheckReceipt(code or "")
    local out = { ok = res.ok, res = res, lines = {} }
    local function Add(text, tone) out.lines[#out.lines + 1] = { text, tone } end
    if not res.ok then
        if res.why == "format" then
            Add("Type the 8 letters and numbers your guild's bot gave you, like 1a2b-3c4d.", "danger")
        else
            Add("This receipt isn't for a recent export. Check it was typed whole, or build and paste again.", "danger")
        end
        state.receipt = out
        return out
    end
    local e = res.export or {}
    if res.test then
        Add("This receipt came from a test copy of the site: nothing is marked, and it all goes out again in your next export. "
            .. ns.NAME .. " won't tidy up after it.", "muted")
        state.receipt = out
        Bump()
        return out
    end
    local groups = res.parts:find("A", 1, true) ~= nil
    local chat = res.parts:find("C", 1, true) ~= nil
    if groups then
        if (res.marked or 0) > 0 then
            Add("Groups confirmed: " .. res.marked .. (res.marked == 1 and " group" or " groups") .. " marked Exported.", "good")
        elseif (e.ids and #e.ids or 0) > 0 then
            Add("Groups: already marked Exported. Nothing changed.", "muted")
        end
    end
    if res.roster then
        Add("Roster confirmed: " .. Count(res.roster) .. (res.roster == 1 and " member" or " members") .. " sent.", "good")
    end
    if res.bank then
        if (res.bankMarked or 0) > 0 then
            Add("Guild bank gifts confirmed: " .. Count(res.bankMarked) .. (res.bankMarked == 1 and " gift" or " gifts")
                .. " marked sent.", "good")
        else
            Add("Guild bank gifts: already marked sent. Nothing changed.", "plain")
        end
    end
    if res.track then
        if (res.trackMarked or 0) > 0 then
            Add("Roster reads confirmed: " .. Count(res.trackMarked) .. (res.trackMarked == 1 and " read" or " reads")
                .. " sent and dropped from this computer.", "good")
        else
            Add("Roster reads: already sent. Nothing changed.", "plain")
        end
    end
    if chat then
        if res.chat then
            Add("Chat confirmed to " .. When(e.to) .. ".", "good")
        else
            Add(CHAT_WHY[res.chatWhy or "nomatch"] or CHAT_WHY.nomatch, "threshold")
        end
    end
    if #out.lines == 0 then Add("Receipt matched. Nothing changed.", "muted") end
    state.receipt = out
    Bump()
    return out
end

---------------------------------------------------------------------------
-- "Clear exported chat": the game's popup style, opened only by its button
---------------------------------------------------------------------------
-- Only our own entry: the table itself is the game's and is never assigned
-- (an assignment, even of the same table, made every game dialog run as the
-- addon: the game then refused their buttons, Remove from guild among them).
StaticPopupDialogs[POPUP] = {
    text = "Clear exported guild chat?\n\n%s",
    button1 = "Clear",
    button2 = CANCEL or "Cancel",
    OnAccept = function()
        local G = GC()
        if G and G.ClearExported and G.ClearExported() then
            ns.Print("Exported guild chat cleared from this computer.")
        end
        Bump()
        Redraw()
    end,
    timeout = 0,
    whileDead = true,
    hideOnEscape = true,
    preferredIndex = 3,
}

-- The popup's words: the count, the dates and the export.
function UI.ClearText(plan)
    plan = plan or ClearPlan()
    if not plan then return nil end
    local rc
    local list = Groups.Store().exports
    for _, e in ipairs(type(list) == "table" and list or {}) do
        if type(e) == "table" and e.crc == plan.crc and type(e.rc) == "string" then rc = Export.ShowCode(e.rc) end
    end
    local head = Count(plan.n) .. (plan.n == 1 and " line" or " lines") .. " from " .. When(plan.from) .. " to " .. When(plan.to)
        .. " go from this computer. They went out in your last export"
    if rc then
        return head .. " (receipt " .. rc .. ").\n\nLines after that stay. This can't be undone."
    end
    return head .. ".\n" .. Tone("No receipt has confirmed them yet, so clear them only once your guild's bot has them.", "threshold")
        .. "\n" .. Muted("Your guild's bot won't get these lines from you.")
        .. "\n\nLines after that stay. This can't be undone."
end

function UI.AskClear()
    if ns.InCombat() then return false end
    local plan = ClearPlan()
    if not plan then return false end
    StaticPopupDialogs[POPUP].button1 = "Clear " .. Count(plan.n) .. (plan.n == 1 and " line" or " lines")
    if type(StaticPopup_Show) == "function" then StaticPopup_Show(POPUP, UI.ClearText(plan)) end
    return true
end

---------------------------------------------------------------------------
-- Tidy up (D-2335..2338): offered only once the live site confirmed every
-- part of the last export; archives groups and gifts, removes the chat.
---------------------------------------------------------------------------
local function Plural(n, one, many) return Count(n) .. " " .. (n == 1 and one or many) end

-- "2 group records and 2 guild bank gifts" (nil when neither).
local function ArchivedWords(plan)
    local parts = {}
    if #plan.groups > 0 then parts[#parts + 1] = Plural(#plan.groups, "group record", "group records") end
    if #plan.gifts > 0 then parts[#parts + 1] = Plural(#plan.gifts, "guild bank gift", "guild bank gifts") end
    return parts[1] and table.concat(parts, " and ") or nil
end

-- The line in step 3 and whether the button shows: text, tone, ready; nil when nothing to say.
function UI.TidyOffer()
    local st, missing = Export.TidyState()
    if st == "none" then return nil end
    if st == "test" then
        return "This receipt came from a test copy of the site: nothing to tidy.", "muted", false
    end
    local plan = Export.TidyPlan()
    if st == "waiting" then
        local list = Groups.Store().exports
        local e = list[#list]
        -- Nothing confirmed yet by the live site: no line at all.
        if (e.live or "") == "" then return nil end
        local groups = missing:find("A", 1, true) ~= nil
        local site = missing:gsub("A", "") ~= ""
        if groups and site then
            return "Tidy up comes once both receipts are typed: the export's, and the group records' that your guild's bot sends in a DM once you confirm them.", "muted", false
        elseif groups then
            return "Tidy up comes once the group records' receipt is typed: your guild's bot sends it in a DM once you confirm them.", "muted", false
        end
        return "Tidy up comes once the receipt from your guild's bot or website is typed.", "muted", false
    end
    if plan.total == 0 then return nil end
    local did = {}
    local arc = ArchivedWords(plan)
    if arc then did[#did + 1] = "archives " .. arc end
    if plan.chat > 0 then did[#did + 1] = "removes " .. Plural(plan.chat, "chat line", "chat lines") end
    return "Your guild's bot has these. Tidy up " .. table.concat(did, " and ") .. ".", "muted", true, plan
end

-- The popup's words (Design T-2).
function UI.TidyText(plan)
    plan = plan or Export.TidyPlan()
    local out = {}
    local arc = ArchivedWords(plan)
    if arc then
        local n = #plan.groups + #plan.gifts
        out[#out + 1] = arc .. " move" .. (n == 1 and "s" or "") .. " to Archived and " .. (n == 1 and "is" or "are")
            .. " removed after " .. Export.ARCHIVE_DAYS .. " days. Archived can show " .. (n == 1 and "it" or "them") .. " again until then."
    end
    if plan.chat > 0 then
        out[#out + 1] = Plural(plan.chat, "guild chat line is", "guild chat lines are") .. " removed now. Your guild's bot keeps "
            .. (plan.chat == 1 and "it" or "them") .. " for 90 days."
    end
    return table.concat(out, "\n\n")
end

StaticPopupDialogs[TIDY] = {
    text = "Tidy up the exported data?\n\n%s",
    button1 = "Tidy up",
    button2 = CANCEL or "Cancel",
    OnAccept = function()
        local g, b, c = Export.Tidy()
        if g + b + c > 0 then
            local parts = {}
            if g > 0 then parts[#parts + 1] = Plural(g, "group record", "group records") .. " archived" end
            if b > 0 then parts[#parts + 1] = Plural(b, "guild bank gift", "guild bank gifts") .. " archived" end
            if c > 0 then parts[#parts + 1] = Plural(c, "guild chat line", "guild chat lines") .. " removed" end
            local said = "Tidied up: " .. table.concat(parts, ", ") .. "."
            ns.Print(said)
            -- Step 3 says it too, under the receipt's answer.
            state.receipt = state.receipt or { ok = true, lines = {} }
            state.receipt.lines[#state.receipt.lines + 1] = { said, "good" }
        end
        Bump()
        Redraw()
    end,
    timeout = 0,
    whileDead = true,
    hideOnEscape = true,
    preferredIndex = 3,
}

function UI.AskTidy()
    if ns.InCombat() then return false end
    local _, _, ready, plan = UI.TidyOffer()
    if not ready then return false end
    if type(StaticPopup_Show) == "function" then StaticPopup_Show(TIDY, UI.TidyText(plan)) end
    return true
end

-- Restore: an archived record goes back under Exported.
local function Restore(s)
    if Groups.Restore(s) then Bump() end
    Redraw()
end
UI.Restore = Restore

---------------------------------------------------------------------------
-- Page status (the rail tag on End of day): chat storage from 70%
---------------------------------------------------------------------------
function UI.PageStatus()
    if not Officer() then return nil end
    local G = GC()
    if not (G and G.Record and G.Record()) then return nil end
    local _, _, pct = Usage()
    if pct >= 100 then return { text = "Guild chat storage full", count = "full", tone = "danger" } end
    if pct >= 70 then
        -- The tab's own tag turns danger at 90%; the rail says the same.
        return { text = "Guild chat storage " .. pct .. "% full", count = pct .. "%", tone = pct >= 90 and "danger" or "threshold" }
    end
    return nil
end

---------------------------------------------------------------------------
-- The tab
---------------------------------------------------------------------------
local CHIPS = { { key = "new", label = "Not exported" }, { key = "done", label = "Exported" }, { key = "arc", label = "Archived" },
    { key = "all", label = "All" } }
local RIGHT_W = 270

local function InChip(s, chip)
    -- Archived records show under Archived and All (Design TD-1), never Exported (D-2338).
    if chip == "arc" then return Groups.IsArchived(s) end
    if chip == "all" then return true end
    if Groups.IsArchived(s) then return false end
    local done = Groups.IsSubmitted(s) and not Groups.ChangedAfterExport(s)
    if chip == "done" then return done end
    -- While the name is unknown, whose groups are whose is unknown too:
    -- every group not yet exported is listed, its state "?".
    if not MeKnown() then return not done end
    -- Not exported: only this character's groups that can go (another
    -- character's, and ones that can't go in, are counted in the foot).
    return not done and Mine(s) and not CantGo(s)
end

local function Toggle(s)
    if not Candidate(s) then return end
    -- Leaving one out is always allowed; ticking only what the writer takes.
    local on = Wanted(s)
    if not on and JudgeOf(s) ~= "ok" then return end
    if on then
        state.on[s], state.off[s] = nil, true
    else
        state.on[s], state.off[s] = true, nil
    end
    Bump()
    Redraw()
end
UI.Toggle = Toggle

local function IncludeAgain(s)
    if Groups.IncludeAgain(s) then
        state.again[s] = true
        state.off[s] = nil
        state.on[s] = true
        Bump()
    end
    Redraw()
end
UI.IncludeAgain = IncludeAgain

local function OpenGroup(s)
    if s and s.id and ns.GroupsUI then ns.GroupsUI.ShowPage("history", "group", s.id) end
end

local function RowMenu(s)
    local text, tone = RowState(s)
    local rc = ReceiptOf(s)
    local can = Ready(s)
    return {
        title = Title(s), sub = text .. (rc and (" · receipt " .. rc) or ""),
        items = {
            { label = "Open the group", pick = function() OpenGroup(s) end },
            { label = "Include again", disabled = not Groups.IsSubmitted(s), why = "not exported yet",
                pick = function() IncludeAgain(s) end },
            { label = "Restore", disabled = not Groups.IsArchived(s), why = "not archived",
                pick = function() Restore(s) end },
            { label = (can and Wanted(s)) and "Untick" or "Tick", disabled = not can,
                why = not Mine(s) and "gathered by another character" or "already exported",
                notes = { { (can and Wanted(s)) and "ticked" or "not ticked", "muted" } },
                pick = function() Toggle(s) end },
        },
    }
end

local function RowTooltip(owner, s)
    local text, tone, why = RowState(s)
    local lines = { Title(s), When(s.start) .. " to " .. When(s.stop or s.last) .. Muted("  (" .. Dur(Groups.Duration(s)) .. ")") }
    if s.leader then lines[#lines + 1] = "Led by " .. Groups.Short(s.leader) end
    local marks = MarksSummary(s)
    lines[#lines + 1] = Groups.MemberCount(s) .. " players · marks: " .. (marks == "none" and Muted(marks) or marks)
    lines[#lines + 1] = Tone(text, tone) .. Muted("  " .. why)
    if Groups.Duration(s) > L.span then
        lines[#lines + 1] = Tone("Cut at 24 h", "threshold") .. Muted(": your guild's bot takes a day per group; the last "
            .. Dur(Groups.Duration(s) - L.span) .. " are left out.")
    end
    lines[#lines + 1] = Muted("Click: open the group. Right-click: more.")
    ns.Tooltip.Text(owner, lines)
end

-- The row's button: tick / untick, include again, or empty and off with why.
local function RowButton(item)
    local s = item.s
    if not s then return nil end
    if Ready(s) then
        local on = Wanted(s)
        return { label = on and "Goes in" or "Left out", kind = on and "primary" or nil, width = 64,
            tooltip = on and "Ticked: goes in the next export. Click: leave it out."
                or "Not ticked: no other member of your guild was in it. Click: tick it.",
            onClick = function() Toggle(s) end }
    end
    if Groups.IsArchived(s) then
        return { label = "Restore", width = 64, tooltip = "Restore: back under Exported, kept until you tidy up again.",
            onClick = function() Restore(s) end }
    end
    if Groups.IsSubmitted(s) then
        return { label = "Again", width = 64, tooltip = "Include again: it goes in the next export once more.",
            onClick = function() IncludeAgain(s) end }
    end
    local _, _, why = RowState(s)
    return { label = "", width = 64, enabled = false, why = why }
end
UI.RowButton = RowButton

local function BuildList(v, holder)
    v.list = Style.List(holder, { labelWidth = 104, colWidths = { 140, 110, 68 },
        columns = { name = "Group", label = "Start", "State", "Marks", "Length" },
        rowButtonWidth = 64,
        itemKey = function(item) return item.id end,
        onClick = function(item) if item.s then OpenGroup(item.s) end end,
        menu = function(item) return item.s and RowMenu(item.s) or nil end,
        rowButton = RowButton })
end

-- Records the list shows, oldest first (the order they go in).
local function Rows(chip)
    local out = {}
    local all = Groups.Sessions()
    for i = #all, 1, -1 do
        local s = all[i]
        if Closed(s) then out[#out + 1] = s end
    end
    return out
end

function UI.BuildTab(body)
    local v = CreateFrame("Frame", nil, body)
    v:SetAllPoints()

    -- Storage notice (70% and over).
    v.warn = CreateFrame("Frame", nil, v)
    v.warn:SetPoint("TOPLEFT", 0, 0)
    v.warn:SetPoint("TOPRIGHT", 0, 0)
    v.warn:SetHeight(24)
    v.warn.tag = Style.Tag(v.warn)
    v.warn.tag:SetPoint("LEFT", 0, 0)
    v.warn.text = Style.Text(v.warn, "GameFontHighlightSmall")
    v.warn.text:SetPoint("LEFT", v.warn.tag, "RIGHT", 8, 0)
    v.warn.text:SetPoint("RIGHT", 0, 0)

    v.left = Style.Card(v, "What goes in")
    v.right = Style.Card(v, "Export")
    v.right:SetWidth(RIGHT_W)
    v.left:SetPoint("BOTTOMLEFT", 0, 0)
    v.left:SetPoint("RIGHT", v.right, "LEFT", -8, 0)
    v.right:SetPoint("BOTTOMRIGHT", 0, 0)

    -- Left: chips, tick all / none, the list, the foot.
    local c = v.left.content
    v.chips = Style.Chips(c, CHIPS, function(key)
        state.chip = key
        Redraw()
    end)
    v.chips:SetPoint("TOPLEFT", 4, -4)
    v.none = Style.Button(c, "none", 44, function()
        for _, s in ipairs(Export.Candidates()) do state.on[s], state.off[s] = nil, true end
        Bump()
        Redraw()
    end, "Leaves every group out (chat still goes in).", { small = true, title = "Tick none" })
    v.none:SetPoint("TOPRIGHT", -4, -4)
    v.all = Style.Button(c, "all", 36, function()
        for k in pairs(state.off) do state.off[k] = nil end
        for _, s in ipairs(Export.Candidates()) do state.on[s] = true end
        Bump()
        Redraw()
    end, "Ticks every group not exported yet (at most " .. L.blocks .. " go in one export, oldest first).",
        { small = true, title = "Tick all" })
    v.all:SetPoint("RIGHT", v.none, "LEFT", -4, 0)
    v.tickLabel = Style.Text(c, "GameFontDisableSmall")
    v.tickLabel:SetPoint("RIGHT", v.all, "LEFT", -6, 0)
    v.tickLabel:SetText("Tick:")

    v.foot = Style.Text(c, "GameFontHighlightSmall")
    v.foot:SetPoint("BOTTOMLEFT", 6, 4)
    v.foot:SetPoint("RIGHT", -6, 0)
    v.foot:SetJustifyV("BOTTOM")
    if v.foot.SetSpacing then v.foot:SetSpacing(3) end
    if v.foot.SetWordWrap then v.foot:SetWordWrap(true) end
    v.settingsLink = Style.Button(c, "Settings › Guild", 104, function()
        if ns.Options and ns.Options.OpenSection then ns.Options.OpenSection("guild", "Keep guild chat") end
    end, "The one switch: keep guild chat for the export (off by default).", { small = true })
    v.settingsLink:SetPoint("BOTTOMRIGHT", -6, 4)

    local holder = CreateFrame("Frame", nil, c)
    holder:SetPoint("TOPLEFT", 0, -28)
    holder:SetPoint("RIGHT", 0, 0)
    holder:SetPoint("BOTTOM", v.foot, "TOP", 0, 6)
    BuildList(v, holder)

    -- Right: three numbered steps.
    local r = v.right.content
    local function Num(n, y)
        local fs = Style.Text(r, "GameFontNormalLarge")
        fs:SetPoint("TOPLEFT", 8, y)
        fs:SetText(Tone(tostring(n), "accent"))
        return fs
    end
    local function Line(anchor, dy, template)
        local fs = Style.Text(r, template or "GameFontHighlightSmall")
        fs:SetPoint("TOPLEFT", anchor, "BOTTOMLEFT", 0, dy or -4)
        fs:SetPoint("RIGHT", r, "RIGHT", -8, 0)
        if fs.SetWordWrap then fs:SetWordWrap(true) end
        if fs.SetSpacing then fs:SetSpacing(2) end
        return fs
    end

    v.n1 = Num(1, -6)
    v.build = Style.Button(r, "Build export", 120, function() UI.Build() end,
        "Builds the export over a few frames. Nothing is sent: you copy it and paste it to your guild's bot or website.",
        { kind = "primary" })
    v.build:SetPoint("TOPLEFT", 30, -6)
    v.buildNote = Line(v.build, -4)
    v.buildNote:SetPoint("TOPLEFT", v.build, "BOTTOMLEFT", 0, -4)

    v.n2 = Num(2, -72)
    v.copyText = Style.Text(r, "GameFontHighlightSmall")
    v.copyText:SetPoint("TOPLEFT", 30, -74)
    v.copyText:SetPoint("RIGHT", r, "RIGHT", -8, 0)
    if v.copyText.SetWordWrap then v.copyText:SetWordWrap(true) end
    if v.copyText.SetSpacing then v.copyText:SetSpacing(2) end
    v.copyText:SetText("Copy it (Ctrl+C) and paste it to your guild's bot or website.")
    v.copy = Style.Button(r, "Show to copy", 120, function() UI.Copy() end,
        "Shows the export selected, ready for Ctrl+C. The game cannot put text on the clipboard itself.", { small = true })
    v.copy:SetPoint("TOPLEFT", v.copyText, "BOTTOMLEFT", 0, -6)
    v.copyNote = Line(v.copy, -4, "GameFontDisableSmall")

    v.n3 = Num(3, -160)
    v.rcText = Style.Text(r, "GameFontHighlightSmall")
    v.rcText:SetPoint("TOPLEFT", 30, -162)
    v.rcText:SetPoint("RIGHT", r, "RIGHT", -8, 0)
    if v.rcText.SetWordWrap then v.rcText:SetWordWrap(true) end
    if v.rcText.SetSpacing then v.rcText:SetSpacing(2) end
    v.rcText:SetText("Type the receipt your guild's bot or website gives you.")
    v.code = Style.SearchBox(r, function(text) state.code = text end, "1a2b-3c4d")
    v.code:SetPoint("TOPLEFT", v.rcText, "BOTTOMLEFT", 0, -6)
    v.code:SetWidth(120)
    if v.code.SetMaxLetters then v.code:SetMaxLetters(12) end
    -- Keeps the typed code on a mismatch so a slip can be fixed in place.
    local function Check()
        v.code:ClearFocus()
        local out = UI.CheckReceipt(v.code:GetText() or "")
        if out.ok then v.code:SetText("") end
        Redraw()
    end
    v.check = Style.Button(r, "Check", 60, Check, "Checks the receipt against your recent exports. A match marks what your guild's bot took.", { small = true })
    v.check:SetPoint("LEFT", v.code, "RIGHT", 6, 0)
    v.code:SetScript("OnEnterPressed", function() Check() end)
    -- The receipt's answer: one font string per line (Groups, then Chat), the
    -- normal line spacing inside a wrapped one and a small gap between them.
    v.rcResult = CreateFrame("Frame", nil, r)
    v.rcResult:SetPoint("TOPLEFT", v.code, "BOTTOMLEFT", 0, -6)
    v.rcResult:SetPoint("RIGHT", r, "RIGHT", -8, 0)
    v.rcResult:SetHeight(1)
    v.rcResult.lines = {}
    function v.rcResult:SetLines(list)
        for i, text in ipairs(list) do
            local fs = self.lines[i]
            if not fs then
                fs = Style.Text(r, "GameFontHighlightSmall")
                if i == 1 then fs:SetPoint("TOPLEFT", self, "TOPLEFT", 0, 0)
                else fs:SetPoint("TOPLEFT", self.lines[i - 1], "BOTTOMLEFT", 0, -5) end
                fs:SetPoint("RIGHT", r, "RIGHT", -8, 0)
                if fs.SetWordWrap then fs:SetWordWrap(true) end
                if fs.SetSpacing then fs:SetSpacing(2) end
                self.lines[i] = fs
            end
            fs:SetText(text)
            fs:Show()
        end
        for i = #list + 1, #self.lines do self.lines[i]:SetText("") self.lines[i]:Hide() end
        self.text = table.concat(list, "\n")
    end
    function v.rcResult:GetText() return self.text or "" end
    -- Tidy up (D-2336): under the answer lines, only when it is sure.
    v.tidy = Style.Button(r, "Tidy up…", 90, function() UI.AskTidy() end,
        "Archives the group records and guild bank gifts your guild's bot or website confirmed, and removes their chat, after a confirmation.",
        { small = true })
    v.tidy:Hide()
    v.clear = Style.Button(r, "Clear exported chat…", 150, function() UI.AskClear() end,
        "Removes the guild chat your last export carried from this computer, after a confirmation.",
        { small = true, kind = "danger" })
    v.clear:SetPoint("BOTTOMLEFT", 8, 6)

    -- The stage line alone, from the build job as it moves: no redraw.
    function v:Progress()
        if self:IsVisible() and (state.building or Export.Busy()) and not ns.InCombat() then
            self.buildNote:SetText(UI.ProgressText())
        end
    end

    function v:Footer()
        return "Build, copy, paste it to your guild's bot or website, then type its receipt. Nothing leaves the game from here."
    end

    function v:Refresh()
        local officer = Officer()
        local fight = ns.InCombat()
        local G = GC()
        local facts = ChatFacts()
        local recording = G and G.Recording and G.Recording() or false

        -- Storage notice.
        local bytes, cap, pct = Usage()
        local showWarn = facts ~= nil and pct >= 70
        self.warn:SetShown(showWarn)
        if showWarn then
            if pct >= 100 then
                -- Never a count: the kept chat does not know how many went.
                self.warn.tag:Set("Full", "danger")
                local lost = type(facts.lost) == "number" and facts.lost > 0 and facts.lost or nil
                -- The kept time is the last one dropped (that line is gone too); a date
                -- when it is not today, since chat spans days.
                local at = KeptAt(lost)
                self.warn.text:SetText(at and ("Guild chat up to " .. at .. " has been dropped to make room. Export to keep the rest.")
                    or "Some older guild chat has been dropped to make room. Export to keep the rest.")
            elseif pct >= 90 then
                self.warn.tag:Set(pct .. "% full", "danger")
                self.warn.text:SetText(string.format("%.1f of %d MB kept. Export now.", bytes / 1048576, math.floor(cap / 1048576 + 0.5)))
            else
                self.warn.tag:Set(pct .. "% full", "threshold")
                self.warn.text:SetText(string.format("%.1f of %d MB kept since your last confirmed export. Export soon: once it is full, the oldest lines are dropped.",
                    bytes / 1048576, math.floor(cap / 1048576 + 0.5)))
            end
        end
        -- Confirmed chat waiting for Tidy up: the notice says Tidy up frees it.
        if showWarn and pct < 100 then
            local _, _, ready = UI.TidyOffer()
            local waiting = G and G.Confirmed and G.Confirmed() or 0
            if ready and waiting > 0 then self.warn.text:SetText(self.warn.text:GetText() .. " Tidy up frees it.") end
        end
        local top = showWarn and -30 or 0
        self.left:SetPoint("TOPLEFT", 0, top)
        self.right:SetPoint("TOPRIGHT", 0, top)

        if not officer then
            self.list:SetItems({ { text = Muted("Only officers can export.") } })
            self.foot:SetText("")
            self.build:SetEnabled(false, "officers only")
            self.copy:SetEnabled(false, "officers only")
            self.check:SetEnabled(false, "officers only")
            self.clear:SetEnabled(false, "officers only")
            self.tidy:Hide()
            self.settingsLink:Hide()
            return
        end

        -- The list.
        local chip = state.chip
        self.chips:Select(chip)
        local data = Data.List(self.list, {
            name = "export:list", sources = { "groups", "me" }, key = { chip, state.ver, ns.Store.Me() }, maxAge = 60,
            empty = chip == "done" and "Nothing exported yet."
                or chip == "arc" and "Nothing archived. Tidy up archives what your guild's bot or website confirmed."
                or not MeKnown() and UI.WAITING or "No closed groups to export.",
            build = function(add)
                local counts = { new = 0, done = 0, arc = 0, all = 0 }
                for _, s in ipairs(Rows()) do
                    counts.all = counts.all + 1
                    if InChip(s, "arc") then counts.arc = counts.arc + 1 end
                    if InChip(s, "done") then counts.done = counts.done + 1 elseif InChip(s, "new") then counts.new = counts.new + 1 end
                    if InChip(s, chip) then add(s, { id = s.id, s = s, time = s.start }) end
                end
                return counts
            end,
            row = function(s)
                local text, tone = RowState(s)
                local leader = s.leader and (", led by " .. (s.leader == (ns.Guild.Me and ns.Guild.Me()) and "you" or Groups.Short(s.leader))) or ""
                return {
                    id = s.id, s = s,
                    label = When(s.start), sort = { label = s.start },
                    text = Title(s) .. Muted(" · " .. Groups.MemberCount(s) .. leader),
                    accent = state.focus == s and Style.COLORS.accent or nil,
                    -- Over 24 h: the Length itself says so (the tooltip says what is cut).
                    cols = { { tag = text, tone = tone }, MarksCell(s),
                        Groups.Duration(s) > L.span and { tag = Dur(Groups.Duration(s)), tone = "threshold" } or Dur(Groups.Duration(s)) },
                    tooltip = function(owner) RowTooltip(owner, s) end,
                }
            end,
        })
        for _, k in ipairs(CHIPS) do self.chips:SetCount(k.key, data[k.key]) end
        if not MeKnown() then self.chips:SetCount("new", ns.UnknownText("?")) end
        -- What the list leaves out of Not exported, counted.
        local cantN, otherN, listedN, readyN = 0, 0, 0, 0
        if MeKnown() then
            for _, s in ipairs(Rows()) do
                if CantGo(s) then cantN, listedN = cantN + 1, listedN + 1
                elseif not Mine(s) then
                    if not Groups.IsSubmitted(s) then otherN = otherN + 1 end
                elseif InChip(s, "new") then
                    listedN = listedN + 1
                    if Ready(s) then readyN = readyN + 1 end
                end
            end
        end

        -- The foot: what else goes in, what was left out, the size. Under
        -- Archived: what is archived and when it goes.
        local lines = {}
        local ticked = TickedList()
        local rep = state.report
        local r = state.result
        if chip == "arc" then
            lines[#lines + 1] = "Archived  " .. Muted("removed " .. Export.ARCHIVE_DAYS .. " days after Tidy up · Restore puts a group back under Exported")
            local B = ns.GuildBank
            local gifts = B and B.EachArchived and B.EachArchived() or 0
            if gifts > 0 then
                lines[#lines + 1] = "Also archived  " .. Muted(Count(gifts) .. (gifts == 1 and " guild bank gift" or " guild bank gifts"))
            end
            self.settingsLink:Hide()
        end
        if chip ~= "arc" then
            self.settingsLink:SetShown(not recording)
            if facts and facts.lines > 0 then
                lines[#lines + 1] = "Guild chat  " .. White(When(facts.first) .. " to " .. (recording and "now" or "where recording stopped"))
                    .. Muted(" · " .. Count(facts.lines) .. " lines" .. (facts.hidden > 0 and (" · " .. Count(facts.hidden) .. " hidden by the game") or ""))
            elseif recording then
                lines[#lines + 1] = "Guild chat  " .. Muted("no new lines yet")
            else
                lines[#lines + 1] = Tone("Guild chat not kept", "threshold") .. Muted("  (off: the export carries group attendance only)")
            end
            if recording or (facts and facts.events > 0) then
                lines[#lines + 1] = "Guild events  " .. Muted(Count(facts and facts.events or 0) .. " joins, leaves and rank changes seen")
            else
                lines[#lines + 1] = "Guild events  " .. Muted("need guild chat on")
            end
            lines[#lines + 1] = UI.RosterLine(rep)
            lines[#lines + 1] = UI.BankLine(rep)
            local trackLine = UI.TrackLine(rep)
            if trackLine then lines[#lines + 1] = trackLine end
            local left = {}
            if rep then
                for _, e in ipairs(rep.left or {}) do
                    if e.why ~= "more" and e.why ~= "full" and e.why ~= "chat_big" and e.why ~= "chat_rows"
                        and not e.why:find("^roster_") and e.why ~= "bank_big" and e.why ~= "track_big" then
                        left[#left + 1] = e.n .. " " .. e.text
                    end
                end
            end
            local skipped = G and G.Skipped and G.Skipped() or { name = 0, empty = 0 }
            if (skipped.name or 0) > 0 then left[#left + 1] = Count(skipped.name) .. " chat lines from a name your guild's bot cannot read" end
            lines[#lines + 1] = "Left out  " .. Muted(#left > 0 and table.concat(left, "; ") .. " (counted, never guessed)"
                or (rep and "nothing" or "shown after a build"))
            if cantN > 0 then
                lines[#lines + 1] = Tone(cantN .. " can't go in", "threshold") .. Muted(": point at a row's state to see why.")
            end
            if otherN > 0 then
                lines[#lines + 1] = Muted(otherN .. (otherN == 1 and " group" or " groups") .. " gathered by your other characters: export "
                    .. (otherN == 1 and "it" or "them") .. " from there.")
            end
            if not MeKnown() then
                lines[#lines + 1] = "Size  " .. Tone(UI.WAITING, "unknown")
            elseif r then
                lines[#lines + 1] = "Size  " .. White(r.blocks .. (r.blocks == 1 and " group" or " groups") .. (r.chat and (" · " .. Count(rep and rep.chatRows or 0) .. " chat rows") or "")
                    .. " · " .. KB(r.bytes) .. " of " .. KB(L.bundleBytes))
            else
                lines[#lines + 1] = "Size  " .. Muted(#ticked .. (#ticked == 1 and " group ticked" or " groups ticked") .. " · at most "
                    .. KB(L.bundleBytes) .. " per export")
            end
            if #ticked > L.blocks then
                lines[#lines + 1] = Tone(#ticked .. " groups wait: the oldest " .. L.blocks .. " go now, the rest in the next export.", "threshold")
            end
            local cd = rep and rep.chatDropped
            if cd then
                local parts = {}
                if (cd.c or 0) > 0 then parts[#parts + 1] = Count(cd.c) .. (cd.c == 1 and " chat line" or " chat lines") end
                if (cd.h or 0) > 0 then parts[#parts + 1] = Count(cd.h) .. (cd.h == 1 and " hidden-line count" or " hidden-line counts") end
                if (cd.m or 0) > 0 then parts[#parts + 1] = Count(cd.m) .. (cd.m == 1 and " log entry" or " log entries") end
                if (cd.p or 0) > 0 then parts[#parts + 1] = Count(cd.p) .. (cd.p == 1 and " member-hour online" or " member-hours online") end
                if #parts > 0 then
                    lines[#lines + 1] = Tone("Left out: " .. table.concat(parts, ", ") .. " (they could not be sent as they were).", "threshold")
                end
            end
            if rep and rep.byWhy and rep.byWhy.chat_big then
                lines[#lines + 1] = Tone("Too big for one export: the guild chat waits for the next one.", "threshold")
            elseif rep and rep.chatCut then
                lines[#lines + 1] = Tone("Guild chat after " .. KeptAt(rep.chatCut) .. " waits for the next export.", "threshold")
            end
            if Groups.Current() then lines[#lines + 1] = Muted("Your current group goes in the next export, once it ends.") end
            local ex = Groups.Store().exports
            local last = type(ex) == "table" and ex[#ex] or nil
            if type(last) == "table" then
                lines[#lines + 1] = "Export  " .. Muted("last: " .. Day(last.at) .. ", " .. UI.LastState(last))
            end
        end
        self.foot:SetText(table.concat(lines, "\n"))
        self.foot:SetHeight(math.max(14, (self.foot:GetStringHeight() or (#lines * 14))))

        -- Step 1.
        local busy = state.building or Export.Busy()
        local nothing = NothingNew()
        self.build:SetLabel(busy and "Building…" or "Build export")
        if fight then
            self.build:SetEnabled(false, "Not in a fight")
            self.buildNote:SetText(Tone("Not in a fight.", "threshold") .. Muted(" Waits until the fight ends."))
        elseif busy then
            self.build:SetEnabled(false, "building")
            self.buildNote:SetText(UI.ProgressText())
        elseif not MeKnown() then
            self.build:SetEnabled(false, UI.WAITING_WHY)
            self.buildNote:SetText(Tone(UI.WAITING, "unknown") .. "\n" .. Muted(UI.WAITING_MORE))
        elseif nothing then
            local text, tone = UI.NoteText(listedN, readyN, false, false)
            self.build:SetEnabled(false, readyN > 0 and "nothing ticked" or "nothing new")
            self.buildNote:SetText(Tone(text, tone))
        else
            self.build:SetEnabled(true)
            local n = math.min(#ticked, L.blocks)
            local chat, events = facts and facts.lines > 0, facts and facts.events > 0
            local note
            if n > 0 then
                note = n .. (n == 1 and " group" or " groups") .. (chat and " and the chat below" or "")
            else
                local B = ns.GuildBank
                local bank = B and type(B.UnsentCount) == "function" and B.UnsentCount() > 0
                local text, tone = UI.NoteText(listedN, readyN, chat, events, bank, TrackWaits())
                note = Tone(text, tone)
            end
            if state.stopped then note = Tone("Stopped: a fight started. Build again when it ends.", "threshold")
            elseif state.refused then
                local REFUSED = { name = "Your own name can't be read now, and your guild's bot needs it. Try again in a moment.",
                    guild = "You are not in a guild.", nothing = "No closed groups or new chat since your last export.",
                    ["no data"] = "Nothing to read yet." }
                note = Tone(REFUSED[state.refused] or "Nothing was built.", "threshold")
            end
            self.buildNote:SetText(note)
        end

        -- Step 2.
        if r and r.valid then
            self.copy:SetEnabled(not fight and not busy, fight and "Not in a fight" or "building")
            self.copyNote:SetText("Built " .. Clock(state.builtAt) .. " · one block · " .. KB(r.bytes)
                .. Muted(" · still selected after a click inside"))
        elseif r then
            self.copy:SetEnabled(false, "the check found a problem")
            self.copyNote:SetText(Tone("Not shown: line " .. tostring(r.badLine or "?") .. " would be refused ("
                .. tostring(r.badWhy or "?") .. "). Build again.", "danger"))
        else
            self.copy:SetEnabled(false, fight and "Not in a fight" or "build first")
            self.copyNote:SetText(Muted("Fills when the build ends."))
        end

        -- Step 3.
        self.check:SetEnabled(true)
        local rc = state.receipt
        local out = {}
        for _, l in ipairs(rc and rc.lines or {}) do out[#out + 1] = Tone(l[1], l[2]) end
        local tText, tTone, tReady = UI.TidyOffer()
        -- The test copy's receipt just typed says it already: once is enough.
        if tText and not (tReady == false and rc and rc.res and rc.res.test) then out[#out + 1] = Tone(tText, tTone) end
        self.rcResult:SetLines(out)
        self.tidy:ClearAllPoints()
        if tReady then
            self.tidy:SetPoint("TOPLEFT", self.rcResult.lines[#out], "BOTTOMLEFT", 0, -6)
            self.tidy:SetEnabled(not fight, "Not in a fight")
            self.tidy:Show()
        else
            self.tidy:Hide()
        end
        local plan = ClearPlan()
        if fight then self.clear:SetEnabled(false, "Not in a fight")
        elseif not plan or plan.n == 0 then self.clear:SetEnabled(false, "Nothing exported yet")
        else self.clear:SetEnabled(true) end
    end
    UI.view = v
    return v
end

-- The build's stage: "Building… groups 4 of 12, then guild chat", then
-- "Building… guild chat". No percent: the stages are what is known.
function UI.ProgressText()
    -- Not "Export.Progress and Export.Progress()": that keeps only the first value.
    if not Export.Progress then return "Building…" end
    local stage, done, total, chat = Export.Progress()
    if stage == "groups" and type(total) == "number" and total > 0 then
        return "Building… groups " .. (done or 0) .. " of " .. total .. (chat and ", then guild chat" or "")
    end
    if stage == "chat" then return "Building… guild chat" end
    return "Building…"
end

-- Groups › one group › Export (title bar): End of day with that group ticked.
function UI.OpenWith(s)
    if type(s) == "table" then
        state.off[s] = nil
        state.on[s] = true
        state.focus = s
        if not InChip(s, state.chip) then state.chip = Groups.IsArchived(s) and "arc" or "all" end
        Bump()
    end
    if ns.Nav and ns.Nav.Go then return ns.Nav.Go("endofday") end
    if ns.EndOfDayUI then return ns.EndOfDayUI.ShowPage() end
end

-- The command: no code opens the tab, a code is checked (one chat line).
function UI.Command(rest)
    if not Officer() then
        ns.Print("Only officers can export.")
        return
    end
    rest = (rest or ""):gsub("^%s+", ""):gsub("%s+$", "")
    if rest == "" then
        UI.OpenWith(nil)
        return
    end
    local out = UI.CheckReceipt(rest)
    for _, l in ipairs(out.lines) do ns.Print(l[1]) end
    Redraw()
end

Export.onProgress = function()
    if state.building and UI.view then UI.view:Progress() end
end

ns.RegisterModule("ExportUI", {
    -- The 30-day purge of archived records, once per login (D-2335).
    init = function() Export.PurgeArchived(time(), true) end,
    events = { "PLAYER_REGEN_DISABLED", "PLAYER_REGEN_ENABLED" },
    onEvent = function(event)
        if event == "PLAYER_REGEN_DISABLED" then UI.OnCombat() else Redraw() end
    end,
})
