local store = require("dapui.project_store")
local M = {}

function M.path(cwd)
  return store.path(cwd, "watches") .. ".json"
end

function M.load(path)
  return store.load(path, function(expressions)
    assert(vim.islist(expressions), "expected an array of expressions")
    local watches = {}
    for _, expression in ipairs(expressions) do
      assert(type(expression) == "string", "expected a watch expression")
      watches[#watches + 1] = { expression = expression, expanded = false }
    end
    return watches
  end)
end

function M.save(path, watches)
  local expressions = {}
  for _, watch in ipairs(watches) do
    expressions[#expressions + 1] = watch.expression
  end
  store.save(path, expressions)
end

return M
