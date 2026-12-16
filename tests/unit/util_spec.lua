local util = require("dapui.util")

describe("checking is_uri", function()
  it("returns true on uri", function()
    assert(util.is_uri("file://myfile"))
  end)

  it("distinguishes adapter schemes from drive letters and UNC paths", function()
    assert.is_true(util.is_uri("Debug+v2.ssh://host/file"))
    assert.is_false(util.is_uri("C:/src/file"))
    assert.is_false(util.is_uri("C://src/file"))
    assert.is_false(util.is_uri([[d:\src\file]]))
    assert.is_false(util.is_uri([[\\server\share\file]]))
  end)

  it("returns false on non-uri", function()
    assert(not util.is_uri("/myfile"))
  end)
end)

describe("checking pretty name", function()
  it("converts a path", function()
    local uri = "/home/file.py"
    local result = util.pretty_name(uri)
    assert.equals(result, "file.py")
  end)

  it("converts a uri", function()
    local uri = "file:///home/file.py"
    local result = util.pretty_name(uri)
    assert.equals(result, "file.py")
  end)
end)

describe("checking format_error", function()
  it("formats variables", function()
    -- The adapter supplies a format template and its substitutions separately.
    local error = {
      body = {
        error = {
          format = 'Unable to eval expression: "{e}"',
          variables = { e = "could not find symbol value for a" },
        },
      },
    }
    local expected = 'Unable to eval expression: "could not find symbol value for a"'
    local result = util.format_error(error)
    assert.equals(expected, result)
  end)
  it("returns message", function()
    local error = { message = "Couldn't evaluate expression 'a'" }
    local expected = "Couldn't evaluate expression 'a'"
    local result = util.format_error(error)
    assert.equals(expected, result)
  end)
  it("returns message within body", function()
    local error = { body = { message = "Couldn't evaluate expression 'a'" } }
    local expected = "Couldn't evaluate expression 'a'"
    local result = util.format_error(error)
    assert.equals(expected, result)
  end)
end)

describe("checking partial", function()
  it("supplies preloaded args", function()
    local f = function(a, b)
      assert.equals(a, 1)
      assert.equals(b, 2)
    end
    local g = util.partial(f, 1, 2)
    g()
  end)

  it("supplies new args", function()
    local f = function(a, b)
      assert.equals(a, 1)
      assert.equals(b, 2)
    end
    local g = util.partial(f, 1)
    g(2)
  end)
end)

describe("checking round", function()
  it("rounds down", function()
    assert.equal(0, util.round(0.1))
  end)
  it("rounds up", function()
    assert.equal(1, util.round(0.5))
  end)
end)

describe("reusable callbacks and adapter messages", function()
  it("never carries arguments over from earlier calls", function()
    local cb = util.partial(function(...)
      return vim.F.pack_len(...)
    end, 1, nil)
    cb("old")
    assert.same({ [1] = 1, [3] = "new", n = 3 }, cb("new"))
  end)
  it("preserves percentages, braces and literal placeholder names", function()
    local err = {
      body = {
        error = {
          format = "Bad {a.b} {other}",
          variables = {
            ["a.b"] = "100% {other}",
            other = "OK",
          },
        },
      },
    }
    assert.equal("Bad 100% {other} OK", util.format_error(err))
  end)
end)
