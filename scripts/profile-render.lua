-- From the repo root, with test dependencies installed as for scripts/test:
-- nvim --headless --noplugin -i NONE -u tests/init.vim -l scripts/profile-render.lua
local config = require("dapui.config")
local Canvas = require("dapui.render.canvas")
config.setup({})
local now = vim.loop.hrtime
local listeners = {}
local session = { id = 1, threads = {}, stopped_thread_id = 1 }
local counts, elapsed = {}, {}
local client = {
  session = session,
  lib = { jump_to_frame = function() end },
  request = {},
  listen = setmetatable({}, {
    __index = function(_, name)
      return function(cb)
        listeners[name] = listeners[name] or {}
        table.insert(listeners[name], cb)
      end
    end,
  }),
}
local function emit(event, args)
  for _, cb in ipairs(listeners[event] or {}) do
    cb(args)
  end
end
local function adapter(command, respond)
  client.request[command] = function(args)
    local start = now()
    counts[command] = (counts[command] or 0) + 1
    vim.loop.sleep(2) -- Controlled serial round-trip cost, in milliseconds.
    local response = respond(args)
    elapsed[command] = (elapsed[command] or 0) + now() - start
    return response
  end
end
local stop = 0
local function frame(id)
  return { id = id, name = "worker " .. id, line = stop }
end
adapter("stackTrace", function(args)
  return { stackFrames = { frame(args.threadId) } }
end)
adapter("variables", function(args)
  local ref = args.variablesReference
  return {
    variables = { { name = "x", value = tostring(stop), variablesReference = ref == 1 and 2 or 0 } },
  }
end)
client.variables = require("dapui.client.variables")(client)
local stacks = require("dapui.components.threads")(client, function() end)
local scopes = require("dapui.components.scopes")(client, function() end)
local stack_buf = vim.api.nvim_create_buf(false, true)
local scope_buf = vim.api.nvim_create_buf(false, true)
local function stopped()
  stop = stop + 1
  session.current_frame = frame(1)
  for id = 1, 8 do
    session.threads[id] = { id = id, name = "thread " .. id, stopped = true }
  end
  session.threads[1].frames = { session.current_frame }
  emit("stopped")
  emit("threads", { response = { threads = session.threads } })
  emit("scopes", { response = { scopes = { { name = "Locals", variablesReference = 1 } } } })
end
stopped()
-- Model a previously expanded variable, before collecting any samples.
local setup = Canvas.new()
scopes.render(setup)
setup.mappings.expand[2][1]()

local function sample(phase)
  counts, elapsed = {}, {}
  local start = now()
  local stack_canvas, scope_canvas = Canvas.new(), Canvas.new()
  stacks.render(stack_canvas)
  scopes.render(scope_canvas)
  local built = now()
  stack_canvas:render_buffer(stack_buf, config.element_mapping("stacks"))
  scope_canvas:render_buffer(scope_buf, config.element_mapping("scopes"))
  local finish = now()
  -- Both adapter calls occur during canvas construction. Subtract their timed
  -- round trips to isolate the cost of building rows, then time the buffer writes.
  local stack, vars = elapsed.stackTrace or 0, elapsed.variables or 0
  print(
    ("%-10s %2d %2d %8.3f %8.3f %8.3f %8.3f %8.3f"):format(
      phase,
      counts.stackTrace or 0,
      counts.variables or 0,
      stack / 1e6,
      vars / 1e6,
      (built - start - stack - vars) / 1e6,
      (finish - built) / 1e6,
      (finish - start) / 1e6
    )
  )
end
print("phase      ST  V   ST(ms)    V(ms)    build   canvas    total")
-- The setup render above expanded a variable and warmed its first page.
-- Start measurements at a fresh stop so initial includes both variable requests.
emit("continued")
stopped()
sample("initial")
sample("redraw")
emit("continued")
stopped()
sample("step")
