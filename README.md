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
- `Super+Ctrl+grave` pull any windows stuck on unmapped workspaces back to the current one

## Window Management

- `Super+Q` close, `Super+V` float, `Super+Ctrl+F` fullscreen
- `Super+arrows` focus direction, `Super+Shift+arrows` focus adjacent monitor
- Super-drag to move windows, Super-right-drag to resize

## Apps & Tools

- `Super+Return` terminal, `Super+Space` launcher, `Super+B` Firefox
- `Super+M` system monitor, `Super+Shift+F` file manager (Nemo)
- `Super+Tab` overview, `Super+Alt+Tab` cycle focus regions
- `Super+Alt+Return` layout primary action, `Super+Ctrl+Return` inspect window, `Super+Ctrl+Space` layout commands
- `Super+Ctrl+H` toggle HDR, `Super+Ctrl+Escape` reload config, `Ctrl+Alt+Del` logout

## Media & System

- `XF86AudioPlay/Stop/Prev/Next` — playback controls
- Volume and brightness OSD keys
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
- The ribbon camera follows the focused column in every direction: the split hook shifts the strip when the focused slot is off-screen (v4.3 follow-focus), and the focus-direction binds run a synchronous geometry heal after `zl.focus_direction()` (v4.4), so focus-left and focus-right are symmetric.
- Source + headless regression suite: `zoolander-prototype/` in the bionic workspace (`python3 test_harness.py`, all checks green).
