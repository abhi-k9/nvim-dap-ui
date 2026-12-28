local M = {}

local nio = require("nio")
local api = vim.api
local util = require("dapui.util")
local config = require("dapui.config")
local WindowLayout = require("dapui.windows.layout")
local splits = require("dapui.windows.splits")

local active_float
local watching = {}
local dummy_buf
local compact
local resizer

function M.float()
  return active_float
end

function M.visible(name)
  if active_float and active_float.name == name then
    return true
  end
  for _, layout in ipairs(M.layouts) do
    for i, win in ipairs(layout.opened_wins) do
      if
        layout.win_states[i].id == name
        and api.nvim_win_is_valid(win)
        and api.nvim_win_get_buf(win) == layout.buffers[i]()
      then
        return true
      end
    end
  end
  return false
end

---@type dapui.WindowLayout[]
M.layouts = {}

local registered_elements = {}

-- A horizontal tray has one shared height and divides its width among panes.
-- A vertical sidebar swaps those axes. Both supply the same WindowLayout operations.
local function horizontal_layout(height, position, win_states, buffers)
  local open_cmd = position == "top" and "topleft" or "botright"

  local function open_tray_win(index)
    vim.cmd(index == 1 and open_cmd .. " split" or "vsplit")
  end

  return WindowLayout({
    position = position,
    layout_type = "horizontal",
    area_state = { size = height, init_size = height },
    win_states = win_states,
    get_win_size = api.nvim_win_get_width,
    get_area_size = api.nvim_win_get_height,
    set_area_size = splits.set_height,
    buffers = buffers,
    open_index = open_tray_win,
  })
end

local function vertical_layout(width, position, win_states, buffers)
  local open_cmd = position == "left" and "topleft" or "botright"
  local function open_side_win(index)
    vim.cmd(index == 1 and open_cmd .. " vsplit" or "split")
  end

  return WindowLayout({
    position = position,
    layout_type = "vertical",
    area_state = { size = width, init_size = width },
    win_states = win_states,
    get_win_size = api.nvim_win_get_height,
    get_area_size = api.nvim_win_get_width,
    set_area_size = splits.set_width,
    buffers = buffers,
    open_index = open_side_win,
  })
end

function M.area_layout(size, position, win_configs, buffers)
  local win_states = vim.deepcopy(win_configs)
  for _, state in ipairs(win_states) do
    state.init_size = state.size
  end
  if position == "top" or position == "bottom" then
    return horizontal_layout(size, position, win_states, buffers)
  end
  return vertical_layout(size, position, win_states, buffers)
end

local function force_buffers()
  for _, layout in ipairs(M.layouts) do
    layout:force_buffers()
  end
end

local function preserve_editors(operation, restore)
  local layouts, owner = M.layouts, resizer
  restore = restore or splits.capture(layouts, config.restore_layout)
  local ok, err = pcall(operation)
  -- A new setup owns the replacement windows. Otherwise finish cleanup
  -- even if a panel failed halfway through opening or closing.
  if M.layouts == layouts and owner == resizer and vim.v.exiting == vim.NIL then
    local restored, failure = pcall(restore)
    if ok and not restored then
      error(failure, 0)
    end
  end
  if not ok then
    error(err, 0)
  end
end

function M.change(operation)
  if resizer then
    return resizer.change(operation)
  end
  for _, layout in ipairs(M.layouts) do
    layout:update_sizes()
  end
  preserve_editors(operation)
end

function M.reset()
  if resizer then
    resizer.stop()
    resizer = nil
  end
  api.nvim_create_augroup("DapuiWindowsSetup", { clear = true })
  if active_float then
    active_float:close(true)
  end
  -- Setup and compact mode can dismantle panels outside change().
  if vim.iter(M.layouts):any(function(layout)
    return layout:is_open()
  end) then
    preserve_editors(function()
      for _, layout in ipairs(M.layouts) do
        layout:close()
      end
    end)
  end
  if dummy_buf then
    util.release_buffer(dummy_buf)
  end
end

local function use_compact()
  return config.compact_layouts ~= nil and vim.o.columns < config.compact_width
end

-- Resolve buffers lazily. A layout can reference an element registered after setup.
---@param element_buffers table<string, fun(): integer>
function M.setup(element_buffers, reopen, modes)
  M.reset()
  dummy_buf = util.create_buffer("", {})
  compact = use_compact()
  local layout_configs = compact and config.compact_layouts or config.layouts
  -- Keep preferences for each compact mode. Publish a fresh list on
  -- every switch so a host cannot replay an obsolete session snapshot.
  modes = modes or {}
  M.layouts = {}
  for i, layout in ipairs(layout_configs) do
    local buffers = {}
    for index, win_config in ipairs(layout.elements) do
      buffers[index] = element_buffers[win_config.id]
        or function()
          local elem = registered_elements[win_config.id]
          if not elem then
            return dummy_buf()
          end
          return elem.buffer()
        end
    end
    M.layouts[i] = modes[compact] and modes[compact][i]
      or M.area_layout(layout.size, layout.position, layout.elements, buffers)
  end
  modes[compact] = M.layouts
  local group = api.nvim_create_augroup("DapuiWindowsSetup", {})
  if config.compact_layouts and reopen then
    api.nvim_create_autocmd("VimResized", {
      group = group,
      callback = function()
        if compact == use_compact() then
          return
        end
        local opened = {}
        for i, layout in ipairs(M.layouts) do
          if layout:is_open() then
            opened[i] = layout.tab
          end
        end
        local all_open = vim.tbl_count(opened) == #M.layouts and #M.layouts > 0
        M.setup(element_buffers, reopen, modes)
        for i = #M.layouts, 1, -1 do
          -- A screen resize can happen while another tab has focus. Keep
          -- matching layouts in their tabs, including on the way back.
          local tab = opened[i] or (all_open and (M.layouts[i].tab or opened[1]))
          if tab and api.nvim_tabpage_is_valid(tab) then
            api.nvim_win_call(api.nvim_tabpage_get_win(tab), function()
              reopen({ layout = i, restore = true })
            end)
          end
        end
      end,
    })
  end
  if config.restore_layout then
    resizer = require("dapui.windows.resize")(M.layouts, group, preserve_editors)
  end
  if config.force_buffers then
    api.nvim_create_autocmd({ "BufWinEnter", "BufWinLeave" }, {
      callback = force_buffers,
      group = group,
    })
  end
end

function M.replace_console(previous, buf)
  for _, layout in ipairs(M.layouts) do
    for i, win in ipairs(layout.opened_wins) do
      if
        layout.opened_bufs[i] == previous
        and api.nvim_win_is_valid(win)
        and api.nvim_win_get_buf(win) == previous
        and pcall(api.nvim_win_set_buf, win, buf)
      then
        layout.opened_bufs[i] = buf
      end
    end
  end
end

function M.register_element(name, elem)
  registered_elements[name] = elem
  force_buffers()
end

---@param element dapui.Element
function M.open_float(name, element, position, settings)
  if active_float then
    if active_float.name == name then
      active_float:jump_to()
      return active_float
    end
    if not active_float:close(true) then
      return
    end
  end
  local buf = element.buffer()
  if type(settings) == "function" then
    settings = settings()
  end
  local float_win = require("dapui.windows.float").open_float({
    height = settings.height or 1,
    width = settings.width or 1,
    position = position,
    buffer = buf,
    title = settings.title,
  })

  local resize = function()
    local width = settings.width
    local height = settings.height

    if not width or not height then
      local lines = nio.api.nvim_buf_get_lines(buf, 0, -1, false)
      if not width then
        width = 0
        for _, line in ipairs(lines) do
          width = math.max(width, vim.fn.strdisplaywidth(line))
        end
      end

      if not height then
        height = #lines
      end
    end

    if settings.position == "center" then
      local screen_w = vim.opt.columns:get()
      local screen_h = vim.opt.lines:get() - vim.opt.cmdheight:get()
      position.line = (screen_h - height) / 2
      position.col = (screen_w - width) / 2
    end

    float_win:resize(width, height, position)
  end

  -- Keep a single resize listener per buffer, even when a float is opened
  -- and closed repeatedly without any intervening text changes.
  float_win.resize_content = resize
  if not watching[buf] then
    watching[buf] = nio.api.nvim_buf_attach(buf, false, {
      on_lines = function()
        if active_float and active_float:get_buf() == buf then
          active_float.resize_content()
        end
      end,
      on_detach = function()
        watching[buf] = nil
      end,
    })
  end
  -- In case render doesn't trigger on_lines
  resize()

  float_win.name = name
  active_float = float_win
  local group = api.nvim_create_augroup("DapUIFloat", { clear = true })
  local previous = {}
  local function dismiss()
    if api.nvim_get_current_win() == float_win.win_id then
      float_win:close(true)
    end
  end
  -- Mappings are buffer-local even if the element is also in a sidebar.
  -- Preserve any custom mapping that occupied a temporary close key.
  api.nvim_buf_call(buf, function()
    for _, key in ipairs(config.floating.mappings.close) do
      local map = vim.fn.maparg(key, "n", false, true)
      previous[key] = map.buffer == 1 and map or false
      vim.keymap.set("n", key, dismiss, { buffer = buf, nowait = true })
    end
  end)
  float_win:listen("close", function()
    active_float = nil
    api.nvim_clear_autocmds({ group = group })
    if element.on_close then
      element.on_close()
    end
    if api.nvim_buf_is_loaded(buf) then
      api.nvim_buf_call(buf, function()
        for key, map in pairs(previous) do
          if vim.fn.maparg(key, "n", false, true).callback == dismiss then
            vim.keymap.del("n", key, { buffer = buf })
            if map then
              vim.fn.mapset("n", false, map)
            end
          end
        end
      end)
    end
  end)
  api.nvim_create_autocmd({ "WinEnter", "CursorMoved" }, {
    group = group,
    callback = function()
      float_win:close(false)
    end,
  })
  api.nvim_create_autocmd("WinClosed", {
    group = group,
    pattern = tostring(float_win.win_id),
    once = true,
    callback = function()
      if not float_win.closed then
        float_win:finish(buf)
      end
    end,
  })
  if settings.enter then
    float_win:jump_to()
  end
  return float_win
end

function M.close_float(name)
  if active_float and active_float.name == name then
    return active_float:close(false)
  end
end

return M
