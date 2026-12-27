--[[
    Violence District — Side Music Player (SoundCloud / YouTube)
    ============================================================
    GitHub : https://github.com/binarik0918/violencedistrictscriptmusic
    Author : binarik0918
    URL    : https://raw.githubusercontent.com/binarik0918/violencedistrictscriptmusic/main/main.lua

    Плеер ИГРАЕТ треки из сторонних сервисов прямо в игре:
      • SoundCloud — прямой поток (progressive mp3/aac) через публичный
                     api-v2 + динамический client_id; при 401 id обновляется
                     один раз на сессию (как в официальном API SoundCloud).
                     Есть ПОИСК треков прямо в UI.
      • YouTube    — качается через публичный конвертер (parvus.fun)
                     в локальный mp3 и играет через getcustomasset.

    Зависимости:
      • filesystem API: writefile / readfile / isfile / isfolder / getcustomasset
      • request (или syn.request / http_request)

    Особенности:
      • Мобильный интерфейс: авто-масштабирование, тач-кнопки крупнее.
      • Загрузочная анимация при старте.
      • Работает на всех инжекторах (Delta, Synapse, Krnl, Fluxus, Xeno).
]]

local Players          = game:GetService("Players")
local SoundService     = game:GetService("SoundService")
local RunService       = game:GetService("RunService")
local TweenService     = game:GetService("TweenService")
local HttpService      = game:GetService("HttpService")
local UserInputService = game:GetService("UserInputService")

local LocalPlayer = Players.LocalPlayer or Players.PlayerAdded:Wait()
local mouse       = LocalPlayer:GetMouse()
local camera      = workspace.CurrentCamera

--// Утилиты эxecutor'ов -----------------------------------------------
local writefile  = writefile  or function(f, d) return syn.writefile(f, d) end
local readfile   = readfile   or function(f) return syn.readfile(f) end
local isfile     = isfile     or function(f) return syn.isfile(f) end
local makefolder = makefolder or function(f) return syn.makefolder(f) end
local isfolder   = isfolder   or function(f) return syn.isfolder(f) end
local getcustom  = getcustomasset or getsynasset
local req        = request or (syn and syn.request) or http_request

local function ensureFolder(p) if not isfolder(p) then pcall(makefolder, p) end end
ensureFolder("audios")

--// Палитра -------------------------------------------------------------
local C = {
    bg      = Color3.fromRGB(14, 14, 20),
    panel   = Color3.fromRGB(24, 24, 34),
    card    = Color3.fromRGB(34, 34, 48),
    accent  = Color3.fromRGB(124, 92, 255),
    accent2 = Color3.fromRGB(255, 92, 160),
    accent3 = Color3.fromRGB(0, 229, 255),
    text    = Color3.fromRGB(255, 255, 255),
    dim     = Color3.fromRGB(155, 155, 180),
    stroke  = Color3.fromRGB(72, 72, 100),
}

--// ---------------------------------------------------------------------
--// Конфиг
--// ---------------------------------------------------------------------
local CONFIG = {
    DefaultVolume = 0.6,
    SearchLimit   = 12,
    Tracks = {
        { url = "https://soundcloud.com/forss/flickermood" },
        { url = "https://soundcloud.com/daftpunk/around-the-world" },
        { url = "https://soundcloud.com/daftpunk/get-lucky" },
        { url = "https://soundcloud.com/daftpunk/da-funk" },
        { url = "https://www.youtube.com/watch?v=dQw4w9WgXcQ" },
        { url = "https://www.youtube.com/watch?v=3JZ_D3ELwOQ" },
    },
}

--// ---------------------------------------------------------------------
--// SoundCloud API
--// ---------------------------------------------------------------------
local SC = { clientId = nil }

local function scGetClientId()
    if SC.clientId then return SC.clientId end
    local ok, page = pcall(function() return req({Method="GET", Url="https://soundcloud.com/}).Body end)
    if not ok or not page then return nil end
    local assets = {}
    for a in page:gmatch("https://a%-v2%.sndcdn%.com/assets/[^\"']+%.js") do assets[#assets+1] = a end
    if #assets == 0 then
        for a in page:gmatch("/assets/[^\"']+%.js") do assets[#assets+1] = "https://a-v2.sndcdn.com"..a end
    end
    for _, url in ipairs(assets) do
        local ok2, body = pcall(function() return req({Method="GET", Url=url}).Body end)
        if ok2 and body then
            local id = body:match('client_id%s*:%s*"([%w]+)"') or body:match('clientId%s*=%s*"([%w]+)"')
            if id then SC.clientId = id; return id end
        end
    end
    return nil
end

local function scReq(url)
    local id = scGetClientId()
    if not id then return nil, "no client_id" end
    local full = url .. (url:find("?") and "&" or "?") .. "client_id=" .. id
    local ok, res = pcall(req, {Method="GET", Url=full})
    if not ok or not res then return nil, "request failed" end
    if res.StatusCode == 401 then
        SC.clientId = nil
        local nid = scGetClientId()
        if nid and nid ~= id then
            local f2 = url .. (url:find("?") and "&" or "?") .. "client_id=" .. nid
            local ok2, r2 = pcall(req, {Method="GET", Url=f2})
            if ok2 and r2 and r2.StatusCode == 200 then return r2.Body end
        end
        return nil, "unauthorized"
    end
    if res.StatusCode ~= 200 then return nil, "http " .. tostring(res.StatusCode) end
    return res.Body
end

local function scJson(url)
    local body, err = scReq(url)
    if not body then return nil, err end
    local ok, data = pcall(function() return HttpService:JSONDecode(body) end)
    if not ok then return nil, "bad json" end
    return data
end

local function scSearch(query)
    local url = "https://api-v2.soundcloud.com/search/tracks?q="
        .. HttpService:UrlEncode(query) .. "&limit=" .. tostring(CONFIG.SearchLimit)
        .. "&linked_partitioning=1"
    local data, err = scJson(url)
    if not data then return nil, err end
    local out = {}
    for _, it in ipairs(data.collection or {}) do
        if it.permalink_url then
            out[#out+1] = { url = it.permalink_url, title = it.title or "",
                            artist = (it.user and it.user.username) or "" }
        end
    end
    return out
end

local function scResolve(trackUrl)
    local data, err = scJson("https://api-v2.soundcloud.com/resolve?url=" .. HttpService:UrlEncode(trackUrl))
    if not data then return nil, err end
    local media = data.media or data.track_media or (data.tracks and data.tracks[1] and data.tracks[1].media)
    if not media or not media.transcodings then return nil, "no transcodings" end
    local pick = nil
    for _, t in ipairs(media.transcodings) do
        if t.format and t.format.protocol == "progressive" and not t.snipped then pick = t; break end
    end
    if not pick then
        for _, t in ipairs(media.transcodings) do
            if t.format and t.format.protocol == "hls" and not t.snipped then pick = t; break end
        end
    end
    if not pick then return nil, "not playable" end
    local stream = scJson(pick.url)
    if not stream or not stream.url then return nil, "no stream url" end
    return {
        audioUrl = stream.url,
        title    = data.title or (data.user and data.user.username) or "SoundCloud",
        artist   = (data.user and data.user.username) or "",
    }
end

--// ---------------------------------------------------------------------
--// YouTube
--// ---------------------------------------------------------------------
local function ytGetId(url)
    if url:match("^[%w%-_]+$") then return url end
    return url:match("[?&]v=([%w%-_]+)") or url:match("youtu%.be/([%w%-_]+)")
        or url:match("youtube%.com/shorts/([%w%-_]+)")
end

local function ytDownload(videoId)
    local path = "audios/" .. videoId .. ".mp3"
    if isfile(path) then return { audioUrl = getcustom(path), title = "YouTube " .. videoId } end
    local ok, res = pcall(req, {Method="POST", Url="https://parvus.fun/yt/audio?videoId="..videoId})
    if not ok or not res or res.StatusCode == 404 then return nil, "converter unavailable" end
    local body = res.Body
    if not body or #body < 100 then return nil, "empty response" end
    if body:sub(1,1) == "{" then
        local okJ, j = pcall(function() return HttpService:JSONDecode(body) end)
        if okJ and j and j.url then
            local ok2, r2 = pcall(req, {Method="GET", Url=j.url, Options={Binary=true}})
            if ok2 and r2 and r2.Body then body = r2.Body else return nil, "dl fail" end
        else return nil, "converter error" end
    end
    pcall(writefile, path, body)
    if not isfile(path) then return nil, "write fail" end
    return { audioUrl = getcustom(path), title = "YouTube " .. videoId }
end

local function loadSource(url)
    if not url or url == "" then return nil, "empty url" end
    if url:find("soundcloud%.com") then return scResolve(url)
    elseif url:find("youtu") or url:match("^[%w%-_]+$") then
        local v = ytGetId(url)
        if not v then return nil, "bad yt url" end
        return ytDownload(v)
    end
    return scResolve(url)
end

--// ---------------------------------------------------------------------
--// UI helpers
--// ---------------------------------------------------------------------
local function mk(c, p, par)
    local o = Instance.new(c)
    for k, v in pairs(p) do o[k] = v end
    o.Parent = par
    return o
end

local function round(o, r)
    local c = Instance.new("UICorner"); c.CornerRadius = UDim.new(0, r or 10); c.Parent = o
end

local function stroke(o, col, th)
    local s = Instance.new("UIStroke"); s.Color = col or C.stroke; s.Thickness = th or 1; s.Parent = o
    return s
end

local function tween(obj, t, props, style)
    local ti = TweenInfo.new(t or 0.3, style or Enum.EasingStyle.Quad, Enum.EasingDirection.Out)
    local tw = TweenService:Create(obj, ti, props); tw:Play(); return tw
end

local gui

--// ---------------------------------------------------------------------
--// Splash / Loading animation
--// ---------------------------------------------------------------------
local function showLoading(onDone)
    local cover = mk("Frame", {
        Name = "Splash", Size = UDim2.new(1, 0, 1, 0),
        BackgroundColor3 = C.bg, BorderSizePixel = 0,
        ZIndex = 99, Parent = gui,
    })

    -- Title
    local title = mk("TextLabel", {
        Text = "Violence District", TextSize = 36, Font = Enum.Font.GothamBold,
        TextColor3 = C.text, BackgroundTransparency = 1,
        AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.new(0.5, 0, 0.42, 0),
        ZIndex = 99, Parent = cover,
    })
    mk("UIGradient", {
        Color = ColorSequence.new({ ColorSequenceKeypoint.new(0, C.accent), ColorSequenceKeypoint.new(1, C.accent2) }),
        Rotation = 45, Parent = title,
    })

    -- Subtitle
    local sub = mk("TextLabel", {
        Text = "Music Player  •  binarik0918", TextSize = 14, Font = Enum.Font.Gotham,
        TextColor3 = C.dim, BackgroundTransparency = 1,
        AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.new(0.5, 0, 0.48, 0),
        ZIndex = 99, Parent = cover,
    })

    -- Loading bar track
    local track = mk("Frame", {
        AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.new(0.5, 0, 0.56, 0),
        Size = UDim2.new(0, 240, 0, 6),
        BackgroundColor3 = C.card, BorderSizePixel = 0, ZIndex = 99, Parent = cover,
    })
    round(track, 10)

    -- Loading bar fill
    local fill = mk("Frame", {
        Name = "Fill", Size = UDim2.new(0, 0, 1, 0),
        BackgroundColor3 = C.accent, BorderSizePixel = 0, ZIndex = 99, Parent = track,
    })
    round(fill, 10)
    mk("UIGradient", {
        Color = ColorSequence.new({ ColorSequenceKeypoint.new(0, C.accent), ColorSequenceKeypoint.new(1, C.accent2) }),
        Rotation = 0, Parent = fill,
    })

    -- Status text
    local status = mk("TextLabel", {
        Text = "Загрузка…", TextSize = 12, Font = Enum.Font.Gotham,
        TextColor3 = C.dim, BackgroundTransparency = 1,
        AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.new(0.5, 0, 0.60, 0),
        ZIndex = 99, Parent = cover,
    })

    -- Aнимация появления
    title.TextTransparency = 1
    sub.TextTransparency = 1
    track.BackgroundTransparency = 1
    status.TextTransparency = 1

    tween(title, 0.5, {TextTransparency = 0})
    task.delay(0.2, function() tween(sub, 0.5, {TextTransparency = 0}) end)
    task.delay(0.4, function() tween(track, 0.5, {BackgroundTransparency = 0}) end)
    task.delay(0.6, function() tween(status, 0.5, {TextTransparency = 0}) end)

    -- Aнимация прогресса
    task.delay(0.8, function()
        tween(fill, 1.6, {Size = UDim2.new(1, 0, 1, 0)}, Enum.EasingStyle.Quad)
        -- Пульсация
        task.spawn(function()
            while fill.Parent do
                tween(fill, 0.5, {BackgroundColor3 = C.accent2})
                task.wait(0.5)
                tween(fill, 0.5, {BackgroundColor3 = C.accent})
                task.wait(0.5)
            end
        end)
    end)

    -- Статусы
    task.delay(0.5, function() status.Text = "Инициализация SoundCloud…" end)
    task.delay(1.2, function() status.Text = "Загрузка плейлиста…" end)
    task.delay(2.0, function() status.Text = "Готово!" end)

    -- Закрытие
    task.delay(2.4, function()
        tween(title, 0.4, {TextTransparency = 1})
        tween(sub, 0.4, {TextTransparency = 1})
        tween(track, 0.4, {BackgroundTransparency = 1})
        tween(fill, 0.4, {BackgroundTransparency = 1})
        tween(status, 0.4, {TextTransparency = 1})
        task.delay(0.4, function()
            tween(cover, 0.4, {BackgroundTransparency = 1})
            task.delay(0.4, function()
                cover:Destroy()
                if onDone then onDone() end
            end)
        end)
    end)
end

--// ---------------------------------------------------------------------
--// Build UI
--// ---------------------------------------------------------------------
local ui = {}

local function buildUI()
    if gui and gui.Parent then gui:Destroy() end
    gui = mk("ScreenGui", {
        Name = "VD_MusicPlayer", ResetOnSpawn = false,
        IgnoreGuiInset = true, ZIndexBehavior = Enum.ZIndexBehavior.Sibling,
        Parent = LocalPlayer:WaitForChild("PlayerGui"),
    })

    -- Определение мобильного
    local isMobile = UserInputService.TouchEnabled and not UserInputService.KeyboardEnabled
    local scale = isMobile and 1.15 or 1.0

    local main = mk("Frame", {
        AnchorPoint = Vector2.new(0.5, 0.5),
        Position = UDim2.new(0.5, 0, 0.5, 0),
        Size = UDim2.new(0, math.floor(520*scale), 0, math.floor(620*scale)),
        BackgroundColor3 = C.bg, BorderSizePixel = 0, Parent = gui,
    })
    round(main, 16)
    stroke(main, C.stroke, 1)
    mk("UIListLayout", {
        Padding = UDim.new(0, 8),
        SortOrder = Enum.SortOrder.LayoutOrder,
        HorizontalAlignment = Enum.HorizontalAlignment.Center,
    }, main)

    -- Шапка с градиентом
    local header = mk("Frame", {
        Size = UDim2.new(1, -16, 0, math.floor(54*scale)),
        LayoutOrder = 1, BackgroundColor3 = C.accent, BorderSizePixel = 0, Parent = main,
    })
    round(header, 12)
    mk("UIGradient", {
        Color = ColorSequence.new({ ColorSequenceKeypoint.new(0, C.accent), ColorSequenceKeypoint.new(1, C.accent2) }),
        Rotation = 45, Parent = header,
    })

    local titleLbl = mk("TextLabel", {
        Text = "🎵 Violence District — Music", TextSize = math.floor(17*scale),
        Font = Enum.Font.GothamBold, TextColor3 = C.text,
        BackgroundTransparency = 1, Size = UDim2.new(1, -50, 1, 0),
        TextXAlignment = Enum.TextXAlignment.Left, Parent = header,
    })
    local collapse = mk("TextButton", {
        Text = "—", TextSize = 18, Font = Enum.Font.GothamBold,
        TextColor3 = C.text, BackgroundColor3 = Color3.fromRGB(255, 255, 255),
        BackgroundTransparency = 0.75, BorderSizePixel = 0,
        Size = UDim2.new(0, 34, 0, 34), Position = UDim2.new(1, -42, 0, 10),
        Parent = header,
    })
    round(collapse, 8)
    collapse.MouseButton1Click:Connect(function() main.Visible = not main.Visible end)

    -- Drag
    local drag, dragStart, startPos
    header.InputBegan:Connect(function(input)
        if input.UserInputType == Enum.UserInputType.MouseButton1
        or input.UserInputType == Enum.UserInputType.Touch then
            drag, dragStart, startPos = true, input.Position, main.Position
        end
    end)
    header.InputEnded:Connect(function(input)
        if input.UserInputType == Enum.UserInputType.MouseButton1
        or input.UserInputType == Enum.UserInputType.Touch then
            drag = false
        end
    end)
    UserInputService.InputChanged:Connect(function(input)
        if not drag then return end
        if input.UserInputType == Enum.UserInputType.MouseMovement
        or input.UserInputType == Enum.UserInputType.Touch then
            local d = Vector2.new(input.Position.X, input.Position.Y)
                - Vector2.new(dragStart.X, dragStart.Y)
            main.Position = UDim2.new(startPos.X.Scale, startPos.X.Offset + d.X,
                                      startPos.Y.Scale, startPos.Y.Offset + d.Y)
        end
    end)

    -- Поиск
    local searchWrap = mk("Frame", {
        Size = UDim2.new(1, -16, 0, math.floor(42*scale)),
        LayoutOrder = 2, BackgroundTransparency = 1, Parent = main,
    })
    local searchBox = mk("TextBox", {
        PlaceholderText = "🔍  Поиск трека на SoundCloud…", Text = "",
        TextSize = math.floor(14*scale), Font = Enum.Font.Gotham,
        TextColor3 = C.text, PlaceholderColor3 = C.dim,
        BackgroundColor3 = C.card, BorderSizePixel = 0,
        Size = UDim2.new(1, -74, 1, 0), ClearTextOnFocus = false, Parent = searchWrap,
    })
    round(searchBox, 10); stroke(searchBox, C.stroke, 1)
    local searchBtn = mk("TextButton", {
        Text = "Искать", TextSize = math.floor(13*scale), Font = Enum.Font.GothamBold,
        TextColor3 = C.text, BackgroundColor3 = C.accent3,
        BorderSizePixel = 0, Size = UDim2.new(0, 66, 1, 0),
        Position = UDim2.new(1, -66, 0, 0), Parent = searchWrap,
    })
    round(searchBtn, 10)

    -- Результаты поиска
    local results = mk("ScrollingFrame", {
        Name = "Results", Size = UDim2.new(1, -16, 0, 140),
        Position = UDim2.new(0, 8, 0, 0), BackgroundColor3 = C.panel,
        BorderSizePixel = 0, Visible = false, ZIndex = 10,
        CanvasSize = UDim2.new(0, 0, 0, 0), AutomaticCanvasSize = Enum.AutomaticSize.Y,
        ScrollBarThickness = 5, Parent = main,
    })
    round(results, 10)
    mk("UIListLayout", {
        Padding = UDim.new(0, 4), SortOrder = Enum.SortOrder.LayoutOrder,
        HorizontalAlignment = Enum.HorizontalAlignment.Center, Parent = results,
    })

    -- Поле для ссылки
    local inputWrap = mk("Frame", {
        Size = UDim2.new(1, -16, 0, math.floor(42*scale)),
        LayoutOrder = 3, BackgroundTransparency = 1, Parent = main,
    })
    local urlBox = mk("TextBox", {
        PlaceholderText = "🔗  Вставь ссылку SoundCloud / YouTube…", Text = "",
        TextSize = math.floor(13*scale), Font = Enum.Font.Gotham,
        TextColor3 = C.text, PlaceholderColor3 = C.dim,
        BackgroundColor3 = C.card, BorderSizePixel = 0,
        Size = UDim2.new(1, -74, 1, 0), ClearTextOnFocus = false, Parent = inputWrap,
    })
    round(urlBox, 10); stroke(urlBox, C.stroke, 1)
    local goBtn = mk("TextButton", {
        Text = "Добавить", TextSize = math.floor(12*scale), Font = Enum.Font.GothamBold,
        TextColor3 = C.text, BackgroundColor3 = C.accent,
        BorderSizePixel = 0, Size = UDim2.new(0, 66, 1, 0),
        Position = UDim2.new(1, -66, 0, 0), Parent = inputWrap,
    })
    round(goBtn, 10)

    -- Сейчас играет
    local nowPlaying = mk("TextLabel", {
        Text = "—", TextSize = math.floor(16*scale), Font = Enum.Font.GothamBold,
        TextColor3 = C.text, BackgroundTransparency = 1,
        Size = UDim2.new(1, -16, 0, math.floor(34*scale)),
        LayoutOrder = 4, TextTruncate = Enum.TextTruncate.AtEnd, Parent = main,
    })
    local statusLabel = mk("TextLabel", {
        Text = "", TextSize = math.floor(12*scale), Font = Enum.Font.Gotham,
        TextColor3 = C.dim, BackgroundTransparency = 1,
        Size = UDim2.new(1, -16, 0, 16),
        LayoutOrder = 5, TextTruncate = Enum.TextTruncate.AtEnd, Parent = main,
    })

    -- Прогресс (кликабельный Frame → заменяем на TextButton)
    local progWrap = mk("Frame", {
        Size = UDim2.new(1, -16, 0, 20), LayoutOrder = 6,
        BackgroundTransparency = 1, Parent = main,
    })
    local bar = mk("TextButton", {
        Name = "Bar", AutoButtonColor = false,
        Text = "", BackgroundColor3 = C.card, BorderSizePixel = 0,
        Size = UDim2.new(1, 0, 0, 8), AnchorPoint = Vector2.new(0, 0.5),
        Position = UDim2.new(0, 0, 0.5, 0), Parent = progWrap,
    })
    round(bar, 10)
    local fill = mk("Frame", {
        Name = "Fill", Size = UDim2.new(0, 0, 1, 0), BackgroundColor3 = C.accent,
        BorderSizePixel = 0, Parent = bar,
    })
    round(fill, 10)
    mk("UIGradient", {
        Color = ColorSequence.new({ ColorSequenceKeypoint.new(0, C.accent), ColorSequenceKeypoint.new(1, C.accent2) }),
        Rotation = 0, Parent = fill,
    })
    local time = mk("TextLabel", {
        Text = "0:00 / 0:00", TextSize = 11, Font = Enum.Font.Gotham,
        TextColor3 = C.dim, BackgroundTransparency = 1,
        Size = UDim2.new(1, 0, 0, 14), Position = UDim2.new(0, 0, 0, 10), Parent = progWrap,
    })

    -- Кнопки управления (крупные для тача)
    local btnSize = math.floor(48*scale)
    local controls = mk("Frame", {
        Size = UDim2.new(1, -16, 0, math.floor(56*scale)),
        LayoutOrder = 7, BackgroundTransparency = 1, Parent = main,
    })
    mk("UIListLayout", {
        Padding = UDim.new(0, 12), FillDirection = Enum.FillDirection.Horizontal,
        HorizontalAlignment = Enum.HorizontalAlignment.Center,
        VerticalAlignment = Enum.VerticalAlignment.Center, Parent = controls,
    })
    local function ctrlBtn(txt, w, col)
        local b = mk("TextButton", {
            Text = txt, TextSize = math.floor(20*scale), Font = Enum.Font.GothamBold,
            TextColor3 = C.text, BackgroundColor3 = col or C.card,
            BorderSizePixel = 0, Size = UDim2.new(0, w, 0, btnSize), Parent = controls,
        })
        round(b, 12)
        return b
    end
    local prevBtn = ctrlBtn("◀◀", math.floor(56*scale))
    local playBtn = ctrlBtn("▶", math.floor(64*scale), C.accent)
    local nextBtn = ctrlBtn("▶▶", math.floor(56*scale))

    -- Громкость
    local volWrap = mk("Frame", {
        Size = UDim2.new(1, -16, 0, math.floor(44*scale)),
        LayoutOrder = 8, BackgroundTransparency = 1, Parent = main,
    })
    local volBar = mk("TextButton", {
        Name = "VolBar", AutoButtonColor = false, Text = "",
        BackgroundColor3 = C.card, BorderSizePixel = 0,
        Size = UDim2.new(1, -80, 0, 10), AnchorPoint = Vector2.new(0, 0.5),
        Position = UDim2.new(0, 0, 0.5, 0), Parent = volWrap,
    })
    round(volBar, 10)
    local volFill = mk("Frame", {
        Name = "Fill", Size = UDim2.new(CONFIG.DefaultVolume, 0, 1, 0),
        BackgroundColor3 = C.accent3, BorderSizePixel = 0, Parent = volBar,
    })
    round(volFill, 10)
    local volLabel = mk("TextButton", {
        Text = tostring(math.floor(CONFIG.DefaultVolume*100)) .. "%",
        TextSize = math.floor(14*scale), Font = Enum.Font.GothamBold,
        TextColor3 = C.text, BackgroundColor3 = C.accent2,
        BorderSizePixel = 0, Size = UDim2.new(0, 70, 0, math.floor(34*scale)),
        Position = UDim2.new(1, -70, 0, math.floor(5*scale)), Parent = volWrap,
    })
    round(volLabel, 8)

    -- Плейлист
    local scroll = mk("ScrollingFrame", {
        Name = "Playlist", Size = UDim2.new(1, -16, 1, -340),
        Position = UDim2.new(0, 8, 0, 310), BackgroundColor3 = C.panel,
        BorderSizePixel = 0, CanvasSize = UDim2.new(0, 0, 0, 0),
        AutomaticCanvasSize = Enum.AutomaticSize.Y,
        ScrollBarThickness = 5, Parent = main,
    })
    round(scroll, 10)
    mk("UIListLayout", {
        Padding = UDim.new(0, 4), SortOrder = Enum.SortOrder.LayoutOrder,
        HorizontalAlignment = Enum.HorizontalAlignment.Center, Parent = scroll,
    })

    ui = {
        main = main, nowPlaying = nowPlaying, statusLabel = statusLabel,
        bar = bar, fill = fill, time = time,
        play = playBtn, prev = prevBtn, nextB = nextBtn,
        volBar = volBar, volFill = volFill, volLabel = volLabel,
        scroll = scroll, urlBox = urlBox, goBtn = goBtn,
        searchBox = searchBox, searchBtn = searchBtn, results = results,
    }
end

--// ---------------------------------------------------------------------
--// Плеер
--// ---------------------------------------------------------------------
local snd
local playlist = {}
local idx = 1
local loading = false
local resolvedCache = {}

local function setStatus(t)
    if ui.statusLabel then ui.statusLabel.Text = t or "" end
end

local function playIndex(i, force)
    if loading then return end
    if i < 1 or i > #playlist then return end
    idx = i
    local entry = playlist[i]
    if ui.nowPlaying then ui.nowPlaying.Text = "⏳ " .. (entry.title or entry.url or "") end
    setStatus("Загрузка…")
    loading = true
    task.spawn(function()
        local resolved = resolvedCache[entry.url]
        if not resolved or force then
            local r, err = loadSource(entry.url)
            if r then resolvedCache[entry.url] = r; resolved = r
            else setStatus("Ошибка: " .. tostring(err)); loading = false; return end
        end
        snd.SoundId = resolved.audioUrl
        snd.TimePosition = 0
        snd:Play()
        if ui.nowPlaying then ui.nowPlaying.Text = "🎵 " .. (resolved.title or entry.url) end
        setStatus(resolved.artist or "")
        if ui.play then ui.play.Text = "⏸" end
        loading = false
    end)
end

local function nextTrack() playIndex(idx % #playlist + 1) end
local function prevTrack() playIndex((idx - 2) % #playlist + 1) end

local function buildPlaylistUI()
    if not ui.scroll then return end
    for _, c in ipairs(ui.scroll:GetChildren()) do
        if c:IsA("TextButton") then c:Destroy() end
    end
    for n, entry in ipairs(playlist) do
        local row = mk("TextButton", {
            Text = string.format("%d.  %s", n, entry.title or entry.url),
            TextSize = 13, Font = Enum.Font.Gotham, TextColor3 = C.text,
            BackgroundColor3 = C.card, BorderSizePixel = 0,
            Size = UDim2.new(1, -8, 0, 40), LayoutOrder = n,
            TextTruncate = Enum.TextTruncate.AtEnd,
            TextXAlignment = Enum.TextXAlignment.Left, Parent = ui.scroll,
        })
        round(row, 8)
        mk("UIPadding", {PaddingLeft = UDim.new(0, 8)}, row)
        row.MouseButton1Click:Connect(function() playIndex(n) end)
    end
end

--// ---------------------------------------------------------------------
--// Поиск
--// ---------------------------------------------------------------------
local function renderSearchResults(list)
    if not ui.results then return end
    local r = ui.results
    for _, c in ipairs(r:GetChildren()) do
        if c:IsA("TextButton") or c:IsA("TextLabel") then c:Destroy() end
    end
    r.Visible = true

    if not list or #list == 0 then
        mk("TextLabel", {
            Text = "Ничего не найдено", TextSize = 13, Font = Enum.Font.Gotham,
            TextColor3 = C.dim, BackgroundTransparency = 1,
            Size = UDim2.new(1, -16, 0, 30), Parent = r,
        })
        return
    end

    for i, item in ipairs(list) do
        local row = mk("TextButton", {
            Text = string.format("%s  —  %s", item.title, item.artist),
            TextSize = 13, Font = Enum.Font.Gotham, TextColor3 = C.text,
            BackgroundColor3 = C.card, BorderSizePixel = 0,
            Size = UDim2.new(1, -8, 0, 40), LayoutOrder = i,
            TextTruncate = Enum.TextTruncate.AtEnd,
            TextXAlignment = Enum.TextXAlignment.Left, Parent = r,
        })
        round(row, 8)
        mk("UIPadding", {PaddingLeft = UDim.new(0, 8)}, row)
        row.MouseButton1Click:Connect(function()
            table.insert(playlist, { url = item.url, title = item.title })
            buildPlaylistUI()
            playIndex(#playlist)
            r.Visible = false
        end)
    end
end

local function doSearch()
    local q = ui.searchBox.Text
    if not q or q == "" then return end
    setStatus("Ищу «" .. q .. "»…")
    task.spawn(function()
        local list, err = scSearch(q)
        if list then
            renderSearchResults(list)
            setStatus("Найдено: " .. tostring(#list))
        else
            setStatus("Поиск ошибка: " .. tostring(err))
        end
    end)
end

--// ---------------------------------------------------------------------
--// Инициализация
--// ---------------------------------------------------------------------
local function init()
    snd = Instance.new("Sound")
    snd.Name = "VD_SideMusic"
    snd.Parent = SoundService
    snd.Volume = CONFIG.DefaultVolume
    snd.Ended:Connect(function() if snd.SoundId ~= "" then nextTrack() end end)

    buildUI()
    playlist = CONFIG.Tracks
    buildPlaylistUI()

    ui.play.MouseButton1Click:Connect(function()
        if snd.Playing then snd:Pause(); ui.play.Text = "▶"
        else snd:Play(); ui.play.Text = "⏸" end
    end)
    ui.nextB.MouseButton1Click:Connect(nextTrack)
    ui.prev.MouseButton1Click:Connect(prevTrack)

    ui.searchBtn.MouseButton1Click:Connect(doSearch)
    ui.searchBox.FocusLost:Connect(function(enter) if enter then doSearch() end end)

    ui.goBtn.MouseButton1Click:Connect(function()
        local url = ui.urlBox.Text
        if url and url ~= "" then
            table.insert(playlist, { url = url })
            buildPlaylistUI()
            playIndex(#playlist)
            ui.urlBox.Text = ""
        end
    end)

    ui.bar.MouseButton1Down:Connect(function()
        if snd.TimeLength <= 0 then return end
        local abs, size = ui.bar.AbsolutePosition, ui.bar.AbsoluteSize.X
        local p = math.clamp((mouse.X - abs.X) / size, 0, 1)
        snd.TimePosition = p * snd.TimeLength
    end)

    ui.volBar.MouseButton1Down:Connect(function()
        local abs, size = ui.volBar.AbsolutePosition, ui.volBar.AbsoluteSize.X
        local v = math.clamp((mouse.X - abs.X) / size, 0, 1)
        snd.Volume = v
        ui.volFill.Size = UDim2.new(v, 0, 1, 0)
        ui.volLabel.Text = tostring(math.floor(v * 100)) .. "%"
    end)

    RunService.RenderStepped:Connect(function()
        if not snd then return end
        local dur = snd.TimeLength or 0
        local pos = snd.TimePosition or 0
        local p = (dur > 0) and (pos / dur) or 0
        if ui.fill then ui.fill.Size = UDim2.new(p, 0, 1, 0) end
        if ui.time then
            ui.time.Text = string.format("%d:%02d / %d:%02d",
                math.floor(pos/60), math.floor(pos%60),
                math.floor(dur/60), math.floor(dur%60))
        end
    end)

    -- Показать splash → потом сразу запустить первый трек
    showLoading(function()
        task.delay(0.5, function() playIndex(1) end)
    end)
end

init()