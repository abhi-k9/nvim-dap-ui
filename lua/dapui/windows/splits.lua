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
        return {
          win = win,
          buf = api.nvim_win_get_buf(win),
          fixed = { row = vim.wo[win].winfixwidth, col = vim.wo[win].winfixheight },
        }
      end
      return
    end
    local children, fixed = {}, { row = true, col = true }
    for _, child in ipairs(node[2]) do
      local editor = collect(child)
      if editor then
        children[#children + 1] = editor
        fixed.row = fixed.row and editor.fixed.row
        fixed.col = fixed.col and editor.fixed.col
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

-- A row divides width. A column divides height. A group with a shared
-- border can be resized through any of its members.
local axes = {
  row = { get = api.nvim_win_get_width, set = M.set_width },
  col = { get = api.nvim_win_get_height, set = M.set_height },
}

local function flat_panes(tree)
  local panes = {}
  for i, child in ipairs(tree.children) do
    if not child.win then
      return
    end
    panes[i] = {
      win = child.win,
      buf = child.buf,
      fixed = child.fixed[tree.kind],
      size = axes[tree.kind].get(child.win),
    }
  end
  return panes
end

-- Skip a fully fixed grid with internal dividers on the same axis.
-- Assigning widths or heights to its leaves would impose conflicting
-- constraints on the outer border.
local function representative(node, kind)
  if node.win then
    return node.win
  end
  if node.kind ~= kind then
    for _, child in ipairs(node.children) do
      if not child.win then
        return
      end
    end
    return node.children[1].win
  end
end

local function fixed_groups(tree, kind, result, leading)
  result = result or {}
  for i, child in ipairs(tree.children or {}) do
    if tree.kind == kind and child.fixed[kind] then
      local win = representative(child, kind)
      if win then
        result[win] = child
        if leading and i < #tree.children then
          leading[win] = true
        end
      end
    elseif child.children then
      fixed_groups(child, kind, result, leading)
    end
  end
  return result
end

local function capture_tab(tab, layouts, proportions, leading)
  local tree = editors(tab, layouts)
  if not tree or tree.win then
    return
  end
  local panes = proportions and flat_panes(tree)
  local targets = {}
  for kind, axis in pairs(axes) do
    local groups = fixed_groups(tree, kind, nil, kind == "row" and leading)
    if next(groups) then
      local sizes = {}
      for win in pairs(groups) do
        sizes[win] = axis.get(win)
      end
      targets[kind] = { groups = groups, sizes = sizes }
    end
  end
  if not panes and not next(targets) then
    return
  end
  local function restore()
    if not api.nvim_tabpage_is_valid(tab) then
      return
    end
    local live = editors(tab, layouts)
    if not live then
      return
    end
    if panes and tab == api.nvim_get_current_tabpage() and vim.deep_equal(tree, live) then
      if M.divide(panes, tree.kind == "row") then
        return
      end
    end
    for kind, saved in pairs(targets) do
      local axis = axes[kind]
      local current = fixed_groups(live, kind)
      for win, size in pairs(saved.sizes) do
        if vim.deep_equal(saved.groups[win], current[win]) and axis.get(win) ~= size then
          axis.set(win, size)
        end
      end
    end
  end
  return restore, targets.row and targets.row.sizes
end

-- Capture at most one fixed-size snapshot for a tab, regardless of how
-- many layouts share it. No editor proportions are replayed on grid changes.
function M.fixed_restore(tab, layouts)
  return capture_tab(tab, layouts, false) or function() end
end

-- A UI may send a width edit and grid expansion before WinResized.
-- Neovim grows the last flexible column, falling back to the rightmost
-- column in an all-fixed row. Earlier fixed columns keep their live widths.
function M.fixed_snapshot(tab, layouts)
  local leading = {}
  local restore, widths = capture_tab(tab, layouts, false, leading)
  return function(growing)
    if growing then
      for win in pairs(leading) do
        widths[win] = api.nvim_win_get_width(win)
      end
    end
    return restore or function() end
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
