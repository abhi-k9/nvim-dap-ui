local api = vim.api
local dap = require("dap")
local Console = require("dapui.elements.console")

describe("console and REPL autoscroll", function()
  local console, original_terminal, console_buf, repl_buf

  local function open_repl()
    dap.repl.open()
    repl_buf = vim.fn.bufnr("dap-repl")
    assert.True(api.nvim_buf_is_valid(repl_buf))
  end

  local function check_handlers()
    for _, buf in ipairs({ console_buf, repl_buf }) do
      for _, event in ipairs({ "CursorMoved", "InsertEnter" }) do
        assert.equal(1, #api.nvim_get_autocmds({ buffer = buf, event = event }))
      end
    end
  end

  before_each(function()
    original_terminal = dap.defaults.fallback.terminal_win_cmd
    console = Console()
  end)

  after_each(function()
    dap.defaults.fallback.terminal_win_cmd = original_terminal
    dap.repl.close()
    for _, buf in ipairs({ console_buf, repl_buf }) do
      if api.nvim_buf_is_valid(buf) then
        api.nvim_buf_delete(buf, { force = true })
      end
    end
  end)

  it("replaces an unloaded console before handing it to a new terminal", function()
    console_buf = console.buffer()
    local old = console_buf
    vim.cmd("bunload! " .. old)
    assert.False(api.nvim_buf_is_loaded(old))
    console_buf = dap.defaults.fallback.terminal_win_cmd()
    assert.True(api.nvim_buf_is_loaded(console_buf))
    assert.equal(console_buf, console.buffer())
    open_repl()
    check_handlers()
    assert.False(api.nvim_buf_is_valid(old))
  end)

  it("keeps an occupied terminal alive while acquiring another console", function()
    local acquire = dap.defaults.fallback.terminal_win_cmd
    local first = acquire()
    local channel = api.nvim_open_term(first, {})
    console_buf = acquire()
    assert.not_equal(first, console_buf)
    assert.equal(console_buf, console.buffer())
    assert.equal("nofile", vim.bo[console_buf].buftype)
    api.nvim_chan_send(channel, "still running")
    assert.True(vim.wait(1000, function()
      return api.nvim_buf_get_lines(first, 0, 1, false)[1]:find("still running", 1, true) ~= nil
    end))
    api.nvim_buf_delete(first, { force = true })
  end)

  it("preserves console handlers when opening and recreating the REPL", function()
    console_buf = console.buffer()
    open_repl()
    check_handlers()
    dap.repl.close()
    if api.nvim_buf_is_valid(repl_buf) then
      api.nvim_buf_delete(repl_buf, { force = true })
    end
    open_repl()
    check_handlers()
  end)

  it("preserves REPL handlers when opening and recreating the console", function()
    open_repl()
    console_buf = console.buffer()
    check_handlers()
    api.nvim_buf_delete(console_buf, { force = true })
    console_buf = console.buffer()
    check_handlers()

    -- New output must not pull either cursor away from scrollback.
    api.nvim_set_current_win(vim.fn.bufwinid(repl_buf))
    dap.repl.append("one\ntwo\nthree")
    api.nvim_win_set_cursor(0, { 1, 0 })
    api.nvim_exec_autocmds("CursorMoved", { buffer = repl_buf })
    dap.repl.append("four")
    assert.equal(1, api.nvim_win_get_cursor(0)[1])

    vim.cmd("split")
    api.nvim_set_current_buf(console_buf)
    vim.bo[console_buf].modifiable = true
    api.nvim_buf_set_lines(console_buf, 0, -1, false, { "one", "two", "three" })
    api.nvim_win_set_cursor(0, { 1, 0 })
    api.nvim_exec_autocmds("CursorMoved", { buffer = console_buf })
    api.nvim_buf_set_lines(console_buf, -1, -1, false, { "four" })
    assert.equal(1, api.nvim_win_get_cursor(0)[1])
    api.nvim_win_close(0, true)
  end)
end)
