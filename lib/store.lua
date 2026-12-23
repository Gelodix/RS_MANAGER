-- Store.lua
-- Read and write the configuration / state files with textutils.serialize format
-- Writes are made safe against crash and reboot with temp files

local Store = {}

--- Read a serialized Lua table from a file
--- return the default if the file is missing
--- @param path string File to read
--- @param default table|nil Default to return if there is an error while reading the file
--- @return table|nil data The table read or a copy of default
--- @return string|nil error Message 
function Store.load(path, default)
    if fs.exists(path) and fs.isDir(path) then return nil, "filepath expected" end
    local file
    if not fs.exists(path) then
        local tempPath = path .. ".tmp"
        if not fs.exists(tempPath) then
            return Store.copy(default)
        end
        file = fs.open(tempPath, "r")
        
    else
        file = fs.open(path, "r")
    end

    
    if not file then return nil, ("could not open file '%s'"):format(path) end
    local content = file.readAll()
    file.close()
    local data = textutils.unserialize(content)
    if data == nil then return nil, "could not unserialize the file content" end
    return data
end

--- Write a table to a file atomically
--- @param path string File to write
--- @param data table Table to serialize
--- @return boolean ok
--- @return string|nil error Message
function Store.save(path, data)
    local dir = fs.getDir(path)
    if fs.exists(dir) and not fs.isDir(dir) then
        return false, ("'%s' is not a valid directory"):format(tostring(dir))
    end
    local tempPath = path .. ".tmp"
    if fs.exists(tempPath) then
        fs.delete(tempPath)
        
    end
    local ok, result = pcall(textutils.serialize, data)
    if not ok then return false, "could not serialize the data: " .. tostring(result) end
    local file = fs.open(tempPath, "w")
    if not file then return false, ("could not open file '%s'"):format(tempPath) end
    file.write(result)
    file.close()
    fs.delete(path)
    fs.move(tempPath, path)
    return true
end

---Deep copy of a value. Shared and circular references are kept as they are
---in the copy
---Metatables are not copied
---@param value any Value to copy
---@param seen table|nil Tables already copied, used by the recursion
---@return any copy
function Store.copy(value, seen)
    if type(value) ~= "table" then return value end
    
    seen = seen or {}
    if seen[value] then return seen [value] end

    local result = {}
    seen[value] = result

    for key, item in pairs(value) do
        result[key] = Store.copy(item, seen)
    end
    return result
end

return Store