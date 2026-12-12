-- nvim-dap stores editor breakpoints in this form. The breakpoint component
-- translates these fields to nvim-dap options when restoring a disabled line.

---nvim-dap internal representation of a breakpoint
---@class dapui.types.DAPBreakpoint
---@field line integer
---@field condition? string
---@field logMessage? string
---@field hitCondition? string
---@field state? dapui.types.DAPBreakpointState
---@field mark? integer Source extmark while this breakpoint is disabled

---@class dapui.types.DAPBreakpointState
---@field verified boolean If true, the breakpoint could be set (but not necessarily at the desired location).
---@field message? string A message about the state of the breakpoint. This is shown to the user and can be used to explain why a breakpoint could not be verified.
