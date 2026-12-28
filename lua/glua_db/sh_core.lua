GLuaDB = GLuaDB or {}

GLuaDB.Version = "2.1.0"
GLuaDB.Drivers = GLuaDB.Drivers or {}
GLuaDB.Dialects = GLuaDB.Dialects or {}

GLuaDB.ModuleAliases = GLuaDB.ModuleAliases or {
    mysql = "selenite",
    mariadb = "selenite",
    selenite_mysql = "selenite"
}

function GLuaDB.NormalizeModule(moduleName)
    if ( !isstring(moduleName) or moduleName == "" ) then
        return "sqlite"
    end

    return GLuaDB.ModuleAliases[moduleName] or moduleName
end

function GLuaDB.Debug(bSuccess, message)
    if ( isfunction(GLuaDB.DebugLogger) ) then
        GLuaDB.DebugLogger(bSuccess, message)
    end
end

function GLuaDB.Error(message)
    if ( isfunction(GLuaDB.ErrorLogger) ) then
        GLuaDB.ErrorLogger(message)
        return
    end

    ErrorNoHalt(message)
end

function GLuaDB.InvokeCallback(callback, result, status, lastID)
    if ( !isfunction(callback) ) then
        return true
    end

    local ok, err = pcall(callback, result, status, lastID)
    if ( !ok ) then
        GLuaDB.Error(string.format("[mysql] SQL Callback Error!\n%s\n", tostring(err)))
        return false
    end

    return true
end
