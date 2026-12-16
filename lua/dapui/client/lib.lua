local util = require("dapui.util")
local nio = require("nio")
local sources = require("dapui.source")

---@param client dapui.DAPClient
return function(client)
  ---@class dapui.DAPClientLib
  local client_lib = {}
  local navigation = 0

  ---@param frame dapui.types.StackFrame
  ---@param set_frame boolean Set the current frame of session to given frame
  function client_lib.jump_to_frame(frame, set_frame)
    -- Two clicks can race within the same stop before either selects a frame.
    navigation = navigation + 1
    local ticket = navigation
    local context = client.variables.context()
    local function current()
      return ticket == navigation and client.variables.context() == context
    end
    local opened = (function()
      local line = math.max(1, frame.line or 1)
      -- DAP columns start at one. Neovim accepts a zero-based byte offset.
      local column = math.max(0, (frame.column or 1) - 1)
      local source = frame.source
      if not source then
        return
      end

      -- A positive reference identifies source the adapter can supply, such as
      -- generated code with no corresponding file in the workspace.
      if (source.sourceReference or 0) > 0 then
        local ok, response = pcall(
          client.request.source,
          { source = source, sourceReference = source.sourceReference }
        )
        if not current() then
          return
        end
        if not ok or not response or not response.content then
          util.notify("No source available for frame", vim.log.levels.WARN)
          return
        end
        local buf = nio.api.nvim_create_buf(false, true)
        nio.api.nvim_buf_set_lines(buf, 0, -1, true, vim.split(response.content, "\n"))
        nio.api.nvim_set_option_value("bufhidden", "delete", { buf = buf })
        nio.api.nvim_set_option_value("modifiable", false, { buf = buf })
        if current() and util.open_buf(buf, line, column, current) then
          return true
        end
        if nio.api.nvim_buf_is_valid(buf) then
          nio.api.nvim_buf_delete(buf, { force = true })
        end
        return
      end

      local name = sources.name(source.path)
      local ok, buf = pcall(sources.load, name)
      if not current() then
        return
      end
      if not ok or not buf then
        util.notify("No source available for frame", vim.log.levels.WARN)
        return
      end
      return util.open_buf(buf, line, column, function()
        return current()
          and vim.api.nvim_buf_is_loaded(buf)
          and sources.matches(name, vim.api.nvim_buf_get_name(buf))
      end)
    end)()
    if opened and set_frame and current() then
      client.session._frame_set(frame)
    end
  end

  ---@param variable dapui.types.Variable
  function client_lib.set_variable(container_ref, variable, value)
    local context = client.variables.context()
    local ok, err = pcall(function()
      -- setExpression takes an evaluable name in a frame. setVariable addresses
      -- a child by its display name and its parent's variablesReference.
      if client.session.capabilities.supportsSetExpression and variable.evaluateName then
        local frame_id = client.session.current_frame and client.session.current_frame.id
        client.request.setExpression({
          expression = variable.evaluateName,
          value = value,
          frameId = frame_id,
        })
      elseif client.session.capabilities.supportsSetVariable and container_ref then
        client.request.setVariable({
          variablesReference = container_ref,
          name = variable.name,
          value = value,
        })
      else
        util.notify(
          "Debug server doesn't support setting " .. (variable.evaluateName or variable.name),
          vim.log.levels.WARN
        )
        return
      end
      if context == client.variables.context() then
        client.variables.refresh()
      end
    end)
    if not ok then
      util.notify(util.format_error(err))
    end
  end

  return client_lib
end
