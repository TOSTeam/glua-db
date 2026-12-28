GLuaDB = GLuaDB or {}

local Transaction = {}
Transaction.__index = Transaction
GLuaDB.TransactionClass = Transaction

function GLuaDB.NewTransaction(instance)
    return setmetatable({
        instance = instance,
        driver = instance:GetDriver(),
        module = instance.module,
        backend = nil,
        state = "starting",
        operations = {},
        current = nil,
        bEndQueued = false,
        bHadError = false,
        lastError = nil
    }, Transaction)
end

function Transaction:Status()
    return self.state
end

function Transaction:IsActive()
    return self.state == "starting" or self.state == "active"
end

function Transaction:Escape(text)
    return self.instance:Escape(text)
end

function Transaction:Select(tableName)
    return GLuaDB.NewQuery(self, tableName, "SELECT")
end

function Transaction:Insert(tableName)
    return GLuaDB.NewQuery(self, tableName, "INSERT")
end

function Transaction:InsertIgnore(tableName)
    return GLuaDB.NewQuery(self, tableName, "INSERT IGNORE")
end

function Transaction:Update(tableName)
    return GLuaDB.NewQuery(self, tableName, "UPDATE")
end

function Transaction:Delete(tableName)
    return GLuaDB.NewQuery(self, tableName, "DELETE")
end

function Transaction:Drop(tableName)
    return GLuaDB.NewQuery(self, tableName, "DROP")
end

function Transaction:Truncate(tableName)
    return GLuaDB.NewQuery(self, tableName, "TRUNCATE")
end

function Transaction:Create(tableName)
    return GLuaDB.NewQuery(self, tableName, "CREATE")
end

function Transaction:Alter(tableName)
    return GLuaDB.NewQuery(self, tableName, "ALTER")
end

function Transaction:RawQuery(query, callback, flags, ...)
    if ( self.state == "closed" or self.bEndQueued ) then
        GLuaDB.Error("[mysql] Transaction Error! Transaction is not active.\n")
        GLuaDB.InvokeCallback(callback, false, false, nil)
        return
    end

    self.operations[#self.operations + 1] = {
        kind = "query",
        query = query,
        callback = callback,
        flags = flags,
        parameters = { ... }
    }

    self:_Drain()
end

function Transaction:Queue(query, callback, parameters)
    self:RawQuery(query, callback, nil, parameters)
end

function Transaction:Commit(callback)
    if ( self.state == "closed" or self.bEndQueued ) then
        GLuaDB.Error("[mysql] Transaction Error! Transaction is not active.\n")
        GLuaDB.InvokeCallback(callback, false, false, nil)
        return
    end

    self.bEndQueued = true
    self.operations[#self.operations + 1] = {
        kind = "commit",
        callback = callback
    }
    self:_Drain()
end

function Transaction:Rollback(callback)
    if ( self.state == "closed" or self.bEndQueued ) then
        GLuaDB.Error("[mysql] Transaction Error! Transaction is not active.\n")
        GLuaDB.InvokeCallback(callback, false, false, nil)
        return
    end

    self.bEndQueued = true
    self.operations[#self.operations + 1] = {
        kind = "rollback",
        callback = callback
    }
    self:_Drain()
end

function Transaction:Close()
    if ( !self:IsActive() or self.bEndQueued ) then
        return false
    end

    self:Rollback(nil)
    return true
end

function Transaction:_Opened(backend)
    if ( self.state != "starting" ) then
        return
    end

    if ( backend != nil ) then
        self.backend = backend
    end

    self.state = "active"
    self:_Drain()
end

function Transaction:_OpenFailed(errorText)
    if ( self.state == "closed" ) then
        return
    end

    errorText = tostring(errorText or "failed to start transaction")
    GLuaDB.Error("[mysql] Transaction Error! Unable to begin transaction: " .. errorText .. "\n")
    self:_Abort(errorText)
end

function Transaction:_Abort(errorText, bSkipFlush)
    if ( self.state == "closed" ) then
        return
    end

    self.state = "closed"
    local current = self.current
    local pending = self.operations
    self.current = nil
    self.operations = {}

    if ( self.instance.transaction == self ) then
        self.instance.transaction = nil
    end

    if ( self.driver ) then
        if ( self.driver.CloseTransaction ) then
            self.driver:CloseTransaction(self.instance, self)
        end
        if ( self.driver.OnTransactionClosed ) then
            self.driver:OnTransactionClosed(self.instance, self)
        end
    end

    if ( current and current.callback ) then
        GLuaDB.InvokeCallback(current.callback, false, false, nil)
    end

    for i = 1, #pending do
        local operation = pending[i]
        if ( operation.callback ) then
            GLuaDB.InvokeCallback(operation.callback, false, false, nil)
        end
    end

    if ( !bSkipFlush and self.instance._FlushDeferredQueries ) then
        self.instance:_FlushDeferredQueries()
    end
end

function Transaction:_Finish(result, status, lastID, callback)
    if ( self.state == "closed" ) then
        return
    end

    self.state = "closed"
    local pending = self.operations
    self.current = nil
    self.operations = {}

    if ( self.instance.transaction == self ) then
        self.instance.transaction = nil
    end

    if ( self.driver ) then
        if ( self.driver.CloseTransaction ) then
            self.driver:CloseTransaction(self.instance, self)
        end
        if ( self.driver.OnTransactionClosed ) then
            self.driver:OnTransactionClosed(self.instance, self)
        end
    end

    if ( callback ) then
        GLuaDB.InvokeCallback(callback, result, status, lastID)
    end

    for i = 1, #pending do
        local operation = pending[i]
        if ( operation.callback ) then
            GLuaDB.InvokeCallback(operation.callback, false, false, nil)
        end
    end

    if ( self.instance._FlushDeferredQueries ) then
        self.instance:_FlushDeferredQueries()
    end
end

function Transaction:_Drain()
    if ( self.state != "active" or self.current != nil ) then
        return
    end

    local operation = table.remove(self.operations, 1)
    if ( !operation ) then
        return
    end

    self.current = operation

    local function complete(result, status, lastID, errorText)
        if ( self.current != operation or self.state == "closed" ) then
            return
        end

        self.current = nil

        if ( operation.kind == "query" ) then
            if ( !status ) then
                self.bHadError = true
                self.lastError = errorText or "query failed"
            end

            GLuaDB.InvokeCallback(operation.callback, result, status, lastID)
            self:_Drain()
            return
        end

        self:_Finish(result, status, lastID, operation.callback)
    end

    if ( operation.kind == "query" ) then
        self.driver:QueryTransaction(self.instance, self, operation.query, complete, operation.flags, unpack(operation.parameters))
        return
    end

    if ( operation.kind == "commit" ) then
        if ( self.bHadError ) then
            local rollbackReason = self.lastError or "query failed"
            GLuaDB.Error("[mysql] Transaction Error! Commit rolled back: " .. tostring(rollbackReason) .. "\n")
            self.driver:RollbackTransaction(self.instance, self, function()
                complete(false, false, nil, rollbackReason)
            end)
            return
        end

        self.driver:CommitTransaction(self.instance, self, complete)
        return
    end

    self.driver:RollbackTransaction(self.instance, self, complete)
end
