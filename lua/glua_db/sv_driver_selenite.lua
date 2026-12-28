GLuaDB = GLuaDB or {}
GLuaDB.Drivers = GLuaDB.Drivers or {}

local SELENITE_PUMP_HOOK = "glua_db.selenitePump"
local SELENITE_HIBERNATE_CALLBACK = "glua_db.seleniteHibernate"
local UTF8MB4 = "ALTER DATABASE %s CHARACTER SET = utf8mb4 COLLATE = utf8mb4_unicode_ci"

local activeInstances = {}
local pendingQueries = {}
local bPumpActive = false
local lastDropped = nil

local function EnsureSeleniteModule()
    if ( type(_G.selenite) == "table" ) then
        return _G.selenite
    end

    local ok, err = pcall(require, "selenite")
    if ( !ok or type(_G.selenite) != "table" ) then
        return nil, tostring(err or "selenite table is missing")
    end

    return _G.selenite
end

local function EnsureSeleniteThink()
    local cv = GetConVar("sv_hibernate_think")
    if ( cv and cv:GetInt() != 1 ) then
        RunConsoleCommand("sv_hibernate_think", "1")
    end
end

local function SeleniteErrorMessage(err)
    if ( !istable(err) ) then
        return tostring(err)
    end

    local parts = {}
    if ( err.code != nil ) then
        parts[#parts + 1] = tostring(err.code)
    end
    if ( err.message != nil ) then
        parts[#parts + 1] = tostring(err.message)
    end
    if ( err.errno != nil ) then
        parts[#parts + 1] = "errno=" .. tostring(err.errno)
    end
    if ( err.sqlstate != nil ) then
        parts[#parts + 1] = "sqlstate=" .. tostring(err.sqlstate)
    end

    if ( #parts == 0 ) then
        return tostring(err)
    end

    return table.concat(parts, " ")
end

local function RunSeleniteRuntime()
    local seleniteModule = _G.selenite
    if ( type(seleniteModule) != "table" or type(seleniteModule.runtime) != "function" ) then
        return
    end

    local ok, stats, errors = pcall(seleniteModule.runtime)
    if ( !ok ) then
        GLuaDB.Error("[mysql] Selenite runtime error: " .. tostring(stats) .. "\n")
        return
    end

    if ( !istable(stats) ) then
        return
    end

    if ( istable(errors) ) then
        for i = 1, #errors do
            local err = errors[i]
            GLuaDB.Error("[mysql] Selenite callback error (" .. tostring(err.source) .. "): " .. tostring(err.message) .. "\n")
        end
    end

    local dropped = tonumber(stats.dropped) or 0
    if ( lastDropped != nil and dropped > lastDropped ) then
        GLuaDB.Error(string.format("[mysql] Selenite dropped %d event(s)\n", dropped - lastDropped))
    end
    lastDropped = dropped
end

local function UpdatePump()
    local bNeeded = next(activeInstances) != nil
    if ( bNeeded and !bPumpActive ) then
        hook.Add("Think", SELENITE_PUMP_HOOK, RunSeleniteRuntime)
        bPumpActive = true
    elseif ( !bNeeded and bPumpActive ) then
        hook.Remove("Think", SELENITE_PUMP_HOOK)
        bPumpActive = false
    end
end

local function DeactivateIfIdle(instance)
    if ( instance.connection == nil and (pendingQueries[instance] or 0) <= 0 ) then
        activeInstances[instance] = nil
    end

    UpdatePump()
end

local function NormalizeSeleniteResult(result)
    local seleniteModule = _G.selenite
    local nullValue = seleniteModule and seleniteModule.sql and seleniteModule.sql.null
    if ( nullValue == nil or !istable(result) ) then
        return result
    end

    local function normalize(value)
        if ( value == nullValue ) then
            return nil
        end
        if ( !istable(value) ) then
            return value
        end

        local normalized = {}
        for k, v in pairs(value) do
            local entry = normalize(v)
            if ( entry != nil ) then
                normalized[k] = entry
            end
        end
        return normalized
    end

    return normalize(result)
end

local function EscapeSeleniteString(client, value)
    local escaped, err = client:escape(tostring(value))
    if ( !isstring(escaped) ) then
        return nil, tostring(err or "escape failed")
    end

    return escaped
end

local function FormatSeleniteParameter(client, value, seleniteModule)
    local sqlModule = seleniteModule.sql
    if ( value == nil or (sqlModule and value == sqlModule.null) ) then
        return "NULL"
    end

    if ( isbool(value) ) then
        return value and "1" or "0"
    end

    if ( isnumber(value) ) then
        return tostring(value)
    end

    if ( istable(value) ) then
        local ok, json = pcall(util.TableToJSON, value)
        local escaped, err = EscapeSeleniteString(client, ok and json or "{}")
        if ( !escaped ) then
            return nil, err
        end
        return "'" .. escaped .. "'"
    end

    if ( isentity(value) or isvector(value) or isangle(value) or isfunction(value) ) then
        local escaped, err = EscapeSeleniteString(client, tostring(value))
        if ( !escaped ) then
            return nil, err
        end
        return "'" .. escaped .. "'"
    end

    if ( isstring(value) ) then
        local escaped, err = EscapeSeleniteString(client, value)
        if ( !escaped ) then
            return nil, err
        end
        return "'" .. escaped .. "'"
    end

    local escaped, err = EscapeSeleniteString(client, tostring(value))
    if ( !escaped ) then
        return nil, err
    end
    return "'" .. escaped .. "'"
end

local function CloseClientDeferred(client)
    timer.Simple(0, function()
        if ( client ) then
            pcall(function()
                client:close()
            end)
        end
    end)
end

local function PercentEncodeUrl(value)
    return (tostring(value or ""):gsub("([^%w%-%._~])", function(ch)
        return string.format("%%%02X", string.byte(ch))
    end))
end

local function BuildSeleniteUrl(host, username, password, database, port)
    host = tostring(host or "localhost")
    if ( string.find(host, ":", 1, true) and string.sub(host, 1, 1) != "[" ) then
        host = "[" .. host .. "]"
    end

    local userPart = PercentEncodeUrl(username or "")
    local passwordPart = password != nil and (":" .. PercentEncodeUrl(password)) or ""
    local databasePart = PercentEncodeUrl(database or "")

    return string.format("mysql://%s%s@%s:%d/%s", userPart, passwordPart, host, tonumber(port) or 3306, databasePart)
end

local Driver = {
    Name = "selenite",
    Dialect = "mysql"
}

function Driver:Connect(instance, host, username, password, database, port, socket, flags)
    local seleniteModule, loadError = EnsureSeleniteModule()
    if ( !seleniteModule ) then
        instance:OnConnectionFailed("Selenite module could not be loaded: " .. tostring(loadError) .. ". Install the Selenite LuaJIT module in garrysmod/lua/bin/.")
        return
    end

    local sqlDriver = seleniteModule.sql and seleniteModule.sql.mysql
    if ( type(sqlDriver) != "table" or type(sqlDriver.connect) != "function" ) then
        instance:OnConnectionFailed("Selenite SQL MySQL driver is not available")
        return
    end

    if ( instance.connection ) then
        if ( instance.connection:is_connected() ) then
            return
        end

        pcall(function()
            instance.connection:close()
        end)
        instance.connection = nil
    end

    EnsureSeleniteThink()

    local url = BuildSeleniteUrl(host, username, password, database, port)
    local bConnectedOnce = false
    local client
    local callbacks = {
        on_connect = function()
            if ( instance.connection != client ) then return end
            bConnectedOnce = true
            instance:RawQuery(string.format(UTF8MB4, database))
            instance:OnConnected()
        end,
        on_error = function(failedClient, err)
            if ( instance.connection != client ) then return end

            local errorText = SeleniteErrorMessage(err)
            if ( !bConnectedOnce ) then
                instance.connection = nil
                DeactivateIfIdle(instance)
                CloseClientDeferred(failedClient)
                instance:OnConnectionFailed(errorText)
                return
            end

            GLuaDB.Error("[mysql] Selenite connection error: " .. errorText .. "\n")
        end,
        on_disconnect = function(disconnectedClient, err)
            if ( instance.connection != client ) then return end

            if ( bConnectedOnce ) then
                GLuaDB.Error("[mysql] Selenite connection closed: " .. SeleniteErrorMessage(err) .. "\n")
            end

            bConnectedOnce = false
            instance.connection = nil
            DeactivateIfIdle(instance)
            CloseClientDeferred(disconnectedClient)
        end
    }

    local connectError
    client, connectError = sqlDriver.connect(url, callbacks)
    if ( !client ) then
        instance:OnConnectionFailed("Selenite connect failed: " .. tostring(connectError))
        return
    end

    instance.connection = client
    activeInstances[instance] = true
    lastDropped = nil
    UpdatePump()
    instance:StartKeepAliveTimer()
end

function Driver:RawQuery(instance, query, callback, flags, ...)
    local seleniteModule = EnsureSeleniteModule()
    local client = instance.connection
    if ( !seleniteModule or !client or !client:is_connected() ) then
        local errorText = "Selenite SQL client is not connected"
        GLuaDB.Error(string.format("[mysql] SQL Query Error!\nQuery: %s\n%s\n", query, errorText))
        GLuaDB.InvokeCallback(callback, false, false, nil)
        return
    end

    local parameters = { ... }
    if ( istable(parameters[1]) ) then
        parameters = parameters[1]
    end

    -- Selenite 0.9.0-pre writes multi-parameter COM_STMT_EXECUTE type blocks interleaved
    -- with values, which real MySQL/MariaDB servers reject. Inline escaped literals until
    -- a fixed Selenite release is pinned.
    local queryText = query
    if ( istable(parameters) and parameters[1] != nil ) then
        for i = 1, #parameters do
            local replacement, formatError = FormatSeleniteParameter(client, parameters[i], seleniteModule)
            if ( !replacement ) then
                GLuaDB.Error(string.format("[mysql] SQL Parameter Error!\nQuery: %s\n%s\n", query, tostring(formatError)))
                GLuaDB.InvokeCallback(callback, false, false, nil)
                return
            end

            local replaced
            queryText, replaced = string.gsub(queryText, "%?", function()
                return replacement
            end, 1)
            if ( replaced == 0 ) then
                break
            end
        end
    end

    local function finishQuery(result, status, lastID)
        pendingQueries[instance] = math.max(0, (pendingQueries[instance] or 0) - 1)
        DeactivateIfIdle(instance)
        GLuaDB.InvokeCallback(callback, result, status, lastID)
    end

    local request, queryError = client:query(queryText, nil, {
        on_response = function(result)
            local lastID = 0
            if ( istable(result) and result.last_insert_id != nil ) then
                lastID = tonumber(result.last_insert_id) or 0
            end

            local normalized = NormalizeSeleniteResult(result)
            finishQuery(normalized, true, lastID)
            GLuaDB.Debug(true, string.format("[mysql] Query Success: %s\n", query))
        end,
        on_error = function(queryErrorTable)
            local errorText = SeleniteErrorMessage(queryErrorTable)
            GLuaDB.Error(string.format("[mysql] SQL Query Error!\nQuery: %s\n%s\n", query, errorText))
            finishQuery(false, false, nil)
            GLuaDB.Debug(false, string.format("[mysql] Query Failed: %s\n", query))
        end
    })

    if ( !request ) then
        GLuaDB.Error(string.format("[mysql] SQL Query Error!\nQuery: %s\n%s\n", query, tostring(queryError)))
        GLuaDB.InvokeCallback(callback, false, false, nil)
        return
    end

    pendingQueries[instance] = (pendingQueries[instance] or 0) + 1
    activeInstances[instance] = true
    UpdatePump()
end

function Driver:Escape(instance, text)
    local client = instance.connection
    if ( client ) then
        local escaped, err = client:escape(tostring(text))
        if ( isstring(escaped) ) then
            return escaped
        end

        GLuaDB.Error("[mysql] Selenite escape failed: " .. tostring(err) .. "\n")
        return tostring(text)
    end

    return tostring(text)
end

function Driver:Disconnect(instance)
    local client = instance.connection
    if ( !client ) then
        return
    end

    instance.connection = nil
    pcall(function()
        client:close()
    end)
    DeactivateIfIdle(instance)
end

function Driver:IsConnected(instance)
    return instance.connection != nil and instance.connection:is_connected() or false
end

function Driver:KeepAlive(instance)
    local client = instance.connection
    if ( !client or !client:is_connected() ) then
        return
    end

    local request, err = client:query("SELECT 1")
    if ( !request ) then
        GLuaDB.Error("[mysql] Selenite keepalive query failed: " .. tostring(err) .. "\n")
        return
    end

    request:on_error(function(queryError)
        GLuaDB.Error("[mysql] Selenite keepalive failed: " .. SeleniteErrorMessage(queryError) .. "\n")
    end)
end

GLuaDB.Drivers.selenite = Driver

cvars.RemoveChangeCallback("sv_hibernate_think", SELENITE_HIBERNATE_CALLBACK)
cvars.AddChangeCallback("sv_hibernate_think", function(_, _, newValue)
    if ( next(activeInstances) != nil and tonumber(newValue) != 1 ) then
        EnsureSeleniteThink()
    end
end, SELENITE_HIBERNATE_CALLBACK)
