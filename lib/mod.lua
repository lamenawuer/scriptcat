-- scriptcat: categorized script launcher (norns mod)
--
-- adds a "scriptcat" page under SYSTEM > MODS.
-- group your scripts into categories, launch them from there,
-- and manage the categories themselves (add / rename / move / delete).
--
-- controls
--   E2 / E3 : scroll
--   K3      : enter / load / toggle / confirm
--   K2      : back (exits at top level)
--
-- top screen:  categories (K3 = list scripts, K3 again = load)
--              "+ assign scripts"      tag scripts with categories
--              "+ manage categories"   add / rename / reorder / delete
--
-- text entry: E2 moves cursor, E3 changes character,
--             K2 deletes a character (cancels if empty), K3 confirms

local mod = require 'core/mods'

local DATA_DIR = _path.data .. "scriptcat/"
local DATA_FILE = DATA_DIR .. "categories.data"
local VERSION = 2
-- only used the first time (or if the data file is missing)
local DEFAULT_CATS = {
  "drone", "synth", "drums", "weird", "generative", "others",
}
-- folders that norns hides from SELECT, plus this mod itself
local HIDDEN = {
  crow = true, data = true, docs = true, lib = true,
  test = true, scriptcat = true,
}
local MAX_LEN = 14
local CHARSET = {}
for ch in ("abcdefghijklmnopqrstuvwxyz0123456789 -_"):gmatch(".") do
  table.insert(CHARSET, ch)
end

local data = nil
local m = {
  page = "cats", pos = 1,
  cat = nil, script = nil, target = nil,
  confirm = false, edit = nil, scripts = {}, remove_mode = false,
}

------------------------------------------------------------ data

local function default_data()
  local cats = {}
  for i, c in ipairs(DEFAULT_CATS) do cats[i] = c end
  return { version = VERSION, cats = cats, assign = {} }
end

local function load_data()
  if util.file_exists(DATA_FILE) then
    local ok, d = pcall(tab.load, DATA_FILE)
    if ok and type(d) == "table" and type(d.assign) == "table" then
            if type(d.cats) ~= "table" then d.cats = default_data().cats end
      d.version = VERSION
      return d
    end
  end
  return default_data()
end

local function save_data()
  util.make_dir(DATA_DIR)
  tab.save(data, DATA_FILE)
end

local function has_cat(name)
  for _, c in ipairs(data.cats) do
    if c == name then return true end
  end
  return false
end

local function in_cat(script, cat)
  local list = data.assign[script]
  if not list then return false end
  for _, c in ipairs(list) do
    if c == cat then return true end
  end
  return false
end

local function toggle_cat(script, cat)
  local list = data.assign[script] or {}
  local out, found = {}, false
  for _, c in ipairs(list) do
    if c == cat then found = true else table.insert(out, c) end
  end
  if not found then table.insert(out, cat) end
  data.assign[script] = out
  save_data()
end

local function add_cat(name)
  table.insert(data.cats, name)
  save_data()
end

local function rename_cat(old, new)
  for i, c in ipairs(data.cats) do
    if c == old then data.cats[i] = new end
  end
  for _, list in pairs(data.assign) do
    for i, c in ipairs(list) do
      if c == old then list[i] = new end
    end
  end
  save_data()
end

local function delete_cat(name)
  for i = #data.cats, 1, -1 do
    if data.cats[i] == name then table.remove(data.cats, i) end
  end
  for _, list in pairs(data.assign) do
    for i = #list, 1, -1 do
      if list[i] == name then table.remove(list, i) end
    end
  end
  save_data()
end

local function move_cat(name, dir)
  for i, c in ipairs(data.cats) do
    if c == name then
      local j = i + dir
      if j >= 1 and j <= #data.cats then
        data.cats[i], data.cats[j] = data.cats[j], data.cats[i]
        save_data()
      end
      return
    end
  end
end

------------------------------------------------------------ scripts

local function scan_scripts()
  local out = {}
  local entries = util.scandir(_path.code) or {}
  for _, d in ipairs(entries) do
    local name = (d:gsub("/$", ""))
    if not HIDDEN[name] and not name:find("scriptcat", 1, true)
        and util.file_exists(_path.code .. name .. "/" .. name .. ".lua") then
      table.insert(out, name)
    end
  end
  table.sort(out)
  return out
end

local function scripts_in_cat(cat)
  local out = {}
  for _, s in ipairs(m.scripts) do
    if in_cat(s, cat) then table.insert(out, s) end
  end
  return out
end

local function launch(name)
  local path = _path.code .. name .. "/" .. name .. ".lua"
  norns.script.load(path)
  -- leave the menu so the script's PLAY screen shows (best effort)
  pcall(function() _menu.set_mode(false) end)
end

------------------------------------------------------------ text entry

local function start_edit(mode, initial)
  local buf = {}
  for ch in (initial or ""):gmatch(".") do table.insert(buf, ch) end
  m.edit = { mode = mode, buf = buf, cur = #buf + 1, err = nil }
  m.page = "edit"
end

local function char_index(ch)
  for i, c in ipairs(CHARSET) do
    if c == ch then return i end
  end
  return 0
end

local function edit_enc(n, d)
  local e = m.edit
  d = d > 0 and 1 or -1
  if n == 2 then
    e.cur = util.clamp(e.cur + d, 1, math.min(#e.buf + 1, MAX_LEN))
  elseif n == 3 then
    local idx = char_index(e.buf[e.cur])
    idx = idx + d
    if idx < 1 then idx = #CHARSET end
    if idx > #CHARSET then idx = 1 end
    e.buf[e.cur] = CHARSET[idx]
  end
  e.err = nil
end

local function edit_key(n)
  local e = m.edit
  if n == 2 then
    if #e.buf == 0 then
      -- cancel
      m.edit = nil
      if e.mode == "new" then m.page, m.pos = "manage", 1
      else m.page, m.pos = "catmenu", 1 end
    else
      if e.cur <= #e.buf then table.remove(e.buf, e.cur)
      else table.remove(e.buf, #e.buf) end
      e.cur = util.clamp(e.cur, 1, #e.buf + 1)
    end
  elseif n == 3 then
    local name = table.concat(e.buf)
    name = name:gsub("^%s+", "")
    name = name:gsub("%s+$", "")
    if name == "" then
      e.err = "name is empty"
    elseif has_cat(name) and not (e.mode == "rename" and name == m.target) then
      e.err = "name already used"
    else
      if e.mode == "new" then
        add_cat(name)
        m.page, m.pos = "manage", #data.cats
      else
        if name ~= m.target then rename_cat(m.target, name) end
        m.target = name
        m.page, m.pos = "catmenu", 1
      end
      m.edit = nil
    end
  end
end

------------------------------------------------------------ lists

-- returns items, marks (marks are optional prefix strings)
local function current_list()
  if m.page == "cats" then
    local items = {}
    for _, c in ipairs(data.cats) do
      table.insert(items, c .. " (" .. #scripts_in_cat(c) .. ")")
    end
    table.insert(items, "+ assign scripts")
    table.insert(items, "+ manage categories")
    return items
  elseif m.page == "scripts" then
    local items, marks = scripts_in_cat(m.cat), {}
    local n = #items
    if n > 0 then
      for i = 1, n do marks[i] = m.remove_mode and "[-] " or "" end
      table.insert(items, m.remove_mode and "* done removing" or "* remove scripts")
    end
    return items, marks
  elseif m.page == "all" then
    return m.scripts
  elseif m.page == "assign" then
    local items, marks = {}, {}
    for i, c in ipairs(data.cats) do
      items[i] = c
      marks[i] = in_cat(m.script, c) and "[x] " or "[ ] "
    end
    return items, marks
  elseif m.page == "manage" then
    local items = {}
    for i, c in ipairs(data.cats) do items[i] = c end
    table.insert(items, "+ new category")
    return items
  elseif m.page == "catmenu" then
    return {
      "rename", "move up", "move down",
      m.confirm and "really delete? K3" or "delete",
    }
  end
  return {}
end

local function title()
  if m.page == "cats" then return "SCRIPTCAT"
  elseif m.page == "scripts" then
    return (m.remove_mode and "REMOVE: " or "") .. string.upper(m.cat)
  elseif m.page == "all" then return "ASSIGN: PICK SCRIPT"
  elseif m.page == "assign" then return m.script
  elseif m.page == "manage" then return "MANAGE CATEGORIES"
  elseif m.page == "catmenu" then return "EDIT: " .. m.target
  elseif m.page == "edit" then
    return m.edit.mode == "new" and "NEW CATEGORY" or "RENAME"
  end
  return ""
end

------------------------------------------------------------ menu api

m.init = function()
  data = load_data()
  m.scripts = scan_scripts()
  m.page, m.pos, m.confirm, m.edit, m.remove_mode = "cats", 1, false, nil, false
end

m.deinit = function() end

m.enc = function(n, d)
  if m.page == "edit" then
    edit_enc(n, d)
    mod.menu.redraw()
    return
  end
  if n == 2 or n == 3 then
    local items = current_list()
    m.pos = util.clamp(m.pos + (d > 0 and 1 or -1), 1, math.max(1, #items))
    m.confirm = false
    mod.menu.redraw()
  end
end

m.key = function(n, z)
  if z ~= 1 then return end

  if m.page == "edit" then
    edit_key(n)
    mod.menu.redraw()
    return
  end

  if n == 2 then
    if m.page == "cats" then
      mod.menu.exit()
      return
    elseif m.page == "scripts" or m.page == "all" or m.page == "manage" then
      m.remove_mode = false
      m.page, m.pos = "cats", 1
    elseif m.page == "assign" then
      m.page, m.pos = "all", 1
    elseif m.page == "catmenu" then
      m.page, m.pos, m.confirm = "manage", 1, false
    end
    mod.menu.redraw()

  elseif n == 3 then
    local items = current_list()
    if m.page == "cats" then
      if m.pos == #data.cats + 1 then
        m.page, m.pos = "all", 1
      elseif m.pos == #data.cats + 2 then
        m.page, m.pos = "manage", 1
      elseif data.cats[m.pos] then
        m.cat = data.cats[m.pos]
        m.page, m.pos = "scripts", 1
      end
    elseif m.page == "scripts" then
      -- last entry is the remove-mode toggle
      if #items >= 2 and m.pos == #items then
        m.remove_mode = not m.remove_mode
      elseif items[m.pos] then
        if m.remove_mode then
          toggle_cat(items[m.pos], m.cat)
          local left = #scripts_in_cat(m.cat)
          if left == 0 then m.remove_mode = false end
          m.pos = util.clamp(m.pos, 1, math.max(1, left))
        else
          launch(items[m.pos])
          return
        end
      end
    elseif m.page == "all" then
      if items[m.pos] then
        m.script = items[m.pos]
        m.page, m.pos = "assign", 1
      end
    elseif m.page == "assign" then
      if data.cats[m.pos] then toggle_cat(m.script, data.cats[m.pos]) end
    elseif m.page == "manage" then
      if m.pos == #data.cats + 1 then
        start_edit("new", "")
      elseif data.cats[m.pos] then
        m.target = data.cats[m.pos]
        m.page, m.pos, m.confirm = "catmenu", 1, false
      end
    elseif m.page == "catmenu" then
      if m.pos == 1 then
        start_edit("rename", m.target)
      elseif m.pos == 2 then
        move_cat(m.target, -1)
      elseif m.pos == 3 then
        move_cat(m.target, 1)
      elseif m.pos == 4 then
        if m.confirm then
          delete_cat(m.target)
          m.page, m.pos, m.confirm = "manage", 1, false
        else
          m.confirm = true
        end
      end
    end
    mod.menu.redraw()
  end
end

local function draw_edit()
  local e = m.edit
  screen.level(15)
  screen.font_size(8)
  local str = table.concat(e.buf)
  screen.move(0, 30)
  screen.text(str)
  -- cursor underline
  local x = screen.text_extents(string.sub(str, 1, e.cur - 1))
  local ch = e.buf[e.cur] or "a"
  local w = screen.text_extents(ch)
  if w < 4 then w = 4 end
  screen.level(15)
  screen.move(x, 33)
  screen.line(x + w, 33)
  screen.stroke()
  if e.err then
    screen.level(10)
    screen.move(0, 46)
    screen.text(e.err)
  end
  screen.level(4)
  screen.move(0, 56)
  screen.text("E2 cursor  E3 char")
  screen.move(0, 63)
  screen.text("K2 delete  K3 ok")
end

m.redraw = function()
  screen.clear()
  screen.font_size(8)
  screen.level(4)
  screen.move(0, 8)
  screen.text(title())

  if m.page == "edit" then
    draw_edit()
    screen.update()
    return
  end

  local items, marks = current_list()
  if #items == 0 then
    screen.level(4)
    screen.move(0, 30)
    screen.text("(empty)")
  else
    local first = util.clamp(m.pos - 2, 1, math.max(1, #items - 4))
    for i = 0, 4 do
      local idx = first + i
      if items[idx] then
        screen.level(idx == m.pos and 15 or 4)
        screen.move(0, 22 + i * 10)
        screen.text((marks and marks[idx] or "") .. items[idx])
      end
    end
  end
  screen.update()
end

mod.menu.register(mod.this_name, m)
