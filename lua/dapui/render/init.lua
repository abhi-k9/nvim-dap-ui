local Canvas = require("dapui.render.canvas")
local config = require("dapui.config")
local util = require("dapui.util")
local M = { new_canvas = Canvas.new }

-- Each pane owns one long-lived component. Redraws build a disposable canvas
-- so async work never partially overwrites the previous rows or mappings.
function M.bind(name, element, client, create)
  local function visible()
    return not client.visible or client.visible(name)
  end
  local ready = util.create_render_loop(function()
    element.render()
  end, visible)
  element.redraw = ready
  local filter = Canvas.filterable(element, ready)
  local component = create(client, ready)
  element.dispose = component.dispose
  function element.render()
    local canvas = Canvas.new()
    if component.render(canvas) == false or not canvas:current() then
      return
    end
    filter(canvas)
    canvas:render_buffer(element.buffer(), config.element_mapping(name))
  end
  return component
end

return M
