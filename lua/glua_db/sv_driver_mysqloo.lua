GLuaDB = GLuaDB or {}
GLuaDB.Drivers = GLuaDB.Drivers or {}

local UTF8MB4 = "ALTER DATABASE %s CHARACTER SET = utf8mb4 COLLATE = utf8mb4_unicode_ci"
local MODULE_NOT_EXIST = "[mysql] The %s module does not exist!\n"

local Driver = {
    Name = "mysqloo",
    Dialect = "mysql"
}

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

    local queryObj = instance.connection:query(query)
    queryObj:setOption(mysqloo.OPTION_NAMED_FIELDS)

    queryObj.onSuccess = function(q, result)
        if ( !callback ) then
            return
        end

        if ( GLuaDB.InvokeCallback(callback, result, true, tonumber(q:lastInsert())) ) then
            GLuaDB.Debug(true, string.format("[mysql] Query Success: %s\n", query))
        end
    end

    queryObj.onError = function(q, errorText)
        GLuaDB.Error(string.format("[mysql] MySQL Query Error!\nQuery: %s\n%s\n", query, errorText))

        if ( callback ) then
            GLuaDB.InvokeCallback(callback, errorText, false, nil)
        end

        GLuaDB.Debug(false, string.format("[mysql] Query Failed: %s\n", query))
    end

    queryObj:start()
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
