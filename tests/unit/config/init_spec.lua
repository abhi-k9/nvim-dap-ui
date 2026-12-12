local config = require("dapui.config")

describe("checking setup function", function()
  it("allows nil config", function()
    config.setup()
    assert.equal(config.icons.expanded, "")
  end)

  it("allows empty config", function()
    config.setup({})
    assert.equal(config.icons.expanded, "")
  end)

  it("allows overriding values", function()
    config.setup({ icons = { expanded = "X" } })
    assert.equal(config.icons.expanded, "X")
  end)

  -- Renderers consume a list of keys even when the user configures a single key.
  it("fills mappings", function()
    config.setup({ mappings = { edit = "e" } })
    assert.same({ "e" }, config.mappings.edit)
  end)

  it("fills elements", function()
    config.setup({ layouts = { { size = 10, position = "left", elements = { "scopes" } } } })
    assert.same({ { id = "scopes", size = 1 } }, config.layouts[1].elements)
  end)

  it("fills elements with proportional size", function()
    config.setup({
      layouts = { { size = 10, position = "left", elements = { "scopes", "stacks" } } },
    })
    assert.same(
      { { id = "scopes", size = 0.5 }, { id = "stacks", size = 0.5 } },
      config.layouts[1].elements
    )
  end)

  it("rejects invalid positions, IDs and limits without mutating the previous config", function()
    config.setup()
    for _, settings in ipairs({
      { layouts = { { position = "corner", size = 10, elements = { "watches" } } } },
      { layouts = { { position = "right", size = 0, elements = { "watches" } } } },
      { layouts = { { position = "left", size = 10, elements = { "" } } } },
      {
        layouts = { { position = "bottom", size = 4, elements = { { id = "scopes", size = 2 } } } },
      },
      { render = { indent = -1 } },
      { render = { max_value_lines = 0 } },
      { render = { max_type_length = -2 } },
      { render = { variable_page_size = 1.5 } },
      { floating = { max_height = 0 } },
      { watch_refresh = "sometimes" },
    }) do
      assert.False(pcall(config.setup, settings))
    end
    assert.equal(100, config.render.max_value_lines)
  end)
end)
