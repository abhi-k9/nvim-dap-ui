local nio = require("nio")
local dap = require("dap")
local util = require("dapui.util")

return function()
  local dapui = { elements = {} }

  ---@class dapui.elements.console
  ---@toc_entry Console
  ---@text
  --- The console window used by nvim-dap for the integrated terminal.
  --- Reopening an unloaded console allocates a fresh buffer. If output is
  --- missing, check the adapter's output destination and stdout buffering.
  dapui.elements.console = {}

  local allocate = util.create_buffer("DAP Console", { filetype = "dapui_console" })
  local console_buf = -1
  local autoscroll = true
  ---@nodoc
  local function get_buf()
    if nio.api.nvim_buf_is_loaded(console_buf) then
      return console_buf
    end
    -- A hidden console can survive :bunload with a valid ID but no attachment.
    util.release_buffer(allocate)
    local buf = allocate()
    console_buf = buf
    autoscroll = true
    vim.keymap.set("n", "G", function()
      if console_buf == buf then
        autoscroll = true
      end
      vim.cmd("normal! G")
    end, { silent = true, buffer = console_buf })
    nio.api.nvim_create_autocmd({ "InsertEnter", "CursorMoved" }, {
      group = nio.api.nvim_create_augroup("DAPUIConsole", { clear = true }),
      buffer = console_buf,
      callback = function()
        local active_buf = nio.api.nvim_win_get_buf(0)
        if active_buf == console_buf then
          local lnum = nio.api.nvim_win_get_cursor(0)[1]
          autoscroll = lnum == nio.api.nvim_buf_line_count(console_buf)
        end
      end,
    })
    nio.api.nvim_buf_attach(console_buf, false, {
      on_lines = function()
        if console_buf ~= buf then
          return true
        end
        local active_buf = nio.api.nvim_win_get_buf(0)

        if autoscroll and vim.fn.mode() == "n" and active_buf == console_buf then
          vim.cmd("normal! G")
        end
      end,
    })
    return console_buf
  end

  -- nvim-dap calls this hook to place the debuggee's integrated terminal in
  -- our buffer. Terminal output drives updates directly.
  dap.defaults.fallback.terminal_win_cmd = function()
    local previous = get_buf()
    if vim.bo[previous].buftype ~= "terminal" then
      return previous
    end
    -- A second runInTerminal needs an empty buffer. Keep the first PTY
    -- alive and move only the console splits still showing its output.
    console_buf = -1
    local next_buf = get_buf()
    require("dapui.windows").replace_console(previous, next_buf)
    return next_buf
  end

  function dapui.elements.console.render() end

  function dapui.elements.console.buffer()
    return get_buf()
  end

  function dapui.elements.console.float_defaults()
    return { width = 80, height = 20, enter = true }
  end

  function dapui.elements.console.dispose()
    console_buf = -1
    util.release_buffer(allocate)
  end

  return dapui.elements.console
end
