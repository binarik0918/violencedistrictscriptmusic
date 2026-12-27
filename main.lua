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

    Управление:
      ▶/⏸ play-pause, ▶▶/◀◀ — треки, клик по полосе — перемотка,
      клик по громкости — громкость. Заголовок перетаскивается, «—» сворачивает.
      Поле "Поиск" — ищет на SoundCloud, по клику на результат добавляет в плейлист.

    Как добавить свой трек: вставь ссылку в поле "Вставь ссылку…" (SoundCloud или YouTube).
]]

local Players      = game:GetService("Players")
local SoundService = game:GetService("SoundService")
local RunService   = game:GetService("RunService")
local TweenService = game:GetService("TweenService")
local HttpService  = game:GetService("HttpService")
local UserInputService = game:GetService("UserInputService")

local LocalPlayer  = Players.LocalPlayer or Players.PlayerAdded:Wait()
local mouse        = LocalPlayer:GetMouse()

--// Утилиты эxecutor'ов (сойдёт и полный набор) ----------------------------
local writefile   = writefile   or function(f, d) return syn.writefile(f, d) end
local readfile    = readfile    or function(f) return syn.readfile(f) end
local isfile      = isfile      or function(f) return syn.isfile(f) end
local makefolder  = makefolder  or function(f) return syn.makefolder(f) end
local isfolder    = isfolder    or function(f) return syn.isfolder(f) end
local getcustom   = getcustomasset or getsynasset
local req         = request or (syn and syn.request) or http_request

local function ensureFolder(p)
    if not isfolder(p) then pcall(makefolder, p) end
end
ensureFolder("audios")

--// ------------------------------------------------------------------
--// КОНФИГ
--// ------------------------------------------------------------------
local CONFIG = {
    DefaultVolume = 0.6,
    SearchLimit   = 12,     -- сколько результатов поиска показывать

    Tracks = {
        { url = "https://soundcloud.com/forss/flickermood" },
        { url = "https://soundcloud.com/daftpunk/around-the-world" },
        { url = "https://soundcloud.com/daftpunk/get-lucky" },
        { url = "https://soundcloud.com/daftpunk/da-funk" },
        { url = "https://www.youtube.com/watch?v=dQw4w9WgXcQ" },
        { url = "https://www.youtube.com/watch?v=3JZ_D3ELwOQ" },
    },
}

--// ------------------------------------------------------------------
--// SoundCloud: client_id + поток + поиск
--// ------------------------------------------------------------------
local SC = { clientId = nil }

local function scGetClientId()
    if SC.clientId then return SC.clientId end
    local ok, page = pcall(function()
        return req({ Method = "GET", Url = "https://soundcloud.com/" }).Body
    end)
    if not ok or not page then return nil end

    local assets = {}
    for a in page:gmatch("https://a%-v2%.sndcdn%.com/assets/[^\"']+%.js") do
        assets[#assets + 1] = a
    end
    if #assets == 0 then
        for a in page:gmatch("/assets/[^\"']+%.js") do
            assets[#assets + 1] = "https://a-v2.sndcdn.com" .. a
        end
    end

    for _, url in ipairs(assets) do
        local ok2, body = pcall(function()
            return req({ Method = "GET", Url = url }).Body
        end)
        if ok2 and body then
            local id = body:match('client_id%s*:%s*"([%w]+)"')
                or body:match('clientId%s*=%s*"([%w]+)"')
            if id then
                SC.clientId = id
                return id
            end
        end
    end
    return nil
end

local function scReq(url)
    local id = scGetClientId()
    if not id then return nil, "no client_id" end
    local sep = url:find("?") and "&" or "?"
    local full = url .. sep .. "client_id=" .. id

    local ok, res = pcall(req, { Method = "GET", Url = full })
    if not ok or not res then return nil, "request failed" end
    if res.StatusCode == 401 then
        SC.clientId = nil
        local newId = scGetClientId()
        if newId and newId ~= id then
            local full2 = url .. (url:find("?") and "&" or "?") .. "client_id=" .. newId
            local ok2, res2 = pcall(req, { Method = "GET", Url = full2 })
            if ok2 and res2 and res2.StatusCode == 200 then
                return res2.Body
            end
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

-- поиск по SoundCloud
local function scSearch(query)
    local url = "https://api-v2.soundcloud.com/search/tracks?q="
        .. HttpService:UrlEncode(query)
        .. "&limit=" .. tostring(CONFIG.SearchLimit)
        .. "&linked_partitioning=1"
    local data, err = scJson(url)
    if not data then return nil, err end

    local out = {}
    local coll = data.collection or {}
    for _, item in ipairs(coll) do
        if item.permalink_url then
            out[#out + 1] = {
                url    = item.permalink_url,
                title  = item.title or "",
                artist  = (item.user and item.user.username) or "",
                dur     = (item.duration or 0) / 1000,
            }
        end
    end
    return out
end

-- разрешить ссылку SoundCloud -> прямой mp3/aac URL
local function scResolve(trackUrl)
    local data, err = scJson("https://api-v2.soundcloud.com/resolve?url="
        .. HttpService:UrlEncode(trackUrl))
    if not data then return nil, err end

    local media = data.media or data.track_media
        or (data.tracks and data.tracks[1] and data.tracks[1].media)
    if not media or not media.transcodings then return nil, "no transcodings" end

    local pick = nil
    for _, t in ipairs(media.transcodings) do
        if t.format and t.format.protocol == "progressive" and not t.snipped then
            pick = t; break
        end
    end
    if not pick then
        for _, t in ipairs(media.transcodings) do
            if t.format and t.format.protocol == "hls" and not t.snipped then
                pick = t; break
            end
        end
    end
    if not pick then return nil, "not playable" end

    local stream = scJson(pick.url)
    if not stream or not stream.url then return nil, "no stream url" end

    return {
        audioUrl = stream.url,
        title    = data.title or (data.user and data.user.username) or "SoundCloud",
        artist   = (data.user and data.user.username) or "",
        duration = (data.duration or 0) / 1000,
    }
end

--// ------------------------------------------------------------------
--// YouTube: скачать mp3 через parvus.fun
--// ------------------------------------------------------------------
local function ytGetId(url)
    if url:match("^[%w%-_]+$") then return url end
    return url:match("[?&]v=([%w%-_]+)")
        or url:match("youtu%.be/([%w%-_]+)")
        or url:match("youtube%.com/shorts/([%w%-_]+)")
end

local function ytDownload(videoId)
    local path = "audios/" .. videoId .. ".mp3"
    if isfile(path) then
        return { audioUrl = getcustom(path), title = "YouTube " .. videoId, cached = true }
    end

    local ok, res = pcall(req, {
        Method = "POST",
        Url = "https://parvus.fun/yt/audio?videoId=" .. videoId,
    })
    if not ok or not res or res.StatusCode == 404 then
        return nil, "youtube converter unavailable"
    end

    local body = res.Body
    if not body or #body < 100 then return nil, "empty response" end

    if body:sub(1, 1) == "{" then
        local okJ, j = pcall(function() return HttpService:JSONDecode(body) end)
        if okJ and j and j.url then
            local ok2, r2 = pcall(req, { Method = "GET", Url = j.url, Options = { Binary = true } })
            if ok2 and r2 and r2.Body then body = r2.Body end
        else
            return nil, "converter error"
        end
    end

    pcall(writefile, path, body)
    if not isfile(path) then return nil, "write failed" end
    return { audioUrl = getcustom(path), title = "YouTube " .. videoId, cached = true }
end

--// ------------------------------------------------------------------
--// Загрузка трека по ссылке
--// ------------------------------------------------------------------
local function loadSource(url)
    if not url or url == "" then return nil, "empty url" end
    if url:find("soundcloud%.com") then
        return scResolve(url)
    elseif url:find("youtu") or url:match("^[%w%-_]+$") then
        local vid = ytGetId(url)
        if not vid then return nil, "bad youtube url" end
        return ytDownload(vid)
    end
    return scResolve(url)
end

--// ------------------------------------------------------------------
--// UI (красивый: градиенты, тени, скругления, тёмная тема)
--// ------------------------------------------------------------------
local function mk(class, props, parent)
    local o = Instance.new(class)
    for k, v in pairs(props) do o[k] = v end
    o.Parent = parent
    return o
end

local function tween(obj, props, t, style)
    local ti = TweenInfo.new(t or 0.25, style or Enum.EasingStyle.Quad, Enum.EasingDirection.Out)
    local tw = TweenService:Create(obj, ti, props)
    tw:Play()
    return tw
end

local function round(obj, r)
    local c = Instance.new("UICorner")
    c.CornerRadius = UDim.new(0, r or 10)
    c.Parent = obj
end

local function stroke(obj, col, th)
    local s = Instance.new("UIStroke")
    s.Color = col or Color3.fromRGB(90, 90, 110)
    s.Thickness = th or 1
    s.Parent = obj
    return s
end

local gui

local COLORS = {
    bg        = Color3.fromRGB(18, 18, 24),
    panel     = Color3.fromRGB(26, 26, 35),
    card      = Color3.fromRGB(34, 34, 46),
    accent    = Color3.fromRGB(124, 92, 255),
    accent2   = Color3.fromRGB(255, 92, 160),
    accent3   = Color3.fromRGB(0, 229, 255),
    text      = Color3.fromRGB(255, 255, 255),
    dim       = Color3.fromRGB(160, 160, 180),
    stroke    = Color3.fromRGB(70, 70, 95),
}

local function buildUI()
    if gui and gui.Parent then gui:Destroy() end

    gui = mk("ScreenGui", {
        Name = "VD_MusicPlayer", ResetOnSpawn = false,
        IgnoreGuiInset = true, ZIndexBehavior = Enum.ZIndexBehavior.Sibling,
        Parent = LocalPlayer:WaitForChild("PlayerGui"),
    })

    -- Основной контейнер
    local main = mk("Frame", {
        AnchorPoint = Vector2.new(0.5, 0.5),
        Position = UDim2.new(0.5, 0, 0.5, 0),
        Size = UDim2.new(0, 520, 0, 600),
        BackgroundColor3 = COLORS.bg,
        BorderSizePixel = 0, Parent = gui,
    })
    round(main, 16)
    stroke(main, COLORS.stroke, 1)
    mk("UIListLayout", {
        Padding = UDim.new(0, 8),
        SortOrder = Enum.SortOrder.LayoutOrder,
        HorizontalAlignment = Enum.HorizontalAlignment.Center,
    }, main)

    -- Градиентная шапка
    local header = mk("Frame", {
        Size = UDim2.new(1, -16, 0, 54), LayoutOrder = 1,
        BackgroundColor3 = COLORS.accent, BorderSizePixel = 0, Parent = main,
    })
    round(header, 12)
    local grad = mk("UIGradient", {
        Color = ColorSequence.new({
            ColorSequenceKeypoint.new(0, COLORS.accent),
            ColorSequenceKeypoint.new(1, COLORS.accent2),
        }),
        Rotation = 45, Parent = header,
    })

    local title = mk("TextLabel", {
        Text = "🎵 Violence District — Music",
        TextSize = 17, Font = Enum.Font.GothamBold,
        TextColor3 = COLORS.text,
        BackgroundTransparency = 1, Size = UDim2.new(1, -50, 1, 0),
        TextXAlignment = Enum.TextXAlignment.Left, Parent = header,
    })
    local collapse = mk("TextButton", {
        Text = "—", TextSize = 18, Font = Enum.Font.GothamBold,
        TextColor3 = COLORS.text,
        BackgroundColor3 = Color3.fromRGB(255, 255, 255),
        BackgroundTransparency = 0.75,
        BorderSizePixel = 0, Size = UDim2.new(0, 32, 0, 32),
        Position = UDim2.new(1, -40, 0, 11), Parent = header,
    })
    round(collapse, 8)
    collapse.MouseButton1Click:Connect(function()
        main.Visible = not main.Visible
    end)

    -- Перетаскивание
    local drag, dragStart, startPos
    header.InputBegan:Connect(function(input)
        if input.UserInputType == Enum.UserInputType.MouseButton1 then
            drag, dragStart, startPos = true, input.Position, main.Position
        end
    end)
    header.InputEnded:Connect(function(input)
        if input.UserInputType == Enum.UserInputType.MouseButton1 then drag = false end
    end)
    mouse.Move:Connect(function()
        if not drag then return end
        local d = Vector2.new(mouse.X, mouse.Y) - Vector2.new(dragStart.X, dragStart.Y)
        main.Position = UDim2.new(startPos.X.Scale, startPos.X.Offset + d.X,
                                  startPos.Y.Scale, startPos.Y.Offset + d.Y)
    end)

    -- Поиск
    local searchWrap = mk("Frame", {
        Size = UDim2.new(1, -16, 0, 40), LayoutOrder = 2,
        BackgroundTransparency = 1, Parent = main,
    })
    local searchBox = mk("TextBox", {
        PlaceholderText = "🔍  Поиск трека на SoundCloud…",
        Text = "", TextSize = 14, Font = Enum.Font.Gotham,
        TextColor3 = COLORS.text,
        PlaceholderColor3 = COLORS.dim,
        BackgroundColor3 = COLORS.card, BorderSizePixel = 0,
        Size = UDim2.new(1, -70, 1, 0), Parent = searchBox, ClearTextOnFocus = false,
    })
    searchBox.Parent = searchWrap
    round(searchBox, 10)
    stroke(searchBox, COLORS.stroke, 1)
    local searchBtn = mk("TextButton", {
        Text = "Искать", TextSize = 13, Font = Enum.Font.GothamBold,
        TextColor3 = COLORS.text, BackgroundColor3 = COLORS.accent3,
        BorderSizePixel = 0, Size = UDim2.new(0, 60, 1, 0),
        Position = UDim2.new(1, -60, 0, 0), Parent = searchWrap,
    })
    round(searchBtn, 10)

    -- Результаты поиска
    local results = mk("ScrollingFrame", {
        Name = "Results",
        Size = UDim2.new(1, -16, 0, 120), Position = UDim2.new(0, 8, 0, 48),
        BackgroundColor3 = COLORS.panel, BorderSizePixel = 0,
        Visible = false,
        CanvasSize = UDim2.new(0, 0, 0, 0), AutomaticCanvasSize = Enum.AutomaticSize.Y,
        ScrollBarThickness = 5, Parent = main,
    })
    round(results, 10)
    mk("UIListLayout", {
        Padding = UDim.new(0, 4),
        SortOrder = Enum.SortOrder.LayoutOrder,
        HorizontalAlignment = Enum.HorizontalAlignment.Center,
        VerticalAlignment = Enum.VerticalAlignment.Top,
    }, results)

    -- Добавить ссылку
    local inputWrap = mk("Frame", {
        Size = UDim2.new(1, -16, 0, 40), LayoutOrder = 3,
        BackgroundTransparency = 1, Position = UDim2.new(0, 8, 0, 176), Parent = main,
    })
    inputWrap.Position = UDim2.new(0, 8, 0, 0)
    local urlBox = mk("TextBox", {
        PlaceholderText = "🔗  Вставь ссылку SoundCloud или YouTube…",
        Text = "", TextSize = 13, Font = Enum.Font.Gotham,
        TextColor3 = COLORS.text,
        PlaceholderColor3 = COLORS.dim,
        BackgroundColor3 = COLORS.card, BorderSizePixel = 0,
        Size = UDim2.new(1, -70, 1, 0), Parent = inputWrap, ClearTextOnFocus = false,
    })
    round(urlBox, 10)
    stroke(urlBox, COLORS.stroke, 1)
    local goBtn = mk("TextButton", {
        Text = "Добавить", TextSize = 13, Font = Enum.Font.GothamBold,
        TextColor3 = COLORS.text, BackgroundColor3 = COLORS.accent,
        BorderSizePixel = 0, Size = UDim2.new(0, 60, 1, 0),
        Position = UDim2.new(1, -60, 0, 0), Parent = inputWrap,
    })
    round(goBtn, 10)

    -- Сейчас играет
    local nowPlaying = mk("TextLabel", {
        Text = "—", TextSize = 17, Font = Enum.Font.GothamBold,
        TextColor3 = COLORS.text,
        BackgroundTransparency = 1,
        Size = UDim2.new(1, -16, 0, 36), LayoutOrder = 4,
        TextTruncate = Enum.TextTruncate.AtEnd, Parent = main,
    })
    local statusLabel = mk("TextLabel", {
        Text = "", TextSize = 12, Font = Enum.Font.Gotham,
        TextColor3 = COLORS.dim,
        BackgroundTransparency = 1,
        Size = UDim2.new(1, -16, 0, 16), LayoutOrder = 5,
        TextTruncate = Enum.TextTruncate.AtEnd, Parent = main,
    })

    -- Прогресс
    local progWrap = mk("Frame", {
        Size = UDim2.new(1, -16, 0, 18), LayoutOrder = 6,
        BackgroundTransparency = 1, Parent = main,
    })
    local bar = mk("Frame", {
        Name = "Bar", AnchorPoint = Vector2.new(0, 0.5),
        Position = UDim2.new(0, 0, 0.5, 0), Size = UDim2.new(1, 0, 0, 8),
        BackgroundColor3 = COLORS.card, BorderSizePixel = 0, Parent = progWrap,
    })
    round(bar, 10)
    local fill = mk("Frame", {
        Name = "Fill", Size = UDim2.new(0, 0, 1, 0),
        BackgroundColor3 = COLORS.accent, BorderSizePixel = 0, Parent = bar,
    })
    round(fill, 10)
    local time = mk("TextLabel", {
        Text = "0:00 / 0:00", TextSize = 12, Font = Enum.Font.Gotham,
        TextColor3 = COLORS.dim,
        BackgroundTransparency = 1,
        Size = UDim2.new(1, 0, 0, 14), Position = UDim2.new(0, 0, 0, 10), Parent = progWrap,
    })

    -- Кнопки управления
    local controls = mk("Frame", {
        Size = UDim2.new(1, -16, 0, 54), LayoutOrder = 7,
        BackgroundTransparency = 1, Parent = main,
    })
    mk("UIListLayout", {
        Padding = UDim.new(0, 10),
        FillDirection = Enum.FillDirection.Horizontal,
        HorizontalAlignment = Enum.HorizontalAlignment.Center,
        VerticalAlignment = Enum.VerticalAlignment.Center,
    }, controls)

    local function ctrl(text, w, col)
        local b = mk("TextButton", {
            Text = text, TextSize = 18, Font = Enum.Font.GothamBold,
            TextColor3 = COLORS.text,
            BackgroundColor3 = col or COLORS.card, BorderSizePixel = 0,
            Size = UDim2.new(0, w, 0, 44), Parent = controls,
        })
        round(b, 12)
        return b
    end
    local prev = ctrl("◀◀", 56)
    local play = ctrl("▶", 64, COLORS.accent)
    local nextB = ctrl("▶▶", 56)

    -- Громкость
    local volWrap = mk("Frame", {
        Size = UDim2.new(1, -16, 0, 40), LayoutOrder = 8,
        BackgroundTransparency = 1, Parent = main,
    })
    local volBar = mk("Frame", {
        Name = "VolBar", AnchorPoint = Vector2.new(0, 0.5),
        Position = UDim2.new(0, 0, 0.5, 0), Size = UDim2.new(1, -70, 0, 8),
        BackgroundColor3 = COLORS.card, BorderSizePixel = 0, Parent = volWrap,
    })
    round(volBar, 10)
    local volFill = mk("Frame", {
        Name = "Fill", Size = UDim2.new(CONFIG.DefaultVolume, 0, 1, 0),
        BackgroundColor3 = COLORS.accent3, BorderSizePixel = 0, Parent = volBar,
    })
    round(volFill, 10)
    local volLabel = mk("TextButton", {
        Text = tostring(math.floor(CONFIG.DefaultVolume * 100)) .. "%",
        TextSize = 14, Font = Enum.Font.GothamBold,
        TextColor3 = COLORS.text, BackgroundColor3 = COLORS.accent2,
        BorderSizePixel = 0, Size = UDim2.new(0, 60, 0, 32),
        Position = UDim2.new(1, -60, 0, 4), Parent = volWrap,
    })
    round(volLabel, 8)

    -- Плейлист
    local scroll = mk("ScrollingFrame", {
        Name = "Playlist",
        Size = UDim2.new(1, -16, 1, -330), Position = UDim2.new(0, 8, 0, 300),
        BackgroundColor3 = COLORS.panel, BorderSizePixel = 0,
        CanvasSize = UDim2.new(0, 0, 0, 0), AutomaticCanvasSize = Enum.AutomaticSize.Y,
        ScrollBarThickness = 5, Parent = main,
    })
    round(scroll, 10)
    mk("UIListLayout", {
        Padding = UDim.new(0, 4),
        SortOrder = Enum.SortOrder.LayoutOrder,
        HorizontalAlignment = Enum.HorizontalAlignment.Center,
    }, scroll)

    return {
        main = main, nowPlaying = nowPlaying, statusLabel = statusLabel,
        bar = bar, fill = fill, time = time,
        play = play, prev = prev, nextB = nextB,
        volBar = volBar, volFill = volFill, volLabel = volLabel,
        scroll = scroll, urlBox = urlBox, goBtn = goBtn,
        searchBox = searchBox, searchBtn = searchBtn, results = results,
        inputWrap = inputWrap,
    }
end

--// ------------------------------------------------------------------
--// Плеер
--// ------------------------------------------------------------------
local ui
local snd
local playlist = {}
local idx = 1
local loading = false
local resolvedCache = {}

local function setStatus(t) if ui and ui.statusLabel then ui.statusLabel.Text = t or "" end end

local function playIndex(i, force)
    if loading then return end
    if i < 1 or i > #playlist then return end
    idx = i
    local entry = playlist[i]
    if ui and ui.nowPlaying then
        ui.nowPlaying.Text = "⏳ " .. (entry.title or entry.url or "")
    end
    setStatus("Загрузка…")

    loading = true
    task.spawn(function()
        local resolved = resolvedCache[entry.url]
        if not resolved or force then
            local r, err = loadSource(entry.url)
            if r then
                resolvedCache[entry.url] = r
                resolved = r
            else
                setStatus("Ошибка: " .. tostring(err))
                loading = false
                return
            end
        end
        snd.SoundId = resolved.audioUrl
        snd.TimePosition = 0
        snd:Play()
        if ui and ui.nowPlaying then
            ui.nowPlaying.Text = "🎵 " .. (resolved.title or entry.url)
        end
        setStatus(resolved.artist or "")
        if ui and ui.play then ui.play.Text = "⏸" end
        loading = false
    end)
end

local function nextTrack() playIndex(idx % #playlist + 1) end
local function prevTrack() playIndex((idx - 2) % #playlist + 1) end

local function buildPlaylistUI()
    if not ui or not ui.scroll then return end
    for _, c in ipairs(ui.scroll:GetChildren()) do
        if c:IsA("TextButton") then c:Destroy() end
    end
    for n, entry in ipairs(playlist) do
        local row = mk("TextButton", {
            Text = string.format("%d.  %s", n, entry.title or entry.url),
            TextSize = 13, Font = Enum.Font.Gotham,
            TextColor3 = COLORS.text,
            BackgroundColor3 = COLORS.card, BorderSizePixel = 0,
            Size = UDim2.new(1, -8, 0, 36),
            LayoutOrder = n,
            TextTruncate = Enum.TextTruncate.AtEnd,
            TextXAlignment = Enum.TextXAlignment.Left,
            Parent = ui.scroll,
        })
        round(row, 8)
        local pad = Instance.new("UIPadding")
        pad.PaddingLeft = UDim.new(0, 8)
        pad.Parent = row
        row.MouseButton1Click:Connect(function() playIndex(n) end)
    end
end

--// ------------------------------------------------------------------
--// Поиск (заполняем results)
--// ------------------------------------------------------------------
local function renderSearchResults(list)
    if not ui or not ui.results then return end
    local r = ui.results
    for _, c in ipairs(r:GetChildren()) do
        if c:IsA("TextButton") then c:Destroy() end
    end
    r.Visible = true

    if not list or #list == 0 then
        local none = mk("TextLabel", {
            Text = "Ничего не найдено", TextSize = 13, Font = Enum.Font.Gotham,
            TextColor3 = COLORS.dim, BackgroundTransparency = 1,
            Size = UDim2.new(1, -16, 0, 30), Parent = r,
        })
        return
    end

    for i, item in ipairs(list) do
        local row = mk("TextButton", {
            Text = string.format("%s  —  %s", item.title, item.artist),
            TextSize = 13, Font = Enum.Font.Gotham,
            TextColor3 = COLORS.text,
            BackgroundColor3 = COLORS.card, BorderSizePixel = 0,
            Size = UDim2.new(1, -8, 0, 36),
            LayoutOrder = i,
            TextTruncate = Enum.TextTruncate.AtEnd,
            TextXAlignment = Enum.TextXAlignment.Left,
            Parent = r,
        })
        round(row, 8)
        local pad = Instance.new("UIPadding")
        pad.PaddingLeft = UDim.new(0, 8)
        pad.Parent = row
        row.MouseButton1Click:Connect(function()
            -- добавить в плейлист и сразу играть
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

--// ------------------------------------------------------------------
--// Инициализация
--// ------------------------------------------------------------------
local function init()
    snd = Instance.new("Sound")
    snd.Name = "VD_SideMusic"
    snd.Parent = SoundService
    snd.Volume = CONFIG.DefaultVolume
    snd.Ended:Connect(function()
        if snd.SoundId ~= "" then nextTrack() end
    end)

    ui = buildUI()
    playlist = CONFIG.Tracks
    buildPlaylistUI()

    -- play/pause
    ui.play.MouseButton1Click:Connect(function()
        if snd.Playing then
            snd:Pause()
            ui.play.Text = "▶"
        else
            snd:Play()
            ui.play.Text = "⏸"
        end
    end)
    ui.nextB.MouseButton1Click:Connect(nextTrack)
    ui.prev.MouseButton1Click:Connect(prevTrack)

    -- поиск
    ui.searchBtn.MouseButton1Click:Connect(doSearch)
    ui.searchBox.FocusLost:Connect(function(enter)
        if enter then doSearch() end
    end)

    -- добавить ссылку
    ui.goBtn.MouseButton1Click:Connect(function()
        local url = ui.urlBox.Text
        if url and url ~= "" then
            table.insert(playlist, { url = url })
            buildPlaylistUI()
            playIndex(#playlist)
            ui.urlBox.Text = ""
        end
    end)

    -- перемотка
    ui.bar.MouseButton1Down:Connect(function()
        if snd.TimeLength <= 0 then return end
        local abs, size = ui.bar.AbsolutePosition, ui.bar.AbsoluteSize.X
        local p = math.clamp((mouse.X - abs.X) / size, 0, 1)
        snd.TimePosition = p * snd.TimeLength
    end)

    -- громкость
    ui.volBar.MouseButton1Down:Connect(function()
        local abs, size = ui.volBar.AbsolutePosition, ui.volBar.AbsoluteSize.X
        local v = math.clamp((mouse.X - abs.X) / size, 0, 1)
        snd.Volume = v
        ui.volFill.Size = UDim2.new(v, 0, 1, 0)
        ui.volLabel.Text = tostring(math.floor(v * 100)) .. "%"
    end)

    -- прогресс
    RunService.RenderStepped:Connect(function()
        if not ui or not snd then return end
        local dur = snd.TimeLength or 0
        local pos = snd.TimePosition or 0
        local p = (dur > 0) and (pos / dur) or 0
        ui.fill.Size = UDim2.new(p, 0, 1, 0)
        ui.time.Text = string.format("%d:%02d / %d:%02d",
            math.floor(pos / 60), math.floor(pos % 60),
            math.floor(dur / 60), math.floor(dur % 60))
    end)

    -- первый трек
    task.delay(1, function() playIndex(1) end)
end

init()