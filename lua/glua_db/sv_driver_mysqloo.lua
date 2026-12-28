GLuaDB = GLuaDB or {}
GLuaDB.Drivers = GLuaDB.Drivers or {}

local UTF8MB4 = "ALTER DATABASE %s CHARACTER SET = utf8mb4 COLLATE = utf8mb4_unicode_ci"
local MODULE_NOT_EXIST = "[mysql] The %s module does not exist!\n"

local Driver = {
    Name = "mysqloo",
    Dialect = "mysql"
}

local function ExecuteQuery(instance, query, callback, ...)
    if ( !instance.connection ) then
        callback(false, false, nil, "MySQL connection is not available")
        return
    end

    local parameters = { ... }
    if ( istable(parameters[1]) ) then
        parameters = parameters[1]
    end

    if ( istable(parameters) and parameters[1] != nil ) then
        for i = 1, #parameters do
            local value = parameters[i]
            local replacement = "NULL"

            if ( value == nil ) then
                replacement = "NULL"
            elseif ( istable(value) ) then
                local ok, json = pcall(util.TableToJSON, value)
                json = ok and json or "{}"
                replacement = "'" .. instance:Escape(json) .. "'"
            elseif ( isnumber(value) ) then
                replacement = tostring(value)
            elseif ( isbool(value) ) then
                replacement = value and "1" or "0"
            else
                replacement = "'" .. instance:Escape(tostring(value)) .. "'"
            end

            query = string.gsub(query, "%?", function()
                return replacement
            end, 1)
        end
    end

    local queryObject = instance.connection:query(query)
    if ( !queryObject ) then
        callback(false, false, nil, "MySQL query creation failed")
        return
    end

    queryObject:setOption(mysqloo.OPTION_NAMED_FIELDS)

    queryObject.onSuccess = function(queryHandle, result)
        callback(result, true, tonumber(queryHandle:lastInsert()), nil)
    end

    queryObject.onError = function(queryHandle, errorText)
        callback(false, false, nil, errorText)
    end

    queryObject:start()
end

function Driver:Connect(instance, host, username, password, database, port, socket, flags)
    if ( !istable(mysqloo) ) then
        require("mysqloo")
    end

    if ( !mysqloo ) then
        GLuaDB.Error(string.format(MODULE_NOT_EXIST, "mysqloo"))
        return
    end

    if ( instance.connection and instance.connection:ping() ) then
        return
    end

    local clientFlag = flags or 0
    if ( !isstring(socket) ) then
        instance.connection = mysqloo.connect(host, username, password, database, port)
    else
        instance.connection = mysqloo.connect(host, username, password, database, port, socket, clientFlag)
    end

    instance.connection.onConnected = function(connection)
        local success, errorMessage = connection:setCharacterSet("utf8mb4")
        if ( !success ) then
            GLuaDB.Error("Failed to set MySQL encoding!\n")
            GLuaDB.Error(tostring(errorMessage) .. "\n")
        else
            instance:RawQuery(string.format(UTF8MB4, database))
        end

        instance:OnConnected()
    end

    instance.connection.onConnectionFailed = function(_, errorText)
        instance:OnConnectionFailed(errorText)
    end

    instance.connection:connect()
    instance:StartKeepAliveTimer()
end

function Driver:RawQuery(instance, query, callback, flags, ...)
    ExecuteQuery(instance, query, function(result, status, lastID, errorText)
        if ( status ) then
            if ( callback ) then
                if ( GLuaDB.InvokeCallback(callback, result, true, lastID) ) then
                    GLuaDB.Debug(true, string.format("[mysql] Query Success: %s\n", query))
                end
            end
            return
        end

        GLuaDB.Error(string.format("[mysql] MySQL Query Error!\nQuery: %s\n%s\n", query, tostring(errorText)))

        if ( callback ) then
            GLuaDB.InvokeCallback(callback, errorText, false, nil)
        end

        GLuaDB.Debug(false, string.format("[mysql] Query Failed: %s\n", query))
    end, ...)
end

function Driver:BeginTransaction(instance, tx)
    ExecuteQuery(instance, "START TRANSACTION", function(_, status, _, errorText)
        if ( !status ) then
            tx:_OpenFailed(errorText)
            return
        end

        tx:_Opened()
    end)
end

function Driver:QueryTransaction(instance, tx, query, callback, flags, ...)
    ExecuteQuery(instance, query, function(result, status, lastID, errorText)
        if ( !status ) then
            GLuaDB.Error(string.format("[mysql] SQL Query Error!\nQuery: %s\n%s\n", query, tostring(errorText)))
            callback(false, false, nil, errorText)
            return
        end

        callback(result, true, lastID, nil)
    end, ...)
end

function Driver:CommitTransaction(instance, tx, callback)
    ExecuteQuery(instance, "COMMIT", function(result, status, _, errorText)
        if ( !status ) then
            GLuaDB.Error("[mysql] Transaction Error! COMMIT failed: " .. tostring(errorText) .. "\n")
            callback(false, false, nil, errorText)
            return
        end

        callback(result, true, 0, nil)
    end)
end

function Driver:RollbackTransaction(instance, tx, callback)
    ExecuteQuery(instance, "ROLLBACK", function(result, status, _, errorText)
        if ( !status ) then
            GLuaDB.Error("[mysql] Transaction Error! ROLLBACK failed: " .. tostring(errorText) .. "\n")
            callback(false, false, nil, errorText)
            return
        end

        callback(result, true, 0, nil)
    end)
end

function Driver:CloseTransaction(instance, tx)
end

function Driver:OnTransactionClosed(instance, tx)
end

function Driver:Escape(instance, text)
    if ( instance.connection ) then
        return instance.connection:escape(text)
    end

    return tostring(text)
end

function Driver:Disconnect(instance)
    if ( instance.connection ) then
        instance.connection:disconnect(true)
    end
end

function Driver:IsConnected(instance)
    return instance.connection != nil and instance.connection:ping() or false
end

function Driver:KeepAlive(instance)
    if ( instance.connection ) then
        instance.connection:ping()
    end
end

GLuaDB.Drivers.mysqloo = Driver
