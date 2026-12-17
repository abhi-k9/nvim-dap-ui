local api = vim.api
local store = require("dapui.project_store")
local M = {}

-- Keep one file per source. Saving an open buffer must never drop breakpoints
-- belonging to unopened files, even if two projects share a Neovim instance.
function M.path(filename)
  local real = vim.uv.fs_realpath(filename) or filename
  return store.path(vim.fs.dirname(real), "breakpoints") .. "/" .. vim.fn.sha256(real) .. ".json"
end

local fields = { "condition", "hitCondition", "logMessage" }
local function decode(data)
  assert(vim.islist(data), "expected a list of breakpoints")
  for _, bp in ipairs(data) do
    assert(
      type(bp.line) == "number" and bp.line > 0 and bp.line % 1 == 0,
      "invalid breakpoint line"
    )
    vim.validate("disabled", bp.disabled, "boolean", true)
    for _, field in ipairs(fields) do
      vim.validate(field, bp[field], "string", true)
    end
  end
  return data
end

function M.attach(points, restore, redraw)
  local group = api.nvim_create_augroup("DapUIBreakpointStore", { clear = true })
  local tracked = {}
  local function records_for(buf)
    local records = {}
    for _, bp in ipairs(points(buf)) do
      local record = { line = bp.line, disabled = bp.mark ~= nil }
      for _, field in ipairs(fields) do
        record[field] = bp[field]
      end
      records[#records + 1] = record
    end
    table.sort(records, function(a, b)
      return a.line < b.line
    end)
    return records
  end

  local function load(buf)
    if tracked[buf] or not api.nvim_buf_is_loaded(buf) or vim.bo[buf].buftype ~= "" then
      return
    end
    local name = api.nvim_buf_get_name(buf)
    if name == "" or name:find("://", 1, true) then
      return
    end
    local path = M.path(name)
    local list, snapshot = store.load(
      path,
      decode,
      "Copy local changes, review or repair the file and reopen the source in a fresh editor"
    )
    local source = { name = name, snapshot = snapshot, previous = {} }
    tracked[buf] = source
    local existing = {}
    for _, bp in ipairs(points(buf)) do
      existing[bp.line] = true
    end
    for _, bp in ipairs(list) do
      if not existing[bp.line] and bp.line <= api.nvim_buf_line_count(buf) then
        restore(buf, bp)
        existing[bp.line] = true
      end
    end
    -- Existing nvim-dap signs survive setup and win occupied lines locally.
    -- Do not publish those signs over a newer file on the next passive save.
    if snapshot and snapshot.raw then
      source.previous = records_for(buf)
    end
    if #list > 0 then
      redraw()
    end
  end
  local function save(buf)
    local source = tracked[buf]
    if
      not source
      or not source.snapshot
      or not api.nvim_buf_is_loaded(buf)
      or source.name ~= api.nvim_buf_get_name(buf)
    then
      return
    end
    local records = records_for(buf)
    if vim.deep_equal(records, source.previous) then
      return
    end
    if store.save(source.snapshot, records) then
      source.previous = records
    end
  end
  local function save_all()
    for buf in pairs(tracked) do
      save(buf)
    end
  end
  api.nvim_create_autocmd({ "BufReadPost", "BufNewFile", "BufFilePost" }, {
    group = group,
    callback = function(args)
      if args.event == "BufFilePost" then
        tracked[args.buf] = nil
      end
      load(args.buf)
    end,
  })
  api.nvim_create_autocmd({ "BufWritePost", "BufUnload" }, {
    group = group,
    callback = function(args)
      save(args.buf)
      if args.event == "BufUnload" then
        tracked[args.buf] = nil
      end
    end,
  })
  api.nvim_create_autocmd("VimLeavePre", { group = group, callback = save_all })
  for _, buf in ipairs(api.nvim_list_bufs()) do
    load(buf)
  end
  return {
    save = save,
    dispose = function()
      save_all()
      api.nvim_del_augroup_by_id(group)
    end,
  }
end
return M
