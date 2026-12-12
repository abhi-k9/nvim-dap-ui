local dap = require("dap")
local config = require("dapui.config")

local M = {}

-- The toolbar is window-local, but its element buffer can move to a new split.
-- Track the buffer across opens and look up its visible window on each refresh.
local active_buffer
M.refresh_control_panel = function() end

local list_id = "dapui_controls"
local events = {
  "continue",
  "terminate",
  "restart",
  "disconnect",
  "event_terminated",
  "event_exited",
  "event_stopped",
  "threads",
  "event_continued",
}

function M.reset()
  active_buffer = nil
  vim.api.nvim_create_augroup("DAPUIControls", { clear = true })
  for _, event in ipairs(events) do
    dap.listeners.after[event][list_id] = nil
  end
  M.refresh_control_panel = function() end
end

function M.enable_controls(element)
  local buffer = element.buffer()
  if active_buffer == buffer then
    return
  end
  active_buffer = buffer

  local group = vim.api.nvim_create_augroup("DAPUIControls", {})

  M.refresh_control_panel = function()
    local win = vim.fn.bufwinid(buffer)
    if win ~= -1 then
      local is_current = win == vim.fn.win_getid()
      pcall(
        vim.api.nvim_set_option_value,
        "winbar",
        M.controls(is_current),
        { win = win, scope = "local" }
      )
      vim.cmd("redrawstatus!")
    end
  end

  for _, event in ipairs(events) do
    dap.listeners.after[event][list_id] = M.refresh_control_panel
  end

  vim.api.nvim_create_autocmd("BufWinEnter", {
    buffer = buffer,
    group = group,
    callback = M.refresh_control_panel,
  })
  -- Buffer creation can open windows, so defer it until after BufWipeout.
  -- An intervening open() may already have installed a newer binding.
  vim.api.nvim_create_autocmd("BufWipeout", {
    buffer = buffer,
    group = group,
    callback = vim.schedule_wrap(function()
      if active_buffer == buffer then
        active_buffer = nil
        M.enable_controls(element)
        M.refresh_control_panel()
      end
    end),
  })

  vim.api.nvim_create_autocmd("WinEnter", {
    buffer = buffer,
    group = group,
    callback = function()
      local winbar = M.controls(true)
      vim.api.nvim_set_option_value("winbar", winbar, { win = 0, scope = "local" })
    end,
  })
  vim.api.nvim_create_autocmd("WinLeave", {
    buffer = buffer,
    group = group,
    callback = function()
      local winbar = M.controls(false)
      vim.api.nvim_set_option_value("winbar", winbar, { win = 0, scope = "local" })
    end,
  })
end

-- Neovim resolves winbar click handlers through v:lua. Look up the active
-- session at click time since focus can switch after the winbar was drawn.
_G._dapui = {
  play = function()
    local session = dap.session()
    if not session or session.stopped_thread_id then
      dap.continue()
    else
      dap.pause()
    end
  end,
}

setmetatable(_dapui, {
  __index = function(_, key)
    return function()
      return dap[key]()
    end
  end,
})
function M.controls(is_active)
  local session = dap.session()

  local running = (session and not session.stopped_thread_id)

  local avail_hl = function(group, allow_running)
    if not session or (not allow_running and running) then
      return is_active and "DapUIUnavailable" or "DapUIUnavailableNC"
    end
    return group
  end

  local icons = config.controls.icons
  local elems = {
    {
      func = "play",
      icon = running and icons.pause or icons.play,
      hl = is_active and "DapUIPlayPause" or "DapUIPlayPauseNC",
    },
    { func = "step_into", hl = avail_hl(is_active and "DapUIStepInto" or "DapUIStepIntoNC") },
    { func = "step_over", hl = avail_hl(is_active and "DapUIStepOver" or "DapUIStepOverNC") },
    { func = "step_out", hl = avail_hl(is_active and "DapUIStepOut" or "DapUIStepOutNC") },
    { func = "step_back", hl = avail_hl(is_active and "DapUIStepBack" or "DapUIStepBackNC") },
    { func = "run_last", hl = is_active and "DapUIRestart" or "DapUIRestartNC" },
    { func = "terminate", hl = avail_hl(is_active and "DapUIStop" or "DapUIStopNC", true) },
    { func = "disconnect", hl = avail_hl(is_active and "DapUIStop" or "DapUIStopNC", true) },
  }
  local bar = ""
  for _, elem in ipairs(elems) do
    bar = bar
      .. ("  %%#%s#%%0@v:lua._dapui.%s@%s%%#0#"):format(
        elem.hl,
        elem.func,
        elem.icon or icons[elem.func]
      )
  end
  return bar
end

return M
