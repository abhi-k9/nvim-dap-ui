local config = require("dapui.config")

-- DAP has no durable scope ID. A role follows the user across frames, even
-- when source ranges, counts and handles change. Identical siblings can only
-- be distinguished by occurrence within that role.
local function scope_keys(scopes)
  local counts, keys = {}, {}
  for i, scope in ipairs(scopes) do
    local role = vim.json.encode({ scope.name, scope.presentationHint or "" })
    counts[role] = (counts[role] or 0) + 1
    keys[i] = role .. counts[role]
  end
  return keys
end

---@param client dapui.DAPClient
return function(client, send_ready)
  local listen = client.on or client.listen
  local render_vars = require("dapui.components.variables")(client, send_ready)
  local sessions = setmetatable({}, { __mode = "k" })
  local all_sessions = { include_inactive = true }

  local function state_for(session)
    if not sessions[session] then
      sessions[session] =
        { closed = {}, children = {}, frames = setmetatable({}, { __mode = "k" }) }
    end
    return sessions[session]
  end

  local function redraw(session)
    if session == client.session then
      send_ready()
    end
  end

  listen.scopes(function(args, session)
    session = session or client.session
    local frame = session and session.current_frame
    if not frame or args.error or not args.response or not args.response.scopes then
      return
    end
    local state = state_for(session)
    local previous = state.frames[frame]
    if state.ended or (previous and args.seq and previous.seq and args.seq <= previous.seq) then
      return
    end
    local scopes = args.response.scopes
    local snapshot = { scopes = scopes, seq = args.seq, keys = scope_keys(scopes) }
    state.frames[frame] = snapshot
    -- nvim-dap has already requested each inexpensive scope if it attached
    -- this exact list to the frame. Give those replies a chance to arrive.
    if frame.scopes == scopes then
      for _, scope in ipairs(scopes) do
        if not scope.expensive and not scope.variables then
          snapshot.waiting = true
          vim.defer_fn(function()
            if
              sessions[session] == state
              and state.frames[frame] == snapshot
              and snapshot.waiting
            then
              snapshot.waiting = false
              redraw(session)
            end
          end, 150)
          break
        end
      end
    end
    redraw(session)
  end, all_sessions)

  listen.variables(function(args, session)
    session = session or client.session
    local state = sessions[session]
    local snapshot = state and state.frames[session.current_frame]
    if not snapshot or not snapshot.waiting or not args.request then
      return
    end
    for _, scope in ipairs(snapshot.scopes) do
      if not scope.expensive and not scope.variables then
        return
      end
    end
    snapshot.waiting = false
    redraw(session)
  end, all_sessions)

  -- nvim-dap writes frame.scopes before our after-listener can reject a
  -- late response. Only fall back to that field when attaching mid-stop.
  local function new_stop(session)
    local state = state_for(session)
    state.frames = setmetatable({}, { __mode = "k" })
    state.tracking = true
  end
  listen.stopped(function(event, session)
    session = session or client.session
    if not session then
      return
    end
    -- A different thread can stop without replacing the selected frame.
    if
      event
      and event.threadId
      and session.stopped_thread_id
      and event.threadId ~= session.stopped_thread_id
    then
      return
    end
    new_stop(session)
  end, { before = true, include_inactive = true })
  listen.continued(function(_, session)
    session = session or client.session
    if session and not session.current_frame then
      new_stop(session)
    end
    redraw(session)
  end, all_sessions)
  local function finish(_, session)
    session = session or client.session
    if not session then
      return
    end
    -- An exited debuggee may still have a frame until termination. Keep the
    -- console available without resurrecting stale scope handles on redraw.
    sessions[session] = { ended = true, frames = {} }
    redraw(session)
  end
  listen.initialized(function(_, session)
    session = session or client.session
    if sessions[session] and sessions[session].ended then
      sessions[session] = nil
    end
  end, all_sessions)
  listen.terminated(finish, all_sessions)
  listen.exited(finish, all_sessions)
  listen.disconnect(finish, all_sessions)

  return {
    ---@param canvas dapui.Canvas
    render = function(canvas)
      local context = client.variables.context()
      local frame, session = context.frame, context.session
      if not frame or not session then
        return
      end
      local state = state_for(session)
      if state.ended then
        return
      end
      local owner = state.frames[frame]
      local scopes = owner and owner.scopes or (not state.tracking and frame.scopes)
      if not scopes then
        return
      end
      canvas:guard(function()
        return sessions[session] == state
          and state.frames[frame] == owner
          and context == client.variables.context()
      end)

      local keys = owner and owner.keys or scope_keys(scopes)
      local function set_all(closed)
        for _, key in ipairs(keys) do
          state.closed[key] = closed
        end
        if closed then
          state.children = {}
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
        local key = keys[i]
        -- Only user choices are stored. False is a deliberate expansion,
        -- while nil follows the latest adapter-provided cost.
        local closed = state.closed[key]
        if closed == nil then
          closed = scope.expensive == true
        end
        canvas:add_mapping("expand", function()
          state.closed[key] = not closed
          send_ready()
        end)
        local icon = config.icons[closed and "collapsed" or "expanded"]
        if scope.indexedVariables == 0 and scope.namedVariables == 0 then
          icon = " "
        end
        canvas:write({
          { icon, group = "DapUIDecoration" },
          " ",
          { scope.name, group = "DapUIScope" },
          { ":\n" },
        })
        local waiting = owner
          and owner.waiting
          and context.native
          and not scope.expensive
          and not scope.variables
        if not closed and not waiting then
          client.variables.seed(context, scope.variablesReference, scope.variables)
          render_vars.render(canvas, key, scope, config.render.indent, state.children)
          if not canvas:current() then
            return
          end
        end
        if i < #scopes then
          canvas:write("\n")
        end
      end
      canvas:remove_line()
    end,
  }
end
