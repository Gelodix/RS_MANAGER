-- ui.lua
-- The server interface made with HTMLUA.

local UI = {}

local palette = {
    black = 0x3B4252, gray = 0x4C566A, lightGray = 0xD8DEE9, white = 0xECEFF4,
    blue = 0x5E81AC, cyan = 0x88C0D0, green = 0xA3BE8C, lime = 0xA3BE8C,
    red = 0xBF616A, orange = 0xD08770, yellow = 0xEBCB8B,
}

function UI.applyPalette(target)
    for name, rgb in pairs(palette) do
        target.setPaletteColour(colors[name], rgb)
    end
end

function UI.resetPalette(target)
    for i = 0, 15 do
        local color = 2 ^ i
        target.setPaletteColour(color, term.nativePaletteColour(color))
    end
end

--- Returns the table with the base of an element
local function elementBase(name, elementType, posX, posY, width, height, text)
    return {
        name = name,
        type = elementType,
        text = text,
        position = {x = posX or 1, y = posY or 1},
        size = {x = width, y = height or 1},
    }
end

--- Returns the table with the base of a page
local function pageBase(name, width, height)
    local page = elementBase(name, "page", 1, 1, width, height)
    page.content = {}
    return page
end

local function style()
    return {
        types = {
            page = {background = "black"},
            label = {foreground = "lightGray", background = "black"},
            input = {foreground = "white", background = "gray"}
        }
    }
end

--- Builds the whole template table used by HTMLUA
--- @param width number term.getSize()
--- @param height number term.getSize()
--- @return table template
function UI.buildTemplate(width, height)
    local stockPage = UI.buildStockPage(width, height)

    local pages = {}
    table.insert(pages, stockPage)
    local template = {
        default_page = stockPage.name,
        pages = pages,
        style = style()
    }
    return template
end

--- build the page to manage the stock rules
--- @param width number
--- @param height number
function UI.buildStockPage(width, height)
    local page = pageBase("stock", width, height)
    local function addContent(content)
        table.insert(page.content, content)
    end
    local rules = elementBase("rules", "dataTable", 1, 3, width, height - 2)
    rules.data = "getRules"
    rules.columns = {
        {id = true, title = "Item", type = "string", format = "itemName"},
        {key = "min", title = "Min", width = 4, type = "integer", min = 0, default = 0, required = true},
        {key = "max", title = "Max", width = 4, type = "integer", min = 0, default = 0, required = true},
        {title = "Stock", width = 6, compute = "getStock"},
        {title = "State", width = 7, compute = "getRuleState", onClick = "showRuleDetails"},
        {key = "enabled", title = "On", width = 3, type = "boolean", default = true}
    }
    rules.validate = "checkRule"
    rules.onRowAdd = "saveRules"
    rules.onRowChange = "saveRules"
    rules.onRowRemove = "saveRules"

    rules.headerBackground = "blue"
    rules.headerForeground = "white"
    rules.rowColors = { "black", "gray" }
    rules.footerBackground = "black"
    rules.footerForeground = "lightGray"

    addContent(rules)
    local filterLabel = elementBase(nil, "label", 1, 2, nil, nil, "Filter:")
    addContent(filterLabel)
    local filterInput = elementBase("filterInput", "input", 8, 2, width - 8, 1)
    filterInput.onChange = {"filter", "rules"}
    addContent(filterInput)
    return page
end

--- Format an item name
--- @param name string
--- @return string formated
local function formatName(name)
    return (name:gsub("^.-:", ""):gsub("_", " "):gsub("^%l", string.upper))
end

--- Adds the action functions to the manager
--- @param manager table
--- @param modules table {stock, rs, log}
--- @return table manager
function UI.register(manager, modules)
    return manager:addFunction("getRules", function ()
        return modules.stock.getRules()
    end)
    :addFunction("getStock", function (_, _,id, _)
        if id == nil then return "?" end
        return modules.stock.getCount(id) or "?"
    end)
    :addFunction("getRuleState", function (_, _, id, _)
        return modules.stock.getRuleState(id)
    end)
    :addFunction("checkRule", function (_, _, id, row)
        local rule = {min = row.min, max = row.max, enabled = row.enabled}
        return modules.stock.validateRule(id, rule)
    end)
    :addFunction("saveRules", function (_, _, _, _, newRules)
        return modules.stock.setRules(newRules)
    end)
    :addFunction("itemName", function (_, _, value)
        if type(value) ~= "string" then return "" end
        return formatName(value)
    end)
    :addFunction("stockTick", function (manager, _)
        modules.stock.tick()
        local rules = manager:find("rules")
        if rules then rules:refresh() end
    end)
    :addFunction("onCraft", function (_, _, isError, id, message)
        modules.stock.onCraftEvent(isError, id, message)
    end)
    :addFunction("showRuleDetails", function (_,_, id, _)
        local state = modules.stock.getRuleDetails(id)
        if not state then return true end
        if state.state == "error" then
            local missingPart = ""
            if state.missing and #state.missing > 0 then
                missingPart = (", missing %d %s"):format(state.missing[1].count, formatName(state.missing[1].name))
            end
            return false, ("failed %d times: %s%s"):format(state.failures, tostring(state.message), missingPart)
        elseif state.state == "waiting" then 
            return false, ("retry in %ds: %s")
            :format(math.ceil((state.retryAt - os.epoch("utc"))/1000), tostring(state.message))
        else return true end
    end)
end

--- Starts the background tasks after build
--- @param manager table
--- @param settings table the stock settings
function UI.startTasks(manager, settings)
    manager:every(settings.interval, "stockTick")
    manager:onEvent("rs_crafting", "onCraft")
end

return UI