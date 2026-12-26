local dapui = {}

---@tag dapui.config
---@toc_entry Configuration Options

---@class dapui.Config
---@field persist_breakpoints boolean Save source breakpoints for each project
---@field watch_refresh "stop"|"manual" Refresh visible watches at a new stop
--- or only on explicit refresh.
---@field compact_layouts? dapui.Config.layout[] Use these layouts when the
--- editor is narrower than compact_width. Omit to keep one layout list.
---@field compact_width integer Switch to compact_layouts below this editor width
---@field stacks_request_limit? integer Skip fallback stackTrace requests above
--- this thread count. Zero uses only existing frames. Omit for no limit.
---@field persist_watches boolean Save watch expressions per project
---@field wrap boolean Whether or not to wrap UI text
---@field icons dapui.Config.icons
---@field mappings table<dapui.Action, string|string[]> Keys to trigger actions in elements
---@field element_mappings table<string, table<dapui.Action, string|string[]>> Per-element overrides of global mappings
---@field expand_lines boolean Expand current line to hover window if larger
--- than window size
---@field force_buffers boolean Prevents other buffers being loaded into
--- nvim-dap-ui windows
---@field restore_layout boolean Restore preferred dimensions after split and screen
--- changes. Remember manual changes on a stable layout.
---@field layouts dapui.Config.layout[] Layouts indexed in configuration order.
--- Pass the one-based index to open, close, or toggle an individual layout.
---@field floating dapui.Config.floating Floating window specific options
---@field controls dapui.Config.controls Controls configuration
---@field render dapui.Config.render Rendering options which can be updated
--- after initial setup
---@field select_window? fun(): integer A function which returns a window to be
--- used for opening buffers such as a stack frame location.

---@class dapui.Config.icons
---@field expanded string
---@field collapsed string
---@field current_frame string

---@class dapui.Config.layout
---@field elements string[]|dapui.Config.layout.element[] Elements to display
--- in this layout
---@field size number Width in columns or height in rows. A value between 0
--- and 1 uses a fraction of the available editor width or height.
---@field position "left"|"right"|"top"|"bottom" Which side of editor to open
--- layout on

---@class dapui.Config.layout.element
---@field id string Element ID
---@field size number Fraction of the layout assigned to this element. Use
--- fractions that sum to 1 across the layout's elements.

---@class dapui.Config.floating
---@field max_height? number Maximum height of floating window (integer or float
--- between 0 and 1)
---@field max_width? number Maximum width of floating window (integer or float
--- between 0 and 1)
---@field border string|string[] Border argument supplied to `nvim_open_win`
---@field mappings table<dapui.FloatingAction, string|string[]> Keys to trigger
--- actions in elements

---@class dapui.Config.controls
---@field enabled boolean Show controls on an element
---@field element string Element to show controls on
---@field icons dapui.Config.controls.icons

---@class dapui.Config.controls.icons
---@field pause string
---@field play string
---@field step_into string
---@field step_over string
---@field step_out string
---@field step_back string
---@field run_last string
---@field terminate string
---@field disconnect string

---@class dapui.Config.render
---@field show_previous boolean Show the previous value of changed variables and watches
---@field indent integer Spaces per nesting level. Must be non-negative.
---@field max_type_length? integer Maximum number of characters to allow a type
--- name to fill before trimming. Use 0 to hide types or -1 for no limit.
---@field variable_page_size integer Children per variable page (0 disables paging)
---@field max_value_lines? integer Maximum number of lines to allow a value to
--- fill before trimming. Must be positive.
---@field sort_variables? fun(a: dapui.types.Variable, b: dapui.types.Variable):boolean Sorting function to determine
--- render order of variables.

---@alias dapui.Action "expand"|"open"|"remove"|"edit"|"repl"|"toggle"|"watch"|"yank"|"yank_expression"|"expand_all"|"collapse_all"|"filter"|"refresh"

---@alias dapui.FloatingAction "close"

---@type dapui.Config
---@nodoc
local default_config = {
  wrap = false,
  persist_watches = false,
  persist_breakpoints = false,
  watch_refresh = "stop",
  compact_width = 100,
  icons = { expanded = "", collapsed = "", current_frame = "" },
  mappings = {
    -- Use a table to apply multiple mappings
    expand = { "<CR>", "<2-LeftMouse>" },
    open = "o",
    remove = "d",
    edit = "e",
    repl = "r",
    toggle = "t",
    watch = "w",
    yank = "yv",
    yank_expression = "ye",
    expand_all = "zR",
    collapse_all = "zM",
    filter = "g/",
    refresh = "gR",
  },
  element_mappings = {},
  expand_lines = true,
  force_buffers = true,
  restore_layout = true,
  layouts = {
    {
      -- You can change the order of elements in the sidebar
      elements = {
        -- Provide IDs as strings or tables with "id" and "size" keys
        {
          id = "scopes",
          size = 0.25, -- One quarter of the sidebar's available height.
        },
        { id = "breakpoints", size = 0.25 },
        { id = "stacks", size = 0.25 },
        { id = "watches", size = 0.25 },
      },
      size = 40,
      position = "left", -- Can be "left" or "right"
    },
    {
      elements = {
        "repl",
        "console",
      },
      size = 10,
      position = "bottom", -- Can be "bottom" or "top"
    },
  },
  floating = {
    max_height = nil,
    max_width = nil,
    border = "single",
    mappings = {
      ["close"] = { "q", "<Esc>" },
    },
  },
  controls = {
    enabled = true,
    element = "repl",
    icons = {
      pause = "",
      play = "",
      step_into = "",
      step_over = "",
      step_out = "",
      step_back = "",
      run_last = "",
      terminate = "",
      disconnect = "",
    },
  },
  render = {
    max_type_length = nil, -- Can be integer or nil.
    variable_page_size = 100,
    max_value_lines = 100, -- Can be integer or nil.
    indent = 1,
    show_previous = false,
  },
}

local user_config = default_config

local function integer(key, value, minimum)
  assert(
    type(value) == "number" and value % 1 == 0 and value >= minimum,
    key .. " must be an integer >= " .. minimum
  )
end

local function dimension(key, size)
  assert(
    type(size) == "number" and size > 0 and (size < 1 or size % 1 == 0),
    key .. " must be a positive integer or a fraction between 0 and 1"
  )
end

-- Normalize the string shorthand to the same { id, size } shape used by the
-- layout code. A bare element receives an equal share of its layout.
local function fill_elements(area)
  area = vim.deepcopy(area)
  local filled = {}
  dimension("layout.size", area.size)
  vim.validate("elements", area.elements, "table")
  assert(
    vim.islist(area.elements) and #area.elements > 0,
    "layout.elements must be a non-empty list"
  )
  assert(
    vim.list_contains({ "top", "bottom", "left", "right" }, area.position),
    "Invalid layout.position"
  )
  local sum = 0
  for i, element in ipairs(area.elements) do
    if type(element) == "string" then
      filled[i] = { id = element, size = 1 / #area.elements }
    else
      vim.validate("layout element", element, "table")
      filled[i] = element
    end
    local entry = filled[i]
    assert(type(entry.id) == "string" and entry.id:match("%S"), "Invalid layout element id")
    assert(
      type(entry.size) == "number" and entry.size > 0 and entry.size <= 1,
      "Invalid layout element size"
    )
    sum = sum + entry.size
  end
  assert(math.abs(sum - 1) < 0.001, "Layout element sizes must sum to 1")
  area.elements = filled
  return area
end

local function fill_mappings(mappings)
  local filled = {}
  for action, keys in pairs(mappings) do
    filled[action] = type(keys) == "table" and keys or { keys }
  end
  return filled
end

---@class dapui.config : dapui.Config
---@nodoc
dapui.config = {}

local function validate_render(render)
  integer("render.variable_page_size", render.variable_page_size, 0)
  integer("render.indent", render.indent, 0)
  if render.max_type_length ~= nil then
    integer("render.max_type_length", render.max_type_length, -1)
  end
  if render.max_value_lines ~= nil then
    integer("render.max_value_lines", render.max_value_lines, 1)
  end
  vim.validate("render.show_previous", render.show_previous, "boolean")
  vim.validate("render.sort_variables", render.sort_variables, "function", true)
  return render
end

function dapui.config.setup(config)
  config = config or {}
  local filled = vim.deepcopy(vim.tbl_deep_extend("keep", config, default_config))

  validate_render(filled.render)
  for _, key in ipairs({
    "persist_watches",
    "persist_breakpoints",
    "expand_lines",
    "force_buffers",
    "restore_layout",
    "wrap",
  }) do
    vim.validate(key, filled[key], "boolean")
  end
  assert(
    filled.watch_refresh == "stop" or filled.watch_refresh == "manual",
    "Invalid watch_refresh"
  )
  if filled.stacks_request_limit ~= nil then
    integer("stacks_request_limit", filled.stacks_request_limit, 0)
  end
  integer("compact_width", filled.compact_width, 1)
  for _, key in ipairs({ "max_width", "max_height" }) do
    if filled.floating[key] ~= nil then
      dimension("floating." .. key, filled.floating[key])
    end
  end
  for _, key in ipairs({ "layouts", "compact_layouts" }) do
    local layouts = config[key] or filled[key]
    if layouts then
      assert(vim.islist(layouts), key .. " must be a list")
      filled[key] = vim.tbl_map(fill_elements, layouts)
    end
  end
  filled.mappings = fill_mappings(filled.mappings)

  local element_mappings = {}
  for elem, mappings in pairs(filled.element_mappings) do
    element_mappings[elem] = fill_mappings(mappings)
  end

  filled.element_mappings = element_mappings
  filled.floating.mappings = fill_mappings(filled.floating.mappings)

  user_config = filled
  require("dapui.config.highlights").setup()
end

function dapui.config._format_default()
  local lines = { "Default values:", ">lua" }
  for line in vim.gsplit(vim.inspect(default_config), "\n", true) do
    table.insert(lines, "  " .. line)
  end
  table.insert(lines, "<")
  return lines
end

---@param update dapui.Config.render
---@nodoc
function dapui.config.update_render(update)
  user_config.render = validate_render(vim.tbl_deep_extend("keep", update, user_config.render))
end

-- Override keys per action. An element inherits every unspecified action.
function dapui.config.element_mapping(element)
  return vim.tbl_extend("keep", user_config.element_mappings[element] or {}, user_config.mappings)
end

setmetatable(dapui.config, {
  __index = function(_, key)
    return user_config[key]
  end,
})

dapui.config.setup()

return dapui.config
