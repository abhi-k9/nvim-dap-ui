local nio = require("nio")
local config = require("dapui.config")
local Canvas = require("dapui.render.canvas")
local Watches = require("dapui.components.watches")
local mocks = require("dapui.tests.mocks")
local Store = require("dapui.watch_store")

describe("watch workflows", function()
  local cwd, dir, client
  before_each(function()
    cwd, dir = vim.fn.getcwd(-1, -1), vim.fn.tempname()
    -- The marker makes one/src share the root watch file. The sibling two
    -- exercises the working-directory fallback outside Git.
    vim.fn.mkdir(dir .. "/one/.git", "p")
    vim.fn.mkdir(dir .. "/one/src", "p")
    vim.fn.mkdir(dir .. "/two", "p")
    vim.cmd.cd(dir .. "/one")
    client = mocks.client()
  end)
  after_each(function()
    vim.cmd.cd(cwd)
    for _, name in ipairs({ "one", "two" }) do
      vim.fn.delete(Store.path(dir .. "/" .. name))
    end
    vim.fn.delete(dir, "rf")
    client.shutdown()
    config.setup()
  end)

  it("keeps persistence opt-in", function()
    local first = Watches(client, function() end)
    first.add("temporary")
    assert.same({}, Watches(client, function() end).get())
    assert.equal(0, vim.fn.filereadable(Store.path(dir .. "/one")))
  end)

  it(
    "restores ordered expressions across setup, edits, subdirectories and project switches",
    function()
      config.setup({ persist_watches = true })
      local first = Watches(client, function() end)
      first.add("a")
      first.add("x")
      first.add("c")
      first.edit("b", 2)
      first.remove(1)
      first.expand(1)
      vim.cmd.cd(dir .. "/one/src")
      local second = Watches(client, function() end)
      assert.same(
        { { expression = "b", expanded = false }, { expression = "c", expanded = false } },
        second.get()
      )
      vim.cmd.cd(dir .. "/two")
      assert.same({}, second.get())
      second.add("other")
      vim.cmd.cd(dir .. "/one")
      assert.equal("b", second.get()[1].expression)
      second.remove(2)
      second.remove(1)
      assert.same({}, Watches(client, function() end).get())
    end
  )

  nio.tests.it("submits the watch child edit to the adapter exactly once", function()
    client.shutdown()
    local requests = {}
    client = mocks.client({
      current_frame = { id = 3 },
      capabilities = { supportsSetVariable = true },
      requests = {
        scopes = function()
          return { scopes = {} }
        end,
        evaluate = function()
          return { result = "obj", variablesReference = 7 }
        end,
        variables = function()
          return { variables = { { name = "count", value = "3", variablesReference = 0 } } }
        end,
        setVariable = function(args)
          requests[#requests + 1] = args
          return { value = args.value }
        end,
      },
    })
    local watches = Watches(client, function() end)
    client.emit("scopes", { frameId = 3 })
    nio.sleep(1)
    watches.add("obj")
    watches.expand(1)
    local canvas = Canvas.new()
    watches.render(canvas)
    canvas.mappings.edit[2][1]()
    canvas = Canvas.new()
    watches.render(canvas)
    assert.equal("3", canvas.prompt.fill)
    canvas.prompt.callback("4")
    nio.sleep(10)
    assert.same({ { variablesReference = 7, name = "count", value = "4" } }, requests)
    assert.same({ { expression = "obj", expanded = true } }, watches.get())
  end)

  it("rejects stale row actions and prompt submissions after a project switch", function()
    config.setup({ persist_watches = true })
    local watches = Watches(client, function() end)
    watches.add("first")
    local old = Canvas.new()
    watches.render(old)
    vim.cmd.cd(dir .. "/two")
    watches.add("second")
    old.mappings.remove[1][1]()
    old.mappings.edit[1][1]()
    old.prompt.callback("obsolete")
    assert.same(
      { { expression = "second", expanded = false } },
      Store.load(Store.path(dir .. "/two"))
    )
    vim.cmd.cd(dir .. "/one")
    assert.equal("first", watches.get()[1].expression)
  end)

  nio.tests.it("caches manual watch values and shows changes across stops", function()
    config.setup({ watch_refresh = "manual", render = { show_previous = true } })
    client.shutdown()
    local count = 0
    client = mocks.client({
      current_frame = { id = 3 },
      requests = {
        evaluate = function()
          count = count + 1
          return { result = tostring(count), variablesReference = 0 }
        end,
      },
    })
    local watches = Watches(client, function() end)
    watches.add("n")
    local function render()
      local canvas = Canvas.new()
      watches.render(canvas)
      return canvas.lines[1]
    end
    assert.truthy(render():find("Refresh", 1, true))
    assert.equal(0, count)
    watches.refresh()
    assert.truthy(render():find("n = 1", 1, true))
    render()
    assert.equal(1, count)
    client.variables.refresh()
    assert.truthy(render():find("Refresh", 1, true))
    watches.refresh()
    assert.truthy(render():find("n = 2 (was 1)", 1, true))
    assert.equal(2, count)
  end)
end)
