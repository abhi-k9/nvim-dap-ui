local nio = require("nio")
local Breakpoints = require("dapui.elements.breakpoints")
local a = nio.tests
local tests = require("dapui.tests")
tests.bootstrap()
local mocks = tests.mocks

describe("breakpoints element", function()
  local client, breakpoints, buf
  local init_bps = {
    test_a = {
      lines = {
        "line_a_1",
        "line_a_2",
        "line_a_3",
      },
      bps = {
        [1] = {},
        [3] = { condition = "a + 3 == 3" },
      },
    },
    test_b = {
      lines = {
        "line_b_1",
        "line_b_2",
        "line_b_3",
      },
      bps = {
        [2] = { log_message = "here" },
      },
    },
  }
  a.before_each(function()
    client = mocks.client({
      current_frame = {
        id = 1,
        line = 1,
        source = {
          path = "test_a",
        },
      },
    })
    -- Breakpoints belong to source buffers. Populate those first so the pane
    -- can show and navigate the same lines the debugger would mark.
    for path, data in pairs(init_bps) do
      local path_buf = vim.api.nvim_create_buf(true, true)
      nio.api.nvim_buf_set_name(path_buf, path)
      nio.api.nvim_buf_set_lines(path_buf, 0, -1, false, data.lines)
      for line, bp in pairs(data.bps) do
        client.breakpoints.toggle(path_buf, line, bp)
      end
    end
    breakpoints = Breakpoints(client)
    breakpoints.render()
    buf = breakpoints.buffer()
  end)

  after_each(function()
    require("dapui.util").stop_render_tasks()
    client.shutdown()
    pcall(vim.api.nvim_buf_delete, buf, { force = true })
    for path, _ in pairs(init_bps) do
      local path_buf = vim.fn.bufnr(path)
      pcall(vim.api.nvim_buf_delete, path_buf, { force = true })
    end
    breakpoints = nil
  end)

  a.it("renders lines", function()
    local lines = nio.api.nvim_buf_get_lines(buf, 0, -1, false)
    assert.same({
      "test_a:",
      " 1 line_a_1",
      " 3 line_a_3",
      "   Condition: a + 3 == 3",
      "",
      "test_b:",
      " 2 line_b_2",
      "   Log Message: here",
    }, lines)
  end)

  a.it("renders highlights", function()
    local highlights = tests.util.get_highlights(buf)
    assert.same({
      { "DapUIBreakpointsPath", 0, 0, 0, 6 },
      { "DapUIBreakpointsCurrentLine", 1, 1, 1, 2 },
      { "DapUIBreakpointsLine", 2, 1, 2, 2 },
      { "DapUIBreakpointsInfo", 3, 3, 3, 13 },
      { "DapUIBreakpointsPath", 5, 0, 5, 6 },
      { "DapUIBreakpointsLine", 6, 1, 6, 2 },
      { "DapUIBreakpointsInfo", 7, 3, 7, 15 },
    }, highlights)
  end)

  a.it("only highlights the exact source, never a pattern match or adapter path hint", function()
    local function indicator(source)
      client.session.current_frame.source = source
      breakpoints.render()
      return tests.util.get_highlights(buf)[2][1]
    end
    local count = #vim.api.nvim_list_bufs()
    assert.same("DapUIBreakpointsLine", indicator({ path = "test_[a]" }))
    assert.same("DapUIBreakpointsLine", indicator({ path = "test_a", sourceReference = 11 }))
    local uri = require("vim.uri")
    local path = vim.fn.fnamemodify("test_a", ":p")
    assert.same(
      "DapUIBreakpointsCurrentLine",
      indicator({ path = (uri.from_fname or uri.uri_from_fname)(path) })
    )
    assert.same(count, #vim.api.nvim_list_bufs())
  end)

  a.it("renders highlights with toggled breakpoint", function()
    local keymaps = tests.util.get_mappings(buf)
    keymaps.t(3)
    local highlights = tests.util.get_highlights(buf)
    assert.same({
      { "DapUIBreakpointsPath", 0, 0, 0, 6 },
      { "DapUIBreakpointsCurrentLine", 1, 1, 1, 2 },
      { "DapUIBreakpointsDisabledLine", 2, 1, 2, 2 },
      { "DapUIBreakpointsInfo", 3, 3, 3, 13 },
      { "DapUIBreakpointsPath", 5, 0, 5, 6 },
      { "DapUIBreakpointsLine", 6, 1, 6, 2 },
      { "DapUIBreakpointsInfo", 7, 3, 7, 15 },
    }, highlights)
  end)

  a.it("deletes the last disabled breakpoint and its file heading", function()
    local function row(text)
      breakpoints.render()
      for i, line in ipairs(nio.api.nvim_buf_get_lines(buf, 0, -1, false)) do
        if line:find(text, 1, true) then
          return i
        end
      end
    end
    local line = row("line_b_2")
    tests.util.get_mappings(buf).t(line)
    tests.util.get_mappings(buf).d(row("line_b_2"))
    assert.is_nil(row("test_b:"))
    assert.is_nil(row("line_b_2"))
  end)

  a.it("edits, clears and cancels breakpoint fields while preserving enabled state", function()
    local select_ui, input_ui = vim.ui.select, vim.ui.input
    local selected, input = 2, "4"
    local ok, err = pcall(function()
      vim.ui.select = function(items, _, cb)
        cb(items[selected])
      end
      vim.ui.input = function(_, cb)
        cb(input)
      end
      local function action(key)
        breakpoints.render()
        tests.util.get_mappings(buf)[key](3)
      end
      local function bp()
        return client.breakpoints.get_buf(vim.fn.bufnr("test_a"))[2]
      end
      action("e")
      assert.equal("4", bp().hitCondition)
      assert.equal("a + 3 == 3", bp().condition)
      action("t")
      selected, input = 3, "item={i}"
      action("e")
      assert.is_nil(bp())
      action("t")
      assert.equal("item={i}", bp().logMessage)
      selected, input = 1, nil
      action("e")
      assert.equal("a + 3 == 3", bp().condition)
      selected, input = 2, ""
      action("e")
      assert.is_nil(bp().hitCondition)
      assert.equal("item={i}", bp().logMessage)
    end)
    vim.ui.select, vim.ui.input = select_ui, input_ui
    assert(ok, err)
  end)

  a.it("anchors a disabled breakpoint to its source line across edits", function()
    local source = vim.fn.bufnr("test_a")
    local key = tests.util.get_mappings(buf)
    key.t(3)
    vim.api.nvim_buf_set_lines(source, 0, 0, false, { "added" })
    breakpoints.render()
    assert.equal(" 4 line_a_3", vim.api.nvim_buf_get_lines(buf, 2, 3, false)[1])
    key.t(3)
    assert.equal(4, client.breakpoints.get_buf(source)[2].line)
    local ns = vim.api.nvim_create_namespace("dapui.disabled")
    assert.same({}, vim.api.nvim_buf_get_extmarks(source, ns, 0, -1, {}))
  end)

  a.it("shows the adapter's reason for rejecting a breakpoint", function()
    require("dap.breakpoints").set_state(
      vim.fn.bufnr("test_a"),
      { line = 1, verified = false, message = "No executable code" }
    )
    breakpoints.render()
    assert.equal("   Rejected: No executable code", vim.api.nvim_buf_get_lines(buf, 2, 3, false)[1])
  end)
end)
