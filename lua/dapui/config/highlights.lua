local M = {}

local control_hl_groups = {
  "DapUINormal",
  "DapUIPlayPause",
  "DapUIRestart",
  "DapUIStop",
  "DapUIUnavailable",
  "DapUIStepOver",
  "DapUIStepInto",
  "DapUIStepBack",
  "DapUIStepOut",
}

function M.setup()
  vim.cmd([[
  hi default link DapUINormal                  Normal
  hi default link DapUIVariable                Normal
  hi default link DapUIScope                   Identifier
  hi default link DapUIType                    Type
  hi default link DapUIValue                   Normal
  hi default link DapUIModifiedValue           Function
  hi default link DapUIDecoration              Identifier
  hi default link DapUIThread                  Identifier
  hi default link DapUIStoppedThread           Function
  hi default link DapUIFrameName               Normal
  hi default link DapUISource                  Define
  hi default link DapUILineNumber              LineNr
  hi default link DapUIFloatNormal             NormalFloat
  hi default link DapUIFloatBorder             Identifier
  hi default link DapUIWatchesEmpty            PreProc
  hi default link DapUIWatchesValue            Statement
  hi default link DapUIWatchesError            PreProc
  hi default link DapUIBreakpointsPath         Identifier
  hi default link DapUIBreakpointsInfo         Statement
  hi default link DapUIBreakpointsCurrentLine  CursorLineNr
  hi default link DapUIBreakpointsLine         DapUILineNumber
  hi default link DapUIBreakpointsDisabledLine Comment
  hi default link DapUICurrentFrameName        DapUIBreakpointsCurrentLine
  hi default link DapUIStepOver                Label
  hi default link DapUIStepInto                Label
  hi default link DapUIStepBack                Label
  hi default link DapUIStepOut                 Label
  hi default link DapUIStop                    PreProc
  hi default link DapUIPlayPause               Repeat
  hi default link DapUIRestart                 Repeat
  hi default link DapUIUnavailable             Comment
  hi default link DapUIWinSelect               Special
  hi default link DapUIEndofBuffer             EndofBuffer
  ]])

  -- NC groups are used for inactive windows. Match the corresponding winbar
  -- background so moving focus does not leave a patch behind each control.
  local bg = vim.api.nvim_get_hl(0, { name = "WinBar" }).bg
  local bgNC = vim.api.nvim_get_hl(0, { name = "WinBarNC" }).bg

  for _, hl_group in pairs(control_hl_groups) do
    local gui = vim.api.nvim_get_hl(0, { name = hl_group })
    -- if highlight group is cleared or invalid, skip
    if not vim.tbl_isempty(gui) then
      gui.default = true
      if gui.bg ~= bg then
        gui.bg = bg
        vim.api.nvim_set_hl(0, hl_group, gui)
      end
      gui.bg = bgNC
      vim.api.nvim_set_hl(0, hl_group .. "NC", gui)
    end
  end
end

vim.cmd([[
  augroup DAPUIRefreshHighlights
    autocmd!
    autocmd ColorScheme * lua require('dapui.config.highlights').setup()
  augroup END
]])

return M
