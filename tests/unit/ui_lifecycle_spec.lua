local api = vim.api
local dap = require("dap")
local ui = require("dapui")
local windows = require("dapui.windows")
local mappings = require("dapui.tests.util").get_mappings

local function lines(name)
  return table.concat(api.nvim_buf_get_lines(ui.elements[name].buffer(), 0, -1, false), "\n")
end

local function emit(event, session, ...)
  for _, listener in pairs(dap.listeners.after[event]) do
    listener(session, ...)
  end
end

describe("UI ownership and delayed responses", function()
  local session, original, calls
  before_each(function()
    original = dap.session
    session = { seq = 1, current_frame = { id = 12 }, threads = {}, capabilities = {} }
    calls = {}
    function session:request(command, args, cb)
      local seq = self.seq
      self.seq = seq + 1
      calls[#calls + 1] = { command, args }
      if command == "variables" then
        cb(nil, { variables = { { name = "answer", value = "42", variablesReference = 0 } } }, seq)
      elseif command == "evaluate" then
        cb(nil, { result = "ok", variablesReference = 0 }, seq)
      end
    end
    dap.session = function()
      return session
    end
    ui.setup({ controls = { enabled = false } })
  end)
  after_each(function()
    dap.session = original
    ui.setup({ controls = { enabled = false } })
    require("dapui.util").stop_render_tasks()
  end)

  it("moves only the managed console split when another terminal starts", function()
    ui.open()
    local acquire = dap.defaults.fallback.terminal_win_cmd
    local first = acquire()
    local pane = vim.fn.bufwinid(first)
    assert.Not.equal(-1, pane)
    api.nvim_open_term(first, {})
    local second = acquire()
    assert.Not.equal(first, second)
    assert.equal(second, api.nvim_win_get_buf(pane))
    assert.True(windows.visible("console"))
    assert.True(api.nvim_buf_is_loaded(first))
    ui.close()
    assert.False(api.nvim_win_is_valid(pane))
    api.nvim_buf_delete(first, { force = true })
  end)

  it("leaves unsaved files and the nvim-dap REPL alone across setup", function()
    local path = vim.fn.tempname() .. "-DAP Watches.md"
    vim.fn.writefile({ "original" }, path)
    vim.cmd.edit(path)
    local file = api.nvim_get_current_buf()
    api.nvim_buf_set_lines(file, 0, -1, false, { "draft" })
    local repl = ui.elements.repl.buffer()
    ui.open(1)
    assert.Not.equal(file, ui.elements.watches.buffer())
    ui.setup()
    assert.True(vim.bo[file].modified)
    assert.same({ "draft" }, api.nvim_buf_get_lines(file, 0, -1, false))
    assert.True(api.nvim_buf_is_loaded(repl))
    api.nvim_buf_delete(file, { force = true })
    vim.fn.delete(path)
  end)

  it("rejects invalid indices and setup options before changing any windows", function()
    ui.open()
    local before = vim.fn.winlayout()
    for _, index in ipairs({ 0, -1, 1.5, 3, "2" }) do
      for _, action in ipairs({ ui.open, ui.toggle, ui.close }) do
        assert.False(pcall(action, { layout = index }))
      end
    end
    assert.False(pcall(ui.setup, { render = { max_value_lines = 0 } }))
    assert.same(before, vim.fn.winlayout())
  end)

  it("turns off old force-buffer and toolbar listeners during a config reload", function()
    ui.setup()
    ui.open()
    local repl = ui.elements.repl.buffer()
    api.nvim_buf_delete(repl, { force = true })
    ui.setup({ force_buffers = false, restore_layout = false, controls = { enabled = false } })
    ui.open(1)
    vim.wait(25)
    assert.same({}, api.nvim_get_autocmds({ group = "DapuiWindowsSetup" }))
    assert.same({}, api.nvim_get_autocmds({ group = "DAPUIControls" }))
    assert.is_nil(dap.listeners.after.threads.dapui_controls)
  end)

  it("restores buffer-local keys after an external float close", function()
    local buf = ui.elements.watches.buffer()
    local previous = function() end
    vim.keymap.set("n", "q", previous, { buffer = buf })
    ui.float_element("watches")
    assert.Not.equal(previous, mappings(buf).q)
    api.nvim_win_close(windows.float().win_id, true)
    ui.open(1)
    assert.equal(previous, mappings(buf).q)
    assert.is_nil(mappings(buf)["<Esc>"])
  end)

  it("evaluates a REPL expression once across redraws, close and invalidation", function()
    ui.eval("bump()", { context = "repl" })
    assert.True(vim.wait(500, function()
      return lines("hover"):find("ok", 1, true) ~= nil
    end))
    ui.update_render({ indent = 2 })
    vim.wait(25)
    windows.close_float("hover")
    ui.open(1)
    emit("event_invalidated", session, { areas = { "variables" } })
    vim.wait(25)
    assert.equal(1, #calls)
    assert.equal("", lines("hover"))
  end)

  it("discards a response arriving after the hover was closed", function()
    local reply
    function session:request(_, _, cb)
      reply = cb
    end
    ui.eval("late")
    assert.is_function(reply)
    windows.close_float("hover")
    reply(nil, { result = "stale", variablesReference = 0 })
    vim.wait(25)
    assert.equal("", lines("hover"))
  end)

  it("defers hidden work and ignores other sessions and obsolete frames", function()
    local function scopes(s, id, ref)
      emit(
        "scopes",
        s,
        nil,
        { scopes = { { name = "Locals", variablesReference = ref } } },
        { frameId = id },
        100
      )
    end
    scopes(session, 12, 42)
    assert.same({}, calls)
    ui.open(1)
    assert.True(vim.wait(500, function()
      return lines("scopes"):find("answer", 1, true) ~= nil
    end))
    scopes(session, 11, 41)
    scopes({}, 12, 43)
    emit("event_terminated", {}, {})
    emit("threads", session, { message = "failed" })
    vim.wait(25)
    assert.equal(1, #calls)
    assert.equal(42, calls[1][2].variablesReference)
    assert.truthy(lines("scopes"):find("answer", 1, true))
  end)

  it("defers an expanded expensive scope until the pane is visible again", function()
    local function registers(seq)
      local scopes = { { name = "Registers", expensive = true, variablesReference = 42 } }
      session.current_frame = { id = 12, scopes = scopes }
      emit("scopes", session, nil, { scopes = scopes }, { frameId = 12 }, seq)
    end
    registers(1)
    ui.open(1)
    assert.same({}, calls)
    mappings(ui.elements.scopes.buffer())["<CR>"](1)
    assert.True(vim.wait(500, function()
      return #calls == 1
    end))
    ui.close()
    session.current_frame = nil
    emit("event_continued", session, {})
    registers(3)
    vim.wait(180)
    assert.equal(1, #calls)
    ui.open(1)
    assert.True(vim.wait(500, function()
      return #calls == 2
    end))
    ui.update_render({ indent = 2 })
    vim.wait(25)
    assert.equal(2, #calls)
    assert.truthy(lines("scopes"):find("answer", 1, true))
  end)

  it("reuses the native scope snapshot only until invalidation", function()
    local scopes = {
      {
        name = "Locals",
        variablesReference = 7,
        variables = { { name = "native", value = "1", variablesReference = 0 } },
      },
    }
    session.current_frame.scopes = scopes
    emit("scopes", session, nil, { scopes = scopes }, { frameId = 12 }, 10)
    ui.open(1)
    assert.truthy(lines("scopes"):find("native", 1, true))
    assert.same({}, calls)
    emit("event_invalidated", session, {})
    assert.True(vim.wait(500, function()
      return lines("scopes"):find("answer", 1, true) ~= nil
    end))
    assert.equal(1, #calls)
  end)

  it("keeps a late evaluation from appearing beside an edited expression", function()
    local replies = {}
    function session:request(_, args, cb)
      self.seq = self.seq + 1
      replies[args.expression] = cb
    end
    ui.elements.watches.add("before")
    ui.open(1)
    assert.True(vim.wait(500, function()
      return replies.before ~= nil
    end))
    ui.elements.watches.edit(1, "after")
    replies.before(nil, { result = "old", variablesReference = 0 })
    assert.True(vim.wait(500, function()
      return replies.after ~= nil
    end))
    assert.is_nil(lines("watches"):find("old", 1, true))
    replies.after(nil, { result = "new", variablesReference = 0 })
    assert.True(vim.wait(500, function()
      return lines("watches"):find("after = new", 1, true) ~= nil
    end))
  end)

  it("escapes a multiline watch in the editable prompt", function()
    ui.elements.watches.add("x +\ny")
    ui.open(1)
    local buf = ui.elements.watches.buffer()
    mappings(buf).e(2)
    assert.True(vim.wait(500, function()
      return lines("watches"):find("> x +\\ny", 1, true) ~= nil
    end))
    assert.equal("x +\ny", calls[1][2].expression)
    assert.equal(1, #calls)
  end)

  it("switches to a compact layout and restores the original layout and focus", function()
    local columns = vim.o.columns
    local focus = api.nvim_get_current_win()
    ui.setup({
      compact_width = columns,
      compact_layouts = { { position = "bottom", size = 5, elements = { "watches" } } },
    })
    ui.open()
    vim.o.columns = columns - 1
    api.nvim_exec_autocmds("VimResized", {})
    assert.equal(1, #windows.layouts)
    assert.True(windows.visible("watches"))
    assert.False(windows.visible("scopes"))
    vim.o.columns = columns
    api.nvim_exec_autocmds("VimResized", {})
    assert.equal(2, #windows.layouts)
    assert.True(windows.visible("scopes"))
    assert.equal(focus, api.nvim_get_current_win())
  end)
end)
