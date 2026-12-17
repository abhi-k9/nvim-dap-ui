local config = require("dapui.config")
local util = require("dapui.util")

---@class dapui.watches.Watch
---@field expression string
---@field expanded boolean

---@param client dapui.DAPClient
return function(client, send_ready)
  local listen = client.on or client.listen
  local render_vars = require("dapui.components.variables")(client, send_ready)
  local store = config.persist_watches and require("dapui.watch_store")
  local cwd, path, snapshot
  local watches, editing = {}, nil
  local revision = 0
  local owner, results, manual = nil, {}, {}
  local history = util.value_history()

  local function load(project)
    local list, source = store.load(project)
    -- Explicit reload of a broken file must not discard unsaved expressions.
    if not source and project == path then
      return false
    end
    watches, snapshot, path = list, source, project
    editing, results, manual = nil, {}, {}
    history = util.value_history()
    revision = revision + 1
    render_vars.reset()
    return source ~= nil
  end

  local function select_project()
    if not store then
      return
    end
    -- Window-local working directories do not change the shared watch list.
    local current = vim.fn.getcwd(-1, -1)
    if current == cwd then
      return
    end
    cwd = current
    local project = store.path(cwd)
    if project ~= path then
      load(project)
    end
  end

  local function reload()
    if not store then
      return false
    end
    cwd = vim.fn.getcwd(-1, -1)
    local ok = load(store.path(cwd))
    send_ready()
    return ok
  end

  local function changed(operation)
    revision = revision + 1
    if operation and snapshot then
      store.save(snapshot, watches, operation == "append")
    end
    send_ready()
  end

  local function add(value)
    select_project()
    if value and #value > 0 then
      watches[#watches + 1] = { expression = value, expanded = false }
      changed("append")
    end
  end

  local function edit(value, index)
    select_project()
    local watch = watches[index]
    if not watch then
      return
    end
    editing = nil
    if value and #value > 0 then
      -- Replace the entry so an in-flight result can never acquire a new label.
      results[watch], manual[watch] = nil, nil
      watches[index] = { expression = value, expanded = watch.expanded }
      render_vars.cancel_edit()
    end
    changed("edit")
  end

  local function remove(index)
    select_project()
    local watch = watches[index]
    if not watch then
      return
    end
    if watch == editing then
      editing = nil
    end
    render_vars.cancel_edit()
    results[watch], manual[watch] = nil, nil
    table.remove(watches, index)
    changed("remove")
  end

  local function toggle(index)
    select_project()
    local watch = watches[index]
    if not watch then
      return
    end
    watch.expanded = not watch.expanded
    changed()
  end

  local function reset()
    owner, results, manual = nil, {}, {}
    changed()
  end
  listen.scopes(send_ready)
  listen.continued(reset)
  listen.terminated(reset)
  listen.exited(reset)
  listen.disconnect(reset)

  local function refresh()
    select_project()
    -- A refresh should also re-read expanded children, even if the adapter
    -- reuses the same variable reference for a changed expression.
    client.variables.refresh(send_ready)
    owner, results, manual = client.variables.context(), {}, {}
    for _, watch in ipairs(watches) do
      manual[watch] = true
    end
    changed()
  end

  local function evaluate(context, watch)
    if not context.frame then
      return false, "No active frame"
    end
    if config.watch_refresh == "manual" and not manual[watch] then
      return false, "Refresh to evaluate"
    end
    -- Cache successes and failures alike. A redraw or a row action should
    -- never cause another evaluation of an unchanged expression at this stop.
    local cached = results[watch]
    if not cached then
      local target = results
      local ok, body = pcall(client.request.evaluate, {
        context = "watch",
        expression = watch.expression,
        frameId = context.frame.id,
      })
      cached = { success = ok and body ~= nil, body = body }
      target[watch] = cached
    end
    return cached.success, cached.body
  end

  local function render(canvas)
    select_project()
    local context = client.variables.context()
    if context ~= owner then
      owner, results, manual = context, {}, {}
    end
    local generation = revision
    local function current()
      select_project()
      return revision == generation and context == client.variables.context()
    end
    canvas:guard(current)
    canvas.actions.refresh = refresh
    local function set_all(expanded)
      for _, watch in ipairs(watches) do
        watch.expanded = expanded
      end
      changed()
    end
    canvas.actions.expand_all = function()
      set_all(true)
    end
    canvas.actions.collapse_all = function()
      set_all(false)
    end
    if editing then
      local index
      for i, watch in ipairs(watches) do
        if watch == editing then
          index = i
          break
        end
      end
      canvas:set_prompt("> ", function(value)
        if current() then
          edit(value, index)
        end
      end, { fill = editing.expression })
    else
      canvas:set_prompt("> ", function(value)
        if current() then
          add(value)
        end
      end)
    end
    if #watches == 0 then
      canvas:write("No Expressions\n", { group = "DapUIWatchesEmpty" })
      return
    end
    for i, watch in ipairs(watches) do
      local ok, response = evaluate(context, watch)
      if not current() then
        canvas.valid = false
        return
      end
      local first = canvas:length()
      local value, group
      canvas:write({
        {
          config.icons[watch.expanded and "expanded" or "collapsed"],
          group = ok and "DapUIWatchesValue" or "DapUIWatchesError",
        },
        " " .. watch.expression,
      })
      if ok then
        local type_name = util.render_type(response.type)
        if #type_name > 0 then
          canvas:write({ " ", { type_name, group = "DapUIType" } })
        end
        canvas:write(" = ")
        local previous = history(context, watch, response.result)
        group = previous and "DapUIModifiedValue" or "DapUIValue"
        value = util.with_previous(response.result, previous)
      else
        canvas:write(": ")
        group = "DapUIValue"
        value = util.format_error(response)
      end
      for _, line in ipairs(util.format_value(canvas:line_width(), value)) do
        canvas:write(line .. "\n", { group = group })
      end
      -- Both an expression and its result may span multiple rows.
      for row = first, canvas:length() - 1 do
        local opts = { line = row }
        canvas:add_mapping("remove", function()
          if current() then
            remove(i)
          end
        end, opts)
        canvas:add_mapping("edit", function()
          if current() then
            render_vars.cancel_edit()
            editing = watch
            changed()
          end
        end, opts)
        canvas:add_yank(ok and response.result or nil, watch.expression, opts)
        if ok then
          canvas:add_mapping("expand", function()
            if current() then
              toggle(i)
            end
          end, opts)
          canvas:add_mapping("repl", util.partial(util.send_to_repl, watch.expression), opts)
        end
      end
      if ok and watch.expanded and (response.variablesReference or 0) > 0 then
        render_vars.render(canvas, watch.expression, response, config.render.indent)
        if not canvas:current() then
          canvas.valid = false
          return
        end
      end
    end
  end

  return {
    add = add,
    edit = edit,
    remove = remove,
    expand = toggle,
    refresh = refresh,
    reload = reload,
    render = render,
    get = function()
      select_project()
      return vim.deepcopy(watches)
    end,
  }
end
