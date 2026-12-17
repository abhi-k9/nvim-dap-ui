local render = require("dapui.render")
local util = require("dapui.util")

---@param client dapui.DAPClient
---@nodoc
return function(client)
  local dapui = { elements = {} }

  ---@class dapui.elements.breakpoints
  ---@toc_entry Breakpoints
  ---@text
  --- Lists source breakpoints, including disabled entries and rejection
  --- messages from the adapter. Pending edits follow the original sign or
  --- disabled anchor as lines move. Restart the edit after a replacement,
  --- a buffer rename, a change of debugger session or another setup call.
  ---
  --- Set persist_breakpoints to true to save positions, conditions, log
  --- messages and enabled state for each file in the project. Files are
  --- restored when opened. State lives under stdpath("state")/dapui/breakpoints/.
  --- On a save conflict, copy local edits and check the file in the warning.
  --- Reopen the source in a fresh editor before reapplying those edits.
  ---
  --- Mappings:
  --- - `open`: Jump to the location the breakpoint is set
  --- - `edit`: Edit a condition, hit condition or log message. Empty input clears
  ---   the field.
  --- - `remove`: Delete an enabled or disabled breakpoint.
  --- - `toggle`: Enable/disable the selected breakpoint
  dapui.elements.breakpoints = {
    allow_without_session = true,
  }

  render.bind(
    "breakpoints",
    dapui.elements.breakpoints,
    client,
    require("dapui.components.breakpoints")
  )

  ---@nodoc
  dapui.elements.breakpoints.buffer = util.create_buffer("DAP Breakpoints", {
    filetype = "dapui_breakpoints",
  })

  return dapui.elements.breakpoints
end
