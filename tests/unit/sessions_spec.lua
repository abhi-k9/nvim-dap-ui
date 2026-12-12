local dap = require("dap")
local ui = require("dapui")
describe("selecting debug sessions", function()
  it("finds nested sessions and ignores sessions closed while choosing", function()
    local sessions, select, ui_select = dap.sessions, dap.set_session, vim.ui.select
    local child = { id = 2, config = { name = "child" } }
    local parent = { id = 1, config = { name = "parent" }, children = { [2] = child } }
    local active, cb
    dap.sessions = function()
      return { [1] = parent }
    end
    dap.set_session = function(s)
      active = s
    end
    vim.ui.select = function(items, opts, choose)
      assert.same({ parent, child }, items)
      assert.truthy(opts.format_item(child):find("child", 1, true))
      cb = choose
    end
    local ok, err = pcall(function()
      ui.select_session(2)
      assert.equal(child, active)
      ui.select_session(1)
      assert.equal(parent, active)
      ui.select_session()
      parent.children = {}
      cb(child)
      assert.equal(parent, active)
    end)
    dap.sessions, dap.set_session, vim.ui.select = sessions, select, ui_select
    assert(ok, err)
  end)
end)
