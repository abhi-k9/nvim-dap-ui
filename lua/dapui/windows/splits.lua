local api = vim.api
local round = require("dapui.util").round
local M = {}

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
end

-- Keep proportions only for one flat row or column of editing splits.
-- Compound grids can impose conflicting constraints on the same separator.
local function editors(layouts)
  local panels = {}
  for _, layout in ipairs(layouts) do
    for _, win in ipairs(layout.opened_wins) do
      panels[win] = true
    end
  end
  local function collect(node)
    if node[1] == "leaf" then
      if not panels[node[2]] then
        return node
      end
      return
    end
    local children = {}
    for _, child in ipairs(node[2]) do
      children[#children + 1] = collect(child)
    end
    if #children == 1 then
      return children[1]
    end
    if #children > 1 then
      return { node[1], children }
    end
  end
  return collect(vim.fn.winlayout())
end

-- The snapshot lives for one explicit operation. Never replay a window
-- number or dimensions across a change of tab, buffer or sizing policy.
function M.capture(layouts)
  local tree = editors(layouts)
  if not tree or tree[1] == "leaf" then
    return
  end
  local horizontal = tree[1] == "row"
  local fixed = horizontal and "winfixwidth" or "winfixheight"
  local get = horizontal and api.nvim_win_get_width or api.nvim_win_get_height
  local panes = {}
  for i, child in ipairs(tree[2]) do
    if child[1] ~= "leaf" then
      return
    end
    local win = child[2]
    panes[i] =
      { win = win, buf = api.nvim_win_get_buf(win), fixed = vim.wo[win][fixed], size = get(win) }
  end
  return function()
    if not vim.deep_equal(tree, editors(layouts)) then
      return
    end
    for _, pane in ipairs(panes) do
      if vim.wo[pane.win][fixed] ~= pane.fixed then
        return
      end
    end
    M.divide(panes, horizontal)
  end
end
return M
