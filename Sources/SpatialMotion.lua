local lvgl = require("lvgl")
local available, topic = pcall(require, "topic")

local function passive(object)
    object:clear_flag(lvgl.FLAG.SCROLLABLE)
    object:clear_flag(lvgl.FLAG.CLICKABLE)
    object:add_flag(lvgl.FLAG.EVENT_BUBBLE)
    return object
end

local root = passive(lvgl.Object(nil, {
    x = 0, y = 0, w = 432, h = 514,
    bg_opa = 0, border_width = 0, pad_all = 0, radius = 0,
}))
local overscan = depthMargin
local plate, live = nil, {}
if linked then
    plate = passive(lvgl.Object(root, {
        x = -overscan, y = -overscan, w = 432 + 2 * overscan, h = 514 + 2 * overscan,
        bg_opa = 0, border_width = 0, pad_all = 0, radius = 0,
    }))
    if hasBack then passive(plate:Image { src = SCRIPT_PATH .. "back.bin", x = 0, y = 0 }) end
    local availableData, dataman = pcall(require, "dataman")
    for _, entry in ipairs(linked) do
        if entry.image then
            passive(plate:Image { src = SCRIPT_PATH .. entry.image, x = entry.x, y = entry.y })
        else
            live[#live + 1] = LiveSubdials.create(lvgl, availableData and dataman or nil, plate, SCRIPT_PATH, entry)
        end
    end
elseif hasBack then
    plate = passive(root:Image { src = SCRIPT_PATH .. "back.bin", x = -overscan, y = -overscan })
end
local bezel = hasFront and passive(root:Image({ src = SCRIPT_PATH .. "front.bin", x = 0, y = 0 }))

local function limit(value, extent)
    return math.max(-extent, math.min(extent, value))
end

local function number(value)
    return type(value) == "number" and value == value and math.abs(value) <= 1000000
end

local function sample(first, status, samples)
    local data = first
    if type(status) == "number" then
        if status ~= 0 then return end
        data = samples
    end
    if type(data) ~= "table" then return end
    local event = rawget(data, 1) or data
    if type(event) ~= "table" or not number(event.x) or not number(event.y) then return end
    return event.x, event.y, number(event.z) and event.z or nil
end

local active = false
local accel, gyro, timer
local zeroX, zeroY
local tiltX, tiltY = 0, 0
local rateX, rateY = 0, 0
local lastX, lastY = 0, 0
local estimatedScale = 1
local foreground, background = { x = 0, y = 0 }, { x = -overscan, y = -overscan }

local function depthOffset(tilt, rate)
    return math.floor(limit(tilt * 31 + rate * 1.65, 11) + 0.5)
end

local function paint()
    local x = depthOffset(tiltX, rateY)
    local y = depthOffset(tiltY, -rateX)
    if x == lastX and y == lastY then return end
    lastX, lastY = x, y
    local strength = depthStrength / 70
    foreground.x, foreground.y = math.floor(x * 0.68 * strength + 0.5), math.floor(y * 0.68 * strength + 0.5)
    background.x = -overscan - math.floor(x * 0.88 * strength + 0.5)
    background.y = -overscan - math.floor(y * 0.88 * strength + 0.5)
    if plate then plate:set(background) end
    if bezel then bezel:set(foreground) end
end

local function onAccel(first, status, samples)
    if not active then return end
    local x, y, z = sample(first, status, samples)
    if x == nil then return end
    local magnitude
    if z then
        magnitude = math.sqrt(x * x + y * y + z * z)
        if magnitude < 0.01 then return end
    else
        estimatedScale = math.max(estimatedScale, math.sqrt(x * x + y * y))
        magnitude = estimatedScale
    end
    x, y = x / magnitude, y / magnitude
    if zeroX == nil then zeroX, zeroY = x, y end
    local response = 0.22 + 0.10 * math.max(math.abs(rateX), math.abs(rateY))
    tiltX = tiltX + response * (limit(x - zeroX, 0.65) - tiltX)
    tiltY = tiltY + response * (limit(zeroY - y, 0.65) - tiltY)
    if not timer then paint() end
end

local function onGyro(first, status, samples)
    if not active then return end
    local x, y = sample(first, status, samples)
    if x == nil then return end
    -- A bounded transient follows rotation without integrating gyro drift.
    rateX = rateX * 0.68 + limit(x, 1.4) * 0.32
    rateY = rateY * 0.68 + limit(y, 1.4) * 0.32
    if not timer then paint() end
end

local function subscribe(name, callback)
    local ok, handle = pcall(topic.subscribe, name, 0, callback)
    if not ok or not handle then ok, handle = pcall(topic.subscribe, name, callback) end
    if ok and (type(handle) == "userdata" or type(handle) == "table") then return handle end
end

local function pause()
    for _, element in ipairs(live) do element.pause() end
    active = false
    if timer then pcall(function() timer:pause() end) end
    if accel then pcall(function() accel:unsubscribe() end) end
    if gyro then pcall(function() gyro:unsubscribe() end) end
    accel, gyro, zeroX, zeroY = nil, nil, nil, nil
    tiltX, tiltY, rateX, rateY, estimatedScale = 0, 0, 0, 0, 1
    paint()
end

local function resume()
    for _, element in ipairs(live) do element.resume() end
    if active or not available or type(topic) ~= "table" or type(topic.subscribe) ~= "function" then return end
    active = true
    accel = subscribe("sensor_accel", onAccel)
    gyro = subscribe("sensor_gyro", onGyro)
    if not accel and not gyro then active = false; return end
    if timer and not pcall(function() timer:resume() end) then
        local previous = timer
        timer = nil
        pcall(function() previous:delete() end)
    end
end

local success, scheduler = pcall(function()
    return lvgl.Timer { period = 42, repeat_count = -1, cb = function()
        if not active then return end
        rateX, rateY = rateX * 0.86, rateY * 0.86
        paint()
    end }
end)
if success then timer = scheduler end

function ScreenStateChangedCB(previous, current)
    if current ~= "ON" then pause()
    elseif previous ~= "ON" then resume() end
end
function pageOnPause() pause() end
function pageOnResume() resume() end

pcall(function()
    root:onevent(lvgl.EVENT.DELETE, function()
        pause()
        for _, element in ipairs(live) do element.close() end
        local previous = timer
        timer = nil
        if previous then pcall(function() previous:delete() end) end
    end)
end)

resume()
return root
