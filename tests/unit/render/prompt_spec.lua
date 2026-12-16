describe("prompt prefill", function()
  local child

  local function lua(code)
    return vim.rpcrequest(child, "nvim_exec_lua", code, {})
  end

  before_each(function()
    -- Use a separate event loop so Neovim consumes real input between RPC calls.
    child = vim.fn.jobstart({
      vim.v.progpath,
      "--embed",
      "--headless",
      "--noplugin",
      -- Parallel specs can create unnamed buffers in the same swap directory.
      -- This embedded editor only holds disposable prompt input.
      "-n",
      "-i",
      "NONE",
      "-u",
      "tests/init.vim",
    }, { rpc = true })
    lua([[
      api = vim.api
      source_win = api.nvim_get_current_win()
      vim.cmd("new")
      prompt_win = api.nvim_get_current_win()
      buffer = api.nvim_get_current_buf()
      function edit()
        local canvas = require("dapui.render.canvas").new()
        canvas:write("watch result\n")
        canvas:set_prompt("> ", function(value) submitted = value end, { fill = "my_expr" })
        canvas:render_buffer(buffer, require("dapui.config").element_mapping("watches"))
      end
    ]])
  end)

  after_each(function()
    vim.fn.jobstop(child)
    vim.fn.jobwait({ child }, 1000)
  end)

  it("keeps prefill in the editable line and submits the first typed characters", function()
    lua("edit()")
    assert.True(vim.wait(1000, function()
      return lua("return vim.fn.mode()") == "i"
    end))
    assert.same(
      { "watch result", "> my_expr" },
      lua("return api.nvim_buf_get_lines(buffer, 0, -1, false)")
    )
    vim.rpcrequest(child, "nvim_input", "XYZ<CR>")
    assert.True(vim.wait(1000, function()
      return lua("return submitted") == "my_exprXYZ"
    end))
  end)

  it("leaves a newly focused window ready for its own input", function()
    lua("edit(); api.nvim_set_current_win(source_win)")
    assert.equal("n", lua("return vim.fn.mode()"))
    vim.rpcrequest(child, "nvim_input", "iXYZ<Esc>")
    assert.True(vim.wait(1000, function()
      return lua("return api.nvim_get_current_line()") == "XYZ"
    end))
    assert.equal("> my_expr", lua("return api.nvim_buf_get_lines(buffer, -2, -1, false)[1]"))
  end)

  it("ignores an edit superseded by a redraw", function()
    lua([[edit(); api.nvim_buf_set_lines(buffer, 0, -1, false, { "new result", "> " })
      api.nvim_win_set_cursor(prompt_win, { 1, 0 })]])
    assert.equal("n", lua("return vim.fn.mode()"))
    assert.same({ 1, 0 }, lua("return api.nvim_win_get_cursor(prompt_win)"))
  end)
  it("round-trips newlines and literal backslashes in a multiline edit", function()
    lua([[
      local canvas=require("dapui.render.canvas").new()
      canvas:write("result\n")
      canvas:set_prompt("> ",function(value) submitted=value end,{fill="x\\n +\ny"})
      canvas:render_buffer(buffer,require("dapui.config").element_mapping("watches"))
    ]])
    assert.True(vim.wait(1000, function()
      return lua("return vim.fn.mode()") == "i"
    end))
    vim.rpcrequest(child, "nvim_input", "<CR>")
    assert.True(vim.wait(1000, function()
      return lua("return submitted") == "x\\n +\ny"
    end))
  end)
end)
