# nvim-dap-ui

## Introduction

A UI for [nvim-dap](https://github.com/mfussenegger/nvim-dap) which provides a
good out of the box configuration.

![preview](https://user-images.githubusercontent.com/24252670/191198389-a1321363-c0f1-4ff1-b663-ab1350d2b393.png)

To work on the plugin, start with the [contributor setup and code walkthrough](CONTRIBUTING.md).

## Installation

This fork supports Neovim 0.12.x and 0.13.x. The minimum version is 0.12.0.

Install this fork (`abhi-k9/nvim-dap-ui`) alongside nvim-dap and nvim-nio.

[**dein**](https://github.com/Shougo/dein.vim):

```vim
call dein#add("mfussenegger/nvim-dap")
call dein#add("nvim-neotest/nvim-nio")
call dein#add("abhi-k9/nvim-dap-ui")
```

[**vim-plug**](https://github.com/junegunn/vim-plug)

```vim
Plug 'mfussenegger/nvim-dap'
Plug 'nvim-neotest/nvim-nio'
Plug 'abhi-k9/nvim-dap-ui'
```

[**packer.nvim**](https://github.com/wbthomason/packer.nvim)

```lua
use { "abhi-k9/nvim-dap-ui", requires = {"mfussenegger/nvim-dap", "nvim-neotest/nvim-nio"} }
```

[**lazy.nvim**](https://github.com/folke/lazy.nvim)

```lua
{ "abhi-k9/nvim-dap-ui", dependencies = {"mfussenegger/nvim-dap", "nvim-neotest/nvim-nio"} }
```

It is highly recommended to use [lazydev.nvim](https://github.com/folke/lazydev.nvim) to enable type checking for nvim-dap-ui to get
type checking, documentation and autocompletion for all API functions.

```lua
require("lazydev").setup({
  library = { "nvim-dap-ui" },
})
```

The default icons use [codicons](https://github.com/microsoft/vscode-codicons).
It's recommended to use this [fork](https://github.com/ChristianChiarulli/neovim-codicons) which fixes alignment issues
for the terminal. If your terminal doesn't support font fallback and you need to have icons included in your font, you can patch it via [Font Patcher](https://github.com/ryanoasis/nerd-fonts#option-8-patch-your-own-font). 
There is a simple step by step guide [here](https://github.com/mortepau/codicons.nvim#how-to-patch-fonts).

## Configuration

nvim-dap-ui is built on the idea of "elements". These elements are windows
which provide different features.

Elements are grouped into layouts which can be placed on any side of the screen.
There can be any number of layouts, containing whichever elements desired.

Elements can also be displayed temporarily in a floating window.

Each element has a set of *mappings* for element-specific possible actions, detailed below for each element.
The total set of actions/mappings and their default shortcuts are:

- `edit`: `e`
- `expand`: `<CR>` or double left click
- `open`: `o`
- `remove`: `d`
- `repl`: `r`
- `toggle`: `t`
- `watch`: `w`

See `:h dapui.setup()` for configuration options and defaults.


### Variable Scopes

![image](https://user-images.githubusercontent.com/24252670/126842891-c5175f13-5eb7-4d0a-9dae-620c4d31448a.png)

Element ID: `scopes`

Displays the available scopes and variables within them.

Mappings:

- `edit`: Edit the value of a variable
- `expand`: Toggle showing any children of variable.
- `repl`: Prefill the REPL with the variable’s evaluate name.
- `watch`: Add the variable’s evaluate name to Watches.

Large collections open in pages of 100 children. Use the expand mapping on
**Load more…** to fetch another page. Set `render.variable_page_size` to change
the page size or to `0` to fetch every child. Adapters that reject ranges or
return the full collection use the full response.

### Threads and Stack Frames

![image](https://user-images.githubusercontent.com/24252670/126843106-5dce09dc-49d0-4aaa-ba98-fd8f17b31414.png)

Element ID: `stacks`

The Stacks pane groups frames by thread and shows the stopped thread first.
Use `o` on a frame to jump to its source. Press `t` on a thread or one of
its frames to show or hide frames the adapter marks as subtle.

Mappings:

- `open`: Jump to a place within the stack frame.
- `toggle`: Toggle displaying [subtle](https://microsoft.github.io/debug-adapter-protocol/specification#Types_StackFrame) frames

### Watch Expressions

![image](https://user-images.githubusercontent.com/24252670/126843390-4e1575d8-9d7d-4f43-8680-094cfe9eae63.png)

Element ID: `watches`

Allows creation of expressions to watch the value of in the context of the
current frame.
This uses a prompt buffer for input. To enter a new expression, just enter
insert mode and you will see a prompt appear. Press enter to submit

Mappings:

- `expand`: Toggle showing the children of an expression.
- `remove`: Remove the watched expression.
- `edit`: Edit an expression or set the value of a child variable.
- `repl`: Send expression to REPL

Enable project watch persistence with this setup option.

```lua
require("dapui").setup({ persist_watches = true })
```

The project is the nearest Git root above Neovim’s global working directory,
or that directory itself outside Git. Changing projects with `:cd` switches
lists. Only expression text is saved, in order, under
`stdpath("state")/dapui/watches/`. Restored watches start collapsed.

### Breakpoints

![image](https://user-images.githubusercontent.com/24252670/126843577-361645e4-6265-40eb-86dc-d6607512a15e.png)

Element ID: `breakpoints`

List all breakpoints currently set.

Mappings:

- `open`: Jump to the location the breakpoint is set
- `toggle`: Enable/disable the selected breakpoint
- `remove`: Delete an enabled or disabled breakpoint
- `edit`: Choose the condition, hit condition, or log message to edit. On a
  detail row, edit that field directly. Submit an empty value to clear a field
  or cancel to keep the current value. Editing preserves the enabled state.

### REPL

Element ID: `repl`

The REPL provided by nvim-dap.

### Console

Element ID: `console`

The console window used by nvim-dap for the integrated terminal.

## Usage

To get started simply call the setup method on startup, optionally providing
custom settings.

```lua
require("dapui").setup()
```

You can open, close and toggle the windows with corresponding functions:

```lua
require("dapui").open()
require("dapui").close()
require("dapui").toggle()
```

To change one layout, pass its 1-based index in your configured `layouts` list.
For example, the default sidebar is layout 1 and the bottom tray is layout 2.

```lua
require("dapui").open({ layout = 1 })
require("dapui").toggle({ layout = 2 })
```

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

Evaluate the same expression again to focus its open hover window. See
`:help dapui.eval()` for window sizing and the adapter’s evaluation context.

![image](https://user-images.githubusercontent.com/24252670/126844454-691d691c-4550-46fe-89dc-25e1e9681545.png)
