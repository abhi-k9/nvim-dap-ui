local config = require("dapui.config")
local util = require("dapui.util")

---@param client dapui.DAPClient
---@param send_ready fun()
return function(client, send_ready)
  ---@type string?
  local expression
  local expr_context = "hover"
  local expanded = false
  local render_vars = require("dapui.components.variables")(client, send_ready)
  local prompt_func

  return {
    set_expression = function(new_expr, context)
      expression = new_expr
      expr_context = context or "hover"
      send_ready()
    end,
    ---@param canvas dapui.Canvas
    render = function(canvas)
      local frame = client.session and client.session.current_frame
      if not frame or not expression then
        return
      end

      if prompt_func then
        canvas:set_prompt("> ", prompt_func, { fill = expression })
      end

      local context = client.variables.context()
      local requested = expression
      local success, hover_expr = pcall(
        client.request.evaluate,
        { expression = expression, context = expr_context, frameId = frame.id }
      )

      -- Evaluation may finish after a step or a second hover request. Let the
      -- current render supply the text and the actions bound to it.
      if context ~= client.variables.context() or requested ~= expression then
        canvas.valid = false
        return
      end
      local var_ref = success and hover_expr.variablesReference

      if not success or var_ref > 0 then
        local prefix = config.icons[expanded and "expanded" or "collapsed"] .. " "
        canvas:write(prefix, { group = success and "DapUIDecoration" or "DapUIWatchesError" })
      end

      canvas:write(expression)

      local value
      if not success then
        canvas:write(": ")
        value = util.format_error(hover_expr) or error(hover_expr)
      else
        local eval_type = util.render_type(hover_expr.type)
        if #eval_type > 0 then
          canvas:write(" ")
          canvas:write(eval_type, { group = "DapUIType" })
        end
        canvas:write(" = ")
        value = hover_expr.result
      end
      for _, line in ipairs(util.format_value(canvas:line_width(), value)) do
        canvas:write(line, { group = "DapUIValue" })
        if success then
          canvas:add_mapping("expand", function()
            expanded = not expanded
            send_ready()
          end)
          canvas:add_mapping("repl", util.partial(util.send_to_repl, expression))
        end
        canvas:add_mapping("edit", function()
          prompt_func = function(new_expr)
            expression = new_expr
            prompt_func = nil
            send_ready()
          end
          send_ready()
        end)
        canvas:write("\n")
      end

      if expanded and var_ref and var_ref > 0 then
        render_vars.render(canvas, expression, hover_expr, config.render.indent)
      end
      canvas:remove_line()
    end,
  }
end
