local config = require("dapui.config")
---@param client dapui.DAPClient
return function(client, send_ready)
  local listen = client.on or client.listen
  local render_vars = require("dapui.components.variables")(client, send_ready)
  local closed_scopes = {}

  ---@param scope dapui.types.Scope
  local function scope_prefix(scope)
    if scope.indexedVariables == 0 then
      return " "
    end
    return config.icons[closed_scopes[scope.name] and "collapsed" or "expanded"]
  end

  local snapshot
  listen.scopes(function(args)
    local session = client.session
    local frame = session and session.current_frame
    if not frame or not args.response or not args.response.scopes then
      return
    end
    if
      snapshot
      and snapshot.frame == frame
      and args.seq
      and snapshot.seq
      and args.seq < snapshot.seq
    then
      return
    end
    local scopes = args.response.scopes
    snapshot = { frame = frame, session = session, scopes = scopes, seq = args.seq }
    for _, scope in ipairs(scopes) do
      if scope.expensive then
        closed_scopes[scope.name] = true
      end
    end
    -- nvim-dap has already requested each inexpensive scope if it attached
    -- this exact list to the frame. Give those replies a chance to arrive.
    if frame.scopes == scopes then
      local pending = snapshot
      pending.waiting = true
      vim.defer_fn(function()
        if snapshot == pending and pending.waiting then
          pending.waiting = false
          send_ready()
        end
      end, 150)
    end
    send_ready()
  end)
  listen.variables(function(args)
    if not snapshot or not snapshot.waiting or not args.request then
      return
    end
    local ready = true
    for _, scope in ipairs(snapshot.scopes) do
      if not scope.expensive and not scope.variables then
        ready = false
      end
    end
    snapshot.waiting = not ready
    if ready then
      send_ready()
    end
  end)
  local function clear()
    snapshot = nil
    send_ready()
  end
  listen.terminated(clear)
  listen.exited(clear)
  listen.disconnect(clear)
  listen.continued(clear)

  return {
    ---@param canvas dapui.Canvas
    render = function(canvas)
      local context = client.variables.context()
      local frame = context.frame
      if not frame then
        return
      end
      local owner = snapshot
      local current = owner and owner.session == context.session and owner.frame == frame
      local scopes = current and owner.scopes or frame.scopes
      if not scopes then
        return
      end
      canvas:guard(function()
        return owner == snapshot and context == client.variables.context()
      end)
      local function set_all(closed)
        for _, scope in ipairs(scopes) do
          closed_scopes[scope.name] = closed
        end
        send_ready()
      end
      canvas.actions.expand_all = function()
        set_all(false)
      end
      canvas.actions.collapse_all = function()
        set_all(true)
      end
      for i, scope in ipairs(scopes) do
        if not current and scope.expensive and closed_scopes[scope.name] == nil then
          closed_scopes[scope.name] = true
        end
        client.variables.seed(context, scope.variablesReference, scope.variables)
        canvas:add_mapping("expand", function()
          closed_scopes[scope.name] = not closed_scopes[scope.name]
          send_ready()
        end)

        canvas:write({
          { scope_prefix(scope), group = "DapUIDecoration" },
          " ",
          { scope.name, group = "DapUIScope" },
          { ":\n" },
        })

        -- Rendering children issues a variables request on a cache miss.
        local waiting = current
          and owner.waiting
          and context.native
          and not scope.expensive
          and not scope.variables
        if not closed_scopes[scope.name] and not waiting then
          render_vars.render(canvas, scope.name, scope, config.render.indent)
        end

        if i < #scopes then
          canvas:write("\n")
        end
      end

      canvas:remove_line()
    end,
  }
end
