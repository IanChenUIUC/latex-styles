-- Renders what MathJax cannot typeset as inline SVG, and other raw LaTeX as HTML. List it before target-mathjax.lua.

if not quarto.doc.is_format("html") then
  return {}
end

local latex_svg = require("latex-svg")

local math_patterns = { "\\inferrule" }
local environments = { "bnf" }

-- TeX's x-height in pt: sizing in ex matches the SVG to the page font.
local tex_ex = 4.30554

-- The line of Quarto's Typst text, so a latex-svg div breaks as it does in the PDF.
local linewidth = "\\setlength{\\linewidth}{394.2pt}\\setlength{\\hsize}{\\linewidth}"

local style = [[
<style>
.latex-svg svg { vertical-align: middle; }
.latex-svg.display, .latex-svg.block { display: block; margin: 1em 0; overflow-x: auto; }
.latex-svg.display { text-align: center; }
</style>
]]

local function matches_math(text)
  for _, pattern in ipairs(math_patterns) do
    if text:find(pattern, 1, true) then
      return true
    end
  end
end

local function environment(text)
  for _, env in ipairs(environments) do
    if text:match("^%s*\\begin{" .. env .. "}") then
      return env
    end
  end
end

-- Inline SVGs on one page share an id space.
local function inline_svg(svg, prefix)
  svg = svg:gsub("^.-(<svg)", "%1")
  svg = svg:gsub("id='([^']*)'", "id='" .. prefix .. "-%1'")
  svg = svg:gsub("href='#([^']*)'", "href='#" .. prefix .. "-%1'")
  svg = svg:gsub("(<svg[^>]-) width='([%d.]+)pt' height='([%d.]+)pt'", function(head, w, h)
    return string.format("%s width='%.4fex' height='%.4fex'", head, w / tex_ex, h / tex_ex)
  end, 1)
  return svg
end

local function render(doc)
  local items = {}
  local function collect(source, kind)
    items[#items + 1] = { source = source, kind = kind }
    return #items
  end

  local marked = doc:walk({
    Div = function(el)
      if not el.classes:includes("latex-svg") then
        return nil
      end
      local raw = el.content[1]
      if #el.content ~= 1 or raw.t ~= "RawBlock" then
        quarto.log.warning("latex-svg: expected one raw LaTeX block")
        return nil
      end
      local i = collect(linewidth .. raw.text, "display")
      return pandoc.Div({}, { ["latex-svg-item"] = tostring(i) })
    end,
  }):walk({
    Math = function(el)
      if matches_math(el.text) then
        local source = el.mathtype == "DisplayMath" and "$\\displaystyle " .. el.text .. "$" or "$" .. el.text .. "$"
        local i = collect(source, el.mathtype == "DisplayMath" and "display" or "inline")
        return pandoc.Span({}, { ["latex-svg-item"] = tostring(i) })
      end
    end,
    RawBlock = function(el)
      if (el.format == "tex" or el.format == "latex") and environment(el.text) then
        local i = collect(el.text, "block")
        return pandoc.Div({}, { ["latex-svg-item"] = tostring(i) })
      end
    end,
  })
  if #items == 0 then
    return nil
  end

  local svgs, message = latex_svg.render(pandoc.List(items):map(function(item) return item.source end))
  if not svgs then
    quarto.log.warning("latex-svg: " .. message)
    return nil
  end

  local function html(i, tag)
    local item, svg = items[i], svgs[i]
    local class = item.kind == "inline" and "latex-svg" or "latex-svg " .. item.kind
    local label = item.source:gsub("%s+", " "):gsub("[&'<>]", { ["&"] = "&amp;", ["'"] = "&#39;", ["<"] = "&lt;", [">"] = "&gt;" })
    return string.format("<%s class='%s' role='img' aria-label='%s'>%s</%s>", tag, class, label,
      inline_svg(svg.svg, "s" .. svg.key:sub(1, 8)), tag)
  end

  quarto.doc.include_text("in-header", style)
  return marked:walk({
    Span = function(el)
      local i = tonumber(el.attributes["latex-svg-item"])
      if i then
        return pandoc.RawInline("html", html(i, "span"))
      end
    end,
    Div = function(el)
      local i = tonumber(el.attributes["latex-svg-item"])
      if i then
        return pandoc.RawBlock("html", html(i, "div"))
      end
    end,
  })
end

local function latex_block(el)
  if el.format ~= "latex" and el.format ~= "tex" then
    return nil
  end
  local blocks = pandoc.read(el.text, "latex").blocks
  if #blocks == 0 then
    quarto.log.warning("raw LaTeX dropped: " .. el.text:sub(1, 60))
  end
  return blocks
end

local function latex_inline(el)
  if el.format ~= "latex" and el.format ~= "tex" then
    return nil
  end
  local inlines = pandoc.utils.blocks_to_inlines(pandoc.read(el.text, "latex").blocks)
  if #inlines == 0 then
    quarto.log.warning("raw LaTeX dropped: " .. el.text:sub(1, 60))
  end
  return inlines
end

return { { Pandoc = render }, { RawBlock = latex_block, RawInline = latex_inline } }
