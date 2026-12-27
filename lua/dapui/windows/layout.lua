local api = vim.api
local splits = require("dapui.windows.splits")

---@class dapui.WinState
---@field id string
---@field size number
---@field init_size number

---@class dapui.AreaState
---@field init_size number
---@field size number

---@class dapui.WindowLayout
---@field opened_wins integer[]
---@field opened_bufs integer[]
---@field hidden table<integer,integer>
---@field position string
---@field tab? integer
---@field buffers table<integer, fun(): integer>
---@field win_states table<integer,dapui.WinState>
---@field area_state dapui.AreaState
---@field layout_type "horizontal" | "vertical"
--
---@field open_index fun(index: number)
---@field get_win_size fun(win_id: integer): integer
---@field get_area_size fun(win_id: integer): integer
---@field set_area_size fun(win_id: integer, size: integer)
local WindowLayout = {}

function WindowLayout:open(opts)
  local restore = opts and opts.restore
  if self:is_open() then
    if restore then
      return
    end
    -- Wiping an element can close its split while its siblings stay open.
    -- Split the nearest surviving sibling so other windows keep their IDs.
    for i, old in ipairs(self.opened_wins) do
      if not api.nvim_win_is_valid(old) then
        local neighbor = i - 1
        if neighbor == 0 then
          neighbor = i + 1
          while not api.nvim_win_is_valid(self.opened_wins[neighbor]) do
            neighbor = neighbor + 1
          end
        end
        local horizontal = self.layout_type == "horizontal"
        local forward = (horizontal and vim.o.splitright) or (not horizontal and vim.o.splitbelow)
        local after = (neighbor < i) == forward
        local get_buffer = self.buffers[i]
        api.nvim_win_call(self.opened_wins[neighbor], function()
          vim.cmd((after and "belowright " or "aboveleft ") .. (horizontal and "vsplit" or "split"))
          local win = api.nvim_get_current_win()
          local buf = get_buffer()
          api.nvim_set_current_buf(buf)
          self.opened_bufs[i] = buf
          self.opened_wins[i] = win
          self:_init_win_settings(win)
        end)
      end
    end
    return
  end
  local cur_win = api.nvim_get_current_win()
  self.tab = api.nvim_get_current_tabpage()
  local count = 0
  for i, _ in ipairs(self.win_states) do
    if restore and self.hidden[i] then
      -- Retain the invalid ID as a slot for a future explicit open().
      self.opened_wins[i] = self.hidden[i]
    else
      count = count + 1
      self.open_index(count)
      local win_id = api.nvim_get_current_win()
      local buf = self.buffers[i]()
      api.nvim_set_current_buf(buf)
      self.opened_bufs[i] = buf
      self.opened_wins[i] = win_id
      self:_init_win_settings(win_id)
    end
  end
  self:resize()
  -- Fails if cur win was floating that closed
  pcall(api.nvim_set_current_win, cur_win)
end

function WindowLayout:force_buffers()
  for i, win in ipairs(self.opened_wins) do
    local valid, curbuf = pcall(api.nvim_win_get_buf, win)
    local bufnr = valid and self.buffers[i]()
    if valid and curbuf ~= bufnr then
      if api.nvim_buf_is_loaded(bufnr) and api.nvim_buf_is_valid(bufnr) then
        -- A buffer switch during a window autocmd can raise E20 (mark not set).
        -- Continue restoring the remaining panes if Neovim rejects this switch.
        if pcall(api.nvim_win_set_buf, win, bufnr) then
          self.opened_bufs[i] = bufnr
        end
      end
    end
  end
end

-- Read live geometry without resolving element getters. Some getters create
-- buffers or even splits. A replacement buffer no longer belongs to this pass.
function WindowLayout:measure()
  local vertical = self.layout_type == "vertical"
  local view = { sizes = {}, total = 0, complete = true }
  for i, win in ipairs(self.opened_wins) do
    if not api.nvim_win_is_valid(win) then
      view.complete = false
    else
      local tab = api.nvim_win_get_tabpage(win)
      local row, col = unpack(api.nvim_win_get_position(win))
      local area = self.get_area_size(win)
      local edge = vertical and col or row
      if self.position == "bottom" or self.position == "right" then
        edge = edge + area
      end
      if
        tab ~= self.tab
        or api.nvim_win_get_buf(win) ~= self.opened_bufs[i]
        or api.nvim_win_get_config(win).relative ~= ""
        or (view.tab and (view.tab ~= tab or view.area ~= area or view.edge ~= edge))
      then
        return
      end
      view.tab, view.area, view.edge = tab, area, edge
      view.win = view.win or win
      view.sizes[i] = self.get_win_size(win)
      view.total = view.total + view.sizes[i]
    end
  end
  if view.win then
    return view
  end
end

function WindowLayout:target()
  local size = self.area_state.size
  if size >= 1 then
    return size
  end
  local extent = vim.o.columns - 1
  if self.layout_type == "horizontal" then
    extent = vim.o.lines - (vim.o.laststatus > 0 and 2 or 1) - (vim.o.tabline == "" and 0 or 1)
  end
  return math.max(1, math.floor(extent * size))
end

function WindowLayout:resize(opts)
  if opts and opts.reset then
    self.area_state.size = self.area_state.init_size
    for _, state in ipairs(self.win_states) do
      state.size = state.init_size
    end
  end
  local view = self:measure()
  if not view then
    return
  end
  local size = self:target()
  if not (opts and opts.panes_only) and view.area ~= size then
    self.set_area_size(view.win, size)
    view = self:measure()
  end
  if view and view.complete and #self.opened_wins > 1 then
    local panes = {}
    for i, win in ipairs(self.opened_wins) do
      panes[i] = { win = win, buf = self.opened_bufs[i], size = self.win_states[i].size }
    end
    local function divide()
      splits.divide(panes, self.layout_type == "horizontal")
    end
    if view.tab == api.nvim_get_current_tabpage() then
      divide()
    else
      api.nvim_win_call(view.win, divide)
    end
  end
end

function WindowLayout:update_sizes()
  local view = self:measure()
  if not view or not view.complete or view.area == 0 or view.total == 0 then
    return
  end
  self.area_state.size = view.area
  self:update_shares(view)
end

function WindowLayout:update_shares(view)
  if view.total == 0 then
    return
  end
  for i, state in ipairs(self.win_states) do
    state.size = view.sizes[i] / view.total
  end
end

function WindowLayout:owns_window(index)
  local win = self.opened_wins[index]
  return win ~= nil
    and api.nvim_win_is_valid(win)
    and api.nvim_win_get_tabpage(win) == self.tab
    and api.nvim_win_get_buf(win) == self.opened_bufs[index]
end

function WindowLayout:close()
  -- Snapshot omissions before WinClosed hooks can close other siblings.
  self.hidden = {}
  if self:is_open() then
    for i in ipairs(self.opened_wins) do
      if not self:owns_window(i) then
        -- A valid ID may now belong to an editor. Keep an invalid slot
        -- so a later explicit open can recreate just this pane.
        self.hidden[i] = -1
      end
    end
  end
  local current_win = api.nvim_get_current_win()
  for i, win in ipairs(self.opened_wins) do
    if self:owns_window(i) then
      if win == current_win then
        vim.cmd("stopinsert") -- Prompt buffers act poorly when closed in insert mode, see #33
      end
      pcall(api.nvim_win_close, win, true)
    end
  end
  self.opened_wins, self.opened_bufs = {}, {}
end

---@return boolean
function WindowLayout:is_open()
  for _, win in ipairs(self.opened_wins) do
    if api.nvim_win_is_valid(win) then
      return true
    end
  end
  return false
end

function WindowLayout:toggle()
  if self:is_open() then
    self:close()
  else
    self:open()
  end
end

function WindowLayout:_init_win_settings(win)
  local config = require("dapui.config")
  local win_settings = {
    list = false,
    relativenumber = false,
    number = false,
    winfixwidth = true,
    winfixheight = true,
    wrap = config.wrap,
    signcolumn = "auto",
    spell = false,
  }
  for key, val in pairs(win_settings) do
    api.nvim_set_option_value(key, val, { win = win, scope = "local" })
  end
  api.nvim_win_call(win, function()
    vim.opt.winhighlight:append({ Normal = "DapUINormal", EndOfBuffer = "DapUIEndOfBuffer" })
  end)
end

function WindowLayout:new(layout)
  layout.opened_wins, layout.opened_bufs, layout.hidden = {}, {}, {}
  setmetatable(layout, self)
  self.__index = self
  return layout
end

---@return dapui.WindowLayout
return function(layout)
  return WindowLayout:new(layout)
end
