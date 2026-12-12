local config = require("dapui.config")
local util = require("dapui.util")

---@param client dapui.DAPClient
---@param send_ready fun()
return function(client, send_ready)
  local active
  local listen = client.on or client.listen
  local function expire()
    if active then
      send_ready()
    end
  end
  listen.continued(expire)
  listen.scopes(expire)
  local render_vars = require("dapui.components.variables")(client, send_ready)

  local function clear()
    active = nil
    render_vars.reset()
  end

  local function set_expression(expression, context)
    clear()
    active =
      { expression = expression, kind = context or "hover", owner = client.variables.context() }
    send_ready()
  end

  return {
    set_expression = set_expression,
    clear = clear,
    matches = function(expression, context)
      return active
        and active.expression == expression
        and active.kind == (context or "hover")
        and active.owner == client.variables.context()
    end,
    ---@param canvas dapui.Canvas
    render = function(canvas)
      local request = active
      if not request then
        return
      end
      local context = client.variables.context()
      if request.owner ~= context or not context.frame then
        canvas:write("Evaluation expired. Evaluate again to refresh.")
        return
      end
      canvas:guard(function()
        return request == active and request.owner == client.variables.context()
      end)
      local expression = request.expression
      if request.editing then
        canvas:set_prompt("> ", function(value)
          if canvas:current() then
            set_expression(value, request.kind)
          end
        end, { fill = expression })
      end
      -- Expansion, edits and window resizes only format the original reply.
      -- In particular a REPL evaluation can change the debuggee.
      if request.success == nil then
        request.success, request.body = pcall(
          client.request.evaluate,
          { expression = expression, context = request.kind, frameId = context.frame.id }
        )
        if request.kind == "repl" and context == client.variables.context() then
          -- Our own evaluate response is deliberately filtered out of client
          -- listeners. Invalidate snapshots even if the float closed meanwhile.
          client.variables.refresh(send_ready)
          request.owner = client.variables.context()
        end
      end
      if not canvas:current() then
        canvas.valid = false
        return
      end
      local success, hover_expr = request.success and request.body ~= nil, request.body
      local expanded = request.expanded
      local var_ref = success and (hover_expr.variablesReference or 0)

      if not success or var_ref > 0 then
        local prefix = config.icons[expanded and "expanded" or "collapsed"] .. " "
        canvas:write(prefix, { group = success and "DapUIDecoration" or "DapUIWatchesError" })
      end

      local first = canvas:length()
      canvas:write(expression)

      local value
      if not success then
        canvas:write(": ")
        value = util.format_error(hover_expr)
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
        canvas:write("\n")
      end
      for row = first, canvas:length() - 1 do
        local opts = { line = row }
        if success then
          canvas:add_mapping("expand", function()
            request.expanded = not request.expanded
            send_ready()
          end, opts)
          canvas:add_mapping("repl", util.partial(util.send_to_repl, expression), opts)
          canvas:add_mapping("watch", util.partial(util.send_to_watches, expression), opts)
          canvas:add_yank(value, expression, opts)
        end
        canvas:add_mapping("edit", function()
          render_vars.cancel_edit()
          request.editing = true
          send_ready()
        end, opts)
      end
      canvas.actions.expand_all = function()
        request.expanded = true
        send_ready()
      end
      canvas.actions.collapse_all = function()
        request.expanded = false
        send_ready()
      end

      if expanded and var_ref and var_ref > 0 then
        render_vars.render(canvas, expression, hover_expr, config.render.indent)
      end
      canvas:remove_line()
    end,
  }
end
