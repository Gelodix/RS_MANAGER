local Log = {}

local PATH
local MAXLINES
local entries = {}

--- Prepares the logs
--- @param path string path of the log file in which the entries are appended
--- @param maxLines number Number of entries kept in the memory buffer.
function Log.init(path, maxLines)
    PATH = path
    MAXLINES = maxLines or 200
    entries = {}
end

--- Add a new entry with timestamp, level, source module and text.
--- appends it to the file and the memory buffer (drop the oldest if needed)
--- @param level string "info", "warn" or "error"
--- @param source string Module name
--- @param fmt string string.format pattern
--- @param ...  any format argument
function Log.write(level, source, fmt, ...)
    local now = os.epoch("utc")
    local dateTable = os.date("!*t", math.floor(now/1000))
    local ok, formatedDate = pcall(string.format, "%d-%02d-%02d %02d:%02d:%02d",dateTable.year, dateTable.month, dateTable.day, dateTable.hour, dateTable.min, dateTable.sec)
    if not ok then return end
    local ok, text = pcall(string.format, fmt, ...)
    if not ok then text = tostring(fmt) end
    local ok, fileLine = pcall(string.format, "[%s][%s] %s: %s", formatedDate ,level, source, text)
    if not ok then return end
    local file = fs.open(PATH, "a")
    if file then
        file.writeLine(fileLine)
        file.close()
    end
    local entry = {time = now, level = level, source = source, text = text }
    table.insert(entries, entry)
    if #entries > MAXLINES then
        table.remove(entries, 1)
    end
end

--- Shortcut for Log.write("info", ...)
function Log.info(source, fmt, ...)
    return Log.write("info", source, fmt, ...)
end

--- Shortcut for Log.write("warn", ...)
function Log.warn(source, fmt, ...)
    return Log.write("warn", source, fmt, ...)
end

--- Shortcut for Log.write("error", ...)
function Log.error(source, fmt, ...)
    return Log.write("error", source, fmt, ...)
end

--- return the most recent entries, newest first
--- @param count number|nil Maximum number of entries, all entries if nil
--- @return table entries List of {time = number, level = string, source = string, text = string}
function Log.getRecent(count)
    count = (count or MAXLINES)
    local newEntries = {}
    for i = #entries, math.max(1, #entries - count + 1), -1 do
        table.insert(newEntries, entries[i])
    end
    return newEntries
end

return Log