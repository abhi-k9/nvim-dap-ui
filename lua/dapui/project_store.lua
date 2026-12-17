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

-- Compare the exact bytes we loaded, including the difference between an
-- absent file and an empty one. An unreadable file is never a new project.
local function read(path)
  local stat, err, code = uv.fs_lstat(path)
  if code == "ENOENT" then
    return nil
  end
  assert(stat, err)
  assert(stat.type == "file", "expected a regular file")
  local file = assert(io.open(path, "rb"))
  local data, failure = file:read("*a")
  assert(file:close())
  return assert(data, failure)
end

local function warn(action, path, reason, recovery)
  util.notify(
    ("Cannot %s debugger state at %s. %s. %s"):format(action, path, reason, recovery),
    vim.log.levels.WARN
  )
end

function M.load(path, decode, recovery)
  local snapshot = { path = path, recovery = recovery }
  local ok, result = pcall(function()
    snapshot.raw = read(path)
    if not snapshot.raw then
      return {}
    end
    return decode(vim.json.decode(snapshot.raw))
  end)
  if ok then
    return result, snapshot
  end
  warn("load", path, result, recovery)
  -- No snapshot means no permission to publish from this load.
  return {}, nil
end

-- A same-directory rename prevents partial reads. The lock also serializes
-- the read/compare/rename sequence across cooperating Neovim processes.
local function acquire(lock)
  for attempt = 1, 6 do
    local ok, err, code = uv.fs_mkdir(lock, 448)
    if ok then
      return
    end
    if code ~= "EEXIST" then
      error(err, 0)
    end
    if attempt < 6 then
      uv.sleep(3)
    end
  end
  error(
    "Busy lock " .. lock .. ". Retry or remove the empty lock directory after all writers exit",
    0
  )
end

function M.save(snapshot, data, merge)
  local path = snapshot.path
  local lock = path .. ".lock"
  local locked, temp, fd
  local ok, err = pcall(function()
    vim.fn.mkdir(vim.fs.dirname(path), "p", 448)
    acquire(lock)
    locked = true
    local current = read(path)
    if current ~= snapshot.raw then
      local merged = merge and current and merge(snapshot.raw, current, data)
      if not merged then
        error("File changed on disk", 0)
      end
      data = merged
    end
    local raw = vim.json.encode(data) .. "\n"
    local handle, name = uv.fs_mkstemp(path .. ".XXXXXX")
    assert(handle, name)
    fd, temp = handle, name
    assert(uv.fs_write(fd, raw, 0) == #raw, "Incomplete write")
    assert(uv.fs_close(fd))
    fd = nil
    -- Detect edits by tools that do not take our lock during serialization.
    if read(path) ~= current then
      error("File changed during save", 0)
    end
    assert(uv.fs_rename(temp, path))
    temp = nil
    snapshot.raw = raw
  end)
  if fd then
    uv.fs_close(fd)
  end
  if temp then
    uv.fs_unlink(temp)
  end
  if locked then
    local released, failure = uv.fs_rmdir(lock)
    if not released then
      warn("unlock", lock, failure, snapshot.recovery)
    end
  end
  if not ok then
    warn("save", path, err, snapshot.recovery)
    return
  end
  return data
end

return M
