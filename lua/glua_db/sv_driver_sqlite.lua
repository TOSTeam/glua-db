GLuaDB = GLuaDB or {}
GLuaDB.Drivers = GLuaDB.Drivers or {}

local Driver = {
    Name = "sqlite",
    Dialect = "sqlite"
}

local function CoerceParameters(parameters)
    local coerced = {}
    for i = 1, #parameters do
        local value = parameters[i]
        if ( istable(value) ) then
            local ok, json = pcall(util.TableToJSON, value)
            coerced[i] = ok and json or "{}"
        elseif ( isbool(value) ) then
            coerced[i] = value and 1 or 0
        elseif ( isfunction(value) or isentity(value) or isvector(value) or isangle(value) ) then
            coerced[i] = tostring(value)
        else
            coerced[i] = value
        end
    end

    return coerced
end

function Driver:Connect(instance)
    instance:OnConnected()
end

function Driver:RawQuery(instance, query, callback, flags, ...)
    local parameters = { ... }
    if ( istable(parameters[1]) ) then
        parameters = parameters[1]
    end

    local result
    if ( istable(parameters) and parameters[1] != nil ) then
        result = sql.QueryTyped(query, unpack(CoerceParameters(parameters)))
    else
        result = sql.Query(query)
    end

    if ( result == false ) then
        local errorMsg = sql.LastError() or "Unknown SQL error"
        GLuaDB.Error(string.format("[mysql] SQL Query Error!\nQuery: %s\n%s\n", query, errorMsg))
        return
    end

    if ( callback ) then
        local lastID = tonumber(sql.QueryValue("SELECT last_insert_rowid()"))
        if ( GLuaDB.InvokeCallback(callback, result, true, lastID) ) then
            GLuaDB.Debug(true, string.format("[mysql] Query Success: %s\n", query))
        end
    end
end

function Driver:Escape(instance, text)
    local ok, res = pcall(function()
        return sql.QueryTyped("SELECT quote(?) AS v", tostring(text))
    end)

    if ( ok and istable(res) and res[1] and res[1].v ) then
        local quoted = res[1].v
        if ( quoted == "NULL" ) then return "NULL" end
        if ( string.sub(quoted, 1, 1) == "'" and string.sub(quoted, -1) == "'" ) then
            return string.sub(quoted, 2, -2)
        end
        return quoted
    end

    return tostring(text)
end

function Driver:Disconnect(instance)
end

function Driver:IsConnected(instance)
    return true
end

GLuaDB.Drivers.sqlite = Driver
