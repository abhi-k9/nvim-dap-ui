# Contributing

Keep fixes focused and include a regression test that fails before the change.
Use the existing Lua style and explain non-obvious lifecycle or compatibility
requirements in comments. Avoid changing debugger behavior solely to accommodate
a test double; mocks should reflect the nvim-dap API they represent.

## Running tests

The tests use Neovim, [plenary.nvim](https://github.com/abhi-k9/plenary.nvim),
[nvim-dap](https://github.com/mfussenegger/nvim-dap), and
[nvim-nio](https://github.com/nvim-neotest/nvim-nio). No debug adapter is required.
Install or clone these dependencies before running the suite; the test runner
does not download them or load your Neovim configuration.

For a first checkout, run these commands in the directory where you keep plugins.
They require Git, Bash, and Neovim 0.12.x or 0.13.x on your `PATH`. The workflow
defines tests on 0.12.0 (the minimum), 0.12.7, and 0.13.0.

```sh
git clone https://github.com/abhi-k9/nvim-dap-ui.git
# Use fresh directories and the revisions from the test matrix.
git init -q plenary.nvim
git -C plenary.nvim fetch -q --depth 1 https://github.com/abhi-k9/plenary.nvim.git 8404d4fbc389a6d70f809dc5998b794b0bc227ab
git -C plenary.nvim checkout -q --detach FETCH_HEAD
git init -q nvim-nio
git -C nvim-nio fetch -q --depth 1 https://github.com/nvim-neotest/nvim-nio.git edcc181a875301dd21840189aa2f2f9ad69fc172
git -C nvim-nio checkout -q --detach FETCH_HEAD
git init -q nvim-dap
git -C nvim-dap fetch -q --depth 1 https://github.com/mfussenegger/nvim-dap.git 844fb68fb8716fb85e68e133668f4f195ac7aa5f
git -C nvim-dap checkout -q --detach FETCH_HEAD
cd nvim-dap-ui
./scripts/test tests/unit/elements/scopes_spec.lua
./scripts/test tests/unit/scope_sessions_spec.lua
```

By default, the test init looks for dependencies beside the nvim-dap-ui checkout:

```text
plugins/
  nvim-dap-ui/
  nvim-dap/
  nvim-nio/
  plenary.nvim/
```

Dependencies in Neovim's standard package directories also work. For a plugin
manager or another checkout location, set `DAPUI_TEST_DEPS` to the parent directory
containing the three dependency directories. For example:

```sh
export DAPUI_TEST_DEPS="$HOME/.local/share/nvim/lazy"
```

Run the suite or one test file:

```sh
./scripts/test
./scripts/test tests/unit/controls_spec.lua
```

Test paths are relative to the repository root, or absolute. The script can be
invoked from another working directory. Both forms use `tests/init.vim` and return
a nonzero status for test failures, setup errors, or a failing Neovim process.
Standard output and standard error are retained in the console output.

Use `NVIM` to select another Neovim executable when checking compatibility:

```sh
NVIM=/path/to/nvim ./scripts/test
```

## Follow a value into the Scopes pane

1. Start with `dapui.setup()`. It creates a client for the active nvim-dap
   session, passes it to each element, and gives the window layouts functions
   that resolve each element's current buffer. [Plugin entry point](lua/dapui/init.lua)
2. The client filters responses by session, stop sequence and selected frame.
   Both nvim-dap listener phases run when a reply arrives. The `before`
   listener runs before the request callback. The `after` listener sees its
   updates. Use `client.on` for UI events or `client.listen` to observe every
   session. For per-session state, `client.on` with `include_inactive = true`
   also passes the originating session proxy and retains response checks.
   In tests use `client.emit` to model requests sent by nvim-dap.
   [Client listeners](lua/dapui/client/init.lua) · [Mocks](lua/dapui/tests/mocks.lua)
3. The scopes component reuses nvim-dap's inexpensive scope snapshots and
   keeps explicit expansion choices per session. Adapter references and
   response snapshots expire at stop boundaries. The first visible redraw
   starts a worker.
   Redraws coalesce while a request is in flight. The variable store shares
   pending page reads, and caches full replies for adapters without paging.
   [Scope snapshots](lua/dapui/components/scopes.lua) · [Shared renderer](lua/dapui/render/init.lua) · [Variable cache](lua/dapui/client/variables.lua)
4. A canvas guard checks the frame and project again before publishing and
   before invoking a mapping. Highlights use byte columns, while floating
   window sizes use screen cells. The renderer keeps the unchanged prefix
   of the buffer and replaces the callback table even when all text matches.
   [Canvas](lua/dapui/render/canvas.lua) · [Variable rows](lua/dapui/components/variables.lua)

Try changing the highlight used for a scope name and rerunning the focused
spec above. Its assertions show both the buffer text and the highlight ranges
that Neovim receives. [Scopes spec](tests/unit/elements/scopes_spec.lua)

## Reproducing stale debugger edits

Run `./scripts/test tests/unit/breakpoint_ownership_spec.lua` to hold the
Breakpoints pane's picker and input callbacks while signs move or change.
Run `./scripts/test tests/unit/project_store_spec.lua` for two embedded
Neovim editors sharing a disposable project and state directory. RPC calls
ensure both editors load the same file before the first mutation.

## Where to make a change

| If you are changing | Start here |
| --- | --- |
| What a pane displays or what a row action does | [Components](lua/dapui/components) implement the interactions. [Elements](lua/dapui/elements) expose the buffers and public methods. |
| Adapter requests or session state | [Client](lua/dapui/client) wraps nvim-dap. A request can yield while the user changes frames or continues execution. The variable cache and stack renderer check that a reply still belongs to the current stop. |
| Splits, floating windows, or the debugger toolbar | [Windows](lua/dapui/windows) owns placement and sizing. [Controls](lua/dapui/controls.lua) binds the toolbar to the buffer that hosts it. |
| Defaults, key bindings, or highlight groups | [Configuration](lua/dapui/config) normalizes user settings and defines the default highlight links. |
| Test fixtures | [Test helpers](lua/dapui/tests) supply adapter responses and inspect real Neovim buffers. [Unit specs](tests/unit) include element, client, and window examples. |
| Help text or protocol types | [Help generation](scripts/gendocs.lua) reads triple-dash annotations from the public modules. Use ordinary two-dash comments for implementation notes. [Type generation](scripts/generate_types) produces [protocol declarations](lua/dapui/client/types.lua) from the Debug Adapter Protocol schema. |

### Following a layout resize

Start with [the resize specs](tests/unit/windows/resize_spec.lua). A layout
owns a set of window and buffer IDs in one tab. A sidebar owns its width
and divides its height. A tray owns its height and divides its width.
[WindowLayout](lua/dapui/windows/layout.lua) keeps the configured values
for reset and separate preferences for later opens. Compact and normal
layouts keep their own preferences. A new setup discards both.

[The resize controller](lua/dapui/windows/resize.lua) compares the last
observed geometry with the live grid and split tree. Neovim reports which
windows changed, without identifying the command that changed them.

1. WinNew, WinClosed, WinResized, VimResized and TabEnter queue one scheduled
   pass. WinClosed runs before Neovim distributes the space. Remember the
   affected tab even if a split opens and closes in one turn. Invalidate
   the tab on entry too. A temporary change to the tab line can leave
   panes smaller even after the original grid returns.
2. Read every layout before writing any sizes. A new tree or grid, or a
   moving outer border, invalidates the previous geometry. Read the first
   and last split positions because the tab line can claim a row without
   changing the terminal dimensions. Restore areas in configuration
   order so the outer sidebar leaves the tray its new width. A change in
   total space along the divided axis only requires redistributing the panes.
3. On a stable tree and grid, a change at the inner edge sets a preferred
   size. A divider movement at constant total space sets new proportions.
   This includes addressed commands and drags from a neighboring split.
   Simultaneous structural and manual changes are ambiguous. The structural
   change takes precedence. A minimum-sized panel can stay collapsed until
   the next layout change without replacing its preferred size.
4. [Split sizing](lua/dapui/windows/splits.lua) moves internal separators
   in screen order. It skips unchanged borders and leaves incomplete groups
   alone. Explicit panel operations also preserve the proportions and fixed
   sizes of a surviving flat row or column of editors. Never resolve
   element getters while measuring. They can create buffers and windows.
5. Record the actual result, including rounding and clamping, separately
   from preferences. A WinResized from those writes then has nothing to do.
   The automatic path never opens panels, renders elements or requests
   adapter data. A synchronous open, close or toggle consumes queued work
   before mutating windows. The guard and command height are restored on
   failure. Setup and VimLeavePre invalidate queued callbacks.

Run `./scripts/test tests/unit/windows/resize_spec.lua` to check a failing
callback, a same-turn close, partial layouts and tab ownership. For an
attached UI, open both default layouts at 120 columns with one file.
Open and close a 32-column left split. The sidebar, file and console should
return to 40, 79 and 39 columns with their original window IDs.

### Protecting adjacent editor columns

Closing the tray first can leave the debugger sidebar next to a fixed
column. When the sidebar closes, Neovim can give that column all 40 cells
and the separator. A 32-column explorer then occupies 73 columns.

For explicit operations, [the window manager](lua/dapui/windows/init.lua)
captures the current tab and tabs with open debugger panels. It restores
editor sizes before the controller records its next observation, even if
the operation failed. A replacement setup invalidates the old snapshot.
Setup and compact mode also use this path to close existing layouts.

1. Remove the debugger window IDs from each split tree. A row divides
   width. A column stacks windows that share one width.
2. Save the live width of each independent fixed child of a row. A stack
   qualifies when all its members set `winfixwidth`. One window can move
   its shared border. Skip a fixed grid with its own vertical dividers.
   Repeat on the other axis for `winfixheight`. A bottom tool can then
   keep its height while its width follows the file above it.
3. After the operation, check the tab, membership, buffers and fixed
   options again. A surviving column can be restored even if a different
   editor changed buffers. Leave unrelated tabs and floats alone.
4. Discard the operation's snapshot. A manual adjustment or a clamped
   width becomes the next starting point.

By the time VimResized runs, both a tray and its neighbor may have lost
rows. The controller keeps one observation of fixed sizes per visible
debugger tab. On a stable grid and split tree, WinResized captures fixed
sizes immediately. A second UI request can change the screen dimensions
before the scheduled callback processes a manual adjustment.
The controller uses that observation only when the grid changes and
the split tree is unchanged. Sometimes the grid grows before WinResized
itself. Neovim gives extra columns to the last flexible split or, when
all are fixed, to the last split. The controller can therefore read the
current widths of earlier fixed columns before repair. It keeps the
saved height and the last column’s saved width to avoid recording a
resize imposed by the grid.

A structural edit uses the live sizes just before repair. Both paths
check window and buffer identities before writing and record the actual
sizes afterward. A divider-only repair leaves editor splits alone.

Run `./scripts/test tests/unit/windows/columns_spec.lua` to exercise
partial closes, inactive tabs, failure cleanup and replacement buffers.

### Temporarily closing layouts

For console changes, run `./scripts/test tests/unit/elements/console_spec.lua`
and `./scripts/test tests/unit/ui_lifecycle_spec.lua`. Check the first PTY
is still loaded after a second request and that the managed split follows
the new buffer. A hidden or unloaded console may have no active window.

`dapui.suspend()` records only splits still displaying the layout's buffer
in its owning tab. It saves a focused pane by position because reopening
creates new window IDs. For a regular editor, both the window and buffer
must survive. The normal close path commits any pending manual resize
and remembers omitted panes. This keeps size ownership in one place.

The caller holds the restore function. DAP UI keeps an identity token
so any later explicit layout operation can cancel it. A session change
also cancels it, even if focus returns to the same session. Check the
layout list as well because compact mode can replace it without setup.

The function consumes its saved tabs before the first callback can
re-enter. It opens inner layouts first with `nvim_win_call` to avoid
visiting inactive tabs. Check ownership before each open and after
restoring focus. Refresh visible elements and controls once. If an open
fails, finish independent layouts and report the first error. See
[the suspension tests](tests/unit/windows/suspend_spec.lua).

### Debugging source navigation

Start with [the navigation tests](tests/unit/client/source_spec.lua) and
[breakpoint highlights](tests/unit/elements/breakpoints_spec.lua).
[Source resolution](lua/dapui/source.lua) decodes file URIs and keeps custom
schemes intact. The breakpoint renderer compares the actual names of buffers
it already visits. Calling `bufnr(path)` here would treat brackets and stars
as patterns. Only an explicit jump can load a source.

[The client](lua/dapui/client/lib.lua) handles positive source references
before considering the path. A source request can finish after the user
opens a different frame, even within the same stop. Check both the request
order and the variable context before switching windows or selecting a frame.

### Updating Neovim help

When you change public API annotations, regenerate the checked-in help file.
The script starts a clean Neovim instance. Use `DAPUI_TEST_DEPS`
or install MiniDoc beside the checkout as shown here.

```sh
git init -q ../mini.doc
git -C ../mini.doc fetch --depth 1 https://github.com/nvim-mini/mini.doc.git d10fb72818860bced5228a736a3ece62f90fae56
git -C ../mini.doc checkout --detach FETCH_HEAD
./scripts/docgen
git diff -- doc/nvim-dap-ui.txt
```

On Linux x86-64, Docker with BuildKit can also regenerate the help.
Build from the checkout root. The generator itself runs offline.

```sh
docker build -t dapui-docs - < Dockerfile
docker run --rm --network none --user "$(id -u):$(id -g)" -v "$PWD:/app" dapui-docs
```

### Testing protocol type generation

Use Python 3.10 and the exact generator packages in the
[workflow](.github/workflows/workflow.yaml). Run
`python tests/test_generate_types.py` offline to check numeric types and
rejection of modified schemas and failed downloads.

## Profiling redraws

From the repository root, use the same dependencies as the test suite:

```sh
nvim --headless --noplugin -i NONE -u tests/init.vim -l scripts/profile-render.lua
```

The fixture models eight stopped threads, one stack already in nvim-dap, and
an expanded variable. Each simulated adapter request takes 2 ms. Compare
`initial` (a fresh stop), `redraw` (the same frame and stop), and `step`
(a continue followed by a new stop). An unchanged redraw can reuse stack
frames and variable responses. The step exercises cache invalidation.

`ST` and `V` count `stackTrace` and `variables` requests. The next two
columns measure time spent serving those requests. `build` measures canvas
construction excluding adapter time. `canvas` measures writing both canvases
to Neovim buffers, including mappings and highlights. `total` covers the
whole sample in milliseconds. Compare repeated runs on the same machine
when evaluating a change. Real adapter latency depends on the debugger.

## Checking the workflow

[CI](.github/workflows/workflow.yaml) verifies pull requests, pushes to
`master` and manual runs with read-only permissions. Publishing is a separate
maintainer decision. No job creates a release, tag or commit.

The Linux matrix covers Neovim 0.12.0, 0.12.7 and 0.13.0. The three test
dependencies match the host profile at the time of pinning. When advancing
them, run `./scripts/test` with the new revisions. The 0.13.0 job also
regenerates the help with the pinned MiniDoc revision.

The generator downloads an immutable DAP schema or reads the file named
by `DAPUI_PROTOCOL_PATH` for offline generation. Both must match the pinned
SHA-256 before generating or importing Python code. To upgrade, change the
revision and checksum in the script and workflow together. Review the diff
before copying the generated file into place.

```bash
set -eo pipefail
out=$(mktemp)
python scripts/generate_types | stylua - > "$out"
diff -u lua/dapui/client/types.lua "$out"
```

### Optional debugpy smoke test

Install `debugpy` in an environment with `python` on `PATH`. From the checkout,
run the following with the same Neovim dependencies as the test suite.

```sh
nvim --headless --noplugin -i NONE -u tests/init.vim -l scripts/smoke-debugpy.lua
```

The script creates a temporary Python program, pauses at a breakpoint and
checks reuse of nvim-dap's native scope data. It evaluates a counter increment
in the REPL context, closes the hover and reopens the sidebar. The counter
must increase once, and Scopes must show the updated value.

## Formatting

Use [StyLua](https://github.com/JohnnyMorganz/StyLua) with the repository's
`stylua.toml` configuration:

```sh
./scripts/style
stylua --check lua/ tests/
git diff --check
```
