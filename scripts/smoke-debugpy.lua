-- Optional integration test. See CONTRIBUTING.md for dependencies and invocation.
local dap, ui = require("dap"), require("dapui")
local api = vim.api
local path = vim.fn.tempname() .. ".py"

local function wait_for(label, check)
  assert(vim.wait(15000, check, 10), label)
end

local function content(name)
  return table.concat(api.nvim_buf_get_lines(ui.elements[name].buffer(), 0, -1, false), "\n")
end

local function test()
  local python = vim.fn.exepath("python")
  assert(python ~= "", "Add a Python environment with debugpy to PATH")
  vim.fn.writefile({
    "calls = []",
    "def bump():",
    "    calls.append(1)",
    "    return len(calls)",
    "print(calls)",
  }, path)
  local paged, evaluations = 0, 0
  dap.listeners.after.variables.smoke = function(_, _, _, args)
    if args.start then
      paged = paged + 1
    end
  end
  dap.listeners.after.evaluate.smoke = function(_, _, _, args)
    if args.expression == "bump()" then
      evaluations = evaluations + 1
    end
  end
  dap.adapters.python =
    { type = "executable", command = python, args = { "-m", "debugpy.adapter" } }
  ui.setup({ controls = { enabled = false } })
  vim.cmd.edit(vim.fn.fnameescape(path))
  api.nvim_win_set_cursor(0, { 5, 0 })
  dap.toggle_breakpoint()
  dap.run({
    type = "python",
    request = "launch",
    name = "dapui smoke",
    program = path,
    python = python,
    console = "internalConsole",
  })
  wait_for("debugpy did not pause", function()
    local session = dap.session()
    local frame = session and session.current_frame
    if not frame or not frame.scopes or #frame.scopes == 0 then
      return false
    end
    for _, scope in ipairs(frame.scopes) do
      if not scope.expensive and not scope.variables then
        return false
      end
    end
    return true
  end)
  ui.open(1)
  wait_for("missing native scope values", function()
    return content("scopes"):find("[]", 1, true) ~= nil
  end)
  assert(paged == 0, "scope snapshot fetched twice")
  ui.close()
  ui.eval("bump()", { context = "repl" })
  wait_for("missing evaluation", function()
    return content("hover"):find("= 1", 1, true) ~= nil
  end)
  require("dapui.windows").close_float("hover")
  ui.open(1)
  wait_for("stale variables after evaluation", function()
    return content("scopes"):find("[1]", 1, true) ~= nil
  end)
  local session = dap.session()
  local result
  session:request(
    "evaluate",
    { expression = "len(calls)", frameId = session.current_frame.id, context = "hover" },
    function(err, body)
      result = body and body.result or vim.inspect(err)
    end
  )
  wait_for("missing counter", function()
    return result ~= nil
  end)
  assert(result == "1" and evaluations == 1, "replayed a closed hover")
end

local ok, err = xpcall(test, debug.traceback)
if dap.session() then
  dap.terminate()
  wait_for("debugpy did not exit", function()
    return not dap.session()
  end)
end
vim.fn.delete(path)
assert(ok, err)
print("Passed debugpy smoke test")
