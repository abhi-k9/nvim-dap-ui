local config = require("dapui.config")
local nio = require("nio")
local source = require("dapui.source")

local M = {}

local api = nio.api

local render_tasks = {}
local generation = 0

function M.stop_render_tasks()
  generation = generation + 1
  for _, task in ipairs(render_tasks) do
    task.cancel()
  end
  render_tasks = {}
end

-- Start a worker only on the first visible redraw. Further requests coalesce
-- while DAP is pending. A delayed callback from a previous setup cannot
-- resurrect its worker after stop_render_tasks().
function M.create_render_loop(render, visible)
  local owner = generation
  local event
  local function worker()
    while true do
      event.wait()
      event.clear()
      if not visible or visible() then
        xpcall(render, function(msg)
          M.notify("Rendering failed: " .. debug.traceback(tostring(msg), 1), vim.log.levels.WARN)
        end)
      end
      nio.sleep(10)
    end
  end
  return function()
    if generation ~= owner or (visible and not visible()) then
      return
    end
    if not event then
      event = nio.control.event()
      render_tasks[#render_tasks + 1] = nio.run(worker)
    end
    event.set()
  end
end

function M.get_current_expr()
  if nio.fn.mode() == "v" then
    local start = nio.fn.getpos("v")
    local finish = nio.fn.getpos(".")
    local lines = M.get_selection(start, finish)
    return table.concat(lines, "\n")
  end
  return nio.fn.expand("<cexpr>")
end

-- A name is a label, never evidence of ownership. bufnr(name) also matches
-- ordinary files by substring. Only release buffers allocated by this getter.
local owned = setmetatable({}, { __mode = "k" })

function M.create_buffer(name, options)
  local function get()
    local buf = owned[get]
    if buf and api.nvim_buf_is_loaded(buf) then
      return buf
    end
    buf = api.nvim_create_buf(false, true)
    owned[get] = buf
    if name ~= "" then
      -- Leave the scratch buffer unnamed if even our unique URI is taken.
      pcall(api.nvim_buf_set_name, buf, ("dapui://%d/%s"):format(buf, name))
    end
    for opt, value in pairs(vim.tbl_extend("keep", options or {}, { modifiable = false })) do
      api.nvim_set_option_value(opt, value, { buf = buf })
    end
    return buf
  end
  return get
end

function M.release_buffer(get)
  local buf = owned[get]
  owned[get] = nil
  if buf and vim.api.nvim_buf_is_valid(buf) and vim.bo[buf].buftype ~= "terminal" then
    vim.api.nvim_buf_delete(buf, { force = true })
  end
end

function M.round(num)
  if num < math.floor(num) + 0.5 then
    return math.floor(num)
  else
    return math.ceil(num)
  end
end

function M.notify(msg, level, opts)
  return vim.schedule_wrap(vim.notify)(
    msg,
    level or vim.log.levels.INFO,
    vim.tbl_extend("keep", opts or {}, {
      title = "nvim-dap-ui",
      icon = "",
      on_open = function(win)
        vim.api.nvim_set_option_value(
          "filetype",
          "markdown",
          { buf = vim.api.nvim_win_get_buf(win) }
        )
      end,
    })
  )
end

M.is_uri = source.is_uri

local function set_opts(win, opts)
  for opt, value in pairs(opts) do
    api.nvim_set_option_value(opt, value, { win = win, scope = "local" })
  end
end

function M.select_win()
  if config.select_window then
    return config.select_window()
  end
  local windows = vim.tbl_filter(function(win)
    if api.nvim_win_get_config(win).relative ~= "" then
      return false
    end
    local buf = api.nvim_win_get_buf(win)
    return api.nvim_get_option_value("buftype", { buf = buf }) == ""
  end, api.nvim_tabpage_list_wins(0))

  if #windows < 2 then
    return windows[1]
  end

  local overwritten_opts = {}
  local laststatus = vim.o.laststatus
  vim.o.laststatus = 2

  for i, win in ipairs(windows) do
    overwritten_opts[win] = {
      statusline = api.nvim_get_option_value("statusline", { win = win, scope = "local" }),
      winhl = api.nvim_get_option_value("winhl", { win = win, scope = "local" }),
    }
    set_opts(win, {
      statusline = "%=" .. string.char(64 + i) .. "%=",
      winhl = ("StatusLine:%s,StatusLineNC:%s"):format("DapUIWinSelect", "DapUIWinSelect"),
    })
  end

  vim.cmd("redrawstatus!")
  local index, char
  local ESC, CTRL_C = 27, 22
  print("Select window: ")
  pcall(function()
    while char ~= ESC and char ~= CTRL_C and not windows[index] do
      char = vim.fn.getchar()
      if type(char) == "number" then
        if char >= 65 and char <= 90 then
          -- Upper to lower case
          char = char + 32
        end
        index = char - 96
      end
    end
  end)

  for win, opts in pairs(overwritten_opts) do
    pcall(set_opts, win, opts)
  end

  vim.o.laststatus = laststatus
  vim.cmd("normal! :")

  return windows[index]
end

function M.open_buf(bufnr, line, column, valid)
  if not api.nvim_buf_is_loaded(bufnr) or (line and line > api.nvim_buf_line_count(bufnr)) then
    return false
  end
  local function set_win_pos(win)
    if line then
      api.nvim_win_set_cursor(win, { line, column })
    end
    pcall(api.nvim_set_current_win, win)
  end

  for _, win in pairs(api.nvim_tabpage_list_wins(0)) do
    if api.nvim_win_get_buf(win) == bufnr then
      set_win_pos(win)
      return true
    end
  end

  local success, win = pcall(M.select_win)
  if not success or not win or (valid and not valid()) then
    return false
  end
  api.nvim_win_set_buf(win, bufnr)
  if api.nvim_win_get_buf(win) ~= bufnr then
    return false
  end
  set_win_pos(win)
  return true
end

function M.get_selection(start, finish)
  return vim.fn.getregion(start, finish, { exclusive = vim.o.selection == "exclusive" })
end

function M.apply_mapping(mappings, func, buffer, label)
  for _, key in pairs(mappings) do
    if type(func) ~= "string" then
      vim.api.nvim_buf_set_keymap(
        buffer,
        "n",
        key,
        "",
        { noremap = true, callback = func, nowait = true, desc = label }
      )
    else
      vim.api.nvim_buf_set_keymap(
        buffer,
        "n",
        key,
        func,
        { noremap = true, nowait = true, desc = label }
      )
    end
  end
end

function M.pretty_name(path)
  if M.is_uri(path) then
    path = source.name(path) or path
  end
  return vim.fn.fnamemodify(path, ":t")
end

function M.format_error(err)
  if type(err) ~= "table" then
    return tostring(err)
  end
  local body = err.body or {}
  local detail = body.error or {}
  if type(detail) ~= "table" or not detail.format then
    return body.message or err.message or "Unknown adapter error"
  end
  -- A table replacement preserves literal percentages and never interprets
  -- one substituted value as a second template.
  return (detail.format:gsub("{([^{}]+)}", detail.variables or {}))
end

function M.partial(func, ...)
  local args = vim.F.pack_len(...)
  return function(...)
    local final = {}
    for i = 1, args.n do
      final[i] = args[i]
    end
    for i = 1, select("#", ...) do
      final[args.n + i] = select(i, ...)
    end
    return func(unpack(final, 1, args.n + select("#", ...)))
  end
end

function M.send_to_repl(expression)
  nio.run(function()
    local repl = require("dapui").elements.repl
    local buf = repl.buffer()
    local win = vim.fn.bufwinid(buf)
    if win == -1 then
      local position = { line = vim.fn.screenrow(), col = vim.fn.screencol() }
      win =
        require("dapui.windows").open_float("repl", repl, position, repl.float_defaults()).win_id
    end
    api.nvim_set_current_win(win)
    local row = api.nvim_buf_line_count(buf)
    local prompt = vim.fn.prompt_getprompt(buf)
    local line = api.nvim_buf_get_lines(buf, row - 1, row, true)[1]
    -- Append to the editable prompt so the user can complete the expression
    -- before submitting it to the debugger.
    local input = (line == "" and prompt or line) .. expression:gsub("\r?\n", " ")
    api.nvim_buf_set_lines(buf, row - 1, row, true, { input })
    api.nvim_win_set_cursor(win, { row, #input })
    vim.cmd("startinsert!")
  end)
end

function M.send_to_watches(expression)
  require("dapui").elements.watches.add(expression)
end

-- Keep at most two snapshots. Repainting the same stop must not erase a
-- change highlight or compare values from two different sessions.
function M.value_history()
  local last, before, current = nil, {}, {}
  return function(context, key, value)
    if last ~= context then
      before = last and last.session == context.session and current or {}
      last, current = context, {}
    end
    current[key] = value
    if before[key] ~= value then
      return before[key]
    end
  end
end

function M.with_previous(value, previous)
  if config.render.show_previous and previous then
    return value .. " (was " .. previous .. ")"
  end
  return value
end

function M.render_type(maybe_type)
  if not maybe_type then
    return ""
  end
  local max_length = config.render.max_type_length
  if not max_length or max_length == -1 then
    return maybe_type
  end
  if max_length == 0 then
    return ""
  end
  if vim.str_utfindex(maybe_type, "utf-32") <= max_length then
    return maybe_type
  end

  local byte_length = vim.str_byteindex(maybe_type, "utf-32", max_length)
  return string.sub(maybe_type, 1, byte_length) .. "..."
end

---@param value_start integer
---@param value string
---@return string[]
function M.format_value(value_start, value)
  local formatted = {}
  local max_lines = config.render.max_value_lines
  local i = 0
  -- Split lazily so a truncated adapter value only allocates the displayed lines.
  for line in vim.gsplit(value, "\n") do
    i = i + 1

    if max_lines and i > max_lines then
      local line_count = 1
      for _ in value:gmatch("\n") do
        line_count = line_count + 1
      end

      formatted[i - 1] = formatted[i - 1] .. ((" ... [%s more lines]"):format(line_count - i + 1))
      break
    end
    if i > 1 then
      line = string.rep(" ", value_start - 2) .. line
    end
    formatted[i] = line
  end
  return formatted
end

return M
