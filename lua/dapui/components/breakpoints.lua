local config = require("dapui.config")
local nio = require("nio")
local util = require("dapui.util")

---@param client dapui.DAPClient
return function(client, send_ready)
  -- Disabling a breakpoint removes it from nvim-dap. Keep its fields by buffer
  -- and line so it stays visible and can be restored with the same condition.
  local _disabled_breakpoints = {}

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
    client.listen[event](send_ready)
  end

  local function options(bp)
    return { condition = bp.condition, hit_condition = bp.hitCondition, log_message = bp.logMessage }
  end

  local function forget(buf, line)
    local disabled = _disabled_breakpoints[buf]
    if disabled then
      disabled[line] = nil
      if not next(disabled) then
        _disabled_breakpoints[buf] = nil
      end
    end
  end

  local function toggle(buf, bp)
    if not (_disabled_breakpoints[buf] or {})[bp.line] then
      _disabled_breakpoints[buf] = _disabled_breakpoints[buf] or {}
      _disabled_breakpoints[buf][bp.line] = bp
      client.breakpoints.remove(buf, bp.line)
    else
      client.breakpoints.set(buf, bp.line, options(bp))
      forget(buf, bp.line)
    end
    send_ready()
  end

  local fields = {
    { key = "condition", label = "Condition" },
    { key = "hitCondition", label = "Hit condition" },
    { key = "logMessage", label = "Log message" },
  }

  local function edit(buf, line, field)
    if not field then
      vim.ui.select(fields, {
        prompt = "Edit breakpoint",
        format_item = function(item)
          return item.label
        end,
      }, function(item)
        if item then
          edit(buf, line, item)
        end
      end)
      return
    end
    local function current()
      if not vim.api.nvim_buf_is_valid(buf) then
        return
      end
      for _, bp in ipairs(client.breakpoints.get_buf(buf)) do
        if bp.line == line then
          return bp, true
        end
      end
      return (_disabled_breakpoints[buf] or {})[line], false
    end
    local bp = current()
    if not bp then
      return
    end
    vim.ui.input({ prompt = field.label .. ": ", default = bp[field.key] or "" }, function(value)
      if value == nil then
        return
      end
      -- The prompt may stay open across a toggle or removal. Apply the edit
      -- to the breakpoint currently at this location if it still exists.
      local target, enabled = current()
      if not target then
        return
      end
      target[field.key] = value ~= "" and value or nil
      if enabled then
        client.breakpoints.set(buf, line, options(target))
      end
      send_ready()
    end)
  end

  local function _get_breakpoints()
    local merged = client.breakpoints.get()
    for buf, disabled in pairs(_disabled_breakpoints) do
      if nio.api.nvim_buf_is_valid(buf) then
        local points = merged[buf] or {}
        -- An enabled breakpoint added at the same line supersedes our saved copy.
        for _, bp in ipairs(points) do
          forget(buf, bp.line)
        end
        for _, bp in pairs(disabled) do
          points[#points + 1] = bp
        end
        merged[buf] = points
      else
        _disabled_breakpoints[buf] = nil
      end
    end
    local sorted = {}
    for buffer, breakpoints in pairs(merged) do
      if #breakpoints > 0 then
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
    ---@param canvas dapui.Canvas
    render = function(canvas)
      local current_frame = client.session and client.session.current_frame
      local current_line = 0
      local current_file = ""
      if current_frame and current_frame.source and current_frame.source.path then
        current_file = nio.fn.bufname(current_frame.source.path)
        current_line = current_frame.line
      end
      local indent = config.render.indent
      for _, data in ipairs(_get_breakpoints()) do
        local buffer, bufname = data.buffer, data.name
        ---@type dapui.types.DAPBreakpoint[]
        local breakpoints = data.breakpoints
        local name = util.pretty_name(bufname)
        canvas:write(name, { group = "DapUIBreakpointsPath" })
        canvas:write(":\n")

        for _, bp in ipairs(breakpoints) do
          local text = vim.api.nvim_buf_get_lines(buffer, bp.line - 1, bp.line, false)
          local jump_to_bp = util.partial(
            client.lib.jump_to_frame,
            { line = bp.line, column = 0, source = { path = bufname } }
          )
          if vim.tbl_count(text) ~= 0 then
            canvas:add_mapping("open", jump_to_bp)
            canvas:add_mapping("remove", function()
              if (_disabled_breakpoints[buffer] or {})[bp.line] then
                forget(buffer, bp.line)
              else
                client.breakpoints.remove(buffer, bp.line)
              end
              send_ready()
            end)
            canvas:add_mapping("toggle", function()
              toggle(buffer, bp)
            end)
            canvas:add_mapping("edit", util.partial(edit, buffer, bp.line))
            canvas:write(string.rep(" ", indent))
            local group
            if _disabled_breakpoints[buffer] and _disabled_breakpoints[buffer][bp.line] then
              group = "DapUIBreakpointsDisabledLine"
            elseif bp.line == current_line and name == current_file then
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
              canvas:add_mapping("edit", util.partial(edit, buffer, bp.line, field))
              canvas:write(whitespace)
              canvas:write(message, { group = "DapUIBreakpointsInfo" })
              canvas:write(" " .. data .. "\n")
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
