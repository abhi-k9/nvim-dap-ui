local nio = require("nio")
-- DAP variable references are meaningful only in the suspended session that
-- issued them. Renderers keep the context table as an identity token across
-- requests. Continuing execution invalidates it even if the next frame has the same ID.
---@class dapui.VariableContext
---@field session? dapui.SessionProxy
---@field frame? dapui.types.StackFrame
---@field pending table<string, nio.control.Event>
---@field native boolean Whether nvim-dap scope snapshots are still valid
---@field responses table<integer, table<string, dapui.types.Variable[]>> Pages grouped by DAP reference

---@param client dapui.DAPClient
---@return dapui.VariableStore
return function(client)
  local listen = client.on or client.listen
  ---@type dapui.VariableContext?
  local active
  local redraw = {}
  local dirty = setmetatable({}, { __mode = "k" })
  ---@class dapui.VariableStore
  local store = {}

  ---@return dapui.VariableContext
  function store.context()
    local session = client.session
    local frame = session and session.current_frame
    if not active or active.session ~= session or active.frame ~= frame then
      active = {
        session = session,
        frame = frame,
        responses = {},
        pending = {},
        native = not dirty[frame],
      }
    end
    return active
  end

  local function invalidate()
    local previous = active
    active = nil
    if previous then
      for _, event in pairs(previous.pending) do
        event.set()
      end
    end
  end

  -- A component that explicitly requests fresh data can schedule its own
  -- redraw once its local state is ready, avoiding a second evaluation.
  function store.refresh(requester)
    invalidate()
    -- nvim-dap leaves the original scope snapshot on the frame after edits.
    local context = store.context()
    context.native = false
    if context.frame then
      dirty[context.frame] = true
    end
    for _, callback in ipairs(redraw) do
      if callback ~= requester then
        callback()
      end
    end
  end

  ---@param callback fun() Request a redraw after cached values change
  function store.on_refresh(callback)
    redraw[#redraw + 1] = callback
  end

  for _, event in ipairs({
    "initialized",
    "continued",
    "stopped",
    "terminated",
    "exited",
    "disconnect",
  }) do
    -- A hidden panel may still hold A's last context while B is selected.
    -- Drop it if A resumes in the background, without invalidating B.
    listen[event](function(_, session)
      if active and (not session or session == active.session) then
        invalidate()
      end
    end, { before = true, include_inactive = true })
  end
  listen.invalidated(store.refresh)
  for _, command in ipairs({ "setVariable", "setExpression" }) do
    listen[command](function(args)
      if not args.error then
        store.refresh()
      end
    end)
  end
  listen.evaluate(function(args)
    if args.request and args.request.context == "repl" then
      store.refresh()
    end
  end)

  function store.seed(context, ref, variables)
    if context.native and variables and not context.responses[ref] then
      context.responses[ref] = { full = variables }
    end
  end

  -- Some adapters reject ranges or ignore them and return the entire list.
  -- Remember that outcome for this reference to avoid retrying every redraw.
  ---@param context dapui.VariableContext
  ---@param ref integer DAP variablesReference for the parent
  ---@param start? integer Zero-based offset of the first child
  ---@param count? integer Requested page length
  ---@return dapui.types.Variable[]? children Absent for a stale context or failed full request
  ---@return boolean? full True when children contains the whole collection
  function store.read(context, ref, start, count)
    if context ~= store.context() then
      return
    end
    local responses = context.responses[ref] or {}
    context.responses[ref] = responses
    if responses.full then
      return responses.full, true
    end
    local key = count and (start .. ":" .. count) or "full"
    if responses[key] then
      return responses[key], false
    end
    local id = ref .. "/" .. key
    local pending = context.pending[id] or context.pending[ref .. "/full"]
    if pending then
      pending.wait()
      if context == store.context() then
        if responses.full then
          return responses.full, true
        end
        return responses[key], false
      end
      return
    end
    pending = nio.control.event()
    context.pending[id] = pending
    local ok, response =
      pcall(client.request.variables, { variablesReference = ref, start = start, count = count })
    local variables, full
    if context == store.context() then
      if ok and response and response.variables then
        variables = response.variables
        full = not count or #variables > count
        responses[full and "full" or key] = variables
      elseif count then
        variables, full = store.read(context, ref)
      end
    end
    context.pending[id] = nil
    pending.set()
    return variables, full
  end

  return store
end
