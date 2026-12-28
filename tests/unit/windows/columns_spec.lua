local api = vim.api
local ui = require("dapui")
local windows = require("dapui.windows")
local width = api.nvim_win_get_width
local splits = require("dapui.windows.splits")

local function fixed(win)
  vim.wo[win].winfixwidth = true
  return win
end

local function setup(options)
  ui.setup(vim.tbl_extend("force", {
    controls = { enabled = false },
    layouts = {
      { position = "left", size = 20, elements = { "watches", "scopes" } },
      { position = "bottom", size = 5, elements = { "breakpoints", "stacks" } },
    },
  }, options or {}))
end

describe("fixed editor columns", function()
  local file, side

  local function stack()
    api.nvim_set_current_win(side)
    vim.cmd.split()
    local other = fixed(api.nvim_get_current_win())
    api.nvim_set_current_win(file)
    splits.set_width(side, 12)
    assert.equal(12, width(other))
    return other
  end

  before_each(function()
    setup()
    file = api.nvim_get_current_win()
    vim.cmd("topleft 12vsplit")
    side = fixed(api.nvim_get_current_win())
    api.nvim_set_current_win(file)
  end)

  after_each(function()
    ui.setup({ layouts = {} })
    api.nvim_set_current_win(file)
    vim.cmd("silent! tabonly!")
    vim.cmd("silent! only!")
  end)

  it("lets a fixed bottom pane share a flexible editor's width", function()
    vim.cmd("belowright 4split")
    local bottom = fixed(api.nvim_get_current_win())
    vim.wo[bottom].winfixheight = true
    api.nvim_set_current_win(file)
    local initial = width(file)
    for _ = 1, 3 do
      ui.open()
      assert.equal(12, width(side))
      assert.equal(initial - 21, width(bottom))
      assert.equal(4, api.nvim_win_get_height(bottom))
      assert.equal(width(file), width(bottom))
      ui.close()
      assert.equal(12, width(side))
      assert.equal(initial, width(bottom))
      assert.equal(4, api.nvim_win_get_height(bottom))
      assert.equal(file, api.nvim_get_current_win())
    end
  end)

  it("preserves a stack beside flexible splits and remembers a manual adjustment", function()
    local other = stack()
    vim.cmd.vsplit()
    local split = api.nvim_get_current_win()
    local initial = width(file) + width(split)
    ui.toggle()
    assert.equal(initial - 21, width(file) + width(split))
    splits.set_width(other, 15)
    ui.toggle()
    for _ = 1, 3 do
      assert.equal(15, width(side))
      assert.equal(15, width(other))
      ui.open()
      ui.close(1)
      assert.equal(15, width(side))
      ui.close()
    end
  end)

  it("protects a fixed tool while a deferred pass expands a clamped tray", function()
    vim.cmd("belowright 6split")
    local bottom = fixed(api.nvim_get_current_win())
    vim.wo[bottom].winfixheight = true
    api.nvim_set_current_win(file)
    ui.open()
    local tray = windows.layouts[2].opened_wins[1]
    -- Model the geometry after a grid change, before the scheduled pass.
    splits.set_height(tray, 2)
    splits.set_height(bottom, 6)
    assert.equal(2, api.nvim_win_get_height(tray))
    api.nvim_exec_autocmds("TabEnter", { group = "DapuiWindowsSetup" })
    assert.True(vim.wait(1000, function()
      return api.nvim_win_get_height(tray) == 5
    end))
    assert.equal(6, api.nvim_win_get_height(bottom))
    assert.equal(file, api.nvim_get_current_win())
  end)

  local function grow_grid(report)
    vim.cmd("belowright 4split")
    local bottom = fixed(api.nvim_get_current_win())
    vim.wo[bottom].winfixheight = true
    api.nvim_set_current_win(file)
    ui.open()
    local columns = vim.o.columns
    splits.set_width(side, 16)
    assert.equal(16, width(side))
    if report then
      api.nvim_exec_autocmds("WinResized", { group = "DapuiWindowsSetup" })
    end
    -- Two RPC requests can arrive before redraw or the scheduled repair.
    vim.o.columns = columns + 30
    api.nvim_exec_autocmds("VimResized", { group = "DapuiWindowsSetup" })
    local done = false
    vim.schedule(function()
      done = true
    end)
    assert.True(vim.wait(1000, function()
      return done
    end))
    local actual, shared = width(side), width(file) == width(bottom)
    vim.o.columns = columns
    assert.equal(16, actual)
    assert.True(shared)
  end

  it("preserves a reported fixed width when the grid grows before the queued pass", function()
    grow_grid(true)
  end)

  it("keeps a manual width when grid growth arrives before WinResized", function()
    grow_grid(false)
  end)

  it("uses the latest manual height when the grid shrinks before VimResized", function()
    vim.cmd("belowright 4split")
    local bottom = fixed(api.nvim_get_current_win())
    vim.wo[bottom].winfixheight = true
    api.nvim_set_current_win(file)
    ui.open()
    local tray = windows.layouts[2].opened_wins[1]
    splits.set_height(bottom, 6)
    local function settle(event)
      api.nvim_exec_autocmds(event, { group = "DapuiWindowsSetup" })
      local done = false
      vim.schedule(function()
        done = true
      end)
      assert.True(vim.wait(1000, function()
        return done
      end))
    end
    settle("WinResized")
    local lines = vim.o.lines
    vim.o.lines = lines - 4
    -- The native resize can clamp both the tray and its neighbor.
    splits.set_height(tray, 2)
    splits.set_height(bottom, 2)
    settle("VimResized")
    local height = api.nvim_win_get_height(bottom)
    vim.o.lines = lines
    settle("VimResized")
    assert.equal(6, height)
    assert.equal(6, api.nvim_win_get_height(bottom))
    assert.equal(5, api.nvim_win_get_height(tray))
  end)

  it("restores the owning tab when another tab closes its panels", function()
    stack()
    ui.open()
    vim.cmd.tabnew()
    local current = api.nvim_get_current_win()
    ui.close()
    assert.equal(current, api.nvim_get_current_win())
    assert.equal(12, width(side))
  end)

  it("respects fixed columns without automatic panel restoration", function()
    setup({ restore_layout = false })
    stack()
    ui.open()
    ui.close()
    assert.equal(12, width(side))
  end)

  it("keeps a stack stable when setup tears down open layouts", function()
    stack()
    ui.open()
    setup()
    assert.equal(12, width(side))
  end)

  it("leaves internal borders of a coupled fixed grid alone", function()
    local top = stack()
    api.nvim_set_current_win(top)
    vim.cmd.vsplit()
    local inner = fixed(api.nvim_get_current_win())
    api.nvim_set_current_win(file)
    local changed
    windows.change(function()
      splits.set_width(inner, width(inner) + 2)
      changed = width(inner)
    end)
    assert.equal(changed, width(inner))
  end)

  it("repairs a surviving column if another editor changes buffers", function()
    stack()
    local buf = api.nvim_win_get_buf(file)
    local replacement = api.nvim_create_buf(false, true)
    windows.change(function()
      api.nvim_win_set_buf(file, replacement)
      splits.set_width(side, 19)
    end)
    assert.equal(12, width(side))
    assert.equal(replacement, api.nvim_win_get_buf(file))
    api.nvim_win_set_buf(file, buf)
    api.nvim_buf_delete(replacement, { force = true })
  end)

  it("leaves a replacement buffer in either half of a stack alone", function()
    local other = stack()
    local replacement = api.nvim_create_buf(false, true)
    windows.change(function()
      api.nvim_win_set_buf(side, replacement)
      splits.set_width(other, 18)
    end)
    assert.equal(18, width(other))
    assert.equal(replacement, api.nvim_win_get_buf(side))
    api.nvim_buf_delete(replacement, { force = true })
  end)

  it("does not resize an incomplete stack after a sibling closes", function()
    local other = stack()
    windows.change(function()
      api.nvim_win_close(other, true)
      splits.set_width(side, 18)
    end)
    assert.equal(18, width(side))
  end)

  it("respects an opt-out made during a change", function()
    local other = stack()
    windows.change(function()
      vim.wo[other].winfixwidth = false
      splits.set_width(side, 18)
    end)
    assert.equal(18, width(side))
  end)

  it("skips floating windows and windows that moved to another tab", function()
    local float = api.nvim_open_win(api.nvim_win_get_buf(file), false, {
      relative = "editor",
      row = 1,
      col = 1,
      width = 16,
      height = 3,
    })
    fixed(float)
    windows.change(function()
      splits.set_width(float, 24)
      api.nvim_set_current_win(side)
      vim.cmd("wincmd T")
    end)
    assert.equal(24, width(float))
    assert.equal(vim.o.columns, width(api.nvim_get_current_win()))
    api.nvim_win_close(float, true)
  end)

  it("does not replay a snapshot after setup replaces the layouts", function()
    stack()
    windows.change(function()
      setup()
      splits.set_width(side, 18)
    end)
    assert.equal(18, width(side))
  end)

  it("repairs the width on failure and propagates the original error", function()
    stack()
    ui.open()
    local layout = windows.layouts[1]
    local close = layout.close
    layout.close = function(self)
      close(self)
      error("close failed", 0)
    end
    local ok, err = pcall(ui.close)
    layout.close = close
    assert.False(ok)
    assert.equal("close failed", err)
    assert.equal(12, width(side))
    ui.open()
    ui.close()
    assert.equal(12, width(side))
  end)
end)
