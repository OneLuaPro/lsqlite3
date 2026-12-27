# lsqlite3

`lsqlite3` is a thin wrapper around the public domain **SQLite3** database engine. Most SQLite3 functions are accessible via an object-oriented interface to either database or SQL statement objects. This specific `lsqlite3` bundle is designed for [OneLuaPro](https://github.com/OneLuaPro) and provides a modernized, high-performance build of the SQLite3 Lua bindings, integrating cutting-edge extensions and security features. It currently comprises:

- [LuaSQLite3](https://lua.sqlite.org/home/index) v0.9.7
- [SQLite](https://www.sqlite.org/) v3.55.0
- [SQLean](https://github.com/OneLuaPro/sqlean) v0.28.4

## Project Scope & Architecture

- **Core Engine**: Rebuilt from the ground up using the latest LuaSQLite3 sources as a foundation, ensuring full compatibility with **Lua 5.5** and upwards.
- **Modern SQLite**: Powered by most recent SQLite, offering the latest performance optimizations, security patches, and advanced SQL features.
- **SQLean Integration**: Fully integrated with the SQLean ecosystem. Users have access to both standard SQLite commands and a vast extended standard library, including modules for Crypto, FileIO, Regexp, Fuzzy matching, and more.
- **Thread-Safety**: Compiled with native thread-safety support, making it suitable for multi-threaded Lua environments and complex application architectures.
- **Dual-Tier Testing**:
  - **Legacy Reliability**: Verified against the historical **lsqlite3 test bench** (porting 1,024 assertions to a modern environment) to ensure 100% backward compatibility.
  - **Modern Validation**: Includes a new [busted](https://github.com/OneLuaPro/busted) test suite specifically designed to verify extended SQLean functionality and cross-check it against native libraries such as [LuaFileSystem](https://github.com/OneLuaPro/luafilesystem) or [lua-openssl](https://github.com/OneLuaPro/lua-openssl).

## Differences from Upstream

`lsqlite3.c` is downloaded from [lua.sqlite.org](https://lua.sqlite.org/) while CMake configures the build, then the patches in `src/patches` are applied to a copy of it. A new version of `lsqlite3.c` that no longer fits stops the build with an error.

`01-crashes.patch` corrects errors that could crash the program (use of released memory):

- Databases can be closed after empty statements or statements closed by `db:close_vm()` were collected.
- Functions, collations and hooks work after the coroutine that has created them is gone.
- The module can be loaded in several Lua states of a process, for example with `lanes`.
- A backup is finished when its source or target is closed.
- Database objects made with `sqlite3.open_ptr()` share the connection, the last one closes it. A function or hook only runs in the Lua state that has created it. In another state, a function gives the error `function was created by another Lua state`, a hook is not called, and a collation interrupts the statement.

Inside a callback (function, collation or hook), these calls are now errors instead of a crash:

- `db:close()` and `db:close_vm()` of the database that is running the callback
- `stmt:step()`, `stmt:reset()` and `stmt:finalize()` of the statement that is running the callback, and all methods of a backup that is running it

`02-results.patch` corrects values that were lost or changed without an error:

- `db:rows()`, `db:nrows()` and `db:urows()` bind all values of a table with parameters, not only the first one: `db:rows("SELECT * FROM t WHERE a = ? AND b = ?", { 1, 2 })`. With names, use `:name` or `$name` in the statement and `{ name = value }`.
- `ctx:result_int()` returns all 64 bits of an integer, `ctx:result()` accepts booleans (1 and 0).
- Strings of more than 4 GiB were cut, now they give the SQLite error `string or blob too big`.
- An error object that is not a string gives a message, from its `__tostring` metamethod if it has one.
- An error in a collation interrupts the statement (`sqlite3.INTERRUPT`). `db:create_collation()` raises an error if SQLite refuses the collation.
- The loop `for ... in db:rows(...)` (also `nrows` and `urows`) finalizes its statement when it ends with `break` or an error, so the table is not locked any longer. A variable `local stmt <close> = db:prepare(...)` is finalized at the end of its block.
- `sqlite3.AUTH` is defined.

The tests are in `spec/lsqlite3_safety_spec.lua` and `spec/lsqlite3_results_spec.lua`.

## Documentation

CMake makes `lsqlite3.html` with pandoc from `doc/oneluapro.md.in` (introduction for OneLuaPro) and `doc/lsqlite3.wiki` in the downloaded archive. `03-documentation.patch` corrects upstream's text: missing parameters, second names and constants, examples that did not run, and the changes listed above.

The filter `doc/oneluapro.lua` removes the chapters on downloading and installing. It also compares the page with the function tables and constants in `lsqlite3.c`: a function that is not documented, a documented function that does not exist and a dead link stop the build. The style `doc/lsqlite3.css` is the one of `sqlean.html`.

## License

For licensing information, see `https://github.com/OneLuaPro/lsqlite3/blob/master/LICENSE`.

