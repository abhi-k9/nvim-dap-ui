local config = require("dapui.config")
local util = require("dapui.util")
local partial = util.partial
local nio = require("nio")

---@param client dapui.DAPClient
---@param send_ready function
return function(client, send_ready)
  -- Expansion and value highlighting follow a displayed path across stops.
  -- Page limits and pending edits belong to the current frame's references.
  local default_expansion = {}
  local page_context
  local limits = {}
  local previous_size
  client.variables.on_refresh(send_ready)

  ---@type fun(value: string) | nil
  local prompt_func
  ---@type string | nil
  local prompt_fill
  local history = util.value_history()

  local function reference_prefix(expanded, variable)
    if variable.variablesReference == 0 then
      return " "
    end
    return config.icons[expanded and "expanded" or "collapsed"]
  end

  -- Even an adapter that rejects ranges may return tens of thousands of
  -- children. Cache the response once, and bound row construction locally.
  local function slice(list, limit)
    if #list > limit then
      return vim.list_slice(list, 1, limit), true
    end
    return list, false
  end

  local function children(context, parent, limit, page_size)
    local ref = parent.variablesReference
    local total = (parent.indexedVariables or 0) + (parent.namedVariables or 0)
    if parent.indexedVariables == nil and parent.namedVariables == nil then
      -- Some adapters omit both counts. A short page then signals the end.
      total = math.huge
    end
    if page_size <= 0 then
      return client.variables.read(context, ref) or {}
    end
    if total <= page_size then
      return slice(client.variables.read(context, ref) or {}, limit)
    end
    local children = {}
    while #children < math.min(limit, total) do
      local count = math.min(page_size, total - #children)
      local page, full = client.variables.read(context, ref, #children, count)
      if full then
        return slice(page, limit)
      end
      if not page then
        return children
      end
      -- A server that honors count but ignores start repeats its first page.
      if #children > 0 and page[1] and children[1].name == page[1].name then
        return slice(client.variables.read(context, ref) or {}, limit)
      end
      vim.list_extend(children, page)
      if #page < count then
        if total ~= math.huge then
          return slice(client.variables.read(context, ref) or children, limit)
        end
        return children
      end
    end
    return children, #children < total
  end

  local function render(canvas, parent_path, parent, indent, expansion)
    -- Scopes supply a session-local tree. Page limits, edits and values still
    -- follow the shorter-lived variable context, even when a handle is reused.
    local expanded_children = expansion or default_expansion
    if not canvas:current() then
      return
    end
    local context = client.variables.context()
    if page_context ~= context then
      page_context, limits = context, {}
      prompt_func, prompt_fill = nil, nil
    end
    if prompt_func then
      canvas:set_prompt("> ", prompt_func, { fill = prompt_fill })
    end
    indent = indent or 0
    local page_size = config.render.variable_page_size
    if page_size ~= previous_size then
      previous_size, limits = page_size, {}
    end
    local limit = limits[parent_path] or page_size
    local variables, more = children(context, parent, limit, page_size)
    if context ~= client.variables.context() or not canvas:current() then
      canvas.valid = false
      return
    end
    if config.render.sort_variables then
      -- Preserve adapter order in the shared cache for subsequent page reads.
      variables = vim.list_slice(variables)
      table.sort(variables, config.render.sort_variables)
    end
    if not canvas.expandable then
      canvas.expandable = {}
      local expand, collapse = canvas.actions.expand_all, canvas.actions.collapse_all
      canvas.actions.expand_all = function()
        -- One visible level per invocation bounds work on cyclic objects.
        for path in pairs(canvas.expandable) do
          expanded_children[path] = true
        end
        if expand then
          expand()
        else
          send_ready()
        end
      end
      canvas.actions.collapse_all = function()
        for key in pairs(expanded_children) do
          expanded_children[key] = nil
        end
        if collapse then
          collapse()
        else
          send_ready()
        end
      end
    end
    for _, variable in ipairs(variables) do
      local var_path = parent_path .. "\0" .. variable.name
      if variable.variablesReference > 0 then
        canvas.expandable[var_path] = true
      end

      canvas:write({
        string.rep(" ", indent),
        { reference_prefix(expanded_children[var_path], variable), group = "DapUIDecoration" },
        " ",
        { variable.name, group = "DapUIVariable" },
      })

      local var_type = util.render_type(variable.type)
      if #var_type > 0 then
        canvas:write({ " ", { var_type, group = "DapUIType" } })
      end

      local previous = history(context, var_path, variable.value)
      local var_group = previous and "DapUIModifiedValue" or "DapUIValue"
      local function add_var_line(line)
        if variable.variablesReference > 0 then
          canvas:add_mapping("expand", function()
            expanded_children[var_path] = not expanded_children[var_path]
            send_ready()
          end)
        end
        canvas:add_yank(variable.value, variable.evaluateName)
        if variable.evaluateName then
          canvas:add_mapping("repl", partial(util.send_to_repl, variable.evaluateName))
          canvas:add_mapping("watch", partial(util.send_to_watches, variable.evaluateName))
        end
        canvas:add_mapping("edit", function()
          prompt_func = function(new_value)
            nio.run(function()
              prompt_func = nil
              prompt_fill = nil
              if context == client.variables.context() then
                client.lib.set_variable(parent.variablesReference, variable, new_value)
              end
              send_ready()
            end)
          end
          prompt_fill = variable.value
          send_ready()
        end)
        canvas:write(line .. "\n", { group = var_group })
      end

      if #(variable.value or "") > 0 then
        canvas:write(" = ")
        local value_start = canvas:line_width()
        local value = util.with_previous(variable.value, previous)

        for _, line in ipairs(util.format_value(value_start, value)) do
          add_var_line(line)
        end
      else
        add_var_line(variable.value)
      end

      if expanded_children[var_path] and variable.variablesReference ~= 0 then
        render(canvas, var_path, variable, indent + config.render.indent, expanded_children)
      end
    end
    if more then
      canvas:add_mapping("expand", function()
        if context == client.variables.context() then
          limits[parent_path] = limit + page_size
          send_ready()
        end
      end)
      canvas:write(string.rep(" ", indent) .. "Load more…\n", { group = "DapUIDecoration" })
    end
  end

  return {
    render = render,
    reset = function()
      default_expansion, limits = {}, {}
      history = util.value_history()
      prompt_func, prompt_fill = nil, nil
    end,
    cancel_edit = function()
      prompt_func, prompt_fill = nil, nil
    end,
  }
end
