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
- `Super+F` maximize/restore the focused column (full output width ↔ its previous geometry)
- `Super+R` cycle the focused column's width preset (25% → 50% → 75% → 100%)
- Width changes keep the camera on the focused column: after `Super+F`/`Super+R` the ribbon scrolls by the minimum needed to bring it fully into view — a widened column can never end up parked off-screen
- `Super+Home` sends the focused column to the leftmost slot — pairs with overview / switcher clicks: the click focuses the window, `Super+Home` slides it all the way left
- `Super+Ctrl+grave` pull any windows stuck on unmapped workspaces back to the current one

## Window Management

- `Super+Q` close, `Super+V` float, `Super+Ctrl+F` fullscreen
- Stray floaters are tiled back into a column automatically — windows stay floating only when a window rule exempts them (Steam, gamescope, launcher, screenshot tools…), they are maximized/fullscreen, or you floated them with `Super+V` (which exempts them; press `Super+V` again to re-tile and clear the exemption)
- `Super+arrows` focus direction, `Super+Shift+arrows` focus adjacent monitor
- Holding `Super+Left`/`Super+Right` sweeps focus across columns (repeat-while-held; starts after the 300 ms key repeat delay, then 10 steps/s)
- Super+left-drag moves the focused window; a full-width column collapses to 50% at grab time so the drop lands as a clean half-width column (evdev watcher, `drag_collapse.c`). A plain left-drag on a window's title bar moves a tiled window natively
- Steam games (`steam_app_*`) auto-fullscreen and get the `game` content type (VRR / low-latency path); `steamwebhelper` and gamescope float; the Steam main window opens at 75% width and its Friends List at 25% (title rules)

## Effects

- Wobbly windows **off by default**, tuned toward "barely there": when enabled, a faint jiggle while dragged — tiles included — instead of the defaults' 4–5 swings; only the drawing deforms, clicks land normally
- `Super+Shift+W` toggles wobbly windows (keeps the tuning above); `Super+J` wobbles the focused window on demand
- Windows also wobble when maximized, restored, un-fullscreened, edge-snapped or re-tiled
- Fullscreen windows, `no_animation` windows, docks and menus never wobble; reduced motion disables the effect

## Apps & Tools

- `Super+Return` terminal, `Super+Space` launcher, `Super+B` Firefox
- `Super+M` system monitor, `Super+Shift+F` file manager (Nemo)
- `Super+Tab` overview — click a window to focus it; drag a window to another workspace and it lands in the outlined slot on that ribbon. A same-workspace drag does nothing (not supported by the compositor) — reorder columns with `Super+Ctrl+arrows`, or slide the focused column to the leftmost slot with `Super+Home`
- `Super+Alt+Tab` cycle focus regions
- `Alt+Tab` / `Alt+Shift+Tab` window switcher — live thumbnails of every window; click a tile to jump straight to that window
- `Super+Alt+Return` layout primary action, `Super+Ctrl+Return` inspect window, `Super+Ctrl+Space` layout commands
- `Super+Ctrl+H` toggle HDR, `Super+Ctrl+Escape` reload config, `Ctrl+Alt+Del` logout

## Media & System

- `XF86AudioPlay/Stop/Prev/Next` — playback controls
- Volume and brightness OSD keys — also active while the session is locked
- `Print` / `Ctrl+Print` / `Shift+Print` / `Ctrl+Shift+Print` — screenshots to clipboard + dated file in `~/Pictures/Screenshots/`

## Split Columns (Super+[ / Super+])

- `Super+]` — consume the column to the **right** of the focused window into a vertical 50/50 stack; when the focused window is already in a stack, eject it (swapping column order: A B → B A)
- `Super+[` — same, mirrored to the **left**
- `Super+Alt+\`` — toggle split mode between `hook` (true visible 50/50 stacks) and `tabs` (native tab groups, back tab hidden)
- Stacks can hold more than 2 windows; stacking is per workspace and workspaces never interfere with each other
- A stack occupies one column slot: no gaps, no overlaps; the consumed window matches its host's width
- `Super+F` width toggle still works on a stacked (paired) column — the stack's width follows `width_presets` like any column; the split only pins its x position and the 50/50 height division
- Moving one half of a stack to another workspace, or closing one half, dissolves the stack on both sides cleanly
- Newly spawned columns always appear on-screen and take keyboard focus
- A config reload clears all stacks (they dissolve back to full-height columns)

## Stacked Columns (Super+P / Super+, / Super+.)

- `Super+P` — tag the focused column as a stackable anchor (toggle). Multiple stacks per workspace.
- `Super+,` — push the focused column into the nearest tagged stack; the tagged anchor becomes the front (shown) tab of the stack
- `Super+.` — eject the shown (front) column from its stack — only when the focused window is IN that stack. The shown (front) tab is guaranteed to be the one that leaves (focus is corrected onto it first, or the eject aborts); the ejected column lands in the slot immediately right of the surviving stack
- After an eject, focus stays on the stack — on its new front tab, or on the last surviving column if the stack shrank to one — so pressing `Super+.` again peels the next tab. Ejecting the last member clears the anchor's tag.
- `Super+Up/Down` — flip through the focused window's stack (only when the focused window is in a stack; otherwise normal focus-direction behaviour)
- A stack can hold as many windows as you push into it — up to 16 tabs (Zoolander's per-group cap). Tags are pruned per workspace when their window closes or leaves
- The stack forms in the leftmost column slot of the ribbon, wherever you tagged it — tagging decides which window the stack shows and what eject keeps
- Kept deliberately separate from Split Columns: the two systems never share state