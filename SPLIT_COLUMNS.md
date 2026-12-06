# Zoolander custom column-split — Super+[ consume / Super+] eject (v4.7)

A custom layout feature for the Zoolander Wayland compositor that splits a column
in the built-in Scrolling layout so **2 windows share one column at 50/50 height**,
plus a native tab-group mode. Implemented in a single module: `split_columns.lua`.

## Status: working — v4.7 (verified live on DP-1, 2026-12-06)

Installed in `~/.config/zoolander/split_columns.lua` (this directory is the source of
truth — keep them identical with `diff`). The last line of `~/.config/zoolander/init.lua`
is `require("split_columns")`; **it must stay last** so this module's `config_reloaded`
handlers are registered after the ones in `init.lua` / `split_workspaces.lua` that call
`zl.set_layout("scrolling", ...)` — handler registration order decides who wins.

Run the headless suite after any change: `python3 test_harness.py` (needs `lupa`).
It drives the real Lua modules against a stubbed `zl` table and checks the
contiguous-strip geometry model end to end (48 checks).

## Keys

| Key | Action |
| - | - |
| **Super+[** | Directional **left**: unpaired → consume into the nearest left neighbour (50/50 vertical split). Paired → expel: the expelled window moves one column **left**, focus follows. |
| **Super+]** | Directional **right**: unpaired → consume into the nearest right neighbour (50/50 vertical split). Paired → expel: the expelled window moves one column **right**, focus follows. |
| **Super+Alt+\`** | Toggle between `hook` mode (true 50/50 geometry) and `tabs` mode (native hidden tab groups). |

**Principle: a consume+expel cycle with the same key swaps the column order.**
With two columns A B: Super+] consumes A into B, Super+] expels A → final order **B A**.
Same with Super+[ for B into A → **B A**. The expelled window always ends up on the
other side of where it started. Max 2 windows per stack is enforced (a 3rd consume is
refused). Consume only considers **tiled** windows — floating windows are never merged.

## The two modes

### `hook` mode (default) — true visible 50/50 split
The module installs a custom layout **function** via `zl.set_layout(hook)`. The hook is
called per tiled window; for paired windows it returns split geometry. Native Scrolling
features (strips, view scrolling, width presets / Super+F) keep working around the split.

**No gaps and no overlaps by construction (v4).** The hook places the x of **every**
tiled window itself: a contiguous strip in index order where a paired window shares its
partner's slot, so a stack occupies exactly ONE slot of the strip. The built-in Scrolling
layout still reserves one slot per window, but those reserved x positions are never used —
v3 left the consumed window's reserved slot empty, which showed up as a "big gap" when
spawning a column next to a split column. v4 computes each window's x as the cumulative
width of the slots before it, so the strip has no holes and no overlaps by construction.

Details that make this work:

- **Column widths stay BUILT-IN** (the hook returns `nil` width for unpaired windows),
  so `width_presets` and Super+F keep working.
- **Cumulative x needs the per-column widths**, which the hook reads from a *width cache*
  fed by every `zl.layout_info()` parse (including the ones the hook itself makes during
  arrange). Width changes (Super+F) therefore lag one arrange pass; the Super+F handler
  in `init.lua` calls a correction `rearrange()` right after cycling so the strip
  re-derives with the new width immediately (verified live: 640/1280/2560 cycling stays
  contiguous).

Why a hook is needed at all: the built-in Scrolling layout gives no way to stack two
windows vertically in one column, and native tab groups *hide* back tabs (only the front
tab is drawn), so groups can never show a 50/50 split.

### `tabs` mode — native group_join / group_remove
Uses documented compositor actions only (`group_join("left")` / `group_remove`).
Grouped windows become hidden tabs, front one at full height. Max 2 per group enforced.
Zero reliance on undocumented behavior, but not the 50/50 geometry.

## Design notes (verified live, not assumed)

- **Pairing state is keyed by window address**, not strip index. Addresses come from
  `zl.layout_info()` (a JSON **string** — the module pattern-matches it); they are stable
  across index shifts, so pairing survives windows moving between columns. State tables:
  `role_of` ("top" = host column, "bottom" = consumed), `partner_of`. A `prune_state()`
  pass in `rearrange()` drops entries whose windows are gone.
- The hook may safely call `zl.layout_info()` during arrange; this is how it maps its
  per-window index to an address before applying geometry.
- `zl.set_layout` with a *name* replaces the custom function — any handler calling
  `zl.set_layout("scrolling", ...)` after this module would wipe the hook. That is why
  the `require` must be the last line of `init.lua`.
- Re-calling `zl.set_layout(hook)` is a clean arrange trigger; `zl.layout("center")` is
  not available and errors.
- Per-workspace `set_workspace_layout(name, "scrolling", ...)` pinning does **not** block
  the global hook.
- **Directional consume must use explicit if/else** (v4.1 fix): the idiomatic Lua
  `(dir == "right") and (w.x > fw.x) or (w.x < fw.x)` form is broken for this use —
  when the `and` term is false, Lua falls through to the `or` term, so consume("right")
  treated left-side windows as candidates and paired with the leftmost window.
- **`zl.move_column` edge semantics are counter-intuitive**: called immediately after the
  eject rearrange it can return false for one direction while accepting the other
  ("right" failed while the focused column was first in the built-in order). `M.eject`
  therefore falls back to the opposite direction, so a consume+expel cycle with one key
  always reverses the column order (A B → B A), matching the intended mechanic.
- **Diagnostics** exposed for `zoolanderctl eval` testing via `_G.zl_split`:
  `.debug()` (pairing-table + committed-geometry consistency, returned OK across 50+
  live samples), `.state()` (role/partner dump), `.cache()` (width cache),
  `.strip_now()` (computed strip x per window), plus `.consume()`, `.eject()`,
  `.toggle_mode()`, `.mode`, `.paired()`.

## v4.2 / v4.2b — cross-workspace isolation (verified live 2026-12-05)

The user reported "keybinds on workspace 1 are influencing the column on workspace 6".
Two root causes, both confirmed live and fixed in `split_columns.lua`:

- **State-wipe bug**: `prune_state()` used the focused workspace's window list as the
  global liveness set, so any consume/eject on one workspace wiped every pairing entry
  of all other workspaces. Fixed: pruning is now workspace-scoped — a `live_on_ws`
  table (layout_info's `"workspace"` id → live address set) tracks windows per
  workspace, and only windows that genuinely disappeared from the workspace being
  parsed are pruned. Other workspaces' entries stay dormant until focused.
- **Phantom geometry bug**: the compositor calls the layout hook once per tiled window
  of whichever workspace is arranging (background workspaces, and the switch transition
  while focus lags). The hook used to derive strip geometry from the focused workspace
  and apply it by index to the arranging workspace → phantom half-height stacks and
  overlaps on the wrong workspace. Fixed with a **count guard**: if the compositor's
  `count` ≠ the focused workspace's tiled count, the hook returns nil (built-in
  scrolling places cleanly). `init.lua` runs a correction rearrange (`heal_after_switch`)
  right after every workspace-switch bind, restoring the split view with settled focus.
- **v4.2b dangling-pair dissolve**: moving one half of a stack to another workspace
  pruned that window's entries but left the survivor with `role="top"` — stuck at half
  height until a keypress. `prune_state()` now dissolves any pair whose partner is
  gone, and `rearrange()` re-arranges once more when pruning dissolved anything, so
  survivors immediately get full-height geometry.

Live verification (all on DP-1): consume/eject both directions on two workspaces,
eject-order reversal (A B → B A) per cycle, rapid workspace switching ×8, spawn next
to a stack (contiguous, no gap), move-to-workspace in both directions, width toggle
isolation, `M.debug()` consistent ("OK (2 pairs)"). Headless suite: 40 checks, all
pass (`python3 test_harness.py`).

## v4.3 — spawn-side mirror fix (verified live 2026-12-05)

The user reported "opening a new column spawns it to the left, not to the right as it
normally should do". Root cause: the compositor's Scrolling-layout index semantics put
**index 0 at the rightmost column** (the built-in layout's windows array is in reversed
screen-x order, and new windows take index 0 → rightmost). The module's
`strip_positions()` assigned strip x left-origin (index 0 → x=0), mirroring the whole
strip relative to the built-in layout — so new windows landed at the left edge.

- **Mirror fix**: `strip_positions()` now mirrors its slot assignment
  (`x = total - pos - slotw`), so the hook reproduces the built-in index semantics:
  index 0 → rightmost. New windows spawn to the right, like built-in scrolling.
  Pair members share one mirrored slot (slotw is forced equal for both members so
  their mirrored x matches exactly).
- **Close-dissolve heal**: the hook now runs `prune_state()` on every arrange, so
closing one half of a stack dissolves the pair in the same arrange (previously the
survivor stayed at half height until the next consume/eject/keybind triggered a
rearrange). There is no window-closed event in the config API (only startup,
config_reloaded, output_added/output_removed), so hook-level pruning is the heal point.

Live verification (DP-1 ws1 + DP-3): new window spawns rightmost (x=5120 with 5
columns), consume/eject both directions on two workspaces, consume→eject order reversal
(A B → B A), move_column both directions (contiguous, no gaps/overlaps), width toggle
(1280→2560), cross-workspace state isolation, close-half-of-stack auto-dissolves.
Headless suite: 48 checks, all pass.

## v4.3 FOLLOW-FOCUS + v4.4 focus-direction heal (verified live 2026-12-05)

The user reported an asymmetry: moving focus **left** kept the camera/focus on-screen,
moving focus **right** could leave the focused window scrolled off the visible ribbon.

- **FOLLOW-FOCUS (module, v4.3)**: the hook shifts the whole strip when the focused
  window's slot falls outside the visible area `[0, output_width)` — with the mirror
  semantics (index 0 = rightmost) the off-screen side is the negative-x end, so the
  shift re-centres the focused column into view.
- **heal_focus (config, v4.4)**: the `Super+arrows` focus-direction binds in `init.lua`
  call `_G.zl_split.rearrange()` synchronously after `zl.focus_direction()`. The arrange
  a focus change triggers can run while focus still lags; the heal re-derives geometry
  with settled focus, so follow-focus is symmetric in every direction. Same pattern as the
  existing `heal_after_switch` for workspace switches.

Live verification (DP-1 ws1): focus-left and focus-right symmetric, focus always lands
on-screen; consume/eject both directions, pair shares x at 50/50 heights; A B → B A cycle
reverses; spawn rightmost with camera following; cross-workspace isolation; 0 overlapping
pairs on every check. Headless suite: 48 checks, all pass.

## v4.5 – v4.7 — stateful ribbon camera, spawn-follow, empty-screen clamp (verified live on DP-1, 2026-12-06)

Three bugs found while debugging live mouse-traversal and spawn behaviour; all fixed and
re-verified on DP-1 / workspace 1.

### v4.5 — mouse-traversal oscillation (stateful `view_shift`)

The v4.3 follow-focus shift derived the ribbon offset from `layout_info`'s focus field
*inside the layout hook*. Compositor arranges are async and coalesced, and with
`follow_mouse="focus"` a pointer move focuses the window under the pointer, the shift
moves it off-screen, the next pointer event refocuses another window, and every lagging
arrange commits yet another shift: a self-sustaining oscillation (ribbon jumped ±2560px
per pointer move).

**Fix:** the ribbon offset is now *stateful* — `view_shift[ws_id]`, a per-workspace
persistent number the hook merely applies. Its only writer is `M.scroll_to_focus()`,
called from `init.lua`'s focus-direction binds right after `zl.focus_direction()`
(which updates the focus field synchronously — verified). Pointer-driven focus changes
can never move the ribbon, so mouse traversal between columns is stable by construction.

### v4.6 / v4.6b — spawned columns landing off-screen

Two compounding bugs made newly spawned columns appear "not focused" (they *were*
focused by the compositor — they just landed off-screen with the ribbon not moving):

- **Zero-width cache poisoning:** during a spawn's arrange, `parse()` sees the
  just-spawned window with geom width 0 and cached it, so the spawn-follow shift math
  placed the new column exactly off-screen. Fix: only cache widths `> 0`; fall back to
  the median known width otherwise.
- **No spawn-follow:** the ribbon only scrolled on keybinds. Fix: the hook detects newly
  appeared window addresses per workspace (`note_arrivals`) and commits a one-shot
  `view_shift` revealing the newest arrival *in that very arrange*. It is event-driven
  (windows being added), not focus-driven, so it is structurally immune to the v4.3
  oscillation class. First sighting of a workspace only seeds (no scroll) so a config
  reload does not jump the ribbon.

### v4.7 — empty-workspace state (camera parked off the strip)

`view_shift` is re-anchored on keybinds and spawns but never when windows *close*: a
camera parked at the right edge of a wide strip (e.g. -7680 after an 8-column strip)
stays put when the strip shrinks, leaving every column off-screen (reproduced live:
both windows committed at x<0, screen empty).

**Fix:** `clamp_shift()` — after every hook arrange, `view_shift` is clamped (and
persisted) into the set of offsets that keep at least one tiled column fully visible
(valid shift range per window is `[-p, width-p-cw]`; intervals are sort-merged). Pure
geometry — never reads the focus field — so the oscillation class stays impossible.
The empty-workspace state is now impossible by construction, regardless of
spawn/close/scroll order. Verified live with a poisoned `view_shift[1] = -99999`:
the hook clamped it back into the valid range and the column snapped on-screen.

## Known limitations

- Pairing state is in-memory: cleared on config reload.
- In `tabs` mode the back tab is hidden by the compositor (native tab-group behaviour);
  only hook mode shows both windows at once.
- `parse()` reads `zl.layout_info()`, which only reports the **keyboard-focused**
  workspace. When a non-focused workspace arranges (e.g. a window opens on the other
  monitor while focus is elsewhere), the strip is derived from the focused workspace's
  data. Committed geometry stayed contiguous in every observed case (slot widths are
  uniform), but re-verify with two monitors if overlaps ever appear on a background
  workspace. (DP-3 disconnected during development; everything was verified single-monitor
  on DP-1.)
- The hook's index order is undocumented; this module never relies on it for state
  (addresses only) — it is used solely to map index→address within a single arrange,
  which is consistent.
- `Super+F`/width cycling is a no-op on a stacked (paired) column: the hook re-derives
  the strip from the width cache, so built-in width changes are never observed there.
- Zoolander never deletes a workspace that becomes empty (docs: workspaces.md) — an
  empty junk workspace can only be removed by a workspace client (e.g. the bar via
  ext-workspace-v1), not from config Lua.

## Install / reinstall

```sh
cp zoolander-prototype/split_columns.lua ~/.config/zoolander/
# ensure the last line of ~/.config/zoolander/init.lua is: require("split_columns")
# then reload config (watch it apply, or: zoolanderctl eval 'return 1')
python3 zoolander-prototype/test_harness.py   # headless regression suite
```

Backups of the pre-feature config live in `backup/` (workspace root).