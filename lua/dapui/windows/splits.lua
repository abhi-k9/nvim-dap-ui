local api = vim.api
local round = require("dapui.util").round
local M = {}

-- Neovim 0.12 has separate width and height setters.
function M.set_width(win, width)
  if api.nvim_win_resize then
    api.nvim_win_resize(win, width, -1)
  else
    api.nvim_win_set_width(win, width)
  end
end

function M.set_height(win, height)
  if api.nvim_win_resize then
    api.nvim_win_resize(win, -1, height)
  else
    api.nvim_win_set_height(win, height)
  end
end

-- Move the internal borders in screen order. Setting each window's size
-- independently can steal cells back from the siblings we just sized.
-- Allocate rounding error cumulatively and leave the last split the rest.
function M.divide(panes, horizontal)
  if #panes < 2 then
    return
  end
  local axis = horizontal and 2 or 1
  local get = horizontal and api.nvim_win_get_width or api.nvim_win_get_height
  local move = horizontal and vim.fn.win_move_separator or vim.fn.win_move_statusline
  local available, weight = 0, 0
  for _, pane in ipairs(panes) do
    if not api.nvim_win_is_valid(pane.win) or api.nvim_win_get_buf(pane.win) ~= pane.buf then
      return
    end
    pane.start = api.nvim_win_get_position(pane.win)[axis]
    available = available + get(pane.win)
    if pane.fixed then
      available = available - pane.size
    else
      weight = weight + pane.size
    end
  end
  if weight <= 0 or available <= 0 then
    return
  end
  table.sort(panes, function(a, b)
    return a.start < b.start
  end)
  -- A foreign split inserted between panes owns its own borders.
  for i = 1, #panes - 1 do
    local pane = panes[i]
    if panes[i + 1].start ~= pane.start + get(pane.win) + 1 then
      return
    end
  end
  local remaining, share = available, weight
  for i = 1, #panes - 1 do
    local pane = panes[i]
    local target = pane.size
    if not pane.fixed then
      share = share - pane.size
      target = math.max(1, remaining - round(available * share / weight))
    end
    local delta = target - get(pane.win)
    if delta ~= 0 then
      move(pane.win, delta)
    end
    if not pane.fixed then
      remaining = remaining - get(pane.win)
    end
  end
  return true
end

-- Strip DAP splits before deciding which windows compete for width. A
-- full-width tool above/below a file shares that file's column. A stack
-- is fixed only when every member opted in.
local function editors(tab, layouts)
  local panels = {}
  for _, layout in ipairs(layouts) do
    for _, win in ipairs(layout.opened_wins) do
      panels[win] = true
    end
  end
  local function collect(node)
    if node[1] == "leaf" then
      local win = node[2]
      if not panels[win] then
        return { win = win, buf = api.nvim_win_get_buf(win), fixed = vim.wo[win].winfixwidth }
      end
      return
    end
    local children, fixed = {}, true
    for _, child in ipairs(node[2]) do
      local editor = collect(child)
      if editor then
        children[#children + 1] = editor
        fixed = fixed and editor.fixed
      end
    end
    if #children == 1 then
      return children[1]
    end
    if #children > 1 then
      return { kind = node[1], children = children, fixed = fixed }
    end
  end
  return collect(vim.fn.winlayout(api.nvim_tabpage_get_number(tab)))
end

-- Only a single row or column has one unambiguous set of proportions.
local function flat_panes(tree)
  local horizontal = tree.kind == "row"
  local fixed = horizontal and "winfixwidth" or "winfixheight"
  local get = horizontal and api.nvim_win_get_width or api.nvim_win_get_height
  local panes = {}
  for i, child in ipairs(tree.children) do
    local win = child.win
    if not win then
      return
    end
    panes[i] = { win = win, buf = child.buf, fixed = vim.wo[win][fixed], size = get(win) }
  end
  return panes
end

-- One representative moves the shared border of a whole stack. Never
-- assign competing widths to leaves inside an entirely fixed grid.
local function column_window(node)
  if node.win then
    return node.win
  end
  if node.kind == "col" then
    for _, child in ipairs(node.children) do
      if not child.win then
        return
      end
    end
    return node.children[1].win
  end
end

local function columns(tree, result)
  result = result or {}
  for _, child in ipairs(tree.children or {}) do
    if tree.kind == "row" and child.fixed then
      local win = column_window(child)
      if win then
        result[win] = child
      end
    else
      columns(child, result)
    end
  end
  return result
end

local function capture_tab(tab, layouts, proportions)
  local tree = editors(tab, layouts)
  if not tree or tree.win then
    return
  end
  local panes = proportions and flat_panes(tree)
  local fixed, widths = columns(tree), {}
  for win in pairs(fixed) do
    widths[win] = api.nvim_win_get_width(win)
  end
  if not panes and not next(widths) then
    return
  end
  return function()
    if not api.nvim_tabpage_is_valid(tab) then
      return
    end
    local live = editors(tab, layouts)
    if not live then
      return
    end
    if panes and tab == api.nvim_get_current_tabpage() and vim.deep_equal(tree, live) then
      local horizontal = tree.kind == "row"
      local option = horizontal and "winfixwidth" or "winfixheight"
      for _, pane in ipairs(panes) do
        if vim.wo[pane.win][option] ~= pane.fixed then
          return
        end
      end
      if M.divide(panes, horizontal) then
        return
      end
    end
    local current = columns(live)
    for win, width in pairs(widths) do
      if vim.deep_equal(fixed[win], current[win]) and api.nvim_win_get_width(win) ~= width then
        M.set_width(win, width)
      end
    end
  end
end

-- Only the opening tab and tabs that already own panels can be affected.
-- Window IDs let us restore inactive columns without switching tabs.
function M.capture(layouts, proportions)
  local active = api.nvim_get_current_tabpage()
  local tabs = { [active] = true }
  for _, layout in ipairs(layouts) do
    if layout:is_open() then
      tabs[layout.tab] = true
    end
  end
  local restores = {}
  for tab in pairs(tabs) do
    restores[#restores + 1] = capture_tab(tab, layouts, proportions and tab == active)
  end
  return function()
    for _, restore in ipairs(restores) do
      restore()
    end
  end
end

return M
