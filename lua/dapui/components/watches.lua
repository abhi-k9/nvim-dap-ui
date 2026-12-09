local config = require("dapui.config")
local util = require("dapui.util")

local partial = util.partial

---@class dapui.watches.Watch
---@field expression string
---@field expanded boolean

---@param client dapui.DAPClient
return function(client, send_ready)
  local running = false
  client.listen.scopes(function()
    running = true
    send_ready()
  end)
  local on_exit = function()
    running = false
    send_ready()
  end

  client.listen.terminated(on_exit)
  client.listen.exited(on_exit)
  client.listen.disconnect(on_exit)

  ---@type dapui.watches.Watch[]
  local watches = {}
  local editing
  local rendered_exprs = {}
  local rendered_step = client.lib.step_number()
  local render_vars = require("dapui.components.variables")(client, send_ready)

  local cwd, path, writable
  local store = config.persist_watches and require("dapui.watch_store")

  local function select_project()
    if not store then
      return
    end
    -- Use the global cwd so switching windows with their own :lcd keeps the
    -- same project watch list.
    local current = vim.fn.getcwd(-1, -1)
    if current == cwd then
      return
    end
    cwd = current
    local project_path = store.path(cwd)
    if project_path ~= path then
      path = project_path
      watches, writable = store.load(path)
      rendered_exprs, editing = {}, nil
      render_vars.cancel_edit()
    end
  end

  local function save()
    if store and writable ~= false then
      store.save(path, watches)
    end
  end

  local function add_watch(value)
    select_project()
    if #value > 0 then
      watches[#watches + 1] = {
        expression = value,
        expanded = false,
      }
      save()
      send_ready()
    end
  end

  local function edit_expr(new_value, index)
    select_project()
    local watch = index and watches[index] or editing
    editing = nil
    if watch and #new_value > 0 then
      watch.expression = new_value
      save()
    end
    send_ready()
  end

  local function remove_expr(expr_i)
    select_project()
    if watches[expr_i] == editing then
      editing = nil
    end
    table.remove(watches, expr_i)
    save()
    send_ready()
  end

  local function toggle_expression(expr_i)
    select_project()
    watches[expr_i].expanded = not watches[expr_i].expanded
    send_ready()
  end

  return {
    add = add_watch,
    edit = edit_expr,
    remove = remove_expr,
    get = function()
      select_project()
      return vim.deepcopy(watches)
    end,
    expand = toggle_expression,
    ---@param canvas dapui.Canvas
    render = function(canvas)
      select_project()
      if not editing then
        canvas:set_prompt("> ", add_watch)
      else
        canvas:set_prompt("> ", edit_expr, { fill = editing.expression })
      end

      if vim.tbl_count(watches) == 0 then
        canvas:write("No Expressions\n", { group = "DapUIWatchesEmpty" })
        return
      end
      local frame_id = client.session
        and client.session.current_frame
        and client.session.current_frame.id
      local context = client.variables.context()
      local step = client.lib.step_number()
      for i, watch in ipairs(watches) do
        local success, evaluated
        if running then
          success, evaluated = pcall(
            client.request.evaluate,
            { context = "watch", expression = watch.expression, frameId = frame_id }
          )
        else
          success, evaluated = false, { message = "No active session" }
        end
        -- evaluate can yield while the frame changes or the watch is removed.
        -- Discard the canvas before it installs mappings for the old row.
        if context ~= client.variables.context() or watch ~= watches[i] then
          canvas.valid = false
          return
        end
        local prefix = config.icons[watch.expanded and "expanded" or "collapsed"]

        canvas:write({
          { prefix, group = success and "DapUIWatchesValue" or "DapUIWatchesError" },
          " " .. watch.expression,
        })

        local value = ""
        if not success then
          watch.expanded = false
          canvas:write(": ")
          value = util.format_error(evaluated)
        else
          local eval_type = util.render_type(evaluated.type)
          if #eval_type > 0 then
            canvas:write({ " ", { eval_type, group = "DapUIType" } })
          end
          canvas:write(" = ")
          value = evaluated.result
        end
        local val_start = canvas:line_width()
        local var_group

        if not success or rendered_exprs[i] == evaluated.result then
          var_group = "DapUIValue"
        else
          var_group = "DapUIModifiedValue"
        end

        for _, line in ipairs(util.format_value(val_start, value)) do
          canvas:write(line, { group = var_group })
          canvas:add_mapping("remove", partial(remove_expr, i))
          canvas:add_mapping("edit", function()
            render_vars.cancel_edit()
            editing = watch
            send_ready()
          end)
          if success then
            canvas:add_mapping("expand", partial(toggle_expression, i))
            canvas:add_mapping("repl", partial(util.send_to_repl, watch.expression))
          end
          canvas:write("\n")
        end

        local var_ref = success and evaluated.variablesReference or 0
        if watch.expanded and var_ref > 0 then
          render_vars.render(canvas, watch.expression, evaluated, config.render.indent)
        end
        if rendered_step ~= step then
          rendered_exprs[i] = evaluated.result
        end
      end
      if rendered_step ~= step then
        rendered_step = step
      end
    end,
  }
end
