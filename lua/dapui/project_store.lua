local util = require("dapui.util")
local uv = vim.uv
local M = {}

function M.path(cwd, kind)
  local marker = vim.fs.find(".git", { path = cwd, upward = true })[1]
  local root = marker and vim.fs.dirname(marker) or cwd
  -- Canonicalize symlinks before deriving a filename so both paths share state.
  local key = vim.fn.sha256(uv.fs_realpath(root) or root)
  return vim.fn.stdpath("state") .. "/dapui/" .. kind .. "/" .. key
end

function M.load(path, decode)
  if not uv.fs_stat(path) then
    return {}
  end
  local ok, result = pcall(function()
    local data = vim.json.decode(table.concat(vim.fn.readfile(path), "\n"))
    return decode(data)
  end)
  if ok then
    return result
  end
  util.notify(
    "Cannot load debugger state from " .. path .. ": " .. tostring(result),
    vim.log.levels.WARN
  )
  -- The caller can still display an empty list. The flag keeps edits from
  -- overwriting a file that failed to load.
  return {}, false
end

function M.save(path, data)
  local temp
  local ok, err = pcall(function()
    vim.fn.mkdir(vim.fs.dirname(path), "p", 448)
    -- Write beside the destination so rename can publish a complete JSON file atomically.
    local fd, name = uv.fs_mkstemp(path .. ".XXXXXX")
    assert(fd, name)
    temp = name
    assert(uv.fs_close(fd))
    assert(vim.fn.writefile({ vim.json.encode(data) }, temp) == 0)
    assert(uv.fs_rename(temp, path))
  end)
  if not ok then
    if temp then
      uv.fs_unlink(temp)
    end
    util.notify(
      "Cannot save debugger state to " .. path .. ": " .. tostring(err),
      vim.log.levels.WARN
    )
  end
end

return M
