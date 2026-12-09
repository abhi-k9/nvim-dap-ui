local api = vim.api
local dap = require("dap")
local dapui = require("dapui")

describe("evaluating a characterwise Visual selection", function()
  local original_session = dap.session
  local original_selection = vim.o.selection
  local requests

  before_each(function()
    requests = {}
    local session = {
      seq = 1,
      current_frame = { id = 42 },
      request = function(_, command, args, reply)
        requests[#requests + 1] = { command, args }
        reply(nil, { result = "ok", variablesReference = 0 })
      end,
    }
    dap.session = function()
      return session
    end
    dapui.setup()
  end)

  after_each(function()
    vim.cmd([[execute "normal! \<Esc>"]])
    require("dapui.windows").close_float("hover")
    require("dapui.util").stop_render_tasks()
    vim.o.selection = original_selection
    dap.session = original_session
  end)

  -- nvim_win_set_cursor takes a one-based row and a zero-based byte column.
  -- Each pair of endpoints is exercised in both Visual selection directions.
  local cases = {
    { "ASCII", { "xabc!" }, { 1, 1 }, { 1, 3 }, inclusive = "abc", exclusive = "ab" },
    {
      "UTF-8",
      { "xé界🙂!" },
      { 1, 1 },
      { 1, 6 },
      inclusive = "é界🙂",
      exclusive = "é界",
    },
    { "single character", { "x界!" }, { 1, 1 }, { 1, 1 }, inclusive = "界", exclusive = "界" },
    {
      "start of next line",
      { "xé", "界!" },
      { 1, 1 },
      { 2, 0 },
      inclusive = "é\n界",
      exclusive = "é",
    },
    {
      "multiline ASCII",
      { "xab", "+", "cd!" },
      { 1, 1 },
      { 3, 1 },
      inclusive = "ab\n+\ncd",
      exclusive = "ab\n+\nc",
    },
    {
      "multiline UTF-8",
      { "xé", "中", "界🙂!" },
      { 1, 1 },
      { 3, 3 },
      inclusive = "é\n中\n界🙂",
      exclusive = "é\n中\n界",
    },
  }

  for _, case in ipairs(cases) do
    local name, lines, left, right = unpack(case)
    for _, selection in ipairs({ "inclusive", "exclusive" }) do
      for _, direction in ipairs({ "forward", "backward" }) do
        it(table.concat({ name, selection, direction }, " "), function()
          vim.o.selection = selection
          api.nvim_buf_set_lines(0, 0, -1, false, lines)
          local first, last = left, right
          if direction == "backward" then
            first, last = last, first
          end
          api.nvim_win_set_cursor(0, first)
          vim.cmd("normal! v")
          api.nvim_win_set_cursor(0, last)
          dapui.eval()

          assert.True(vim.wait(1000, function()
            return #requests > 0
          end))
          assert.same({
            { "evaluate", { expression = case[selection], frameId = 42, context = "hover" } },
          }, requests)
        end)
      end
    end
  end
end)
