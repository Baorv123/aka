--[[
    Gia Bảo Hub — Blox Fruits Remote Sync & Dynamic Island
    API Base: https://kkka-azure.vercel.app/api.php
]]

local API_BASE = "https://kkka-azure.vercel.app/api.php"
local DEFAULT_PLACE_ID = 2753915549
local HEARTBEAT_INTERVAL = 5       -- giây gửi trạng thái online
local POLL_COMMAND_INTERVAL = 2    -- giây kiểm tra lệnh join từ web
local JOIN_COOLDOWN = 3            -- sau 3s mới join server mới nếu đầy/lỗi

local Players = game:GetService("Players")
local HttpService = game:GetService("HttpService")
local TeleportService = game:GetService("TeleportService")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")
local CoreGui = game:GetService("CoreGui")

local LocalPlayer = Players.LocalPlayer
local requestFn = (syn and syn.request) or http_request or request or (fluxus and fluxus.request)

if not requestFn then
    warn("[Gia Bảo Hub] Executor không hỗ trợ HTTP request!")
    return
end

-- Helper HTTP
local function httpRequest(method, url, bodyTbl)
    local headers = {
        ["Content-Type"] = "application/json",
        ["Accept"] = "application/json"
    }
    local opts = {
        Url = url,
        Method = method,
        Headers = headers
    }
    if bodyTbl then
        opts.Body = HttpService:JSONEncode(bodyTbl)
    end
    local ok, res = pcall(function()
        return requestFn(opts)
    end)
    if not ok or not res then
        return nil, "HTTP error"
    end
    local decoded = nil
    pcall(function()
        decoded = HttpService:JSONDecode(res.Body or "")
    end)
    return {
        status = res.StatusCode or res.status or 0,
        body = res.Body or "",
        json = decoded
    }, nil
end

local function verifyKey(key)
    local res, err = httpRequest("POST", API_BASE .. "?action=verify", { key = key })
    if err or not res then
        return false, "Không kết nối được API"
    end
    local data = res.json or {}
    if res.status >= 200 and res.status < 300 and data.valid ~= false and data.ok ~= false then
        return true, data
    end
    return false, (data.error or ("Key không hợp lệ (HTTP " .. tostring(res.status) .. ")"))
end

local function sendHeartbeat(key, statusText)
    pcall(function()
        httpRequest("POST", API_BASE .. "?action=heartbeat", {
            key = key,
            account = LocalPlayer.Name,
            user_id = LocalPlayer.UserId,
            job_id = game.JobId,
            place_id = game.PlaceId,
            status = statusText or "online",
            timestamp = os.time()
        })
    end)
end

local function reportJoinResult(key, jobId, resultStatus, message)
    pcall(function()
        httpRequest("POST", API_BASE .. "?action=join_result", {
            key = key,
            account = LocalPlayer.Name,
            job_id = jobId,
            status = resultStatus,
            message = message or "",
            timestamp = os.time()
        })
    end)
end

local function pollJoinCommand(key)
    local url = API_BASE .. "?action=get_command&key=" .. HttpService:UrlEncode(key) .. "&account=" .. HttpService:UrlEncode(LocalPlayer.Name)
    local res = httpRequest("GET", url, nil)
    if not res or not res.json then return nil end
    local data = res.json
    if data.command and data.command.job_id and data.command.job_id ~= "" then
        return data.command
    end
    if data.job_id and data.job_id ~= "" then
        return data
    end
    return nil
end

-- Lấy Gui parent an toàn
local function getGuiParent()
    local ok, parent = pcall(function()
        return gethui and gethui() or CoreGui
    end)
    if ok and parent then return parent end
    return LocalPlayer:WaitForChild("PlayerGui")
end

-- ================= UI: DYNAMIC ISLAND =================
local function createDynamicIsland()
    local old = getGuiParent():FindFirstChild("GiaBaoDynamicIsland")
    if old then old:Destroy() end

    local sg = Instance.new("ScreenGui")
    sg.Name = "GiaBaoDynamicIsland"
    sg.ResetOnSpawn = false
    sg.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
    sg.Parent = getGuiParent()

    local pill = Instance.new("Frame")
    pill.Name = "IslandPill"
    pill.AnchorPoint = Vector2.new(0.5, 0)
    pill.Position = UDim2.new(0.5, 0, 0, 10)
    pill.Size = UDim2.new(0, 230, 0, 36)
    pill.BackgroundColor3 = Color3.fromRGB(18, 18, 22)
    pill.BorderSizePixel = 0
    pill.Parent = sg

    local corner = Instance.new("UICorner")
    corner.CornerRadius = UDim.new(1, 0)
    corner.Parent = pill

    local stroke = Instance.new("UIStroke")
    stroke.Thickness = 2
    stroke.Color = Color3.fromRGB(255, 200, 0)
    stroke.Parent = pill

    local dot = Instance.new("Frame")
    dot.Size = UDim2.new(0, 8, 0, 8)
    dot.AnchorPoint = Vector2.new(0, 0.5)
    dot.Position = UDim2.new(0, 12, 0.5, 0)
    dot.BackgroundColor3 = Color3.fromRGB(34, 197, 94)
    dot.BorderSizePixel = 0
    dot.Parent = pill

    local dotCorner = Instance.new("UICorner")
    dotCorner.CornerRadius = UDim.new(1, 0)
    dotCorner.Parent = dot

    local timeLabel = Instance.new("TextLabel")
    timeLabel.Name = "TimeLabel"
    timeLabel.BackgroundTransparency = 1
    timeLabel.Position = UDim2.new(0, 26, 0, 0)
    timeLabel.Size = UDim2.new(1, -38, 1, 0)
    timeLabel.Font = Enum.Font.GothamBold
    timeLabel.TextSize = 13
    timeLabel.TextColor3 = Color3.fromRGB(255, 255, 255)
    timeLabel.TextXAlignment = Enum.TextXAlignment.Center
    timeLabel.Text = os.date("%H:%M:%S")
    timeLabel.Parent = pill

    -- Đổi màu liên tục + cập nhật giờ phút giây
    local currentOverrideText = nil
    local overrideUntil = 0

    local hue = 0
    RunService.RenderStepped:Connect(function(dt)
        hue = (hue + dt * 0.25) % 1
        local color = Color3.fromHSV(hue, 0.9, 1)
        stroke.Color = color
        timeLabel.TextColor3 = color

        local now = tick()
        if currentOverrideText and now < overrideUntil then
            timeLabel.Text = currentOverrideText
        else
            currentOverrideText = nil
            timeLabel.Text = "🕒 " .. os.date("%H:%M:%S") .. " • " .. LocalPlayer.Name
        end
    end)

    local function showStatus(text, duration)
        currentOverrideText = text
        overrideUntil = tick() + (duration or 4)
        local targetWidth = math.clamp(#text * 8.2 + 44, 230, 420)
        TweenService:Create(pill, TweenInfo.new(0.25, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), {
            Size = UDim2.new(0, targetWidth, 0, 36)
        }):Play()
        task.delay(duration or 4, function()
            if tick() >= overrideUntil then
                TweenService:Create(pill, TweenInfo.new(0.25, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), {
                    Size = UDim2.new(0, 250, 0, 36)
                }):Play()
            end
        end)
    end

    return {
        Gui = sg,
        ShowStatus = showStatus
    }
end

-- ================= LOGIC CHÍNH SAU KHI XÁC MINH =================
local function startHub(apiKey)
    local island = createDynamicIsland()
    island.ShowStatus("Đã xác minh • " .. LocalPlayer.Name, 3)

    -- Theo dõi lỗi Teleport (ví dụ server đầy)
    local isJoining = false
    local lastJoinTime = 0
    local currentTargetJobId = nil

    TeleportService.TeleportInitFailed:Connect(function(player, teleportResult, errorMessage)
        if player ~= LocalPlayer then return end
        local msg = tostring(errorMessage or teleportResult or "Unknown error")
        local isFull = string.find(string.lower(msg), "full") ~= nil
            or teleportResult == Enum.TeleportResult.GameFull
        local status = isFull and "full" or "failed"
        island.ShowStatus((isFull and "Server đầy! " or "Lỗi join! ") .. "Chờ 3s...", 3)
        if currentTargetJobId then
            reportJoinResult(apiKey, currentTargetJobId, status, msg)
        end
        lastJoinTime = tick()
        isJoining = false
    end)

    -- Vòng lặp gửi Heartbeat Online
    task.spawn(function()
        while true do
            sendHeartbeat(apiKey, isJoining and "joining" or "online")
            task.wait(HEARTBEAT_INTERVAL)
        end
    end)

    -- Vòng lặp nhận lệnh Join từ Web (Hop / Dispatch)
    task.spawn(function()
        local lastCmdId = nil
        while true do
            local cmd = pollJoinCommand(apiKey)
            if cmd and cmd.job_id and cmd.job_id ~= "" then
                local cmdId = tostring(cmd.id or cmd.timestamp or cmd.job_id)
                local canJoin = (tick() - lastJoinTime) >= JOIN_COOLDOWN
                if cmdId ~= lastCmdId and not isJoining and canJoin then
                    lastCmdId = cmdId
                    isJoining = true
                    currentTargetJobId = tostring(cmd.job_id)
                    local placeId = tonumber(cmd.place_id) or game.PlaceId or DEFAULT_PLACE_ID
                    local targetName = tostring(cmd.name or cmd.mode or currentTargetJobId)

                    island.ShowStatus("Join " .. targetName .. "...", 6)
                    reportJoinResult(apiKey, currentTargetJobId, "joining", "Đang join " .. targetName)

                    local ok, err = pcall(function()
                        TeleportService:TeleportToPlaceInstance(placeId, currentTargetJobId, LocalPlayer)
                    end)
                    if not ok then
                        reportJoinResult(apiKey, currentTargetJobId, "failed", tostring(err))
                        island.ShowStatus("Join lỗi! Chờ 3s...", 3)
                        lastJoinTime = tick()
                        isJoining = false
                    else
                        -- Đợi 3s cooldown nếu chưa chuyển server
                        task.wait(JOIN_COOLDOWN)
                        lastJoinTime = tick()
                        isJoining = false
                    end
                end
            end
            task.wait(POLL_COMMAND_INTERVAL)
        end
    end)
end

-- ================= UI: MÀN HÌNH NHẬP KEY =================
local function showKeyGate()
    local old = getGuiParent():FindFirstChild("GiaBaoKeyGate")
    if old then old:Destroy() end

    local sg = Instance.new("ScreenGui")
    sg.Name = "GiaBaoKeyGate"
    sg.ResetOnSpawn = false
    sg.Parent = getGuiParent()

    local frame = Instance.new("Frame")
    frame.AnchorPoint = Vector2.new(0.5, 0.5)
    frame.Position = UDim2.new(0.5, 0, 0.5, 0)
    frame.Size = UDim2.new(0, 360, 0, 210)
    frame.BackgroundColor3 = Color3.fromRGB(255, 253, 245)
    frame.BorderSizePixel = 0
    frame.Parent = sg

    local fCorner = Instance.new("UICorner")
    fCorner.CornerRadius = UDim.new(0, 12)
    fCorner.Parent = frame

    local fStroke = Instance.new("UIStroke")
    fStroke.Thickness = 2.5
    fStroke.Color = Color3.fromRGB(24, 24, 27)
    fStroke.Parent = frame

    local title = Instance.new("TextLabel")
    title.BackgroundTransparency = 1
    title.Position = UDim2.new(0, 16, 0, 14)
    title.Size = UDim2.new(1, -32, 0, 28)
    title.Font = Enum.Font.GothamBlack
    title.TextSize = 18
    title.TextColor3 = Color3.fromRGB(24, 24, 27)
    title.TextXAlignment = Enum.TextXAlignment.Left
    title.Text = "Gia Bảo Hub — Nhập API Key"
    title.Parent = frame

    local input = Instance.new("TextBox")
    input.Position = UDim2.new(0, 16, 0, 56)
    input.Size = UDim2.new(1, -32, 0, 40)
    input.BackgroundColor3 = Color3.fromRGB(255, 255, 255)
    input.Font = Enum.Font.Code
    input.TextSize = 14
    input.TextColor3 = Color3.fromRGB(24, 24, 27)
    input.PlaceholderText = "Dán key gb... vào đây"
    input.Text = ""
    input.ClearTextOnFocus = false
    input.Parent = frame

    local iCorner = Instance.new("UICorner")
    iCorner.CornerRadius = UDim.new(0, 8)
    iCorner.Parent = input

    local iStroke = Instance.new("UIStroke")
    iStroke.Thickness = 2
    iStroke.Color = Color3.fromRGB(24, 24, 27)
    iStroke.Parent = input

    local btn = Instance.new("TextButton")
    btn.Position = UDim2.new(0, 16, 0, 110)
    btn.Size = UDim2.new(1, -32, 0, 40)
    btn.BackgroundColor3 = Color3.fromRGB(245, 158, 11)
    btn.Font = Enum.Font.GothamBold
    btn.TextSize = 14
    btn.TextColor3 = Color3.fromRGB(24, 24, 27)
    btn.Text = "Xác minh & Vào Hub"
    btn.Parent = frame

    local bCorner = Instance.new("UICorner")
    bCorner.CornerRadius = UDim.new(0, 8)
    bCorner.Parent = btn

    local bStroke = Instance.new("UIStroke")
    bStroke.Thickness = 2
    bStroke.Color = Color3.fromRGB(24, 24, 27)
    bStroke.Parent = btn

    local msg = Instance.new("TextLabel")
    msg.BackgroundTransparency = 1
    msg.Position = UDim2.new(0, 16, 0, 160)
    msg.Size = UDim2.new(1, -32, 0, 34)
    msg.Font = Enum.Font.GothamBold
    msg.TextSize = 12
    msg.TextColor3 = Color3.fromRGB(220, 38, 38)
    msg.TextWrapped = true
    msg.Text = ""
    msg.Parent = frame

    btn.MouseButton1Click:Connect(function()
        local key = input.Text:gsub("^%s+", ""):gsub("%s+$", "")
        if key == "" then
            msg.TextColor3 = Color3.fromRGB(220, 38, 38)
            msg.Text = "Vui lòng nhập API Key trước."
            return
        end
        msg.TextColor3 = Color3.fromRGB(20, 83, 45)
        msg.Text = "Đang xác minh qua API..."
        local ok, res = verifyKey(key)
        if not ok then
            msg.TextColor3 = Color3.fromRGB(220, 38, 38)
            msg.Text = tostring(res)
            return
        end
        sg:Destroy()
        startHub(key)
    end)
end

-- Tự động dùng key nếu đã set sẵn trong getgenv().GiaBaoKey
if getgenv and type(getgenv().GiaBaoKey) == "string" and getgenv().GiaBaoKey ~= "" then
    local ok = verifyKey(getgenv().GiaBaoKey)
    if ok then
        startHub(getgenv().GiaBaoKey)
    else
        showKeyGate()
    end
else
    showKeyGate()
end
