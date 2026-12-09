-- Offline functional test for stack_columns.lua (v0.2.10 fixes).
-- Runs the real module against a stubbed zl compositor.

local MOD = STACK_MOD or "/home/cannonball/.config/zoolander/stack_columns.lua"

local wins, focus, wsid, join_group, osd_msgs, truncated_flag

local function reset()
  wins = {}
  focus = 0
  wsid = 1
  join_group = nil
  osd_msgs = {}
  truncated_flag = false
end

local function addwin(a, x, grp, front, floating, title)
  wins[#wins + 1] = { a = a, x = x, y = 0, w = 512, h = 1440,
                      grp = grp, front = front, floating = floating or false,
                      title = title }
end

local function info()
  local parts = {}
  for _, w in ipairs(wins) do
    local tab = ""
    if w.grp then
      tab = ',"tab":{"group":' .. w.grp .. ',"order":1'
        .. (w.front and ',"front":true' or '') .. '}'
    end
    parts[#parts + 1] = '{"a":' .. w.a
      .. ',"title":"' .. (w.title or "") .. '"'
      .. ',"geom":[' .. w.x .. ',0,' .. w.w .. ',' .. w.h .. ']'
      .. ',"floating":' .. (w.floating and "true" or "false")
      .. tab .. '}'
  end
  return '{"area":[0,0,2560,1440],"workspace":' .. wsid
    .. ',"focus":' .. focus
    .. ',"windows":[' .. table.concat(parts, ",") .. ']'
    .. (truncated_flag and ',"truncated":true' or '') .. '}'
end

zl = {}
zl.MOD_LOGO = 8
zl.bind = function() end
zl.layout_info = info
zl.on = function() end
zl.window_count = function() return #wins end
zl.exec_command = function(cmd) osd_msgs[#osd_msgs + 1] = cmd; return true end
zl.move_column = function() return true end
zl.move_column_to_monitor = function() return false end
zl.move_window_direction = function() return false end

zl.focus_direction = function(dir)
  local list = {}
  for _, w in ipairs(wins) do
    if not w.floating then list[#list + 1] = w end
  end
  table.sort(list, function(a, b) return a.x < b.x end)
  local fi
  for i, w in ipairs(list) do if w.a == focus then fi = i end end
  if not fi then return true end
  local ni = fi + (dir == "right" and 1 or -1)
  if ni >= 1 and ni <= #list then focus = list[ni].a end
  return true
end

zl.layout = function(action, arg)
  if action == "group_join" then
    -- compositor: the focused window joins the target group and becomes
    -- the FRONT tab; focus stays on it.
    for _, w in ipairs(wins) do
      if w.a == focus and w.grp == nil then
        w.grp = join_group
        w.front = true
      end
    end
    for _, w in ipairs(wins) do
      if w.a ~= focus and w.grp == join_group then w.front = false end
    end
    return "done"
  elseif action == "tab" then
    -- step tabs within the focused window's group; focus follows the
    -- new front tab (docs: zl.layout("tab", ±1)).
    local g
    for _, w in ipairs(wins) do
      if w.a == focus and w.grp then g = w.grp end
    end
    if not g then return "no_target" end
    local members = {}
    for _, w in ipairs(wins) do if w.grp == g then members[#members + 1] = w end end
    local fi = 1
    for i, m in ipairs(members) do if m.front then fi = i end end
    members[fi].front = false
    members[fi % #members + 1].front = true
    focus = members[fi % #members + 1].a
    return "done"
  elseif action == "group_remove" then
    for _, w in ipairs(wins) do
      if w.a == focus then w.grp = nil; w.front = false end
    end
    return "done"
  end
  return "done"
end

-- helpers over the stub state
local function grp_of(a)
  for _, w in ipairs(wins) do if w.a == a then return w.grp end end
end
local function front_addr(g)
  for _, w in ipairs(wins) do if w.grp == g and w.front then return w.a end end
  return nil
end

local results = {}
local function check(name, ok, got)
  results[#results + 1] = (ok and "PASS  " or "FAIL  ") .. name
    .. (ok and "" or ("   got: " .. tostring(got)))
end

function RUN()
  -- s0: parse sanity — new tab pattern, title capture, truncated capture
  reset()
  addwin(100, 0, 1, true)
  addwin(101, 512, 1, false)
  addwin(200, 1536, 2, true)
  addwin(201, 2048, 2, false)
  addwin(102, 1024, nil, false, false, "Rogue One")
  local sc = assert(dofile(MOD))
  local d = sc.parse()
  check("s0 parse: 5 windows", d and #d.wins == 5, d and #d.wins)
  check("s0 parse: tab groups 1/2", d.wins[1].tab_group == 1 and d.wins[3].tab_group == 2,
        d.wins[1].tab_group)
  check("s0 parse: title captured", d.wins[5].title == "Rogue One", d.wins[5].title)
  check("s0 parse: truncated=false", d.truncated == false, d.truncated)

  -- s0b: key-order-insensitive tab pattern (old pattern needed "group" first)
  local saved_info = zl.layout_info
  zl.layout_info = function()
    return '{"area":[0,0,2560,1440],"workspace":1,"focus":7,'
      .. '"windows":[{"a":7,"geom":[0,0,512,1440],"floating":false,'
      .. '"tab":{"front":true,"group":3,"order":1}}]}'
  end
  local db = sc.parse()
  check("s0b reordered tab keys parsed", db.wins[1].tab_group == 3 and db.wins[1].tab_front,
        tostring(db.wins[1].tab_group))
  zl.layout_info = saved_info

  -- s1: TWO groups; anchor B in g1; push C into g1.
  -- Old code counted members across ALL groups (5) and cycled 6 times,
  -- wrapping PAST the anchor; new code counts g1 only (3) and stops ON it.
  reset()
  addwin(100, 0, 1, true)       -- A, front of g1
  addwin(101, 512, 1, false)    -- B (anchor)
  addwin(200, 1536, 2, true)    -- D, front of g2
  addwin(201, 2048, 2, false)   -- E
  addwin(102, 1024, nil, false, false, "Rogue One")
  local s1 = assert(dofile(MOD))
  focus = 101
  check("s1 tag anchor", s1.tag() == true)
  check("s1 tag registered", s1.state() == "ws1:tag 101", s1.state())
  focus = 102
  join_group = 1
  check("s1 push ok", s1.push() == true)
  check("s1 C joined g1", grp_of(102) == 1, grp_of(102))
  check("s1 ANCHOR B is front after push", front_addr(1) == 101, front_addr(1))
  check("s1 g2 untouched (D still front)", front_addr(2) == 200, front_addr(2))

  -- s2: single group, anchor is the MIDDLE member (the pure table-vs-number
  -- bug: `f == anchor` never matched, so the loop wrapped past the anchor).
  reset()
  addwin(100, 0, 1, false)      -- A
  addwin(101, 512, 1, true)     -- B front (anchor)
  addwin(102, 1024, nil, false, false, "Mid")
  local s2 = assert(dofile(MOD))
  focus = 101
  s2.tag()
  focus = 102
  join_group = 1
  s2.push()
  check("s2 ANCHOR B front (middle anchor)", front_addr(1) == 101, front_addr(1))

  -- s3: truncated snapshot must NOT prune tags; a real closure must
  reset()
  addwin(100, 0, nil, false)
  addwin(101, 512, nil, false)
  addwin(102, 1024, nil, false)
  local s3 = assert(dofile(MOD))
  focus = 101
  s3.tag()
  local full = wins
  wins = { full[1], full[3] }   -- B missing from the snapshot
  truncated_flag = true
  local dt = s3.parse()
  check("s3 parse sees truncated", dt.truncated == true, dt.truncated)
  s3.stack_dump()               -- triggers prune
  check("s3 truncated snapshot keeps tag", s3.state() == "ws1:tag 101", s3.state())
  wins = full                   -- complete snapshot again
  truncated_flag = false
  s3.stack_dump()
  check("s3 complete snapshot keeps tag", s3.state() == "ws1:tag 101", s3.state())
  wins = { full[1], full[3] }   -- B genuinely gone now
  s3.stack_dump()
  check("s3 real closure prunes tag", s3.state() == "(empty)", s3.state())

  -- s4: floating window cannot be an anchor
  reset()
  addwin(100, 0, nil, false)
  addwin(300, 512, nil, false, true, "Floaty")
  local s4 = assert(dofile(MOD))
  focus = 300
  local r4 = s4.tag()
  check("s4 floating tag refused", r4 == false, r4)
  check("s4 no tag registered", s4.state() == "(empty)", s4.state())

  -- s5: eject — front tab removed, OSD names it, anchor tag cleared on
  -- anchor-eject, focus swept onto the surviving front tab
  reset()
  addwin(100, 0, 1, false, false, "Aardvark")
  addwin(101, 512, 1, true, false, "Bobcat")
  addwin(102, 1024, nil, false, false, "Rogue One")
  local s5 = assert(dofile(MOD))
  focus = 101
  s5.tag()
  focus = 102
  join_group = 1
  s5.push()                     -- front = Bobcat(101), focus = Rogue(102)
  osd_msgs = {}
  check("s5 eject ok", s5.eject() == true)
  check("s5 front tab left group", grp_of(101) == nil, grp_of(101))
  local named = false
  for _, m in ipairs(osd_msgs) do
    if m:find("Ejected Bobcat", 1, true) then named = true end
  end
  check("s5 OSD names the window", named, table.concat(osd_msgs, " | "))
  check("s5 anchor tag cleared on anchor-eject", s5.state() == "(empty)", s5.state())
  check("s5 focus swept to survivor front", focus == 100, focus)

  -- s6: cycle() stays context-aware
  reset()
  addwin(100, 0, 1, true)       -- A front
  addwin(101, 512, 1, false)    -- B
  addwin(102, 1024, nil, false, false, "Lonely")
  local s6 = assert(dofile(MOD))
  focus = 100
  check("s6 cycle on member ok", s6.cycle(1) == true)
  check("s6 cycle rotated front", front_addr(1) == 101, front_addr(1))
  focus = 102
  check("s6 cycle on non-member refused", s6.cycle(1) == false)

  return table.concat(results, "\n")
end