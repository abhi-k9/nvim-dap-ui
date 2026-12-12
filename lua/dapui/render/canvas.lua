local M = {}

local api = vim.api

local util = require("dapui.util")
local config = require("dapui.config")
M.namespace = api.nvim_create_namespace("dapui")

-- Components compose a redraw in memory. Only render_buffer writes it to the
-- target buffer, so a component can discard stale async results by clearing valid.
---@class dapui.Canvas
---@field lines string[] Buffer text in display order
---@field matches table[] Highlight groups and spans accumulated by write()
---@field mappings table<dapui.Action, table<integer, function[]>> Callbacks by action and one-based row
---@field prompt? table Input prompt to install after writing the rows
---@field valid boolean
---@field expand_lines boolean
local Canvas = {}

---@type dapui.Action[]
local all_actions = {
  "expand",
  "open",
  "remove",
  "edit",
  "repl",
  "toggle",
  "watch",
  "yank",
  "yank_expression",
  "expand_all",
  "collapse_all",
  "filter",
  "refresh",
}

---@return dapui.Canvas
function Canvas:new()
  local mappings = {}
  for _, action in pairs(all_actions) do
    mappings[action] = {}
  end
  local canvas = {
    lines = { "" },
    matches = {},
    mappings = mappings,
    prompt = nil,
    valid = true,
    guards = {},
    actions = {},
    expand_lines = config.expand_lines,
  }
  setmetatable(canvas, self)
  self.__index = self
  return canvas
end

function Canvas:write(text, opts)
  if type(text) == "table" then
    for _, line in pairs(text) do
      if type(line) == "table" then
        self:write(line[1], line)
      else
        self:write(line)
      end
    end
    return
  end

  if type(text) ~= "string" then
    text = tostring(text)
  end
  opts = opts or {}
  local lines = text:find("\n", 1, true) and vim.split(text, "\r?\n") or { text }
  if #self.lines == 0 then
    self.lines = { "" }
  end
  for i, line in ipairs(lines) do
    local cur_line = self.lines[#self.lines]
    self.lines[#self.lines] = cur_line .. line
    if opts.group and #line > 0 then
      -- Store a one-based row and byte column plus a byte length. render_buffer
      -- converts this span to Neovim's zero-based, end-exclusive extmark range.
      self.matches[#self.matches + 1] = { opts.group, { #self.lines, #cur_line + 1, #line } }
    end
    if i < #lines then
      table.insert(self.lines, "")
    end
  end
end

function Canvas:line_width(line)
  line = line or self:length()
  return vim.fn.strdisplaywidth(self.lines[line] or "")
end

--- Remove the last line from state
function Canvas:remove_line()
  self.lines[#self.lines] = nil
end

function Canvas:reset()
  self.lines = {}
  self.matches = {}
  for _, action in pairs(vim.tbl_keys(self.mappings)) do
    self.mappings[action] = {}
  end
end

---Add a mapping for a specific line
---@param action dapui.Action
---@param callback function Callback for when mapping is used
---@param opts? table Optional extra arguments
-- Extra arguments currently accepts:
--   `line` Line to map to, defaults to last in state
function Canvas:add_mapping(action, callback, opts)
  opts = opts or {}
  local line = opts.line or self:length()
  if line == 0 then
    line = 1
  end
  self.mappings[action][line] = self.mappings[action][line] or {}
  self.mappings[action][line][#self.mappings[action][line] + 1] = callback
end

-- A row can outlive its frame or project while a newer render waits on DAP.
-- Check ownership both at publication time and when dispatching user input.
function Canvas:guard(check)
  self.guards[#self.guards + 1] = check
end

function Canvas:current()
  if not self.valid then
    return false
  end
  for _, check in ipairs(self.guards) do
    if not check() then
      return false
    end
  end
  return true
end

function Canvas:add_yank(value, expression, opts)
  local function yank(text)
    vim.fn.setreg(vim.v.register, text, "v")
  end
  if value then
    self:add_mapping("yank", function()
      yank(value)
    end, opts)
  end
  if expression then
    self:add_mapping("yank_expression", function()
      yank(expression)
    end, opts)
  end
end

-- Only filter the rows we have. Remap highlights and actions together so
-- filtering never requests more pages or changes what a row operates on.
function Canvas:filter(query)
  if not query or query == "" then
    return
  end
  local rows, lines, matches = {}, {}, {}
  for i, line in ipairs(self.lines) do
    if line:lower():find(query:lower(), 1, true) then
      lines[#lines + 1] = line
      rows[i] = #lines
    end
  end
  for _, match in ipairs(self.matches) do
    local row = rows[match[2][1]]
    if row then
      match[2][1] = row
      matches[#matches + 1] = match
    end
  end
  for action, mappings in pairs(self.mappings) do
    local filtered = {}
    for old, callbacks in pairs(mappings) do
      if rows[old] then
        filtered[rows[old]] = callbacks
      end
    end
    self.mappings[action] = filtered
  end
  if #lines == 0 then
    lines[1] = "No matches"
  end
  if self.prompt then
    lines[#lines + 1] = ""
  end
  self.lines, self.matches = lines, matches
end

function Canvas:set_prompt(text, callback, opts)
  opts = opts or {}
  self.prompt = { text = text, callback = callback, fill = opts.fill }
end

---Get the number of lines in state
function Canvas:length()
  return #self.lines
end

---Get the length of the longest line in state
function Canvas:width()
  local width = 0
  for _, line in pairs(self.lines) do
    width = math.max(width, vim.fn.strdisplaywidth(line))
  end
  return width
end

function Canvas:set_expand_lines(value)
  self.expand_lines = value
end

-- The keymaps and autocommands live as long as the buffer. Their dispatch
-- table is replaced even for identical text, since frame references can change.
local buffers = {}
local function attach(buffer, keys)
  local state = {}
  buffers[buffer] = state
  for _, action in ipairs(all_actions) do
    util.apply_mapping(keys[action] or {}, function(line)
      local canvas = state.canvas
      if not canvas or not canvas:current() then
        return
      end
      if canvas.actions[action] then
        return canvas.actions[action]()
      end
      local callbacks = canvas.mappings[action][line or vim.fn.line(".")]
      if not callbacks then
        util.notify("No " .. action .. " action for current line", vim.log.levels.INFO)
        return
      end
      for _, callback in ipairs(callbacks) do
        callback()
      end
    end, buffer, action)
  end
  api.nvim_create_autocmd("BufWipeout", {
    buffer = buffer,
    once = true,
    callback = function()
      buffers[buffer] = nil
    end,
  })
  api.nvim_create_autocmd({ "CursorMoved", "WinScrolled" }, {
    buffer = buffer,
    callback = function()
      if state.scheduled or not state.canvas or not state.canvas.expand_lines then
        return
      end
      state.scheduled = true
      vim.schedule(function()
        state.scheduled = false
        if buffers[buffer] == state and api.nvim_get_current_buf() == buffer then
          require("dapui.render.line_hover").show()
        end
      end)
    end,
  })
  api.nvim_create_autocmd("ExitPre", {
    buffer = buffer,
    callback = function()
      if state.canvas and state.canvas.prompt then
        vim.bo[buffer].modified = false
      end
    end,
  })
  return state
end

-- Repaint from the first changed row. A text edit outside the renderer
-- (for example a prompt submission) invalidates the saved prefix.
local function repaint(buffer, canvas, previous)
  local lines, matches = canvas.lines, canvas.matches
  local first = 1
  if previous then
    while lines[first] and lines[first] == previous.lines[first] do
      first = first + 1
    end
    local old = previous.matches
    for i = 1, math.max(#matches, #old) do
      local a, b = matches[i], old[i]
      if
        not a
        or not b
        or a[1] ~= b[1]
        or a[2][1] ~= b[2][1]
        or a[2][2] ~= b[2][2]
        or a[2][3] ~= b[2][3]
      then
        first = math.min(first, a and a[2][1] or math.huge, b and b[2][1] or math.huge)
        break
      end
    end
    if first > #lines and first > #previous.lines then
      return
    end
  end
  api.nvim_buf_clear_namespace(buffer, M.namespace, first - 1, -1)
  api.nvim_buf_set_lines(
    buffer,
    first - 1,
    -1,
    false,
    first == 1 and lines or vim.list_slice(lines, first)
  )
  for _, match in ipairs(matches) do
    local pos = match[2]
    if pos[1] >= first then
      api.nvim_buf_set_extmark(
        buffer,
        M.namespace,
        pos[1] - 1,
        pos[2] - 1,
        { end_col = pos[2] + pos[3] - 1, hl_group = match[1] }
      )
    end
  end
end

-- Prompt buffers submit a single line. Escape backslashes only in multiline
-- edits so a normal expression such as a Windows path is passed through.
local function escape(text)
  return (text:gsub("\\", "\\\\"):gsub("\n", "\\n"))
end

local function unescape(text)
  return (text:gsub("\\([\\n])", { n = "\n", ["\\"] = "\\" }))
end

function Canvas:render_buffer(buffer, action_keys)
  if not self:current() or not api.nvim_buf_is_loaded(buffer) then
    return false
  end
  local state = buffers[buffer] or attach(buffer, action_keys)
  local previous = state.canvas
  state.canvas = self
  if
    state.tick ~= api.nvim_buf_get_changedtick(buffer)
    or (previous and previous.prompt and previous.prompt.fill)
    or (previous and (not previous.prompt) ~= not self.prompt)
  then
    previous = nil
  end
  api.nvim_set_option_value("modifiable", true, { buf = buffer })
  local lines = self.lines
  repaint(buffer, self, previous)
  if self.prompt then
    api.nvim_set_option_value("buftype", "prompt", { buf = buffer })
    vim.fn.prompt_setprompt(buffer, self.prompt.text)
    local multiline = self.prompt.fill and self.prompt.fill:find("\n", 1, true)
    vim.fn.prompt_setcallback(buffer, function(value)
      vim.cmd("stopinsert")
      if self:current() then
        self.prompt.callback(multiline and unescape(value) or value)
      end
    end)
    if self.prompt.fill then
      -- The prompt owns the last line. Keep rendered rows and their mappings in place.
      local text = self.prompt.text .. (multiline and escape(self.prompt.fill) or self.prompt.fill)
      local row = #lines
      if row == 0 or lines[row] ~= "" then
        row = row + 1
      end
      api.nvim_buf_set_lines(buffer, row - 1, -1, false, { text })
      if api.nvim_get_current_buf() == buffer then
        local win = api.nvim_get_current_win()
        local tick = api.nvim_buf_get_changedtick(buffer)
        -- Enter insert mode after rendering, only if this edit still owns focus.
        vim.schedule(function()
          if
            api.nvim_get_current_win() == win
            and api.nvim_get_current_buf() == buffer
            and api.nvim_buf_get_changedtick(buffer) == tick
          then
            api.nvim_win_set_cursor(win, { row, #text })
            vim.cmd("startinsert!")
          end
        end)
      end
    end
    api.nvim_set_option_value("modified", false, { buf = buffer })
  else
    api.nvim_set_option_value("modifiable", false, { buf = buffer })
    api.nvim_set_option_value("buftype", "nofile", { buf = buffer })
  end
  state.tick = api.nvim_buf_get_changedtick(buffer)
  return true
end

--- @return dapui.Canvas
function M.new()
  return Canvas:new()
end

-- Each element keeps its own query across redraws and discards it on setup.
function M.filterable(element, redraw)
  local query
  function element.filter(text)
    query = text
    redraw()
  end
  return function(canvas)
    canvas.actions.filter = function()
      vim.ui.input({ prompt = "Filter rows: ", default = query or "" }, function(text)
        if text ~= nil then
          element.filter(text)
        end
      end)
    end
    canvas:filter(query)
  end
end

return M
