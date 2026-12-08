-- tab_groups.lua — native tab-group consume/expel (zero assumptions)
--
-- NOTE: Super+[ and Super+] are reserved for split_columns.lua — the binds
--       that used them here were removed so the two modules can never
--       double-fire (Zoolander runs ALL binds that match a combination).
--       If you want native tab groups instead of split_columns, comment
--       out the split_columns binds first, then restore these.
--
--   Super+Alt+Left/Right  step through the tabs of the current group.
--
-- These are documented layout actions; they work in scrolling, dwindle,
-- master_stack, grid, spiral and monocle. The difference from
-- split_columns.lua: grouped windows are HIDDEN TABS — only the front tab
-- shows, at full height. Consume/expel semantics match, geometry does not.
--
-- Mouse equivalents that work natively with no config at all:
--   * drag a tab >= 8px off its bar -> takes it out of the group
--   * drop a dragged tile onto another group's bar -> joins that group
--   * scroll over a bar -> steps through its tabs

local L = zl.MOD_LOGO

-- Title bar above each group. Off by default; set false if you dislike it.
zl.set_tab_bar(true)

zl.bind(L + zl.MOD_ALT, zl.KEY_LEFT, function()
    return zl.layout("group_cycle", -1)
end)

zl.bind(L + zl.MOD_ALT, zl.KEY_RIGHT, function()
    return zl.layout("group_cycle", 1)
end)