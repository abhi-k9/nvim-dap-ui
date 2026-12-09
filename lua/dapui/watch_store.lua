local util = require("dapui.util")
local uv = vim.uv or vim.loop
local M = {}

function M.path(cwd)
  local marker = vim.fs.find(".git", { path = cwd, upward = true })[1]
  local root = marker and vim.fs.dirname(marker) or cwd
  -- Canonicalize symlinks before deriving a filename so both paths share watches.
  local key = vim.fn.sha256(uv.fs_realpath(root) or root)
  return vim.fn.stdpath("state") .. "/dapui/watches/" .. key .. ".json"
end

function M.load(path)
  if vim.fn.filereadable(path) == 0 then
    return {}
  end
  local ok, result = pcall(function()
    local expressions = vim.json.decode(table.concat(vim.fn.readfile(path), "\n"))
    assert(vim.islist(expressions), "expected an array of expressions")
    local watches = {}
    for _, expression in ipairs(expressions) do
      assert(type(expression) == "string", "expected a watch expression")
      watches[#watches + 1] = { expression = expression, expanded = false }
    end
    return watches
  end)
  if ok then
    return result
  end
  util.notify("Cannot load watches from " .. path .. ": " .. tostring(result), vim.log.levels.WARN)
  -- The caller can still display an empty list. The flag keeps edits from
  -- overwriting a file that failed to load.
  return {}, false
end

function M.save(path, watches)
  local expressions = {}
  for _, watch in ipairs(watches) do
    expressions[#expressions + 1] = watch.expression
  end
  local temp
  local ok, err = pcall(function()
    vim.fn.mkdir(vim.fs.dirname(path), "p", 448)
    -- Write beside the destination so rename can publish a complete JSON file atomically.
    local fd, name = uv.fs_mkstemp(path .. ".XXXXXX")
    assert(fd, name)
    temp = name
    assert(uv.fs_close(fd))
    assert(vim.fn.writefile({ vim.json.encode(expressions) }, temp) == 0)
    assert(uv.fs_rename(temp, path))
  end)
  if not ok then
    if temp then
      uv.fs_unlink(temp)
    end
    util.notify("Cannot save watches to " .. path .. ": " .. tostring(err), vim.log.levels.WARN)
  end
end

return M
