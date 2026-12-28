GLuaDB = GLuaDB or {}

local Instance = {}
Instance.__index = Instance
GLuaDB.Instance = Instance

function GLuaDB.New(options)
    options = options or {}

    return setmetatable({
        module = GLuaDB.NormalizeModule(options.module or "sqlite"),
        connection = nil,
        name = options.name or "mysql",
        timerPrefix = options.timerPrefix or options.name or "mysql",
        queue = {},
        transaction = nil,
        deferredQueries = {}
    }, Instance)
end

function Instance:GetDriver()
    return GLuaDB.Drivers[self.module]
end

function Instance:SetModule(moduleName)
    if ( self.transaction != nil ) then
        GLuaDB.Error("[mysql] Transaction Error! Cannot change the module during a transaction.\n")
        return
    end

    self.module = GLuaDB.NormalizeModule(moduleName)
end

function Instance:Connect(host, username, password, database, port, socket, flags)
    port = port or 3306

    if ( self.transaction != nil ) then
        GLuaDB.Error("[mysql] Transaction Error! Cannot reconnect during a transaction.\n")
        return
    end

    local driver = self:GetDriver()
    if ( !driver ) then
        GLuaDB.Error(string.format("[mysql] Unsupported module \"%s\"!\n", tostring(self.module)))
        return
    end

    driver:Connect(self, host, username, password, database, port, socket, flags)
end

function Instance:RawQuery(query, callback, flags, ...)
    if ( self.transaction != nil ) then
        self.deferredQueries[#self.deferredQueries + 1] = {
            query = query,
            callback = callback,
            flags = flags,
            parameters = { ... }
        }
        return
    end

    local driver = self:GetDriver()
    if ( !driver ) then
        GLuaDB.Error(string.format("[mysql] Unsupported module \"%s\"!\n", tostring(self.module)))
        return
    end

    driver:RawQuery(self, query, callback, flags, ...)
end

function Instance:_FlushDeferredQueries()
    local deferred = self.deferredQueries
    if ( #deferred == 0 ) then
        return
    end

    self.deferredQueries = {}
    for i = 1, #deferred do
        local entry = deferred[i]
        self:RawQuery(entry.query, entry.callback, entry.flags, unpack(entry.parameters))
    end
end

function Instance:Transaction()
    if ( self.transaction != nil ) then
        GLuaDB.Error("[mysql] Transaction Error! A transaction is already active.\n")
        return nil
    end

    local driver = self:GetDriver()
    if ( !driver or !driver.BeginTransaction ) then
        GLuaDB.Error(string.format("[mysql] Unsupported transaction module \"%s\"!\n", tostring(self.module)))
        return nil
    end

    if ( !self:IsConnected() ) then
        GLuaDB.Error("[mysql] Transaction Error! Database is not connected.\n")
        return nil
    end

    local transaction = GLuaDB.NewTransaction(self)
    self.transaction = transaction
    driver:BeginTransaction(self, transaction)
    return transaction
end

function Instance:Queue(queryString, callback, parameters)
    if ( isstring(queryString) ) then
        self.queue[#self.queue + 1] = { queryString, callback, parameters }
    end
end

function Instance:Think()
    if ( #self.queue > 0 and istable(self.queue[1]) ) then
        local queueObject = self.queue[1]
        local queryString = queueObject[1]
        local callback = queueObject[2]
        local parameters = queueObject[3]

        if ( isstring(queryString) ) then
            self:RawQuery(queryString, callback, nil, parameters)
        end

        table.remove(self.queue, 1)
    end
end

function Instance:Escape(text)
    local driver = self:GetDriver()
    if ( driver and driver.Escape ) then
        return driver:Escape(self, text)
    end

    return tostring(text)
end

function Instance:Disconnect()
    local driver = self:GetDriver()
    local transaction = self.transaction
    if ( transaction ) then
        transaction:_Abort("connection disconnected", true)
    end

    if ( driver and driver.Disconnect ) then
        driver:Disconnect(self)
    end

    if ( transaction ) then
        self:_FlushDeferredQueries()
    end
end

function Instance:IsConnected()
    local driver = self:GetDriver()
    if ( driver and driver.IsConnected ) then
        return driver:IsConnected(self)
    end

    return false
end

function Instance:StartKeepAliveTimer()
    timer.Create(self.timerPrefix .. ".KeepAlive", 300, 0, function()
        local driver = GLuaDB.Drivers[self.module]
        if ( driver and driver.KeepAlive ) then
            driver:KeepAlive(self)
        end
    end)
end

function Instance:OnConnected()
    MsgC(Color(25, 235, 25), "[mysql] Connected to the database!\n")
    hook.Run("DatabaseConnected")
end

function Instance:OnConnectionFailed(errorText)
    GLuaDB.Error(string.format("[mysql] Unable to connect to the database!\n%s\n", tostring(errorText)))
    hook.Run("DatabaseConnectionFailed", errorText)
end

function Instance:Select(tableName)
    return GLuaDB.NewQuery(self, tableName, "SELECT")
end

function Instance:Insert(tableName)
    return GLuaDB.NewQuery(self, tableName, "INSERT")
end

function Instance:InsertIgnore(tableName)
    return GLuaDB.NewQuery(self, tableName, "INSERT IGNORE")
end

function Instance:Update(tableName)
    return GLuaDB.NewQuery(self, tableName, "UPDATE")
end

function Instance:Delete(tableName)
    return GLuaDB.NewQuery(self, tableName, "DELETE")
end

function Instance:Drop(tableName)
    return GLuaDB.NewQuery(self, tableName, "DROP")
end

function Instance:Truncate(tableName)
    return GLuaDB.NewQuery(self, tableName, "TRUNCATE")
end

function Instance:Create(tableName)
    return GLuaDB.NewQuery(self, tableName, "CREATE")
end

function Instance:Alter(tableName)
    return GLuaDB.NewQuery(self, tableName, "ALTER")
end

if ( GLuaDB.DebugLogger == nil ) then
    GLuaDB.DebugLogger = function(bSuccess, message)
        local ax = _G.ax
        if ( istable(ax) and istable(ax.util) and isfunction(ax.util.PrintDebug) ) then
            local successColor = rawget(_G, "color_success") or Color(100, 255, 100)
            local errorColor = rawget(_G, "color_error") or Color(255, 100, 100)
            ax.util:PrintDebug(bSuccess and successColor or errorColor, message)
        end
    end
end

local function InstallDefaultInstance()
    local existing = _G.mysql
    if ( istable(existing) and getmetatable(existing) == Instance ) then
        GLuaDB.Default = existing
        return existing
    end

    local instance = GLuaDB.New({
        module = "sqlite",
        name = "mysql",
        timerPrefix = "mysql"
    })

    _G.mysql = instance
    GLuaDB.Default = instance

    if ( istable(_G.ax) ) then
        _G.ax.mysql = instance
    end

    return instance
end

InstallDefaultInstance()
