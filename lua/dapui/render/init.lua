-- Entry point for callers that need a canvas to build an element's buffer contents.
local M = {}

local canvas = require("dapui.render.canvas")

M.new_canvas = canvas.new

return M
