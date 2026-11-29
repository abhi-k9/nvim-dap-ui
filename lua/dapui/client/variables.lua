-- DAP variable references are meaningful only in the suspended session that
-- issued them. Keep responses and page offsets inside that lifetime.
return function(client)
  local active
  local redraw = {}
  local store = {}

  function store.context()
    local session = client.session
    local frame = session and session.current_frame
    if not active or active.session ~= session or active.frame ~= frame then
      active = { session = session, frame = frame, responses = {} }
    end
    return active
  end

  local function invalidate()
    active = nil
  end

  function store.refresh()
    invalidate()
    for _, callback in ipairs(redraw) do
      callback()
    end
  end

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
    client.listen[event](invalidate, { before = true })
  end
  client.listen.invalidated(store.refresh)
  for _, command in ipairs({ "setVariable", "setExpression" }) do
    client.listen[command](function(args)
      if not args.error then
        store.refresh()
      end
    end)
  end
  client.listen.evaluate(function(args)
    if args.request and args.request.context == "repl" then
      store.refresh()
    end
  end)

  -- Some adapters reject ranges or ignore them and return the entire list.
  -- Remember that outcome for this reference to avoid retrying every redraw.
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
    local ok, response =
      pcall(client.request.variables, { variablesReference = ref, start = start, count = count })
    if context ~= store.context() then
      return
    end
    if not ok or not response or not response.variables then
      if count then
        return store.read(context, ref)
      end
      return
    end
    local variables = response.variables
    if not count or #variables > count then
      responses.full = variables
      return variables, true
    end
    responses[key] = variables
    return variables, false
  end

  return store
end
