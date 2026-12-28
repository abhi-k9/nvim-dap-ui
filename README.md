# nvim-dap-ui

Inspect variables, watches, stack frames and breakpoints alongside your source
while debugging with [nvim-dap](https://github.com/mfussenegger/nvim-dap).

This fork adds paged variables, project watch and breakpoint persistence,
manual watch refresh, previous values, row filters and a session picker.
It supports Neovim **0.12.x and 0.13.x**.

![preview](https://user-images.githubusercontent.com/24252670/191198389-a1321363-c0f1-4ff1-b663-ab1350d2b393.png)

To work on the plugin, start with the [contributor setup and code walkthrough](CONTRIBUTING.md).

## Installation

The minimum Neovim version for this UI is 0.12.0. For a new installation,
use 0.13.x or the latest 0.12 patch and check the
[nvim-dap version requirements](https://github.com/mfussenegger/nvim-dap#installation)
for the release you install.

Install this fork (`abhi-k9/nvim-dap-ui`) alongside nvim-dap and nvim-nio.

With Neovim's built-in package manager, add this before setup.

```lua
vim.pack.add({
  "https://github.com/mfussenegger/nvim-dap",
  "https://github.com/nvim-neotest/nvim-nio",
  "https://github.com/abhi-k9/nvim-dap-ui",
})
```

For [lazy.nvim](https://github.com/folke/lazy.nvim), use this plugin spec.

```lua
{ "abhi-k9/nvim-dap-ui", dependencies = {"mfussenegger/nvim-dap", "nvim-neotest/nvim-nio"} }
```

## Quick start

After configuring a [debug adapter](https://github.com/mfussenegger/nvim-dap/wiki/Debug-Adapter-installation),
call `setup()` once and add the mappings you want.

```lua
local dap, ui = require("dap"), require("dapui")
ui.setup()

vim.keymap.set("n", "<F5>", dap.continue, { desc = "Start or continue debugging" })
vim.keymap.set("n", "<leader>db", dap.toggle_breakpoint, { desc = "Toggle breakpoint" })
vim.keymap.set("n", "<leader>du", ui.toggle, { desc = "Toggle debug UI" })
vim.keymap.set("n", "<leader>ds", ui.select_session, { desc = "Choose debug session" })
vim.keymap.set({ "n", "x" }, "<leader>de", function() ui.eval() end, { desc = "Evaluate" })
```

Set a breakpoint, press `<F5>`, then open the UI. In Scopes, press `<CR>` to
expand an object. Press `w` on a variable to watch it, or `yv` to copy its
untruncated value. Use `:checkhealth dapui` to check the setup.

For LuaLS completions, add `"nvim-dap-ui"` to the library list in
[lazydev.nvim](https://github.com/folke/lazydev.nvim).

The default icons use [codicons](https://github.com/microsoft/vscode-codicons).
If your terminal shows empty boxes, use a font with those glyphs or
set `icons` and `controls.icons` when calling `setup()`.

## Configuration

The default sidebar contains Scopes, Breakpoints, Stacks and Watches. The
bottom tray contains the nvim-dap REPL and integrated terminal. Each pane
is an **element** and each group of splits is a **layout**. See
`:help dapui.setup()` for the complete defaults.

### Pane shortcuts

| Keys | Action | Where to use it |
| --- | --- | --- |
| `<CR>` or double-click | `expand` | Toggle a tree row or load another page |
| `zR` / `zM` | `expand_all` / `collapse_all` | Expand all loaded branches by one level or collapse the tree |
| `yv` / `ye` | `yank` / `yank_expression` | Copy a raw value or expression to the selected register |
| `g/` | `filter` | Filter loaded rows in Scopes, Watches, Stacks, Breakpoints or an evaluation float |
| `gR` | `refresh` | Re-evaluate Watches |
| `e` | `edit` | Edit a variable, expression or breakpoint |
| `o` | `open` | Jump to a frame or breakpoint |
| `d` | `remove` | Remove a watch or breakpoint |
| `r` | `repl` | Prefill the REPL without executing |
| `t` | `toggle` | Toggle a breakpoint or show subtle frames |
| `w` | `watch` | Add the evaluate name or hover expression to Watches |
| `q` / `<Esc>` | `close` | Close the focused float |

Filters match plain text without regard to case. Submit an empty filter to
reset. For example, `require("dapui").filter("stacks", "worker")` keeps
matching rows. Use `ui.filter("stacks", "")` to clear it. Filtering leaves the
underlying tree and page limits intact. Repeat `zR` to descend another level,
including when objects refer back to themselves.

Override a single action with `mappings` or use `element_mappings` to change
one pane. Pass an empty list to unbind an action. Combine the options below
in your existing `setup()` call.

```lua
require("dapui").setup({
  mappings = { yank = "gy" },
  element_mappings = { watches = { remove = "D" } },
  render = { variable_page_size = 50, show_previous = true },
  persist_watches = true,
  persist_breakpoints = true,
  watch_refresh = "manual",
})
```

### Variable Scopes

![image](https://user-images.githubusercontent.com/24252670/126842891-c5175f13-5eb7-4d0a-9dae-620c4d31448a.png)

Element ID: `scopes`

Scopes marked expensive by the adapter (such as Registers in some debuggers)
start collapsed. Press `<CR>` on a scope to toggle it. The UI remembers your
choices across steps, frame changes and panel reopenings in that session.
Switching back to a paused session restores its choices. A new session starts
with the adapter defaults. Collapsed expensive scopes are only fetched when
you expand them in a visible pane.

The UI matches scopes by name and presentation hint. Duplicate matches follow
their order in the adapter's list, even when frame IDs or variable handles change.

Mappings:

- `edit`: Edit the value of a variable
- `expand`: Toggle showing any children of variable.
- `repl`: Prefill the REPL with the variable’s evaluate name.
- `watch`: Add the variable’s evaluate name to Watches.

Large collections open in pages of 100 children. Use the expand mapping on
**Load more…** to fetch another page. Set `render.variable_page_size` to change
the page size or to `0` to show every child. If an adapter rejects ranges,
the UI retries without a range. If it returns the entire collection, the UI
pages that response locally. Sorting applies to the loaded portion.

A visible pane reuses nvim-dap's scope data when available. Concurrent reads of
the same page share a request. Stepping, changing frames, editing a value or
receiving an invalidation refreshes the applicable cache. With
`render.show_previous = true`, changed values include their previous value
within the session. The default is `false`.

Press `e` on a variable, change the prefilled text and press Enter. The adapter
must support `setExpression` with an evaluate name or `setVariable` on its
parent. For multiline edits the prompt encodes line breaks as `\n` and
backslashes as `\\`. Single-line edits pass through unchanged.

### Threads and Stack Frames

![image](https://user-images.githubusercontent.com/24252670/126843106-5dce09dc-49d0-4aaa-ba98-fd8f17b31414.png)

Element ID: `stacks`

The Stacks pane groups frames by thread and shows the stopped thread first.
Use `o` on a frame to jump to its source. Press `t` on a thread or one of
its frames to show or hide frames the adapter marks as subtle.

Adapters with many threads may spend time fetching missing stacks at each
stop. Set `stacks_request_limit = 10` in `setup()` to skip those extra requests
when the session has more than ten threads. Thread names and available frames
remain visible. Use `0` to disable all fallback requests or omit the option
to keep the default unlimited behavior. This does not limit nvim-dap itself.

Stacks and Breakpoints use literal source names. For example, stopping in
`sample[1].lua` leaves the breakpoint in `sample1.lua` unhighlighted.
Navigation reuses a loaded file with unsaved edits. If an adapter supplies
a positive source reference, it supplies the content even when the frame
also names a local path.

Mappings:

- `open`: Jump to a place within the stack frame.
- `toggle`: Toggle displaying [subtle](https://microsoft.github.io/debug-adapter-protocol/specification#Types_StackFrame) frames

Use `require("dapui").select_session()` to choose a running or paused session,
including a child session. Pass a numeric session ID to select it directly.
The visible panes follow the new session.

### Watch Expressions

![image](https://user-images.githubusercontent.com/24252670/126843390-4e1575d8-9d7d-4f43-8680-094cfe9eae63.png)

Element ID: `watches`

In Watches, enter Insert mode, type an expression and press Enter. Use `e`
on the expression to change it. On an expanded child, `e` edits the variable
in the running program. Press `d` on an expression to remove it.

The default `watch_refresh = "stop"` evaluates visible watches once for the
current frame and caches the results until the next stop, frame change, edit
or invalidation. Hidden panes wait until opened. For costly expressions or
ones with side effects, set `watch_refresh = "manual"` and press `gR` or call
`require("dapui").elements.watches.refresh()` when you want to evaluate.

Set `persist_watches = true` to restore expressions in order at the next
startup. The project is the nearest Git root above Neovim’s global working
directory, or that directory outside Git. Use `:cd` to switch lists. `:lcd`
and `:tcd` keep the same list. Only expressions are stored, in
`stdpath("state")/dapui/watches/`. Restored watches start collapsed.

When two editors only append watches, the next save keeps both additions in
save order, including duplicates. The editor that merges them also shows
the new rows. Index-based edits and removals require an unchanged file.

### Breakpoints

![image](https://user-images.githubusercontent.com/24252670/126843577-361645e4-6265-40eb-86dc-d6607512a15e.png)

Element ID: `breakpoints`

Disabled breakpoints follow their source lines as you edit. If an adapter
rejects a breakpoint, its message appears under the row.

Edits follow the original breakpoint if its line moves during a prompt. If
you replace it, rename its buffer, switch debuggers or rerun setup, start
the edit again on the current row. You can also edit without a session.

Mappings:

- `open`: Jump to the location the breakpoint is set
- `toggle`: Enable/disable the selected breakpoint
- `remove`: Delete an enabled or disabled breakpoint
- `edit`: Choose the condition, hit condition, or log message to edit. On a
  detail row, edit that field directly. Submit an empty value to clear a field
  or cancel to keep the current value. Editing preserves the enabled state.

Set `persist_breakpoints = true` to save line numbers, enabled state,
conditions and log messages under `stdpath("state")/dapui/breakpoints/`.
Each file has its own record under its Git root or containing directory.
Changes in this pane are saved immediately. Changes made through nvim-dap
are saved on file write, unload, setup or normal exit. Reopening a file
restores its breakpoints and keeps existing ones on occupied lines.

### Recovering project state

Both persistence options default to `false`. State files contain plain text.
Keep them private if expressions or conditions include sensitive data.

Saves use a short-lived lock and an atomic rename. If another writer changes
or deletes the file, the UI refuses conflicting saves. It also leaves malformed
files alone. A warning names the path. Copy local edits before switching
projects, reloading or closing Neovim.

- **Watches** — Inspect the file and repair or move it if needed. Run
  `:lua require("dapui").elements.watches.reload()` to discard local changes
  and read the file again. A missing file loads an empty list. If the file
  is unreadable, the current list stays in memory. Reapply your edits.
- **Breakpoints** — Review the saved positions and conditions, then reopen
  the source in a fresh editor and reapply your edits. Use only one plugin
  to persist breakpoints.
- **Busy lock** — Retry after the other writer finishes. If a crash left an
  empty `.lock` directory beside the JSON file, remove that directory only
  after all editors using the file have exited.
Corrupt files produce a warning and are left untouched.

### REPL

Element ID: `repl`

The REPL provided by nvim-dap.

### Console

Element ID: `console`

The console window used by nvim-dap for the integrated terminal.

After `:bunload`, reopening the console creates a fresh buffer. When a
second integrated terminal starts in an occupied console, the split shows
the new job and the original terminal stays available via `:ls!`. If output
is missing, check whether the adapter uses the integrated terminal or
sends output to the REPL. Try a program that explicitly flushes stdout.
The console can only display bytes the process has written.

## Usage

```lua
local ui = require("dapui")
ui.open()
ui.close()
ui.toggle()
```

To change one layout, pass its 1-based index in your configured `layouts` list.
For example, the default sidebar is layout 1 and the bottom tray is layout 2.

```lua
require("dapui").open({ layout = 1 })
require("dapui").toggle({ layout = 2 })
```

### Resizing panels

With `restore_layout = true` (the default), opening or closing a file tree
keeps the sidebar at its preferred width and divides the remaining tray
space between the REPL and console. Fixed sizes use cells. Fractional sizes
follow the editor grid until you adjust the panel yourself.

Use `:vertical resize 48` in the sidebar or drag its inner border.
You can also address a split from another window. Resize the divider
between panes to change their proportions. These choices last across
toggles. Use `require("dapui").open({ reset = true })` to restore the
configured sizes. On small screens Neovim can temporarily clamp them.

Automatic resizing leaves closed panes alone. Use `open()` to restore a
missing pane. Integrations that temporarily call `close()` can use
`open({ restore = true })` to keep individual panes hidden. Set
`restore_layout = false` if another plugin manages split sizes.

Panel operations also respect a neighboring sidebar's live width. Use
`:setlocal winfixwidth` in each window of a stacked sidebar. A horizontal
tool sharing a column with a flexible file follows the file's width. Use
`:setlocal winfixheight` to preserve the tool's height. A grid of fixed
windows with internal dividers keeps Neovim's native sizing. This protection applies during open, close and toggle
even when automatic panel restoration is off.

### Temporarily hiding panels

Use `dapui.suspend()` around a session save. It closes the debugger
splits and returns a function that restores visible panes in their
original tabs, including the focused pane. The debuggee keeps running.

```lua
local resume = require("dapui").suspend()
local ok, err = pcall(vim.cmd.mksession, { args = { "Session.vim" }, bang = true })
resume()
if not ok then error(err) end
```

For separate save hooks, keep the function until completion, including a
failed or cancelled save. Discard it on shutdown. It runs at most once.
A newer open, close, toggle, suspension, setup, compact layout change or
debug session switch cancels it. Closed tabs stay closed. Floating windows
and the debuggee's lifetime remain independent of this operation.

### Compact layouts

To switch automatically on resize, set `compact_layouts`. The default threshold
is 100 columns. If all layouts are open, all replacement layouts open too.
A partially open UI restores matching indices. Omit `compact_layouts` to keep
the same arrangement at every width.

```lua
require("dapui").setup({
  compact_width = 100,
  compact_layouts = {
    { position = "bottom", size = 10, elements = { "scopes", "watches" } },
  },
})
```

Positions are `left`, `right`, `top` or `bottom`. Use a positive integer for
a fixed layout size or a fraction between 0 and 1 for a proportional size.
Bare element names split space equally. Explicit element sizes are fractions
that add up to 1. An invalid layout index is rejected before windows change.

### Window lifecycle

If you wipe the buffer that hosts the debug toolbar (the REPL by default),
call `dapui.open()` in the same callback to restore it. The plugin rebinds
the controls to the replacement buffer and preserves the focused editor window.

You can use nvim-dap events to open and close the windows automatically (`:help dap-extensions`)

```lua
local dap, dapui = require("dap"), require("dapui")
dap.listeners.before.attach.dapui_config = function()
  dapui.open()
end
dap.listeners.before.launch.dapui_config = function()
  dapui.open()
end
dap.listeners.before.event_terminated.dapui_config = function()
  dapui.close()
end
dap.listeners.before.event_exited.dapui_config = function()
  dapui.close()
end
```

### Floating Elements

For elements that are not opened in the tray or sidebar, you can open them in a
floating window.

![image](https://user-images.githubusercontent.com/24252670/126844102-8789effb-4276-4599-afe6-a074b019c38d.png)

```lua
require("dapui").float_element("scopes", { enter = true })
```

If you do not provide an element ID, you will be queried to select one.

The optional settings include the following keys:

- `width: number` Width of the window
- `height: number` Height of the window
- `enter: boolean` Enter the floating window
- `position: string` Position of floating window. `center` or `nil`

Call the same function again while the window is open and the cursor will jump
to the floating window. The REPL will automatically jump to the floating
window on open.

### Evaluate Expression

With a debug session paused at a frame, evaluate an expression in a hover window.

```lua
local dapui = require("dapui")
dapui.eval("total") -- Send this expression to the adapter.
```

To evaluate text from your source buffer, add this mapping to your configuration:

```lua
vim.keymap.set({ "n", "x" }, "<M-k>", function()
  require("dapui").eval()
end, { desc = "Evaluate debugger expression" })
```

In Normal mode the mapping uses the expression under the cursor (`<cexpr>`).
In characterwise Visual mode (`v`), select in either direction, then press
`<M-k>`. Evaluation follows Neovim’s `'selection'` setting, keeps whole UTF-8
characters, and preserves line breaks. The adapter determines which expressions
its language accepts.

With the default `"hover"` context, adapters may reject expressions with side
effects. Use `ui.eval("bump()", { context = "repl" })` only when you intend
to run code. The UI reuses the result while expanding or resizing the float.
Closing it discards the request state. Reopening a sidebar never reruns it.

Evaluate the same expression again to focus its open hover window. See
`:help dapui.eval()` for window sizing and the adapter’s evaluation context.

![image](https://user-images.githubusercontent.com/24252670/126844454-691d691c-4550-46fe-89dc-25e1e9681545.png)

## Troubleshooting

- **No scopes or watches** — Pause in a frame and check the selected session.
  In manual mode press `gR`. Clear any row filter with `g/` and Enter.
- **An edit fails** — Check the adapter's capabilities. Some variables lack an
  evaluate name. The REPL action requires a usable expression.
- **A pane is empty** — Run `:checkhealth dapui`. Confirm that element IDs
  match registered names. Register custom elements with `ui.register_element`.
- **A layout or render setting is rejected** — Page size and indentation must
  be non-negative integers. `max_value_lines` must be positive. Use
  `max_type_length = 0` to hide types or `-1` to leave them untrimmed.
- **State does not load** — Read `:messages` and check the permissions and
  JSON file under `:echo stdpath('state')`. Back up a damaged file before
  repairing it, then call `setup()` again.
