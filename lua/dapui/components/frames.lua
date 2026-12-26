local config = require("dapui.config")
local util = require("dapui.util")

---@param client dapui.DAPClient
return function(client)
  return {
    ---@async
    ---@param canvas dapui.Canvas
    render = function(canvas, thread_id, show_subtle, indent, fetched_frames, fetch)
      if not client.session then
        return
      end

      local threads = client.session.threads

      if not threads or not threads[thread_id] then
        return
      end

      local thread = threads[thread_id]
      -- Prefer frames supplied by nvim-dap. Keep our fallback on the render
      -- context so invalidating it never modifies nvim-dap's thread state.
      local frames = thread.frames or (thread.stopped and fetched_frames[thread])
      if not frames and fetch then
        local success, response = pcall(client.request.stackTrace, { threadId = thread_id })
        frames = success and response and response.stackFrames
        if frames and thread.stopped then
          fetched_frames[thread] = frames
        end
      end
      if not frames then
        return
      end

      -- Filter the view after fetching so toggling subtle frames can reuse
      -- the complete stack for this stop.
      if not show_subtle then
        frames = vim.tbl_filter(function(frame)
          return frame.presentationHint ~= "subtle"
        end, frames)
      end

      local current_frame = client.session and client.session.current_frame
      local current_frame_id = current_frame and current_frame.id

      for _, frame in ipairs(frames) do
        local is_current = frame.id == current_frame_id
        canvas:write(string.rep(" ", is_current and math.max(0, indent - 1) or indent))

        if is_current then
          canvas:write(config.icons.current_frame .. " ")
        end

        canvas:write(
          frame.name,
          { group = is_current and "DapUICurrentFrameName" or "DapUIFrameName" }
        )
        canvas:write(" ")

        if frame.source ~= nil then
          local file_name = frame.source.name or frame.source.path or "<unknown>"
          local source_name = util.pretty_name(file_name)
          canvas:write(source_name, { group = "DapUISource" })
        end

        if frame.line ~= nil then
          canvas:write(":")
          canvas:write(frame.line, { group = "DapUILineNumber" })
        end
        canvas:add_mapping("open", function()
          require("nio").run(util.partial(client.lib.jump_to_frame, frame, true))
        end)
        canvas:write("\n")
      end

      canvas:remove_line()
    end,
  }
end
