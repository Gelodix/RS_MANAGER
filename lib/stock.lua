-- stock.lua
-- Module used to manage stock of a RS system, similar to Create's gauges.
local Stock = {}

local DEFAULT_RULES_FILE = "stock.cfg"
local DEFAULT_SETTINGS = {
    interval = {value = 10, type = "number", min = 1, max = nil, integer = true}, -- in seconds
    retryDelay = {value = 60, type = "number", min = 1, max = nil, integer = true}, -- in seconds
    maxFailures = {value = 5, type = "number", min = 1, max = nil, integer = true}, -- number of attempts
}

Stock.NAME_PATTERN = "^[a-z0-9_.-]+:[a-z0-9_./-]+$"

local rs, store, log
local rules, ruleStates, cache
local config = {}
local rulesPath

local function checkSettingValue(key, default, value)
    if value == nil then return default.value, ("settings.%s is missing"):format(key) end
    if type(value) ~= default.type then return default.value, ("settings.%s must be a %s"):format(key, default.type) end
    if default.type == "number" then
        if (default.min and default.min > value) or (default.max and default.max < value) then
            local messagePart = ""
            if default.min and default.min > value then
                messagePart = ("at least %s"):format(default.min)
            elseif (default.max and default.max < value) then
                messagePart = ("at most %s"):format(default.max)
            end
            return default.value, ("settings.%s must be %s"):format(key, messagePart)
        end
        if default.integer then
            if value % 1 ~= 0 then
                return default.value, ("settings.%s must be an integer"):format(key)
            end
        end
    end
    return value
end

--- Initialize the module and verify the rules
--- @param dependencies table {rs = RS, store = Store, log = Log}
--- @param path string Rules file, default "stock.cfg"
--- @param settings table {interval = 10, retryDelay = 60, maxFailures = 5}
--- @return boolean ok
--- @return string|nil error
function Stock.init(dependencies, path, settings)
    if type(dependencies) ~= "table" or dependencies.rs == nil or dependencies.store == nil or dependencies.log == nil then
        return false, "dependencies must be a table and contain the needed modules"
    end

    if path ~= nil and type(path) ~= "string" then return false, "path must be a string" end
    settings = settings or {}
    path = path or DEFAULT_RULES_FILE
    local tmpConfig = {}
    for key, value in pairs(DEFAULT_SETTINGS) do
        local message
        tmpConfig[key], message = checkSettingValue(key, value, settings[key])
        if message then dependencies.log.warn("stock", "%s", message) end
    end
    

    local loadedRules, loadMessage = dependencies.store.load(path, {})
    if loadedRules == nil then return false, "rules file unreadable: " .. tostring(loadMessage) end
    local tmpStates = {}
    local tmpRules = {}
    for name, rule in pairs(loadedRules) do
        local ok, message = Stock.validateRule(name, rule)
        if not ok then 
            tmpStates[name] = {state = "invalid", message = tostring(message)}
            dependencies.log.warn("stock", "rule %s invalid: %s", tostring(name), message)
            if type(rule) ~= "table" then rule = {} end
        end
        tmpRules[name] = rule 
    end

    rulesPath = path
    cache = nil
    ruleStates = tmpStates
    rules = tmpRules
    config = tmpConfig
    rs, store, log = dependencies.rs, dependencies.store, dependencies.log
    return true
end

--- Check one rule. Name format, max >= min >= 0 and integers
--- @param name string|nil Id of the row
--- @param rule table       {min, max, enabled} fields can be missing in a new row
--- @return boolean ok
--- @return string|nil message Shown under the table when refused
function Stock.validateRule(name, rule)
    if type(name) ~= "string" then return false, "name must be a string" end
    if not name:match(Stock.NAME_PATTERN) then return false, name .. " is not a valid name" end
    if type(rule) ~= "table" then return false, "rule must be a table" end
    if type(rule.min) ~= "number" then return false, "min must be a number" end
    if type(rule.max) ~= "number" then return false, "max must be a number" end
    if rule.min < 0 then return false, "min must be at least 0" end
    if rule.min % 1 ~= 0 then return false, "min must be an integer" end
    if rule.max < rule.min then return false, "max must be equal or greater than min" end
    if rule.max % 1 ~= 0 then return false, "max must be an integer" end
    if rule.enabled ~= nil and type(rule.enabled) ~= "boolean" then return false, "enabled must be nil or boolean" end
    return true
end

--- Copy the rules for the UI
--- @return table rules Map name -> {min, max, enabled}
function Stock.getRules()
    if store ~= nil then
        return store.copy(rules)
    end
    return {}
end

--- Overwrite all the rules, checks and saves them.
--- @param newRules table Map name -> rule.
--- @return boolean ok
--- @return string|nil message
function Stock.setRules(newRules)
    if store == nil then return false, "call init first" end
    if type(newRules) ~= "table" then return false, "newRules isn't a table" end
    local cleanRules = {}
    for name, rule in pairs(newRules) do
        local ok, message = Stock.validateRule(name, rule)
        if not ok then
            return false, ("rule %s: %s"):format(tostring(name), message)
        end
        cleanRules[name] = {min = rule.min, max = rule.max, enabled = rule.enabled}
    end
    local ok, message = store.save(rulesPath, cleanRules)
    if not ok then return false, tostring(message) end
    
    rules = cleanRules
    for name, state in pairs(ruleStates) do
        if not rules[name] or state.state == "invalid" then ruleStates[name] = nil end
    end
    local count = 0
    for _, _ in pairs(rules) do
        count = count + 1
    end
    log.info("stock", "rules saved (%d)", count)
    return true
end

--- Fills the count cache from a single rs.getAllCounts. The UI only reads this cache
--- @return boolean ok
--- @return string|nil message
function Stock.refreshCache()
    if rs == nil then return false end
    local counts, message = rs.getAllCounts()
    cache = counts
    return (cache ~= nil), message
end

--- Get the amount of a single item from the cache
--- @param name string
--- @return integer|nil count nil when unknown
function Stock.getCount(name)
    if cache == nil then return nil end
    return cache[name] or 0
end

--- Performs a cycle
--- If RS is offline -> sets every rules to "offline" and stop
--- Refresh the stock cache, follow the running jobs and process each enabled rule.
function Stock.tick()
    if rs == nil then return end
    local online = rs.isOnline()
    if online then
        local ok, message = Stock.refreshCache()
        if ok then
            local now = os.epoch("utc")
            for name, rule in pairs(rules) do
                Stock.processRule(name, rule, now)
            end
        else
            online = false
        end
    end

    if not online then
        for name, rule in pairs(rules) do
            local state = ruleStates[name]
            if state == nil then 
                ruleStates[name] = {state = "offline", failures = 0}
                state = ruleStates[name]
            end
            if state.state ~= "invalid" and state.state ~= "error" then
                state.state = "offline"
            end
        end
    end
end

--- Processes a single rule
--- @param name string
--- @param rule table {min, max, enabled}
--- @param time number os.epoch("utc")
function Stock.processRule(name, rule, time)
    local state = ruleStates[name]
    if not state then
        ruleStates[name] = {state = "ok", failures = 0}
        state = ruleStates[name]
    end

    if state.state == "invalid" or state.state == "error" then return end

    if rule.enabled == false then state.state = "disabled" return end

    local count = Stock.getCount(name)
    if count == nil then return end
    if count >= rule.min then 
        state.state = "ok"
        state.jobId = nil
        state.failures = 0
        state.message = nil
        state.missing = nil
        state.retryAt = nil
        return     
    end

    if state.retryAt and time < state.retryAt then state.state = "waiting" return end
    state.retryAt = nil
    
    local result, message = rs.isCrafting(name)
    if result == nil then
        state.message = message
        return 
    elseif result then
        state.state = "crafting"
        return
    end

    result, message = rs.isCraftable(name)
    if result == nil then 
        state.message = message
        return
    elseif not result then 
        state.state = "no pattern"
        return 
    end


    result, message = rs.craft(name, rule.max - count)
    if result ~= nil and type(result) == "table" then 
        state.jobId = result.getId()
        state.state = "crafting"
    else
        Stock.recordFailure(name, message)
    end
end

--- Handle the rs_crafting events. It finds the rule by its job id.
--- Ignore "JOB_DONE" since it is sent with isError = true while it is not.
--- Ignore "JOB_CANCELED" because a job cancelled by the player should not be considered as an error
--- @param isError boolean
--- @param id number
--- @param message string
function Stock.onCraftEvent(isError, id, message)
    if message == "JOB_DONE" or message == "JOB_CANCELED" then return end
    if not isError then return end
    if rs == nil then return end
    local foundName
    for name, state in pairs(ruleStates) do
       if state.jobId == id then foundName = name; break end
    end
    if not foundName then return end
    local missing = nil
    local job = rs.getJob(id)
    if job ~= nil then
        local ok, result = pcall(job.getMissingItems)
        if ok then missing = result else log.warn("stock", "could not get missing items: %s", tostring(result)) end
    end
    Stock.recordFailure(foundName, message, missing)
end

--- Returns a short text for the rule's state (7 characters max)
--- @param name string
--- @return string
function Stock.getRuleState(name)
    local state = Stock.getRuleDetails(name)
    if state == nil then return "-" end
    if state.state == "crafting" then return "craft"
    elseif state.state == "disabled" then return "disab."
    elseif state.state == "no pattern" then return "no patt"
    else return state.state end
end

--- Returns the full state of a rule, for a details view
--- @param name string
--- @return table|nil
function Stock.getRuleDetails(name)
    if store == nil then return nil end 
    return store.copy(ruleStates[name])
end

--- Counts one failure, sets retryAt and set the rule state to "error" at maxFailures 
--- @param name string
--- @param message string|nil
--- @param missing table|nil
function Stock.recordFailure(name, message, missing)
    local state = ruleStates[name]
    if state == nil then 
        ruleStates[name] = {state = "ok", failures = 0}
        state = ruleStates[name]
    end
    state.failures = state.failures + 1
    state.message = message
    state.missing = missing
    state.jobId = nil

    if state.failures >= config.maxFailures then
        state.state = "error"
        log.error("stock", "failed to craft item '%s' after %d attempts : %s", name, state.failures, message)
    else
        state.state = "waiting"
        state.retryAt = os.epoch("utc") + config.retryDelay * 1000
        log.warn("stock", "failed to craft item '%s' (%d/%d), retry in %ds : %s", name, state.failures, config.maxFailures, config.retryDelay, message)
    end
end

--- Clears a rule's state failures and errors
--- @param name string
--- @return boolean ok
--- @return string|nil message
function Stock.resetRule(name)
    local rule = rules[name]
    if not rule then return false, "unknown rule" end
    local state = ruleStates[name]
    if state then
        state.message = nil
        state.failures = 0
        if state.state == "error" or state.state == "waiting" then state.state = "ok" end
        state.missing = nil
        state.retryAt = nil
    end
    log.info("stock", "rule for '%s' reset", name)
    return true
end

return Stock