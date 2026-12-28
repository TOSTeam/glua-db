GLuaDB = GLuaDB or {}

local Query = {}
Query.__index = Query
GLuaDB.QueryClass = Query

function Query.New(instance, tableName, queryType)
    local query = setmetatable({}, Query)
    query.instance = instance
    query.tableName = tableName
    query.queryType = queryType
    query.selectList = {}
    query.insertList = {}
    query.updateList = {}
    query.createList = {}
    query.whereList = {}
    query.orderByList = {}
    return query
end

function GLuaDB.NewQuery(instance, tableName, queryType)
    return Query.New(instance, tableName, queryType)
end

function Query:Escape(text)
    return self.instance:Escape(tostring(text))
end

function Query:ForTable(tableName)
    self.tableName = tableName
end

function Query:Where(key, value)
    self:WhereEqual(key, value)
end

function Query:WhereEqual(key, value)
    if ( value == nil ) then
        self.whereList[#self.whereList + 1] = { key = key, nullClause = "IS NULL" }
        return
    end

    self.whereList[#self.whereList + 1] = { key = key, operator = "=", value = value }
end

function Query:WhereNotEqual(key, value)
    if ( value == nil ) then
        self.whereList[#self.whereList + 1] = { key = key, nullClause = "IS NOT NULL" }
        return
    end

    self.whereList[#self.whereList + 1] = { key = key, operator = "!=", value = value }
end

function Query:WhereLike(key, value, format)
    format = format or "%%%s%%"
    self.whereList[#self.whereList + 1] = { key = key, operator = "LIKE", value = string.format(format, value) }
end

function Query:WhereNotLike(key, value, format)
    format = format or "%%%s%%"
    self.whereList[#self.whereList + 1] = { key = key, operator = "NOT LIKE", value = string.format(format, value) }
end

function Query:WhereGT(key, value)
    self.whereList[#self.whereList + 1] = { key = key, operator = ">", value = value }
end

function Query:WhereLT(key, value)
    self.whereList[#self.whereList + 1] = { key = key, operator = "<", value = value }
end

function Query:WhereGTE(key, value)
    self.whereList[#self.whereList + 1] = { key = key, operator = ">=", value = value }
end

function Query:WhereLTE(key, value)
    self.whereList[#self.whereList + 1] = { key = key, operator = "<=", value = value }
end

function Query:WhereIn(key, value)
    value = istable(value) and value or { value }
    self.whereList[#self.whereList + 1] = { key = key, inValues = value }
end

function Query:OrderByDesc(key)
    self.orderByList[#self.orderByList + 1] = { key = key, direction = "DESC" }
end

function Query:OrderByAsc(key)
    self.orderByList[#self.orderByList + 1] = { key = key, direction = "ASC" }
end

function Query:Callback(queryCallback)
    self.callback = queryCallback
end

function Query:Select(fieldName)
    self.selectList[#self.selectList + 1] = fieldName
end

function Query:Insert(key, value)
    self.insertList[#self.insertList + 1] = { key, value }
end

function Query:Update(key, value)
    self.updateList[#self.updateList + 1] = { key, value }
end

function Query:Create(key, value)
    self.createList[#self.createList + 1] = { key, value }
end

function Query:Add(key, value)
    self.add = { key, value }
end

function Query:Drop(key)
    self.drop = key
end

function Query:PrimaryKey(key)
    self.primaryKey = key
end

function Query:Limit(value)
    self.limit = value
end

function Query:Offset(value)
    self.offset = value
end

local function RequireTableName(queryObj)
    if ( isstring(queryObj.tableName) ) then
        return true
    end

    GLuaDB.Error("[mysql] No table name specified!\n")
    return false
end

local function AppendWhere(queryString, parameters, whereList, dialect)
    if ( !istable(whereList) or #whereList == 0 ) then
        return
    end

    queryString[#queryString + 1] = " WHERE "
    local whereStrings = {}

    for i = 1, #whereList do
        local clause = whereList[i]
        local key = dialect.QuoteIdentifier(clause.key)

        if ( clause.nullClause ) then
            whereStrings[#whereStrings + 1] = key .. " " .. clause.nullClause
        elseif ( clause.inValues ) then
            local placeholders = {}
            for j = 1, #clause.inValues do
                placeholders[j] = "?"
                parameters[#parameters + 1] = clause.inValues[j]
            end
            whereStrings[#whereStrings + 1] = key .. " IN (" .. table.concat(placeholders, ", ") .. ")"
        else
            whereStrings[#whereStrings + 1] = key .. " " .. clause.operator .. " ?"
            parameters[#parameters + 1] = clause.value
        end
    end

    queryString[#queryString + 1] = table.concat(whereStrings, " AND ")
end

local function BuildSelectQuery(queryObj, dialect)
    local queryString = { "SELECT" }
    local parameters = {}

    if ( #queryObj.selectList == 0 ) then
        queryString[#queryString + 1] = " *"
    else
        local fields = {}
        for i = 1, #queryObj.selectList do
            fields[i] = dialect.QuoteIdentifier(queryObj.selectList[i])
        end
        queryString[#queryString + 1] = " " .. table.concat(fields, ", ")
    end

    if ( !RequireTableName(queryObj) ) then
        return nil
    end

    queryString[#queryString + 1] = " FROM " .. dialect.QuoteIdentifier(queryObj.tableName) .. " "
    AppendWhere(queryString, parameters, queryObj.whereList, dialect)

    if ( #queryObj.orderByList > 0 ) then
        local orderList = {}
        for i = 1, #queryObj.orderByList do
            local order = queryObj.orderByList[i]
            orderList[i] = dialect.QuoteIdentifier(order.key) .. " " .. order.direction
        end
        queryString[#queryString + 1] = " ORDER BY "
        queryString[#queryString + 1] = table.concat(orderList, ", ")
    end

    if ( isnumber(queryObj.limit) ) then
        queryString[#queryString + 1] = " LIMIT "
        queryString[#queryString + 1] = queryObj.limit
    end

    if ( isnumber(queryObj.offset) ) then
        queryString[#queryString + 1] = " OFFSET "
        queryString[#queryString + 1] = queryObj.offset
    end

    return table.concat(queryString), parameters
end

local function BuildInsertQuery(queryObj, bIgnore, dialect)
    local suffix = bIgnore and dialect.InsertIgnore or "INSERT INTO"
    local queryString = { suffix }
    local keyList = {}
    local valueList = {}
    local parameters = {}

    if ( !RequireTableName(queryObj) ) then
        return nil
    end

    queryString[#queryString + 1] = " " .. dialect.QuoteIdentifier(queryObj.tableName)

    for i = 1, #queryObj.insertList do
        local column = queryObj.insertList[i][1]
        local value = queryObj.insertList[i][2]
        keyList[#keyList + 1] = dialect.QuoteIdentifier(column)

        if ( value == nil ) then
            valueList[#valueList + 1] = "NULL"
        else
            valueList[#valueList + 1] = "?"
            parameters[#parameters + 1] = value
        end
    end

    if ( #keyList == 0 ) then
        return nil
    end

    queryString[#queryString + 1] = " (" .. table.concat(keyList, ", ") .. ")"
    queryString[#queryString + 1] = " VALUES (" .. table.concat(valueList, ", ") .. ")"

    return table.concat(queryString), parameters
end

local function BuildUpdateQuery(queryObj, dialect)
    local queryString = { "UPDATE" }
    local parameters = {}

    if ( !RequireTableName(queryObj) ) then
        return nil
    end

    queryString[#queryString + 1] = " " .. dialect.QuoteIdentifier(queryObj.tableName)

    if ( #queryObj.updateList > 0 ) then
        local updateList = {}
        queryString[#queryString + 1] = " SET"

        for i = 1, #queryObj.updateList do
            local column = queryObj.updateList[i][1]
            local value = queryObj.updateList[i][2]
            local quotedColumn = dialect.QuoteIdentifier(column)

            if ( value == nil ) then
                updateList[#updateList + 1] = quotedColumn .. " = NULL"
            else
                updateList[#updateList + 1] = quotedColumn .. " = ?"
                parameters[#parameters + 1] = value
            end
        end

        queryString[#queryString + 1] = " " .. table.concat(updateList, ", ")
    end

    AppendWhere(queryString, parameters, queryObj.whereList, dialect)

    if ( isnumber(queryObj.offset) ) then
        queryString[#queryString + 1] = " OFFSET "
        queryString[#queryString + 1] = queryObj.offset
    end

    return table.concat(queryString), parameters
end

local function BuildDeleteQuery(queryObj, dialect)
    local queryString = { "DELETE FROM" }
    local parameters = {}

    if ( !RequireTableName(queryObj) ) then
        return nil
    end

    queryString[#queryString + 1] = " " .. dialect.QuoteIdentifier(queryObj.tableName)
    AppendWhere(queryString, parameters, queryObj.whereList, dialect)

    if ( isnumber(queryObj.limit) ) then
        queryString[#queryString + 1] = " LIMIT "
        queryString[#queryString + 1] = queryObj.limit
    end

    return table.concat(queryString), parameters
end

local function BuildDropQuery(queryObj, dialect)
    if ( !RequireTableName(queryObj) ) then
        return nil
    end

    return "DROP TABLE " .. dialect.QuoteIdentifier(queryObj.tableName), {}
end

local function BuildTruncateQuery(queryObj, dialect)
    if ( !RequireTableName(queryObj) ) then
        return nil
    end

    return "TRUNCATE TABLE " .. dialect.QuoteIdentifier(queryObj.tableName), {}
end

local function BuildCreateQuery(queryObj, dialect)
    if ( !RequireTableName(queryObj) ) then
        return nil
    end

    local queryString = { "CREATE TABLE IF NOT EXISTS " .. dialect.QuoteIdentifier(queryObj.tableName) .. " (" }

    if ( #queryObj.createList > 0 ) then
        local createList = {}
        for i = 1, #queryObj.createList do
            local column = dialect.QuoteIdentifier(queryObj.createList[i][1])
            local typeText = dialect.NormalizeCreateType(queryObj.createList[i][2])
            createList[#createList + 1] = column .. " " .. typeText
        end
        queryString[#queryString + 1] = " " .. table.concat(createList, ", ")
    end

    if ( isstring(queryObj.primaryKey) ) then
        queryString[#queryString + 1] = ", PRIMARY KEY"
        queryString[#queryString + 1] = " (" .. dialect.QuoteIdentifier(queryObj.primaryKey) .. ")"
    end

    queryString[#queryString + 1] = " )"

    return table.concat(queryString), {}
end

local function BuildAlterQuery(queryObj, dialect)
    if ( !RequireTableName(queryObj) ) then
        return nil
    end

    local queryString = { "ALTER TABLE " .. dialect.QuoteIdentifier(queryObj.tableName) }

    if ( istable(queryObj.add) ) then
        local typeText = dialect.NormalizeAlterAddType(queryObj.add[2])
        queryString[#queryString + 1] = " ADD " .. dialect.QuoteIdentifier(queryObj.add[1]) .. " " .. typeText
    elseif ( isstring(queryObj.drop) ) then
        if ( !dialect.CanDropColumn ) then
            GLuaDB.Error("[mysql] Cannot drop columns in sqlite!\n")
            return nil
        end

        queryString[#queryString + 1] = " DROP COLUMN " .. dialect.QuoteIdentifier(queryObj.drop)
    end

    return table.concat(queryString), {}
end

function Query:Execute(bQueueQuery)
    local dialect = GLuaDB.GetDialect(self.instance.module)
    local queryType = string.lower(self.queryType)
    local queryString, parameters

    if ( queryType == "select" ) then
        queryString, parameters = BuildSelectQuery(self, dialect)
    elseif ( queryType == "insert" ) then
        queryString, parameters = BuildInsertQuery(self, false, dialect)
    elseif ( queryType == "insert ignore" ) then
        queryString, parameters = BuildInsertQuery(self, true, dialect)
    elseif ( queryType == "update" ) then
        queryString, parameters = BuildUpdateQuery(self, dialect)
    elseif ( queryType == "delete" ) then
        queryString, parameters = BuildDeleteQuery(self, dialect)
    elseif ( queryType == "drop" ) then
        queryString, parameters = BuildDropQuery(self, dialect)
    elseif ( queryType == "truncate" ) then
        queryString, parameters = BuildTruncateQuery(self, dialect)
    elseif ( queryType == "create" ) then
        queryString, parameters = BuildCreateQuery(self, dialect)
    elseif ( queryType == "alter" ) then
        queryString, parameters = BuildAlterQuery(self, dialect)
    end

    if ( isstring(queryString) ) then
        if ( !bQueueQuery ) then
            return self.instance:RawQuery(queryString, self.callback, nil, parameters)
        end

        return self.instance:Queue(queryString, self.callback, parameters)
    end
end
