local minidoc = require("mini.doc")

local H = {}

-- Match compound annotations before falling back to the first word.
local type_patterns = {
  "table%b<>",
  "fun%b(): %S+",
  "fun%b()",
  "async fun%b(): %S+",
  "async fun%b()",
  "%S+",
}

-- Use the block's first tag for the contents link. A chapter may also define
-- class tags or include a display name beside its main tag.
H.toc_insert = function(toc)
  for _, entry in ipairs(minidoc.current.toc or {}) do
    local tags = entry.parent.info.help_tags or {}
    for i, title in ipairs(entry) do
      local tag = tags[i]
      local link = tag and ("|%s|"):format(tag) or ""
      local filler = i == 1 and "." or (link == "" and "" or " ")
      local padding = math.max(74 - H.visual_text_width(title) - H.visual_text_width(link), 3)
      toc:insert(("  %s%s%s"):format(title, filler:rep(padding), link))
    end
    entry:clear_lines()
  end
end

H.add_section_heading = function(s, heading)
  if #s == 0 or s.type ~= "section" then
    return
  end

  -- Add heading
  s:insert(1, ("%s~"):format(heading))
end

H.enclose_var_name = function(s)
  if #s == 0 or s.type ~= "section" then
    return
  end

  s[1] = s[1]:gsub("(%S+)", "{%1}", 1)
end

-- For parameters and fields, skip the name before matching the type. Keep
-- any adjacent array markers or union members inside the same help span.
H.enclose_type = function(section, start)
  local line = section[1]
  local first = line and line:find("%S", start)
  if not first then
    return
  end

  local rest = line:sub(first)
  for _, pattern in ipairs(type_patterns) do
    local name = rest:match("^" .. pattern .. "%S*")
    if name then
      section[1] = line:sub(1, first - 1) .. "`(" .. name .. ")`" .. rest:sub(#name + 1)
      return
    end
  end
end

function H.is_module(name)
  return not name:find("%(") and not name:find("[A-Z]")
end

H.format_signature = function(line)
  -- Try capture function signature
  local name, args = line:match("(%S-)(%b())")

  -- Otherwise pick first word
  name = name or line:match("(%S+)")
  if not name or (not args and H.is_module(name)) then
    return ""
  end
  local name_elems = vim.split(name, ".", { plain = true })
  name = name_elems[#name_elems]

  -- Tidy arguments
  if args and args ~= "()" then
    local arg_parts = vim.split(args:sub(2, -2), ",")
    local arg_list = {}
    for _, a in ipairs(arg_parts) do
      -- Enclose argument in `{}` while controlling whitespace
      table.insert(arg_list, ("{%s}"):format(vim.trim(a)))
    end
    args = ("(%s)"):format(table.concat(arg_list, ", "))
  end

  return ("`%s`%s"):format(name, args or "")
end

-- Keep the tag at the right margin. Module tags double as chapter headings.
H.format_tag = function(section, name)
  local info = section.parent.info
  info.help_tags = info.help_tags or {}
  table.insert(info.help_tags, name)
  local prefix = H.is_module(name) and name or ""
  local tag = ("*%s*"):format(name)
  local padding = math.max(78 - H.visual_text_width(prefix) - H.visual_text_width(tag), 3)
  return prefix .. (" "):rep(padding) .. tag
end

H.visual_text_width = function(text)
  -- Ignore concealed characters (usually "invisible" in 'help' filetype)
  local _, n_concealed_chars = text:gsub("([*|`])", "%1")
  return vim.fn.strdisplaywidth(text) - n_concealed_chars
end

-- This list sets the chapter order in :help nvim-dap-ui. The hooks turn
-- Lua annotations into Vim help tags, signatures, and a table of contents.
minidoc.setup({})
minidoc.generate(
  {
    "./lua/dapui/init.lua",
    "./lua/dapui/config/init.lua",
    "./lua/dapui/elements/scopes.lua",
    "./lua/dapui/elements/stacks.lua",
    "./lua/dapui/elements/repl.lua",
    "./lua/dapui/elements/watches.lua",
    "./lua/dapui/elements/breakpoints.lua",
    "./lua/dapui/elements/console.lua",
    "./lua/dapui/elements/hover.lua",
  },
  "doc/nvim-dap-ui.txt",
  {
    annotation_extractor = function(l)
      return string.find(l, "%s*%-%-%-(%S*) ?")
    end,

    hooks = vim.tbl_extend("force", minidoc.default_hooks, {
      block_pre = function(block)
        -- Element methods live inside factories. Strip their indentation so
        -- mini.doc can infer the same tags and signatures as for top-level methods.
        local lines = block.info.afterlines
        if lines[1] then
          lines[1] = lines[1]:gsub("^%s+function%s+", "function ")
        end
        minidoc.default_hooks.block_pre(block)
      end,

      block_post = function(block)
        if not block:has_lines() then
          return
        end

        -- Group repeated parameters and fields under one heading per block.
        local headings = { ["@param"] = "Parameters", ["@field"] = "Fields" }
        local tags = 0
        for _, section in ipairs(block) do
          local id = section.info.id
          if headings[id] then
            H.add_section_heading(section, headings[id])
            headings[id] = nil
          elseif id == "@tag" then
            block:remove(section.parent_index)
            tags = tags + 1
            block:insert(tags, section)
          end
        end
        -- The contents hook consumes @toc_entry lines. Attach the separator
        -- to the last section that will appear in the body.
        for index = #block, 1, -1 do
          if block[index].info.id ~= "@toc_entry" then
            block[index]:insert("")
            break
          end
        end
      end,

      doc = function(doc)
        local _, toc = doc:has_descendant(function(x)
          return type(x) == "table" and x.type == "section" and x.info.id == "@toc"
        end)
        if toc then
          H.toc_insert(toc)
        end
      end,

      section_post = function(section)
        for i, line in ipairs(section) do
          local lang = line:match("^```(.*)")
          if lang then
            section[i] = lang == "" and "<" or (">%s"):format(lang)
          end
        end
      end,
      sections = {
        ["@tag"] = function(s)
          for i, name in ipairs(s) do
            s[i] = H.format_tag(s, vim.trim(name))
          end
        end,
        ["@generic"] = function(s)
          s:remove(1)
        end,
        ["@field"] = function(s)
          if string.find(s[1], "^private ") then
            s:remove(1)
            return
          end
          H.enclose_var_name(s)
          H.enclose_type(s, s[1]:find("%s"))
        end,
        ["@alias"] = function(s)
          local name = s[1]:match("%s*(%S*)")
          local alias = s[1]:match("%s(.*)$")
          s[1] = ("`%s` → `%s`"):format(name, alias)
          H.add_section_heading(s, "Alias")
          s:insert(1, H.format_tag(s, name))
        end,

        ["@param"] = function(s)
          H.enclose_var_name(s)
          H.enclose_type(s, s[1]:find("%s"))
        end,
        ["@return"] = function(s)
          H.enclose_type(s, 1)
          H.add_section_heading(s, "Return")
        end,
        ["@nodoc"] = function(s)
          s.parent:clear_lines()
        end,
        ["@class"] = function(s)
          H.enclose_var_name(s)
          -- Add heading
          local line = s[1]
          s:remove(1)
          local class_name = string.match(line, "%{(.*)%}")
          local inherits = string.match(line, ": (.*)")
          if inherits then
            s:insert(1, ("Inherits: `%s`"):format(inherits))
            s:insert(2, "")
          end
          -- An assignment can already have inferred a tag with the class name.
          if not vim.list_contains(s.parent.info.help_tags or {}, class_name) then
            s:insert(1, H.format_tag(s, class_name))
          end
        end,

        ["@signature"] = function(s)
          s[1] = H.format_signature(s[1])
          if s[1] ~= "" then
            table.insert(s, "")
          end
        end,
      },

      -- Keep mini.doc's file separators and add the title before the first one.
      write_pre = function(lines)
        table.insert(lines, 1, "")
        table.insert(lines, 1, "*nvim-dap-ui.txt*\tA UI for nvim-dap.")
        table.insert(lines, " vim:tw=78:ts=8:noet:ft=help:norl:")
        return lines
      end,
    }),
  }
)
