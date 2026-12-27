---@tag nvim-dap-ui

---@toc
---@text
--- Inspect variables, watches, breakpoints and stack frames in nvim-dap.
--- Supported Neovim versions are 0.12.x and 0.13.x. The minimum is 0.12.0.
--- nvim-dap-ui is built on the idea of "elements". These elements are windows
--- which provide different features.
--- Elements are grouped into layouts which can be placed on any side of the
--- screen. There can be any number of layouts, containing whichever elements
--- desired.
---
--- Elements can also be displayed temporarily in a floating window.
---
--- Run :checkhealth dapui to check dependencies and configured elements.
--- See |dapui.setup()| for configuration options and defaults.
---
--- With the default mappings, press g/ to filter loaded rows in a pane.
--- Submit an empty query to reset. In Scopes, Watches and evaluation floats,
--- yv copies the raw value and ye copies the expression when available.
--- zR expands the displayed level and zM collapses the tree. Repeat zR to
--- descend further. This keeps circular references from expanding forever.
--- Use |dapui.select_session()| to switch between active sessions.
---
--- To see API documentation and completions in LuaLS, include this plugin in
--- your lazydev.nvim library.
---
--- ```lua
---   require("lazydev").setup({
---     library = { "nvim-dap-ui" },
---   })
--- ```
---
--- The default icons use Codicons. If they appear as empty boxes, use
--- a font with these glyphs or override `icons` and `controls.icons` in
--- |dapui.setup()|.

if vim.fn.has("nvim-0.12") == 0 then
  error("nvim-dap-ui requires Neovim 0.12 or newer", 0)
end

local success, nio = pcall(require, "nio")
if not success then
  error(
    "nvim-dap-ui requires nvim-nio to be installed. Install from https://github.com/nvim-neotest/nvim-nio"
  )
end

local dap = require("dap")

---@class dapui
---@nodoc
local dapui = {}

local api = vim.api
local windows = require("dapui.windows")
local config = require("dapui.config")
local util = require("dapui.util")
local controls = require("dapui.controls")

-- Only the identity is retained here. The caller owns the saved state.
local pending_restore

---@type table<string, dapui.Element>
---@nodoc
local elements = {}

---@type dapui.DAPClient?
---@nodoc
local client

local function query_elem_name()
  local entries = {}
  for name, _ in pairs(elements) do
    if name ~= "hover" then
      entries[#entries + 1] = name
    end
  end
  return nio.ui.select(entries, {
    prompt = "Select an element:",
    format_item = function(entry)
      return entry:sub(1, 1):upper() .. entry:sub(2)
    end,
  })
end

---@toc_entry Setup
---@text
--- Configure nvim-dap-ui. Call once before opening the UI. Repeating setup
--- closes layouts, resets filters and replaces the plugin's listeners.
--- Configuration is validated before the existing windows are closed.
---@seealso |dapui.Config|
---
---@eval return require('dapui.config')._format_default()
---@param user_config? dapui.Config
function dapui.setup(user_config)
  -- Validate before dismantling the working UI.
  config.setup(user_config)
  pending_restore = nil
  util.stop_render_tasks()
  controls.reset()
  windows.reset()

  -- Remove callbacks retaining the previous elements before replacing them.
  if client then
    client.shutdown()
  end
  client = require("dapui.client")(dap.session)
  client.visible = windows.visible

  for _, module in pairs({
    "breakpoints",
    "repl",
    "scopes",
    "stacks",
    "watches",
    "hover",
    "console",
  }) do
    local existing_elem = elements[module]
    if existing_elem then
      if existing_elem.dispose then
        existing_elem.dispose()
      end
      util.release_buffer(existing_elem.buffer)
    end
    ---@type dapui.Element
    ---@nodoc
    local elem = require("dapui.elements." .. module)(client)

    elements[module] = elem
  end

  -- A user can wipe an element buffer between opens. Give layouts the getters
  -- so the next open can resolve the replacement buffer.
  local element_buffers = {}
  for name, elem in pairs(elements) do
    element_buffers[name] = elem.buffer
  end
  windows.setup(element_buffers, dapui.open)
  dap.listeners.on_session.dapui = function(previous, current)
    if previous == current then
      return
    end
    pending_restore = nil
    local float = windows.float()
    if float and float.name == "hover" then
      float:close(true)
    end
    dapui.update_render({})
    controls.refresh_control_panel()
  end
end

local function sessions()
  local found = {}
  local function collect(list)
    for _, session in pairs(list) do
      if not found[session.id] then
        found[session.id] = session
        collect(session.children or {})
      end
    end
  end
  collect(dap.sessions())
  return found
end

--- Choose a root or child debug session and refresh the visible elements.
--- Pass a session ID to skip the picker.
---@param id? integer
function dapui.select_session(id)
  local function select(session)
    if session and sessions()[session.id] == session then
      dap.set_session(session)
    elseif session or id then
      util.notify("Debug session no longer active", vim.log.levels.WARN)
    end
  end
  local active = sessions()
  if id then
    return select(active[id])
  end
  local items = vim.tbl_values(active)
  if #items == 0 then
    return util.notify("No active debug session", vim.log.levels.WARN)
  end
  table.sort(items, function(a, b)
    return a.id < b.id
  end)
  vim.ui.select(items, {
    prompt = "Select debug session",
    format_item = function(session)
      return ("%s%d  %s (%s)"):format(
        session == dap.session() and "* " or "  ",
        session.id,
        session.config.name,
        session.stopped_thread_id and "paused" or "running"
      )
    end,
  }, select)
end

--- Limit an element to rows containing text, ignoring case. Pass an empty
--- string to restore all loaded rows.
---@param name string Element name
---@param text string Plain text to match
function dapui.filter(name, text)
  local element = elements[name]
  assert(element and element.filter, "Cannot filter element: " .. tostring(name))
  vim.validate("text", text, "string")
  element.filter(text)
end

---@class dapui.FloatElementArgs
---@field width? integer Fixed width of window
---@field height? integer Fixed height of window
---@field enter? boolean Whether or not to enter the window after opening
---@field title? string Title of window
---@field position? "center" Position of floating window

--- Open a floating window containing the desired element. The default close
--- mappings q and <Esc> apply for the lifetime of the float.
---
--- If no fixed dimensions are given, the window will expand to fit the contents
--- of the buffer.
---@param elem_name? string Omit to pick an element
---@param args? dapui.FloatElementArgs
function dapui.float_element(elem_name, args)
  nio.run(function()
    elem_name = elem_name or query_elem_name()
    if not elem_name then
      return
    end
    local elem = elements[elem_name]
    if not elem then
      util.notify("No such element: " .. elem_name, vim.log.levels.ERROR)
      return
    end
    if not elem.allow_without_session and not dap.session() then
      util.notify("No active debug session", vim.log.levels.WARN)
      return
    end
    local current = windows.float()
    if current and current.name == elem_name then
      return current:jump_to()
    end
    local line_no = nio.fn.screenrow()
    local col_no = nio.fn.screencol()
    local position = { line = line_no, col = col_no }
    args = vim.tbl_deep_extend(
      "keep",
      args or {},
      elem.float_defaults and elem.float_defaults() or {},
      { title = elem_name }
    )
    if windows.open_float(elem_name, elem, position, args) then
      if elem.redraw then
        elem.redraw()
      else
        elem.render()
      end
    end
  end)
end

---@class dapui.EvalArgs
---@field context string Context to use for evaluate request, defaults to
--- "hover". Use "repl" only when you intend to run code. Evaluation can
--- change the state of the program being debugged.
---@field width? integer Fixed width of window
---@field height? integer Fixed height of window
---@field enter? boolean Whether or not to enter the window after opening

--- Evaluate once in the selected frame. Repeating the same expression and
--- context focuses its float. Closing it discards the result. If the frame
--- or variables change, run eval again to request a new value.
---
--- If no fixed dimensions are given, the window will expand to fit the contents
--- of the buffer.
---@param expr? string Expression to evaluate. Defaults to <cexpr> under the cursor.
--- In characterwise Visual mode, uses the selected text and honors 'selection'.
---@param args? dapui.EvalArgs
function dapui.eval(expr, args)
  nio.run(function()
    if not dap.session() then
      util.notify("No active debug session", vim.log.levels.WARN)
      return
    end
    args = args or {}
    if not expr then
      expr = util.get_current_expr()
    end
    local elem = elements.hover
    local current = windows.float()
    if current and current.name == "hover" then
      if elem.matches(expr, args.context) then
        return current:jump_to()
      end
      if not current:close(true) then
        return
      end
    end
    local win_pos = nio.api.nvim_win_get_position(0)
    local position = {
      line = win_pos[1] + nio.fn.winline(),
      col = win_pos[2] + nio.fn.wincol() - 1,
    }
    if windows.open_float("hover", elem, position, args) then
      elem.set_expression(expr, args.context)
    end
  end)
end

--- Update config.render and redraw visible elements. Hidden panes refresh on open.
---@param update dapui.Config.render Updated settings, from the `render` table of
--- the config
function dapui.update_render(update)
  config.update_render(update)
  for name, element in pairs(elements) do
    if windows.visible(name) then
      if element.redraw then
        element.redraw()
      else
        nio.run(element.render)
      end
    end
  end
end

local function refresh_layouts()
  dapui.update_render({})
  if
    config.controls.enabled
    and windows.visible(config.controls.element)
    and elements[config.controls.element]
  then
    controls.enable_controls(elements[config.controls.element])
  end
  controls.refresh_control_panel()
end

local function change_layout(action, args, owner)
  args = type(args) == "number" and { layout = args } or args or {}
  local index = args.layout
  local layouts = windows.layouts
  if index ~= nil then
    assert(type(index) == "number" and layouts[index], "Invalid layout index: " .. tostring(index))
  end
  -- Explicit calls supersede a suspended UI, even if already closed.
  pending_restore = owner
  local height = vim.o.cmdheight
  local focus = api.nvim_get_current_win()
  local focused_pane
  local ok, err = pcall(windows.change, function()
    -- Open outer layouts last. A single inner layout may need its earlier
    -- siblings moved out of the way to maintain the configured split order.
    local reopen = {}
    if index and action ~= "close" and not layouts[index]:is_open() then
      for i = 1, index - 1 do
        local view = layouts[i]:measure()
        if view and view.tab == api.nvim_get_current_tabpage() then
          reopen[i] = true
          for pane, win in ipairs(layouts[i].opened_wins) do
            if win == focus then
              focused_pane = { layout = layouts[i], index = pane }
            end
          end
          layouts[i]:close()
        end
      end
    end
    for i = #layouts, 1, -1 do
      local layout = layouts[i]
      if not index or i == index then
        layout[action](layout, args)
      elseif reopen[i] then
        layout:open({ restore = true })
      end
    end
    if action ~= "close" or config.restore_layout then
      for i, layout in ipairs(layouts) do
        layout:resize((not index or index == i) and args or nil)
      end
    end
  end)
  if vim.o.cmdheight ~= height then
    vim.o.cmdheight = height
  end
  if focused_pane then
    focus = focused_pane.layout.opened_wins[focused_pane.index] or focus
  end
  if api.nvim_win_is_valid(focus) and api.nvim_get_current_win() ~= focus then
    api.nvim_set_current_win(focus)
  end
  if not ok then
    error(err, 0)
  end
  if action ~= "close" and not owner then
    refresh_layouts()
  end
end

---@class dapui.CloseArgs
---@field layout? number Index of layout in config

--- Close one or all of the window layouts
---@param args? dapui.CloseArgs|integer A table or a one-based layout index
function dapui.close(args)
  change_layout("close", args)
end

local function capture_layouts(layouts)
  local focus = api.nvim_get_current_win()
  local buffer = api.nvim_win_get_buf(focus)
  local tabs, focused = {}, nil
  for index, layout in ipairs(layouts) do
    for pane, win in ipairs(layout.opened_wins) do
      if layout:owns_window(pane) then
        tabs[index] = layout.tab
        if win == focus then
          focused = { layout = layout, pane = pane }
        end
      end
    end
  end
  return tabs,
    function()
      -- Editor windows survive the close. A panel gets a new window ID.
      if focused then
        if not focused.layout:owns_window(focused.pane) then
          return
        end
        focus = focused.layout.opened_wins[focused.pane]
      elseif not api.nvim_win_is_valid(focus) or api.nvim_win_get_buf(focus) ~= buffer then
        return
      end
      if focus ~= api.nvim_get_current_win() then
        api.nvim_set_current_win(focus)
      end
    end
end

--- Temporarily close the visible layouts, for example around :mksession.
--- Call the returned function once, even after a failed save. It restores
--- the original tabs, visible panes and focus. A newer panel operation,
--- setup, compact layout change or debug session change cancels recovery.
--- This does not stop a debug session or persist anything to disk.
---@return fun() resume Restore the suspended layouts if still current.
function dapui.suspend()
  local layouts, session = windows.layouts, dap.session()
  local entries, restore_focus = capture_layouts(layouts)
  local owner = {}
  change_layout("close", nil, owner)
  local function current()
    return pending_restore == owner
      and vim.v.exiting == vim.NIL
      and package.loaded.dapui == dapui
      and package.loaded.dap == dap
      and windows.layouts == layouts
      and dap.session() == session
  end

  return function()
    -- Consume before any window callbacks can re-enter this function.
    local tabs = entries
    entries = nil
    if not tabs or not next(tabs) or not current() then
      return
    end
    -- Open inner layouts first so no outer one needs to be rebuilt.
    local restored, failure = false, nil
    for index = #layouts, 1, -1 do
      local tab = tabs[index]
      if tab and api.nvim_tabpage_is_valid(tab) and current() then
        -- Do not fire TabEnter or select a different tab while saving.
        local ok, err = pcall(api.nvim_win_call, api.nvim_tabpage_get_win(tab), function()
          change_layout("open", { layout = index, restore = true }, owner)
        end)
        if ok then
          restored = true
        else
          failure = failure or err
        end
      end
    end
    if restored and current() then
      restore_focus()
      if current() then
        refresh_layouts()
      end
    end
    if failure then
      error(failure, 0)
    end
  end
end

---@class dapui.OpenArgs
---@field restore? boolean Leave missing panes hidden after a temporary close.
---@field layout? number Index of layout in config
---@field reset? boolean Reset windows to original size

--- Open one or all of the window layouts. After wiping the toolbar buffer,
--- call open() directly to restore the controls in the replacement window.
---@param args? dapui.OpenArgs|integer A table or a one-based layout index
function dapui.open(args)
  change_layout("open", args)
end

---@class dapui.ToggleArgs
---@field layout? number Index of layout in config
---@field reset? boolean Reset windows to original size

--- Toggle one or all of the window layouts.
---@param args? dapui.ToggleArgs|integer A table or a one-based layout index
function dapui.toggle(args)
  change_layout("toggle", args)
end

---@text
--- Access the elements currently registered. See elements corresponding help
--- tag for API information.
---
---@class dapui.elements
---@field hover dapui.elements.hover
---@field breakpoints dapui.elements.breakpoints
---@field repl dapui.elements.repl
---@field scopes dapui.elements.scopes
---@field stacks dapui.elements.stacks
---@field watches dapui.elements.watches
---@field console dapui.elements.console
dapui.elements = setmetatable({}, {
  __newindex = function()
    error("Elements should be registered instead of adding them to the elements table")
  end,
  __index = function(_, key)
    return elements[key]
  end,
})

---@class dapui.Element
---@field redraw? fun() Request a coalesced redraw when visible
---@field dispose? fun() Release element resources during setup
---@field filter? fun(text:string) Filter visible rows
---@field render fun() Triggers the element to refresh its buffer. Used when
--- render settings have changed
---@field buffer fun(): integer Gets the current buffer for the element. The
--- buffer can change over repeated calls
---@field float_defaults? fun(): dapui.FloatElementArgs Default settings for
--- floating windows. Useful for element windows which should be larger than
--- their content
---@field allow_without_session boolean Allows floating the element when
--- there is no active debug session

--- Registers a new element that can be used within layouts or floating windows
---@param name string Name of the element
---@param element dapui.Element
function dapui.register_element(name, element)
  if elements[name] then
    error("Element " .. name .. " already exists")
  end
  elements[name] = element
  windows.register_element(name, element)
  nio.run(function()
    element.render()
  end)
end

return dapui
