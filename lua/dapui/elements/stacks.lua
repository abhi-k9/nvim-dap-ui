local config = require("dapui.config")
local Canvas = require("dapui.render.canvas")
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

  local send_ready = util.create_render_loop(function()
    dapui.elements.stacks.render()
  end)

  local threads = require("dapui.components.threads")(client, send_ready)

  ---@nodoc
  function dapui.elements.stacks.render()
    local canvas = Canvas.new()
    -- A stackTrace reply can arrive after a frame change. The component signals
    -- this with false so an obsolete render never replaces the visible stack.
    if threads.render(canvas) == false then
      return
    end
    canvas:render_buffer(dapui.elements.stacks.buffer(), config.element_mapping("stacks"))
  end

  ---@nodoc
  dapui.elements.stacks.buffer = util.create_buffer("DAP Stacks", {
    filetype = "dapui_stacks",
  })

  return dapui.elements.stacks
end
