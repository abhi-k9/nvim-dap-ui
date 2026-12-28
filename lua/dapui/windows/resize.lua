local api = vim.api
local splits = require("dapui.windows.splits")
local util = require("dapui.util")

-- The tab line can appear when a second file opens, without VimResized
-- or a change to &lines. Read this tab's actual split area. Inactive tabs
-- may not have adopted the new dimensions yet.
local function corner(node, last)
  while node[1] ~= "leaf" do
    local children = node[2]
    node = children[last and #children or 1]
  end
  return node[2]
end

local function read_grid(view)
  view.tree = vim.fn.winlayout(api.nvim_tabpage_get_number(view.tab))
  local first, last = corner(view.tree, false), corner(view.tree, true)
  local row, col = unpack(api.nvim_win_get_position(last))
  view.top = api.nvim_win_get_position(first)[1]
  view.bottom = row + api.nvim_win_get_height(last)
  view.columns = col + api.nvim_win_get_width(last)
end

-- An observation describes what Neovim could actually fit. It is separate
-- from the preferred dimensions stored by WindowLayout, even after clamping.
local function observe(layout)
  local view = layout:measure()
  if view then
    read_grid(view)
  end
  return view
end

local function grid_changed(before, after)
  return before.columns ~= after.columns or before.top ~= after.top or before.bottom ~= after.bottom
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
    or grid_changed(before, after)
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
return function(layouts, group, preserve_editors)
  local last, invalidated = {}, {}
  local busy, pending, stopped = false, false, false
  -- VimResized arrives after Neovim has already distributed the new grid.
  -- An adjacent fixed tool may have lost rows along with the debugger tray.
  local function remember(views)
    local fixed = {}
    for _, view in pairs(views) do
      fixed[view.tab] = fixed[view.tab] or splits.fixed_snapshot(view.tab, layouts)
      view.fixed_snapshot = fixed[view.tab]
    end
    last, invalidated = views, {}
  end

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
        local repair = reconcile(layout, last[layout], view, view and invalidated[view.tab])
        if repair == "area" and not operation and not areas[view.tab] then
          -- Reuse the last observation only for the same split tree on
          -- a changed grid. Structural edits start with their live sizes.
          local before = last[layout]
          local resized = before
            and before.tab == view.tab
            and grid_changed(before, view)
            and vim.deep_equal(before.tree, view.tree)
          areas[view.tab] = resized and before.fixed_snapshot(view.columns > before.columns)
            or splits.fixed_restore(view.tab, layouts)
        elseif repair == "panes" then
          panes[layout] = true
        end
      end
      if operation then
        preserve_editors(operation)
      elseif not next(areas) and not next(panes) then
        remember(views)
        return
      else
        local function repair()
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
        if next(areas) then
          preserve_editors(repair, function()
            for _, restore in pairs(areas) do
              restore()
            end
          end)
        else
          repair()
        end
      end
      for _, layout in ipairs(layouts) do
        views[layout] = observe(layout)
      end
      remember(views)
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

  -- An attached UI can report a manual resize and change the grid before
  -- the scheduled repair runs. Keep the latest fixed sizes from the old
  -- grid, without learning Neovim's redistribution on the new one.
  local function remember_fixed()
    local tab = api.nvim_get_current_tabpage()
    if invalidated[tab] then
      return
    end
    local live, snapshot
    for _, view in pairs(last) do
      if view.tab == tab then
        if not live then
          live = { tab = tab }
          read_grid(live)
          if grid_changed(view, live) or not vim.deep_equal(view.tree, live.tree) then
            return
          end
          snapshot = splits.fixed_snapshot(tab, layouts)
        end
        view.fixed_snapshot = snapshot
      end
    end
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
      invalidated[api.nvim_win_get_tabpage(win)] = true
    elseif event.event == "WinResized" then
      remember_fixed()
    elseif event.event == "TabEnter" then
      -- A tab line plugin may already have taken and returned a row,
      -- leaving different pane sizes inside the same outer rectangle.
      invalidated[api.nvim_get_current_tabpage()] = true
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
