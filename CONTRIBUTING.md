# Contributing

Keep fixes focused and include a regression test that fails before the change.
Use the existing Lua style and explain non-obvious lifecycle or compatibility
requirements in comments. Avoid changing debugger behavior solely to accommodate
a test double; mocks should reflect the nvim-dap API they represent.

## Running tests

The tests use Neovim, [plenary.nvim](https://github.com/nvim-lua/plenary.nvim),
[nvim-dap](https://github.com/mfussenegger/nvim-dap), and
[nvim-nio](https://github.com/nvim-neotest/nvim-nio). No debug adapter is required.
Install or clone these dependencies before running the suite; the test runner
does not download them or load your Neovim configuration.

For a first checkout, run these commands in the directory where you keep plugins.
They require Git, Bash, and Neovim 0.12.x or 0.13.x on your `PATH`. CI runs
the suite on 0.12.0 (the minimum), 0.12.7, and 0.13.0.

```sh
git clone https://github.com/abhi-k9/nvim-dap-ui.git
git clone --depth 1 https://github.com/nvim-lua/plenary.nvim.git
git clone --depth 1 https://github.com/mfussenegger/nvim-dap.git
git clone --depth 1 https://github.com/nvim-neotest/nvim-nio.git
cd nvim-dap-ui
./scripts/test tests/unit/elements/scopes_spec.lua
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
2. When nvim-dap receives a `scopes` response, the client's listener passes its
   body to the Scopes component. The component remembers the scopes, collapses
   expensive ones, and calls `send_ready()` to request a redraw.
   [Client listeners](lua/dapui/client/init.lua) · [Scopes component](lua/dapui/components/scopes.lua)
3. The element's render loop wakes up and creates a fresh canvas. For each
   expanded scope, the variable component reads its children through the
   client cache and adds text, highlights, and callbacks for each row.
   [Scopes element](lua/dapui/elements/scopes.lua) · [Variable rows](lua/dapui/components/variables.lua) · [Variable cache](lua/dapui/client/variables.lua)
4. The canvas writes to the element buffer and binds the configured keys. On an
   expandable variable, pressing the expand key runs that row's callback. It
   toggles the path's expansion state and requests another redraw.
   [Canvas](lua/dapui/render/canvas.lua) · [Render loop](lua/dapui/util.lua)

Try changing the highlight used for a scope name and rerunning the focused
spec above. Its assertions show both the buffer text and the highlight ranges
that Neovim receives. [Scopes spec](tests/unit/elements/scopes_spec.lua)

## Where to make a change

| If you are changing | Start here |
| --- | --- |
| What a pane displays or what a row action does | [Components](lua/dapui/components) implement the interactions. [Elements](lua/dapui/elements) expose the buffers and public methods. |
| Adapter requests or session state | [Client](lua/dapui/client) wraps nvim-dap. A request can yield while the user changes frames or continues execution. The variable cache and stack renderer check that a reply still belongs to the current stop. |
| Splits, floating windows, or the debugger toolbar | [Windows](lua/dapui/windows) owns placement and sizing. [Controls](lua/dapui/controls.lua) binds the toolbar to the buffer that hosts it. |
| Defaults, key bindings, or highlight groups | [Configuration](lua/dapui/config) normalizes user settings and defines the default highlight links. |
| Test fixtures | [Test helpers](lua/dapui/tests) supply adapter responses and inspect real Neovim buffers. [Unit specs](tests/unit) include element, client, and window examples. |
| Help text or protocol types | [Help generation](scripts/gendocs.lua) reads triple-dash annotations from the public modules. Use ordinary two-dash comments for implementation notes. [Type generation](scripts/generate_types) produces [protocol declarations](lua/dapui/client/types.lua) from the Debug Adapter Protocol schema. |

### Updating Neovim help

When you change public API annotations, regenerate the checked-in help file.
With the test dependencies installed, run these commands from the repository
root. The first command installs the help generator once.

```sh
git clone --depth 1 https://github.com/nvim-mini/mini.doc.git ../mini.doc
nvim --headless --noplugin -i NONE -u tests/init.vim --cmd 'set rtp+=../mini.doc' \
  -c 'luafile scripts/gendocs.lua' -c 'qa!'
git diff -- doc/nvim-dap-ui.txt
```

### Testing protocol type generation

The Python generator has a separate offline test for converting numeric fields
in the Debug Adapter Protocol schema. With Python 3.10 and the generator's
dependencies installed (`datamodel-code-generator==0.19.0`, `pydantic<2`, and
`requests`), run `python3.10 tests/test_generate_types.py` from the repository root.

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

## Formatting

Use [StyLua](https://github.com/JohnnyMorganz/StyLua) with the repository's
`stylua.toml` configuration:

```sh
./scripts/style
stylua --check lua/ tests/
git diff --check
```
