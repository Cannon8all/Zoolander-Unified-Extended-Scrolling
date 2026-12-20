-- stack_columns.lua — tab-style column stacking (prototype v0.1)
--
--   v0.2.7 compositor limit (verified live, six probes): a new tab group
--   is always drawn in the HEAD (leftmost) slot of the Scrolling strip,
--   and a lone stacked column cannot be relocated (move_column no-ops
--   without a neighbour, move_column_to_monitor refuses the same output,
--   move_window_direction pulls the window out of the group). Stacks
--   therefore form on the LEFT regardless of where the anchor was
--   tagged; push() cycles tabs so the tagged ANCHOR is the front tab.
--
--   v0.2.8 no member cap in push (compositor cap is 16/group): any number
--   of columns can join one stack.
--
--   v0.2.9 eject acts ONLY on a stack that has focus (no nearest-group
--   fallback: Super+. on an unstacked column does nothing). Ejecting
--   keeps focus ON the stack: swept onto the group's new front tab, so
--   repeated Super+. peels tabs one by one; when the group shrinks to a
--   lone column, focus lands on that survivor, not on the ejected column.
--
--   v0.2.11 eject goes DIRECTLY RIGHT (user request): the survivor keeps
--   the stack slot and the ejected column lands in the slot IMMEDIATELY
--   right of it. Verified live (front-tab and back-tab ejects alike):
--   the compositor's group_remove already produces exactly that
--   picture, so the common case chains NO move and the columns beyond
--   the stack stay undisturbed. The old v0.2.3 chain to the RIGHT EDGE
--   (which disturbed every column in between) is gone; the pathological
--   "ejected left sitting in the old stack slot" case is corrected to
--   one slot right of the survivor instead.
--
--   Columns stack on top of each other like tabs; one member shown at a
--   time; Super+Up/Down flips through the stack (context-aware).
--
--   Super+P    Tag the focused column as stackable (toggle). Multiple
--              stacks per workspace: any number of columns can be tagged
--              as anchors.
--   Super+,    Push the focused column INTO the nearest tagged stack:
--              the column is moved (best-effort zl.move_column chaining)
--              next to the tagged anchor and joined into its native tab
--              group via zl.layout("group_join", dir).
--   Super+.    Eject the shown (focused) column out of its tab group
--              (zl.layout("group_remove")); it lands directly RIGHT of
--              the remaining stack. Ejecting the LAST member of
--              a stack clears the anchor's tag.
--   Super+Up / Super+Down  Flip through the stack — but ONLY when the
--              focused window is a tab-group member (context-aware).
--              Otherwise init.lua keeps the normal focus-direction
--              behaviour. Implemented via M.cycle(), which init.lua's
--              focus-direction binds call through _G.zl_stack.
--
--   Engine: NATIVE tab groups (docs: rag-corpus/zoolander/configuring/
--   layouts.md "Tab groups"). In Scrolling, only the front tab takes the
--   tile; the others wait hidden at the same size. zl.layout("tab", ±1)
--   steps tabs and moves focus to the front tab. Max 16 tabs per group.
--   A group down to one window dissolves — which is exactly the
--   "ejecting the last member clears the tag" rule below.
--
--   Deliberately SEPARATE from split_columns.lua (Super+[ / Super+]):
--   that is the vertical 50/50 column-splitting feature with its own
--   state. The two systems never share state.
--
--   Tag-clearing rules (the user's "ejecting the last member clears the
--   tag"):
--     * Ejecting a window that IS the tagged anchor clears that tag.
--     * Ejecting the last non-anchor member of a 2-member stack clears
--       the anchor's tag (the native group dissolves to one window).
--   Tags are pruned per workspace when their window genuinely closes or
--   leaves the workspace (live_on_ws pattern, same as split_columns v4.2).
--
--   Known limitations (prototype, to verify live on DP-1):
--     * group_join is neighbour-based: pushing a column into a tagged
--       stack chains zl.move_column toward the anchor first. move_column
--       has counter-intuitive edge semantics (see split_columns v4.1
--       notes); chaining is best-effort with progress detection and falls
--       back to a direct join of the immediate neighbour's group.
--     * Ejected columns are placed by the COMPOSITOR (native
--       group_remove), not by this module — verify where they land.
--     * Tag state is in-memory: a config reload clears it (same as
--       split_columns).

local M = {}

local L = zl.MOD_LOGO

-- Address-keyed state (addresses are stable window ids; see split_columns)
local tagged = {}      -- ws_id -> { [addr] = true }  (stack anchors)
local live_on_ws = {}  -- ws_id -> { [addr] = true }  (pruning, v4.2 pattern)

-- v0.2.1: action trace — ring buffer (last 24 entries) of every tag/push/
-- eject/cycle with a full state snapshot (focus/front/members), for live
-- debugging without guesswork. Read with:
--   zoolanderctl eval 'return _G.zl_stack.trace()'
local trace_log = {}
local move_column_to -- forward decl (v0.2.6): push() uses it, defined below
local function trace(msg)
    trace_log[#trace_log + 1] = msg
    while #trace_log > 24 do table.remove(trace_log, 1) end
end

-- --------------------------------------------------------------------------
-- layout_info parsing (same pure pattern matching as split_columns.lua)
-- --------------------------------------------------------------------------
local function parse()
    local ok, s = pcall(zl.layout_info)
    if not ok or type(s) ~= "string" or s == "" then return nil end
    local ax, ay, aw, ah = s:match('"area":%[(-?%d+),(-?%d+),(%d+),(%d+)%]')
    if not ax then return nil end
    local d = {
        area_x = tonumber(ax), area_y = tonumber(ay),
        area_w = tonumber(aw), area_h = tonumber(ah),
        focus = tonumber(s:match('"focus":(%d+)')) or 0,
        ws_id = tonumber(s:match('"workspace":(%d+)')),
        wins = {},
    }
    local pos = 1
    while true do
        local st = s:find('{"a":', pos, true)
        if not st then break end
        local en = s:find('{"a":', st + 5, true)
        local chunk = s:sub(st, (en or #s) - 1)
        local w = {}
        w.a = tonumber(chunk:match('"a":(%d+)'))
        local gx, gy, gw, gh = chunk:match('"geom":%[(-?%d+),(-?%d+),(%d+),(%d+)%]')
        if gx then w.x, w.y, w.w, w.h = tonumber(gx), tonumber(gy), tonumber(gw), tonumber(gh) end
        w.floating = chunk:find('"floating":true', 1, true) ~= nil
        w.minimized = chunk:find('"minimized":true', 1, true) ~= nil
        w.hidden = chunk:find('"hidden":true', 1, true) ~= nil
        w.title = chunk:match('"title":"([^"]*)"')
        -- v0.2.10: key-order-insensitive tab pattern. The old one only
        -- matched when "group" was the tab object's FIRST key; a
        -- serializer reorder would silently zero every tab_group.
        w.tab_group = tonumber(chunk:match('"tab":%s*{[^{}]-"group":%s*(%d+)'))
        -- v0.2: the tab field is { group, order, front } (docs: layouts.md
        -- layout_info table). "front" marks the tab that is DRAWN — the one
        -- the user sees as "the shown column". Keyboard focus can disagree
        -- with it (lag / anchor keeps focus); eject targets the front tab.
        if w.tab_group then
            w.tab_front = chunk:find('"front":true', 1, true) ~= nil
        end
        d.wins[#d.wins + 1] = w
        pos = st + 5
    end
    -- v0.2.10: layout_info reports "truncated":true when windows were
    -- left out to fit the size limit. Capture it so prune() can skip
    -- snapshots that would otherwise look like mass closures.
    d.truncated = s:find('"truncated":true', 1, true) ~= nil
    return d
end

local function find_focus(d)
    if not d then return nil end
    for _, w in ipairs(d.wins) do
        if w.a == d.focus then return w end
    end
    return nil
end

-- Members of a tab group, in layout_info order.
local function group_members(d, gid)
    local out = {}
    for _, w in ipairs(d.wins) do
        if w.tab_group == gid and not w.floating then out[#out + 1] = w end
    end
    return out
end

-- The FRONT tab of a group: the one the user SEES. Falls back to the first
-- member in layout_info order when no front flag is reported.
local function front_member(d, gid)
    local members = group_members(d, gid)
    for _, w in ipairs(members) do
        if w.tab_front then return w end
    end
    return members[1]
end

local function tiled(d)
    local out = {}
    for _, w in ipairs(d.wins) do
        if not w.floating then out[#out + 1] = w end
    end
    return out
end

local function osd(msg)
    pcall(zl.exec_command, "otter-osd message '" .. msg .. "'")
end

-- --------------------------------------------------------------------------
-- Pruning (per workspace; dormant tags on other workspaces survive)
-- --------------------------------------------------------------------------
local function prune()
    local d = parse()
    if not d then return end
    -- v0.2.10: a truncated snapshot omits live windows; pruning against
    -- it would delete valid tags. Skip the round entirely (old state is
    -- left intact) — the next complete snapshot prunes correctly.
    if d.truncated then return end
    local ws = d.ws_id
    if not ws then return end
    local old = live_on_ws[ws] or {}
    local new = {}
    for _, w in ipairs(d.wins) do
        if not w.floating then new[w.a] = true end
    end
    live_on_ws[ws] = new
    local t = tagged[ws]
    if t then
        for addr in pairs(t) do
            if old[addr] and not new[addr] then t[addr] = nil end
        end
        if next(t) == nil then tagged[ws] = nil end
    end
end

-- --------------------------------------------------------------------------
-- Geometry helpers
-- --------------------------------------------------------------------------
-- Centre-x of a window (nil if unknown geometry).
local function cx(w)
    if not w or not w.x then return nil end
    return w.x + (w.w or 0) / 2
end

-- Are two tiled windows adjacent columns (no OTHER tiled window strictly
-- between them)? Windows sharing the same x (one tab group) count as
-- adjacent by construction.
local function adjacent(d, a_addr, b_addr)
    local list = tiled(d)
    local ca, cb
    for _, w in ipairs(list) do
        if w.a == a_addr then ca = cx(w) end
        if w.a == b_addr then cb = cx(w) end
    end
    if not ca or not cb then return false end
    local lo, hi = math.min(ca, cb), math.max(ca, cb)
    for _, w in ipairs(list) do
        local c = cx(w)
        if c and w.a ~= a_addr and w.a ~= b_addr and c > lo and c < hi then
            return false
        end
    end
    return true
end

-- Nearest tagged anchor to the focused window, on the focused workspace.
-- Returns anchor_addr, direction ("left"/"right") or nil.
local function nearest_tag(d, fw)
    local t = tagged[d.ws_id]
    if not t then return nil end
    local best_addr, best_dist
    for addr in pairs(t) do
        if addr ~= fw.a then
            local w
            for _, win in ipairs(d.wins) do
                if win.a == addr then w = win; break end
            end
            if w and w.x and fw.x then
                local dist = math.abs(cx(w) - cx(fw))
                if not best_dist or dist < best_dist then
                    best_addr, best_dist = addr, dist
                end
            elseif not best_addr then
                best_addr = addr -- no geometry to compare: take the first
            end
        end
    end
    if not best_addr then return nil end
    local dir
    local anchor
    for _, w in ipairs(d.wins) do
        if w.a == best_addr then anchor = w; break end
    end
    if anchor and anchor.x and fw.x then
        dir = (anchor.x < fw.x) and "left" or "right"
    else
        dir = "left"
    end
    return best_addr, dir
end

-- --------------------------------------------------------------------------
-- Actions
-- --------------------------------------------------------------------------
-- Super+P: toggle the focused column as a stackable anchor.
function M.tag()
    trace("tag -> " .. M.stack_dump())
    prune()
    local d = parse()
    if not d then return false end
    local fw = find_focus(d)
    if not fw then return false end
    -- v0.2.10: stacks are columns; a floating window is never one, and
    -- prune() would drop its tag on the next pass anyway.
    if fw.floating then
        osd("Floating windows cannot be stack anchors")
        return false
    end
    local ws = d.ws_id
    tagged[ws] = tagged[ws] or {}
    if tagged[ws][fw.a] then
        tagged[ws][fw.a] = nil
        if next(tagged[ws]) == nil then tagged[ws] = nil end
        osd("Stack tag cleared")
    else
        tagged[ws][fw.a] = true
        osd("Column tagged as stackable")
    end
    return true
end

local function find_win_addr(d, addr)
    if not d then return nil end
    for _, w in ipairs(d.wins) do
        if w.a == addr then return w end
    end
    return nil
end

-- Best-effort: move the focused column toward the anchor until it is an
-- adjacent column. zl.move_column edge semantics are counter-intuitive
-- (split_columns v4.1 notes), so each step verifies progress on the
-- re-parsed layout_info and falls back to the opposite direction once
-- before giving up. Bounded by the number of tiled windows.
local function chain_to_anchor(fw_addr, anchor_addr, dir, steps)
    for _ = 1, steps do
        local d = parse()
        if not d then break end
        if adjacent(d, fw_addr, anchor_addr) then break end
        local before = cx(find_win_addr(d, fw_addr))
        local ok1 = pcall(zl.move_column, dir)
        local d2 = parse()
        local after = cx(find_win_addr(d2, fw_addr))
        if before ~= nil and after ~= nil and after == before then
            -- no observable progress: try the opposite direction once
            local other = (dir == "right") and "left" or "right"
            pcall(zl.move_column, other)
            d2 = parse()
            after = cx(find_win_addr(d2, fw_addr))
            if after == before then break end -- stuck (or layout_info lags)
        end
    end
end

-- Super+,: push the focused column into the nearest tagged stack.
function M.push()
    trace("push -> " .. M.stack_dump())
    prune()
    local d = parse()
    if not d then return false end
    local fw = find_focus(d)
    if not fw then return false end
    if not tagged[d.ws_id] or next(tagged[d.ws_id]) == nil then
        osd("No tagged stack — Super+P to tag a column first")
        return false
    end
    if tagged[d.ws_id][fw.a] then
        -- The focused column is a tagged anchor. It could still be pushed
        -- into ANOTHER tagged stack, but only if a second tag exists;
        -- nearest_tag() excludes the focused window itself.
        osd("This column IS a stack anchor (Super+P untags it)")
        return false
    end
    local anchor, dir = nearest_tag(d, fw)
    if not anchor then
        osd("No tagged stack nearby")
        return false
    end
    -- Best-effort: bring the focused column next to the anchor so the
    -- native neighbour-based group_join lands in the TAGGED stack.
    chain_to_anchor(fw.a, anchor, dir, #tiled(d))
    -- v0.2.10: surface a refused join (docs: layout actions answer
    -- done / no_target / unavailable — e.g. the 16-tab cap). Warn only
    -- on an explicit non-done answer; a nil answer is treated as success
    -- so an undocumented return can never break the push.
    local joined = zl.layout("group_join", dir)
    if joined ~= nil and joined ~= "done" then
        osd("Stack join refused (" .. tostring(joined) .. ")")
    end
    -- v0.2.7: VERIFIED COMPOSITOR LIMIT (six live probes): a new tab
    -- group is always drawn in the HEAD (leftmost) slot of the strip,
    -- and a lone stacked column always sits there. Nothing relocates a
    -- grouped column: move_column is a no-op without a neighbour,
    -- move_column_to_monitor refuses the same output, and
    -- move_window_direction pulls the window OUT of the group. So the
    -- stack forms on the LEFT no matter where the anchor was tagged.
    -- The compositor also makes the window focused at join time the
    -- FRONT tab; cycle tabs so the tagged ANCHOR is what the stack shows.
    local d2 = parse()
    if d2 then
        -- v0.2.10: resolve the group that actually CONTAINS the anchor
        -- and count only its members. The old scan took the last grouped
        -- window's id and counted across ALL groups, cycling the wrong
        -- stack whenever a workspace held two or more. Fall back to the
        -- pushed window's group if the anchor's tab field has not
        -- propagated into this snapshot yet.
        local function group_of(addr)
            for _, w in ipairs(d2.wins) do
                if w.a == addr and w.tab_group then
                    local g, n = w.tab_group, 0
                    for _, v in ipairs(d2.wins) do
                        if v.tab_group == g and not v.floating then n = n + 1 end
                    end
                    return g, n
                end
            end
            return nil
        end
        local gid, members = group_of(anchor)
        if not gid then gid, members = group_of(fw.a) end
        if gid and members and members > 1 then
            -- Cycle until the front tab IS the anchor, comparing by
            -- window ADDRESS. front_member() returns a fresh table per
            -- parse, so the old `f == anchor` (table vs number) and the
            -- identity wait never matched: the loop always burned a full
            -- cycle and wrapped PAST the anchor. Each switch is followed
            -- by a bounded wait for the front flag to change, since the
            -- compositor commits tab switches over frames.
            for _ = 1, members + 1 do
                local dd = parse()
                if not dd then break end
                local f = front_member(dd, gid)
                local fa = f and f.a
                if fa == anchor then break end
                zl.layout("tab", 1)
                local before = fa
                local tries = 0
                repeat
                    dd = parse()
                    tries = tries + 1
                    local g = dd and front_member(dd, gid)
                    fa = g and g.a
                until (fa ~= nil and fa ~= before) or tries > 10
                -- A switch that never landed means further tabs won't
                -- help — stop instead of cycling blind.
                if fa == before then break end
            end
            d2 = parse() or d2
        end
    end
    trace("push: post-join dir=" .. tostring(dir) .. " " .. M.stack_dump())
    return true
end

-- Best-effort focus correction: make the compositor's keyboard focus land
-- on `addr` by stepping tabs. If zl.layout("tab", ±1) moves focus live, this
-- converges in <= n steps; if it does NOT move focus (the live behaviour
-- suspected behind "the tagged column gets ejected"), the first probe
-- detects no movement and we stop immediately — the caller then knows the
-- mismatch is structural, not a lag.
local function focus_via_cycle(addr, max_steps)
    for _ = 1, max_steps do
        local d = parse()
        if not d then return false end
        if d.focus == addr then return true end
        local before = d.focus
        zl.layout("tab", 1)
        d = parse()
        if d.focus == before then
            zl.layout("tab", -1) -- opposite direction, once
            d = parse()
            if not d or d.focus == before then return false end
        end
    end
    local d = parse()
    return (d ~= nil and d.focus == addr) or false
end

-- v0.2.3: after group_remove, the compositor may leave the ejected column
-- sitting in the old stack slot while the REMAINING member slides into it —
-- visually that reads as "the wrong column was ejected" (the report this
-- fixes; verified live: targeting was always correct, the post-eject
-- picture just told the opposite story). Send the ejected column to the
-- right edge so the stack slot visibly belongs to the stack that remains
-- and the eject reads as "the top column was pulled out".
-- move_column acts on the FOCUSED column; after group_remove focus stays on
-- the ejected window, which this guards against. Progress-checked, bounded.
-- v0.2.4/v0.2.5: poll budget steps+40 for the dissolve commit, then move
-- only while strictly left of the rightmost column (move_column wraps at
-- the edge; an even swap count used to return the column to its slot).
-- v0.2.6: generic column mover. On this compositor the move_column
-- direction labels are the OPPOSITE of the docs (from the left slot
-- "right" is a no-op returning false, "left" moves toward the right
-- edge), so the label that increases / decreases centre-x is discovered
-- empirically on first use. Sandboxed Lua has no clock, so the parse
-- round-trips ARE the clock: steps+40 polls cover the compositor commit
-- of the join (want_grouped=true) or dissolve (want_grouped=false).
-- target_fn(d) returns the centre-x the column must sit at.
move_column_to = function(addr, target_fn, want_grouped, steps)
    local inc, dec = nil, nil -- discovered: inc increases centre-x
    for _ = 1, steps + 40 do
        local d = parse()
        if not d then break end
        local w = find_win_addr(d, addr)
        if not w then break end
        local grouped = (w.tab_group ~= nil)
        if want_grouped ~= grouped then
            -- compositor has not committed the join/dissolve yet: poll
        elseif d.focus ~= addr then
            break -- focus is not on the column we want to move
        else
            local target = target_fn(d)
            local here = cx(w)
            if here == nil or target == nil then break end
            local diff = here - target
            if diff < 0 then diff = -diff end
            if diff <= 2 then break end -- arrived
            if inc == nil then
                -- discover which label moves which way (probe = one move)
                local before = here
                pcall(zl.move_column, "right")
                local w2 = find_win_addr(parse(), addr)
                local after = w2 and cx(w2) or nil
                if after ~= nil and after > before + 2 then
                    inc, dec = "right", "left"
                elseif after ~= nil and after < before - 2 then
                    inc, dec = "left", "right"
                else
                    pcall(zl.move_column, "left")
                    local w3 = find_win_addr(parse(), addr)
                    local after2 = w3 and cx(w3) or nil
                    if after2 ~= nil and after2 > before + 2 then
                        inc, dec = "left", "right"
                    elseif after2 ~= nil and after2 < before - 2 then
                        inc, dec = "right", "left"
                    else
                        break -- neither label moves it: stop
                    end
                end
            else
                pcall(zl.move_column, (here < target) and inc or dec)
            end
        end
    end
end

-- Sweep focus onto a specific window (bounded): right edge first, then
-- left edge. focus_direction never wraps, so the two sweeps cover every
-- column of the workspace.
local function focus_on_member(addr)
    -- v0.2.10: scale the sweep with the workspace's column count — the
    -- fixed 12 could not reach a target on workspaces with more columns
    -- (a tab group alone can hold 16 windows).
    local d0 = parse()
    local steps = d0 and (#tiled(d0) + 4) or 16
    for _, dir in ipairs({ "right", "left" }) do
        for _ = 1, steps do
            local d = parse(); if not d then return false end
            if d.focus == addr then return true end
            zl.focus_direction(dir)
        end
    end
    local d = parse()
    return d ~= nil and d.focus == addr
end

-- Super+.: eject the SHOWN column from its tab group. v0.2: the target is
-- the FRONT tab (what the user sees), not whatever keyboard focus lags on:
-- focus is corrected onto the front tab first (best effort via tab cycling),
-- then zl.layout("group_remove") takes it out. Ejecting the last member of
-- a stack clears the anchor's tag (user rule).
function M.eject()
    trace("eject -> " .. M.stack_dump())
    prune()
    local d = parse()
    if not d then return false end
    local fw = find_focus(d)
    if not fw then return false end
    -- v0.2.9: eject acts ONLY on a stack that has focus. No nearest-group
    -- fallback: pressing Super+. while focused on an unstacked column does
    -- nothing. Repeated peels work because after a successful eject focus is
    -- swept onto the group's new front tab (see below).
    if not fw.tab_group then
        osd("Not stacked")
        return false
    end
    local gid = fw.tab_group
    local target = front_member(d, gid) or fw
    -- Review fix 2026-12-20 (A): the eject contract is that the VISIBLE
    -- (front) tab is what leaves the stack, and group_remove removes
    -- whatever keyboard focus rests on — so focus must be verified on the
    -- front tab before the call. focus_via_cycle alone can fail (tab steps
    -- that never move focus); fall back to the focus_direction sweep, and
    -- if neither lands focus on the front tab, abort rather than eject an
    -- invisible card. Previously a failed correction ejected fw.a (an
    -- invisible lag) while tag rules and the OSD narrated the front tab.
    local corrected = true
    if d.focus ~= target.a then
        corrected = focus_via_cycle(target.a, 16) and true or false
        if not corrected then
            corrected = focus_on_member(target.a)
        end
        local d_chk = parse()
        if not d_chk or d_chk.focus ~= target.a then
            osd("Can't focus the shown column — eject aborted")
            trace("eject: focus correction failed, aborted")
            return false
        end
    end
    -- Ground truth: focus is verified on the front tab above, so the front
    -- tab is exactly what group_remove takes out.
    local ejected = target.a
    trace(string.format("eject: target=%s corrected=%s ejected=%s",
        tostring(target.a), tostring(corrected), tostring(ejected)))
    local n = 0
    local other_tagged = nil
    local mem = {}
    for _, w in ipairs(d.wins) do
        if w.tab_group == fw.tab_group and not w.floating then
            n = n + 1
            mem[#mem + 1] = w.a
            if w.a ~= ejected then
                local t = tagged[d.ws_id]
                if t and t[w.a] then other_tagged = w.a end
            end
        end
    end
    zl.layout("group_remove")
    -- Review fix 2026-12-20 (B): wait for the compositor to COMMIT the
    -- group_remove before reading the picture back. A stale snapshot still
    -- shows the group intact, so front_member() would return the PRE-eject
    -- front tab — the ejected window itself — making survivor == ejected
    -- and sending move_column_to into a self-target loop that drags the
    -- column across the strip. Bounded at 40 parse round-trips (this
    -- module's clock idiom); on timeout we fall through with the best
    -- available snapshot, never worse than before.
    do
        for _ = 1, 40 do
            local dw = parse()
            if dw then
                local we = find_win_addr(dw, ejected)
                if not we or we.tab_group == nil then break end
            end
        end
    end
    -- v0.2.11: eject DIRECTLY RIGHT (user request): the survivor keeps
    -- the stack slot and the ejected column lands in the slot IMMEDIATELY
    -- right of it. The compositor's group_remove already produces that
    -- picture in the common case (verified live for front-tab and
    -- back-tab ejects), so NO move is chained then — columns beyond the
    -- stack stay undisturbed. Only the pathological "ejected left sitting
    -- in the old stack slot" case (v0.2.3) is corrected, to one slot
    -- right of the survivor, via the progress-checked focus-guarded
    -- move_column_to (focus stays on the ejected column during the move).
    do
        local d2 = parse()
        if d2 then
            -- Survivor column: the group that remains (its members share
            -- the column x), or the sole other former member once the
            -- group dissolved to a lone column.
            local survivor
            local fr = front_member(d2, gid)
            if fr then
                survivor = fr.a
            else
                for _, a in ipairs(mem) do
                    if a ~= ejected then survivor = a break end
                end
            end
            if survivor then
                local we = find_win_addr(d2, ejected)
                local sw = find_win_addr(d2, survivor)
                local ce, cs = we and cx(we), sw and cx(sw)
                local placed = ce and cs and ce > cs
                    and adjacent(d2, ejected, survivor)
                if not placed then
                    move_column_to(ejected, function(d)
                        local sw2 = find_win_addr(d, survivor)
                        local we2 = find_win_addr(d, ejected)
                        if not sw2 or not we2 then return nil end
                        -- centre of the slot that begins at the
                        -- survivor's right edge
                        return (sw2.x or 0) + (sw2.w or 0) + ((we2.w or 0) / 2)
                    end, false, #tiled(d))
                end
            end
        end
    end
    -- v0.2.9: ejecting keeps focus ON the stack — sweep onto the group's
    -- new front tab so the next Super+. peels it; when the group dissolved
    -- to a lone column, focus lands on that survivor instead of being
    -- dragged along with the ejected column to the right edge.
    local d2 = parse()
    if d2 then
        local fr = front_member(d2, gid)
        if not fr then
            for _, a in ipairs(mem) do
                if a ~= ejected then
                    for _, w in ipairs(d2.wins) do
                        if w.a == a then fr = w end
                    end
                    break
                end
            end
        end
        if fr and d2.focus ~= fr.a then focus_on_member(fr.a) end
    end
    -- v0.2.10: name the window in the OSD when a title is known.
    local ew = find_win_addr(d, ejected)
    osd("Ejected " .. ((ew and ew.title and ew.title ~= "") and ew.title or tostring(ejected)))
    local t = tagged[d.ws_id]
    if t then
        -- Rule 1: the ejected window WAS the anchor -> its tag is gone.
        if t[ejected] then t[ejected] = nil end
        -- Rule 2: ejecting the last non-anchor member leaves the anchor
        -- alone; the native group dissolves -> clear the anchor's tag.
        if other_tagged and n == 2 and t[other_tagged] then
            t[other_tagged] = nil
        end
        if next(t) == nil then tagged[d.ws_id] = nil end
    end
    return true
end

-- v0.2.12: collapse the FOCUSED column to 0.5 iff it is full-width
-- (geometry width == layout area width). Returns true when a collapse
-- happened, false otherwise (not full-width, floating, no focus). Used by
-- the Super+LMB move handler. Preset trick: narrow to {0.5}, cycle once,
-- restore the list.
function M.collapse_if_full()
    local d = parse()
    if not d then return false end
    local fw
    for _, w in ipairs(d.wins) do
        if w.a == d.focus then fw = w break end
    end
    if not fw or fw.floating or fw.hidden then return false end
    if not fw.w or not d.area_w or fw.w ~= d.area_w then return false end
    zl.set_scrolling({ width_presets = { 0.5 } })
    zl.cycle_column_width("next")
    zl.set_scrolling({ width_presets = { 0.25, 0.5, 0.75, 1 } })
    osd("Column collapsed to 50%")
    return true
end

-- v0.2.12: Super+LMB move handler (user request 2026-12-20): moving a
-- FULL-WIDTH column resizes it to 0.5 at grab time, so the drop lands as a
-- clean half-width column instead of a full-width one. The modifier-free
-- title-bar grab cannot be hooked from config (no drag event, no setting,
-- no pointer API), and by user decision no helper process ships for it —
-- the config stays process-free.
function M.move_or_collapse()
    M.collapse_if_full()
    return zl.begin_move()
end

-- Super+Up / Super+Down (context-aware): step through the focused
-- window's tab group. Returns false when the focused window is NOT a
-- tab-group member, so init.lua can fall back to zl.focus_direction.
function M.cycle(step)
    trace("cycle(" .. tostring(step) .. ") -> " .. M.stack_dump())
    prune()
    local d = parse()
    if not d then return false end
    local fw = find_focus(d)
    if not fw or not fw.tab_group then return false end
    zl.layout("tab", step)
    return true
end

-- --------------------------------------------------------------------------
-- Bindings
-- --------------------------------------------------------------------------
zl.bind(L, string.byte("p"), function() return M.tag() end,
    { description = "Tag column as stackable" })
zl.bind(L, string.byte(","), function() return M.push() end,
    { description = "Push column into tagged stack" })
zl.bind(L, string.byte("."), function() return M.eject() end,
    { description = "Eject stacked column" })

-- --------------------------------------------------------------------------
-- Diagnostics
-- --------------------------------------------------------------------------
function M.state()
    local parts = {}
    for ws, t in pairs(tagged) do
        for addr in pairs(t) do parts[#parts + 1] = "ws" .. ws .. ":tag " .. addr end
    end
    table.sort(parts)
    return (#parts == 0) and "(empty)" or table.concat(parts, " ")
end

function M.debug()
    local problems = {}
    local n_tags = 0
    for ws, t in pairs(tagged) do
        for addr in pairs(t) do n_tags = n_tags + 1 end
    end
    -- every tag should belong to a window that exists on some workspace
    local d = parse()
    if d then
        for ws, t in pairs(tagged) do
            if ws == d.ws_id then
                for addr in pairs(t) do
                    local found = false
                    for _, w in ipairs(d.wins) do
                        if w.a == addr then found = true; break end
                    end
                    if not found then
                        problems[#problems + 1] = "tag for missing window " .. addr
                    end
                end
            end
        end
    end
    return (#problems == 0) and ("OK (" .. n_tags .. " tags)")
        or ("PROBLEMS: " .. table.concat(problems, "; "))
end

-- v0.2 diagnostic: per-group truth table — members, which is FRONT (drawn)
-- and which holds keyboard focus. Run live with:
--   zoolanderctl eval 'return _G.zl_stack.stack_dump()'
function M.stack_dump()
    prune()
    local d = parse()
    if not d then return "no parse" end
    local seen = {}
    local out = {}
    for _, w in ipairs(d.wins) do
        if w.tab_group and not seen[w.tab_group] then
            seen[w.tab_group] = true
            local parts = {}
            for _, m in ipairs(group_members(d, w.tab_group)) do
                -- v0.2.2: also mark HIDDEN — the drawn (front) tab must be
                -- the one that is NOT hidden. If (FRONT) and (HIDDEN) ever
                -- disagree, the front flag is lying and eject targets wrong.
                parts[#parts + 1] = m.a
                    .. (m.tab_front and "(FRONT)" or "")
                    .. (m.hidden and "(HIDDEN)" or "")
                    .. (m.a == d.focus and "(FOCUS)" or "")
            end
            out[#out + 1] = "g" .. w.tab_group .. ": " .. table.concat(parts, " ")
        end
    end
    out[#out + 1] = "ws" .. tostring(d.ws_id) .. " focus=" .. tostring(d.focus)
    table.sort(out)
    return table.concat(out, " | ")
end

-- v0.2.1: read the action trace ring buffer.
function M.trace()
    return (#trace_log == 0) and "(empty)" or table.concat(trace_log, "\n")
end

-- Diagnostic/testing handles (zoolanderctl eval)
M.parse = parse
M.front_member = front_member
M.group_members = group_members

_G.zl_stack = M -- for init.lua context-aware binds + zoolanderctl eval
return M