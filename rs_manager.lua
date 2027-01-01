-- rs_manager.lua
-- root of the program that initialize and start the program
local htmlua = require("htmlua")

local DEFAULT_SETTINGS = {
    -- bridge = "rs_bridge_0"
    stock = {interval = 10, retryDelay = 60, maxFailures = 5},
    log = {path = "rsmanager.log", maxLines = 200},
    files = {stock = "stock.cfg"}
}

local MODULE_NAMES = {"store", "stock", "log", "rs", "ui"}
local modules = {}

--- Recursevely fills a table with its missing values based on a default table
--- @param base any
--- @param default any
--- @return any value
local function fillTable(base, default)
    if type(default) == type(base) and type(default) ~= "table" then
        return base
    end
    if type(default) == "table" then
        if type(base) ~= "table" then
            return modules.store.copy(default)
        else
            for key, value in pairs(default) do
                base[key] = fillTable(base[key], value)
            end
            return base
        end
    end
    return default
end

--- Reads settings.cfg and fill the missing values with DEFAULT_SETTINGS
--- @return table settings
--- @return string|nil message
local function loadSettings()
    local result, message = modules.store.load("settings.cfg", DEFAULT_SETTINGS)
    if not result then
        return modules.store.copy(DEFAULT_SETTINGS), ("settings can't be loaded, use defaults: %s"):format(tostring(message))
    end
    return fillTable(result, DEFAULT_SETTINGS)
end

--- Loads modules listed in MODULE_NAMES into modules
--- @param moduleNames string[]
--- @return table modules
local function loadModules(moduleNames)
    local modules = {}
    for _, name in ipairs(moduleNames) do
        modules[name] = require("lib." .. name)
    end
    return modules
end

local function main()
    modules = loadModules(MODULE_NAMES)
    local settings, message = loadSettings()

    modules.log.init(settings.log.path, settings.log.maxLines)

    if message then modules.log.warn("main", "%s", message) end

    local ok, err = modules.rs.init(modules.log, settings.bridge)
    if not ok then
        modules.log.error("main", "rs module initialization failed: %s", tostring(err))
        printError("rs module initialization failed: " .. tostring(err))
        return
    end

    ok, err = modules.stock.init(modules, settings.files.stock, settings.stock)
    if not ok then
        modules.log.error("main", "stock module initialization failed: %s", tostring(err)) 
        printError("stock module initialization failed: " .. tostring(err))
        return
    end

    local template = modules.ui.buildTemplate(term.getSize())
    local manager = htmlua.newPageManager(template)

    modules.ui.applyPalette(term)

    ok, err = modules.ui.register(manager, modules):build()
    if not ok then
        modules.log.error("main", "failed to build the UI: %s", tostring(err))
        printError("failed to build the UI: " .. tostring(err))
        return
    end

    modules.ui.startTasks(manager, settings.stock)
    manager:run()
end

local ok, err = pcall(main)

if modules.ui and modules.ui.resetPalette then modules.ui.resetPalette(term) end
if not ok then
    if modules.log and modules.log.error then modules.log.error("main", "%s", tostring(err)) end
    printError(tostring(err)) 
end