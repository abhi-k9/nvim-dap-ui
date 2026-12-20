-- DAP source paths are literal filenames or URIs. Keep display labels,
-- breakpoint comparisons and navigation on the same decoding rules.
local M = {}
local uri = require("vim.uri")
local windows = vim.fn.has("win32") == 1

function M.is_uri(path)
  -- A drive letter is not a URI scheme, even with forward slashes.
  return type(path) == "string" and path:match("^%a[%w+.-]+:/") ~= nil
end

local function decode(path)
  if not path:lower():match("^file:/") then
    return path
  end
  local host = path:match("^%a+://([^/?#]+)")
  if host and host:lower() ~= "localhost" and not host:match("^%a:$") and not windows then
    return path -- Keep a remote authority out of the local filesystem.
  end
  if uri.to_fname then
    local ok, result = pcall(uri.to_fname, path)
    return ok and result or nil
  end
  -- 0.12's uri_to_fname treats an authority as a directory. Preserve UNC
  -- prefixes and strip query/fragment before decoding escaped punctuation.
  path = path:sub(6):gsub("[?#].*$", "")
  if host and host:lower() == "localhost" then
    path = path:sub(#host + 3)
  end
  return (uri.uri_decode(path):gsub("^///+", "/"):gsub("^/+(%a:)", "%1"))
end

function M.name(path)
  if type(path) ~= "string" or path:find("\0", 1, true) then
    return
  end
  local name = decode(path)
  if not name or name == "" or name:find("\0", 1, true) then
    return
  end
  if M.is_uri(name) then
    return name
  end
  -- Let Neovim resolve relative components through symlinks. In particular
  -- vim.fs.normalize would expand a literal $HOME in a filename by default.
  return vim.fn.fnamemodify(name, ":p")
end

local function key(name)
  if windows and not M.is_uri(name) then
    return (name:gsub("\\", "/"):gsub("^%a:", string.upper))
  end
  return name
end

function M.matches(name, actual)
  if not name or actual == "" then
    return false
  end
  if key(name) == key(actual) then
    return true
  end
  if M.is_uri(name) or M.is_uri(actual) then
    return false
  end
  -- Resolve aliases without folding the case of distinct files.
  local real = vim.uv.fs_realpath(name)
  return real ~= nil and real == vim.uv.fs_realpath(actual)
end

-- Only an explicit navigation action may add or load a buffer. bufadd()
-- reuses the literal name, unlike bufnr(string) which searches by pattern.
function M.load(name)
  if not name then
    return
  end
  if not M.is_uri(name) and vim.fn.bufloaded(name) == 0 then
    local stat = vim.uv.fs_stat(name)
    if not stat or stat.type ~= "file" then
      return
    end
  end
  local buf = vim.fn.bufadd(name)
  if buf > 0 and M.matches(name, vim.api.nvim_buf_get_name(buf)) then
    if not vim.api.nvim_buf_is_loaded(buf) then
      vim.fn.bufload(buf)
    end
    -- BufReadCmd and other read hooks can wipe or rename the target.
    if vim.api.nvim_buf_is_loaded(buf) and M.matches(name, vim.api.nvim_buf_get_name(buf)) then
      return buf
    end
  end
end

return M
