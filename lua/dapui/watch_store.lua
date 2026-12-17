local store = require("dapui.project_store")
local M = {}

function M.path(cwd)
  return store.path(cwd, "watches") .. ".json"
end

local function validate(expressions)
  assert(vim.islist(expressions), "expected an array of expressions")
  for _, expression in ipairs(expressions) do
    assert(type(expression) == "string", "expected a watch expression")
  end
  return expressions
end

local function watch(expression)
  return { expression = expression, expanded = false }
end

function M.load(path)
  return store.load(
    path,
    function(expressions)
      return vim.tbl_map(watch, validate(expressions))
    end,
    "Copy any local expressions, review or repair the file, then run :lua require('dapui').elements.watches.reload()"
  )
end

-- Only append to an unchanged prefix. Index-based edits or removals cannot
-- safely be replayed on a different list, especially with duplicate watches.
local function merge_append(base, current, expressions)
  local original = base and vim.json.decode(base) or {}
  local latest = validate(vim.json.decode(current))
  if #expressions ~= #original + 1 or #latest < #original then
    return
  end
  for i, expression in ipairs(original) do
    if latest[i] ~= expression or expressions[i] ~= expression then
      return
    end
  end
  latest[#latest + 1] = expressions[#expressions]
  return latest
end

function M.save(snapshot, watches, append)
  local expressions = {}
  for _, item in ipairs(watches) do
    expressions[#expressions + 1] = item.expression
  end
  local saved = store.save(snapshot, expressions, append and merge_append or nil)
  if saved and #saved > #watches then
    -- Keep existing watch objects and their cached evaluations intact.
    local added = table.remove(watches)
    for i = #watches + 1, #saved - 1 do
      watches[i] = watch(saved[i])
    end
    watches[#saved] = added
  end
end

return M
