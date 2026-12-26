local api = vim.api
local splits = require("dapui.windows.splits")
local util = require("dapui.util")

-- An observation describes what Neovim could actually fit. It is separate
-- from the preferred dimensions stored by WindowLayout, even after clamping.
local function observe(layout)
  local view = layout:measure()
  if view then
    view.tree = vim.fn.winlayout(api.nvim_tabpage_get_number(view.tab))
    view.columns, view.lines = vim.o.columns, vim.o.lines
  end
  return view
end

-- WinResized reports effects, not the command or the window it addressed.
-- A moving outer edge belongs to a neighbor. The inner boundary can be
-- adjusted from either side, regardless of which window currently has focus.
local function reconcile(layout, before, after, structural)
  if not after then
    return
  end
  if
    structural
    or not before
    or before.tab ~= after.tab
    or before.columns ~= after.columns
    or before.lines ~= after.lines
    or not vim.deep_equal(before.tree, after.tree)
  then
    return "area"
  end
  if before.area ~= after.area then
    if before.edge ~= after.edge then
      return "area"
    end
    -- Leave maximization in place without remembering a collapsed panel.
    local min = layout.layout_type == "vertical" and vim.o.winminwidth or vim.o.winminheight
    if after.area > min then
      layout.area_state.size = after.area
    end
  end
  if before.total ~= after.total then
    return "panes"
  end
  if before.complete and after.complete and not vim.deep_equal(before.sizes, after.sizes) then
    layout:update_shares(after)
  end
end

-- One controller per setup, shared by explicit changes and queued repairs.
-- Explicit operations consume pending work synchronously, even if called
-- before Neovim has delivered WinResized (notably during session saves).
return function(layouts, group)
  local last, closed = {}, {}
  local busy, pending, stopped = false, false, false
  local function change(operation)
    if busy then
      return
    end
    pending = nil
    busy = true
    local height = vim.o.cmdheight
    local ok, err = pcall(function()
      local views, areas, panes = {}, {}, {}
      for _, layout in ipairs(layouts) do
        local view = observe(layout)
        views[layout] = view
        local repair = reconcile(layout, last[layout], view, view and closed[view.tab])
        if repair == "area" then
          -- Restoring a sidebar also changes the available tray width.
          areas[view.tab] = true
        elseif repair == "panes" then
          panes[layout] = true
        end
      end
      if operation then
        local restore = splits.capture(layouts)
        operation()
        if restore and not stopped then
          restore()
        end
      elseif not next(areas) and not next(panes) then
        last, closed = views, {}
        return
      else
        for _, layout in ipairs(layouts) do
          if stopped then
            return
          end
          local view = views[layout]
          if view and areas[view.tab] then
            layout:resize()
          elseif panes[layout] then
            layout:resize({ panes_only = true })
          end
        end
      end
      closed = {}
      for _, layout in ipairs(layouts) do
        last[layout] = observe(layout)
      end
    end)
    local restored, failure = pcall(function()
      if vim.o.cmdheight ~= height then
        vim.o.cmdheight = height
      end
    end)
    busy = false
    if not ok then
      error(err, 0)
    end
    if not restored then
      error(failure, 0)
    end
  end

  local function stop()
    stopped, pending = true, false
  end

  local function queue(event)
    if busy or stopped or not next(last) then
      return
    end
    -- WinClosed runs before redistribution. Remember a split even if it
    -- was created and removed in the same turn, leaving an identical tree.
    if event.event == "WinClosed" then
      local win = tonumber(event.match)
      if not api.nvim_win_is_valid(win) or api.nvim_win_get_config(win).relative ~= "" then
        return
      end
      closed[api.nvim_win_get_tabpage(win)] = true
    end
    if pending then
      return
    end
    local ticket = {}
    pending = ticket
    vim.schedule(function()
      if pending ~= ticket or vim.v.exiting ~= vim.NIL then
        return
      end
      local ok, err = pcall(change)
      if not ok then
        util.notify(tostring(err), vim.log.levels.WARN)
      end
    end)
  end
  api.nvim_create_autocmd({ "WinNew", "WinClosed", "WinResized", "VimResized", "TabEnter" }, {
    group = group,
    callback = queue,
  })
  api.nvim_create_autocmd("VimLeavePre", { group = group, callback = stop })
  return { change = change, stop = stop }
end
