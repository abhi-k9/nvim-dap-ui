local M = {}

M.mocks = require("dapui.tests.mocks")

-- Element specs call bootstrap inside Plenary, where assert supports custom
-- formatters. Inspecting nested Lua values makes buffer assertion failures readable.
M.bootstrap = function()
  assert:add_formatter(vim.inspect)
end

M.util = require("dapui.tests.util")

return M
