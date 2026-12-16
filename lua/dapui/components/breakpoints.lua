local config = require("dapui.config")
local nio = require("nio")
local sources = require("dapui.source")
local util = require("dapui.util")

---@param client dapui.DAPClient
return function(client, send_ready)
  local listen = client.on or client.listen
  local api = vim.api
  local ns = api.nvim_create_namespace("dapui.disabled")
  local disabled = {}
  local storage
  local group = api.nvim_create_augroup("DapUIBreakpoints", { clear = true })
  api.nvim_create_autocmd("BufWipeout", {
    group = group,
    callback = function(args)
      disabled[args.buf] = nil
    end,
  })
  api.nvim_create_autocmd({ "TextChanged", "TextChangedI" }, {
    group = group,
    callback = function(args)
      if disabled[args.buf] then
        send_ready()
      end
    end,
  })

  for _, event in ipairs({
    "setBreakpoints",
    "setFunctionBreakpoints",
    "setInstructionBreakpoints",
    "setDataBreakpoints",
    "breakpoint",
    "stackTrace",
    "terminated",
    "exited",
    "disconnect",
  }) do
    listen[event](send_ready)
  end

  local function options(bp)
    return { condition = bp.condition, hit_condition = bp.hitCondition, log_message = bp.logMessage }
  end

  local function changed(buf)
    if storage then
      storage.save(buf)
    end
    send_ready()
  end

  -- nvim-dap owns signs for enabled breakpoints. A disabled breakpoint needs
  -- a separate anchor so inserting lines above it moves the saved location.
  local function remember(buf, bp)
    disabled[buf] = disabled[buf] or {}
    bp.state = nil
    bp.mark = api.nvim_buf_set_extmark(buf, ns, bp.line - 1, 0, {
      end_row = bp.line,
      end_col = 0,
      invalidate = true,
    })
    disabled[buf][bp.mark] = bp
  end

  local function forget(buf, bp)
    api.nvim_buf_del_extmark(buf, ns, bp.mark)
    disabled[buf][bp.mark] = nil
    if not next(disabled[buf]) then
      disabled[buf] = nil
    end
  end

  local function points(buf, active)
    active = active or client.breakpoints.get_buf(buf)
    if not disabled[buf] then
      return active
    end
    local occupied = {}
    for _, bp in ipairs(active) do
      occupied[bp.line] = true
    end
    for id, bp in pairs(disabled[buf]) do
      local mark = api.nvim_buf_get_extmark_by_id(buf, ns, id, { details = true })
      if #mark == 0 or mark[3].invalid or occupied[mark[1] + 1] then
        -- An enabled breakpoint at the same position supersedes a saved copy.
        forget(buf, bp)
      else
        bp.line = mark[1] + 1
        occupied[bp.line] = true
        active[#active + 1] = bp
      end
    end
    return active
  end

  local function current(buf, bp)
    if not api.nvim_buf_is_loaded(buf) then
      return
    end
    for _, candidate in ipairs(points(buf)) do
      if
        bp.mark and candidate == bp
        or not bp.mark and not candidate.mark and candidate.line == bp.line
      then
        return candidate
      end
    end
  end

  local function toggle(buf, bp)
    bp = current(buf, bp)
    if not bp then
      return
    end
    if bp.mark then
      client.breakpoints.set(buf, bp.line, options(bp))
      forget(buf, bp)
    else
      remember(buf, bp)
      client.breakpoints.remove(buf, bp.line)
    end
    changed(buf)
  end

  if config.persist_breakpoints then
    storage = require("dapui.breakpoint_store").attach(points, function(buf, bp)
      if bp.disabled then
        remember(buf, bp)
      else
        client.breakpoints.set(buf, bp.line, options(bp))
      end
    end, send_ready)
  end

  local fields = {
    { key = "condition", label = "Condition" },
    { key = "hitCondition", label = "Hit condition" },
    { key = "logMessage", label = "Log message" },
  }

  local function edit(buf, selected, field)
    if not field then
      vim.ui.select(fields, {
        prompt = "Edit breakpoint",
        format_item = function(item)
          return item.label
        end,
      }, function(item)
        if item then
          edit(buf, selected, item)
        end
      end)
      return
    end
    local bp = current(buf, selected)
    if not bp then
      return
    end
    vim.ui.input({ prompt = field.label .. ": ", default = bp[field.key] or "" }, function(value)
      if value == nil then
        return
      end
      -- Reject a stale prompt if its breakpoint disappeared during input.
      local target = current(buf, selected)
      if not target then
        return
      end
      target[field.key] = value ~= "" and value or nil
      if not target.mark then
        client.breakpoints.set(buf, target.line, options(target))
      end
      changed(buf)
    end)
  end

  local function _get_breakpoints()
    local merged = client.breakpoints.get()
    for buf in pairs(disabled) do
      if api.nvim_buf_is_loaded(buf) then
        merged[buf] = points(buf, merged[buf] or {})
      end
    end
    local sorted = {}
    for buffer, breakpoints in pairs(merged) do
      if #breakpoints > 0 and api.nvim_buf_is_loaded(buffer) then
        table.sort(breakpoints, function(a, b)
          return a.line < b.line
        end)
        sorted[#sorted + 1] = {
          name = nio.api.nvim_buf_get_name(buffer),
          buffer = buffer,
          breakpoints = breakpoints,
        }
      end
    end
    table.sort(sorted, function(a, b)
      return a.name < b.name
    end)
    return sorted
  end

  return {
    dispose = function()
      if storage then
        storage.dispose()
      end
      api.nvim_del_augroup_by_id(group)
      for buf in pairs(disabled) do
        if api.nvim_buf_is_valid(buf) then
          api.nvim_buf_clear_namespace(buf, ns, 0, -1)
        end
      end
    end,
    ---@param canvas dapui.Canvas
    render = function(canvas)
      local current_frame = client.session and client.session.current_frame
      local source = current_frame and current_frame.source
      -- A positive reference identifies adapter content. Its path may be
      -- identical to a local breakpoint file without representing that file.
      local current_name = source
        and (source.sourceReference or 0) == 0
        and sources.name(source.path)
      local indent = config.render.indent
      for _, data in ipairs(_get_breakpoints()) do
        local buffer, bufname = data.buffer, data.name
        ---@type dapui.types.DAPBreakpoint[]
        local breakpoints = data.breakpoints
        local is_current = sources.matches(current_name, bufname)
        local name = util.pretty_name(bufname)
        canvas:write(name, { group = "DapUIBreakpointsPath" })
        canvas:write(":\n")

        for _, bp in ipairs(breakpoints) do
          local text = vim.api.nvim_buf_get_lines(buffer, bp.line - 1, bp.line, false)
          local function jump_to_bp()
            local target = current(buffer, bp)
            if target and api.nvim_buf_get_name(buffer) == bufname then
              nio.run(function()
                client.lib.jump_to_frame({
                  line = target.line,
                  column = 0,
                  source = { path = bufname },
                })
              end)
            end
          end
          if vim.tbl_count(text) ~= 0 then
            canvas:add_mapping("open", jump_to_bp)
            canvas:add_mapping("remove", function()
              local target = current(buffer, bp)
              if not target then
                return
              end
              if target.mark then
                forget(buffer, target)
              else
                client.breakpoints.remove(buffer, target.line)
              end
              changed(buffer)
            end)
            canvas:add_mapping("toggle", function()
              toggle(buffer, bp)
            end)
            canvas:add_mapping("edit", util.partial(edit, buffer, bp))
            canvas:write(string.rep(" ", indent))
            local group
            if bp.mark then
              group = "DapUIBreakpointsDisabledLine"
            elseif is_current and bp.line == current_frame.line then
              group = "DapUIBreakpointsCurrentLine"
            else
              group = "DapUIBreakpointsLine"
            end
            canvas:write(tostring(bp.line), { group = group })
            canvas:write(" " .. vim.trim(text[1]) .. "\n")

            local info_indent = indent + #tostring(bp.line) + 1
            local whitespace = string.rep(" ", info_indent)

            local function add_info(message, data, field)
              canvas:add_mapping("open", jump_to_bp)
              if field then
                canvas:add_mapping("edit", util.partial(edit, buffer, bp, field))
              end
              canvas:write(whitespace)
              canvas:write(message, { group = "DapUIBreakpointsInfo" })
              canvas:write(" " .. data .. "\n")
            end

            if bp.state and bp.state.verified == false then
              add_info("Rejected:", bp.state.message or "Unverified breakpoint")
            end
            if bp.logMessage then
              add_info("Log Message:", bp.logMessage, fields[3])
            end
            if bp.condition then
              add_info("Condition:", bp.condition, fields[1])
            end
            if bp.hitCondition then
              add_info("Hit Condition:", bp.hitCondition, fields[2])
            end
          end
        end
        canvas:write("\n")
      end
      if canvas:length() > 1 then
        canvas:remove_line()
        canvas:remove_line()
      else
        canvas:write("")
      end
    end,
  }
end
