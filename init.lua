-- Zoolander Config — Unified Single-File
-- Performance-focused, scrolling layout

-- --------------------------------------------------------------------------
-- Monitors
-- --------------------------------------------------------------------------
zl.output_rule({
    output = "DP-1",
    width = 2560,
    height = 1440,
    refresh = 165,
})

-- --------------------------------------------------------------------------
-- Layout
-- --------------------------------------------------------------------------
zl.set_layout("scrolling", 0.5)
zl.set_scrolling({
    width_presets = { 0.25, 0.50, 0.75, 1 },
})

-- --------------------------------------------------------------------------
-- Input
-- --------------------------------------------------------------------------
zl.set_keyboard({
    -- 10/s: tuned for the Super+Left/Right focus sweep (repeat-while-held);
    -- 50/s blurred past whole columns. Typing repeat stays usable at 10/s.
    repeat_rate = 10,
    repeat_delay = 300,
    numlock = true,
})

zl.set_pointer({
    accel_profile = "flat",
    sensitivity = 0,
    follow_mouse = "focus",
})

-- --------------------------------------------------------------------------
-- Presentation
-- --------------------------------------------------------------------------
zl.set_presentation({
    allow_tearing = true,
    immediate_fullscreen = true,
    vrr = "fullscreen",
    hdr = "auto",
    direct_scanout = true,
})
zl.set_xwayland({ force_zero_scaling = true })

-- --------------------------------------------------------------------------
-- Appearance
-- --------------------------------------------------------------------------
zl.set_window_style({
    gaps_in = 0,
    gaps_out = 0,
    border_size = 2,
    active_border = "#dbab96",
    inactive_border = "#201e1e",
    rounding = 20,
    rounding_power = 4,
    active_opacity = 1.0,
    inactive_opacity = 1.0,
    fullscreen_opacity = 1.0,
    shadow = { enabled = false },
})

zl.set_ssd({
    enabled = true,
    floating_workspaces_only = true,
    include_floating_windows = true,
    follow_theme = true,
    border = 2,
})
zl.set_blur({ enabled = false })
zl.set_dim({ inactive = false, strength = 0, special = 0, around = 0 })
-- NOTE: scale < 1 mis-hit overview clicks (columns not focusing) on
-- zoolander 0.1.56 (Dec 8 build). Current build is 0.1.72 — retest
-- click-to-focus after changing scale; if it regresses, drop back to 1.
-- visible_windows = 2: a Scrolling card shows its first 2 columns at full
-- size instead of cramming the whole strip into slivers; Super+scroll over
-- the card pans the rest (0..32, default 0 fits every window).
-- axis stays "vertical" — horizontal (cards side by side) was tried and
-- rejected: not good at all.
-- gap: without it the window cards on a workspace sit edge-to-edge, so the
-- focused window's active border lands on the neighbour's edge and reads as
-- a pink line cutting through it. A real gap keeps each border on its own
-- card. Verified live 2026-12-20 at gap=48.
zl.set_overview({ axis = "vertical", rail = "top", scale = 0.8, visible_windows = 2, gap = 48 })

-- --------------------------------------------------------------------------
-- Animations
-- --------------------------------------------------------------------------
zl.set_animations_enabled(true)
zl.set_animation_leaf("workspaces", { enabled = true, duration = 300, easing = "ease_out_cubic", style = "slide top" })
zl.set_animation_leaf("windows_in", { enabled = true, duration = 225, easing = "ease_out_cubic", style = "slide" })
zl.set_animation_leaf("windows_out", { enabled = true, duration = 180, easing = "ease_out_cubic", style = "slide" })
zl.set_animation_leaf("windows_move", { enabled = true, duration = 180, easing = "linear" })
zl.set_animation_leaf("fade", { enabled = true, duration = 150, easing = "ease_out_cubic" })
zl.set_animation_leaf("layers", { enabled = true, duration = 300, easing = "ease_out_cubic", style = "slide" })
zl.set_animation_leaf("camera", { enabled = true, duration = 300, easing = "ease_out_cubic" })
zl.set_animation_leaf("layout", { enabled = true, duration = 75, easing = "ease_out_cubic" })
zl.set_animation_leaf("windows_minimize", { enabled = true, duration = 300, easing = "ease_out_cubic", style = "minimize" })

-- --------------------------------------------------------------------------
-- Effects
-- --------------------------------------------------------------------------
-- Wobbly windows: jelly deformation while dragging (tiles included), spring
-- back on release. on_snap adds a wobble when a window is maximized,
-- restored, un-fullscreened, edge-snapped or re-tiled — the keyboard-driven
-- equivalents of a move, since pointer-trail wobble needs a real drag.
-- Gentle tuning: stiff spring + high friction + low stretch cap = a short,
-- subtle jiggle instead of the defaults' 4-5 swings. Maxed toward "barely
-- there": stiffest spring, high friction, tight stretch cap.
-- Off by default; Super+Shift+W toggles it on with this tuning kept.
zl.set_wobbly({ enabled = false, spring = 20, friction = 9, max_stretch = 0.1, on_snap = true })

-- --------------------------------------------------------------------------
-- Layer rules
-- --------------------------------------------------------------------------
local no_anim = {
    "^(otter-popup)$", "^(otter-logout)$", "^(otter-polkit)$",
    "^(otter-screenshot)$", "^(otter-shot)$", "^(otter-rec)$",
    "^(otter-pick)$", "^(selection)$", "^(otter-launcher)$",
    "^(otter-wallpaper)$", "^(otter-overview)$", "^(otter-dock)$",
    "^(wayfreeze)$",
}
for _, ns in ipairs(no_anim) do zl.add_layer_no_animation_rule(ns) end
zl.add_layer_blur_rule("^(otter-polkit)$", 0.5)
-- Namespace is singular ("otter-notification"), not the binary's plural name:
-- the plural pattern never matched, so notifications fell through to the
-- generic layers leaf (bare 300ms slide) instead of sliding in from the right.
zl.add_layer_animation_rule("^(otter-notification)$", "slide right")
zl.add_layer_animation_rule("^(otter-osd)$", "slide bottom")

-- --------------------------------------------------------------------------
-- Split workspaces
-- --------------------------------------------------------------------------
local split = require("split_workspaces")
split.setup({ workspace_count = 5, monitor_priority = { "DP-1", "DP-3" }, enable_wrapping = false })

-- Map workspaces to monitors at startup; the module also re-maps on
-- output_added/output_removed/config_reloaded.
zl.on("startup", function()
    split.map_all()
    zl.set_layout("scrolling", 0.5)
end)

-- --------------------------------------------------------------------------
-- Window rules
-- --------------------------------------------------------------------------
-- Floating exceptions
zl.add_window_rule("app_id", "^(steamwebhelper)$", { float = true })
zl.add_window_rule("app_id", "^(steam_app_.*)$", { fullscreen = true, content = "game" })
-- Steam client windows: the main window AND the Friends List both carry
-- app_id "steam" (verified live 2026-12-20), so they are told apart by
-- title. The main window opens at 75% of the strip, the Friends List at
-- 25%. Width rules apply when the window opens; a later title change or
-- Super+R cycle is left alone (see window-rules docs).
zl.add_window_rule("title", "^(Steam)$", { width = 0.75 })
zl.add_window_rule("title", "^(Friends List)$", { width = 0.25 })
zl.add_window_rule("app_id", "^(gamescope)$", { float = true })
zl.add_window_rule("app_id", "^(faugus)$", { float = true, idle_inhibit = true })
zl.add_window_rule("app_id", "^(mpv)$", { content = "video", idle_inhibit = true })
zl.add_window_rule("app_id", "^(foot)$", { decorate = false })

-- Launchers and dialogs
local float_rules = {
    { id = "^(launcher)$", no_anim = true },
    { id = "^(otter-launcher)$", no_anim = true },
    { id = "^(otter-popup)$", no_anim = true },
    { id = "^(otter-logout)$", no_anim = true },
    { id = "^(otter-polkit)$", no_anim = true },
    { id = "^(otter-screenshot)$", no_anim = true },
    { id = "^(otter-shot)$", no_anim = true },
    { id = "^(otter-rec)$", no_anim = true },
    { id = "^(otter-pick)$", no_anim = true },
    { id = "^(otter-overview)$", no_anim = true },
    { id = "^(otter-dock)$", no_anim = true },
    { id = "^(otter-wallpaper)$", no_anim = true },
    { id = "^(io.github.lact-linux)$" },
    { id = "^(nm-connection-editor)$" },
    { id = "^(com.saivert.pwvucontrol)$" },
    { id = "^(org.pulseaudio.pavucontrol)$" },
}
for _, r in ipairs(float_rules) do
    local opts = { float = true }
    if r.no_anim then opts.no_animation = true end
    zl.add_window_rule("app_id", r.id, opts)
end

zl.add_window_rule("title", "^(Sharing)$", { float = true })
zl.add_window_rule("title", "^(gsr ui)$", { no_animation = true })

-- No-float enforcement mirror: split_columns' layout hook auto-tiles any
-- floating window that is NOT covered here (nor maximized/fullscreen, nor
-- manually floated via Super+V). Every float=true rule above MUST appear
-- in this list, or enforcement will fight the rule and tile the window.
local float_exempt_apps = { "^(steamwebhelper)$", "^(gamescope)$", "^(faugus)$" }
for _, r in ipairs(float_rules) do
    float_exempt_apps[#float_exempt_apps + 1] = r.id
end
_G.zl_float_exempt = {
    apps = float_exempt_apps,
    titles = { "^(Sharing)$" },
}

-- --------------------------------------------------------------------------
-- Environment variables
-- --------------------------------------------------------------------------
zl.set_env("MOZ_ENABLE_WAYLAND", "1")
zl.set_env("XDG_SESSION_TYPE", "wayland")
zl.set_env("XDG_CURRENT_DESKTOP", "Zoolander")
zl.set_env("XDG_SESSION_DESKTOP", "Zoolander")
zl.set_env("MOZ_DBUS_REMOTE", "1")
zl.set_env("GDK_BACKEND", "wayland")
zl.set_env("QT_AUTO_SCREEN_SCALE_FACTOR", "1")
zl.set_env("QT_WAYLAND_FORCE_DPI", "physical")
zl.set_env("EGL_PLATFORM", "wayland")
zl.set_env("CLUTTER_BACKEND", "wayland")
zl.set_env("TERM", "otter-term")
zl.set_env("TERMINAL", "otter-term")
zl.set_env("FILEMANAGER", "otter-files")
zl.set_env("ELECTRON_OZONE_PLATFORM_HINT", "auto")
zl.set_env("XCURSOR_THEME", "Bibata-Modern-Classic")
zl.set_env("XCURSOR_SIZE", "24")
zl.set_env("STEAM_FORCE_DESKTOPUI_SCALING", "1")

-- --------------------------------------------------------------------------
-- Key bindings
-- --------------------------------------------------------------------------
local L = zl.MOD_LOGO

-- Custom bind helper (mirrors Default Zoolander Config)
local named_keys = {
    space = zl.KEY_SPACE,
    tab = zl.KEY_TAB,
    ["return"] = zl.KEY_RETURN,
    escape = zl.KEY_ESCAPE,
    backspace = 0xff08,
    grave = 0x60,
    left = zl.KEY_LEFT,
    right = zl.KEY_RIGHT,
    up = zl.KEY_UP,
    down = zl.KEY_DOWN,
    print = 0xff61,
    delete = 0xff63,
    pgup = 0xff55,
    pgdn = 0xff56,
    home = 0xff50,
}
local function bind(keys, description, action, options)
    local modifiers = 0
    local key
    for token in keys:gmatch("[^+]+") do
        local value = token:match("^%s*(.-)%s*$"):lower()
        if value == "shift" then modifiers = modifiers + zl.MOD_SHIFT
        elseif value == "ctrl" or value == "control" then modifiers = modifiers + zl.MOD_CTRL
        elseif value == "alt" then modifiers = modifiers + zl.MOD_ALT
        elseif value == "super" or value == "logo" then modifiers = modifiers + zl.MOD_LOGO
        else key = value end
    end
    local keysym = named_keys[key] or (#key == 1 and string.byte(key))
    assert(keysym, "unknown key: " .. tostring(key))
    local merged = { description = description }
    for name, value in pairs(options or {}) do merged[name] = value end
    return zl.bind(modifiers, keysym, action, merged)
end

-- Mouse
-- Super+LMB drag: move, but a full-width column collapses to 0.5 at grab
-- time so the drop lands as a clean half-width column (stack_columns).
zl.bind_mouse(L, 272, function()
    if _G.zl_stack and _G.zl_stack.move_or_collapse then
        return _G.zl_stack.move_or_collapse()
    end
    return zl.begin_move()
end, { description = "Move Window (full width collapses to 50%)" })

-- Hot corners (outer corners only)
zl.bind_hot_corner(0, zl.CORNER_TOP_LEFT, function() return zl.toggle_overview() end, { description = "Overview (hot corner)" })
zl.bind_hot_corner(0, zl.CORNER_TOP_RIGHT, function() return zl.toggle_overview() end, { description = "Overview (hot corner)" })

-- Effects (wobbly windows, see Effects section above)
bind("SUPER + SHIFT + W", "Toggle Wobbly Windows", function() return zl.toggle_wobbly() end)
bind("SUPER + J", "Wobble Focused Window", function() return zl.wobble() end)

-- Core
bind("SUPER + Return", "Terminal", function() return zl.exec_command("otter-term") end)

bind("SUPER + Space", "Launcher", function() return zl.exec_command("otter-launcher") end)
bind("SUPER + Q", "Close Window", function() return zl.close_window() end)
bind("SUPER + B", "Firefox", function() return zl.exec_command("firefox") end)
-- Super+F: maximize the focused column, or restore it.
-- Review 2026-12-20: replaced the old preset-mutation hack (per-workspace
-- column_full flag + narrowing width_presets to one entry + cycling +
-- restoring). Verified live on DP-1: zl.toggle_maximize gives the focused
-- Scrolling column the full output width, and the second press restores
-- its exact previous geometry, neighbours included. Stateless — no flag
-- that can desync from the real column width, and width_presets are never
-- touched (no race window, no restore path that can be skipped).
bind("SUPER + F", "Maximize Column", function()
    -- v5.5: inside a split stack, resize the WHOLE column (every member)
    -- instead of maximizing just the focused window.
    if _G.zl_split and _G.zl_split.paired and _G.zl_split.paired()
        and _G.zl_split.resize_stack then
        local r = _G.zl_split.resize_stack("max")
        if r then
            if _G.zl_split.scroll_to_focus then _G.zl_split.scroll_to_focus() end
            return true
        end
    end
    local r = zl.toggle_maximize()
    -- Camera follow (same reason as the old width toggle): maximising
    -- reshuffles the strip, so make sure the focused column ends up
    -- fully visible. No-op when it already is.
    if _G.zl_split and _G.zl_split.scroll_to_focus then
        _G.zl_split.scroll_to_focus()
    elseif _G.zl_split and _G.zl_split.rearrange then
        _G.zl_split.rearrange()
    end
    return r
end)
bind("SUPER + V", "Float Window", function()
    -- Marked floats stay floating (exempt from the no-float enforcement in
    -- split_columns); anything that floats without this mark is auto-tiled.
    if _G.zl_split and _G.zl_split.toggle_floating_marked then
        return _G.zl_split.toggle_floating_marked()
    end
    return zl.toggle_floating()
end)

bind("SUPER + Tab", "Overview", function() return zl.toggle_overview() end)

-- Window switcher (Alt-Tab panel): live thumbnails, one tile each. Click a
-- tile to jump straight to that window. Hold Alt and keep tapping Tab to
-- walk the list; releasing Alt confirms. Scope = workspace: only the focused
-- output's current-workspace windows are listed (pinned ones too), so
-- Alt+Tab cycles what you're looking at instead of the whole desktop;
-- scope = "output" would widen it to all workspaces on the focused monitor.
-- thumbnail_height 200 (range 80..400, default 160) keeps tiles readable.
-- hover_select: the selection follows the pointer over tiles, so hovering
-- gives visual feedback before committing; click also chooses either way.
zl.set_window_switcher({ scope = "workspace", thumbnail_height = 200, hover_select = true })
bind("ALT + Tab", "Window Switcher Next", function() return zl.switch_windows("next") end, { repeating = true })
bind("ALT + SHIFT + Tab", "Window Switcher Prev", function() return zl.switch_windows("prev") end, { repeating = true })

-- Send the focused column to the leftmost slot of the strip. Pairs with
-- overview/switcher clicks: clicking a window focuses it but does not
-- reorder it; this slides its column all the way left. Same ensure-
-- scrolling guard as the Super+Ctrl arrows, so it also works from a
-- non-scrolling layout. Bounded sweep — stop as soon as a swap no-ops
-- (left end reached, or a lone tab group, where move_column is inert).
bind("SUPER + HOME", "Column to Left Edge", function()
    for _ = 1, 24 do
        if not split.move_column("left")() then break end
    end
    return true
end)

-- Apps
bind("SUPER + M", "System Monitor", function() return zl.exec_command("otter-monitor") end)
bind("SUPER + SHIFT + F", "Nemo Files", function() return zl.exec_command("nemo") end)

-- Focus direction
-- v4.5: after a keyboard focus move, scroll the ribbon to the new focus.
-- zl.focus_direction() updates layout_info's focus field SYNCHRONOUSLY
-- (verified live), so scroll_to_focus() here always reads the TRUE new
-- focus and deterministically updates the stateful ribbon offset
-- (view_shift in split_columns.lua). The layout hook itself no longer
-- derives geometry from the focus field — that was the v4.3 mouse-
-- traversal oscillation: async coalesced arranges + follow_mouse
-- feedback loop. Mouse-driven focus changes never call scroll_to_focus,
-- so pointer traversal cannot move the ribbon.
local function heal_focus()
    if _G.zl_split and _G.zl_split.scroll_to_focus then
        _G.zl_split.scroll_to_focus()
    elseif _G.zl_split and _G.zl_split.rearrange then
        _G.zl_split.rearrange()
    end
end
for _, dir in ipairs({ "left", "right", "up", "down" }) do
    -- v4.6: hold Super+Left/Right to sweep focus across columns; the bind
    -- re-fires at the keyboard repeat rate (repeat_delay=300, repeat_rate=10
    -- in set_keyboard above). Up/Down stay single-press (stack cycling).
    local opts = (dir == "left" or dir == "right") and { repeating = true } or nil
    bind("SUPER + " .. dir, "Focus " .. dir, function()
        -- Stacking (stack_columns.lua): Super+Up/Down are context-aware —
        -- when the focused window is a tab-group member they flip through
        -- the stack instead of moving focus. Otherwise normal behaviour.
        if (dir == "up" or dir == "down") and _G.zl_stack and _G.zl_stack.cycle then
            local stepped = _G.zl_stack.cycle(dir == "up" and -1 or 1)
            if stepped then
                heal_focus()
                return true
            end
        end
        local r = zl.focus_direction(dir)
        heal_focus()
        return r
    end, opts)
end



-- v4.2: after any workspace SWITCH, run a correction rearrange so the
-- incoming workspace gets hook geometry with settled focus (the switch
-- transition arranges the incoming workspace while focus still lags on
-- the old one; the count guard makes that arrange fall back to the
-- built-in scrolling layout, and this heal restores the split view).
local function heal_after_switch()
    if _G.zl_split and _G.zl_split.rearrange then _G.zl_split.rearrange() end
end
_G.zl_split_heal = heal_after_switch

-- Workspaces: keys 1-5 -> DP-1 workspaces 1-5, keys 6-9 and 0 -> DP-3 workspaces 6-10
local ws_keys = { "1", "2", "3", "4", "5", "6", "7", "8", "9", "0" }
for _, key in ipairs(ws_keys) do
    local name = key == "0" and "10" or key
    bind("SUPER + " .. key, "Workspace " .. name, function()
        local r = zl.workspace(name)
        heal_after_switch()
        return r
    end)
    bind("SUPER + CTRL + " .. key, "Move to Workspace " .. name, function() return zl.move_window_workspace(name, false) end)
end

-- Cycle workspaces (scroll)
zl.bind_axis(L, zl.AXIS_DOWN, function() local r = split.cycle_workspaces("next")() heal_after_switch() return r end, { description = "Next Workspace" })
zl.bind_axis(L, zl.AXIS_UP, function() local r = split.cycle_workspaces("prev")() heal_after_switch() return r end, { description = "Previous Workspace" })
bind("SUPER + pgup", "Previous Workspace", function() local r = split.cycle_workspaces("prev")() heal_after_switch() return r end)
bind("SUPER + pgdn", "Next Workspace", function() local r = split.cycle_workspaces("next")() heal_after_switch() return r end)

-- Layout
bind("SUPER + ALT + Return", "Primary Action", function() return zl.layout("primary") end)
bind("SUPER + ALT + Tab", "Next Focus Region", function() return zl.layout("region", "next") end)
bind("SUPER + ALT + SHIFT + Tab", "Previous Focus Region", function() return zl.layout("region", "prev") end)
bind("SUPER + CTRL + Return", "Inspect Window", function() return zl.layout("inspect") end)
bind("SUPER + CTRL + Space", "Layout Commands", function() return zl.layout("commands") end)

-- Move column left/right (same workspace)
bind("SUPER + CTRL + left", "Move Column Left", function() return split.move_column("left")() end)
bind("SUPER + CTRL + right", "Move Column Right", function() return split.move_column("right")() end)
-- Move column to prev/next workspace
bind("SUPER + CTRL + up", "Move Column to Prev Workspace", function() return split.move_column_to_workspace("-1")() end)
bind("SUPER + CTRL + down", "Move Column to Next Workspace", function() return split.move_column_to_workspace("+1")() end)

-- Rescue windows stuck on unmapped workspaces (e.g. after a replug)
bind("SUPER + CTRL + grave", "Grab Rogue Windows", split.grab_rogue_windows())

-- Monitor focus
bind("SUPER + SHIFT + left", "Focus Monitor Left", function() return zl.focus_monitor("left") end)
bind("SUPER + SHIFT + right", "Focus Monitor Right", function() return zl.focus_monitor("right") end)

-- Switch focus to prev/next workspace

-- Move column to adjacent monitor
bind("SUPER + SHIFT + CTRL + left", "Move Column to Monitor Left", function() return split.move_column_to_monitor("left")() end)
bind("SUPER + SHIFT + CTRL + right", "Move Column to Monitor Right", function() return split.move_column_to_monitor("right")() end)

-- Column width toggle: 25% → 50% → 75% → 100%
bind("SUPER + R", "Cycle Column Width", function()
    -- v5.5: inside a split stack, cycle the WHOLE column's width (every
    -- member) instead of just the focused window's column.
    if _G.zl_split and _G.zl_split.paired and _G.zl_split.paired()
        and _G.zl_split.resize_stack then
        local r = _G.zl_split.resize_stack("cycle")
        if r then
            if _G.zl_split.scroll_to_focus then _G.zl_split.scroll_to_focus() end
            return true
        end
    end
    local r = zl.cycle_column_width("next")
    -- v4.8: same camera-follow as Super+F — a width change must not leave
    -- the focused column parked off-screen.
    if _G.zl_split and _G.zl_split.scroll_to_focus then
        _G.zl_split.scroll_to_focus()
    end
    return r
end)

-- Media
zl.bind(0, 0x1008ff13, function() return zl.exec_command("otter-osd volume-up 5") end, { description = "Volume Up", repeating = true, locked = true })
zl.bind(0, 0x1008ff11, function() return zl.exec_command("otter-osd volume-down 5") end, { description = "Volume Down", repeating = true, locked = true })
zl.bind(0, 0x1008ff12, function() return zl.exec_command("otter-osd volume-mute-toggle") end, { description = "Mute", locked = true })
zl.bind(0, 0x1008ff02, function() return zl.exec_command("otter-osd brightness-up 5") end, { description = "Brightness Up", repeating = true, locked = true })
zl.bind(0, 0x1008ff03, function() return zl.exec_command("otter-osd brightness-down 5") end, { description = "Brightness Down", repeating = true, locked = true })
zl.bind(0, 0xffe5, function() return zl.exec_command("otter-osd caps-lock") end, { description = "Caps Lock OSD" })
zl.bind(0, 0x1008ff14, function() return zl.exec_command("playerctl play-pause") end, { description = "Play/Pause", locked = true })
zl.bind(0, 0x1008ff15, function() return zl.exec_command("playerctl stop") end, { description = "Stop", locked = true })
zl.bind(0, 0x1008ff16, function() return zl.exec_command("playerctl previous") end, { description = "Previous Track", locked = true })
zl.bind(0, 0x1008ff17, function() return zl.exec_command("playerctl next") end, { description = "Next Track", locked = true })

-- Screenshot (save to ~/Pictures/Screenshots/ with date/time + copy to clipboard)
local function screenshot(flags)
    local cmd = 'mkdir -p "$HOME/Pictures/Screenshots" && '
        .. 'FILE="$HOME/Pictures/Screenshots/screenshot-$(date +%Y-%m-%d_%H-%M-%S).png" && '
        .. 'otter-screenshot ' .. flags .. ' --output "$FILE" && '
        .. 'wl-copy --type image/png < "$FILE"'
    return zl.exec_command(cmd)
end
bind("Print", "Screenshot (freeze)", function() return screenshot("--freeze") end)
bind("CTRL + Print", "Save Screenshot", function() return screenshot("") end)
bind("SHIFT + Print", "Fullscreen Screenshot", function() return screenshot("--fullscreen") end)
bind("CTRL + SHIFT + Print", "Fullscreen Screenshot (freeze)", function() return screenshot("--freeze --fullscreen") end)

-- System
bind("SUPER + CTRL + H", "Toggle HDR", function() return zl.toggle_hdr() end)
bind("SUPER + CTRL + F", "Fullscreen", function() return zl.toggle_fullscreen() end)
bind("SUPER + SHIFT + Q", "Log Out", function() return zl.exec_command("otter-logout") end)
zl.bind(zl.MOD_CTRL + zl.MOD_ALT, 0xffff, function() return zl.exec_command("otter-logout") end, { description = "Log Out (Ctrl+Alt+Del)" })
bind("SUPER + CTRL + Escape", "Reload Config", function()
    return zl.exec_command("zoolanderctl reload && otter-osd message 'Config reloaded'")
end)

-- --------------------------------------------------------------------------
-- Startup
-- --------------------------------------------------------------------------
zl.on("startup", function()
    zl.exec_command("dbus-update-activation-environment --systemd WAYLAND_DISPLAY XDG_CURRENT_DESKTOP")
    zl.exec_command("dbus-update-activation-environment --systemd DISPLAY WAYLAND_DISPLAY")
    zl.exec_command("systemctl --user import-environment DISPLAY WAYLAND_DISPLAY XDG_CURRENT_DESKTOP")
    zl.exec_command("xdg-user-dirs-update &")
    zl.exec_command("test -e /live/filesystem.squashfs || otter-pkg &")
    zl.exec_command("dconf write /org/gnome/desktop/interface/cursor-size 24 &")
    zl.exec_command("gsettings set org.cinnamon.desktop.default-applications.terminal exec otter-term &")
    zl.exec_command("test -e /live/filesystem.squashfs && otter-installer &")
    zl.exec_command("test -e /live/filesystem.squashfs || (otter-first-setup --if-pending && otter-welcome --at-login) &")
    for _, cmd in ipairs({
        "/usr/libexec/otter-files-session",
        "otter-wallpaper", "otter-osd", "otter-notifications",
        "otter-polkit", "otter-idle", "otter-theme-gen",
        "otter-weather --watch 900 --write-cache",
        "otter-search", "otter-clip daemon", "otter-bar",
    }) do
        zl.exec_command(cmd .. " &")
    end
end)

-- Column-split feature: Super+[ consume / Super+] eject (see module)
require("split_columns")

-- Column-stacking feature: Super+P tag / Super+, push / Super+. eject,
-- context-aware Super+Up/Down flip (see module). Loaded after
-- split_columns: the stacking module registers no event handlers, so the
-- split module's "must be required last" ordering rule is unaffected.
require("stack_columns")

-- Wallpaper theme: otter-theme-gen rewrites otter-theme.lua with the
-- current wallpaper colours (template_zoolander in
-- ~/.config/otter-shell/otter-theme-gen.conf). pcall: a missing or broken
-- file keeps the border colours set above.
pcall(require, "otter-theme")

-- Collapse-to-50% on modifier-free title-bar drags: the compositor's drag
-- gesture is internal (no drag event to hook), so a small C watcher reads
-- raw evdev and calls stack_columns.collapse_if_full() mid-drag. Started
-- once per login; the watcher's lockfile keeps duplicates out. Self-heals:
-- recompiles from drag_collapse.c if the binary is missing.
zl.on("startup", function()
    zl.exec_command("test -x /home/cannonball/.config/zoolander/drag_collapse || cc -O2 -o /home/cannonball/.config/zoolander/drag_collapse /home/cannonball/.config/zoolander/drag_collapse.c; /home/cannonball/.config/zoolander/drag_collapse >/dev/null 2>&1")
end)
