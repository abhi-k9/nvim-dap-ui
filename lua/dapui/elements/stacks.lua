local render = require("dapui.render")
local util = require("dapui.util")

return function(client)
  local dapui = { elements = {} }

  ---@class dapui.elements.stacks
  ---@toc_entry Threads and Stack Frames
  ---@text
  --- Lists threads and their frames with the stopped thread first. Select a frame
  --- and use the open mapping to jump to its source.
  ---
  --- Mappings:
  --- - `open`: Jump to a place within the stack frame.
  --- - `toggle`: Toggle displaying subtle frames
  dapui.elements.stacks = {}

  render.bind("stacks", dapui.elements.stacks, client, require("dapui.components.threads"))

  ---@nodoc
  dapui.elements.stacks.buffer = util.create_buffer("DAP Stacks", {
    filetype = "dapui_stacks",
  })

  return dapui.elements.stacks
end
