local nio = require("nio")
local api = vim.api
local lib = require("dapui.client.lib")
local util = require("dapui.util")

describe("source navigation", function()
  local dir, original, client, jump, selected, context, notify
  before_each(function()
    original = api.nvim_get_current_buf()
    dir = vim.fn.tempname()
    vim.fn.mkdir(dir, "p")
    context, selected = {}, nil
    notify = util.notify
    util.notify = function() end
    client = {
      variables = {
        context = function()
          return context
        end,
      },
      session = {
        _frame_set = function(frame)
          selected = frame
        end,
      },
      request = {},
    }
    local navigation = lib(client)
    jump = function(source)
      navigation.jump_to_frame({ source = source, line = 1, column = 2 }, true)
    end
  end)

  after_each(function()
    util.notify = notify
    api.nvim_set_current_buf(original)
    for _, buf in ipairs(api.nvim_list_bufs()) do
      if api.nvim_buf_get_name(buf):find(dir, 1, true) then
        api.nvim_buf_delete(buf, { force = true })
      end
    end
    vim.fn.delete(dir, "rf")
  end)

  nio.tests.it(
    "opens the literal file and preserves edits even after it disappears from disk",
    function()
      local path = dir .. "/sample[1] $HOME 雪#%23.lua"
      vim.fn.writefile({ "exact" }, path)
      local other = dir .. "/sample1 $HOME 雪#%23.lua"
      vim.fn.writefile({ "other" }, other)
      local sibling = vim.fn.bufadd(other)
      vim.fn.bufload(sibling)
      local uri = require("vim.uri")
      jump({ path = (uri.from_fname or uri.uri_from_fname)(path) })
      assert.is_truthy(selected)
      assert.same("exact", api.nvim_get_current_line())
      assert.same({ 1, 1 }, api.nvim_win_get_cursor(0))
      local target = api.nvim_get_current_buf()
      api.nvim_set_current_line("unsaved")
      api.nvim_set_current_buf(original)
      vim.fn.delete(path)
      selected = nil
      jump({ path = path })
      assert.same(target, api.nvim_get_current_buf())
      assert.same("unsaved", api.nvim_get_current_line())
      assert.same({ "other" }, api.nvim_buf_get_lines(sibling, 0, -1, false))
      assert.is_truthy(selected)
    end
  )

  nio.tests.it("does not select or create a missing file URI", function()
    local uri = require("vim.uri")
    local before = api.nvim_list_bufs()
    jump({ path = (uri.from_fname or uri.uri_from_fname)(dir .. "/gone.lua") })
    assert.same(before, api.nvim_list_bufs())
    assert.is_nil(selected)
  end)

  nio.tests.it("rejects malformed source names without navigating", function()
    local count = #api.nvim_list_bufs()
    for _, path in ipairs({ {}, dir .. "/file\0.lua", "file:///tmp/test%00.lua" }) do
      jump({ path = path })
      assert.is_nil(selected)
      assert.same(original, api.nvim_get_current_buf())
      assert.same(count, #api.nvim_list_bufs())
    end
  end)

  nio.tests.it("decodes file URIs with a nested URL in the query", function()
    local path = dir .. "/literal #.lua"
    vim.fn.writefile({ "from disk" }, path)
    local uri = require("vim.uri")
    local encoded = (uri.from_fname or uri.uri_from_fname)(path):gsub("^file:///", "file:/")
    jump({ path = encoded .. "?from=https://example.org" })
    assert.same("from disk", api.nvim_get_current_line())
  end)

  nio.tests.it("reuses a custom URI verbatim", function()
    local path = "debug+v2://host" .. dir .. "/[x]?key=%23#pos"
    local buf = api.nvim_create_buf(false, true)
    api.nvim_buf_set_name(buf, path)
    api.nvim_buf_set_lines(buf, 0, -1, false, { "remote" })
    jump({ path = path })
    assert.same(buf, api.nvim_get_current_buf())
    assert.same("remote", api.nvim_get_current_line())
  end)

  nio.tests.it(
    "loads an unloaded URI through its read handler and rejects a renamed target",
    function()
      local remote = "debug+v2://host" .. dir .. "/remote.lua"
      api.nvim_create_autocmd("BufReadCmd", {
        pattern = "debug+v2://*",
        once = true,
        callback = function(event)
          api.nvim_buf_set_lines(event.buf, 0, -1, false, { "from handler" })
        end,
      })
      jump({ path = remote })
      assert.same(remote, api.nvim_buf_get_name(0))
      assert.same("from handler", api.nvim_get_current_line())
      local path = dir .. "/reload.lua"
      vim.fn.writefile({ "first" }, path)
      local target = vim.fn.bufadd(path)
      api.nvim_create_autocmd("BufReadPost", {
        buffer = target,
        once = true,
        callback = function()
          api.nvim_buf_set_name(target, path .. ".changed")
        end,
      })
      selected = nil
      jump({ path = path })
      assert.is_nil(selected)
      assert.same(remote, api.nvim_buf_get_name(0))
    end
  )

  nio.tests.it("resolves a symlink without disturbing the loaded source", function()
    local path, link = dir .. "/literal.lua", dir .. "/alias.lua"
    vim.fn.writefile({ "literal" }, path)
    if not vim.uv.fs_symlink(path, link) then
      return
    end
    jump({ path = path })
    local target = api.nvim_get_current_buf()
    api.nvim_set_current_line("edited")
    api.nvim_set_current_buf(original)
    jump({ path = link })
    assert.same(target, api.nvim_get_current_buf())
    assert.same("edited", api.nvim_get_current_line())
  end)

  nio.tests.it(
    "ignores a superseded source request in the same stop and handles a rejected request",
    function()
      local path = dir .. "/latest.lua"
      vim.fn.writefile({ "latest" }, path)
      client.request.source = function()
        error("adapter rejected the request")
      end
      jump({ sourceReference = 4 })
      assert.is_nil(selected)
      client.request.source = function()
        jump({ path = path })
        return { content = "obsolete" }
      end
      jump({ sourceReference = 5 })
      assert.same(path, selected.source.path)
      assert.same("latest", api.nvim_get_current_line())
    end
  )

  nio.tests.it("keeps adapter content separate and ignores a stale response", function()
    local source = { path = dir .. "/hint.lua", sourceReference = 3 }
    vim.fn.writefile({ "disk" }, source.path)
    client.request.source = function(args)
      assert.same(3, args.sourceReference)
      context = {}
      return { content = "late" }
    end
    jump(source)
    assert.is_nil(selected)
    assert.same(original, api.nvim_get_current_buf())
    client.request.source = function()
      return { content = "generated" }
    end
    jump(source)
    assert.same("generated", api.nvim_get_current_line())
    assert.is_false(vim.bo.modifiable)
    assert.same({ "disk" }, vim.fn.readfile(source.path))
  end)
end)
