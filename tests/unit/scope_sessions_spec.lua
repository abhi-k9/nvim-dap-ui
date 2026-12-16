local dap = require("dap")
local nio = require("nio")
local Client = require("dapui.client")
local Scopes = require("dapui.components.scopes")
local Canvas = require("dapui.render.canvas")
local config = require("dapui.config")

-- Drive nvim-dap's real listener tables and the maintained client. The adapter
-- deliberately recycles both frame IDs and variable handles between stops.
describe("session scope choices", function()
  local active, client, component, requests, previous
  local function session()
    local s = { seq = 1, current_frame = { id = 7 }, threads = {} }
    function s:request(command, args, reply)
      assert.equal("variables", command)
      local seq = self.seq
      self.seq = seq + 1
      local ref = args.variablesReference
      requests[#requests + 1] = ref
      local value = self.value or tostring(ref)
      local vars = self.variables or { { name = "reg", value = value, variablesReference = 0 } }
      reply(nil, { variables = vars }, seq)
    end
    return s
  end

  local function emit(phase, name, s, ...)
    for _, listener in pairs(dap.listeners[phase][name]) do
      listener(s, ...)
    end
  end

  local function scope(ref, hint)
    return {
      name = "Registers",
      expensive = true,
      variablesReference = ref or 42,
      presentationHint = hint,
    }
  end

  local function scopes(list, seq, s)
    s = s or active
    local frame = s.current_frame
    seq = seq or s.seq
    s.seq = math.max(s.seq, seq + 1)
    list = list or { scope() }
    local response, request = { scopes = list }, { frameId = frame.id }
    emit("before", "scopes", s, nil, response, request, seq)
    -- Session:_request_scopes sets frame.scopes before after-listeners run,
    -- even for an old reply. The UI must keep its newer accepted snapshot.
    frame.scopes = list
    emit("after", "scopes", s, nil, response, request, seq)
  end

  local function step()
    emit("before", "event_continued", active, {})
    active.current_frame = nil
    emit("after", "event_continued", active, {})
    emit("before", "event_stopped", active, {})
    active.current_frame = { id = 7 }
    scopes()
  end

  local function draw()
    local canvas = Canvas.new()
    component.render(canvas)
    return canvas
  end

  local function toggle(row)
    draw().mappings.expand[row or 1][1]()
  end

  local function state()
    local first = draw().lines[1]
    if first == config.icons.collapsed .. " Registers:" then
      return "closed"
    end
    if first == config.icons.expanded .. " Registers:" then
      return "open"
    end
    error("Missing Registers row: " .. vim.inspect(first))
  end

  before_each(function()
    previous = config.render.show_previous
    requests, active = {}, session()
    client = Client(function()
      return active
    end)
    component = Scopes(client, function() end)
  end)

  after_each(function()
    config.update_render({ show_previous = previous })
    client.shutdown()
  end)

  nio.tests.it("retains a manual expansion through a step but not the next session", function()
    scopes()
    local trace = { state() }
    assert.same({}, requests)
    toggle()
    trace[2] = state()
    step()
    trace[3] = state()
    emit("before", "event_terminated", active, {})
    emit("after", "event_terminated", active, {})
    active = session()
    scopes()
    trace[4] = state()
    assert.same({ "closed", "open", "open", "closed" }, trace)
    assert.same({ 42, 42 }, requests)
  end)

  nio.tests.it(
    "restores both suspended sessions through A/B/A and passive frame snapshots",
    function()
      local a, b = active, session()
      scopes()
      toggle()
      assert.equal("open", state())
      active = b
      b.current_frame.scopes = { scope() }
      assert.equal("closed", state())
      scopes()
      assert.equal("closed", state())
      active = a
      assert.equal("open", state())
      active = b
      draw().actions.expand_all()
      assert.equal("open", state())
      draw().actions.collapse_all()
      step()
      assert.equal("closed", state())
      active = a
      assert.equal("open", state())
      toggle()
      step()
      assert.equal("closed", state())
    end
  )

  nio.tests.it(
    "distinguishes duplicate rows and follows roles through frame and metadata changes",
    function()
      scopes({ scope(10, "registers"), scope(20, "locals"), scope(30, "registers") })
      toggle(5)
      draw()
      assert.same({ 30 }, requests)
      active.current_frame = { id = 99 }
      local changed = scope(40, "registers")
      changed.namedVariables = 1
      changed.line = 120
      scopes({ scope(20, "locals"), scope(10, "registers"), changed })
      draw()
      assert.same({ 30, 40 }, requests)
      toggle(5)
      scopes({ scope(20, "locals"), scope(10, "registers"), scope(60, "registers") })
      draw()
      assert.same({ 30, 40 }, requests)
    end
  )

  nio.tests.it("derives defaults from current cost until the user makes a choice", function()
    local cheap = scope()
    cheap.expensive = false
    cheap.variables = { { name = "x", value = "1", variablesReference = 0 } }
    scopes({ cheap })
    assert.equal("open", state())
    scopes()
    assert.equal("closed", state())
    scopes({ cheap })
    assert.equal("open", state())
    toggle()
    scopes({ cheap })
    assert.equal("closed", state())
    assert.same({}, requests)
  end)

  nio.tests.it(
    "keeps the newest scope response through background activity and reused IDs",
    function()
      local a, b = active, session()
      scopes({ scope(2) }, 10)
      toggle()
      draw()
      active = b
      scopes()
      draw()
      scopes({ scope(3) }, 9, a)
      active = a
      scopes({ scope(4) }, 8)
      draw()
      assert.same({ 2, 2 }, requests)
      step()
      scopes({ scope(9) }, 10)
      draw()
      assert.same({ 2, 2, 42 }, requests)
    end
  )

  nio.tests.it("discards stale native snapshots before the first reply and after exit", function()
    scopes()
    toggle()
    local old = draw()
    emit("before", "event_stopped", active, {})
    scopes({ scope(3) }, 1)
    assert.False(old:current())
    draw()
    scopes()
    assert.equal("open", state())
    emit("before", "event_exited", active, {})
    emit("after", "event_exited", active, {})
    scopes({ scope(4) })
    draw()
    assert.same({ 42, 42 }, requests)
  end)

  nio.tests.it(
    "refreshes the hidden session even when the adapter reuses its frame table",
    function()
      local a, b = active, session()
      scopes()
      toggle()
      draw()
      active = b
      a.value = "new"
      emit("before", "event_stopped", a, {})
      scopes(nil, nil, a)
      active = a
      assert.truthy(draw().lines[2]:find("reg = new", 1, true))
      assert.same({ 42, 42 }, requests)
    end
  )

  nio.tests.it("keeps nested expand-all choices local and clears them on collapse-all", function()
    local a, b = active, session()
    a.variables = { { name = "child", value = "{}", variablesReference = 5 } }
    b.variables = a.variables
    scopes()
    draw().actions.expand_all()
    draw().actions.expand_all()
    draw()
    assert.same({ 42, 5 }, requests)
    active = b
    scopes()
    toggle()
    draw()
    assert.same({ 42, 5, 42 }, requests)
    active = a
    draw().actions.collapse_all()
    step()
    toggle()
    draw()
    assert.same({ 42, 5, 42, 42, 5, 42 }, requests)
  end)

  nio.tests.it(
    "uses new values and highlights on a reused handle, without refetching on redraw",
    function()
      config.update_render({ show_previous = true })
      active.value = "1"
      scopes()
      toggle()
      draw()
      draw()
      active.value = "2"
      step()
      local next_stop = draw()
      assert.truthy(next_stop.lines[2]:find("reg = 2 (was 1)", 1, true))
      assert.equal("DapUIModifiedValue", next_stop.matches[#next_stop.matches][1])
      draw()
      assert.same({ 42, 42 }, requests)
    end
  )
end)
