local util = require("dapui.util")
local render = require("dapui.render")

return function(client)
  local dapui = { elements = {} }

  ---@class dapui.elements.scopes
  ---@toc_entry Variable Scopes
  ---@text
  --- Expensive scopes start collapsed. Expanding or collapsing a scope applies
  --- across steps and frames in the current session. Each session has its own
  --- choices, including when switching between paused sessions. Matching uses
  --- the scope name, presentation hint and order among identical matches.
  ---
  --- Expand the Load more… row to display another page of children.
  --- The default is 100 children. A full adapter response is cached and
  --- paged locally. Set render.variable_page_size to 0 to show all children.
  --- Enable render.show_previous to include prior values on changed rows.
  --- Editing requires setExpression or setVariable support from the adapter.
  ---
  --- Mappings:
  --- - `edit`: Edit the value of a variable
  --- - `expand`: Toggle a scope or variable.
  --- - `expand_all`: Expand all scopes and one level of loaded children.
  --- - `collapse_all`: Collapse all scopes and their children.
  --- - `watch`: Add a variable with an evaluate name to Watches.
  --- - `repl`: Prefill the REPL with the evaluate name without submitting.
  dapui.elements.scopes = {}

  render.bind("scopes", dapui.elements.scopes, client, require("dapui.components.scopes"))

  ---@nodoc
  dapui.elements.scopes.buffer = util.create_buffer("DAP Scopes", {
    filetype = "dapui_scopes",
  })

  return dapui.elements.scopes
end
