-- -*- coding: utf-8 -*-
-- Copyright (c) 2026 The OneLuaPro project authors
-- SPDX-License-Identifier: MIT
--
-- Tests for src/patches/02-results.patch: values that got lost or changed on
-- their way between Lua and SQLite, and errors that were not reported.
local sqlite3 = require("lsqlite3")

describe("lsqlite3 results", function()
  local db

  before_each(function()
    db = sqlite3.open_memory()
    db:exec("CREATE TABLE t(x); INSERT INTO t VALUES(1), (2), (3)")
  end)
  after_each(function() db:close() end)

  -- values of the first row
  local function first(sql, ...)
    local iterator, stmt = db:rows(sql, ...)
    local row = iterator(stmt)
    stmt:finalize()
    return row
  end

  -- result of an SQL function that is written in Lua
  local function call(f)
    db:create_function("f", 0, f)
    return first("SELECT f()")[1]
  end

  -- error message of such a function
  local function fail(f)
    db:create_function("f", 0, f)
    assert.is_equal(sqlite3.ERROR, db:exec("SELECT f()"))
    return db:errmsg()
  end

  it("should bind all values of a list", function()
    assert.are.same({ 1, "two", 3.5 }, first("SELECT ?, ?, ?", { 1, "two", 3.5 }))
    for a, b in db:urows("SELECT ?, ?", { 7, 8 }) do
      assert.are.same({ 7, 8 }, { a, b })
    end
  end)

  it("should bind all values of a table with names", function()
    for row in db:nrows("SELECT :a AS p, $b AS q", { a = "x", b = "y" }) do
      assert.are.same({ p = "x", q = "y" }, row)
    end
  end)

  it("should accept a table for a statement without parameters", function()
    assert.are.same({ 5 }, first("SELECT 5", {}))
  end)

  it("should explain a wrong number of values", function()
    assert.has.error(function() db:rows("SELECT ?, ?", 1) end,
      "Required either 2 parameters or a single table, got 1.")
  end)

  it("should return 64-bit integers from functions", function()
    assert.is_equal(5000000000, call(function(ctx) ctx:result_int(5000000000) end))
    assert.is_equal(math.mininteger,
      call(function(ctx) ctx:result_int(math.mininteger) end))
  end)

  it("should return booleans from functions as 1 and 0", function()
    assert.is_equal(1, call(function(ctx) ctx:result(true) end))
    assert.is_equal(0, call(function(ctx) ctx:result(false) end))
  end)

  it("should name the type of an invalid result", function()
    assert.matches("invalid result type table",
      fail(function(ctx) ctx:result({}) end))
  end)

  it("should give a message for every error object", function()
    local named = setmetatable({}, { __tostring = function() return "mine" end })
    local broken = setmetatable({}, { __tostring = function() error({}) end })
    assert.is_equal("plain", fail(function() error("plain", 0) end))
    assert.is_equal("mine", fail(function() error(named) end))
    assert.is_equal("(error object is a table value)",
      fail(function() error({}) end))
    assert.is_equal("error in error handling", fail(function() error(broken) end))
  end)

  it("should give a message for errors at the end of aggregates", function()
    db:create_aggregate("g", 0, function() end, function() error({}) end)
    assert.is_equal(sqlite3.ERROR, db:exec("SELECT g() FROM t"))
    assert.is_equal("(error object is a table value)", db:errmsg())
  end)

  it("should use the sign of large results of a collation", function()
    db:create_collation("up", function(a, b)
      return 2 ^ 40 * (a < b and -1 or a > b and 1 or 0)
    end)
    local seen = {}
    for x in db:urows("SELECT x FROM (SELECT 'b' x UNION ALL SELECT 'a' " ..
      "UNION ALL SELECT 'c') ORDER BY x COLLATE up") do
      seen[#seen + 1] = x
    end
    assert.are.same({ "a", "b", "c" }, seen)
  end)

  it("should stop if a collation fails", function()
    db:create_collation("bad", function() error("no") end)
    assert.is_equal(sqlite3.INTERRUPT,
      db:exec("SELECT x || '' AS y FROM t ORDER BY y COLLATE bad"))
    assert.is_equal(sqlite3.OK, db:exec("SELECT 1"))
  end)

  it("should report that a collation cannot be replaced", function()
    db:create_collation("c", function() return 0 end)
    local stmt = db:prepare("SELECT x FROM t")
    stmt:step()
    assert.error_matches(function()
      db:create_collation("c", function() return 0 end)
    end, "create_collation: .*active statements")
    stmt:finalize()
    assert.has_no.errors(function()
      db:create_collation("c", function() return 0 end)
    end)
  end)

  it("should release the table after a break", function()
    for _ in db:urows("SELECT x FROM t") do break end
    assert.is_equal(sqlite3.OK, db:exec("DROP TABLE t"))
  end)

  it("should release the table after an error in the loop", function()
    assert.has.errors(function()
      for _ in db:nrows("SELECT x FROM t") do error("stop") end
    end)
    assert.is_equal(sqlite3.OK, db:exec("DROP TABLE t"))
  end)

  it("should finalize statements with the attribute close", function()
    local copy
    do
      local stmt <close> = db:prepare("SELECT x FROM t")
      stmt:step()
      copy = stmt
    end
    assert.is_false(copy:isopen())
    assert.is_equal(sqlite3.OK, db:exec("DROP TABLE t"))
  end)

  it("should go on with a prepared statement after a break", function()
    local stmt = db:prepare("SELECT x FROM t")
    local seen = {}
    for x in stmt:urows() do seen[#seen + 1] = x break end
    for x in stmt:urows() do seen[#seen + 1] = x end
    stmt:finalize()
    assert.are.same({ 1, 2, 3 }, seen)
  end)
end)
