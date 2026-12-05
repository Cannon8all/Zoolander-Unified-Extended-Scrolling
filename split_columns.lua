-- split_columns.lua — split Scrolling columns into vertical stacks (v4.2)
--
--   v4.2 fixes — CROSS-WORKSPACE CONTAMINATION (verified live 2026-12-05):
--     * STATE WIPE BUG: prune_state() used to drop every pairing entry
--       whose window was not in the FOCUSED workspace's layout_info.
--       Any consume/eject on ws1 therefore wiped the split state of ws6
--       (and vice versa): "keybinds on workspace 1 influence the columns
--       on workspace 6". Pairing state is now pruned per workspace: a
--       live-address set is tracked per workspace id (layout_info's
--       "workspace" field) and only windows that genuinely disappeared
--       from the workspace being parsed are pruned. Entries for other
--       workspaces stay dormant until that workspace is focused again.
--     * PHANTOM GEOMETRY BUG: the compositor calls the layout hook once
--       per tiled window of WHATEVER workspace is arranging — including
--       background workspaces (window moved there, spawned there) and
--       the workspace-switch transition (the incoming workspace arranges
--       while focus still lags on the old one). The hook used to derive
--       strip geometry from zl.layout_info() (FOCUSED workspace) and
--       apply it by index to the arranging workspace, producing phantom
--       half-height stacks and overlapping columns on the wrong
--       workspace. The hook now has a COUNT GUARD: if the compositor's
--       `count` differs from the focused workspace's tiled-window count,
--       the arrange is for a different workspace and the hook returns
--       nil, letting the built-in Scrolling layout place the windows
--       (each in its own column — clean, no overlaps). Correct hook
--       geometry is applied on the workspace's next arrange with focus
--       settled (the workspace-switch binds in init.lua trigger a
--       correction rearrange right after switching).
--
--   v4.1 fixes (verified live on DP-1, 2026-12-05):
--     * DIRECTIONAL CONSUME BUG: the neighbour search used the idiomatic
--       Lua ternary `(dir == "right") and (w.x > fw.x) or (w.x < fw.x)`.
--       When the `and` term is false, Lua falls through to the `or`
--       term, so consume("right") treated LEFT-side windows as
--       candidates and paired with the leftmost window instead of the
--       nearest right neighbour. Replaced with explicit if/else.
--     * EJECT ORDER SWAP: zl.move_column(dir) can return false when
--       called immediately after the eject rearrange (its edge
--       semantics are counter-intuitive); M.eject now falls back to
--       the opposite direction so a consume+expel cycle with one key
--       always reverses the column order (A B -> B A).
--
--   Super+[        Directional LEFT. Unpaired: CONSUME into the left
--                  neighbour (50/50 split, max 2 per stack). Paired:
--                  EJECT — the expelled window moves one column LEFT
--                  (zl.move_column), focus follows it.
--   Super+]        Directional RIGHT. Unpaired: CONSUME into the right
--                  neighbour. Paired: EJECT — the expelled window moves
--                  one column RIGHT, focus follows it.
--
--   Principle: a consume+expel cycle with the same key SWAPS the column
--   order. With two columns A B: Super+] consumes A into B, Super+]
--   expels A -> final order B A. Same with Super+[ for B into A -> B A.
--   The expelled window always ends up on the other side of where it
--   started.
--
--   Super+Alt+`    Toggle mode: "hook" (true 50/50 geometry, this file)
--                  or "tabs" (native tab groups, hidden tabs).
--
-- How hook mode works (all behaviours verified live 2026-12-05):
--   * zl.set_layout(fn) installs a custom layout function. The compositor
--     calls it once per tiled window with (index, count, width, height).
--   * Pairing state is keyed by window ADDRESS (the "a" field of
--     zl.layout_info()), which is stable per window. Addresses survive
--     index shifts caused by opening/closing windows.
--   * The hook resolves its own index to an address by calling
--     zl.layout_info() itself: the layout_info windows array is ordered
--     exactly like the hook's index sequence, and the hook may query
--     layout_info during arrange (verified: no errors, consistent data).
--   * NO-GAP BY CONSTRUCTION (v4): the hook places the x of EVERY tiled
--     window itself — a contiguous strip in index order where a paired
--     window shares its partner's slot. The built-in Scrolling layout
--     still reserves one slot per window, but those slot x positions are
--     never used: v3 left the consumed window's reserved slot EMPTY (the
--     "big gap" seen when spawning next to a split column). v4 computes
--     each window's x as the cumulative width of the slots before it, so
--     the strip has no holes and no overlaps by construction.
--       - Column widths stay BUILT-IN (the hook returns nil width for
--         unpaired windows), so width_presets / Super+F keep working.
--       - Cumulative x needs the per-column widths, which the hook reads
--         from a width cache fed by every layout_info() parse. Width
--         changes (Super+F) therefore lag one arrange pass; the Super+F
--         handler in init.lua calls a correction rearrange() right after
--         cycling so the strip re-derives with the new width immediately.
--   * zl.set_layout(hook) doubles as the arrange trigger: calling it from
--     a bind re-arranges the focused workspace immediately.
--
-- Reload safety:
--   * The module re-installs the hook on startup and config_reloaded.
--     It must be required LAST in init.lua so its event handlers run
--     after any named zl.set_layout("scrolling") calls (handlers for one
--     event run in registration order; "calling zl.set_layout with a name
--     replaces the function").
--
-- Known limitations:
--   * Pairing state is in-memory: a config reload clears it.
--   * In "tabs" mode the back tab is hidden by the compositor (native
--     tab-group behaviour); only hook mode shows both windows at once.
--   * The hook's index order is undocumented; this module never relies
--     on it for state (addresses only) — it is used solely to map
--     index->address within a single arrange, which is consistent.
--   * parse() reads zl.layout_info(), which only reports the KEYBOARD-
--     FOCUSED workspace. When a non-focused workspace arranges (e.g. a
--     window opens on the other monitor while focus is elsewhere), the
--     strip is derived from the focused workspace's data. Committed
--     geometry stayed contiguous in every observed case (slot widths are
--     uniform), but re-verify this with two monitors if overlaps ever
--     appear on a background workspace.

local M = { mode = "hook" } -- "hook" | "tabs"

local L = zl.MOD_LOGO

-- Address-keyed state (stable across index shifts)
local role_of = {}    -- addr -> "top" (host column) | "bottom" (consumed)
local partner_of = {} -- addr -> partner addr (the other half of the stack)
-- v4.2: live tiled addresses per workspace id (layout_info "workspace").
-- Used by prune_state to only forget windows that genuinely closed on the
-- workspace being parsed — never entries belonging to other workspaces.
local live_on_ws = {} -- ws_id -> { [addr] = true }

-- --------------------------------------------------------------------------
-- layout_info parsing (pure pattern matching, no JSON lib needed)
-- --------------------------------------------------------------------------
-- Last known width per window address, fed by every parse() (including
-- the ones the hook makes during arrange). Used to compute cumulative
-- strip x positions; see the v4 note in the header.
local width_cache = {}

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
        w.tab_group = tonumber(chunk:match('"tab":%s*{"group":(%d+)'))
        d.wins[#d.wins + 1] = w
        if w.w then width_cache[w.a] = w.w end
        pos = st + 5
    end
    return d
end

local function find_win(d, addr)
    if not d then return nil end
    for i, w in ipairs(d.wins) do
        if w.a == addr then return i, w end
    end
    return nil
end

local function tiled(d)
    local out = {}
    for _, w in ipairs(d.wins) do
        if not w.floating and not w.minimized then out[#out + 1] = w end
    end
    return out
end

-- Tiled windows in hook-index order (floating windows are not tiled and
-- are not counted by the hook's index/count, so they must be excluded).
local function tiled_order(d)
    local out = {}
    for _, w in ipairs(d.wins) do
        if not w.floating then out[#out + 1] = w end
    end
    return out
end

-- --------------------------------------------------------------------------
-- The layout hook (hook mode only)
-- --------------------------------------------------------------------------
-- Contiguous strip x positions for every window in d (index order).
-- A paired window shares its partner's slot, so a stack occupies ONE
-- slot of the strip and no reserved slot is left empty (v4 gap fix).
-- Slot widths come from the width cache (built-in widths); unknown
-- addresses fall back to the median known width.
local function strip_positions(list, area_w)
    local fb
    local function fallback_width()
        if fb then return fb end
        local ws = {}
        for _, w in ipairs(list) do
            local cw = width_cache[w.a]
            if cw then ws[#ws + 1] = cw end
        end
        if #ws == 0 then
            fb = math.floor(area_w / 2)
        else
            table.sort(ws)
            fb = ws[math.ceil(#ws / 2)]
        end
        return fb
    end
    local pos = {}      -- addr -> strip x (left-origin, pre-mirror)
    local slotw = {}    -- addr -> width of the slot it occupies
    local x = 0         -- next free slot x
    local pair_done = {} -- addr -> true once the pair's slot is counted
    for i = 1, #list do
        local win = list[i]
        local cw = width_cache[win.a] or fallback_width()
        if role_of[win.a] then
            local partner = partner_of[win.a]
            if not pair_done[win.a] and not pair_done[partner] then
                -- First member of a pair encountered: the pair takes the
                -- current slot; both members share it.
                pos[win.a] = x
                slotw[win.a] = cw
                pair_done[win.a] = true
                pair_done[partner] = true
                x = x + cw
            else
                -- Second member: share the partner's slot (no extra x).
                pos[win.a] = pos[partner] or x - cw
                -- slotw MUST match the partner's so both members mirror to
                -- the SAME x (their cached widths may differ).
                slotw[win.a] = slotw[partner] or cw
            end
        else
            pos[win.a] = x
            slotw[win.a] = cw
            x = x + cw
        end
    end
    -- v4.3 MIRROR: the compositor's Scrolling-layout index semantics put
    -- index 0 at the RIGHTMOST column (verified live: built-in layout shows
    -- the windows array in reversed screen-x order and new windows take
    -- index 0). The hook must mirror its left-origin slot assignment or the
    -- whole strip is flipped and new columns spawn at the left edge.
    local total = x -- final cursor == total strip width
    for addr, p in pairs(pos) do
        pos[addr] = total - p - (slotw[addr] or 0)
    end
    return pos, slotw
end

-- Forward declaration: the hook heals dangling pairs via prune_state(),
-- which is defined further down (it needs parse(), defined above it).
local prune_state

local hook
hook = function(index, count, width, height)
    if M.mode ~= "hook" then return nil end
    -- v4.3: prune on EVERY arrange, not just on consume/eject. When one
    -- half of a split is closed, the arrange triggered by the close used
    -- to keep the survivor at half height (stale pairing state) until
    -- the next keybind. Pruning here heals it in the same arrange.
    prune_state()
    -- Resolve this index to a window address. The layout_info windows
    -- array is in index order (verified live), so position index+1 is it.
    local d = parse()
    if not d then return nil end
    -- v4.2 COUNT GUARD: `count` is the number of tiled windows on the
    -- workspace being arranged. If it differs from the focused workspace's
    -- tiled count, this arrange belongs to ANOTHER workspace (background
    -- arrange or the switch transition with lagging focus). Return nil so
    -- the built-in Scrolling layout places the windows cleanly; the hook
    -- geometry is applied on the next arrange with focus settled.
    local focused_tiles = 0
    for _, w in ipairs(d.wins) do
        if not w.floating then focused_tiles = focused_tiles + 1 end
    end
    if count ~= focused_tiles then return nil end
    local list = tiled_order(d)
    local w = list[index + 1]
    if not w then return nil end
    -- v4: the hook places EVERY window's x (contiguous strip, pairs share
    -- a slot). Widths stay built-in (nil) so width_presets keep working.
    local pos, slotw = strip_positions(list, width)
    -- v4.3 FOLLOW-FOCUS: the built-in Scrolling layout reflows the ribbon
    -- in world space so the focused window stays on screen; a custom hook
    -- layout gets no camera (zl.layout("reveal") is "unavailable" here),
    -- so the hook must emulate it: if the focused window's slot lies
    -- outside the visible area [0, width), shift the WHOLE strip by a
    -- constant so focus is brought back into view. Uniform shift keeps the
    -- strip contiguous (no gaps, no overlaps) and stable: once focus is
    -- visible the shift is zero on subsequent arranges.
    local fa = d.focus
    if fa and pos[fa] then
        local fx = pos[fa]
        local fw = slotw[fa] or width
        local shift = 0
        if fx < 0 then
            shift = -fx
        elseif fx + fw > width then
            shift = width - fw - fx
        end
        if shift ~= 0 then
            for addr, p in pairs(pos) do pos[addr] = p + shift end
        end
    end
    local x = pos[w.a]
    if not x then return nil end
    local role = role_of[w.a]
    if not role then
        -- Unpaired window: hook-controlled x only; y/w/h built-in.
        return x, nil, nil, nil
    end
    -- Paired window: 50/50 vertical split at the shared slot x.
    local half = math.floor(height / 2)
    if role == "top" then
        return x, 0, nil, half
    end
    -- Consumed window: match the host's width so the stack is flush.
    local _, hw = find_win(d, partner_of[w.a])
    local hw_w = (hw and hw.w) or width_cache[partner_of[w.a]]
    return x, half, hw_w, height - half
end

-- v4.2: WORKSPACE-SCOPED pruning. Only forget pairing entries for windows
-- that genuinely disappeared from the workspace currently being parsed
-- (layout_info reports the focused workspace only). Entries belonging to
-- other workspaces stay dormant — they are pruned when that workspace is
-- focused again. This is the fix for "keybinds on ws1 wiped the split on
-- ws6".
prune_state = function()
    local d = parse()
    if not d then return end
    local ws = d.ws_id
    if not ws then return end
    local old = live_on_ws[ws] or {}
    local new = {}
    for _, w in ipairs(d.wins) do
        if not w.floating then new[w.a] = true end
    end
    live_on_ws[ws] = new
    for addr in pairs(role_of) do
        if old[addr] and not new[addr] then role_of[addr] = nil end
    end
    for addr in pairs(partner_of) do
        if old[addr] and not new[addr] then partner_of[addr] = nil end
    end
    -- v4.2b: dangling-pair dissolve. If one half of a pair left the parsed
    -- workspace (e.g. move_window_workspace), the surviving half must be
    -- dissolved too, or it stays stuck at half height (its role="top" entry
    -- survives while its partner's does not). Verified live 2026-12-05.
    local dissolved = false
    for addr in pairs(role_of) do
        local p = partner_of[addr]
        if not p or not role_of[p] then
            role_of[addr] = nil
            partner_of[addr] = nil
            if p then partner_of[p] = nil end
            dissolved = true
        end
    end
    return dissolved
end

local function rearrange()
    -- Re-calling zl.set_layout with the function re-arranges the focused
    -- workspace immediately (verified live; zl.layout("center") is
    -- "unavailable" in Scrolling and does nothing).
    pcall(zl.set_layout, hook)
    -- v4.2b: if pruning dissolved a pair (e.g. a window was moved to
    -- another workspace), arrange AGAIN so the surviving windows get their
    -- full-height geometry — the first arrange ran with the stale pair state.
    if prune_state() then pcall(zl.set_layout, hook) end
end

-- --------------------------------------------------------------------------
-- Consume / eject
-- --------------------------------------------------------------------------
local function osd(msg)
    pcall(zl.exec_command, "otter-osd message '" .. msg .. "'")
end

local function clear_state()
    role_of = {}
    partner_of = {}
end

-- hook mode: stack the focused window with its neighbour in direction `dir`
-- ("left" = neighbour to the left, "right" = neighbour to the right)
local function hook_consume(dir)
    local d = parse()
    local fi, fw = find_win(d, d and d.focus)
    if not fw then return false end
    if role_of[fw.a] then return false end -- already stacked (max 2)
    -- Neighbour: the closest tiled window strictly in that direction
    local best
    for _, w in ipairs(tiled(d)) do
        if w.a ~= fw.a and w.x and fw.x then
            -- Explicit if/else: the idiomatic `a and b or c` form is broken
            -- here because b (= w.x > fw.x) is falsy for left-side windows,
            -- which would make consume("right") treat them as candidates too.
            local towards
            if dir == "right" then towards = w.x > fw.x else towards = w.x < fw.x end
            if towards then
                local closer
                if not best then closer = true
                elseif dir == "right" then closer = w.x < best.x
                else closer = w.x > best.x end
                if closer then best = w end
            end
        end
    end
    if not best then return false end -- nothing that way
    if role_of[best.a] then return false end -- neighbour already stacked
    role_of[best.a] = "top"
    role_of[fw.a] = "bottom"
    partner_of[best.a] = fw.a
    partner_of[fw.a] = best.a
    rearrange()
    return true
end

-- hook mode: dissolve the focused window's stack
local function hook_eject()
    local d = parse()
    local _, fw = find_win(d, d and d.focus)
    if not fw then return false end
    if not role_of[fw.a] then return false end
    -- Dissolve the whole pair: both windows return to full-height columns
    local partner = partner_of[fw.a]
    role_of[fw.a] = nil
    partner_of[fw.a] = nil
    if partner then
        role_of[partner] = nil
        partner_of[partner] = nil
    end
    rearrange()
    return true
end

-- tabs mode: native tab-group consume/eject (hidden tabs, max 2 enforced)
local function tabs_consume(dir)
    local d = parse()
    local _, fw = find_win(d, d and d.focus)
    if not fw then return false end
    if fw.tab_group then
        local n = 0
        for _, w in ipairs(d.wins) do
            if w.tab_group == fw.tab_group then n = n + 1 end
        end
        if n >= 2 then return false end -- max 2 per stack
    end
    local r = zl.layout("group_join", dir)
    return r == "done"
end

local function tabs_eject()
    local r = zl.layout("group_remove")
    return r == "done"
end

-- Is the focused window part of a stack? (mode-aware)
function M.paired()
    local d = parse()
    local _, fw = find_win(d, d and d.focus)
    if not fw then return false end
    if M.mode == "tabs" then return fw.tab_group ~= nil end
    return role_of[fw.a] ~= nil
end

function M.consume(dir)
    if M.mode == "hook" then return hook_consume(dir) end
    return tabs_consume(dir)
end

-- Dissolve the focused stack; if `dir` is given ("left"/"right"),
-- move the expelled window one column that way (swap its order with
-- the neighbour). This is what makes a consume+expel cycle reverse
-- the column order: A B -> Super+] -> Super+] -> B A.
--
-- move_column quirk (verified live on DP-1): called immediately after
-- the eject rearrange it can return false for one direction but true
-- for the other (its edge semantics are counter-intuitive: "right"
-- fails while the focused column is the first in the built-in order).
-- We therefore fall back to the opposite direction so the swap always
-- happens; the net effect is still "each eject reverses the order".
function M.eject(dir)
    local ok
    if M.mode == "hook" then ok = hook_eject() else ok = tabs_eject() end
    if ok and dir then
        local okc, moved = pcall(zl.move_column, dir)
        if not (okc and moved) then
            local other = (dir == "right") and "left" or "right"
            pcall(zl.move_column, other)
        end
    end
    return ok
end

function M.toggle_mode()
    M.mode = (M.mode == "hook") and "tabs" or "hook"
    clear_state()
    rearrange()
    osd("Split mode: " .. M.mode)
    return true
end

-- --------------------------------------------------------------------------
-- Bindings + install
-- --------------------------------------------------------------------------
zl.bind(L, string.byte("["), function()
    if M.paired() then return M.eject("left") end
    return M.consume("left")
end, { description = "Consume into left stack / eject to left" })
zl.bind(L, string.byte("]"), function()
    if M.paired() then return M.eject("right") end
    return M.consume("right")
end, { description = "Consume into right stack / eject to right" })
zl.bind(L + zl.MOD_ALT, string.byte("`"), function() return M.toggle_mode() end,
    { description = "Toggle split mode (hook/tabs)" })

-- Install the hook. The startup/config_reloaded handlers re-install it so
-- it survives anything that calls zl.set_layout("scrolling") by name
-- (registration order: this module must be required last in init.lua).
zl.on("startup", function() rearrange() end)
zl.on("config_reloaded", function() rearrange() end)
rearrange()

-- Diagnostic: pairing-table consistency + committed-geometry consistency.
-- Reports "OK" or the first inconsistencies found.
function M.debug()
    local problems = {}
    local n_pairs = 0
    for addr, role in pairs(role_of) do
        local p = partner_of[addr]
        if not p or role_of[p] ~= (role == "top" and "bottom" or "top")
            or partner_of[p] ~= addr then
            problems[#problems + 1] = "dangling role " .. addr .. ":" .. role
        elseif addr < p then
            n_pairs = n_pairs + 1
        end
    end
    for addr in pairs(partner_of) do
        if not role_of[addr] then
            problems[#problems + 1] = "orphan partner " .. addr
        end
    end
    -- committed geometry: each pair must share x
    local ok, s = pcall(zl.layout_info)
    if ok and type(s) == "string" and s ~= "" then
        local gx = {} -- addr -> committed geom x
        local pos = 1
        while true do
            local st = s:find('{"a":', pos, true)
            if not st then break end
            local en = s:find('{"a":', st + 5, true)
            local c = s:sub(st, (en or #s) - 1)
            local a = tonumber(c:match('"a":(%d+)'))
            local x = c:match('"geom":%[(-?%d+)')
            if a then gx[a] = tonumber(x) end
            pos = st + 5
        end
        for addr, role in pairs(role_of) do
            local p = partner_of[addr]
            if p and gx[addr] and gx[p] and gx[addr] ~= gx[p] then
                problems[#problems + 1] =
                    "pair x mismatch " .. addr .. "=" .. gx[addr] .. " vs " .. p .. "=" .. gx[p]
            end
        end
    end
    return (#problems == 0) and ("OK (" .. n_pairs .. " pairs)")
        or ("PROBLEMS: " .. table.concat(problems, "; "))
end

-- Diagnostic/testing handles (zoolanderctl eval)
M.hook = hook
M.rearrange = rearrange
M.parse = parse
M.find_win = find_win

-- v4.2 diagnostic: per-workspace live address counts (prune scoping)
function M.ws_live()
    local parts = {}
    for ws, set in pairs(live_on_ws) do
        local n = 0
        for _ in pairs(set) do n = n + 1 end
        parts[#parts + 1] = "ws" .. ws .. ":" .. n
    end
    table.sort(parts)
    return (#parts == 0) and "(none)" or table.concat(parts, " ")
end

-- Dump pairing state (role_of / partner_of)
function M.state()
    local t = {}
    for a, r in pairs(role_of) do t[#t + 1] = "role " .. a .. "=" .. r end
    for a, p in pairs(partner_of) do t[#t + 1] = "partner " .. a .. "->" .. p end
    table.sort(t)
    return (#t == 0) and "(empty)" or table.concat(t, " ")
end

-- Dump the width cache (addr=width pairs)
function M.cache()
    local t = {}
    for a, w in pairs(width_cache) do t[#t + 1] = a .. '=' .. w end
    table.sort(t)
    return table.concat(t, ' ')
end

-- Run the strip computation against the CURRENT focused workspace and
-- report the computed x per window (compare with committed geom).
function M.strip_now()
    local d = parse()
    if not d then return 'no parse' end
    local list = tiled_order(d)
    local pos = strip_positions(list, d.area_w)
    local t = {}
    for _, w in ipairs(list) do
        t[#t + 1] = w.a .. '@' .. tostring(pos[w.a]) .. '(w' .. tostring(w.w) .. ')'
    end
    return table.concat(t, ' ')
end

_G.zl_split = M -- for zoolanderctl eval testing
return M