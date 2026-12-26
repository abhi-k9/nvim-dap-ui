local nio = require("nio")
local dap = require("dap")
local Client = require("dapui.client")
local Stacks = require("dapui.elements.stacks")

describe("stackTrace fallback requests", function()
  local session, client, stacks, thread, buf, requests, previous_session

  local function notify(name, ...)
    for _, listener in pairs(dap.listeners.after[name]) do
      listener(session, ...)
    end
  end

  local function lines()
    return vim.api.nvim_buf_get_lines(buf, 0, -1, false)
  end

  before_each(function()
    require("dapui.config").setup({})
    previous_session = dap.session()
    requests = 0
    thread = { id = 1, name = "worker", stopped = true }
    session = {
      id = 42,
      config = { name = "worker" },
      parent = {},
      seq = 1,
      current_frame = { id = 1 },
      threads = { thread },
      stopped_thread_id = 1,
      request = function(self, command, args, reply)
        assert.equal("stackTrace", command)
        assert.equal(thread.id, args.threadId)
        self.seq = self.seq + 1
        requests = requests + 1
        reply(nil, { stackFrames = { { id = 1, name = "response " .. requests } } })
      end,
    }
    client = Client(function()
      return session
    end)
    stacks = Stacks(client)
    buf = stacks.buffer()
    notify("threads", nil, { threads = { thread } })
  end)

  after_each(function()
    require("dapui.util").stop_render_tasks()
    client.shutdown()
    dap.set_session(previous_session)
    vim.api.nvim_buf_delete(buf, { force = true })
  end)

  it("triggers one stack redraw per scopes response or session exit", function()
    local redraws = 0
    require("dapui.components.threads")(client, function()
      redraws = redraws + 1
    end)
    for _, event in ipairs({ "scopes", "event_terminated", "event_exited", "disconnect" }) do
      redraws = 0
      notify(event)
      assert.equal(1, redraws, event)
    end
  end)

  nio.tests.it("limits fallback requests without hiding threads or native frames", function()
    local config = require("dapui.config")
    assert.False(pcall(config.setup, { stacks_request_limit = 1.5 }))
    config.setup({ stacks_request_limit = 0 })
    stacks.render()
    assert.equal(0, requests)
    assert.truthy(lines()[1]:find("worker", 1, true))

    config.setup({ stacks_request_limit = 1 })
    local native =
      { id = 9, name = "native worker", frames = { { id = 9, name = "native frame" } } }
    session.threads[9] = native
    notify("threads", nil, { threads = { thread, native } })
    stacks.render()
    assert.equal(0, requests)
    assert.truthy(table.concat(lines(), " "):find("native frame", 1, true))

    config.setup({ stacks_request_limit = 2 })
    stacks.render()
    stacks.render()
    assert.equal(1, requests)
    config.setup({})
  end)

  nio.tests.it("reuses only stopped stacks and refetches after stepping", function()
    stacks.render()
    local initial = lines()
    stacks.render()
    assert.same(initial, lines())
    assert.equal(1, requests)

    notify("event_continued")
    notify("event_stopped")
    stacks.render()
    assert.equal(2, requests)
    assert.truthy(lines()[2]:find("response 2", 1, true))

    thread.frames = { { id = 1, name = "native" } }
    stacks.render()
    assert.truthy(lines()[2]:find("native", 1, true))
    assert.equal(2, requests)

    thread.frames = nil
    thread.stopped = false
    stacks.render()
    stacks.render()
    assert.equal(4, requests)
  end)

  nio.tests.it("keeps the new frame visible when the previous request completes last", function()
    local reply
    local request = session.request
    session.request = function(self, _, _, callback)
      self.seq = self.seq + 1
      reply = callback
    end
    local pending = nio.run(stacks.render)
    assert.is_function(reply)
    session.request = request
    session.current_frame = { id = 2 }
    stacks.render()
    local current = lines()
    assert.truthy(current[2]:find("response 1", 1, true))
    -- A late reply must leave the newer buffer untouched. changedtick also
    -- catches a redundant write that happens to produce the same text.
    local tick = vim.api.nvim_buf_get_changedtick(buf)
    reply(nil, { stackFrames = { { id = 1, name = "obsolete" } } })
    pending.wait()
    assert.equal(tick, vim.api.nvim_buf_get_changedtick(buf))
    stacks.render()
    assert.same(current, lines())
    assert.equal(1, requests)
  end)
end)
