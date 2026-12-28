# glua-db

A SQL query builder and connection driver layer for Garry's Mod.

The library is a maintained fork of
[GLua-MySQL-Wrapper](https://github.com/alexgrist/GLua-MySQL-Wrapper). It keeps
the legacy `mysql` global API and adds a driver layout with SQLite, mysqloo,
and [Selenite](https://github.com/blueshank-gh/selenite) backends.

## Architecture

- `lua/glua_db/sh_core.lua` holds the namespace, logging, callback helpers, and
  module aliases.
- `lua/glua_db/sh_dialect.lua` holds per-database SQL rendering rules.
- `lua/glua_db/sh_query.lua` holds the query builder. It renders SQL at
  `Execute()` time through the active dialect.
- `lua/glua_db/sh_transaction.lua` holds the transaction object and its
  serialized operation queue.
- `lua/glua_db/sv_driver_*.lua` holds the SQLite, mysqloo, and Selenite drivers.
- `lua/glua_db/sv_mysql.lua` creates the default instance and exposes the
  legacy `mysql` global.

Each `GLuaDB.New(options)` instance has its own `module`, `connection`, query
queue, and timer prefix. The default instance keeps the old global API:

```lua
mysql:SetModule("selenite")
mysql:Connect("127.0.0.1", "user", "pass", "database", 3306)
```

Module names:

- `sqlite` uses the GMod built-in `sql` library.
- `mysqloo` uses the `mysqloo` binary module.
- `selenite` uses `selenite.sql.mysql`. `mysql`, `mariadb`, and
  `selenite_mysql` are aliases for `selenite`.

## Selenite notes

The Selenite driver requires the Selenite LuaJIT module in
`garrysmod/lua/bin/`. It pumps `selenite.runtime()` in a shared `Think` hook
while at least one Selenite instance is active, enforces
`sv_hibernate_think 1`, maps `selenite.sql.null` to `nil`, and formats query
parameters because Selenite `0.9.0-pre` mis-encodes multi-parameter prepared
statements on real MySQL/MariaDB servers.

## Transactions

All drivers expose the same transaction surface: begin, query, commit,
rollback, and close. Savepoints and isolation levels are not exposed because
they are not available through every driver.

```lua
local tx = mysql:Transaction()
if ( !tx ) then return end

local query = tx:Select("ax_characters")
query:Where("id", characterID)
query:Callback(function(rows, status)
    if ( !status ) then
        tx:Rollback()
        return
    end

    local update = tx:Update("ax_characters")
    update:Update("lastPlayed", os.time())
    update:Where("id", characterID)
    update:Execute()

    tx:Commit(function(result, ok)
        -- ok is true on success
    end)
end)
query:Execute()
```

- `tx:Select/Insert/InsertIgnore/Update/Delete/Create/Alter/Drop/Truncate`
  build queries bound to the transaction.
- `tx:RawQuery` and `tx:Queue` work with the new transaction context.
- Only one transaction can be open per instance. Nested transactions are rejected.
- Normal queries on the instance are deferred until the transaction closes.
- If a transaction query fails, `Commit` rolls the transaction back and returns
  `status == false` to its callback. Call `Rollback` explicitly to close it.
- Selenite uses the native `client:transaction()` API. SQLite and mysqloo use
  `BEGIN`/`COMMIT`/`ROLLBACK` on the same connection, serialized through the
  transaction queue.

## Compatibility

The `mysql` global keeps the query methods used by Parallax:
`Select`, `Insert`, `InsertIgnore`, `Update`, `Delete`, `Drop`, `Truncate`,
`Create`, `Alter`, `Where`, `WhereEqual`, `WhereNotEqual`, `WhereLike`,
`WhereNotLike`, `WhereGT`, `WhereLT`, `WhereGTE`, `WhereLTE`, `WhereIn`,
`OrderByDesc`, `OrderByAsc`, `Callback`, `Execute`, `RawQuery`, `Queue`,
`Think`, `Escape`, `Connect`, `Disconnect`, `SetModule`, `IsConnected`,
`OnConnected`, and `OnConnectionFailed`.

Callbacks still receive `(result, status, lastID)`. NULL values from Selenite
are normalized to Lua `nil`, matching SQLite and mysqloo.

## Install

For Parallax, add the repository as a submodule under
`parallax/gamemode/framework/libraries/thirdparty/glua-db`. Parallax includes
the `sh_` and `sv_` files directly.

For another GMod project, include the files under
`lua/glua_db/` in realm order, with `sh_` files first and `sv_` files on the
server.

## License

MIT. See `LICENSE`. Based on GLua-MySQL-Wrapper by Alex Grist-Hucker.
