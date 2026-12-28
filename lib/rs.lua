-- rs.lua
-- Module used to use the RS Bridge.

-- Safety note for CC:tweaked 1.122.0 and CC:Advanced peripherals 0.8.2a, exportItem / importItem toward a modded block that implement the GenericPeripheral class with its peripheral name crash the server.
-- Either use Vanilla containers as buffer or @direction to avoid it
-- RS.exportItem and RS.importItem refuse any target that RS.isSafeItemTarget or isSafeFluidTarget rejects.
-- fixed in 0.8.3a

local RS = {}

local LOG
local RS_BRIDGE
local EMPTY_NETWORK_IS_OFFLINE = true
local CRAFTING_JOBS = {}

-- safe containers for importItem/exportItem
RS.SAFE_CONTAINER_TYPES = {
    ["minecraft:chest"] = true, ["minecraft:trapped_chest"] = true, ["minecraft:barrel"] = true,
    ["minecraft:dropper"] = true, ["minecraft:dispenser"] = true, ["minecraft:hopper"] = true,
    ["minecraft:copper_chest"] = true, -- copper_chest from the backport mod is safe
}

RS.SAFE_FLUID_TYPES = {
    ["basicFluidTank"] = true, ["advancedFluidTank"] = true,
    ["eliteFluidTank"] = true, ["ultimateFluidTank"] = true,
}

local DIRECTION = {
    ["@up"] = true, ["@down"] = true, ["@north"] = true, ["@south"] = true, ["@west"] = true, ["@east"] = true,
    ["@top"] = true, ["@bottom"] = true, ["@front"] = true, ["@back"] = true, ["@left"] = true, ["@right"] = true,
}

--- Finds and wrap the bridge, and save the log module
--- @param log table The Log module
--- @param bridgeName string|nil Peripheral name of the bridge. nil = the first one found with peripheral.find("rs_bridge")
--- @return boolean ok
--- @return string|nil error Message
function RS.init(log, bridgeName)
    if log == nil then return false, "RS:init: log can't be nil" end
    if bridgeName ~= nil and type(bridgeName) ~= "string" then return false, "RS:init: string expected" end
    local bridge 
    if bridgeName == nil then
        bridge = peripheral.find("rs_bridge")
        if bridge == nil then return false, "RS:init: no rs_bridge found" end
    else
        bridge = peripheral.wrap(bridgeName)
        if bridge == nil then return false, "RS:init: no rs_bridge found with name '" .. bridgeName .. "'" end
        if not peripheral.hasType(bridge, "rs_bridge") then return false, "RS:init: '" .. bridgeName .. "' is not an rs_bridge" end
    end
    RS_BRIDGE = bridge
    LOG = log
    CRAFTING_JOBS = {}
    return true
end

--- Check if the target is safe for item transfers with the bridge
--- @param target string Direction or peripheral name
--- @return boolean safe
function RS.isSafeItemTarget(target)
    if type(target) ~= "string" then return false end
    if DIRECTION[target] then return true end
    local types = {peripheral.getType(target)}
    for _, t in ipairs(types) do
        if RS.SAFE_CONTAINER_TYPES[t] or t:match("^minecraft:.*shulker_box$") then return true end
    end
    return false
end

--- Check if the target is safe for fluid transfers with the bridge
--- @param target string Direction or peripheral name
--- @return boolean safe
function RS.isSafeFluidTarget(target)
    if type(target) ~= "string" then return false end
    if DIRECTION[target] then return true end
    local types = {peripheral.getType(target)}
    for _, t in ipairs(types) do
        if RS.SAFE_FLUID_TYPES[t] then return true end
    end
    return false
end

--- helper: calls bridge[method](...) inside pcall
--- @param method string Bridge method name
--- @param ... any Method arguments
--- @return boolean ok false when the bridge is missing or the call threw
--- @return any ... The method's results, or an error message
local function call(method, ...)
    if RS_BRIDGE == nil then return false, "no bridge" end
    if type(method) ~= "string" then return false, "string expected" end
    if type(RS_BRIDGE[method]) ~= "function" then 
        LOG.warn("rs", "missing method %s", method)
        return false, "missing method " .. method 
    end
    local results = table.pack(pcall(RS_BRIDGE[method], ...))
    if not results[1] then
        LOG.warn("rs", "%s: %s", method, tostring(results[2]))
    end
    return table.unpack(results, 1, results.n)
end

--- Check if the bridge is connected to the network and the network is online
--- @return boolean online
function RS.isOnline()
    local ok, result = call("isConnected")
    if not ok or not result then return false end
    ok, result = call("isOnline")
    return ok and result == true
end

--- Get the amount of one item in the network. An item absent from the network return 0
--- @param name string Registry name of the item
--- @return number|nil count
--- @return string|nil error
function RS.getCount(name)
    local ok, item, message = call("getItem", {name = name})
    if not ok then return nil, item end
    if type(item) == "table" then return item.count or 0 end
    if message == "NOT_FOUND" then
        if RS.isOnline() then return 0 end
        return nil, "network is offline"
    end
    return nil, tostring(message or "no answer")
end

--- Get the amounts of every item of the network
--- @return table|nil counts Map name -> count
--- @return string|nil error
function RS.getAllCounts()
    local ok, items, message = call("getItems", {})
    if not ok then return nil, items end

    if type(items) ~= "table" then return nil, tostring(message or "no answer") end
    if next(items) == nil then
        if EMPTY_NETWORK_IS_OFFLINE or not RS.isOnline() then return nil, "network is offline" end
        return {}
    end
    local counts = {}
    for _, item in ipairs(items) do
        counts[item.name] = (counts[item.name] or 0) + (item.count or 0)
    end
    return counts
end

--- Check if an item is craftable by the RS network
--- @param name string
--- @return boolean|nil craftable nil on error
--- @return string|nil error
function RS.isCraftable(name)
    local ok, result, message = call("isCraftable", {name = name})
    if not ok then return nil, result end
    if type(result) ~= "boolean" then return nil, tostring(message or "no answer") end
    return result
end

--- Check if an item is being crafted
--- bug from AP 0.8.2a(fixed in 0.8.3a): rs_bridge.isCrafting always return nil.
--- @param name string
--- @return boolean|nil crafting nil when it's impossible to know
--- @return string|nil error
function RS.isCrafting(name)
    if type(name) ~= "string" then return nil, "string expected" end


    for _, entry in pairs(CRAFTING_JOBS) do
        if entry.name == name then
            local ok, started = pcall(entry.job.isCraftingStarted)
            local okError, failed = pcall(entry.job.hasErrorOccurred)
            if ok and okError and not started and not failed then
                return true
            end
        end
    end

    local tasks, err = RS.getCraftingTasks()
    if tasks == nil then return nil, err end
    for _, task in ipairs(tasks) do
        if task.resource and task.resource.name == name then
            return true 
        end
    end
    return false
end

--- Ask RS to craft an amount of an item
--- @param name string 
--- @param count number
--- @return table|nil job The crafting job object
--- @return string|nil error
function RS.craft(name, count)
    if type(name) ~= "string" then return nil, "name must be a string" end
    if type(count) ~= "number" or count <= 0 then return nil, "count must be a positive number" end

    local result, message = RS.isCraftable(name)
    if result == nil then return nil, message end
    if not result then return nil, tostring(name) .. " can't be crafted" end

    local jobOk, job, jobMessage = call("craftItem", {name = name, count = count})
    if not jobOk then return nil, tostring(job) end
    if job == nil then return nil, tostring(jobMessage) end
    local ok, jobId = pcall(job.getId)
    if not ok then return nil, (tostring(jobId)) end
    CRAFTING_JOBS[jobId] = {job = job, name = name}
    return job
end

--- Look for a job by its id
--- @param id number
--- @return table|nil job
--- @return string|nil error
function RS.getJob(id)
    if type(id) ~= "number" then return nil, "id must be a number" end
    if not CRAFTING_JOBS[id] or not CRAFTING_JOBS[id].job then return nil, "no job found with id " .. tostring(id) end
    return CRAFTING_JOBS[id].job
end

--- Get every running crafting tasks
--- @return table|nil tasks List of {bridgeId, id(string), resource = item stack, crafted, completion}
--- @return string|nil error
function RS.getCraftingTasks()
    local ok, result, message = call("getCraftingTasks")
    if not ok then return nil, tostring(result) end
    if result == nil then return nil, tostring(message) end
    return result
end

--- Returns a list of the craftable items matching a filter
--- @param filter table|nil Item filter, return everything if nil
--- @return table|nil items List of the item stack
--- @return string|nil error
function RS.getCraftableItems(filter)
    local ok, result, message = call("getCraftableItems", filter or {})
    if not ok then return nil, tostring(result) end
    if result == nil then return nil, tostring(message) end
    return result
end

--- @param filter table|nil Item filter, return everything if nil
--- @return table|nil patterns List of {inputs, outputs, primaryOutput, patternType, id}
--- @return string|nil error
function RS.getPatterns(filter)
    local ok, result, message = call("getPatterns", filter)
    if not ok then return nil, tostring(result) end
    if result == nil and message == "NO_PATTERN_FOUND" then return {} end
    if result == nil then return nil, tostring(message) end
    if filter ~= nil then result = {result} end
    return result
end

--- Finds pattern that outputs an item (the first one if several)
--- @param outputName string
--- @return table|nil pattern {id = string, output = string, inputs = {[name] = count}, raw = pattern}
--- @return string|nil error
function RS.findPattern(outputName)
    if type(outputName) ~= "string" then return nil, "outputName must be a string" end
    local result, message = RS.getPatterns({output = {name = outputName}})
    if result == nil then return nil, message end
    if #result == 0 then return nil, "no pattern for " .. outputName end
    local pattern = result[1]
    local inputs = {}
    for _, input in ipairs(pattern.inputs) do
        if input[1] then
            local name = input[1].name
            local count = input[1].count
            inputs[name] = (inputs[name] or 0) + count
        end
    end
    pattern = {id = pattern.id, output = outputName, inputs = inputs, raw = pattern}
    return pattern
end

--- Move items from the network to a target
--- @param target string "@direction" or the name of a vanilla container
--- @param name string
--- @param count number 
--- @return number|nil moved
--- @return string|nil error
function RS.exportItem(target, name, count)
    if not RS.isSafeItemTarget(target) then return nil, tostring(target) .. " isn't a safe target for item transfer" end
    if type(name) ~= "string" then return nil, "name must be a string" end
    if count ~= nil and (type(count) ~= "number" or count <= 0) then return nil, "count must be a positive number" end
    local ok, result, message = call("exportItem", target, {name = name, count = count or 64})
    if not ok then return nil, tostring(result) end
    if result == nil then return nil, tostring(message) end
    return result
end

--- Move items from a target to the network
--- @param target string "@direction" or the name of a vanilla container
--- @param name string
--- @param count number 
--- @return number|nil moved
--- @return string|nil error
function RS.importItem(target, name, count)
    if not RS.isSafeItemTarget(target) then return nil, tostring(target) .. " isn't a safe target for item transfer" end
    if type(name) ~= "string" then return nil, "name must be a string" end
    if count ~= nil and (type(count) ~= "number" or count <= 0) then return nil, "count must be a positive number" end
    local ok, result, message = call("importItem", target, {name = name, count = count or 64})
    if not ok then return nil, tostring(result) end
    if result == nil then return nil, tostring(message) end
    return result
end

return RS