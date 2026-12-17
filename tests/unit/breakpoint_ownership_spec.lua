local api = vim.api
local dap = require("dap")
local bp = require("dap.breakpoints")
local ui = require("dapui")
local mappings = require("dapui.tests.util").get_mappings

describe("breakpoint pane ownership", function()
  local source, pane, input, select_ui, session, active, replies, choices
  local function point()
    return bp.get(source)[source][1]
  end
  local function act(key, row)
    mappings(pane.buffer())[key](row or 2)
  end
  local function prompt()
    pane.render()
    act("e", 3)
    assert.is_function(replies[#replies])
    return replies[#replies]
  end
  before_each(function()
    input, select_ui, session = vim.ui.input, vim.ui.select, dap.session
    replies, choices, active = {}, {}, nil
    dap.session = function()
      return active
    end
    vim.ui.input = function(_, done)
      table.insert(replies, done)
    end
    vim.ui.select = function(items, _, done)
      table.insert(choices, function()
        done(items[1])
      end)
    end
    source = api.nvim_create_buf(true, false)
    api.nvim_buf_set_name(source, vim.fn.tempname() .. ".lua")
    api.nvim_buf_set_lines(source, 0, -1, false, { "first", "second", "third" })
    bp.set({ condition = "old" }, source, 2)
    ui.setup({ controls = { enabled = false } })
    ui.open(1)
    pane = ui.elements.breakpoints
    pane.render()
  end)
  after_each(function()
    vim.ui.input, vim.ui.select, dap.session = input, select_ui, session
    ui.setup()
    bp.clear()
    if api.nvim_buf_is_valid(source) then
      api.nvim_buf_delete(source, { force = true })
    end
  end)

  it("cannot edit the replacement on the original line", function()
    local done = prompt()
    bp.remove(source, 2)
    bp.set({ condition = "new", hit_condition = "4" }, source, 2)
    done("stale")
    assert.equal("new", point().condition)
    assert.equal("4", point().hitCondition)
  end)

  it("distinguishes even identical replacements and stale row actions", function()
    local done = prompt()
    bp.set({ condition = "old" }, source, 2)
    done("stale")
    assert.equal("old", point().condition)
    for _, key in ipairs({ "e", "t", "d", "o" }) do
      pane.render()
      local win = api.nvim_get_current_win()
      bp.set({ condition = "old" }, source, 2)
      act(key)
      assert.equal(0, #choices)
      assert.equal("old", point().condition)
      assert.equal(win, api.nvim_get_current_win())
    end
  end)

  it("follows the original sign past an insertion and leaves the new occupant alone", function()
    local done = prompt()
    api.nvim_buf_set_lines(source, 1, 1, false, { "inserted" })
    bp.set({ condition = "other" }, source, 2)
    done("moved")
    local points = bp.get(source)[source]
    assert.equal("other", points[1].condition)
    assert.equal("moved", points[2].condition)
    assert.equal(3, points[2].line)
  end)

  it("rejects a stale menu and consumes each UI callback once", function()
    act("e")
    bp.set({ condition = "new" }, source, 2)
    choices[1]()
    assert.equal(0, #replies)
    pane.render()
    act("e")
    choices[2]()
    choices[2]()
    assert.equal(1, #replies)
    replies[1](nil)
    replies[1]("after cancel")
    assert.equal("new", point().condition)
  end)

  it("keeps the newest disabled edit and follows its anchor", function()
    act("t")
    local old, latest = prompt(), prompt()
    api.nvim_buf_set_lines(source, 0, 0, false, { "new first" })
    latest("kept")
    old("late")
    latest("twice")
    assert.same({}, bp.get(source)[source] or {})
    pane.render()
    act("t")
    assert.equal("kept", point().condition)
    assert.equal(3, point().line)
  end)

  it("discards a disabled prompt if a live sign takes the line", function()
    act("t")
    local done = prompt()
    bp.set({ condition = "replacement" }, source, 2)
    done("late")
    assert.equal("replacement", point().condition)
    pane.render()
    assert.equal(3, api.nvim_buf_line_count(pane.buffer()))
  end)

  it("allows adapter verification while rejecting renamed and wiped sources", function()
    local done = prompt()
    bp.set_state(source, { line = 2, verified = true, id = 12 })
    done("verified")
    done("twice")
    assert.equal("verified", point().condition)
    done = prompt()
    api.nvim_buf_set_name(source, vim.fn.tempname() .. ".lua")
    done("renamed")
    assert.equal("verified", point().condition)
    done = prompt()
    api.nvim_buf_delete(source, { force = true })
    done("removed")
  end)

  it("sends one legitimate edit and invalidates pending input on disconnect", function()
    local updates = {}
    active = {
      seq = 1,
      threads = {},
      capabilities = {},
      set_breakpoints = function(_, bps)
        table.insert(updates, bps[source][1].condition)
      end,
    }
    local done = prompt()
    done("ok")
    done("twice")
    done = prompt()
    for _, listener in pairs(dap.listeners.after.disconnect) do
      listener(active, nil, {}, {}, 1)
    end
    done("late")
    assert.same({ "ok" }, updates)
    assert.equal("ok", point().condition)
  end)

  it("ignores completions from a disposed UI", function()
    local done = prompt()
    ui.setup()
    done("disposed")
    assert.equal("old", point().condition)
  end)

  it("does not send an old session's edit to its successor or to an offline pane", function()
    local calls = 0
    local function debugger()
      return {
        threads = {},
        capabilities = {},
        set_breakpoints = function()
          calls = calls + 1
        end,
      }
    end
    active = debugger()
    local done = prompt()
    active = debugger()
    done("foreign")
    done = prompt()
    active.closed = true
    done("closed")
    active = debugger()
    done = prompt()
    active = nil
    done("disconnected")
    assert.equal(0, calls)
    assert.equal("old", point().condition)
    local offline = prompt()
    offline("offline")
    assert.equal("offline", point().condition)
  end)
end)
