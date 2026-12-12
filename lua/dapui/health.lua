local M = {}

-- Keep :checkhealth usable even when requiring dapui itself would fail.
function M.check()
  local health = vim.health
  health.start("nvim-dap-ui")
  if vim.fn.has("nvim-0.12") == 0 then
    health.error("Neovim 0.12.0 or newer is required")
  else
    health.ok("Neovim " .. tostring(vim.version()))
  end
  for module, repo in pairs({ dap = "mfussenegger/nvim-dap", nio = "nvim-neotest/nvim-nio" }) do
    local ok, result = pcall(require, module)
    if ok then
      health.ok(repo .. " loaded")
    else
      health.error("Could not load " .. repo .. ": " .. tostring(result))
    end
  end
  local ui = package.loaded.dapui
  if not ui or not ui.elements.watches then
    health.info("Call require('dapui').setup() before opening a layout")
    return
  end
  local config = require("dapui.config")
  for _, key in ipairs({ "layouts", "compact_layouts" }) do
    for i, layout in ipairs(config[key] or {}) do
      for _, entry in ipairs(layout.elements) do
        if not ui.elements[entry.id] then
          health.warn(("%s[%d] references unregistered element %s"):format(key, i, entry.id))
        end
      end
    end
  end
  if
    config.controls.enabled
    and config.controls.element ~= ""
    and not ui.elements[config.controls.element]
  then
    health.warn("Unknown controls element " .. config.controls.element)
  end
  if config.persist_watches or config.persist_breakpoints then
    local path = vim.fn.stdpath("state") .. "/dapui"
    local dir = path
    while not vim.uv.fs_stat(dir) and vim.fs.dirname(dir) ~= dir do
      dir = vim.fs.dirname(dir)
    end
    if vim.fn.filewritable(dir) == 2 then
      health.ok("Project state directory: " .. path)
    else
      health.warn("Cannot write project state under " .. dir)
    end
  end
  health.info(
    "Configured " .. #config.layouts .. " layouts, watch refresh mode " .. config.watch_refresh
  )
end

return M
