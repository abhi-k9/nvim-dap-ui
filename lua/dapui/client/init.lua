local dap = require("dap")
local nio = require("nio")
local util = require("dapui.util")
local types = require("dapui.client.types")

---@alias dap.Session Session

---@class dapui.DAPClient
---@field request dapui.DAPRequestsClient
---@field listen dapui.DAPEventListenerClient
---@field on dapui.DAPEventListenerClient Listeners scoped to the selected session and stop
---@field visible? fun(name: string): boolean
---@field session? dapui.SessionProxy
---@field lib dapui.DAPClientLib
---@field variables dapui.VariableStore Cache of variable responses for the current stop
---@field shutdown fun() Remove the nvim-dap listeners registered by this client
---@field breakpoints dapui.BreakpointsProxy

local next_client_id = 0

---@class dapui.SessionProxy
---@field closed? boolean
---@field current_frame? dapui.types.StackFrame
---@field _frame_set fun(frame: dapui.types.StackFrame)
---@field stopped_thread_id integer
---@field capabilities dapui.types.Capabilities
---@field threads table<integer, dapui.types.Thread>

-- Expose the session fields used by UI components. Method lookups below bind
-- the original session as self so callers can use client.session._frame_set(frame).
local proxied_session_keys = {
  closed = true,
  current_frame = true,
  _frame_set = true,
  stopped_thread_id = true,
  capabilities = true,
  threads = true,
}

---@return dapui.SessionProxy
local function create_session_proxy(source)
  -- LuaJIT weak-key tables do not break a value -> key cycle. A proxy can
  -- outlive its session in a hidden canvas, so it must not own the session.
  local backing = setmetatable({ source }, { __mode = "v" })
  return setmetatable({}, {
    __index = function(_, key)
      if not proxied_session_keys[key] then
        return nil
      end
      local session = backing[1]
      if not session then
        return
      end
      local value = session[key]
      if type(value) == "function" then
        return function(...)
          return value(session, ...)
        end
      end
      return value
    end,
  })
end

---@class dapui.client.BreakpointArgs
---@field condition? string
---@field hit_condition? string
---@field log_message? string

---@class dapui.BreakpointsProxy
---@field get fun(): table<integer, dapui.types.DAPBreakpoint[]>
---@field get_buf fun(bufnr: integer): dapui.types.DAPBreakpoint[]
---@field toggle fun(bufnr: integer, line: integer, args: dapui.client.BreakpointArgs)
---@field set fun(bufnr: integer, line: integer, args: dapui.client.BreakpointArgs)
---@field remove fun(bufnr: integer, line: integer)

---@return dapui.BreakpointsProxy
local function create_breakpoints_proxy(breakpoints, session_factory)
  local proxy = {}
  -- The breakpoint module updates editor state. An active adapter also needs
  -- the resulting set for this buffer after each edit.
  local function refresh(bufnr)
    local bps = breakpoints.get(bufnr)
    local session = session_factory()
    if session and not session.closed then
      session:set_breakpoints(bps)
    end
  end

  proxy.get = function()
    return breakpoints.get()
  end
  proxy.get_buf = function(bufnr)
    return breakpoints.get(bufnr)[bufnr] or {}
  end
  proxy.toggle = function(bufnr, line, args)
    breakpoints.toggle(args, bufnr, line)
    refresh(bufnr)
  end
  proxy.set = function(bufnr, line, args)
    breakpoints.set(args, bufnr, line)
    refresh(bufnr)
  end
  proxy.remove = function(bufnr, line)
    breakpoints.remove(bufnr, line)
    refresh(bufnr)
  end
  return proxy
end

local Error = function(err, args)
  local err_tbl = vim.tbl_extend("keep", err, args or {})
  err_tbl.traceback = debug.traceback("", 2)
  return setmetatable(err_tbl, {
    __tostring = function()
      local formatted = util.format_error(err)
      local message = ("DAP error: %s"):format(formatted)
      for name, value in pairs(args) do
        message = message
          .. ("\n%s: %s"):format(name, type(value) ~= "table" and value or vim.inspect(value))
      end
      return message .. err_tbl.traceback
    end,
  })
end

---@param session_factory fun(): dap.Session
---@return dapui.DAPClient
local function create_client(session_factory, breakpoints)
  breakpoints = breakpoints or require("dap.breakpoints")
  -- Sequence numbers restart in each session. Mark requests from this client
  -- so rendering in response to a debugger update cannot trigger itself again.
  local request_seqs = setmetatable({}, { __mode = "k" })
  local async_request = nio.wrap(function(command, args, cb)
    local session = session_factory()
    request_seqs[session] = request_seqs[session] or {}
    local pending = request_seqs[session]
    local seq = session.seq
    pending[seq] = true
    local function clear_request()
      pending[seq] = nil
      if next(pending) == nil and request_seqs[session] == pending then
        request_seqs[session] = nil
      end
    end
    local success, err = pcall(session.request, session, command, args, function(...)
      -- nvim-dap invokes its after-listeners after this callback. Keep the
      -- marker until both listener phases have finished to avoid feedback.
      vim.schedule(clear_request)
      cb(...)
    end)
    if not success then
      clear_request()
      error(err, 0)
    end
  end, 3)

  local request = setmetatable({}, {
    __index = function(_, command)
      return function(args)
        local err, body = async_request(command, args)
        if err then
          error(Error(err, { command = command, args = args }))
        end
        -- nvim-dap reports protocol failures via err. A successful body is optional.
        return body
      end
    end,
  })

  -- Multiple clients can be constructed within the same event-loop tick.
  next_client_id = next_client_id + 1
  local listener_prefix = "DAPClient" .. next_client_id .. ":"
  local listener_count = 0
  local listener_ids = {}
  -- The before/after command listeners both run when a response arrives.
  -- Record the next outgoing sequence at stop boundaries to reject late
  -- replies even when an adapter recycles frame IDs.
  local boundary = setmetatable({}, { __mode = "k" })
  -- Keep identity stable through A -> B -> A switches. Session IDs can be
  -- reused, and clearing global UI state on a switch loses paused sessions.
  local proxies = setmetatable({}, { __mode = "k" })
  local function proxy_for(session)
    if not session then
      return
    end
    if not proxies[session] then
      proxies[session] = create_session_proxy(session)
    end
    return proxies[session]
  end

  local function listen_for(selected)
    return setmetatable({}, {
      __index = function(_, event)
        return function(listener, opts)
          opts = opts or {}
          local listeners
          if opts.before then
            listeners = dap.listeners.before
          else
            listeners = dap.listeners.after
          end
          local listener_id = listener_prefix .. tostring(listener_count)
          listener_count = listener_count + 1
          -- nvim-dap prefixes event listener keys with event_ and uses the bare
          -- command for responses. The generated request table identifies commands.
          local is_event = not types.request[event]
          local key = is_event and "event_" .. event or event
          listener_ids[#listener_ids + 1] = { key, listener_id }

          local wrap = function(inner)
            listeners[key][listener_id] = function(session, ...)
              if selected and not opts.include_inactive and session ~= session_factory() then
                return
              end
              if inner(session, ...) then
                listeners[key][listener_id] = nil
              end
            end
          end

          -- A pane tracking several sessions needs the originating proxy,
          -- including when termination has already changed the selection.
          local function notify(session, ...)
            if opts.include_inactive then
              local payload = ...
              return listener(payload, proxy_for(session))
            end
            return listener(...)
          end
          if is_event then
            wrap(function(session, ...)
              if opts.boundary then
                boundary[session] = session.seq
              end
              return notify(session, ...)
            end)
          else
            wrap(function(session, err, body, req, req_seq)
              if (request_seqs[session] or {})[req_seq] then
                return
              end
              if selected then
                if req_seq and req_seq < (boundary[session] or 0) then
                  return
                end
                if
                  event == "scopes"
                  and req
                  and req.frameId
                  and (not session.current_frame or session.current_frame.id ~= req.frameId)
                then
                  return
                end
              end
              return notify(session, { error = err, response = body, request = req, seq = req_seq })
            end)
          end
        end
      end,
    })
  end

  local client = setmetatable({
    breakpoints = create_breakpoints_proxy(breakpoints, session_factory),
    request = request,
    listen = listen_for(false),
    on = listen_for(true),
    shutdown = function()
      for _, listener in ipairs(listener_ids) do
        dap.listeners.before[listener[1]][listener[2]] = nil
        dap.listeners.after[listener[1]][listener[2]] = nil
      end
    end,
  }, {
    __index = function(_, key)
      if key == "session" then
        return proxy_for(session_factory())
      end
    end,
  })
  for _, event in ipairs({ "initialized", "continued", "stopped" }) do
    client.listen[event](function() end, { before = true, boundary = true })
  end
  client.variables = require("dapui.client.variables")(client)
  client.lib = require("dapui.client.lib")(client)
  return client
end

return create_client
