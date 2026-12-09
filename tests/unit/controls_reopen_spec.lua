local api = vim.api
local ui = require("dapui")
local dap = require("dap")

local function drain()
  local done = false
  vim.schedule(function()
    done = true
  end)
  assert.True(vim.wait(1000, function()
    return done
  end))
end

describe("reopening controls after a wipe", function()
  local function check_reopen(layouts)
    local focus = api.nvim_get_current_win()
    ui.setup({ controls = { enabled = true }, layouts = layouts })
    ui.open()
    drain()
    local win_count = #api.nvim_list_wins()

    local function toolbar()
      local buf = ui.elements.repl.buffer()
      local win = vim.fn.bufwinid(buf)
      assert.Not.equal(-1, win)
      local bar = vim.wo[win].winbar
      assert.Truthy(bar:find("v:lua._dapui.play@", 1, true), "missing play button")
      local handlers = api.nvim_get_autocmds({ group = "DAPUIControls" })
      assert.equal(4, #handlers)
      for _, handler in ipairs(handlers) do
        assert.equal(buf, handler.buffer)
      end
      assert.equal(focus, api.nvim_get_current_win())
      assert.equal(win_count, #api.nvim_list_wins())
      return buf, win, handlers[1].id
    end

    local old, old_win = toolbar()
    local layout = vim.fn.winlayout()
    local function replace_leaf(node, win)
      if node[1] == "leaf" then
        if node[2] == old_win then
          node[2] = win
        end
      else
        for _, child in ipairs(node[2]) do
          replace_leaf(child, win)
        end
      end
    end
    api.nvim_buf_delete(old, { force = true })
    ui.open()
    local replacement, win, id = toolbar()
    assert.Not.equal(old, replacement)
    -- Wiping the buffer can replace its split. Substitute only that window ID
    -- in the saved tree so the comparison still catches reordered siblings.
    replace_leaf(layout, win)
    assert.same(layout, vim.fn.winlayout())
    drain()
    assert.same({ replacement, win, id }, { toolbar() })

    local previous = dap.session()
    local target
    local current = {
      id = 101,
      config = { name = "replacement" },
      parent = {}, -- Keep this test session out of the root session registry.
      _pause = function(self)
        target = self
      end,
    }
    dap.set_session(current)
    local action = vim.wo[win].winbar:match("v:lua%._dapui%.(play)@")
    local ok, err = pcall(_dapui[action])
    dap.set_session(previous)
    assert(ok, err)
    assert.equal(current, target)

    api.nvim_buf_delete(replacement, { force = true })
    vim.schedule(ui.open)
    drain()
    assert.Not.equal(replacement, toolbar())
    for _ = 1, 10 do
      ui.close()
      ui.open()
      toolbar()
    end
    ui.close()
  end

  it("rebinds a REPL-only layout before stale callbacks run", function()
    check_reopen({ { position = "bottom", size = 8, elements = { "repl" } } })
  end)

  it("restores the missing split in the default layout", function()
    check_reopen()
  end)
end)
