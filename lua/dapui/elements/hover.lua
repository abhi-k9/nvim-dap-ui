local util = require("dapui.util")
local render = require("dapui.render")

return function(client)
  local dapui = { elements = {} }

  ---@class dapui.elements.hover
  ---@toc_entry Evaluation Float
  ---@text
  --- Use |dapui.eval()| to evaluate in the selected frame. Press e on the
  --- expression to edit it, w to add a watch or r to prefill the REPL.
  --- Expanding children reuses the result. After a frame change or variable
  --- invalidation, evaluate again to obtain fresh references.
  dapui.elements.hover = {}

  local hover =
    render.bind("hover", dapui.elements.hover, client, require("dapui.components.hover"))

  ---@nodoc
  dapui.elements.hover.buffer = util.create_buffer("DAP Hover", {
    filetype = "dapui_hover",
  })

  dapui.elements.hover.matches = hover.matches
  dapui.elements.hover.on_close = function()
    hover.clear()
    -- Drop the last expression, its prompt and the callbacks retained by the
    -- buffer before this scratch buffer is reused by the next evaluation.
    dapui.elements.hover.render()
  end

  ---@nodoc
  function dapui.elements.hover.set_expression(expression, context)
    hover.set_expression(expression, context)
  end

  return dapui.elements.hover
end
