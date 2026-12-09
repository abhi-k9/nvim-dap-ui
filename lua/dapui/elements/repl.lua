local nio = require("nio")
local dap = require("dap")

return function()
  local dapui = { elements = {} }

  ---@class dapui.elements.repl
  ---@toc_entry REPL
  ---@text
  --- The REPL provided by nvim-dap.
  dapui.elements.repl = {}

  ---@nodoc
  local function get_buffer()
    -- dap.repl.open() initializes the prompt and may create a split. Keep the
    -- buffer for our layout and close only a window created by that call.
    -- Comparing window IDs avoids depending on focus with indentline installed.
    local all_wins = nio.api.nvim_list_wins()
    local open_wins = {}
    for _, win in pairs(all_wins) do
      open_wins[win] = true
    end
    pcall(dap.repl.open, {})

    local buf = nio.fn.bufnr("dap-repl")

    for _, win in ipairs(nio.api.nvim_list_wins()) do
      if not open_wins[win] then
        pcall(nio.api.nvim_win_close, win, true)
        break
      end
    end
    return buf
  end

  local buf
  ---@nodoc
  function dapui.elements.repl.render() end

  ---@nodoc
  function dapui.elements.repl.buffer()
    if not nio.api.nvim_buf_is_valid(buf or -1) then
      buf = get_buffer()
    end
    return buf
  end

  ---@nodoc
  function dapui.elements.repl.float_defaults()
    return { width = 80, height = 20, enter = true }
  end

  return dapui.elements.repl
end
