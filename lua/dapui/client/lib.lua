local util = require("dapui.util")
local nio = require("nio")

---@param client dapui.DAPClient
return function(client)
  ---@class dapui.DAPClientLib
  local client_lib = {}

  ---@param frame dapui.types.StackFrame
  ---@param set_frame boolean Set the current frame of session to given frame
  function client_lib.jump_to_frame(frame, set_frame)
    local context = client.variables.context()
    local opened = (function()
      local line = frame.line
      -- DAP columns start at one. Neovim accepts a zero-based byte offset.
      local column = math.max(0, (frame.column or 1) - 1)
      local source = frame.source
      if not source then
        return
      end

      -- A positive reference identifies source the adapter can supply, such as
      -- generated code with no corresponding file in the workspace.
      if (source.sourceReference or 0) > 0 then
        local response = client.request.source({ sourceReference = source.sourceReference })
        if client.variables.context() ~= context then
          return
        end
        if not response or not response.content then
          util.notify("No source available for frame", vim.log.levels.WARN)
          return
        end
        local buf = nio.api.nvim_create_buf(false, true)
        nio.api.nvim_buf_set_lines(buf, 0, -1, true, vim.split(response.content, "\n"))
        nio.api.nvim_set_option_value("bufhidden", "delete", { buf = buf })
        nio.api.nvim_set_option_value("modifiable", false, { buf = buf })
        return util.open_buf(buf, line, column)
      end

      if not source.path or (not util.is_uri(source.path) and not vim.uv.fs_stat(source.path)) then
        util.notify("No source available for frame", vim.log.levels.WARN)
        return
      end

      local path = source.path

      local bufnr = vim.uri_to_bufnr(
        util.is_uri(path) and path or vim.uri_from_fname(vim.fn.fnamemodify(path, ":p"))
      )
      nio.fn.bufload(bufnr)
      return util.open_buf(bufnr, line, column)
    end)()
    if opened and set_frame and context == client.variables.context() then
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
