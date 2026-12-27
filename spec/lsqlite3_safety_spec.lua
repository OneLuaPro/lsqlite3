-- -*- coding: utf-8 -*-
-- Copyright (c) 2026 The OneLuaPro project authors
-- SPDX-License-Identifier: MIT
--
-- Tests for the corrections in src/patches. Without them most of these tests
-- end the program (use after free), so a complete run is part of the result.
local sqlite3 = require("lsqlite3")
local lanes = require("lanes").configure()

-- Collect all garbage and fill the released memory with something else.
local function churn()
  for _ = 1, 3 do
    collectgarbage()
    local t = {}
    for i = 1, 2000 do t[i] = ("z"):rep(i % 300) .. i end
    assert(#t == 2000)
  end
  collectgarbage()
end

-- Run f in a coroutine that is garbage afterwards.
local function in_dead_coroutine(f)
  assert(coroutine.resume(coroutine.create(f)))
  churn()
end

local function first(db, sql)
  local result
  for v in db:urows(sql) do result = result or v end
  return result
end

-- Run code in a new Lua state. It is text, because lanes cannot transfer a
-- function with the environment of busted.
local function lane(code, ...)
  return lanes.gen("*", code)(...)
end

describe("lsqlite3 object lifetime", function()
  local db

  before_each(function() db = sqlite3.open_memory() end)
  after_each(function()
    if db and db:isopen() then db:close() end
    db = nil
    churn()
  end)

  it("should close after an empty statement was collected", function()
    for _ = 1, 100 do db:prepare("-- only a comment") end
    churn()
    assert.is_equal(sqlite3.OK, db:close())
  end)

  it("should close after close_vm and collected statements", function()
    for i = 1, 50 do db:prepare("SELECT " .. i) end
    assert.has_no.errors(function() db:close_vm() end)
    churn()
    assert.is_equal(sqlite3.OK, db:close())
  end)

  it("should call functions after their coroutine is gone", function()
    in_dead_coroutine(function()
      db = sqlite3.open_memory()
      db:create_function("inc", 1, function(ctx, x) ctx:result(x + 1) end)
      db:create_collation("rev", function(a, b)
        return a < b and 1 or a > b and -1 or 0
      end)
    end)
    assert.is_equal(42, first(db, "SELECT inc(41)"))
    db:exec("CREATE TABLE t(x); INSERT INTO t VALUES('a'), ('c'), ('b')")
    assert.is_equal("c", first(db, "SELECT x FROM t ORDER BY x COLLATE rev"))
    assert.is_equal(sqlite3.OK, db:close())
  end)

  it("should keep the state of an outer query in nested calls", function()
    db:create_function("inner", 1, function(ctx, x) ctx:result(x + 100) end)
    db:create_function("outer", 1, function(ctx, x)
      local result
      in_dead_coroutine(function()
        result = first(db, "SELECT inner(" .. x .. ")")
      end)
      ctx:result(result)
    end)
    local seen = {}
    for v in db:urows("SELECT outer(1) UNION ALL SELECT outer(2)") do
      seen[#seen + 1] = v
    end
    assert.are.same({ 101, 102 }, seen)
  end)

  it("should close safely if parameters close the database", function()
    local evil = setmetatable({}, { __index = function() db:close() end })
    assert.has.errors(function()
      for _ in db:urows("SELECT ?", evil) do end
    end)
    assert.is_false(db:isopen())
  end)
end)

describe("lsqlite3 callbacks", function()
  local db

  before_each(function() db = sqlite3.open_memory() end)
  after_each(function() if db:isopen() then db:close() end end)

  it("should refuse to use the running statement", function()
    local stmt
    local results = {}
    db:create_function("f", 0, function(ctx)
      for _, name in ipairs({ "finalize", "reset", "step" }) do
        results[name] = select(2, pcall(stmt[name], stmt))
      end
      ctx:result(7)
    end)
    stmt = db:prepare("SELECT f()")
    assert.is_equal(sqlite3.ROW, stmt:step())
    assert.is_equal(7, stmt:get_value(0))
    for _, name in ipairs({ "finalize", "reset", "step" }) do
      assert.matches("statement is running", results[name])
    end
    assert.is_equal(sqlite3.OK, stmt:finalize())
  end)

  it("should refuse to close the database", function()
    local errors = {}
    local function try(method)
      errors[#errors + 1] = select(2, pcall(db[method], db))
    end
    db:create_function("f", 0, function(ctx)
      try("close")
      try("close_vm")
      ctx:result(1)
    end)
    assert.is_equal(1, first(db, "SELECT f()"))
    db:exec("SELECT 1", function() try("close") return 0 end)
    db:trace(function() db:trace(nil) try("close") end)
    db:exec("SELECT 1")
    db:commit_hook(function() try("close") end)
    db:exec("CREATE TABLE t(x)")
    assert.is_equal(5, #errors)
    for _, message in ipairs(errors) do
      assert.matches("database is running a callback", message)
    end
    assert.is_true(db:isopen())
    assert.is_equal(sqlite3.OK, db:close())
  end)

  it("should release the file after a refused close", function()
    local name = "lsqlite3_safety_test.db"
    os.remove(name)
    local file = assert(sqlite3.open(name))
    file:exec("CREATE TABLE t(x); INSERT INTO t VALUES(1)")
    -- the error ends the query
    assert.is_equal(sqlite3.ABORT,
      file:exec("SELECT * FROM t", function() file:close() return 0 end))
    assert.is_equal(sqlite3.OK, file:close())
    assert.is_true((os.remove(name)))
  end)
end)

describe("lsqlite3 backup", function()
  local source, target, backup

  before_each(function()
    source, target = sqlite3.open_memory(), sqlite3.open_memory()
    source:exec("CREATE TABLE t(x); INSERT INTO t VALUES(5)")
    backup = assert(sqlite3.backup_init(target, "main", source, "main"))
  end)
  after_each(function()
    if source:isopen() then source:close() end
    if target:isopen() then target:close() end
    source, target, backup = nil, nil, nil
    churn()
  end)

  it("should copy the database", function()
    assert.is_equal(sqlite3.DONE, backup:step(-1))
    assert.is_equal(sqlite3.OK, backup:finish())
    assert.is_equal(5, first(target, "SELECT x FROM t"))
  end)

  it("should be finished when the target is closed", function()
    assert.is_equal(sqlite3.OK, target:close())
    churn()
    assert.has.errors(function() backup:step(-1) end)
  end)

  it("should be finished when the source is closed", function()
    assert.is_equal(sqlite3.OK, source:close())
    churn()
    assert.has.errors(function() backup:step(-1) end)
    assert.is_equal(sqlite3.OK, target:exec("CREATE TABLE u(x)"))
  end)
end)

describe("lsqlite3 shared connections", function()
  it("should stay open until the last object is closed", function()
    local a = sqlite3.open_memory()
    a:exec("CREATE TABLE t(x); INSERT INTO t VALUES(3)")
    a:create_function("ten", 1, function(ctx, x) ctx:result(x * 10) end)
    local b = sqlite3.open_ptr(a:get_ptr())
    local stmt = a:prepare("SELECT 1")
    assert.is_equal(sqlite3.OK, a:close())
    assert.is_false(a:isopen())
    assert.is_false(stmt:isopen())
    a, stmt = nil, nil -- luacheck: ignore
    churn()
    assert.is_equal(30, first(b, "SELECT ten(x) FROM t"))
    assert.is_equal(sqlite3.OK, b:close())
  end)

  it("should survive a collected object", function()
    local a = sqlite3.open_memory()
    sqlite3.open_ptr(a:get_ptr())
    churn()
    assert.is_equal(1, first(a, "SELECT 1"))
    assert.is_equal(sqlite3.OK, a:close())
  end)

  it("should work in several Lua states at once", function()
    local double = [[
      local sqlite = require("lsqlite3")
      local db = sqlite.open_memory()
      db:create_function("f", 1, function(ctx, x) ctx:result(x * 2) end)
      local result
      for v in db:urows("SELECT f(21)") do result = v end
      db:close()
      return result
    ]]
    -- references in the registry, so that both states have different ones
    local prepare = [[
      keep = require("lsqlite3").open_memory()
      for i = 1, 20 do keep:create_function("f" .. i, 0, print) end
      package.loaded.lsqlite3 = nil
    ]]
    assert.is_equal(42, load(double)())
    assert.is_equal(42, (lane(prepare .. double)[1]))
    assert.is_equal(42, load(double)())
  end)

  it("should not run functions of another Lua state", function()
    local db = sqlite3.open_memory()
    db:create_function("mine", 0, function(ctx) ctx:result(1) end)
    local result = lane([[
      local db = require("lsqlite3").open_ptr((...))
      db:create_function("yours", 0, function(ctx) ctx:result(2) end)
      local code, message = db:exec("SELECT mine()"), db:errmsg()
      local own = db:exec("SELECT yours()")
      db:close()
      return code, message, own
    ]], db:get_ptr())
    assert.is_equal(sqlite3.ERROR, result[1])
    assert.matches("another Lua state", result[2])
    assert.is_equal(sqlite3.OK, result[3])
    assert.is_equal(1, first(db, "SELECT mine()"))
    assert.is_equal(sqlite3.ERROR, db:exec("SELECT yours()"))
    assert.is_equal(sqlite3.OK, db:close())
  end)
end)
