local api = vim.api
local ui = require("dapui")
local windows = require("dapui.windows")

local function drain()
  local done = false
  vim.schedule(function()
    done = true
  end)
  assert.True(vim.wait(1000, function()
    return done
  end))
end

describe("split size ownership", function()
  local file, sidebar, tray
  local function setup(options)
    ui.setup(vim.tbl_extend("force", {
      controls = { enabled = false },
      layouts = {
        { position = "left", size = 20, elements = { "watches", "scopes" } },
        { position = "bottom", size = 6, elements = { "breakpoints", "stacks" } },
      },
    }, options or {}))
    ui.open()
    sidebar, tray = unpack(windows.layouts)
  end
  local function neighbor()
    vim.cmd("topleft 12vsplit")
    local win = api.nvim_get_current_win()
    vim.wo[win].winfixwidth = true
    api.nvim_set_current_win(file)
    return win
  end
  local function resized()
    api.nvim_exec_autocmds("WinResized", { group = "DapuiWindowsSetup" })
    drain()
  end
  before_each(function()
    file = api.nvim_get_current_win()
    setup()
  end)
  after_each(function()
    ui.setup({ layouts = {} })
    vim.cmd("silent! tabonly!")
    vim.cmd("silent! only!")
  end)

  it("does not learn redistribution even if closed before the queued callback", function()
    local win = neighbor()
    api.nvim_win_close(win, true)
    ui.close()
    ui.open()
    drain()
    assert.equal(20, api.nvim_win_get_width(sidebar.opened_wins[1]))
    local left, right = unpack(tray.opened_wins)
    assert.True(math.abs(api.nvim_win_get_width(left) - api.nvim_win_get_width(right)) <= 1)
    assert.equal(file, api.nvim_get_current_win())
  end)

  it("records addressed edits and resets both dimensions only on request", function()
    local first, second = unpack(sidebar.opened_wins)
    api.nvim_win_set_width(first, 27)
    api.nvim_win_set_height(second, 4)
    resized()
    assert.equal(file, api.nvim_get_current_win())
    local win = neighbor()
    drain()
    api.nvim_set_current_win(first)
    api.nvim_win_close(win, true)
    drain()
    assert.equal(first, api.nvim_get_current_win())
    assert.equal(27, api.nvim_win_get_width(first))
    assert.equal(4, api.nvim_win_get_height(second))
    ui.close()
    ui.open()
    assert.equal(27, api.nvim_win_get_width(sidebar.opened_wins[1]))
    assert.equal(4, api.nvim_win_get_height(sidebar.opened_wins[2]))
    ui.open({ reset = true })
    assert.equal(20, api.nvim_win_get_width(sidebar.opened_wins[1]))
    assert.equal(0.5, sidebar.win_states[2].size)
  end)

  it("leaves missing panes hidden through repairs and a temporary close", function()
    local first, second = unpack(sidebar.opened_wins)
    api.nvim_win_close(first, true)
    local win = neighbor()
    drain()
    api.nvim_win_close(win, true)
    drain()
    assert.False(windows.visible("watches"))
    assert.equal(20, api.nvim_win_get_width(second))
    api.nvim_set_current_win(second)
    ui.close(2)
    ui.open(2)
    assert.equal(sidebar.opened_wins[2], api.nvim_get_current_win())
    assert.False(windows.visible("watches"))
    ui.close()
    ui.open({ restore = true })
    assert.False(windows.visible("watches"))
    assert.True(windows.visible("scopes"))
    ui.open(1)
    assert.True(windows.visible("watches"))
  end)

  it("leaves a layout in its original tab when opening an inner one elsewhere", function()
    ui.close(2)
    local win = sidebar.opened_wins[1]
    vim.cmd.tabnew()
    local other = api.nvim_get_current_win()
    ui.open(2)
    resized()
    assert.equal(other, api.nvim_get_current_win())
    assert.equal(win, sidebar.opened_wins[1])
    assert.equal(api.nvim_win_get_tabpage(file), api.nvim_win_get_tabpage(win))
    assert.equal(api.nvim_get_current_tabpage(), api.nvim_win_get_tabpage(tray.opened_wins[1]))
  end)

  it("skips replaced buffers and cancels obsolete work on setup", function()
    setup({ force_buffers = false })
    local win = neighbor()
    drain()
    api.nvim_win_close(win, true)
    local side = sidebar.opened_wins[1]
    local replacement = api.nvim_create_buf(false, true)
    api.nvim_win_set_buf(side, replacement)
    local width = api.nvim_win_get_width(side)
    drain()
    assert.equal(width, api.nvim_win_get_width(side))
    assert.equal(replacement, api.nvim_win_get_buf(side))
    local calls = 0
    sidebar.resize = function()
      calls = calls + 1
    end
    neighbor()
    setup({ restore_layout = false, force_buffers = false })
    drain()
    assert.equal(0, calls)
    assert.same({}, api.nvim_get_autocmds({ group = "DapuiWindowsSetup" }))
    assert.False(pcall(ui.setup, { restore_layout = "yes" }))
  end)

  it("clears the guard and restores cmdheight after a failing resize", function()
    local height, original = vim.o.cmdheight, sidebar.resize
    sidebar.resize = function()
      vim.o.cmdheight = height + 1
      error("intentional failure")
    end
    local ok, err = pcall(ui.open)
    sidebar.resize = original
    assert.False(ok)
    assert.truthy(err:find("intentional failure", 1, true))
    assert.equal(height, vim.o.cmdheight)
    local win = neighbor()
    drain()
    api.nvim_win_close(win, true)
    drain()
    assert.equal(20, api.nvim_win_get_width(sidebar.opened_wins[1]))
  end)

  it("does not learn the row taken by a tab line", function()
    local original = vim.o.showtabline
    vim.o.showtabline = 0
    resized()
    local win = tray.opened_wins[1]
    api.nvim_win_set_height(win, 7)
    resized()
    vim.o.showtabline = 2
    resized()
    local shown = api.nvim_win_get_height(win)
    vim.o.showtabline = original
    resized()
    assert.equal(7, shown)
    assert.equal(7, api.nvim_win_get_height(win))
  end)

  it("rechecks the returning tab even when the outer grid looks unchanged", function()
    local win = tray.opened_wins[1]
    api.nvim_win_set_height(win, 7)
    resized()
    vim.cmd.tabnew()
    drain()
    -- Simulate a tab line plugin redistributing a row during TabEnter.
    api.nvim_create_autocmd("TabEnter", {
      once = true,
      callback = function()
        api.nvim_win_set_height(win, 6)
      end,
    })
    vim.cmd.tabclose()
    drain()
    assert.equal(7, api.nvim_win_get_height(win))
    assert.equal(7, tray.area_state.size)
  end)

  it("keeps simple editor proportions and fixed heights across toggles", function()
    ui.close()
    vim.cmd("vertical 24split")
    local other = api.nvim_get_current_win()
    local width = api.nvim_win_get_width(other)
    local ratio = width / (width + api.nvim_win_get_width(file))
    for _ = 1, 3 do
      ui.toggle()
      local left, right = api.nvim_win_get_width(other), api.nvim_win_get_width(file)
      assert.True(math.abs(left - ratio * (left + right)) <= 1)
      ui.toggle()
      assert.True(math.abs(width - api.nvim_win_get_width(other)) <= 1)
    end
    api.nvim_win_close(other, true)
    vim.cmd("botright 4split")
    local bottom = api.nvim_get_current_win()
    vim.wo[bottom].winfixheight = true
    api.nvim_set_current_win(file)
    for _ = 1, 3 do
      ui.open()
      assert.equal(4, api.nvim_win_get_height(bottom))
      ui.close()
      assert.equal(4, api.nvim_win_get_height(bottom))
    end
  end)

  it("restores preferred sizes across compact mode switches", function()
    local cols = vim.o.columns
    setup({
      compact_width = cols,
      compact_layouts = { { position = "right", size = 12, elements = { "watches" } } },
    })
    api.nvim_win_set_width(sidebar.opened_wins[1], 25)
    resized()
    vim.cmd.tabnew()
    local other = api.nvim_get_current_win()
    vim.o.columns = cols - 1
    api.nvim_exec_autocmds("VimResized", {})
    assert.equal(12, api.nvim_win_get_width(windows.layouts[1].opened_wins[1]))
    vim.o.columns = cols
    api.nvim_exec_autocmds("VimResized", {})
    local side = windows.layouts[1].opened_wins[1]
    assert.equal(25, api.nvim_win_get_width(side))
    assert.equal(other, api.nvim_get_current_win())
    assert.equal(api.nvim_win_get_tabpage(file), api.nvim_win_get_tabpage(side))
  end)

  it("recovers from a failing deferred pass without leaking a guard or listeners", function()
    local util = require("dapui.util")
    local height, notify, original = vim.o.cmdheight, util.notify, sidebar.resize
    local message
    util.notify = function(err)
      message = err
    end
    sidebar.resize = function()
      vim.o.cmdheight = height + 1
      error("deferred failure")
    end
    local win = neighbor()
    drain()
    util.notify, sidebar.resize = notify, original
    assert.truthy(message:find("deferred failure", 1, true))
    assert.equal(height, vim.o.cmdheight)
    api.nvim_win_close(win, true)
    drain()
    assert.equal(20, api.nvim_win_get_width(sidebar.opened_wins[1]))
    setup()
    assert.equal(1, #api.nvim_get_autocmds({ group = "DapuiWindowsSetup", event = "WinResized" }))
  end)

  it("coalesces bursts and ignores observations of its own writes", function()
    local count, original = 0, sidebar.resize
    sidebar.resize = function(...)
      count = count + 1
      return original(...)
    end
    neighbor()
    for _ = 1, 30 do
      api.nvim_exec_autocmds("WinResized", { group = "DapuiWindowsSetup" })
    end
    drain()
    resized()
    assert.equal(1, count)
    neighbor()
    api.nvim_exec_autocmds("VimLeavePre", { group = "DapuiWindowsSetup" })
    drain()
    assert.equal(1, count)
  end)
end)
