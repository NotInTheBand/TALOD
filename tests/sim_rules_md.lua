-- The "Simulator rules" table of docs/DATA.md, rendered from Sim.Rules.ENTRIES (one renderer:
-- tools/gen_sim_rules.py writes the section with it, scenarios_sim_rules.lua checks the file
-- against it). Returns function(entries) -> the table's lines joined by "\n".
local ORDER = { rage = 1, hitcrit = 2, table = 3, spell = 4, dotcrit = 5, poison = 6, other = 7 }

local function Fmt(v)
    if v == nil then return "-" end
    if type(v) == "table" then
        local out = {}
        for i = 1, #v do out[i] = Fmt(v[i]) end
        return table.concat(out, " / ")
    end
    if v == true then return "yes" end
    if v == false then return "no" end
    if type(v) == "number" and v == math.floor(v) then return string.format("%d", v) end
    return tostring(v)
end

local function Same(a, b)
    if type(a) == "table" and type(b) == "table" then
        if #a ~= #b then return false end
        for i = 1, #a do if a[i] ~= b[i] then return false end end
        return true
    end
    return a == b
end

local function Applied(s)
    local impl = s.impl
    return not (type(impl) == "string" and (impl:find("not applied", 1, true) or impl:find("to change", 1, true)))
end

return function(entries)
    local names = {}
    for name in pairs(entries) do names[#names + 1] = name end
    table.sort(names, function(a, b)
        local fa, fb = ORDER[entries[a].family] or 99, ORDER[entries[b].family] or 99
        if fa ~= fb then return fa < fb end
        return a < b
    end)
    local lines = { "| Rule | Family | Era value (tag) | Forever value (tag) | Source / where applied |", "|---|---|---|---|---|" }
    for _, name in ipairs(names) do
        local r = entries[name]
        local cells, srcs = {}, {}
        for _, client in ipairs({ "era", "forever" }) do
            local s = r[client]
            if not s then
                cells[#cells + 1] = "-"
            else
                local v = Fmt(s.v)
                if s.lo ~= nil and not Same(s.lo, s.hi) then v = v .. " (range " .. Fmt(s.lo) .. " to " .. Fmt(s.hi) .. ")" end
                local tag = s.tag .. (s.tag == "confirmed" and "" or " **[VERIFY]**")
                cells[#cells + 1] = v .. " (" .. tag .. ")" .. (Applied(s) and "" or " (not applied)")
                local x = (client == "era" and "Era" or "Forever") .. ": " .. tostring(s.src)
                if s.verify then x = x .. ". Check: " .. s.verify end
                if s.impl then x = x .. ". Applied: " .. s.impl end
                if s.derived then x = x .. ". Follows `" .. s.derived .. "`" end
                srcs[#srcs + 1] = x
            end
        end
        lines[#lines + 1] = "| `" .. name .. "` | " .. tostring(r.family) .. " | " .. cells[1] .. " | " .. cells[2] .. " | "
            .. table.concat(srcs, "; ") .. " |"
    end
    return table.concat(lines, "\n")
end
