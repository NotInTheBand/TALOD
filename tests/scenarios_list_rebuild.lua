-- Rows that are formatted again with time (Data.Row `every`, the Auction
-- House Prices list's ages) are formatted again only when drawn: a refresh of
-- a sorted list long after the rows were built formats the rows on screen,
-- not every row (5,000+ items took over 100 ms in one frame). Sorting and
-- searching use what the rows were built with.
local scenarios, T = ...
local check, boot = T.check, T.boot

scenarios.list_every_rows_drawn_only = function()
    local ns = boot(16001)
    local holder = CreateFrame("Frame", nil, UIParent)
    local list = ns.Style.List(holder, { colWidths = { 60 }, search = true })
    list._height = 28 + 10 * ns.Style.ROW
    local made = 0
    local function make(i)
        made = made + 1
        return { text = "Item " .. i, cols = { tostring(i % 97) } }
    end
    local N = 3000
    local rows = { { header = true, text = "Name", cols = { "Qty" } } }
    for i = 1, N do rows[#rows + 1] = ns.Data.Row(make, i, {}, 60) end
    list:SetItems(rows)
    list:SortBy("name", 1)
    list:Draw()
    check(made >= N, "built once for the sort: " .. made)
    -- 61 s later, no data change: refreshes of every kind.
    MOCK.time = MOCK.time + 61
    made = 0
    local t0 = (TALOD_CPU_MS and TALOD_CPU_MS() / 1000 or os.clock())   -- this thread's CPU (os.clock is wall time on Windows)
    list:SetItems(rows)
    list:Draw()
    list:SortBy("name", 1)
    list:Draw()
    list.searchBox:SetText("item 1")
    list.searchBox:Fire("OnTextChanged")
    list.searchBox:SetText("")
    list.searchBox:Fire("OnTextChanged")
    list:Draw()
    local ms = ((TALOD_CPU_MS and TALOD_CPU_MS() / 1000 or os.clock()) - t0) * 1000
    print(string.format("CPU %.1f ms, %d rows formatted again", ms, made))
    check(made <= 40, "only drawn rows formatted again: " .. made .. " of " .. N .. " (" .. string.format("%.1f", ms) .. " ms CPU)")
    -- Drawn rows do show the new format.
    local shown = 0
    for _, r in ipairs(list.rows) do if r:IsShown() and r.item and not r.item.header then shown = shown + 1 end end
    check(shown > 0 and made >= 1, "rows on screen formatted again: " .. made)
end
