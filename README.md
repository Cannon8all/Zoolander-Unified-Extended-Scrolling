# Zoolander Unified Scrolling

A unified single-file Zoolander window manager configuration built around the **scrolling layout**.

## Layout

- Every workspace uses the scrolling layout — a horizontal ribbon of columns that scrolls continuously
- 10 workspaces split across 2 monitors: **DP-1** (1–5), **DP-3** (6–10)
- Each monitor has its own independent ribbon; columns never cross between monitors or outside their assigned workspace range
- Columns can be shifted within a ribbon, moved to adjacent workspaces on the same monitor, or pushed to another monitor entirely
- Column width presets cycle through 25%, 50%, 75%, 100%

## Navigation

- `Super+1–5` jump to DP-1 workspaces 1–5; `Super+6–9` and `Super+0` jump to DP-3 workspaces 6–10
- `Super+Ctrl+1–5` move the focused column to a DP-1 workspace; `Super+Ctrl+6–9` / `Super+Ctrl+0` to DP-3
- `Super+Ctrl+arrows` move the focused column left/right (same workspace) or to the previous/next workspace
- `Super+Shift+Ctrl+arrows` move the focused column to the adjacent monitor
- `Super+PgUp/PgDn` cycle to the previous/next workspace
- `Super+Scroll` cycle workspaces
- `Super+F` toggle the focused column between 50% and 100% width
- `Super+R` cycle the focused column's width preset (25% → 50% → 75% → 100%)
- Width changes keep the camera on the focused column: after `Super+F`/`Super+R` the ribbon scrolls by the minimum needed to bring it fully into view (v4.8) — a widened column can no longer end up parked off-screen
- `Super+Ctrl+grave` pull any windows stuck on unmapped workspaces back to the current one

## Window Management

- `Super+Q` close, `Super+V` float, `Super+Ctrl+F` fullscreen
- `Super+arrows` focus direction, `Super+Shift+arrows` focus adjacent monitor
- Holding `Super+Left`/`Super+Right` sweeps focus across columns (repeat-while-held; starts after the 300 ms key repeat delay, then 10 steps/s)
- Super-drag to move windows
- Steam games (`steam_app_*`) auto-fullscreen and get the `game` content type (VRR / low-latency path); `steamwebhelper` and gamescope float

## Effects

- Wobbly windows **off by default**, tuned toward "barely there" (`spring = 20`, `friction = 9`, `max_stretch = 0.1`): when enabled, a faint jiggle while dragged — tiles included — instead of the defaults' 4–5 swings; only the drawing deforms, clicks land normally
- `Super+Shift+W` toggles wobbly windows (keeps the tuning above); `Super+J` wobbles the focused window on demand
- `on_snap = true`: windows also wobble when maximized, restored, un-fullscreened, edge-snapped or re-tiled — the keyboard-driven equivalents of a move, since the trailing wobble itself needs a real pointer drag
- Fullscreen windows, `no_animation` windows, docks and menus never wobble; reduced motion disables the effect

## Apps & Tools

- `Super+Return` terminal, `Super+Space` launcher, `Super+B` Firefox
- `Super+M` system monitor, `Super+Shift+F` file manager (Nemo)
- `Super+Tab` overview, `Super+Alt+Tab` cycle focus regions
- `Super+Alt+Return` layout primary action, `Super+Ctrl+Return` inspect window, `Super+Ctrl+Space` layout commands
- `Super+Ctrl+H` toggle HDR, `Super+Ctrl+Escape` reload config, `Ctrl+Alt+Del` logout

## Media & System

- `XF86AudioPlay/Stop/Prev/Next` — playback controls
- Volume and brightness OSD keys — also active while the session is locked
- `Print` / `Ctrl+Print` / `Shift+Print` / `Ctrl+Shift+Print` — screenshots to clipboard + dated file in `~/Pictures/Screenshots/`

## Split Columns (Super+[ / Super+])

Custom split-column behaviour on top of the scrolling layout (module: `split_columns.lua`):

- `Super+]` — consume the column to the **right** of the focused window into a vertical 50/50 stack; when the focused window is already in a stack, eject it (swapping column order: A B → B A)
- `Super+[` — same, mirrored to the **left**
- Max 2 windows per stack; stacking is per workspace and workspaces never interfere with each other (v4.2)
- A stack occupies one column slot: no gaps, no overlaps; the consumed window matches its host's width
- `Super+Alt+\`` — toggle split mode between `hook` (true visible 50/50 stacks) and `tabs` (native tab groups, back tab hidden)

Notes:

- Pairing state is in-memory; a config reload clears it (all stacks dissolve back to full-height columns).
- `Super+F` width toggle is a no-op on a stacked (paired) column by design — the split hook controls that column's geometry.
- Moving one half of a stack to another workspace dissolves the stack on both sides cleanly (v4.2b dangling-pair fix).
- New windows spawn to the RIGHT of existing columns, matching built-in scrolling behaviour (v4.3 mirror fix — the Scrolling layout's index 0 is its rightmost column).
- Closing one half of a stack dissolves the surviving half back to full height immediately (v4.3 hook-level prune).
- The ribbon camera is a stateful per-workspace offset (`view_shift`), written only by keybind-driven focus moves (v4.5) — mouse traversal between columns never moves the ribbon, so the v4.3 oscillation is gone by construction.
- Newly spawned columns always appear on-screen and take keyboard focus: the hook detects arrivals and scrolls the ribbon to reveal them in the same arrange (v4.6 spawn-follow), and a geometry-only clamp guarantees at least one column is fully visible after every arrange (v4.7 empty-screen safety net).
- Source + headless regression suite: `zoolander-prototype/` in the bionic workspace (`python3 test_harness.py`, all checks green).

## Stacked Columns (Super+P / Super+, / Super+.)

Tab-style column stacking (module: `stack_columns.lua`, native tab groups):

- `Super+P` — tag the focused column as a stackable anchor (toggle). Multiple stacks per workspace.
- `Super+,` — push the focused column into the nearest tagged stack (best-effort `zl.move_column` chaining toward the anchor, then native `group_join`). After joining, the module cycles tabs so the tagged ANCHOR is the front (shown) tab of the stack.
- Compositor limit (verified live, v0.2.7): a new tab group is always drawn in the HEAD (leftmost) column slot of the Scrolling strip, and a lone stacked column cannot be relocated (`move_column` no-ops without a neighbour, `move_column_to_monitor` refuses the same output, `move_window_direction` pulls the window out of the group). The stack therefore forms on the LEFT no matter which column was tagged; tagging still decides which window the stack shows (front tab) and what eject keeps.
- `Super+.` — eject the shown (front) column from its stack; ejecting the last member clears the anchor's tag. The ejected column is then pulled to the right edge of the workspace so the stack slot visibly keeps the remaining stack — the picture now matches the "Ejected N" OSD at a glance (v0.2.3; before, the remaining member slid into the old slot and the eject read as "the wrong column left").
- `Super+Up/Down` — flip through the focused window's stack (context-aware: only when the focused window is a tab-group member; otherwise normal focus-direction behaviour).
- Max 2 windows per stack; tags are pruned per workspace when their window closes or leaves.
- Deliberately separate state from Split Columns (Super+[ / Super+]) — the two systems never share state.

## Native tab-group helper (`tab_groups.lua`, optional)

- An alternative consume/expel implementation using Zoolander's native tab groups. **Not loaded by `init.lua`** — kept in the repo for reference.
- `Super+[` / `Super+]` are reserved exclusively for Split Columns; the tab-group module no longer binds them. Zoolander runs *every* bind that matches a key combination, so loading both modules with overlapping binds would double-fire.
- If you prefer native tab groups over Split Columns, remove the `split_columns.lua` require from `init.lua` first, then restore the module's `[` / `]` binds.
- Remaining binds (Super+Alt+Left/Right, cycle tabs) don't clash with the loaded modules.
