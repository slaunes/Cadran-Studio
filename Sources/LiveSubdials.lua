local LiveSubdials = {}

local function passive(lvgl, object)
    object:clear_flag(lvgl.FLAG.SCROLLABLE)
    object:clear_flag(lvgl.FLAG.CLICKABLE)
    object:add_flag(lvgl.FLAG.EVENT_BUBBLE)
    return object
end

local function clippedStrip(lvgl, parent, src, x, y, width, height)
    local clip = passive(lvgl, lvgl.Object(parent, {
        x = x, y = y, w = width, h = height,
        bg_opa = 0, border_width = 0, pad_all = 0, radius = 0,
    }))
    if lvgl.FLAG.OVERFLOW_VISIBLE then clip:clear_flag(lvgl.FLAG.OVERFLOW_VISIBLE) end
    local strip = passive(lvgl, clip:Image { src = src, x = 0, y = 0 })
    return clip, strip
end

local function displayValue(raw, minimum, maximum)
    if type(raw) ~= "number" or raw ~= raw or raw >= 4294967295.0 or raw < -2147483648.0 then return end
    -- Some hosts surface negative Q24.8 readings as unsigned integers.
    if raw > 2147483647 then raw = raw - 4294967296.0 end
    if raw == 2147483647 then return end
    local value = math.floor(raw / 256)
    if value >= minimum and value <= maximum then return value end
end

local function digitDisplay(lvgl, parent, assetPath, options, padWithZeros)
    local cells, strips = {}, {}
    local width = options.digitWidth
    for i = 1, options.columns do
        cells[i], strips[i] = clippedStrip(lvgl, parent, assetPath .. options.strip,
            options.x + (i - 1) * width, options.y, width, options.digitHeight)
        cells[i]:add_flag(lvgl.FLAG.HIDDEN)
    end
    local previous
    local function draw(value)
        if value == previous then return end
        previous = value
        local text = value and tostring(value) or ""
        if value and padWithZeros then text = string.format("%0" .. options.columns .. "d", value) end
        if not options.hasMinus then text = text:gsub("^%-", "") end
        local count = #text <= options.columns and #text or 0
        local offset = (options.columns - count) * width // 2
        for i, cell in ipairs(cells) do
            if i <= count then
                local character = text:sub(i, i)
                local index = character == "-" and 10 or tonumber(character)
                strips[i]:set { x = -index * width }
                cell:set { x = options.x + offset + (i - 1) * width }
                cell:clear_flag(lvgl.FLAG.HIDDEN)
            else
                cell:add_flag(lvgl.FLAG.HIDDEN)
            end
        end
    end
    return cells[1], draw
end

local function handImage(lvgl, parent, assetPath, options)
    local hand = passive(lvgl, parent:Image {
        src = assetPath .. options.image, x = options.x, y = options.y,
        pivot = { x = options.pivotX, y = options.pivotY },
    })
    hand:add_flag(lvgl.FLAG.HIDDEN)
    return hand
end

local function batteryDisplay(lvgl, parent, assetPath, options)
    local needles = {}
    for i, config in ipairs(options.needles) do
        needles[i] = handImage(lvgl, parent, assetPath, config)
    end
    local previous
    local function draw(value)
        if value == previous then return end
        previous = value
        for _, needle in ipairs(needles) do
            if value then
                local angle = math.floor(options.start + options.travel * value / 100 + 0.5) % 3600
                needle:set { angle = angle }
                needle:clear_flag(lvgl.FLAG.HIDDEN)
            else
                needle:add_flag(lvgl.FLAG.HIDDEN)
            end
        end
    end
    return needles[1], draw
end

local function clockDisplay(lvgl, parent, assetPath, options)
    local hands = { hour = {}, minute = {}, second = {} }
    if options then
        local function addHand(config)
            local parts = hands[config.part]
            if parts then parts[#parts + 1] = handImage(lvgl, parent, assetPath, config) end
        end
        local cap = options.pivot
        if cap then
            for _, config in ipairs(options.hands) do
                if config.part ~= "second" then addHand(config) end
            end
            passive(lvgl, parent:Image { src = assetPath .. cap.image, x = cap.x, y = cap.y })
            for _, config in ipairs(options.hands) do
                if config.part == "second" then addHand(config) end
            end
        else
            for _, config in ipairs(options.hands) do addHand(config) end
        end
    end

    local angles = {}
    local function turn(part, angle)
        if angle == angles[part] then return end
        local first = angles[part] == nil
        angles[part] = angle
        for _, hand in ipairs(hands[part]) do
            hand:set { angle = angle }
            if first then hand:clear_flag(lvgl.FLAG.HIDDEN) end
        end
    end
    return #hands.second > 0, function(time, milliseconds)
        turn("hour", (time.hour % 12) * 300 + time.min * 5)
        turn("minute", time.min * 60 + time.sec)
        turn("second", (time.sec * 60 + math.floor(milliseconds * 0.06 + 0.5)) % 3600)
    end
end

function LiveSubdials.create(lvgl, dataman, movingParent, assetPath, config)
    if not config or not (config.temperature or config.heart or config.battery or config.clock or config.date or config.pulse) then return end

    local active, closed = true, false
    local bindings = {}
    local function bind(source, minimum, maximum, object, draw)
        if not object or not dataman or type(dataman.subscribe) ~= "function" then return end
        local binding = { draw = draw }
        local ok, token = pcall(dataman.subscribe, source, object, function(_, raw)
            if closed then return end
            binding.value = displayValue(raw, minimum, maximum)
            if active then draw(binding.value) end
        end)
        if ok then
            binding.token = token
            bindings[#bindings + 1] = binding
        end
    end

    if config.temperature then
        local object, draw = digitDisplay(lvgl, movingParent, assetPath, config.temperature)
        bind("weatherCurrentTemperature", -99, 99, object, draw)
    end
    if config.heart then
        local object, draw = digitDisplay(lvgl, movingParent, assetPath, config.heart)
        bind("healthHeartRate", 1, 255, object, draw)
    end
    if config.battery then
        local object, draw = batteryDisplay(lvgl, movingParent, assetPath, config.battery)
        bind("systemStatusBattery", 0, 100, object, draw)
    end

    local timers = {}
    local function startTimer(period, draw)
        local ok, timer = pcall(function()
            return lvgl.Timer { period = period, repeat_count = -1, cb = function()
                if active then draw() end
            end }
        end)
        if ok and timer then timers[#timers + 1] = timer end
    end

    local pulse = config.pulse or (config.heart and config.heart.pulse)
    if pulse then
        local _, strip = clippedStrip(lvgl, movingParent, assetPath .. pulse.strip,
            pulse.x, pulse.y, pulse.width, pulse.height)
        if pulse.count > 1 then
            local frame = 0
            startTimer(pulse.delay, function()
                frame = (frame + 1) % pulse.count
                strip:set { x = -frame * pulse.width }
            end)
        end
    end

    local refreshClock
    if config.clock or config.date then
        local dayObject, drawDay
        if config.date then
            dayObject, drawDay = digitDisplay(lvgl, movingParent, assetPath, config.date, true)
        end
        local hasSecond, drawHands = clockDisplay(lvgl, movingParent, assetPath, config.clock)
        if os and type(os.date) == "function" then
            local period = hasSecond and (config.clock.interval or 30) or 1000
            local smooth = hasSecond and period < 1000
            local epoch, time, secondTick
            local elapsed = 0
            refreshClock = function(reset)
                local now = os.time and os.time()
                local tick = smooth and lvgl.tick_get and lvgl.tick_get()
                local newSecond = reset
                if reset or not now or now ~= epoch then
                    local updated = os.date("*t")
                    newSecond = reset or not time or updated.sec ~= time.sec or updated.min ~= time.min
                    time, epoch = updated, now
                end
                if newSecond then
                    secondTick, elapsed = tick, 0
                elseif smooth then
                    local sinceSecond = tick and secondTick and (tick - secondTick) % 4294967296.0
                    elapsed = math.min(sinceSecond or elapsed + period, 999)
                end
                if drawDay then drawDay(time.day) end
                if config.clock then drawHands(time, elapsed) end
            end
            refreshClock(true)
            startTimer(period, refreshClock)
        elseif drawDay then
            bind("dateDay", 1, 31, dayObject, drawDay)
        end
    end

    local function updateSubscriptions(method)
        local action = dataman and dataman[method]
        if type(action) == "function" then
            for _, binding in ipairs(bindings) do
                if binding.token then pcall(action, binding.token) end
            end
        end
    end
    local function pause()
        if not active then return end
        active = false
        for _, timer in ipairs(timers) do pcall(function() timer:pause() end) end
        updateSubscriptions("pause")
    end
    local function resume()
        if active or closed then return end
        active = true
        updateSubscriptions("resume")
        for _, binding in ipairs(bindings) do binding.draw(binding.value) end
        if refreshClock then refreshClock(true) end
        for _, timer in ipairs(timers) do pcall(function() timer:resume() end) end
    end
    local function close()
        pause()
        closed = true
        for _, timer in ipairs(timers) do pcall(function() timer:delete() end) end
        timers = {}
    end
    return { pause = pause, resume = resume, close = close }
end

return LiveSubdials
