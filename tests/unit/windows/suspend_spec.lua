local api = vim.api
local dap = require("dap")
local ui = require("dapui")
local windows = require("dapui.windows")
local splits = require("dapui.windows.splits")

local function setup(options)
  ui.setup(vim.tbl_extend("force", {
    controls = { enabled = false },
    layouts = {
      { position = "left", size = 20, elements = { "watches", "scopes" } },
      { position = "bottom", size = 6, elements = { "breakpoints", "stacks" } },
    },
  }, options or {}))
end

describe("temporarily hiding the debugger", function()
  local file, sidebar, tray, session, render

  before_each(function()
    setup()
    session, render = dap.session, ui.update_render
    file = api.nvim_get_current_win()
    sidebar, tray = unpack(windows.layouts)
  end)

  after_each(function()
    dap.session, ui.update_render = session, render
    package.loaded.dapui = ui
    ui.setup({ layouts = {} })
    if api.nvim_win_is_valid(file) then
      api.nvim_set_current_win(file)
    end
    vim.cmd("silent! tabonly!")
    vim.cmd("silent! only!")
  end)

  it("leaves a closed UI alone, including focus and render requests", function()
    local resume = ui.suspend()
    vim.cmd.vsplit()
    local selected = api.nvim_get_current_win()
    local renders = 0
    ui.update_render = function()
      renders = renders + 1
    end
    resume()
    assert.equal(0, renders)
    assert.equal(selected, api.nvim_get_current_win())
    assert.False(sidebar:is_open())
    assert.False(tray:is_open())
  end)

  it("recovers post-mortem panes once, in their own tabs, without visiting them", function()
    ui.open(1)
    local first = api.nvim_get_current_tabpage()
    local missing, focused = unpack(sidebar.opened_wins)
    api.nvim_win_close(missing, true)
    vim.cmd.tabnew()
    local second = api.nvim_get_current_tabpage()
    ui.open(2)
    api.nvim_set_current_win(focused)
    local buf = api.nvim_get_current_buf()
    local height = vim.o.cmdheight
    local resume = ui.suspend()
    assert.False(sidebar:is_open())
    assert.False(tray:is_open())
    local tabs, renders = 0, 0
    local id = api.nvim_create_autocmd("TabEnter", {
      callback = function()
        tabs = tabs + 1
      end,
    })
    ui.update_render = function(...)
      renders = renders + 1
      return render(...)
    end
    resume()
    api.nvim_del_autocmd(id)
    assert.equal(0, tabs)
    assert.equal(1, renders)
    assert.equal(first, api.nvim_win_get_tabpage(sidebar.opened_wins[2]))
    assert.equal(second, api.nvim_win_get_tabpage(tray.opened_wins[1]))
    assert.False(windows.visible("watches"))
    assert.Not.equal(focused, api.nvim_get_current_win())
    assert.equal(buf, api.nvim_get_current_buf())
    assert.equal(height, vim.o.cmdheight)
    api.nvim_set_current_win(file)
    resume()
    assert.equal(file, api.nvim_get_current_win())
    assert.equal(1, renders)
  end)

  it("uses pending manual sizes and preserves file and cursor on the next save", function()
    api.nvim_buf_set_lines(0, 0, -1, false, { "one", "two" })
    vim.bo.modified = false
    api.nvim_win_set_cursor(file, { 2, 1 })
    ui.open()
    splits.set_width(sidebar.opened_wins[1], 26)
    ui.suspend()()
    assert.equal(26, api.nvim_win_get_width(sidebar.opened_wins[1]))
    assert.equal(6, api.nvim_win_get_height(tray.opened_wins[1]))
    assert.same({ 2, 1 }, api.nvim_win_get_cursor(file))
    assert.equal(file, api.nvim_get_current_win())
    ui.close(1)
    ui.suspend()()
    assert.False(sidebar:is_open())
    assert.True(tray:is_open())
  end)

  it("skips a lost tab without moving its layout or losing the surviving one", function()
    ui.open(1)
    vim.cmd.tabnew()
    ui.open(2)
    local resume = ui.suspend()
    vim.cmd.tabclose()
    resume()
    assert.True(sidebar:is_open())
    assert.False(tray:is_open())
    assert.equal(file, api.nvim_get_current_win())
  end)

  it("cancels obsolete recovery on a newer open, close, toggle or suspension", function()
    for _, action in ipairs({ ui.open, ui.close, ui.toggle, ui.suspend }) do
      ui.open(1)
      local resume = ui.suspend()
      action(2)
      resume()
      assert.False(sidebar:is_open())
      ui.close()
    end
  end)

  it("does not replay saved indices after setup, a compact rebuild or a module reload", function()
    ui.open()
    local resume = ui.suspend()
    setup()
    resume()
    assert.False(windows.layouts[1]:is_open())
    setup({
      compact_width = vim.o.columns,
      compact_layouts = {
        { position = "bottom", size = 5, elements = { "watches" } },
      },
    })
    ui.open()
    resume = ui.suspend()
    local cols = vim.o.columns
    vim.o.columns = cols - 1
    api.nvim_exec_autocmds("VimResized", {})
    vim.o.columns = cols
    api.nvim_exec_autocmds("VimResized", {})
    resume()
    assert.False(windows.layouts[1]:is_open())
    ui.open()
    resume = ui.suspend()
    package.loaded.dapui = {}
    resume()
    assert.False(windows.layouts[1]:is_open())
  end)

  it("does not transfer post-mortem panes to a new debugger or replay a session change", function()
    ui.open()
    local resume = ui.suspend()
    dap.session = function()
      return {}
    end
    resume()
    dap.session = session
    resume()
    assert.False(sidebar:is_open())
    assert.False(tray:is_open())
  end)

  it("rejects a round trip through another session even if the selected session matches", function()
    ui.open()
    local resume = ui.suspend()
    local other = { id = 7 }
    dap.listeners.on_session.dapui(nil, other)
    dap.listeners.on_session.dapui(other, nil)
    resume()
    assert.False(sidebar:is_open())
    assert.False(tray:is_open())
  end)

  it("consumes the callback before the first window hook can call it again", function()
    ui.open(1)
    local resume = ui.suspend()
    local calls = 0
    local open = sidebar.open
    sidebar.open = function(...)
      calls = calls + 1
      resume()
      return open(...)
    end
    resume()
    assert.equal(1, calls)
    assert.True(sidebar:is_open())
  end)

  it("checks ownership between layouts if a callback changes sessions", function()
    ui.open()
    local resume = ui.suspend()
    local open = tray.open
    tray.open = function(...)
      open(...)
      dap.session = function()
        return {}
      end
    end
    resume()
    assert.True(tray:is_open())
    assert.False(sidebar:is_open())
  end)

  it("keeps a replacement editor buffer and restores only its surviving sibling", function()
    setup({ force_buffers = false })
    ui.open(1)
    local win = windows.layouts[1].opened_wins[1]
    local buf = api.nvim_create_buf(false, true)
    api.nvim_win_set_buf(win, buf)
    api.nvim_set_current_win(win)
    ui.suspend()()
    assert.equal(win, api.nvim_get_current_win())
    assert.equal(buf, api.nvim_get_current_buf())
    assert.False(windows.visible("watches"))
    assert.True(windows.visible("scopes"))
  end)

  it("finishes other layouts after an error and leaves the next request usable", function()
    ui.open()
    local resume = ui.suspend()
    local open = tray.open
    tray.open = function()
      error("tray unavailable")
    end
    local ok, err = pcall(resume)
    tray.open = open
    assert.False(ok)
    assert.matches("tray unavailable", tostring(err))
    assert.True(sidebar:is_open())
    assert.False(tray:is_open())
    assert.equal(file, api.nvim_get_current_win())
    resume()
    assert.False(tray:is_open())
    ui.open()
    ui.suspend()()
    assert.True(tray:is_open())
  end)
end)
