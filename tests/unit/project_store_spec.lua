-- Each RPC child runs the actual plugin in its own editor. Synchronous calls
-- put both readers before the first write without relying on timers.
describe("shared project state", function()
  local dir, jobs, watches, breaks
  local function editor()
    local id = vim.fn.jobstart({
      vim.v.progpath,
      "--embed",
      "--headless",
      "--noplugin",
      "-n",
      "-i",
      "NONE",
      "-u",
      "tests/init.vim",
    }, { rpc = true, env = { HOME = dir, XDG_STATE_HOME = dir .. "/state" } })
    assert.True(id > 0)
    jobs[#jobs + 1] = id
    local function run(code, ...)
      return vim.rpcrequest(id, "nvim_exec_lua", code, { ... })
    end
    local paths = run(
      [[
      local root = ...
      vim.cmd.cd(root)
      vim.cmd.edit("sample.lua")
      source = vim.api.nvim_get_current_buf()
      ui = require("dapui")
      messages = {}
      vim.notify = function(message) messages[#messages+1] = message end
      function start()
        ui.setup({persist_watches=true, persist_breakpoints=true, controls={enabled=false}})
        ui.open(1)
        list = ui.elements.watches
        list.get()
      end
      function expressions()
        return vim.tbl_map(function(item) return item.expression end,list.get())
      end
      return {require("dapui.watch_store").path(root),
        require("dapui.breakpoint_store").path(vim.api.nvim_buf_get_name(source))}
    ]],
      dir
    )
    watches, breaks = unpack(paths)
    return run
  end
  local function write(path, data)
    vim.fn.mkdir(vim.fs.dirname(path), "p")
    assert.equal(0, vim.fn.writefile({ data }, path))
  end
  local function read(path)
    return vim.json.decode(table.concat(vim.fn.readfile(path), "\n"))
  end
  before_each(function()
    jobs, dir = {}, vim.fn.tempname()
    vim.fn.mkdir(dir .. "/.git", "p")
    write(dir .. "/sample.lua", "return 42")
  end)
  after_each(function()
    for _, id in ipairs(jobs) do
      vim.fn.jobstop(id)
    end
    vim.fn.jobwait(jobs, 3000)
    vim.fn.delete(dir, "rf")
  end)

  it("preserves ordered appends from two live editors, including duplicates", function()
    local a, b = editor(), editor()
    write(watches, '["initial"]')
    a("start()")
    b("start()")
    a("list.add('from A')")
    b("list.add('from B')")
    assert.same({ "initial", "from A", "from B" }, read(watches))
    assert.same(read(watches), b("return expressions()"))
    a("list.add('from A')")
    assert.same({ "initial", "from A", "from B", "from A" }, read(watches))
    a("list.edit(3,'updated')")
    assert.same({ "initial", "from A", "updated", "from A" }, read(watches))
  end)

  it("protects a newer edit from stale removals and supports explicit reload", function()
    local a, b = editor(), editor()
    write(watches, '["first","second"]')
    a("start()")
    b("start()")
    a("list.edit(1,'newer')")
    b("list.remove(1); list.add('local')")
    assert.same({ "newer", "second" }, read(watches))
    assert.same({ "second", "local" }, b("return expressions()"))
    local warning = b("return table.concat(messages)")
    assert.truthy(warning:find(watches, 1, true))
    assert.truthy(warning:find("reload", 1, true))
    assert.True(b("return list.reload()"))
    b("list.remove(2)")
    assert.same({ "newer" }, read(watches))
  end)

  it("does not overwrite malformed, wrong-shaped or deleted watch state", function()
    local a = editor()
    write(watches, '["old"]')
    a("start()")
    for _, text in ipairs({ "not json", '["old",false]', "{}" }) do
      write(watches, text)
      a("list.add('local')")
      assert.same({ text }, vim.fn.readfile(watches))
      assert.False(a("return list.reload()"))
    end
    assert.equal(4, #a("return expressions()"))
    vim.fn.delete(watches)
    a("list.edit(1,'stale')")
    assert.is_nil(vim.uv.fs_stat(watches))
    assert.True(a("return list.reload()"))
    a("list.add('recovered')")
    assert.same({ "recovered" }, read(watches))
  end)

  it("keeps another editor's breakpoint changes through saves and disposal", function()
    local a, b = editor(), editor()
    write(breaks, '[{"line":1,"condition":"old"}]')
    a("start()")
    b("start()")
    local edit = [[
      local condition = ...
      vim.ui.input=function(_,done) done(condition) end
      local pane=ui.elements.breakpoints
      pane.render()
      require("dapui.tests.util").get_mappings(pane.buffer()).e(3)
    ]]
    a(edit, "new")
    b(edit, "stale")
    b("vim.cmd.write(); start(); ui.setup()")
    assert.equal("new", read(breaks)[1].condition)
    write(breaks, "{broken")
    a(edit, "another")
    -- The other editor already wrote sample.lua. Trigger this editor's
    -- save hook without Neovim asking to replace the changed source.
    a("vim.api.nvim_exec_autocmds('BufWritePost', { buffer = source }); ui.setup()")
    assert.same({ "{broken" }, vim.fn.readfile(breaks))
  end)

  it("detects an external replacement during the temporary write", function()
    local a = editor()
    write(watches, '["before"]')
    a("start()")
    a(
      [[
      local path = ...
      local write = vim.uv.fs_write
      vim.uv.fs_write = function(...)
        vim.uv.fs_write = write
        local result = write(...)
        vim.fn.writefile({ "broken" }, path)
        return result
      end
      list.add("local")
    ]],
      watches
    )
    assert.same({ "broken" }, vim.fn.readfile(watches))
    assert.same({ vim.fs.basename(watches) }, vim.fn.readdir(vim.fs.dirname(watches)))
  end)

  it("merges simultaneous first-use lists and refuses a changed prefix", function()
    local a, b = editor(), editor()
    a("start()")
    b("start()")
    a("list.add('first')")
    b("list.add('second')")
    assert.same({ "first", "second" }, read(watches))
    a("list.reload(); list.edit(1,'other')")
    b("list.add('third')")
    assert.same({ "other", "second" }, read(watches))
  end)

  it("respects a held lock and cleans up after failed publication", function()
    local a = editor()
    a("start()")
    local lock = watches .. ".lock"
    vim.fn.mkdir(lock, "p")
    a("list.add('blocked')")
    assert.is_nil(vim.uv.fs_stat(watches))
    assert.equal("directory", vim.uv.fs_stat(lock).type)
    vim.fn.delete(lock, "d")
    a([[
      local rename=vim.uv.fs_rename
      vim.uv.fs_rename=function() return nil,"injected rename failure" end
      list.add("pending")
      vim.uv.fs_rename=rename
    ]])
    assert.same({}, vim.fn.readdir(vim.fs.dirname(watches)))
    a("list.add('retry')")
    assert.same({ "blocked", "pending", "retry" }, read(watches))
  end)
end)
