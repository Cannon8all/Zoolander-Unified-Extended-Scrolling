-- split_workspaces.lua — Scrolling layout module
-- Per-monitor workspace sets with scroll-aware column movement

local module = {}

-- --------------------------------------------------------------------------
-- State
-- --------------------------------------------------------------------------
local config
local slots = {}
local next_slot = 1
local last_active = {}

-- --------------------------------------------------------------------------
-- Monitor helpers
-- --------------------------------------------------------------------------
local function monitors()
    local out = {}
    for i = 0, zl.monitor_count() - 1 do
        table.insert(out, zl.monitor_info(i))
    end
    return out
end

local function monitor_slot(name)
    if slots[name] then return slots[name] end
    slots[name] = next_slot
    next_slot = next_slot + 1
    return slots[name]
end

local function monitor_first(monitor_name)
    return (assert(monitor_slot(monitor_name)) - 1) * config.workspace_count + 1
end

local function monitor_last(monitor_name)
    return monitor_first(monitor_name) + config.workspace_count - 1
end

-- --------------------------------------------------------------------------
-- Workspace mapping (per-monitor sets)
-- --------------------------------------------------------------------------
local function map_monitor(monitor)
    local slot = assert(monitor_slot(monitor.name))
    local first = (slot - 1) * config.workspace_count + 1
    local previous = tonumber(last_active[monitor.name] or (monitor.active_workspace and monitor.active_workspace.name))
    last_active[monitor.name] = nil
    for i = first, first + config.workspace_count - 1 do
        local name = tostring(i)
        -- NOTE: these APIs raise a Lua error on bad arguments; their return
        -- values are not guaranteed to be truthy on success (0.1.54+ returns
        -- nil from set_workspace_layout), so do not assert on them.
        zl.workspace_on_monitor(monitor.name, name)
        zl.set_workspace_persistent(name, config.enable_persistent_workspaces, monitor.name)
        zl.set_workspace_layout(name, "scrolling", 0.5, 1)
    end
    local last = first + config.workspace_count - 1
    if config.keep_focused and previous and previous >= first and previous <= last then
        zl.workspace_on_monitor(monitor.name, tostring(previous))
    else
        zl.workspace_on_monitor(monitor.name, tostring(first))
    end
end

-- layout_info() returns a JSON string, not a table — check it as a string.
local function ensure_scrolling()
    local info = zl.layout_info()
    if type(info) ~= "string" or not info:find('"layout":"scrolling"', 1, true) then
        zl.set_layout("scrolling", 0.5)
    end
end

local function map_all()
    for _, m in ipairs(monitors()) do map_monitor(m) end
end

local function output_removed(monitor)
    last_active[monitor.name] = monitor.active_workspace.name
    map_all()
end

-- --------------------------------------------------------------------------
-- Resolve target workspace name (per-monitor, numbered)
-- --------------------------------------------------------------------------
local function resolve(value)
    local monitor = assert(zl.monitor_info(zl.active_monitor_index()))
    local first = monitor_first(monitor.name)
    local current = tonumber(monitor.active_workspace.name) or first
    if value == "+1" or value == "-1" then
        local target = current + tonumber(value)
        local last = monitor_last(monitor.name)
        if config.enable_wrapping then
            if target < first then target = last end
            if target > last then target = first end
        else
            if target < first then target = first end
            if target > last then target = last end
        end
        return tostring(target)
    end
    local idx = assert(tonumber(value))
    assert(idx == math.floor(idx) and idx >= 1 and idx <= config.workspace_count,
        "workspace index out of range")
    return tostring(first + idx - 1)
end

-- --------------------------------------------------------------------------
-- Setup
-- --------------------------------------------------------------------------
function module.setup(value)
    assert(type(value) == "table", "split_workspaces.setup expects a table")
    assert(type(value.workspace_count) == "number"
        and value.workspace_count == math.floor(value.workspace_count)
        and value.workspace_count >= 1,
        "workspace_count must be a positive integer")
    value.monitor_priority = value.monitor_priority or {}
    assert(type(value.monitor_priority) == "table",
        "monitor_priority must be a table")
    local names = {}
    for _, name in ipairs(value.monitor_priority) do
        assert(type(name) == "string" and name ~= "" and not names[name],
            "monitor_priority entries must be unique names")
        names[name] = true
    end
    config = value
    slots = {}
    last_active = {}
    for i, name in ipairs(config.monitor_priority) do slots[name] = i end
    next_slot = #config.monitor_priority + 1
    if config.keep_focused == nil then config.keep_focused = true end
    if config.enable_persistent_workspaces == nil then
        config.enable_persistent_workspaces = true
    end
    zl.on("output_added", map_monitor)
    zl.on("output_removed", output_removed)
    zl.on("config_reloaded", function()
        for i = 0, zl.monitor_count() - 1 do
            local m = zl.monitor_info(i)
            if m then map_monitor(m) end
        end
        zl.set_layout("scrolling", 0.5)
    end)
end

-- --------------------------------------------------------------------------
-- Workspace switching (scrolling-aware)
-- --------------------------------------------------------------------------
function module.workspace(value)
    return function()
        return zl.workspace(resolve(value))
    end
end

function module.cycle_workspaces(direction)
    return module.workspace(direction == "prev" and "-1" or "+1")
end

-- --------------------------------------------------------------------------
-- Column movement within the same workspace (scrolling layout)
-- Moves the focused column left or right within the ribbon.
-- Uses zl.move_column which handles edge clamping automatically.
-- --------------------------------------------------------------------------
function module.move_column(direction)
    return function()
        ensure_scrolling()
        return zl.move_column(direction)
    end
end

-- --------------------------------------------------------------------------
-- Move focused column to a different workspace on the SAME monitor
-- Does NOT rely on win.focused; lets Zoolander use the focused window
-- by omitting the address parameter.
-- Ensures scrolling layout is active before attempting the move.
-- --------------------------------------------------------------------------
function module.move_column_to_workspace(value)
    return function()
        ensure_scrolling()
        local target = resolve(value)
        local monitor = assert(zl.monitor_info(zl.active_monitor_index()))
        local cur_ws = monitor.active_workspace.name
        local first = monitor_first(monitor.name)
        local last = monitor_last(monitor.name)
        local t = tonumber(target)
        if t < first then t = first end
        if t > last then t = last end
        target = tostring(t)
        if target == cur_ws then return false end

        -- Move the focused window to the target workspace.
        local moved = zl.move_window_workspace(target, false)

        -- Switch to target workspace so camera follows
        if moved then
            zl.workspace(target)
            -- v4.2: correct rearrange after the switch (focus may lag
            -- during the transition; see split_columns.lua v4.2)
            if _G.zl_split_heal then _G.zl_split_heal() end
        end

        return moved
    end
end

-- --------------------------------------------------------------------------
-- Move focused column to another monitor (explicit keybind only)
-- --------------------------------------------------------------------------
function module.move_column_to_monitor(direction)
    return function()
        local success = zl.move_column_to_monitor(direction)
        if success then
            zl.set_layout("scrolling", 0.5)
        end
        return success
    end
end

-- --------------------------------------------------------------------------
-- Move window to workspace (scrolling-aware, silent)
-- --------------------------------------------------------------------------
function module.move_to_workspace_silent(value)
    return function()
        local target = resolve(value)
        local current = assert(zl.monitor_info(zl.active_monitor_index()))
        local cur_ws = current.active_workspace.name
        local first = monitor_first(current.name)
        local last = monitor_last(current.name)
        local t = tonumber(target)
        if t < first then t = first end
        if t > last then t = last end
        target = tostring(t)
        if target == cur_ws then return false end
        return zl.move_window_workspace(target, false)
    end
end

-- --------------------------------------------------------------------------
-- Move window to workspace (scrolling-aware, with follow)
-- --------------------------------------------------------------------------
function module.move_to_workspace(value)
    return function()
        local target = resolve(value)
        local current = assert(zl.monitor_info(zl.active_monitor_index()))
        local cur_ws = current.active_workspace.name
        local first = monitor_first(current.name)
        local last = monitor_last(current.name)
        local t = tonumber(target)
        if t < first then t = first end
        if t > last then t = last end
        target = tostring(t)
        if target == cur_ws then return false end
        return zl.move_window_workspace(target, true)
    end
end

-- --------------------------------------------------------------------------
-- Grab rogue windows (outside mapped range)
-- --------------------------------------------------------------------------
function module.grab_rogue_windows()
    return function()
        local active = assert(zl.monitor_info(zl.active_monitor_index()))
        local mapped = {}
        for _, m in ipairs(monitors()) do
            local first = monitor_first(m.name)
            local last = monitor_last(m.name)
            for i = first, last do mapped[tostring(i)] = true end
        end
        for _, win in ipairs(zl.get_windows()) do
            if win.mapped and not win.workspace.special
                and not mapped[win.workspace.name] then
                zl.move_window_workspace(
                    active.active_workspace.name, false, win.address)
            end
        end
    end
end

-- --------------------------------------------------------------------------
-- Query helpers
-- --------------------------------------------------------------------------
function module.get_amount_of_workspaces()
    return config.workspace_count
end

function module.get_workspace_range(monitor_name)
    local first = monitor_first(monitor_name)
    return first, monitor_last(monitor_name)
end

-- Expose map_all for use in init.lua startup hook
module.map_all = map_all

return module
