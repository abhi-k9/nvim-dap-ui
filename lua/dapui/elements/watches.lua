local util = require("dapui.util")
local config = require("dapui.config")
local render = require("dapui.render")

return function(client)
  local dapui = { elements = {} }

  ---@class dapui.elements.watches
  ---@toc_entry Watch Expressions
  ---@text
  --- Allows creation of expressions to watch the value of in the context of the
  --- current frame.
  --- This uses a prompt buffer for input. To enter a new expression, just enter
  --- insert mode and you will see a prompt appear. Press enter to submit.
  ---
  --- Enable persist_watches to save expressions in order per Git root (or global
  --- working directory outside Git). Restored watches start collapsed.
  --- Use :cd to change projects. :lcd and :tcd keep the current watch list.
  --- Expression text is stored under stdpath("state")/dapui/watches/.
  --- Concurrent additions merge in save order. Conflicting edits stay
  --- local. Copy them, inspect or repair the file named in the warning,
  --- then use |dapui.elements.watches.reload()| to read it again.
  ---
  --- The default "stop" mode evaluates visible expressions in the selected
  --- frame and caches their results until a stop, edit or invalidation.
  --- Set watch_refresh to "manual" to require gR or an explicit refresh.
  --- When editing multiline text, use \n for a line break and \\ for a
  --- literal backslash. Single-line edits are passed through unchanged.
  ---
  --- Mappings:
  ---
  --- - `expand`: Toggle showing the children of an expression.
  --- - `remove`: Remove the watched expression.
  --- - `edit`: Edit an expression or set the value of a child variable.
  --- - `repl`: Prefill the REPL with the expression.
  --- - `refresh`: Evaluate all watches in the current frame.
  dapui.elements.watches = {
    allow_without_session = true,
  }

  local watches =
    render.bind("watches", dapui.elements.watches, client, require("dapui.components.watches"))

  -- Recreate the group even when persistence is disabled so setup removes a
  -- DirChanged handler installed by an earlier configuration.
  local group = vim.api.nvim_create_augroup("DapUIWatchProject", { clear = true })
  if config.persist_watches then
    vim.api.nvim_create_autocmd(
      "DirChanged",
      { group = group, pattern = "global", callback = dapui.elements.watches.redraw }
    )
  end

  --- Evaluate visible watches again, including in manual mode.
  function dapui.elements.watches.refresh()
    watches.refresh()
  end

  --- Replace the current list with saved expressions, discarding local edits.
  --- Returns false if persistence is disabled or the file cannot be loaded.
  ---@return boolean
  function dapui.elements.watches.reload()
    return watches.reload()
  end

  --- Add a new watch expression
  ---@param expr? string
  function dapui.elements.watches.add(expr)
    if not expr then
      expr = util.get_current_expr()
    end
    watches.add(expr)
  end

  --- Change the chosen watch expression
  ---@param index integer
  ---@param new_expr string
  function dapui.elements.watches.edit(index, new_expr)
    watches.edit(new_expr, index)
  end

  --- Remove the chosen watch expression
  ---@param index integer
  function dapui.elements.watches.remove(index)
    watches.remove(index)
  end

  --- Get the current list of watched expressions
  ---@return dapui.elements.watches.Watch[]
  function dapui.elements.watches.get()
    return watches.get()
  end

  ---@class dapui.elements.watches.Watch
  ---@field expression string
  ---@field expanded boolean

  --- Toggle the expanded state of the chosen watch expression
  ---@param index integer
  function dapui.elements.watches.toggle_expand(index)
    watches.expand(index)
  end

  ---@nodoc
  dapui.elements.watches.buffer = util.create_buffer("DAP Watches", {
    filetype = "dapui_watches",
    omnifunc = "v:lua.require'dap'.omnifunc",
  })

  return dapui.elements.watches
end
