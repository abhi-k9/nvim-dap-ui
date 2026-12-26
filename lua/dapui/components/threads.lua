local config = require("dapui.config")
local frame_renderer = require("dapui.components.frames")

---@param client dapui.DAPClient
---@param send_ready function
return function(client, send_ready)
  local listen = client.on or client.listen
  ---@type dapui.types.Thread[] | nil
  local _threads, owner_session, latest_seq

  -- nvim-dap owns the thread table for each session. A new table, frame or
  -- execution event ends the lifetime of any fallback stackTrace responses.
  local context
  local function invalidate()
    context = nil
  end
  listen.stopped(invalidate)
  listen.continued(function()
    invalidate()
    if not client.session or not client.session.current_frame then
      send_ready()
    end
  end)
  listen.thread(invalidate)
  listen.invalidated(function()
    invalidate()
    send_ready()
  end)
  listen.threads(function(args)
    if args.error or not args.response then
      return
    end
    if owner_session == client.session and latest_seq and args.seq and args.seq < latest_seq then
      return
    end
    invalidate()
    latest_seq = args.seq
    _threads = args.response.threads
    owner_session = client.session
  end)
  listen.scopes(send_ready)

  local on_exit = function()
    _threads, owner_session = nil, nil
    invalidate()
    send_ready()
  end
  listen.terminated(on_exit)
  listen.exited(on_exit)
  listen.disconnect(on_exit)

  -- This component owns redraws for the whole stack, including its frame rows.
  local render_frames = frame_renderer(client)
  local subtle_threads = {}
  return {
    ---@param canvas dapui.Canvas
    render = function(canvas, indent)
      -- In case threads are wiped during render
      local session = client.session
      if not session then
        return
      end
      local threads = session == owner_session and _threads or session.threads
      if not threads or not session.current_frame then
        return
      end

      local frame, session_threads = session.current_frame, session.threads
      if
        not context
        or context.session ~= session
        or context.frame ~= frame
        or context.threads ~= session_threads
      then
        context = { session = session, frame = frame, threads = session_threads, frames = {} }
      end
      local owner = context
      -- Count the session map once per render, including sparse thread IDs.
      local limit = config.stacks_request_limit
      local fetch = not limit or vim.tbl_count(session_threads or {}) <= limit
      -- stackTrace can yield. Check ownership after each thread before the
      -- caller publishes this canvas or we request another thread's frames.
      local function current()
        local active = client.session
        return context == owner
          and active == session
          and active.current_frame == frame
          and active.threads == session_threads
      end
      canvas:guard(current)
      indent = indent or 0

      ---@param thread dapui.types.Thread
      local function render_thread(thread, match_group)
        local first_line = canvas:length()

        canvas:write({ { thread.name, group = match_group }, ":\n" })

        render_frames.render(
          canvas,
          thread.id,
          subtle_threads[thread.id] or false,
          indent + config.render.indent,
          owner.frames,
          fetch
        )

        local last_line = canvas:length()

        -- Toggling on any frame row changes the filter for its owning thread.
        for line = first_line, last_line, 1 do
          canvas:add_mapping("toggle", function()
            subtle_threads[thread.id] = not subtle_threads[thread.id]
            send_ready()
          end, { line = line })
        end

        canvas:write("\n\n")
        return current()
      end

      local stopped_thread_id = session.stopped_thread_id

      for _, thread in pairs(threads) do
        if thread.id == stopped_thread_id and not render_thread(thread, "DapUIStoppedThread") then
          return false
        end
      end
      for _, thread in pairs(threads) do
        if thread.id ~= stopped_thread_id and not render_thread(thread, "DapUIThread") then
          return false
        end
      end

      return true
    end,
  }
end
