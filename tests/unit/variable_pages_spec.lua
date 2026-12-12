local Canvas = require("dapui.render.canvas")
local config = require("dapui.config")
local VariableStore = require("dapui.client.variables")
local Variables = require("dapui.components.variables")

describe("variable pages and cache", function()
  local calls, events, client, renderer, parent, respond
  local function render()
    local canvas = Canvas.new()
    renderer.render(canvas, "array", parent, 0)
    return canvas
  end
  -- DAP offsets start at zero. Use one-based names in the fixture so the first
  -- row of the next page reveals a repeated or skipped item.
  local function variables(args)
    local list = {}
    for i = (args.start or 0) + 1, (args.start or 0) + (args.count or 3) do
      list[#list + 1] = {
        name = tostring(i),
        value = tostring(i),
        evaluateName = "a[" .. i .. "]",
        variablesReference = 0,
      }
    end
    return { variables = list }
  end
  before_each(function()
    config.setup({ render = { variable_page_size = 100 } })
    calls, events, respond = {}, {}, variables
    client = {
      session = { current_frame = { id = 1 } },
      request = {
        variables = function(args)
          calls[#calls + 1] = args
          return respond(args)
        end,
      },
      listen = setmetatable({}, {
        __index = function(_, event)
          return function(cb)
            events[event] = cb
          end
        end,
      }),
    }
    client.variables = VariableStore(client)
    renderer = Variables(client, function() end)
    parent = { variablesReference = 7, indexedVariables = 10000 }
  end)
  after_each(function()
    config.setup()
  end)

  it("loads one page of a 10,000-item collection and reuses it on redraw", function()
    local first = render()
    assert.same({ { variablesReference = 7, start = 0, count = 100 } }, calls)
    assert.same("Load more…", first.lines[101])
    first.mappings.expand[101][1]()
    local second = render()
    assert.same("  101 = 101", second.lines[101])
    assert.same("Load more…", second.lines[201])
    render()
    assert.same(2, #calls)
    assert.same({ variablesReference = 7, start = 100, count = 100 }, calls[2])
  end)

  it("fetches the remainder once and removes the load-more action", function()
    parent.indexedVariables = 103
    render().mappings.expand[101][1]()
    local canvas = render()
    assert.same({ variablesReference = 7, start = 100, count = 3 }, calls[2])
    assert.same(104, #canvas.lines)
    assert.is_nil(canvas.mappings.expand[104])
  end)

  it("falls back once for adapters that reject ranges", function()
    respond = function(args)
      if args.start then
        error("ranges unsupported")
      end
      return variables(args)
    end
    assert.same(4, #render().lines)
    render()
    assert.same(
      { { variablesReference = 7, start = 0, count = 100 }, { variablesReference = 7 } },
      calls
    )
  end)

  it("slices full responses locally when adapters ignore ranges", function()
    config.update_render({ variable_page_size = 2 })
    respond = function()
      return variables({})
    end
    local first = render()
    assert.same("Load more…", first.lines[3])
    first.mappings.expand[3][1]()
    assert.same("  3 = 3", render().lines[3])
    assert.same(1, #calls)
  end)

  it("fetches ordinary collections without range arguments and keeps scalar actions", function()
    config.update_render({ variable_page_size = 0 })
    parent.indexedVariables = nil
    local canvas = render()
    assert.same({ { variablesReference = 7 } }, calls)
    assert.is_table(canvas.mappings.watch[1])
    assert.is_table(canvas.mappings.repl[1])
    assert.is_nil(canvas.mappings.expand[1])
  end)

  it("pages containers with no advertised size until a short response", function()
    parent.indexedVariables = nil
    config.update_render({ variable_page_size = 2 })
    respond = function(args)
      if args.start == 2 then
        return { variables = {} }
      end
      return variables(args)
    end
    render().mappings.expand[3][1]()
    assert.same(3, #render().lines)
    assert.same(2, #calls)
  end)

  it("refreshes per stop, frame, session, edit and invalidation", function()
    for _, event in ipairs({ "continued", "stopped", "invalidated", "setVariable", "setExpression" }) do
      render()
      local n = #calls
      events[event]({})
      render()
      assert.equal(n + 1, #calls)
      n = #calls
      render()
      assert.equal(n, #calls)
    end
    local n = #calls
    client.session.current_frame = { id = 2 }
    render()
    client.session = { current_frame = client.session.current_frame }
    render()
    assert.equal(n + 2, #calls)
  end)

  it("discards an in-flight page from a previous stop", function()
    respond = function(args)
      events.continued()
      return variables(args)
    end
    assert.is_false(render().valid)
    respond = variables
    assert.is_true(render().valid)
    assert.equal(2, #calls)
  end)

  require("nio").tests.it("shares a pending page between concurrent renderers", function()
    local nio = require("nio")
    local ready = nio.control.event()
    respond = function(args)
      ready.wait()
      return variables(args)
    end
    local a, b
    local first = nio.run(function()
      a = render()
    end)
    local second = nio.run(function()
      b = render()
    end)
    assert.equal(1, #calls)
    ready.set()
    first.wait()
    second.wait()
    assert.same(a.lines, b.lines)
    assert.equal(1, #calls)
  end)

  it("bounds rendering of a large rejected range and slices from the cache", function()
    respond = function(args)
      if args.count then
        error("unsupported")
      end
      return variables({ count = 10000 })
    end
    local first = render()
    assert.equal(102, #first.lines)
    first.mappings.expand[101][1]()
    local second = render()
    assert.equal("  200 = 200", second.lines[200])
    assert.equal("Load more…", second.lines[201])
    assert.equal(2, #calls)
  end)
end)
