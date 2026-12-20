-- split_columns.lua — split Scrolling columns into vertical stacks (v5.2)
--
--   v5.2 CHANGE — HYBRID NATIVE BASE: the hook stays installed in hook
--     mode but only overrides geometry WHILE the workspace has consumed
--     stacks (stack_of non-empty for its windows). No stacks → every hook
--     call returns nil → built-in Scrolling placement + native
--     view-following run untouched (the default-config behaviour): focus
--     moves and overview clicks scroll the view in one compositor
--     transaction, no Lua camera, no re-check evals. Consume (Super+[/])
--     builds vertical stacks again; the v5.0 fast-reveal machinery then
--     serves the camera on that workspace only. Ejecting the last stack
--     returns the workspace to fully native. "tabs" mode (Super+Alt+`)
--     remains as the always-native escape hatch.
--
--   v5.1 CHANGE — NATIVE BASE (fork C): default mode was "tabs". The
--     hook stays installed but returns nil on every call, so the built-in
--     Scrolling placement — and its native view-following — runs
--     untouched: focus moves and overview clicks scroll the view in one
--     compositor transaction (no stale-focus race, no dead pause, no
--     Lua-side camera). Consume/eject (Super+[ / ]) ride native tab
--     groups instead of hook-mode strips; stack_columns is unaffected
--     (always native). No-float enforcement survives: focus-triggered,
--     run from rearrange() in both modes. Super+Alt+` still toggles back
--     to the v5.0 hook mode.
--
--   v5.0 fix — REVEAL DEAD PAUSE (overview/switcher clicks felt slow):
--     Recording 2026-12-12 (2681 samples, ws-1 + ws-2): every click on an
--     off-screen tile showed the SAME pattern on EVERY strip — focus
--     changes instantly, then ~1s of nothing, then the v4.9 reveal slides
--     the camera (~150ms). Cause: the arrange that runs right after the
--     click parses a STALE layout_info (focus field not updated yet), so
--     the reveal cannot fire there; it waits for the next arrange, which
--     only comes when the user does something else (~1s). "Other strips
--     instant" was clicks on already-visible windows. FIX: the first hook
--     call of every focused-workspace, compositor-triggered arrange
--     schedules ONE debounced self-eval (~0.1s later) that re-arranges
--     with fresh parse data, so the reveal fires ~0.1-0.2s after the
--     click. Deduped (one pending eval), one-hop (the re-check's own
--     arrange never reschedules), and keybind/reload arranges (fresh
--     parse by construction) never schedule.
--
--   v4.7 fix — EMPTY-WORKSPACE STATE (camera parked off the strip):
--     view_shift is re-anchored on keybinds (scroll_to_focus) and on
--     spawns (spawn-follow), but NEVER when windows close. Closing
--     shrinks the strip while the camera stays put: a camera parked at
--     the right edge of a wide strip (e.g. -7680 after an 8-column
--     strip) stays at -7680 when the strip shrinks to 2 columns, so
--     EVERY column lands off-screen (reproduced live: both ws1 windows
--     committed at x<0, screen empty, spawns invisible — user reported
--     "spawning a column still doesn't focus it / ribbon never moves").
--     FIX: clamp_shift() — after every hook arrange, view_shift is
--     clamped into the set of offsets that keep at least one tiled
--     column FULLY visible. Geometry-only (never reads layout_info's
--     focus field), so pointer-driven arranges cannot oscillate (the
--     v4.3 class stays structurally impossible). The clamped value is
--     persisted, so the state heals on the very arrange that would have
--     shown the empty screen.
--
--   v4.5 fixes — MOUSE-TRAVERSAL OSCILLATION (root cause found 2026-12-06):
--     The v4.3 follow-focus shift derived the ribbon offset from
--     layout_info's focus field INSIDE the hook. Two compositor facts
--     make that unsafe (both verified live):
--       1. zl.focus_direction() updates layout_info's focus field
--          SYNCHRONOUSLY (keyboard-driven focus changes are fresh the
--          instant the call returns).
--       2. The arrange that calls the hook fires ASYNCHRONOUSLY and
--          coalesced, so d.focus at arrange time can be any recent
--          focus value — with follow_mouse="focus" a pointer move
--          focuses the window under the pointer, the shift moves that
--          window off-screen, the next pointer event refocuses another
--          window, and every lagging arrange commits yet another shift:
--          a self-sustaining oscillation (ribbon jumped ±2560px per
--          pointer move; reproduced with the shift enabled, gone with
--          it disabled — which is why earlier A/B tests "passed" while
--          the follow_focus flag happened to be false).
--     FIX: the ribbon offset is now STATEFUL — view_shift[ws_id], a
--     per-workspace persistent number that the hook merely APPLIES. It
--     is written in exactly one place: M.scroll_to_focus(), which
--     init.lua's focus-direction binds call right after
--     zl.focus_direction(), when the focus field is guaranteed fresh.
--     Pointer-driven focus changes therefore cannot move the ribbon at
--     all (every arrange commits the same geometry), while keybind
--     scrolling stays deterministic. Mouse traversal between columns is
--     stable by construction.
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
--                  neighbour (vertical split, max 3 per stack). Paired:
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

local M = { mode = "hook" } -- "hook" | "tabs" (v5.2: hook = hybrid native base)

-- v4.5: STATEFUL ribbon offset per workspace (the scrolling "camera").
-- Committed strip x of every window = baseline_pos + view_shift[ws].
-- Written ONLY by M.scroll_to_focus() (keybind-driven); the hook only
-- applies it. See the v4.5 header notes for why deriving the offset
-- from layout_info's focus field inside the hook oscillates.
local view_shift = {}

-- v4.6: SPAWN FOLLOW. Newly spawned tiled windows append to the strip's
-- right end; if the camera is scrolled away from the right edge they land
-- off-screen and NOTHING moved (the ribbon only scrolled on keybinds —
-- users perceived "the new column never gets focused / camera never
-- moves"). note_arrivals() detects windows that appeared on the focused
-- workspace since the last arrange and the hook commits the shift that
-- brings the newest arrival into view. Event-driven and one-shot per
-- arrival: pointer-driven focus changes never ADD windows, so there is
-- no feedback loop (the v4.3 oscillation was focus-driven, this is not).
local known_addrs = {} -- ws_id -> { [addr] = true }

-- Returns the address of the newest window that appeared on this ws since
-- the previous arrange (nil if none / first sighting). First sighting of
-- a workspace only SEEDS the set (no scroll) so a config reload does not
-- make the ribbon jump.
local function note_arrivals(ws, list)
    local seen = known_addrs[ws]
    if not seen then
        seen = {}
        for _, w in ipairs(list) do seen[w.a] = true end
        known_addrs[ws] = seen
        return nil
    end
    local present = {}
    for _, w in ipairs(list) do present[w.a] = true end
    for a in pairs(seen) do
        if not present[a] then seen[a] = nil end
    end
    local newest
    for _, w in ipairs(list) do
        if not seen[w.a] then seen[w.a] = true; newest = w.a end
    end
    return newest
end

-- v4.4-DBG: hook-call trace (ring buffer, last 64) for live debugging.
-- Read with: zoolanderctl eval 'return _G.zl_split.hook_trace()'
local hook_trace = {}
local function trace_hook(msg)
    hook_trace[#hook_trace + 1] = msg
    while #hook_trace > 64 do table.remove(hook_trace, 1) end
end
function M.hook_trace()
    return (#hook_trace == 0) and "(empty)" or table.concat(hook_trace, "\n")
end
function M.hook_trace_clear()
    hook_trace = {}
    return true
end

local L = zl.MOD_LOGO

-- Address-keyed state (stable across index shifts)
-- Address-keyed state (stable across index shifts). v5.3: stacks hold up
-- to 3 members in TOP->BOTTOM order (2 = 50/50, 3 = equal thirds).
local stack_of = {}       -- addr -> host addr (stack id; slot owner at consume)
local stack_members = {}  -- host addr -> { ordered member addrs, top..bottom }
local stack_width = {}    -- host addr -> explicit stack width px (v5.5 resize)
local stack_prev = {}     -- host addr -> width to restore after a "max"
-- Mirrors init.lua's width_presets; used by M.resize_stack("cycle").
local PRESETS = { 0.25, 0.50, 0.75, 1.00 }

-- v5.2: does this workspace's window set contain a consumed stack? The
-- hybrid gate: the hook overrides geometry only while this is true.
local function has_stacks(d)
    for _, w in ipairs(d.wins) do
        if stack_of[w.a] then return true end
    end
    return false
end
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
        -- title: only used by the no-float enforcement's title-join (see
        -- is_rule_exempt below); no other code path reads it.
        w.title = chunk:match('"title":"(.-)"')
        -- key-order-insensitive: "group" need not be the tab object's
        -- first key (a serializer reorder would otherwise silently zero
        -- every tab_group and defeat the max-2 pairing check).
        w.tab_group = tonumber(chunk:match('"tab":%s*{[^{}]-"group":%s*(%d+)'))
        d.wins[#d.wins + 1] = w
        -- v4.6b: a JUST-SPAWNED window reports geom width 0 in the
        -- spawn's arrange (it has not been sized yet). Caching that 0
        -- poisons strip_positions (zero-width slot -> spawn-follow
        -- shift math puts the new column off-screen — reproduced live
        -- 2026-12-06: "spawn-follow: reveal win=40 ax=6400 aw=0").
        -- Only cache real widths; a missing entry falls back to the
        -- median width everywhere downstream.
        if w.w and w.w > 0 then width_cache[w.a] = w.w end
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
    local stack_done = {} -- host -> true once the stack's slot is counted
    local stack_x = {}    -- host -> shared slot x
    local stack_w = {}    -- host -> shared slot width
    for i = 1, #list do
        local win = list[i]
        local host = stack_of[win.a]
        local cw = (host and stack_width[host]) or width_cache[win.a]
        if not cw or cw <= 0 then cw = fallback_width() end
        if host then
            if not stack_done[host] then
                -- First member of a stack encountered: the stack takes the
                -- current slot; every member shares it.
                stack_done[host] = true
                stack_x[host] = x
                stack_w[host] = cw
                pos[win.a] = x
                slotw[win.a] = cw
                x = x + cw
            else
                -- Later member: share the stack's slot (no extra x).
                pos[win.a] = stack_x[host]
                -- slotw MUST match the host's so all members mirror to
                -- the SAME x (their cached widths may differ).
                slotw[win.a] = stack_w[host]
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

-- v4.7 SAFETY NET: clamp a ribbon offset into the set of values that keep
-- at least one tiled column FULLY visible on screen. A window at baseline
-- strip-x p with width cw is fully visible iff shift in [-p, width-p-cw];
-- the union over all windows is computed by sort+merge (n is tiny). Pure
-- geometry — never reads layout_info's focus field, so pointer-driven
-- arranges cannot create the v4.3 feedback loop.
local function clamp_shift(shift, pos, slotw, list, width)
    local iv = {}
    for _, win in ipairs(list) do
        local p, cw = pos[win.a], slotw[win.a]
        if p and cw and cw > 0 and cw <= width then
            local lo, hi = -p, width - p - cw
            if lo <= hi then iv[#iv + 1] = { lo, hi } end
        end
    end
    -- fix: every column wider than the screen means no fully-visible
    -- shift exists — pin the ribbon at baseline (0) instead of keeping
    -- an arbitrary stale offset.
    if #iv == 0 then return 0 end
    table.sort(iv, function(a, b) return a[1] < b[1] end)
    local m = { iv[1] }
    for i = 2, #iv do
        local last = m[#m]
        if iv[i][1] <= last[2] then
            if iv[i][2] > last[2] then last[2] = iv[i][2] end
        else
            m[#m + 1] = iv[i]
        end
    end
    for _, r in ipairs(m) do
        if shift < r[1] then return r[1] end
        if shift <= r[2] then return shift end
    end
    return m[#m][2]
end

-- Forward declaration: the hook heals dangling pairs via prune_state(),
-- which is defined further down (it needs parse(), defined above it).
local prune_state

-- fix: was an accidental GLOBAL (`hook_seq = (hook_seq or 0) + 1` inside
-- the hook leaked into _G); keep the arrange counter module-local.
local hook_seq = 0

-- ---------------------------------------------------------------------------
-- NO-FLOAT ENFORCEMENT (directive 2026-12-09): a window must not float
-- unless a window rule floats it, it is maximized/fullscreen (covers the
-- monitor), or the user floated it manually via Super+V (marked in
-- user_float_marks). Build 0.1.56's maximize->restore cycle can leave the
-- window floating at tile width (animation race); the hook snaps such a
-- stray back into a column on the next arrange. The hook fires once per
-- tiled index per arrange, so enforce_guard stops one stray from being
-- toggled twice inside a single arrange burst (a double toggle would put
-- it back into floating).
-- Enforcement stays completely off when init.lua has not published
-- _G.zl_float_exempt (standalone/test loads), so the test harness is
-- unaffected.
-- ---------------------------------------------------------------------------
local enforce_guard        -- focused addr already toggled this settle cycle
local user_float_marks = {} -- addr -> true: manually floated via Super+V

-- True when the focused window's title belongs to an app a window rule
-- floats. layout_info carries no app_id and its numeric ids do not join
-- with zl.get_windows()'s userdata addresses, so title is the only shared
-- field: join the focused window's title against the floating windows
-- get_windows() reports, and if any of them has an exempt app_id, treat
-- the focused window as exempt too. Fail-safe on anything unverifiable
-- (no title, get_windows error): report exempt, so enforcement never
-- tiles a window on doubt.
local function is_rule_exempt(fw)
    local ex = _G.zl_float_exempt
    if not ex then return true end
    local t = fw.title
    if not t or t == "" then return true end
    for _, pat in ipairs(ex.titles or {}) do
        if t:match(pat) then return true end
    end
    local ok, wins = pcall(zl.get_windows)
    if not ok or type(wins) ~= "table" then return true end
    for _, w in ipairs(wins) do
        if w.mapped and w.floating and w.title == t and w.app_id then
            for _, pat in ipairs(ex.apps or {}) do
                if w.app_id:match(pat) then return true end
            end
        end
    end
    return false
end

-- Shared no-float enforcement: snap the focused window back into a column
-- when it floats without rule/maximize/Super+V justification. Called from
-- the arrange hook (covers every workspace with >=1 tiled window) AND from
-- rearrange() (covers keybind-driven and config-reload arranges, including
-- workspaces that currently have zero tiled windows — the case where the
-- compositor never invokes the layout hook at all, so hook enforcement
-- cannot reach the stray).
-- enforce_guard stops one stray from being toggled twice inside a single
-- settle cycle (the hook fires once per tiled index per arrange); it clears
-- when focus moves on or the toggled window is observed tiled again.
local function enforce_no_float(d)
    if enforce_guard then
        if enforce_guard ~= d.focus then
            enforce_guard = nil -- focus moved on: guard is stale
        else
            local _, gfw = find_win(d, d.focus)
            if gfw and not gfw.floating then enforce_guard = nil end -- landed
        end
    end
    if not enforce_guard and _G.zl_float_exempt then
        local _, fw = find_win(d, d.focus)
        if fw and fw.floating and not fw.minimized and not user_float_marks[d.focus] then
            -- Maximized/fullscreen: geometry covers the whole monitor area.
            local covers = fw.w and fw.h and fw.x and fw.y
                and fw.w >= d.area_w and fw.h >= d.area_h
                and fw.x <= d.area_x and fw.y <= d.area_y
            if not covers and not is_rule_exempt(fw) then
                trace_hook(string.format("  -> no-float: tiling stray floater a=%d title=%s",
                    d.focus, tostring(fw.title)))
                enforce_guard = d.focus
                -- A failed/no-op toggle must NOT latch the guard, or one
                -- transient failure deadlocks enforcement for this window
                -- until the focus moves. Clear it and let the next trigger
                -- retry.
                local ok, res = pcall(zl.toggle_floating)
                if not ok or not res then enforce_guard = nil end
            end
        end
    end
end

-- v4.9 FOCUS-REVEAL dedup latch: the address the hook last healed onto a
-- not-fully-visible focus; nil whenever the focus is fully visible
-- (reset there), so a later pan + click on the SAME already-focused
-- window can reveal it again.
local last_reveal_focus

-- v5.0 REVEAL RE-CHECK state (see header): recheck_pending dedupes the one
-- scheduled eval; recheck_suppress + arrange_suppressed end the chain after
-- one hop; from_rearrange marks arranges triggered by our own rearrange()
-- (keybinds, reloads — parse already fresh there, never schedule).
local recheck_pending = false
local recheck_suppress = false
local arrange_suppressed = false
local from_rearrange = false
local recheck_seq = 0

local hook
hook = function(index, count, width, height)
    if M.mode ~= "hook" then return nil end
    -- v5.0: the first call of each arrange latches the re-check suppression
    -- (set by M.reveal_check) and clears the flag, so the delayed re-check's
    -- own arrange does not schedule another eval (one-hop chain).
    if index == 0 then
        arrange_suppressed = recheck_suppress
        recheck_suppress = false
    end
    -- v5.2 HYBRID GATE (fast path): the hook only overrides geometry while
    -- a consumed stack exists. If no stack exists on ANY workspace, every
    -- call returns nil → built-in Scrolling placement + native
    -- view-following.
    -- Review fix 2026-12-20: gate moved ABOVE prune_state so the common
    -- case truly bails before the parse (prune_state parses layout_info
    -- once per call — with N tiled windows that was N full parses per
    -- arrange while no stacks existed anywhere). Safe to reorder: with an
    -- empty stack_of both prune loops are no-ops and the dissolve finds
    -- nothing; the only skipped work is the live_on_ws refresh, whose
    -- stale entries can never drop a live consume (a consumed window is
    -- alive, hence present in `new` at the next prune).
    if not next(stack_of) then return nil end
    -- v4.3: prune on EVERY arrange (while stacks exist), not just on
    -- consume/eject. When one half of a split is closed, the arrange
    -- triggered by the close used to keep the survivor at half height
    -- (stale pairing state) until the next keybind. Pruning here heals
    -- it in the same arrange — stack_of still holds the survivor, so the
    -- gate above passes and this still runs.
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
    hook_seq = hook_seq + 1
    trace_hook(string.format("hook #%d idx=%d count=%d w=%s h=%s focus=%s ws=%s tiles=%d",
        hook_seq, index, count, tostring(width), tostring(height),
        tostring(d.focus), tostring(d.ws_id), focused_tiles))
    if count ~= focused_tiles then
        trace_hook("  -> count-guard bail")
        return nil
    end
    -- v5.2 HYBRID GATE (per-workspace): stacks exist somewhere but not on
    -- this workspace → stay fully native (built-in placement + view).
    if not has_stacks(d) then
        trace_hook("  -> hybrid-gate: no stacks here, native")
        return nil
    end
    -- v5.0: schedule the debounced reveal re-check (dedup: one pending).
    -- Compositor-triggered arranges only (past the count guard); our own
    -- rearrange() arranges and the re-check's arrange never schedule. The
    -- 0.1s sleep lets layout_info's focus field catch up with a click
    -- before the re-check parses it; the braces + & keep exec_command from
    -- blocking the arrange (and the spawn non-blocking anyway). Self-heal:
    -- if a spawned eval somehow never runs, the pending flag would block
    -- every later arrange — after ~40 hook calls with no recheck, assume it
    -- died and allow a fresh schedule (a duplicate eval is a harmless no-op).
    if index == 0 and (not recheck_pending or hook_seq - recheck_seq > 40)
        and not arrange_suppressed and not from_rearrange and zl.exec_command then
        if zl.exec_command("{ sleep 0.1; zoolanderctl eval 'return _G.zl_split.reveal_check()'; } &") then
            recheck_pending = true
            recheck_seq = hook_seq
            trace_hook("  -> recheck: scheduled")
        end
    end
    -- NO-FLOAT ENFORCEMENT: snap the focused window back into a column if it
    -- floats without rule/maximize/Super+V justification. Placed after the
    -- count guard so it only ever acts on focused-workspace arranges, never
    -- on a background workspace's.
    enforce_no_float(d)
    local list = tiled_order(d)
    local w = list[index + 1]
    if not w then return nil end
    -- v4: the hook places EVERY window's x (contiguous strip, pairs share
    -- a slot). Widths stay built-in (nil) so width_presets keep working.
    local pos, slotw = strip_positions(list, width)
    -- v4.6 SPAWN FOLLOW: commit the shift that reveals a newly spawned
    -- window BEFORE the offset is applied below, so this very arrange
    -- already shows it.
    local arrival = note_arrivals(d.ws_id or 0, list)
    if arrival then
        local ax, aw = pos[arrival], slotw[arrival]
        if not aw or aw <= 0 then aw = width end
        if ax then
            local shift0 = view_shift[d.ws_id or 0] or 0
            local committed = ax + shift0
            if committed < 0 then
                shift0 = -ax
            elseif committed + aw > width then
                shift0 = width - aw - ax
            end
            view_shift[d.ws_id or 0] = shift0
            -- fix: report the POST-adjustment commit (ax + shift0); the
            -- `committed` local above is the pre-adjustment value used
            -- only for the two edge tests, so the old label misreported.
            trace_hook(string.format("  -> spawn-follow: reveal win=%d ax=%s aw=%s width=%s shift0=%s committed=%s", arrival, tostring(ax), tostring(aw), tostring(width), tostring(shift0), tostring(ax + shift0)))
        end
    end
    -- v4.9 FOCUS-REVEAL (overview / switcher clicks): the keybind heals in
    -- init.lua run only after KEYBOARD focus moves; clicking an off-screen
    -- column's tile in the overview (or a switcher tile) focuses it while
    -- the camera stays parked elsewhere, so the selection looks dead (repro
    -- 2026-12-14: focus event fires, geometry never moves). Heal here: when
    -- the focused column is not FULLY visible (same rule as
    -- scroll_to_focus: left edge past the left edge, or right edge past
    -- the right edge) and the focus address differs from the last reveal
    -- target, commit the same minimum shift scroll_to_focus() would, so
    -- this very arrange shows it.
    -- Oscillation-safe by construction: the reveal is a one-shot minimum
    -- pan; once the column is fully visible the latch resets and the
    -- deterministic formula makes any repeat on a stale parse a no-op.
    -- This mirrors the keyboard path exactly — scroll_to_focus applies
    -- the same rule after Super+arrow moves — so pointer-driven focus
    -- (overview/switcher clicks, follow_mouse) and keybinds heal
    -- identically. last_reveal_focus resets whenever the focus is fully
    -- visible, so a re-pan + click on the same already-focused window
    -- reveals again.
    if d.focus ~= 0 then
        local _, rfw = find_win(d, d.focus)
        local fx, fww = pos[d.focus], slotw[d.focus]
        local c0 = fx and (fx + (view_shift[d.ws_id or 0] or 0))
        local on_screen = c0 and fww and c0 >= 0 and c0 + fww <= width
        if on_screen then
            last_reveal_focus = nil
        elseif d.focus ~= last_reveal_focus and rfw and not rfw.floating
            and not rfw.minimized and fx and fww then
            local shift0 = view_shift[d.ws_id or 0] or 0
            if c0 < 0 then
                shift0 = -fx
            else
                shift0 = width - fww - fx
            end
            view_shift[d.ws_id or 0] = shift0
            trace_hook(string.format("  -> focus-reveal: win=%d committed=%s width=%s shift0=%s",
                d.focus, tostring(c0), tostring(width), tostring(shift0)))
            last_reveal_focus = d.focus
        end
    end
    -- v4.5 FOLLOW-FOCUS (STATEFUL): apply the persistent per-workspace
    -- ribbon offset. The offset changes ONLY in M.scroll_to_focus()
    -- (called by the keybind focus-direction binds) and in the v4.9
    -- focus-reveal block above — which reads the focus field only to
    -- commit a reveal shift when the focused column is not FULLY visible
    -- and the focus address just changed — the same minimum-shift rule
    -- scroll_to_focus() applies, so overview/switcher clicks heal
    -- exactly like keyboard focus moves. The one-shot latch plus the
    -- deterministic formula keep the v4.3 oscillation loop structurally
    -- impossible: a reveal makes the column fully visible, which resets
    -- the latch, so no arrange can ping-pong the camera. A custom hook
    -- layout gets no built-in
    -- camera (zl.layout("reveal")/"pan" are "unavailable" here —
    -- verified live), so this stateful offset IS the camera.
    local shift = view_shift[d.ws_id or 0] or 0
    -- v4.7 SAFETY NET: never leave the workspace showing an empty screen.
    -- Clamp the camera into the range where at least one column is fully
    -- visible and PERSIST the clamped value, so a stale camera (e.g. left
    -- over from a wider strip after mass-closing) heals on this very
    -- arrange instead of parking every column off-screen.
    local clamped = clamp_shift(shift, pos, slotw, list, width)
    if clamped ~= shift then
        trace_hook(string.format("  -> clamp: shift %s -> %s (count=%d)", tostring(shift), tostring(clamped), count))
        view_shift[d.ws_id or 0] = clamped
        shift = clamped
    end
    if shift ~= 0 then
        for addr in pairs(pos) do pos[addr] = pos[addr] + shift end
    end
    local x = pos[w.a]
    if not x then return nil end
    local host = stack_of[w.a]
    if not host then
        -- Unstacked window: hook-controlled x only; y/w/h built-in.
        trace_hook(string.format("  -> ret idx=%d win=%d x=%s", index, w.a, tostring(x)))
        return x, nil, nil, nil
    end
    -- Stacked window: equal vertical slices at the shared slot x.
    local members = stack_members[host] or { w.a }
    local n = #members
    local idx = 1
    for i = 1, n do
        if members[i] == w.a then idx = i break end
    end
    local slice = math.floor(height / n)
    local y = (idx - 1) * slice
    local h = (idx == n) and (height - y) or slice
    -- Every member matches the host's width so the stack is flush;
    -- v5.5: an explicit stack width (Super+R / Super+F on any member)
    -- wins over the host's built-in width.
    local _, hw = find_win(d, host)
    local hw_w = stack_width[host] or (hw and hw.w) or width_cache[host]
    return x, y, hw_w, h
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
    for addr in pairs(stack_of) do
        if old[addr] and not new[addr] then stack_of[addr] = nil end
    end
    -- v4.2b/v5.3 dangling-member dissolve: drop dead members; a stack left
    -- with <2 live members dissolves entirely (survivors return to
    -- full-height columns), a stack that merely shrank keeps the remainder.
    local dissolved = false
    for host in pairs(stack_members) do
        local ms = stack_members[host]
        local alive = {}
        for _, a in ipairs(ms) do
            if stack_of[a] then alive[#alive + 1] = a end
        end
        if #alive < 2 then
            for _, a in ipairs(ms) do stack_of[a] = nil end
            stack_members[host] = nil
            stack_width[host] = nil
            stack_prev[host] = nil
            dissolved = true
        elseif #alive < #ms then
            stack_members[host] = alive
            dissolved = true
        end
    end
    return dissolved
end

local function rearrange()
    -- No-float enforcement also runs here, not just in the hook: a workspace
    -- whose only window floats has zero tiled windows, so the compositor
    -- never invokes the layout hook and hook enforcement can't reach it.
    -- Keybind-driven and config-reload arranges go through here, so a focused
    -- stray on such a workspace heals on the next keypress or reload
    -- (Super+V remains the manual escape hatch).
    local d = parse()
    if d then enforce_no_float(d) end
    -- Re-calling zl.set_layout with the function re-arranges the focused
    -- workspace immediately (verified live; zl.layout("center") is
    -- "unavailable" in Scrolling and does nothing).
    -- v5.0: mark these arranges as self-triggered — their parse is fresh
    -- (focus_direction updates layout_info synchronously), so the v4.9
    -- reveal either already fired here or has nothing to heal; scheduling
    -- a delayed re-check for them would be pure process churn.
    from_rearrange = true
    pcall(zl.set_layout, hook)
    -- v4.2b: if pruning dissolved a pair (e.g. a window was moved to
    -- another workspace), arrange AGAIN so the surviving windows get their
    -- full-height geometry — the first arrange ran with the stale pair state.
    if prune_state() then pcall(zl.set_layout, hook) end
    from_rearrange = false
end

-- v5.0: entry point for the debounced re-check eval that the hook spawns
-- ~0.1s after a compositor-triggered arrange. Clears the pending flag,
-- suppresses scheduling on the NEXT arrange (chain ends after one hop),
-- and re-runs the hook so the v4.9 focus-reveal sees fresh layout_info
-- and fires ~0.1-0.2s after an overview/switcher click instead of waiting
-- ~1s for the next user-driven arrange.
function M.reveal_check()
    recheck_pending = false
    recheck_suppress = true
    trace_hook("recheck: running")
    rearrange()
    return "ok"
end

-- v4.9: wipe the persistent camera. The hook's focus-reveal now writes
-- view_shift on ordinary arranges too, so test harnesses (and anything
-- else reloading a workspace fixture) need a way to start each scenario
-- from camera 0 instead of inheriting the previous scenario's offset.
function M.reset_camera()
    for k in pairs(view_shift) do view_shift[k] = nil end
end

-- v4.5: deterministic keybind-driven ribbon scroll — the PRIMARY writer of
-- view_shift (v4.9 added the gated focus-reveal writer inside the hook).
-- init.lua's focus-direction binds (Super+arrows) call this
-- right after zl.focus_direction(): layout_info's focus field is fresh at
-- that point (focus_direction updates it synchronously — verified live),
-- so the ribbon offset is derived from the TRUE new focus and shifted by
-- the minimum that brings it into the visible area [0, area_w). Mouse-
-- driven focus changes (follow_mouse) never call this, so pointer
-- traversal cannot move the ribbon.
function M.scroll_to_focus()
    -- v5.1: tabs mode — the built-in Scrolling view follows focus
    -- natively, so the strip math below would write a view_shift that
    -- the dormant hook never reads. Still rearrange: no-float
    -- enforcement is focus-triggered and lives in rearrange().
    if M.mode ~= "hook" then
        rearrange()
        return false
    end
    local d = parse()
    if not d then return false end
    -- v5.2: hybrid — no stacks on this workspace → the gated hook stays
    -- nil and native view-following already keeps focus visible; the
    -- strip math below would write a view_shift nothing reads. Still
    -- rearrange so focus-triggered no-float enforcement keeps running.
    if not has_stacks(d) then
        rearrange()
        return false
    end
    local ws = d.ws_id
    if not ws then return false end
    local shift = view_shift[ws] or 0
    local fa = d.focus
    if fa and fa ~= 0 then
        local pos, slotw = strip_positions(tiled_order(d), d.area_w)
        local fx = pos[fa]
        if fx then
            local fw = slotw[fa] or d.area_w
            local committed = fx + shift
            if committed < 0 then
                shift = -fx
            elseif committed + fw > d.area_w then
                shift = d.area_w - fw - fx
            end
        end
    end
    view_shift[ws] = shift
    rearrange()
    return true
end


-- --------------------------------------------------------------------------
-- Consume / eject
-- --------------------------------------------------------------------------
local function osd(msg)
    pcall(zl.exec_command, "otter-osd message '" .. msg .. "'")
end

local function clear_state()
    stack_of = {}
    stack_members = {}
    stack_width = {}
    stack_prev = {}
end

-- hook mode: stack the focused window with its neighbour in direction `dir`
-- ("left" = neighbour to the left, "right" = neighbour to the right)
local function hook_consume(dir)
    local d = parse()
    local fi, fw = find_win(d, d and d.focus)
    if not fw then return false end
    -- Review fix 2026-12-20: reject a focused window that is not a tiled
    -- column (floating or minimized). Without this, pairing a rule-exempt
    -- floater set the TILED partner role="top", so the hook returned that
    -- partner half-height forever: floating windows are never in the live
    -- set, so prune_state could not remove it and the dissolve loop kept
    -- the pair (both roles present) until manual eject. tiled() already
    -- excludes floating/minimized for the neighbour; this closes the same
    -- hole on the focused side.
    if fw.floating or fw.minimized then return false end
    if stack_of[fw.a] then return false end -- already stacked (max 3)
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
    -- v5.3: a neighbour already in a stack is JOINED (appended as the next
    -- member) while the stack has room; a full stack refuses.
    local host = stack_of[best.a]
    if host then
        if #stack_members[host] >= 3 then return false end
        stack_members[host][#stack_members[host] + 1] = fw.a
        stack_of[fw.a] = host
    else
        stack_of[best.a] = best.a
        stack_of[fw.a] = best.a
        stack_members[best.a] = { best.a, fw.a }
    end
    rearrange()
    return true
end

-- hook mode: peel the focused window out of its stack. A 3-stack shrinks
-- to a 50/50 pair; the last peel dissolves whatever remains (v5.3).
local function hook_eject()
    local d = parse()
    local _, fw = find_win(d, d and d.focus)
    if not fw then return false end
    local host = stack_of[fw.a]
    if not host then return false end
    local ms = stack_members[host] or {}
    local alive = {}
    for _, a in ipairs(ms) do
        if a ~= fw.a and stack_of[a] then alive[#alive + 1] = a end
    end
    stack_of[fw.a] = nil
    if #alive >= 2 then
        stack_members[host] = alive
    else
        for _, a in ipairs(alive) do stack_of[a] = nil end
        stack_members[host] = nil
    end
    rearrange()
    -- v5.4: hand the peeled and anchor addresses to M.eject so it can
    -- place the peeled column directly on the requested side.
    return true, fw.a, alive[1]
end

-- v5.4: place the just-peeled column immediately left/right of the anchor
-- (surviving stack member), replacing the old blind move_column fallback.
-- Deterministic: re-read committed geometry each hop and shift one column
-- per hop; a direction that fails to shrink the delta is blacklisted so
-- inverted move_column semantics cannot oscillate the strip.
local function place_adjacent(dir, peeled, anchor)
    local banned = {}
    for _ = 1, 10 do
        local d = parse()
        if not d or d.focus ~= peeled then return end
        local _, pw = find_win(d, peeled)
        local _, aw = find_win(d, anchor)
        if not pw or not aw or not pw.x or not aw.x or not pw.w then return end
        local target
        if dir == "right" then target = aw.x + aw.w else target = aw.x - pw.w end
        if pw.x == target then return end
        local delta = target - pw.x
        local need = (delta > 0) and "right" or "left"
        if banned[need] then
            need = (need == "right") and "left" or "right"
            if banned[need] then return end
        end
        local before = delta
        local okc, moved = pcall(zl.move_column, need)
        local d2 = parse()
        local _, pw2 = d2 and find_win(d2, peeled)
        local _, aw2 = d2 and find_win(d2, anchor)
        local delta2
        if pw2 and aw2 and pw2.x and aw2.x and pw2.w and aw2.w then
            if dir == "right" then delta2 = aw2.x + aw2.w - pw2.x
            else delta2 = aw2.x - pw2.w end
        end
        if not (okc and moved) or (delta2 and math.abs(delta2) >= math.abs(before)) then
            banned[need] = true
        end
    end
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
    return stack_of[fw.a] ~= nil
end

function M.consume(dir)
    if M.mode == "hook" then return hook_consume(dir) end
    return tabs_consume(dir)
end

-- Peel the focused member out of its stack and, if `dir` is given,
-- place it immediately left ("left") or right ("right") of the
-- surviving anchor column. v5.4: deterministic hop-by-hop placement
-- (place_adjacent) replaces the old blind move_column + opposite-side
-- fallback, so Super+[ always ejects left of the survivor and Super+]
-- always right of it.
function M.eject(dir)
    local ok, peeled, anchor
    if M.mode == "hook" then
        ok, peeled, anchor = hook_eject()
        -- v5.4: Super+[ ejects directly left of the survivor, Super+]
        -- directly right — no blind fallback to the opposite side.
        if ok and dir and anchor then place_adjacent(dir, peeled, anchor) end
    else
        ok = tabs_eject()
    end
    return ok
end

-- v5.5: resize the whole stack the focused member belongs to. kind
-- "cycle" advances through PRESETS (Super+R); "max" toggles full output
-- width and back (Super+F). All members follow because the hook renders
-- every member at the stack width. Returns false when the focus is not
-- in a stack, so the binds fall through to the native per-column path.
function M.resize_stack(kind)
    local d = parse()
    if not d then return false end
    local _, fw = find_win(d, d.focus)
    if not fw then return false end
    local host = stack_of[fw.a]
    if not host then return false end
    local _, hw = find_win(d, host)
    local cur = stack_width[host] or (hw and hw.w) or width_cache[host]
        or math.floor(d.area_w / 2)
    if kind == "cycle" then
        local idx = 1
        for i, f in ipairs(PRESETS) do
            if math.floor(d.area_w * f) > cur then idx = i break end
        end
        stack_prev[host] = stack_prev[host] or cur
        stack_width[host] = math.floor(d.area_w * PRESETS[idx])
    elseif kind == "max" then
        if stack_width[host] and stack_width[host] >= d.area_w then
            stack_width[host] = stack_prev[host]
        else
            stack_prev[host] = stack_width[host] or cur
            stack_width[host] = d.area_w
        end
    else
        return false
    end
    rearrange()
    return true
end

function M.toggle_mode()
    M.mode = (M.mode == "hook") and "tabs" or "hook"
    clear_state()
    M.reset_camera() -- v5.1: don't carry a stale hook-mode camera across the toggle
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

-- Super+V entry point (init.lua's Float Window bind): toggles floating AND
-- maintains the manual-float exemption. A window the user floats with this
-- bind is marked so the no-float enforcement leaves it alone; toggling it
-- back into a column clears the mark. Marks are keyed by layout address and
-- live for the config run (a reload forgets them — re-float to re-exempt).
function M.toggle_floating_marked()
    local d = parse()
    local fw
    if d and d.focus and d.focus ~= 0 then
        local _, w = find_win(d, d.focus)
        fw = w
    end
    local was_floating = fw and fw.floating or false
    local res = zl.toggle_floating()
    if d and d.focus and d.focus ~= 0 then
        if was_floating then
            user_float_marks[d.focus] = nil  -- tiled manually -> un-exempt
        else
            user_float_marks[d.focus] = true -- floated manually -> exempt
        end
        enforce_guard = nil -- manual action: fresh slate for enforcement
    end
    return res
end

-- Diagnostic: stack-table consistency + committed-geometry consistency.
-- Reports "OK" or the first inconsistencies found.
function M.debug()
    local problems = {}
    local n_stacks = 0
    for host, ms in pairs(stack_members) do
        if #ms < 2 or #ms > 3 then
            problems[#problems + 1] = "bad size " .. #ms .. " at " .. host
        end
        for _, a in ipairs(ms) do
            if stack_of[a] ~= host then
                problems[#problems + 1] = "member " .. a .. " mis-linked to " .. host
            end
        end
        if stack_of[host] ~= host then
            problems[#problems + 1] = "host " .. host .. " not a member"
        end
        n_stacks = n_stacks + 1
    end
    for a in pairs(stack_of) do
        if not stack_members[stack_of[a]] then
            problems[#problems + 1] = "orphan member " .. a
        end
    end
    -- committed geometry: stack members must share x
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
        for host, ms in pairs(stack_members) do
            for i = 2, #ms do
                local a, b = ms[1], ms[i]
                if gx[a] and gx[b] and gx[a] ~= gx[b] then
                    problems[#problems + 1] =
                        "stack x mismatch " .. a .. "=" .. gx[a] .. " vs " .. b .. "=" .. gx[b]
                end
            end
        end
    end
    return (#problems == 0) and ("OK (" .. n_stacks .. " stacks)")
        or ("PROBLEMS: " .. table.concat(problems, "; "))
end

-- Diagnostic/testing handles (zoolanderctl eval)
M.hook = hook
M.rearrange = rearrange
M.parse = parse
M.find_win = find_win
M.view_shift = view_shift -- live ribbon-offset table (ws_id -> shift)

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

-- Dump stack state (host -> ordered members)
function M.state()
    local t = {}
    for host, ms in pairs(stack_members) do
        local parts = {}
        for i, a in ipairs(ms) do parts[i] = tostring(a) end
        t[#t + 1] = "stack " .. host .. "=[" .. table.concat(parts, ",") .. "]"
    end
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