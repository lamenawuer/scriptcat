-- scriptcat 1.2: categorized script launcher (norns mod)
--
-- adds a "scriptcat" page under SYSTEM > MODS.
--
-- controls
--   E2          : scroll 1 item
--   E3          : jump (next/previous letter in script lists, 5 in others)
--   K3          : enter / load / toggle / confirm
--   K2          : back (exits at top level)
--   hold K2 + K3 on a script : show its description (K3 there loads it)
--
-- top screen
--   recent         last scripts you launched
--   <categories>   K3 = scripts in category (K3 on a script loads it)
--   + assign scripts, + manage categories, ? help (full how-to)
-- inside a category (last entries in the list)
--   * add scripts      tick scripts from your full list
--   * remove scripts   remove-mode: K3 on a script takes it out
--
-- data:   ~/dust/data/scriptcat/categories.data  (+ .bak backup of last session)
-- errors: shown on screen instead of breaking other mods (K3 = reset, K2 = exit)

local mod = require 'core/mods'

local DATA_DIR = _path.data .. "scriptcat/"
local DATA_FILE = DATA_DIR .. "categories.data"
local BAK_FILE = DATA_FILE .. ".bak"
local VERSION = 3
-- only used on a fresh install (no saved file)
local DEFAULT_CATS = {
  "drone", "synth", "drums", "weird", "generative", "others",
}
-- folders that norns hides from SELECT, plus this mod itself
local HIDDEN = {
  crow = true, data = true, docs = true, lib = true,
  test = true, scriptcat = true,
}
local MAX_LEN = 14       -- category name length
local MAX_RECENT = 8
local COLS = 24          -- text columns on screen
local CHARSET = {}
for ch in ("abcdefghijklmnopqrstuvwxyz0123456789 -_"):gmatch(".") do
  table.insert(CHARSET, ch)
end

local data = nil
local m = {
  page = "cats", pos = 1,
  cat = nil, recent = false, script = nil, target = nil,
  confirm = false, edit = nil, scripts = {}, remove_mode = false,
  info = nil, k2 = false, k2_used = false, err = nil,
}

------------------------------------------------------------ data

local function default_data()
  local cats = {}
  for i, c in ipairs(DEFAULT_CATS) do cats[i] = c end
  return { version = VERSION, cats = cats, assign = {}, recent = {} }
end

local function try_load(path)
  if util.file_exists(path) then
    local ok, d = pcall(tab.load, path)
    if ok and type(d) == "table" and type(d.assign) == "table" then
      return d
    end
  end
  return nil
end

local function load_data()
  local d = try_load(DATA_FILE)
  local from_main = d ~= nil
  d = d or try_load(BAK_FILE)   -- main file missing/corrupt: use backup
  if d then
    if type(d.cats) ~= "table" then d.cats = default_data().cats end
    if type(d.recent) ~= "table" then d.recent = {} end
    d.version = VERSION
    if from_main then
      -- keep a copy of what we started the session with
      pcall(function() util.make_dir(DATA_DIR) tab.save(d, BAK_FILE) end)
    end
    return d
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
  if type(data.last) == "table" and data.last.cat == old then
    data.last.cat = new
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

-- script keys: "folder" for folder/folder.lua, "folder/file" for other files
local function scan_scripts()
  local out = {}
  local entries = util.scandir(_path.code) or {}
  for _, d in ipairs(entries) do
    local folder = (d:gsub("/$", ""))
    if not HIDDEN[folder] and not folder:find("scriptcat", 1, true) then
      local files = util.scandir(_path.code .. folder .. "/") or {}
      local bases, has_main = {}, false
      for _, f in ipairs(files) do
        if f:sub(-4) == ".lua" then
          local base = f:sub(1, -5)
          table.insert(bases, base)
          if base == folder then has_main = true end
        end
      end
      if has_main then
        table.insert(out, folder)
      else
        for _, base in ipairs(bases) do
          table.insert(out, folder .. "/" .. base)
        end
      end
    end
  end
  table.sort(out)
  return out
end

local function script_path(key)
  if key:find("/", 1, true) then return _path.code .. key .. ".lua" end
  return _path.code .. key .. "/" .. key .. ".lua"
end

local function scripts_in_cat(cat)
  local out = {}
  for _, s in ipairs(m.scripts) do
    if in_cat(s, cat) then table.insert(out, s) end
  end
  return out
end

local function recent_scripts()
  local exists, out = {}, {}
  for _, s in ipairs(m.scripts) do exists[s] = true end
  for _, s in ipairs(data.recent) do
    if exists[s] then table.insert(out, s) end
  end
  return out
end

local function push_recent(key)
  local out = { key }
  for _, s in ipairs(data.recent) do
    if s ~= key and #out < MAX_RECENT then table.insert(out, s) end
  end
  data.recent = out
end

-- remember = {kind=, cat=, pos=} to reopen on this spot next time
local function launch(key, remember)
  push_recent(key)
  if remember then data.last = remember end
  save_data()
  norns.script.load(script_path(key))
  -- leave the menu so the script's PLAY screen shows (best effort)
  pcall(function() _menu.set_mode(false) end)
end

------------------------------------------------------------ description

local function wrap(text, out)
  text = text:gsub("\t", " ")
  text = text:gsub("%s+$", "")
  if text == "" then table.insert(out, "") return end
  while #text > COLS do
    local cut = COLS
    local sp = text:sub(1, COLS + 1):match("^.*()%s")
    if sp and sp > 8 then cut = sp - 1 end
    table.insert(out, text:sub(1, cut))
    text = text:sub(cut + 1)
    text = text:gsub("^%s+", "")
  end
  table.insert(out, text)
end

-- leading comment block of the script file, wrapped for the screen
local function describe(key)
  local raw = {}
  local ok, f = pcall(io.open, script_path(key), "r")
  if ok and f then
    local started = false
    for line in f:lines() do
      local text = line:match("^%s*%-%-+%s?(.*)$")
      if text then
        started = true
        table.insert(raw, text)
      elseif started or line:match("%S") then
        break
      end
      if #raw >= 40 then break end
    end
    f:close()
  end
  local out = {}
  for _, l in ipairs(raw) do wrap(l, out) end
  if #out == 0 then out = { "(no description)" } end
  return out
end

local function open_info(key)
  m.info = { key = key, lines = describe(key), scroll = 0,
             back = m.page, back_pos = m.pos }
  m.page = "info"
end

local HELP = {
  "HOW TO USE",
  "E2: scroll one item",
  "E3: jump to next letter in script lists, 5 items in other lists",
  "K3: open / load / tick",
  "K2: back (leaves at top screen)",
  "Hold K2 + K3 on a script: read its description",
  "",
  "TOP SCREEN",
  "recent: your last 8 launched scripts",
  "category: K3 opens it, K3 on a script loads it",
  "+ assign scripts: pick a script, tick its categories",
  "+ manage categories: add, rename, move, delete",
  "",
  "INSIDE A CATEGORY",
  "* add scripts: tick scripts to put in this category",
  "* remove scripts: K3 turns on remove mode, K3 on a script takes it out, K3 on done removing to finish",
  "Removing only changes the tag. The script stays on your norns.",
  "",
  "MANAGE CATEGORIES",
  "+ new category: type a name",
  "pick a category: rename, move up, move down, delete",
  "Deleting a category never deletes scripts. Only the category and its tags go.",
  "",
  "TEXT ENTRY",
  "E2 moves cursor, E3 changes letter, K2 deletes a letter (cancels when empty), K3 confirms",
  "",
  "IF AN ERROR SHOWS",
  "K3 resets to the top screen, K2 leaves the menu",
  "",
  "SAVED DATA",
  "dust/data/scriptcat/categories.data",
  "and a backup of last session: categories.data.bak",
}

local function open_help()
  local lines = {}
  for _, l in ipairs(HELP) do wrap(l, lines) end
  m.info = { key = "HELP", lines = lines, scroll = 0, help = true,
             back = m.page, back_pos = m.pos }
  m.page = "info"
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

local function cats_entries()
  local e = { { label = "recent (" .. #recent_scripts() .. ")", kind = "recent" } }
  for _, c in ipairs(data.cats) do
    table.insert(e, { label = c .. " (" .. #scripts_in_cat(c) .. ")",
                      kind = "cat", name = c })
  end
  table.insert(e, { label = "+ assign scripts", kind = "assign" })
  table.insert(e, { label = "+ manage categories", kind = "manage" })
  table.insert(e, { label = "? help", kind = "help" })
  return e
end

-- number of real script rows on the "scripts" page
local function scripts_count()
  if m.recent then return #recent_scripts() end
  return #scripts_in_cat(m.cat)
end

-- returns items, marks (marks are optional prefix strings)
local function current_list()
  if m.page == "cats" then
    local items = {}
    for _, e in ipairs(cats_entries()) do table.insert(items, e.label) end
    return items
  elseif m.page == "scripts" then
    if m.recent then return recent_scripts() end
    local items, marks = scripts_in_cat(m.cat), {}
    local n = #items
    for i = 1, n do marks[i] = m.remove_mode and "[-] " or "" end
    table.insert(items, "* add scripts")
    if n > 0 then
      table.insert(items, m.remove_mode and "* done removing" or "* remove scripts")
    end
    return items, marks
  elseif m.page == "all" then
    return m.scripts
  elseif m.page == "addpick" then
    local marks = {}
    for i, s in ipairs(m.scripts) do
      marks[i] = in_cat(s, m.cat) and "[x] " or "[ ] "
    end
    return m.scripts, marks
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
      m.confirm and "sure? scripts stay" or "delete category",
    }
  end
  return {}
end

local function title()
  if m.page == "cats" then return "SCRIPTCAT 1.1"
  elseif m.page == "scripts" then
    if m.recent then return "RECENT" end
    return (m.remove_mode and "REMOVE: " or "") .. string.upper(m.cat)
  elseif m.page == "all" then return "ASSIGN: PICK SCRIPT"
  elseif m.page == "addpick" then return "ADD TO: " .. string.upper(m.cat)
  elseif m.page == "assign" then return m.script
  elseif m.page == "manage" then return "MANAGE CATEGORIES"
  elseif m.page == "catmenu" then return "EDIT: " .. m.target
  elseif m.page == "edit" then
    return m.edit.mode == "new" and "NEW CATEGORY" or "RENAME"
  elseif m.page == "info" then return m.info.key
  end
  return ""
end

-- script under the cursor (for the hold-K2 description), or nil
local function selected_script()
  if m.page == "scripts" then
    if m.pos <= scripts_count() then return (current_list())[m.pos] end
  elseif m.page == "all" or m.page == "addpick" then
    return m.scripts[m.pos]
  end
  return nil
end

local function is_script_list()
  if m.page == "all" or m.page == "addpick" then return true end
  return m.page == "scripts" and not m.recent
end

local function first_letter(items, i)
  return (items[i] or ""):sub(1, 1):lower()
end

-- next / previous letter group in an alphabetical list
local function letter_jump(items, pos, dir)
  local n = #items
  if dir > 0 then
    local c = first_letter(items, pos)
    local j = pos + 1
    while j <= n and first_letter(items, j) == c do j = j + 1 end
    return math.min(j, n)
  end
  local j = pos - 1
  if j < 1 then return 1 end
  local c = first_letter(items, j)
  while j > 1 and first_letter(items, j - 1) == c do j = j - 1 end
  return j
end

------------------------------------------------------------ navigation

local function go_back()
  if m.page == "cats" then
    mod.menu.exit()
    return
  elseif m.page == "scripts" or m.page == "all" or m.page == "manage" then
    m.remove_mode = false
    m.recent = false
    m.page, m.pos = "cats", 1
  elseif m.page == "addpick" then
    m.page, m.pos = "scripts", 1
  elseif m.page == "assign" then
    m.page, m.pos = "all", 1
  elseif m.page == "catmenu" then
    m.page, m.pos, m.confirm = "manage", 1, false
  elseif m.page == "info" then
    m.page, m.pos = m.info.back, m.info.back_pos
    m.info = nil
  end
end

local function remember_here(pos)
  return { kind = m.recent and "recent" or "cat", cat = m.cat or "", pos = pos }
end

------------------------------------------------------------ handlers

local function do_init()
  data = load_data()
  m.scripts = scan_scripts()
  m.page, m.pos, m.confirm, m.edit = "cats", 1, false, nil
  m.remove_mode, m.recent, m.cat, m.info = false, false, nil, nil
  m.k2, m.k2_used = false, false
  -- reopen where the last launch happened
  local last = data.last
  if type(last) == "table" then
    if last.kind == "recent" then
      m.page, m.recent = "scripts", true
    elseif last.kind == "cat" and type(last.cat) == "string"
        and has_cat(last.cat) then
      m.page, m.cat = "scripts", last.cat
    end
    if m.page == "scripts" then
      m.pos = util.clamp(tonumber(last.pos) or 1, 1,
                         math.max(1, #current_list()))
    end
  end
end

local function do_enc(n, d)
  if m.page == "edit" then
    edit_enc(n, d)
    return
  end
  local dir = d > 0 and 1 or -1
  if m.page == "info" then
    local step = (n == 3) and 3 or 1
    m.info.scroll = util.clamp(m.info.scroll + dir * step, 0,
                               math.max(0, #m.info.lines - 5))
    return
  end
  if n ~= 2 and n ~= 3 then return end
  local items = current_list()
  if n == 2 then
    m.pos = m.pos + dir
  elseif is_script_list() then
    m.pos = letter_jump(items, m.pos, dir)
  else
    m.pos = m.pos + dir * 5
  end
  m.pos = util.clamp(m.pos, 1, math.max(1, #items))
  m.confirm = false
end

local function do_k3()
  local items = current_list()

  if m.page == "cats" then
    local e = cats_entries()[m.pos]
    if not e then return end
    if e.kind == "recent" then
      m.recent, m.cat = true, nil
      m.page, m.pos = "scripts", 1
    elseif e.kind == "cat" then
      m.recent, m.cat = false, e.name
      m.page, m.pos = "scripts", 1
    elseif e.kind == "assign" then
      m.page, m.pos = "all", 1
    elseif e.kind == "manage" then
      m.page, m.pos = "manage", 1
    elseif e.kind == "help" then
      open_help()
    end

  elseif m.page == "scripts" then
    local n = scripts_count()
    if m.pos <= n then
      if m.remove_mode then
        toggle_cat(items[m.pos], m.cat)
        local left = scripts_count()
        if left == 0 then m.remove_mode = false end
        m.pos = util.clamp(m.pos, 1, math.max(1, #current_list()))
      else
        launch(items[m.pos], remember_here(m.pos))
      end
    elseif m.pos == n + 1 then
      m.page, m.pos = "addpick", 1
    elseif m.pos == n + 2 then
      m.remove_mode = not m.remove_mode
    end

  elseif m.page == "addpick" then
    if items[m.pos] then toggle_cat(items[m.pos], m.cat) end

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

  elseif m.page == "info" then
    if m.info.help then return end
    local back = m.info.back
    local key, pos = m.info.key, m.info.back_pos
    launch(key, back == "scripts" and remember_here(pos) or nil)
  end
end

local function do_key(n, z)
  -- text entry reacts on press only
  if m.page == "edit" then
    if z == 1 then edit_key(n) end
    return
  end

  if n == 2 then
    if z == 1 then
      m.k2, m.k2_used = true, false
    elseif m.k2 then
      -- back happens on release, unless K2 was used as a modifier
      m.k2 = false
      if not m.k2_used then go_back() end
    end
    return
  end

  if z ~= 1 or n ~= 3 then return end

  if m.k2 then
    -- hold K2 + K3: show the script's description
    local key = selected_script()
    if key then
      m.k2_used = true
      open_info(key)
    end
    return
  end

  do_k3()
end

------------------------------------------------------------ error guard

local function set_error(where, err)
  err = tostring(err)
  local short = err:gsub("^[^:]*/", "")
  m.err = where .. ": " .. short
  print("scriptcat error in " .. m.err)
end

local function safe_redraw()
  pcall(mod.menu.redraw)
end

------------------------------------------------------------ menu api

m.init = function()
  m.err = nil
  local ok, err = pcall(do_init)
  if not ok then
    data = data or default_data()
    m.scripts = m.scripts or {}
    m.page, m.pos = "cats", 1
    set_error("init", err)
  end
end

m.deinit = function() end

m.enc = function(n, d)
  if m.err then return end
  local ok, err = pcall(do_enc, n, d)
  if not ok then set_error("enc", err) end
  safe_redraw()
end

m.key = function(n, z)
  if m.err then
    -- error screen: K3 resets to the top screen, K2 leaves the menu
    if z == 1 and n == 3 then
      m.err = nil
      m.page, m.pos, m.recent, m.cat, m.info, m.edit = "cats", 1, false, nil, nil, nil
      m.remove_mode, m.confirm, m.k2 = false, false, false
    elseif z == 1 and n == 2 then
      m.err = nil
      pcall(mod.menu.exit)
      return
    end
    safe_redraw()
    return
  end
  local ok, err = pcall(do_key, n, z)
  if not ok then set_error("key", err) end
  safe_redraw()
end

------------------------------------------------------------ drawing

local function draw_edit()
  local e = m.edit
  screen.level(15)
  screen.font_size(8)
  local str = table.concat(e.buf)
  screen.move(0, 30)
  screen.text(str)
  local x = screen.text_extents(string.sub(str, 1, e.cur - 1))
  local ch = e.buf[e.cur] or "a"
  local w = screen.text_extents(ch)
  if w < 4 then w = 4 end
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

local function draw_info()
  local lines = m.info.lines
  screen.level(4)
  screen.move(0, 8)
  screen.text(m.info.key)
  for i = 0, 4 do
    local l = lines[m.info.scroll + 1 + i]
    if l then
      screen.level(12)
      screen.move(0, 22 + i * 10)
      screen.text(l)
    end
  end
  if #lines > 5 then
    screen.level(4)
    screen.move(96, 8)
    screen.text(tostring(m.info.scroll + 1) .. "/" .. #lines)
  end
end

local function draw_error()
  screen.level(15)
  screen.font_size(8)
  screen.move(0, 8)
  screen.text("SCRIPTCAT ERROR")
  local out = {}
  wrap(m.err, out)
  for i = 1, math.min(4, #out) do
    screen.level(10)
    screen.move(0, 8 + i * 10)
    screen.text(out[i])
  end
  screen.level(4)
  screen.move(0, 63)
  screen.text("K3 reset   K2 exit")
end

local function draw_all()
  screen.clear()
  screen.font_size(8)

  if m.err then
    draw_error()
    screen.update()
    return
  end

  if m.page == "edit" then
    screen.level(4)
    screen.move(0, 8)
    screen.text(title())
    draw_edit()
    screen.update()
    return
  end

  if m.page == "info" then
    draw_info()
    screen.update()
    return
  end

  screen.level(4)
  screen.move(0, 8)
  screen.text(title())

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

m.redraw = function()
  local ok, err = pcall(draw_all)
  if not ok then
    -- drawing itself failed: fall back to a bare error screen
    m.err = m.err or ("draw: " .. tostring(err):gsub("^[^:]*/", ""))
    pcall(function()
      screen.clear()
      screen.level(15)
      screen.move(0, 10)
      screen.text("scriptcat draw error")
      screen.move(0, 20)
      screen.text("K2 exit")
      screen.update()
    end)
  end
end

local ok, err = pcall(mod.menu.register, mod.this_name, m)
if not ok then print("scriptcat: could not register menu: " .. tostring(err)) end
