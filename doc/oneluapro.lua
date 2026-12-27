-- Pandoc filter for lsqlite3.html. It makes one page of doc/oneluapro.md.in and
-- the documentation in the archive of LuaSQLite 3 (doc/lsqlite3.wiki, HTML):
-- - removes what does not apply to OneLuaPro, such as download and installation
-- - removes the page's own table of contents, pandoc makes a new one
-- - compares the documentation with the functions and constants in lsqlite3.c
-- A dead link, an undocumented function or constant and the documentation of a
-- function that does not exist are errors and stop the build.
--
-- Metadata: intro = introduction (Markdown), source = lsqlite3.c

local stringify = pandoc.utils.stringify

-- OVERVIEW and EXAMPLES are replaced by the introduction, REFERENCE is empty
local DROPPED_CHAPTERS = {
   ["NAME"] = true, ["OVERVIEW"] = true, ["DOWNLOAD"] = true,
   ["INSTALLATION"] = true, ["EXAMPLES"] = true,
   ["VERIFICATION TESTS"] = true, ["REFERENCE"] = true, ["VERSION"] = true,
}

local TITLES = { ["CREDITS"] = "Credits", ["LICENSE"] = "License" }

-- In lsqlite3.c, but not compiled for Windows
local NOT_BUILT = {
   ["sqlite3.temp_directory"] = true, ["sqlite3.activate_cerod"] = true,
}

-- Function tables of lsqlite3.c and how the documentation calls them
local PREFIXES = {
   sqlitelib = "sqlite3.", dblib = "db:", vmlib = "stmt:",
   ctxlib = "context:", dbbulib = "backup:",
}

local function readFile (name)
   local file = assert(io.open(name, "r"))
   local text = file:read("a")
   file:close()
   return text
end

-- Upstream has <h1><a name="id">title</a></h1>, the id goes to the heading
local function setId (header)
   header.content = header.content:walk({
      Span = function (span)
         if span.identifier ~= "" then
            header.identifier = span.identifier
            return span.content
         end
      end
   })
   local title = TITLES[stringify(header)]
   if title then
      header.content = title
   end
   return header
end

-- Removes the text before the first chapter, the chapters and functions that do
-- not apply and the horizontal rules
local function dropSections (blocks)
   local kept = pandoc.List()
   local level = 1   -- of the heading that is being dropped
   for _, block in ipairs(blocks) do
      if block.t == "Header" and (not level or block.level <= level) then
         local title = stringify(block)
         local drop = DROPPED_CHAPTERS[title] or NOT_BUILT[title]
         level = drop and block.level or nil
      end
      if not level and block.t ~= "HorizontalRule" then
         kept:insert(block)
      end
   end
   return kept
end

-- Removes the common indentation and marks the Lua code: everything except the
-- output of examples and the last chapters (constants, license)
local function adaptCode (blocks)
   local chapter, previous = "", ""
   for _, block in ipairs(blocks) do
      if block.t == "Header" and block.level == 1 then
         chapter = block.identifier
      elseif block.t == "CodeBlock" then
         local text = "\n" .. block.text:gsub("%s+$", "")
         local indent = #text
         for spaces in text:gmatch("\n( *)[^ \n]") do
            indent = math.min(indent, #spaces)
         end
         block.text = text:gsub("\n" .. (" "):rep(indent), "\n"):sub(2)
         if not previous:match("prints:$") and chapter ~= "license"
            and chapter ~= "numerical_error_and_result_codes" then
            block.classes = { "lua" }
         end
      end
      previous = stringify(block)
   end
   return blocks
end

-- Functions in the documentation: the code block after a heading of level 2
-- shows the calls, also those with a second name
local function documentedFunctions (blocks)
   local found = {}
   for i, block in ipairs(blocks) do
      local name = block.t == "Header" and block.level == 2
         and stringify(block):match("^%l+3?[.:][%w_]+$")
      if name then
         local code = blocks[i + 1]
         assert(code and code.t == "CodeBlock",
                "lsqlite3 docs: no call shown for " .. name)
         for call in ("\n" .. code.text):gmatch("\n(%l+3?[.:][%w_]+)%(") do
            found[call] = true
         end
         assert(found[name], "lsqlite3 docs: other name in the call of " .. name)
      end
   end
   return found
end

local function compareFunctions (blocks, source)
   local documented = documentedFunctions(blocks)
   local missing = pandoc.List()
   for list, prefix in pairs(PREFIXES) do
      local body = assert(
         source:match("luaL_Reg " .. list .. "%[%] = {(.-)\n};"),
         "lsqlite3 docs: no function table " .. list .. " in lsqlite3.c")
      for name in body:gmatch('{"(%w[%w_]*)"') do
         name = prefix .. name
         if not documented[name] and not NOT_BUILT[name] then
            missing:insert(name)
         end
         documented[name] = nil
      end
   end
   for name in pairs(documented) do
      missing:insert(name .. " (only in the documentation)")
   end
   return missing
end

local function compareConstants (blocks, source)
   local missing = pandoc.List()
   local text = ""
   for _, block in ipairs(blocks) do
      if block.t == "CodeBlock" and block.classes[1] ~= "lua" then
         text = text .. " " .. block.text
      end
   end
   for name in source:gmatch("SC%(([%u_]+)%s*%)") do
      if not text:find("%f[%w_]" .. name .. "%f[^%w_]") then
         missing:insert("sqlite3." .. name)
      end
   end
   return missing
end

local function checkLinks (doc)
   local ids = {}
   doc:walk({
      Header = function (header)
         assert(not ids[header.identifier],
                "lsqlite3 docs: two headings with the id " .. header.identifier)
         ids[header.identifier] = true
      end
   })
   doc:walk({
      Link = function (link)
         local id = link.target:match("^#(.+)$")
         assert(not id or ids[id], "lsqlite3 docs: no heading for the link #"
                .. tostring(id))
      end
   })
end

function Pandoc (doc)
   local source = readFile(stringify(doc.meta.source))
   local intro = pandoc.read(readFile(stringify(doc.meta.intro)), "gfm")
   local blocks = dropSections(doc.blocks:walk({ Header = setId }))
   blocks = adaptCode(blocks)

   local missing = compareFunctions(blocks, source)
   missing:extend(compareConstants(blocks, source))
   if #missing > 0 then
      missing:sort()
      error("lsqlite3 docs: not documented: " .. table.concat(missing, ", "))
   end

   doc.meta.source, doc.meta.intro = nil, nil
   doc.blocks = pandoc.Blocks(intro.blocks .. blocks)
   checkLinks(doc)
   return doc
end
