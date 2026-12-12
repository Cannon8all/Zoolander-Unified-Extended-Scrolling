#!/usr/bin/env python3
"""Headless tests for the Zoolander column-split prototype (v4.3/4.4 semantics).

Runs the real Lua modules against a stubbed `zl` table (needs: pip install lupa)
and verifies:
  1. Both modules load without Lua errors.
  2. split_columns.lua (v4.1): the layout hook places the x of EVERY tiled
     window itself, as a contiguous strip in index order where a paired
     window shares its partner's slot (50/50 heights). No gaps, no overlaps
     by construction. Directional consume pairs with the NEAREST neighbour in
     the pressed key's direction (v4.1 ternary-bug regression). Eject always
     acts (opposite-direction fallback). Diagnostics stay consistent.
  3. tab_groups.lua: registers the expected binds (Super+[ = 91, Super+] = 93).

v3 semantics (host returns nil x; consumed derives x from the host) are gone:
v4 returns explicit strip x for every window. Expectations below follow the
contiguous-strip model with the v4.3 MIRROR: the compositor's hook index order
puts index 0 at the RIGHTMOST column, so hook-output x values are DESCENDING
in index order (with 5 columns of width 640: 2560, 1920, 1280, 640, 0), plus
the v4.3 FOLLOW-FOCUS shift when the focused window's slot lies outside the
visible area.

Run:  python3 test_harness.py
"""

import sys
from pathlib import Path

try:
    from lupa import LuaRuntime
except ImportError:
    sys.exit("lupa is required: pip3 install --user --break-system-packages lupa")

HERE = Path(__file__).parent

STUB = """
zl = {}
-- auto-stub any zl.* function not explicitly defined above
setmetatable(zl, {__index = function(t, k) local f = function() end; rawset(t, k, f); return f end})

zl.MOD_LOGO = 1
zl.MOD_SHIFT = 2
zl.MOD_CTRL = 4
zl.MOD_ALT = 8
zl.KEY_LEFT, zl.KEY_RIGHT, zl.KEY_UP, zl.KEY_DOWN = 100, 101, 102, 103
_binds = {}
_events = {}
_layout_fn = nil
_layout_name = nil
_layout_actions = {}
_set_layout_fn_calls = 0
_exec_commands = {}
_moved_columns = {}
_tab_bar = nil

-- Synthetic workspace model: committed geometry + focus address, exactly the
-- fields split_columns.lua reads out of zl.layout_info().
_model = { area = {0, 0, 1920, 1080}, focus = 0, wins = {}, ws = 1 }

-- v4.2: switch the synthetic model to another workspace (id + window set).
function switch_workspace(wsid, wins_lua, focus)
    _model.ws = wsid
    _model.wins = wins_lua
    _model.focus = focus or 0
end

function zl.bind(mods, key, cb, opts)
    _binds[#_binds + 1] = { mods = mods, key = key, cb = cb }
    return #_binds
end
function zl.on(name, cb)
    _events[name] = (_events[name] or 0) + 1
end
function zl.set_layout(a, ...)
    if type(a) == "function" then
        _layout_fn = a
        _set_layout_fn_calls = _set_layout_fn_calls + 1
    else
        _layout_name = a
    end
end
function zl.set_scrolling(o) end
_output_rules = {}
function zl.output_rule(rule) _output_rules[#_output_rules + 1] = rule end
function zl.set_tab_bar(v) _tab_bar = v end
function zl.layout(action, a, b)
    _layout_actions[#_layout_actions + 1] = action
    return "done"
end
function zl.exec_command(cmd) _exec_commands[#_exec_commands + 1] = cmd end
-- move_column returns false by default: simulates the counter-intuitive edge
-- semantics observed live, forcing the eject opposite-direction fallback path.
function zl.move_column(dir)
    _moved_columns[#_moved_columns + 1] = dir
    return false
end

-- No-float enforcement test hooks. toggle_floating records every call and
-- (unless _model.toggle_pending simulates an async landing) flips the
-- focused window's floating state in the model, like the real compositor.
-- get_windows returns the _model.ext_windows table Python populates (the
-- app_id/title source the enforcement's title-join reads).
_toggle_calls = 0
function zl.toggle_floating()
    _toggle_calls = _toggle_calls + 1
    if _model.toggle_pending then return true end
    for _, w in ipairs(_model.wins) do
        if w.a == _model.focus then
            w.floating = not w.floating
            return true
        end
    end
    return false
end
function zl.get_windows() return _model.ext_windows or {} end
function land_toggle()
    for _, w in ipairs(_model.wins) do
        if w.a == _model.focus then w.floating = false end
    end
end

-- Simulates the compositor committing the layout hook's geometry back into
-- the model (the real compositor does this every arrange), so diagnostics
-- like M.debug() see consistent committed geometry.
function commit_geom()
    local fn = _layout_fn
    if not fn then return end
    local n = #_model.wins
    for i = 0, n - 1 do
        local x, y, w, h = fn(i, n, _model.area[3], _model.area[4])
        if x ~= nil then _model.wins[i + 1].x = x end
        if y ~= nil then _model.wins[i + 1].y = y end
        if w ~= nil then _model.wins[i + 1].w = w end
        if h ~= nil then _model.wins[i + 1].h = h end
    end
end

function zl.layout_info()
    local parts = {}
    for i = 1, #_model.wins do
        local w = _model.wins[i]
        local s = '{"a":' .. w.a
            .. ',"geom":[' .. (w.x or 0) .. ',' .. (w.y or 0) .. ','
            .. w.w .. ',' .. w.h .. ']'
        if w.title then s = s .. ',"title":"' .. tostring(w.title) .. '"' end
        if w.floating then s = s .. ',"floating":true' end
        if w.minimized then s = s .. ',"minimized":true' end
        if w.hidden then s = s .. ',"hidden":true' end
        if w.tab_group then s = s .. ',"tab":{"group":' .. w.tab_group .. '}' end
        parts[#parts + 1] = s .. '}'
    end
    return '{"area":[' .. _model.area[1] .. ',' .. _model.area[2] .. ','
        .. _model.area[3] .. ',' .. _model.area[4]
        .. '],"focus":' .. _model.focus
        .. ',"workspace":' .. _model.ws
        .. ',"windows":[' .. table.concat(parts, ',') .. ']}'
end
"""


def new_runtime() -> LuaRuntime:
    rt = LuaRuntime(unpack_returned_tuples=True)
    rt.execute(STUB)
    return rt


def load(rt: LuaRuntime, name: str):
    src = (HERE / name).read_text(encoding="utf-8")
    return rt.execute(src)


def set_workspace(rt: LuaRuntime, widths: list[int], focus: int = 0, wsid: int = 1):
    """Model a tiled strip of len(widths) columns: window i+1 (address i+1)
    at the built-in cumulative x of its width, full height 1080, focused
    window = address `focus` (0 = none), on workspace id `wsid`. Addresses
    are offset by wsid*100 so different workspaces use distinct address
    ranges (like the real compositor, where every window has a unique id)."""
    # v4.9: start every scenario from camera 0. The hook's focus-reveal
    # now writes view_shift on ordinary arranges (when focus lands fully
    # off-screen), so without this reset a scenario would inherit the
    # previous scenario's ribbon offset through the shared wsid.
    rt.execute(
        "if _G.zl_split and _G.zl_split.reset_camera then "
        "_G.zl_split.reset_camera() end"
    )
    parts = []
    x = 0
    base = wsid * 100
    for i, w in enumerate(widths, start=1):
        parts.append(
            "{a=%d,x=%d,y=0,w=%d,h=1080,floating=false,minimized=false,hidden=false}"
            % (base + i, x, w)
        )
        x += w
    focus_addr = (base + focus) if focus else 0
    rt.execute(
        "switch_workspace(%d, {%s}, %d)" % (wsid, ",".join(parts), focus_addr)
    )


def bind_by_key(rt: LuaRuntime, key: int):
    """Return the Python-callable callback bound to the given key byte."""
    found = rt.execute(
        "for _, b in ipairs(_binds) do if b.key == %d then return b.cb end end"
        " return nil" % key
    )
    if found is None:
        raise AssertionError(f"no bind registered for key byte {key}")
    return found


def call_hook(rt: LuaRuntime, index: int, count: int, w: int, h: int):
    """Call the registered layout function; return (x, y, w, h) padded with None."""
    fn = rt.execute("return _layout_fn")
    assert fn is not None, "no layout function was registered"
    result = fn(index, count, w, h)
    if result is None:
        return (None, None, None, None)
    tup = tuple(result)
    return tup + (None,) * (4 - len(tup))


def strip(widths: list[int]):
    """Expected v4 hook output for an UNPAIRED strip: explicit cumulative x,
    y/width/height left to the built-in layout (None)."""
    out = []
    x = 0
    for w in widths:
        out.append((x, None, None, None))
        x += w
    return out


def check(label: str, got, want):
    ok = got == want
    print(f"  {'PASS' if ok else 'FAIL'}  {label}: got {got}" + ("" if ok else f", want {want}"))
    return ok


def main() -> int:
    failures = 0
    H = 1080
    half = H // 2  # 540

    print("== split_columns.lua (hook mode, v4.1 contiguous strip) ==")
    rt = new_runtime()
    load(rt, "split_columns.lua")

    # Binds registered for '[' (91), ']' (93) and Super+Alt+` (96)?
    for key, name in ((91, "Super+["), (93, "Super+]"), (96, "Super+Alt+`")):
        try:
            bind_by_key(rt, key)
            failures += not check(f"bind registered for {name}", True, True)
        except AssertionError as e:
            failures += not check(f"bind registered for {name}", str(e), "registered")

    consume = bind_by_key(rt, 91)  # Super+[ : consume-left OR eject (when paired)
    eject = bind_by_key(rt, 93)    # Super+] : consume-right OR eject (when paired)
    split = rt.execute("return _G.zl_split")  # direct API for geometry tests

    W5 = [640] * 5
    # v4.3 MIRROR: hook index 0 is the RIGHTMOST column, so hook-output x
    # values descend in index order. baseline (no focus -> no follow shift):
    base = list(reversed(strip(W5)))  # 2560, 1920, 1280, 640, 0

    # 1. Baseline strip: every window gets an explicit contiguous x, no holes
    set_workspace(rt, W5, focus=0)
    got = [call_hook(rt, i, 5, 1920, H) for i in range(5)]
    failures += not check("baseline: contiguous strip, explicit x", got, base)

    # 2. Consume left with focus on window 2 -> windows 1+2 share ONE slot
    #    (x=0) at 50/50 heights; the remaining columns shift one slot left
    #    (strip stays contiguous: 0,0-pair,640,1280,1920).
    set_workspace(rt, W5, focus=2)
    ok = bool(split.consume("left"))
    got = [call_hook(rt, i, 5, 1920, H) for i in range(5)]
    # Mirror: pair slot sits at x=1280 (focus on window 2 lands its slot at
    # 1920, off-screen -> FOLLOW-FOCUS shift -640 pulls the whole strip left).
    want = [
        (1280, 0, None, half),      # pair A host  (window 1, top half)
        (1280, half, 640, half),    # pair A consumed (window 2, host width)
        (640, None, None, None),
        (0, None, None, None),
        (-640, None, None, None),
    ]
    failures += not check("consume left returned true", ok, True)
    failures += not check("consume left: pair shares one slot, strip contiguous", got, want)

    # 3. Consume again on the same window -> refused (max 2 per stack)
    ok = bool(split.consume("left"))
    got = [call_hook(rt, i, 5, 1920, H) for i in range(5)]
    failures += not check("consume twice refused", ok, False)
    failures += not check("consume twice: still one pair", got, want)

    # 4. Consume left with focus on the leftmost window -> refused (edge)
    set_workspace(rt, W5, focus=1)
    ok = bool(split.consume("left"))
    got = [call_hook(rt, i, 5, 1920, H) for i in range(5)]
    failures += not check("consume leftmost refused", ok, False)
    failures += not check("consume leftmost: geometry unchanged", got, want)

    # 5. Consume RIGHT with focus on window 3 pairs with window 4 (nearest
    #    RIGHT neighbour) — v4.1 directional-bug regression. Two pairs side
    #    by side must stay contiguous: strip x = 0-pair,640-pair,1280.
    set_workspace(rt, W5, focus=3)
    ok = bool(split.consume("right"))
    got = [call_hook(rt, i, 5, 1920, H) for i in range(5)]
    # Mirror: pair A at 1280, pair B at 640, window 5 at 0. Focus (window 3,
    # pair B) slot at 640 is inside the visible area -> no follow shift.
    want5 = [
        (1280, 0, None, half),        # pair A host
        (1280, half, 640, half),      # pair A consumed
        (640, half, 640, half),        # pair B consumed (window 3)
        (640, 0, None, half),          # pair B host  (window 4)
        (0, None, None, None),          # untouched window 5
    ]
    failures += not check("consume right returned true", ok, True)
    failures += not check("consume right pairs with right neighbour; no gap", got, want5)

    # 6. Edge: consume right from the rightmost window -> refused
    set_workspace(rt, W5, focus=5)
    ok = bool(split.consume("right"))
    got = [call_hook(rt, i, 5, 1920, H) for i in range(5)]
    failures += not check("consume rightmost refused", ok, False)
    failures += not check("consume rightmost: geometry unchanged", got, want5)

    # 7. Bindings' dual semantics: with focus on a paired window, the binds
    #    EJECT instead of consuming. Super+] on pair B (window 4, the top)
    #    dissolves pair B; pair A stays.
    set_workspace(rt, W5, focus=4)
    ok = bool(eject())
    got = [call_hook(rt, i, 5, 1920, H) for i in range(5)]
    # Mirror: pair A at 1920 (top half window 1), then 1280, 640, 0.
    want7 = [
        (1920, 0, None, half),      # pair A host
        (1920, half, 640, half),    # pair A consumed
        (1280, None, None, None),
        (640, None, None, None),
        (0, None, None, None),
    ]
    failures += not check("eject bind returned true", ok, True)
    failures += not check("eject(top of pair B): pair dissolved, contiguous", got, want7)

    # 8. Super+[ on pair A (window 1) -> everything unpaired = baseline.
    # Focus lands on the mirror-rightmost slot (x=2560, off-screen) ->
    # FOLLOW-FOCUS shift -1280.
    set_workspace(rt, W5, focus=1)
    ok = bool(consume())
    got = [call_hook(rt, i, 5, 1920, H) for i in range(5)]
    base8 = [
        (x - 1280 if x is not None else x, y, w, h) for x, y, w, h in base
    ]
    failures += not check("eject(pair A) via Super+[ bind", ok, True)
    failures += not check("eject(pair A): back to baseline strip", got, base8)

    # 9. Bindings consume when the focused window is unpaired (round trip)
    set_workspace(rt, W5, focus=3)
    ok = bool(consume())  # '[' with unpaired focus -> consume left, pair (2,3)
    got = [call_hook(rt, i, 5, 1920, H) for i in range(5)]
    failures += not check("bind consumes when unpaired", ok, True)
    ok = bool(eject())    # ']' with paired focus -> eject
    got = [call_hook(rt, i, 5, 1920, H) for i in range(5)]
    failures += not check("bind ejects when paired", ok, True)
    failures += not check("bind round trip: back to baseline", got, base)

    # 10. Asymmetric widths: consumed window takes the HOST's width, strip stays
    #     contiguous. Widths 640,1280,640,640,640; consume left from window 3
    #     -> pair (2 host, 3 consumed): strip x = 0,640,640,1920,2560 and
    #     the consumed window's width = host's 1280.
    set_workspace(rt, [640, 1280, 640, 640, 640], focus=3)
    split.consume("left")
    got = [call_hook(rt, i, 5, 1920, H) for i in range(5)]
    # Mirror: pair (w2 host 1280 wide, w3 consumed) at 640 after the
    # FOLLOW-FOCUS shift -640 (focus w3 slot at 1280 -> right edge off-screen).
    want10 = [
        (1920, None, None, None),
        (640, 0, None, half),
        (640, half, 1280, half),  # consumed width == host width
        (0, None, None, None),
        (-640, None, None, None),
    ]
    failures += not check("asymmetric widths: consumed width = host width", got, want10)

    # 10b. v4.9 FOCUS-REVEAL (fresh runtime: pairing state from the tests
    #     above must not leak in). Focus landing FULLY off-screen
    #     (mirror-rightmost slot x=2560 in a 1920-wide area) must be
    #     revealed on the very arrange — this is what overview/switcher
    #     clicks on off-screen columns need (they focus the window but
    #     never run a keybind heal). And focus on an on-screen column must
    #     NOT move the camera: that is the oscillation guard, since pointer
    #     traversal can only focus on-screen windows.
    rt_r = new_runtime()
    load(rt_r, "split_columns.lua")
    set_workspace(rt_r, [640] * 5, focus=1)
    got = [call_hook(rt_r, i, 5, 1920, H) for i in range(5)]
    want_reveal = [
        (x - 1280 if x is not None else x, y, w, h) for x, y, w, h in base
    ]
    failures += not check("focus-reveal: off-screen focus reveals this arrange", got, want_reveal)
    set_workspace(rt_r, [640] * 5, focus=3)
    got = [call_hook(rt_r, i, 5, 1920, H) for i in range(5)]
    failures += not check("focus-reveal: on-screen focus leaves camera at 0", got, base)

    # 11. Diagnostics stay consistent (commit hook geometry to the model
    #     first, like the real compositor does, so the committed-geometry
    #     check in M.debug() sees pairs sharing x)
    rt.execute("commit_geom()")
    dbg = str(split.debug())
    failures += not check("M.debug() reports OK", dbg.startswith("OK"), True)
    rt.execute("_model.focus = 103")  # window 3 (addr 103) is the consumed half of pair (102,103)
    failures += not check("M.paired() true for stacked window", bool(split.paired()), True)
    state = str(split.state())
    failures += not check("M.state() non-empty while paired", "role" in state, True)

    # 12. Eject attempts a column move (with the stubbed false return, the
    #     opposite-direction fallback must also fire)
    moved = list(rt.execute("return _moved_columns"))
    failures += not check("eject tried move_column + fallback", len(moved) >= 2, True)

    # 13. Arrange trigger: each consume/eject re-called zl.set_layout(hook)
    calls = rt.execute("return _set_layout_fn_calls")
    failures += not check("arrange trigger fired (set_layout(hook) >= 6)", calls >= 6, True)

    print("== split_columns.lua (v4.2 cross-workspace isolation) ==")
    rt4 = new_runtime()
    load(rt4, "split_columns.lua")
    split4 = rt4.execute("return _G.zl_split")

    # X1. Pair two windows on workspace 1.
    set_workspace(rt4, W5, focus=2, wsid=1)
    ok = bool(split4.consume("left"))
    state = split4.state()
    failures += not check("x-ws: consume on ws1 pairs", ok, True)
    failures += not check("x-ws: ws1 pair in state", ("role 101=top" in state and "role 102=bottom" in state), True)

    # X2. Switch to workspace 2 (distinct address range) and pair there.
    #     The ws1 pair MUST survive (v4.1 wiped it: prune_state used the
    #     focused workspace's window list as the global liveness set).
    set_workspace(rt4, [640, 640, 640], focus=1, wsid=2)
    ok = bool(split4.consume("right"))
    state = split4.state()
    failures += not check("x-ws: consume on ws2 pairs", ok, True)
    failures += not check("x-ws: ws2 pair in state", ("role 202=top" in state and "role 201=bottom" in state), True)
    failures += not check("x-ws: ws1 pair SURVIVES ws2 activity", ("role 101=top" in state and "role 102=bottom" in state), True)

    # X3. Count guard: an arrange whose count differs from the focused
    #     workspace's tiled count belongs to another workspace -> nil.
    got = call_hook(rt4, 0, 99, 1920, H)
    failures += not check("x-ws: count guard returns nil for foreign arrange", got, (None, None, None, None))
    got = call_hook(rt4, 0, 3, 1920, H)
    failures += not check("x-ws: matching count passes guard (strip x)", got[0], 640)

    # X4. Switch back to ws1: its pair geometry is still applied.
    set_workspace(rt4, W5, focus=2, wsid=1)
    got = call_hook(rt4, 0, 5, 1920, H)
    # Mirror + FOLLOW-FOCUS: pair slot lands at 1280 (focus off-screen shifted -640).
    failures += not check("x-ws: ws1 pair geometry intact after round trip", got, (1280, 0, None, half))
    state = split4.state()
    failures += not check("x-ws: both pairs still in state", (("role 101=top" in state) and ("role 201=bottom" in state)), True)

    # X5. Closing the partner of a ws2 pair and ejecting cleans ws2's
    #     entries but never ws1's.
    set_workspace(rt4, [640, 640, 640], focus=2, wsid=2)
    rt4.execute("_model.wins = { _model.wins[1], _model.wins[3] }; _model.focus = 201")
    ok = bool(split4.eject("right"))
    state = split4.state()
    failures += not check("x-ws: eject on ws2 works", ok, True)
    failures += not check("x-ws: ws2 entries cleaned after close+eject", (("201" not in state) and ("202" not in state)), True)
    failures += not check("x-ws: ws1 entries untouched by ws2 close+eject", (("role 101=top" in state) and ("role 102=bottom" in state)), True)

    # X6. ws_live diagnostic reports per-workspace liveness.
    live = split4.ws_live()
    failures += not check("x-ws: ws_live reports ws1", ("ws1:" in live), True)

    # X7. Dangling-pair dissolve (v4.2b): if one half of a pair leaves the
    #     focused workspace (move_window_workspace), the surviving half must
    #     be dissolved too — not left stuck with role="top" (half height).
    set_workspace(rt4, [640, 640, 640], focus=2, wsid=3)
    ok = bool(split4.consume("left"))
    state = split4.state()
    failures += not check("x-ws: ws3 pair formed", ok and ("role 301=top" in state), True)
    rt4.execute("_model.wins = { _model.wins[3] }; _model.focus = 303")  # 302 leaves ws3
    split4.rearrange()
    state = split4.state()
    failures += not check("x-ws: surviving half dissolved after partner left", (("301" not in state) and ("302" not in state)), True)

    print("== split_columns.lua (no-float enforcement) ==")
    rt6 = new_runtime()
    load(rt6, "split_columns.lua")
    split6 = rt6.execute("return _G.zl_split")
    rt6.execute('_G.zl_float_exempt = { apps = {"^(gamescope)$"}, titles = {"^(Sharing)$"} }')

    def stray_setup(rt, stray_w, stray_title, ext):
        """One tiled window (a=901, x=0 w=960) + one focused floating stray
        (a=902) at the given width/title; ext = Lua literal for ext_windows."""
        set_workspace(rt, [960], focus=0, wsid=9)
        rt.execute(
            '_model.wins[#_model.wins+1] = {a=902,x=960,y=0,w=' + str(stray_w) +
            ',h=1080,floating=true,minimized=false,hidden=false,title="' + stray_title +
            '"}; _model.focus = 902; _model.ext_windows = ' + ext +
            '; _model.toggle_pending = false; _toggle_calls = 0'
        )

    # E1. A stray floater (focused, partial size, non-exempt title) is tiled
    #     on the next arrange, exactly once; the rest of the burst is blocked.
    stray_setup(rt6, 480, "Stray",
                '{ {app_id="firefox", title="Stray", floating=true, mapped=true} }')
    call_hook(rt6, 0, 1, 1920, H)  # count=1 == focused_tiles=1 (901 tiled)
    failures += not check("E1: stray toggled once", rt6.execute("return _toggle_calls"), 1)
    failures += not check("E1: stray now tiled", rt6.execute("return _model.wins[2].floating"), False)
    call_hook(rt6, 0, 2, 1920, H)  # second index of the same arrange burst
    failures += not check("E1: no double-toggle in burst", rt6.execute("return _toggle_calls"), 1)

    # E2. Async landing: the toggle is recorded but the state has not
    #     committed yet -> the guard must prevent a second toggle.
    stray_setup(rt6, 480, "Stray", '{}')
    rt6.execute("_model.toggle_pending = true")
    call_hook(rt6, 0, 1, 1920, H)
    call_hook(rt6, 1, 1, 1920, H)  # burst, stray still reads floating
    failures += not check("E2: guard blocks 2nd toggle while pending", rt6.execute("return _toggle_calls"), 1)
    rt6.execute("_model.toggle_pending = false; land_toggle()")
    call_hook(rt6, 0, 2, 1920, H)
    failures += not check("E2: no toggle after landing", rt6.execute("return _toggle_calls"), 1)

    # E3. Rule-exempt app (gamescope via the title->app_id join) stays floating.
    stray_setup(rt6, 480, "Game",
                '{ {app_id="gamescope", title="Game", floating=true, mapped=true} }')
    call_hook(rt6, 0, 1, 1920, H)
    failures += not check("E3: exempt app not toggled", rt6.execute("return _toggle_calls"), 0)
    failures += not check("E3: exempt still floating", rt6.execute("return _model.wins[2].floating"), True)

    # E4. Title-rule exemption ("Sharing") stays floating.
    stray_setup(rt6, 480, "Sharing", '{}')
    call_hook(rt6, 0, 1, 1920, H)
    failures += not check("E4: title-rule exempt not toggled", rt6.execute("return _toggle_calls"), 0)

    # E5. Maximized/fullscreen (geometry covers the monitor) is exempt.
    stray_setup(rt6, 1920, "MaxWin", '{}')
    rt6.execute('_model.wins[2].x = 0')  # now covers [0,0,1920,1080]
    call_hook(rt6, 0, 1, 1920, H)
    failures += not check("E5: maximized not toggled", rt6.execute("return _toggle_calls"), 0)

    # E6. Super+V marked float stays floating; unmarks when tiled manually.
    set_workspace(rt6, [960], focus=1, wsid=9)  # a=901 tiled, focused
    rt6.execute("_model.ext_windows = {}; _toggle_calls = 0")
    split6.toggle_floating_marked()  # float + mark (stub flips synchronously)
    failures += not check("E6: manual float done", rt6.execute("return _model.wins[1].floating"), True)
    before = rt6.execute("return _toggle_calls")  # 1 (the manual toggle)
    call_hook(rt6, 0, 0, 1920, H)  # arrange; focused window is a marked floater
    failures += not check("E6: marked floater not auto-tiled", rt6.execute("return _toggle_calls"), before)
    split6.toggle_floating_marked()  # manual tile + unmark
    failures += not check("E6: manual tile done", rt6.execute("return _model.wins[1].floating"), False)

    # E7. Enforcement is OFF when init.lua has not published the exemption
    #     list (standalone/test loads): a stray stays floating.
    rt7 = new_runtime()
    load(rt7, "split_columns.lua")  # no _G.zl_float_exempt published
    stray_setup(rt7, 480, "Stray", '{}')
    call_hook(rt7, 0, 1, 1920, H)
    failures += not check("E7: no enforcement without exemption list", rt7.execute("return _toggle_calls"), 0)

    # E8. count=0 hole: a workspace whose only window floats has zero tiled
    #     windows, so the compositor never invokes the layout hook and hook
    #     enforcement can't reach it. The rearrange() path (keybind /
    #     config-reload) must still heal the focused stray.
    set_workspace(rt6, [], focus=0, wsid=8)  # no tiled windows at all
    rt6.execute(
        '_model.wins[#_model.wins+1] = {a=801,x=960,y=0,w=480,h=1080,'
        'floating=true,minimized=false,hidden=false,title="Stray"}; '
        '_model.focus = 801; _model.ext_windows = {}; '
        '_model.toggle_pending = false; _toggle_calls = 0'
    )
    split6.rearrange()
    failures += not check("E8: rearrange heals 0-tile stray", rt6.execute("return _toggle_calls"), 1)
    failures += not check("E8: stray tiled by rearrange", rt6.execute("return _model.wins[1].floating"), False)

    print("== tab_groups.lua (tabs mode) ==")
    rt2 = new_runtime()
    load(rt2, "tab_groups.lua")
    n_binds = rt2.execute("return #_binds")
    failures += not check("bind count (4 expected)", n_binds, 4)
    for key, name in ((91, "Super+["), (93, "Super+]")):
        try:
            bind_by_key(rt2, key)
            failures += not check(f"bind registered for {name}", True, True)
        except AssertionError as e:
            failures += not check(f"bind registered for {name}", str(e), "registered")
    tab_bar = rt2.execute("return _tab_bar")
    failures += not check("tab bar enabled by module", tab_bar, True)

    print("== init.lua (mode toggle) ==")
    for mode in ("hook", "tabs"):
        rt3 = new_runtime()
        src = (HERE / "init.lua").read_text(encoding="utf-8")
        src = src.replace('local SPLIT_MODE = "hook"', f'local SPLIT_MODE = "{mode}"')
        # stub require() so the mode branch loads the right module
        def make_require(name):
            def _require(mod):
                path = HERE / f"{mod}.lua"
                if path.exists():
                    # load the real module and return its exported table
                    return rt3.execute(path.read_text(encoding="utf-8"))
                # tolerate modules not vendored in the prototype:
                # return a Lua table whose __index auto-stubs any call
                return rt3.eval(
                    "setmetatable({}, {__index=function(t,k)"
                    " local f=function() end; rawset(t,k,f); return f end})"
                )
            return _require
        rt3.globals()["_G_require"] = make_require(mode)
        rt3.execute("function require(mod) return _G_require(mod) end")
        try:
            rt3.execute(src)
            fn = rt3.execute("return _layout_fn")
            binds = rt3.execute("return #_binds")
            ok = True
            if mode == "hook":
                ok = fn is not None
            else:
                ok = binds >= 2
            failures += not check(f'init.lua SPLIT_MODE="{mode}" loads', ok, True)
        except Exception as e:  # noqa: BLE001
            failures += not check(f'init.lua SPLIT_MODE="{mode}" loads', repr(e), "no error")

    print()
    if failures:
        print(f"{failures} check(s) FAILED")
        return 1
    print("All checks passed.")
    return 0


if __name__ == "__main__":
    sys.exit(main())