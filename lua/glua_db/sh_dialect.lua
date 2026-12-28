GLuaDB = GLuaDB or {}
GLuaDB.Dialects = GLuaDB.Dialects or {}

local SQLITE_TYPE_REPLACEMENTS = {
    { "UNSIGNED ", "" },
    { "NOT NULL AUTO_INCREMENT", "" },
    { "AUTO_INCREMENT", "" },
    { "INT%(%d*%)", "INTEGER" },
    { "INT ", "INTEGER" }
}

local function QuoteIdentifier(name)
    return "`" .. tostring(name) .. "`"
end

local function NormalizeSqliteType(typeText)
    local result = typeText
    for i = 1, #SQLITE_TYPE_REPLACEMENTS do
        result = string.gsub(result, SQLITE_TYPE_REPLACEMENTS[i][1], SQLITE_TYPE_REPLACEMENTS[i][2])
    end

    return result
end

GLuaDB.Dialects.mysql = {
    Name = "mysql",
    QuoteIdentifier = QuoteIdentifier,
    InsertIgnore = "INSERT IGNORE INTO",
    NormalizeCreateType = function(typeText)
        return typeText
    end,
    NormalizeAlterAddType = function(typeText)
        return typeText
    end,
    CanDropColumn = true
}

GLuaDB.Dialects.sqlite = {
    Name = "sqlite",
    QuoteIdentifier = QuoteIdentifier,
    InsertIgnore = "INSERT OR IGNORE INTO",
    NormalizeCreateType = NormalizeSqliteType,
    NormalizeAlterAddType = NormalizeSqliteType,
    CanDropColumn = false
}

function GLuaDB.GetDialect(moduleName)
    local driver = GLuaDB.Drivers[moduleName]
    local dialectName = driver and driver.Dialect or "mysql"
    return GLuaDB.Dialects[dialectName] or GLuaDB.Dialects.mysql
end
