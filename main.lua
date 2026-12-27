--[[
    Violence District — Side Music Player (SoundCloud / YouTube)
    ============================================================
    GitHub : https://github.com/binarik0918/violencedistrictscriptmusic
    Author : binarik0918
    URL    : https://raw.githubusercontent.com/binarik0918/violencedistrictscriptmusic/main/main.lua

    Плеер ИГРАЕТ треки из сторонних сервисов прямо в игре:
      • SoundCloud — прямой поток (progressive mp3/aac) через публичный
                     api-v2 + динамический client_id; при 401 id обновляется.
                     ПОИСК треков с обложками прямо в UI.
      • YouTube    — качается через публичный конвертер (parvus.fun)
                     в локальный mp3 и играет через getcustomasset.

    Особенности:
      • Обложки треков в поиске и плейлисте (через ImageLabel, LoadImage).
      • Вкладка «Настройки» внутри плеера (громкость, качество, авто-переход и т.д.).
      • Мобильный интерфейс: авто-масштабирование, крупные тач-кнопки.
      • Splash-анимация при запуске.
      • Работает в Delta, Synapse X, Krnl, Fluxus, Solara, Xeno и др.

    Зависимости:
      • filesystem API (writefile / readfile / isfile / getcustomasset) —
        если нет, YouTube-треки не проиграть, SoundCloud играет всегда.
      • request (или syn.request / http_request)

    Управление:
      ▶/⏸ play-pause, ▶▶/◀◀ — треки, клик по полосе — перемотка,
      клик по громкости — громкость. Заголовок перетаскивается, «—» сворачивает.
]]

local Players          = game:GetService("Players")
local SoundService     = game:GetService("SoundService")
local RunService       = game:GetService("RunService")
local TweenService     = game:GetService("TweenService")
local HttpService      = game:GetService("HttpService")
local UserInputService = game:GetService("UserInputService")

local LocalPlayer = Players.LocalPlayer or Players.PlayerAdded:Wait()
local mouse       = LocalPlayer:GetMouse()

--// ---------------------------------------------------------------------
--// Утилиты executor'ов (безопасно, без падений на nil)
--// ---------------------------------------------------------------------
local writefile  = writefile
local readfile   = readfile
local isfile     = isfile
local makefolder = makefolder
local isfolder   = isfolder
local getcustom  = getcustomasset or getsynasset
local req        = request or (syn and syn.request) or http_request

local function safeWrite(path, data)
    if not writefile then return false end
    local ok = pcall(writefile, path, data)
    return ok
end
local function safeIsFile(path)
    if not isfile then return false end
    local ok, res = pcall(isfile, path)
    return ok and res or false
end
local function safeIsFolder(path)
    if not isfolder then return false end
    local ok, res = pcall(isfolder, path)
    return ok and res or false
end
local function safeMakeFolder(path)
    if not makefolder then return end
    pcall(makefolder, path)
end
local function safeGetCustom(path)
    if not getcustom then return nil end
    local ok, res = pcall(getcustom, path)
    if ok then return res end
    return nil
end
local function safeRequest(args)
    if not req then return nil, "no request function" end
    local ok, res = pcall(req, args)
    if ok then return res end
    return nil, tostring(res)
end

if makefolder and isfolder and not safeIsFolder("audios") then
    safeMakeFolder("audios")
end

--// ---------------------------------------------------------------------
--// Палитра
--// ---------------------------------------------------------------------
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
    DefaultVolume   = 0.6,
    SearchLimit     = 12,
    AutoNext        = true,     -- автопереход на следующий трек
    Shuffle         = false,    -- перемешать
    Repeat          = false,    -- повторять один трек
    SplashEnabled   = true,     -- splash-анимация
    ShowArtwork     = true,     -- показывать обложки в поиске/плейлисте
    SearchArtwork   = true,     -- грузить обложки в результатах поиска
    tracks = {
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

    local res = safeRequest({Method="GET", Url="https://soundcloud.com/"})
    if not res or not res.Body then return nil end
    local page = res.Body

    local assets = {}
    for a in page:gmatch("https://a%-v2%.sndcdn%.com/assets/[^\"']+%.js") do
        assets[#assets+1] = a
    end
    if #assets == 0 then
        for a in page:gmatch("/assets/[^\"']+%.js") do
            assets[#assets+1] = "https://a-v2.sndcdn.com" .. a
        end
    end

    for _, url in ipairs(assets) do
        local r2 = safeRequest({Method="GET", Url=url})
        if r2 and r2.Body then
            local id = r2.Body:match('client_id%s*:%s*"([%w]+)"')
                or r2.Body:match('clientId%s*=%s*"([%w]+)"')
            if id then SC.clientId = id; return id end
        end
    end
    return nil
end

local function scReq(url)
    local id = scGetClientId()
    if not id then return nil, "no client_id" end
    local full = url .. (url:find("?") and "&" or "?") .. "client_id=" .. id

    local res, err = safeRequest({Method="GET", Url=full})
    if not res then return nil, err or "request failed" end

    if res.StatusCode == 401 then
        SC.clientId = nil
        local nid = scGetClientId()
        if nid and nid ~= id then
            local f2 = url .. (url:find("?") and "&" or "?") .. "client_id=" .. nid
            local r2 = safeRequest({Method="GET", Url=f2})
            if r2 and r2.StatusCode == 200 then return r2.Body end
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

-- поиск + обложки
local function scSearch(query)
    local url = "https://api-v2.soundcloud.com/search/tracks?q="
        .. HttpService:UrlEncode(query)
        .. "&limit=" .. tostring(CONFIG.SearchLimit)
        .. "&linked_partitioning=1"
    local data, err = scJson(url)
    if not data then return nil, err end

    local out = {}
    for _, it in ipairs(data.collection or {}) do
        if it.permalink_url then
            -- artwork_url может быть null; mipmap-версии крупнее (replace -large -> -t500x500)
            local art = it.artwork_url
            if art then
                art = art:gsub("%-large%.", "-t500x500.")
                art = art:gsub("%-t120x120%.", "-t500x500.")
            end
            out[#out+1] = {
                url    = it.permalink_url,
                title  = it.title or "",
                artist = (it.user and it.user.username) or "",
                art    = art,
                dur    = (it.duration or 0) / 1000,
            }
        end
    end
    return out
end

local function scResolve(trackUrl)
    local data, err = scJson("https://api-v2.soundcloud.com/resolve?url="
        .. HttpService:UrlEncode(trackUrl))
    if not data then return nil, err end

    local art = data.artwork_url
    if art then
        art = art:gsub("%-large%.", "-t500x500.")
        art = art:gsub("%-t120x120%.", "-t500x500.")
    end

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
        art      = art,
        duration = (data.duration or 0) / 1000,
    }
end

--// ---------------------------------------------------------------------
--// YouTube (через parvus.fun)
--// ---------------------------------------------------------------------
local function ytGetId(url)
    if url:match("^[%w%-_]+$") then return url end
    return url:match("[?&]v=([%w%-_]+)")
        or url:match("youtu%.be/([%w%-_]+)")
        or url:match("youtube%.com/shorts/([%w%-_]+)")
end

local function ytDownload(videoId)
    local path = "audios/" .. videoId .. ".mp3"
    if safeIsFile(path) then
        local asset = safeGetCustom(path)
        if asset then
            return { audioUrl = asset, title = "YouTube " .. videoId,
                     art = "https://img.youtube.com/vi/"..videoId.."/hqdefault.jpg" }
        end
    end

    local res = safeRequest({Method="POST", Url="https://parvus.fun/yt/audio?videoId="..videoId})
    if not res or res.StatusCode == 404 then return nil, "youtube converter unavailable" end

    local body = res.Body
    if not body or #body < 100 then return nil, "empty response" end

    if body:sub(1,1) == "{" then
        local okJ, j = pcall(function() return HttpService:JSONDecode(body) end)
        if okJ and j and j.url then
            local r2 = safeRequest({Method="GET", Url=j.url, Options={Binary=true}})
            if r2 and r2.Body then body = r2.Body else return nil, "download failed" end
        else return nil, "converter error" end
    end

    if writefile then
        safeWrite(path, body)
        local asset = safeGetCustom(path)
        if asset then
            return { audioUrl = asset, title = "YouTube " .. videoId,
                     art = "https://img.youtube.com/vi/"..videoId.."/hqdefault.jpg" }
        end
    end
    return nil, "no filesystem support"
end

local function loadSource(url)
    if not url or url == "" then return nil, "empty url" end
    if url:find("soundcloud%.com") then
        return scResolve(url)
    elseif url:find("youtu") or url:match("^[%w%-_]+$") then
        local v = ytGetId(url)
        if not v then return nil, "bad youtube url" end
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
    local c = Instance.new("UICorner")
    c.CornerRadius = UDim.new(0, r or 10)
    c.Parent = o
end

local function stroke(o, col, th)
    local s = Instance.new("UIStroke")
    s.Color = col or C.stroke
    s.Thickness = th or 1
    s.Parent = o
    return s
end

local function pad(o, l, t, r, b)
    local p = Instance.new("UIPadding")
    p.PaddingLeft   = UDim.new(0, l or 8)
    p.PaddingTop    = UDim.new(0, t or 6)
    p.PaddingRight  = UDim.new(0, r or 8)
    p.PaddingBottom = UDim.new(0, b or 6)
    p.Parent = o
    return p
end

local function tween(obj, t, props, style)
    local ti = TweenInfo.new(t or 0.3, style or Enum.EasingStyle.Quad, Enum.EasingDirection.Out)
    local tw = TweenService:Create(obj, ti, props)
    tw:Play()
    return tw
end

-- Безопасная загрузка картинки (если executor умеет LoadImage — грузим с CDN)
local function loadImage(img, url)
    if not url or url == "" then return end
    if img.LoadImage then
        local ok = pcall(function() img:LoadImage(url) end)
        if ok then return end
    end
    -- Fallback: оставляем цветовую заглушку
    img.BackgroundColor3 = C.card
end

local function toggleBtn(text, initial)
    -- возвращает фрейм-переключатель
    return { text = text, value = initial }
end

local gui
local isMobile = UserInputService.TouchEnabled and not UserInputService.KeyboardEnabled

--// ---------------------------------------------------------------------
--// Splash-анимация
--// ---------------------------------------------------------------------
local function showLoading(onDone)
    local cover = mk("Frame", {
        Name = "Splash", Size = UDim2.new(1, 0, 1, 0),
        BackgroundColor3 = C.bg, BackgroundTransparency = 0,
        BorderSizePixel = 0, ZIndex = 99, Parent = gui,
    })

    local title = mk("TextLabel", {
        Text = "Violence District", TextSize = 40, Font = Enum.Font.GothamBold,
        TextColor3 = C.text, BackgroundTransparency = 1,
        AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.new(0.5, 0, 0.40, 0),
        ZIndex = 99, Parent = cover,
    })
    mk("UIGradient", {
        Color = ColorSequence.new({
            ColorSequenceKeypoint.new(0, C.accent),
            ColorSequenceKeypoint.new(1, C.accent2),
        }),
        Rotation = 45, Parent = title,
    })

    local sub = mk("TextLabel", {
        Text = "Music Player  •  binarik0918", TextSize = 14, Font = Enum.Font.Gotham,
        TextColor3 = C.dim, BackgroundTransparency = 1,
        AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.new(0.5, 0, 0.47, 0),
        ZIndex = 99, Parent = cover,
    })

    local track = mk("Frame", {
        AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.new(0.5, 0, 0.56, 0),
        Size = UDim2.new(0, 260, 0, 6),
        BackgroundColor3 = C.card, BackgroundTransparency = 1,
        BorderSizePixel = 0, ZIndex = 99, Parent = cover,
    })
    round(track, 10)

    local fill = mk("Frame", {
        Size = UDim2.new(0, 0, 1, 0),
        BackgroundColor3 = C.accent, BackgroundTransparency = 1,
        BorderSizePixel = 0, ZIndex = 99, Parent = track,
    })
    round(fill, 10)
    mk("UIGradient", {
        Color = ColorSequence.new({
            ColorSequenceKeypoint.new(0, C.accent),
            ColorSequenceKeypoint.new(1, C.accent2),
        }), Parent = fill,
    })

    local status = mk("TextLabel", {
        Text = "Загрузка…", TextSize = 12, Font = Enum.Font.Gotham,
        TextColor3 = C.dim, BackgroundTransparency = 1,
        AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.new(0.5, 0, 0.61, 0),
        ZIndex = 99, Parent = cover,
    })

    -- появление
    tween(title, 0.5, {TextTransparency = 0})
    task.delay(0.2, function() tween(sub, 0.5, {TextTransparency = 0}) end)
    task.delay(0.4, function()
        tween(track, 0.5, {BackgroundTransparency = 0})
        tween(fill, 0.5, {BackgroundTransparency = 0})
    end)
    task.delay(0.6, function() tween(status, 0.5, {TextTransparency = 0}) end)

    -- прогресс
    task.delay(0.8, function()
        tween(fill, 1.6, {Size = UDim2.new(1, 0, 1, 0)})
        task.spawn(function()
            while fill.Parent do
                tween(fill, 0.5, {BackgroundColor3 = C.accent2}); task.wait(0.5)
                tween(fill, 0.5, {BackgroundColor3 = C.accent});  task.wait(0.5)
            end
        end)
    end)

    task.delay(0.5,  function() status.Text = "Инициализация SoundCloud…" end)
    task.delay(1.2,  function() status.Text = "Загрузка плейлиста…" end)
    task.delay(2.0,  function() status.Text = "Готово!" end)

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
--// Плеер (логика)
--// ---------------------------------------------------------------------
local ui = {}
local snd
local playlist = {}
local idx = 1
local loading = false
local resolvedCache = {}
local lastTracks = {}   -- история

local function setStatus(t)
    if ui.statusLabel then ui.statusLabel.Text = t or "" end
end

local function playIndex(i, force)
    if loading then return end
    if i < 1 or i > #playlist then return end
    idx = i
    local entry = playlist[i]

    if ui.nowPlaying then
        ui.nowNow.Text = "⏳ " .. (entry.title or entry.url or "")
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
                if ui.nowPlaying then ui.nowPlaying.Text = "— " end
                loading = false
                -- авто-переход к следующему при ошибке
                if CONFIG.AutoNext then task.delay(1.5, function() nextTrack() end) end
                return
            end
        end

        snd.SoundId = resolved.audioUrl
        snd.TimePosition = 0
        snd:Play()

        if ui.nowPlaying then
            ui.nowPlaying.Text = "🎵 " .. (resolved.title or entry.url)
        end
        setStatus((resolved.artist or "") .. (resolved.duration and string.format("  •  %d:%02d", math.floor(resolved.duration/60), math.floor(resolved.duration%60)) or ""))

        -- обложка большого плеера
        if ui.artBig and resolved.art then
            loadImage(ui.artBig, resolved.art)
        end

        if ui.play then ui.play.Text = "⏸" end
        loading = false
    end)
end

function nextTrack()
    if CONFIG.Repeat then
        playIndex(idx, true)
        return
    end
    if CONFIG.Shuffle and #playlist > 1 then
        local n
        repeat n = math.random(#playlist) until n ~= idx
        playIndex(n)
        return
    end
    playIndex(idx % #playlist + 1)
end

function prevTrack()
    playIndex((idx - 2) % #playlist + 1)
end

--// ---------------------------------------------------------------------
--// Построение UI
--// ---------------------------------------------------------------------
local function buildUI()
    if gui and gui.Parent then gui:Destroy() end

    gui = mk("ScreenGui", {
        Name = "VD_MusicPlayer", ResetOnSpawn = false,
        IgnoreGuiInset = true, ZIndexBehavior = Enum.ZIndexBehavior.Sibling,
        Parent = LocalPlayer:WaitForChild("PlayerGui"),
    })

    local scale = isMobile and 1.15 or 1.0

    local main = mk("Frame", {
        AnchorPoint = Vector2.new(0.5, 0.5),
        Position = UDim2.new(0.5, 0, 0.5, 0),
        Size = UDim2.new(0, math.floor(540*scale), 0, math.floor(640*scale)),
        BackgroundColor3 = C.bg, BorderSizePixel = 0, Parent = gui,
    })
    round(main, 16)
    stroke(main, C.stroke, 1)

    -- сворачивание в "пилюлю"
    main.Visible = true

    --=== ШАПКА ===-----------------------------------------------------
    local header = mk("Frame", {
        Size = UDim2.new(1, -16, 0, math.floor(54*scale)),
        Position = UDim2.new(0, 8, 0, 8),
        BackgroundColor3 = C.accent, BorderSizePixel = 0, Parent = main,
    })
    round(header, 12)
    mk("UIGradient", {
        Color = ColorSequence.new({
            ColorSequenceKeypoint.new(0, C.accent),
            ColorSequenceKeypoint.new(1, C.accent2),
        }), Rotation = 45, Parent = header,
    })

    mk("TextLabel", {
        Text = "🎵 Violence District", TextSize = math.floor(17*scale),
        Font = Enum.Font.GothamBold, TextColor3 = C.text,
        BackgroundTransparency = 1, Size = UDim2.new(1, -100, 1, 0),
        TextXAlignment = Enum.TextXAlignment.Left, Parent = header,
    })

    -- Кнопки в шапке: поиск | настройки | свернуть
    local function hdrBtn(txt, xOff, col)
        local b = mk("TextButton", {
            Text = txt, TextSize = math.floor(14*scale), Font = Enum.Font.GothamBold,
            TextColor3 = C.text, BackgroundColor3 = Color3.fromRGB(255,255,255),
            BackgroundTransparency = 0.75, BorderSizePixel = 0,
            Size = UDim2.new(0, 32, 0, 32), Position = UDim2.new(1, xOff, 0, 11),
            Parent = header,
        })
        round(b, 8)
        return b
    end
    local btnSearch = hdrBtn("🔍", -110)
    local btnSettings = hdrBtn("⚙", -74)
    local btnCollapse = hdrBtn("—", -38)

    btnCollapse.MouseButton1Click:Connect(function()
        main.Visible = not main.Visible
    end)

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

    --=== КОНТЕНТ (вкладки) ===----------------------------------------
    -- Страницы: Player, Search, Settings
    local content = mk("Frame", {
        Size = UDim2.new(1, -16, 1, -80), Position = UDim2.new(0, 8, 0, 70),
        BackgroundTransparency = 1, BorderSizePixel = 0, Parent = main,
    })

    local function page(name)
        local p = mk("Frame", {
            Name = name, Size = UDim2.new(1, 0, 1, 0),
            BackgroundTransparency = 1, BorderSizePixel = 0,
            Visible = false, Parent = content,
        })
        return p
    end

    local pPlayer  = page("Player")
    local pSearch  = page("Search")
    local pSettings = page("Settings")

    local function showPage(p)
        for _, x in ipairs({pPlayer, pSearch, pSettings}) do
            x.Visible = (x == p)
        end
    end

    --=== СТРАНИЦА: ПЛЕЕР ===------------------------------------------
    -- Обложка большая
    local artBig = mk("ImageLabel", {
        Name = "ArtBig", Image = "", BackgroundColor3 = C.card,
        BorderSizePixel = 0, ScaleType = Enum.ScaleType.Crop,
        Size = UDim2.new(0, math.floor(160*scale), 0, math.floor(160*scale)),
        Position = UDim2.new(0.5, 0, 0, 0),
        AnchorPoint = Vector2.new(0.5, 0),
        Parent = pPlayer,
    })
    round(artBig, 14)
    stroke(artBig, C.stroke, 1)

    local nowPlaying = mk("TextLabel", {
        Text = "—", TextSize = math.floor(16*scale), Font = Enum.Font.GothamBold,
        TextColor3 = C.text, BackgroundTransparency = 1,
        Size = UDim2.new(1, -20, 0, 30),
        Position = UDim2.new(0, 10, 0, math.floor(170*scale)),
        TextTruncate = Enum.TextTruncate.AtEnd, Parent = pPlayer,
    })
    local statusLabel = mk("TextLabel", {
        Text = "", TextSize = math.floor(12*scale), Font = Enum.Font.Gotham,
        TextColor3 = C.dim, BackgroundTransparency = 1,
        Size = UDim2.new(1, -20, 0, 16),
        Position = UDim2.new(0, 10, 0, math.floor(200*scale)),
        TextTruncate = Enum.TextTruncate.AtEnd, Parent = pPlayer,
    })

    -- Прогресс
    local progY = math.floor(224*scale)
    local bar = mk("TextButton", {
        Name = "Bar", AutoButtonColor = false, Text = "",
        BackgroundColor3 = C.card, BorderSizePixel = 0,
        Size = UDim2.new(1, -20, 0, 8),
        Position = UDim2.new(0, 10, 0, progY), Parent = pPlayer,
    })
    round(bar, 10)
    local fill = mk("Frame", {
        Size = UDim2.new(0, 0, 1, 0),
        BackgroundColor3 = C.accent, BorderSizePixel = 0, Parent = bar,
    })
    round(fill, 10)
    mk("UIGradient", {
        Color = ColorSequence.new({
            ColorSequenceKeypoint.new(0, C.accent),
            ColorSequenceKeypoint.new(1, C.accent2),
        }), Parent = fill,
    })
    local time = mk("TextLabel", {
        Text = "0:00 / 0:00", TextSize = 11, Font = Enum.Font.Gotham,
        TextColor3 = C.dim, BackgroundTransparency = 1,
        Size = UDim2.new(1, -20, 0, 14),
        Position = UDim2.new(0, 10, 0, progY + 12), Parent = pPlayer,
    })

    -- Кнопки управления
    local ctrlY = progY + 34
    local controls = mk("Frame", {
        Size = UDim2.new(1, -20, 0, math.floor(54*scale)),
        Position = UDim2.new(0, 10, 0, ctrlY),
        BackgroundTransparency = 1, Parent = pPlayer,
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
            BorderSizePixel = 0,
            Size = UDim2.new(0, math.floor(w*scale), 0, math.floor(48*scale)),
            Parent = controls,
        })
        round(b, 12)
        return b
    end
    local prevBtn = ctrlBtn("◀◀", 56)
    local playBtn = ctrlBtn("▶", 64, C.accent)
    local nextBtn = ctrlBtn("▶▶", 56)

    -- Громкость
    local volY = ctrlY + math.floor(64*scale)
    local volBar = mk("TextButton", {
        Name = "VolBar", AutoButtonColor = false, Text = "",
        BackgroundColor3 = C.card, BorderSizePixel = 0,
        Size = UDim2.new(1, -90, 0, 8),
        Position = UDim2.new(0, 10, 0, volY), Parent = pPlayer,
    })
    round(volBar, 10)
    local volFill = mk("Frame", {
        Size = UDim2.new(CONFIG.DefaultVolume, 0, 1, 0),
        BackgroundColor3 = C.accent3, BorderSizePixel = 0, Parent = volBar,
    })
    round(volFill, 10)
    local volLabel = mk("TextLabel", {
        Text = tostring(math.floor(CONFIG.DefaultVolume*100)) .. "%",
        TextSize = math.floor(13*scale), Font = Enum.Font.GothamBold,
        TextColor3 = C.dim, BackgroundTransparency = 1,
        Size = UDim2.new(0, 70, 0, 20),
        Position = UDim2.new(1, -75, 0, -6), Parent = volBar,
    })

    -- Плейлист
    local scrollY = volY + math.floor(30*scale)
    local scroll = mk("ScrollingFrame", {
        Name = "Playlist",
        Size = UDim2.new(1, -16, 1, -scrollY - 10),
        Position = UDim2.new(0, 8, 0, scrollY),
        BackgroundColor3 = C.panel, BorderSizePixel = 0,
        CanvasSize = UDim2.new(0, 0, 0, 0),
        AutomaticCanvasSize = Enum.AutomaticSize.Y,
        ScrollBarThickness = 5, Parent = pPlayer,
    })
    round(scroll, 10)
    mk("UIListLayout", {
        Padding = UDim.new(0, 4),
        SortOrder = Enum.SortOrder.LayoutOrder,
        HorizontalAlignment = Enum.HorizontalAlignment.Center, Parent = scroll,
    })

    --=== СТРАНИЦА: ПОИСК ===------------------------------------------
    local searchBox = mk("TextBox", {
        PlaceholderText = "🔍  Поиск трека на SoundCloud…", Text = "",
        TextSize = math.floor(14*scale), Font = Enum.Font.Gotham,
        TextColor3 = C.text, PlaceholderColor3 = C.dim,
        BackgroundColor3 = C.card, BorderSizePixel = 0,
        Size = UDim2.new(1, -76, 0, math.floor(40*scale)),
        Position = UDim2.new(0, 0, 0, 0),
        ClearTextOnFocus = false, Parent = pSearch,
    })
    round(searchBox, 10)
    stroke(searchBox, C.stroke, 1)

    local searchBtn = mk("TextButton", {
        Text = "Искать", TextSize = math.floor(13*scale), Font = Enum.Font.GothamBold,
        TextColor3 = C.text, BackgroundColor3 = C.accent3,
        BorderSizePixel = 0,
        Size = UDim2.new(0, 66, 0, math.floor(40*scale)),
        Position = UDim2.new(1, -66, 0, 0), Parent = pSearch,
    })
    round(searchBtn, 10)

    -- Статус поиска
    local searchStatus = mk("TextLabel", {
        Text = "Введите запрос и нажмите «Искать»",
        TextSize = math.floor(12*scale), Font = Enum.Font.Gotham,
        TextColor3 = C.dim, BackgroundTransparency = 1,
        Size = UDim2.new(1, -10, 0, 18),
        Position = UDim2.new(0, 5, 0, math.floor(44*scale)),
        TextXAlignment = Enum.TextXAlignment.Left, Parent = pSearch,
    })

    -- Результаты с обложками
    local results = mk("ScrollingFrame", {
        Name = "Results",
        Size = UDim2.new(1, 0, 1, -math.floor(70*scale)),
        Position = UDim2.new(0, 0, 0, math.floor(66*scale)),
        BackgroundTransparency = 1, BorderSizePixel = 0,
        CanvasSize = UDim2.new(0, 0, 0, 0),
        AutomaticCanvasSize = Enum.AutomaticSize.Y,
        ScrollBarThickness = 5, Parent = pSearch,
    })
    mk("UIListLayout", {
        Padding = UDim.new(0, 6),
        SortOrder = Enum.SortOrder.LayoutOrder,
        HorizontalAlignment = Enum.HorizontalAlignment.Center, Parent = results,
    })

    --=== СТРАНИЦА: НАСТРОЙКИ ===--------------------------------------
    local settingsScroll = mk("ScrollingFrame", {
        Size = UDim2.new(1, 0, 1, 0), BackgroundTransparency = 1,
        BorderSizePixel = 0, CanvasSize = UDim2.new(0, 0, 0, 0),
        AutomaticCanvasSize = Enum.AutomaticSize.Y,
        ScrollBarThickness = 5, Parent = pSettings,
    })
    mk("UIListLayout", {
        Padding = UDim.new(0, 8),
        SortOrder = Enum.SortOrder.LayoutOrder,
        HorizontalAlignment = Enum.HorizontalAlignment.Center, Parent = settingsScroll,
    })

    local function sectionTitle(txt, order)
        mk("TextLabel", {
            Text = txt, TextSize = math.floor(14*scale), Font = Enum.Font.GothamBold,
            TextColor3 = C.accent3, BackgroundTransparency = 1,
            Size = UDim2.new(1, -10, 0, 26),
            TextXAlignment = Enum.TextXAlignment.Left, LayoutOrder = order,
            Parent = settingsScroll,
        })
    end

    local function settingRow(label, order, getVal, setVal)
        local row = mk("Frame", {
            Size = UDim2.new(1, -6, 0, math.floor(48*scale)),
            BackgroundColor3 = C.card, BorderSizePixel = 0,
            LayoutOrder = order, Parent = settingsScroll,
        })
        round(row, 10)
        mk("UIPadding", {PaddingLeft = UDim.new(0, 10)}, row)

        mk("TextLabel", {
            Text = label, TextSize = math.floor(13*scale), Font = Enum.Font.Gotham,
            TextColor3 = C.text, BackgroundTransparency = 1,
            Size = UDim2.new(1, -70, 1, 0), TextXAlignment = Enum.TextXAlignment.Left,
            Parent = row,
        })

        local valBtn = mk("TextButton", {
            Text = getVal() and "ВКЛ" or "ВЫКЛ",
            TextSize = math.floor(13*scale), Font = Enum.Font.GothamBold,
            TextColor3 = C.text,
            BackgroundColor3 = getVal() and C.accent or Color3.fromRGB(60,60,75),
            BorderSizePixel = 0,
            Size = UDim2.new(0, 60, 0, 30),
            Position = UDim2.new(1, -66, 0.5, -15), Parent = row,
        })
        round(valBtn, 8)

        valBtn.MouseButton1Click:Connect(function()
            local nv = not getVal()
            setVal(nv)
            valBtn.Text = nv and "ВКЛ" or "ВЫКЛ"
            valBtn.BackgroundColor3 = nv and C.accent or Color3.fromRGB(60,60,75)
        end)
        return row
    end

    local function sliderRow(label, order, minV, maxV, getVal, setVal, fmt)
        local row = mk("Frame", {
            Size = UDim2.new(1, -6, 0, math.floor(56*scale)),
            BackgroundColor3 = C.card, BorderSizePixel = 0,
            LayoutOrder = order, Parent = settingsScroll,
        })
        round(row, 10)
        mk("UIPadding", {PaddingLeft = UDim.new(0, 10)}, row)

        local lbl = mk("TextLabel", {
            Text = label, TextSize = math.floor(13*scale), Font = Enum.Font.Gotham,
            TextColor3 = C.text, BackgroundTransparency = 1,
            Size = UDim2.new(1, -20, 0, 20), TextXAlignment = Enum.TextXAlignment.Left,
            Position = UDim2.new(0, 0, 0, 4), Parent = row,
        })
        local valLbl = mk("TextLabel", {
            Text = fmt(getVal()), TextSize = math.floor(12*scale), Font = Enum.Font.GothamBold,
            TextColor3 = C.accent3, BackgroundTransparency = 1,
            Size = UDim2.new(0, 70, 0, 20), Position = UDim2.new(1, -80, 0, 4),
            TextXAlignment = Enum.TextXAlignment.Right, Parent = row,
        })

        local sBar = mk("TextButton", {
            AutoButtonColor = false, Text = "",
            BackgroundColor3 = Color3.fromRGB(55,55,72), BorderSizePixel = 0,
            Size = UDim2.new(1, -20, 0, 8), Position = UDim2.new(0, 10, 0, 34),
            Parent = row,
        })
        round(sBar, 10)
        local sFill = mk("Frame", {
            Size = UDim2.new((getVal()-minV)/(maxV-minV), 0, 1, 0),
            BackgroundColor3 = C.accent, BorderSizePixel = 0, Parent = sBar,
        })
        round(sFill, 10)

        sBar.MouseButton1Down:Connect(function()
            local abs = sBar.AbsolutePosition.X
            local sz  = sBar.AbsoluteSize.X
            local p   = math.clamp((mouse.X - abs) / sz, 0, 1)
            local v   = minV + p * (maxV - minV)
            setVal(v)
            sFill.Size = UDim2.new(p, 0, 1, 0)
            valLbl.Text = fmt(v)
        end)
        return row
    end

    sectionTitle("▶ Воспроизведение", 1)
    settingRow("Автопереход на след. трек", 2,
        function() return CONFIG.AutoNext end,
        function(v) CONFIG.AutoNext = v end)
    settingRow("Перемешать (shuffle)", 3,
        function() return CONFIG.Shuffle end,
        function(v) CONFIG.Shuffle = v end)
    settingRow("Повторять текущий трек", 4,
        function() return CONFIG.Repeat end,
        function(v) CONFIG.Repeat = v end)

    sectionTitle("🎨 Интерфейс", 5)
    settingRow("Показывать обложки", 6,
        function() return CONFIG.ShowArtwork end,
        function(v)
            CONFIG.ShowArtwork = v
            if artBig then artBig.Visible = v end
        end)
    settingRow("Загружать обложки в поиске", 7,
        function() return CONFIG.SearchArtwork end,
        function(v) CONFIG.SearchArtwork = v end)
    settingRow("Splash-анимация при запуске", 8,
        function() return CONFIG.SplashEnabled end,
        function(v) CONFIG.SplashEnabled = v end)

    sectionTitle("🔊 Громкость", 9)
    sliderRow("Уровень громкости", 10, 0, 1,
        function() return CONFIG.DefaultVolume end,
        function(v)
            CONFIG.DefaultVolume = v
            if snd then snd.Volume = v end
            if volFill then volFill.Size = UDim2.new(v, 0, 1, 0) end
            if volLabel then volLabel.Text = tostring(math.floor(v*100)) .. "%" end
        end,
        function(v) return tostring(math.floor(v*100)) .. "%" end)

    sectionTitle("ℹ Информация", 11)
    local infoRow = mk("TextLabel", {
        Text = "Violence District Music Player\nbinarik0918 • github.com/binarik0918/violencedistrictscriptmusic\nSoundCloud + YouTube",
        TextSize = math.floor(12*scale), Font = Enum.Font.Gotham,
        TextColor3 = C.dim, BackgroundColor3 = C.card, BorderSizePixel = 0,
        Size = UDim2.new(1, -6, 0, 70), TextWrapped = true,
        LayoutOrder = 12, Parent = settingsScroll,
    })
    round(infoRow, 10)
    pad(infoRow, 10, 8, 10, 8)

    --=== НИЖНЯЯ НАВИГАЦИЯ ===-----------------------------------------
    local nav = mk("Frame", {
        Size = UDim2.new(1, -16, 0, 48),
        Position = UDim2.new(0, 8, 1, -56),
        BackgroundColor3 = C.panel, BorderSizePixel = 0, Parent = main,
    })
    round(nav, 12)
    mk("UIListLayout", {
        Padding = UDim.new(0, 6),
        FillDirection = Enum.FillDirection.Horizontal,
        HorizontalAlignment = Enum.HorizontalAlignment.Center,
        VerticalAlignment = Enum.VerticalAlignment.Center, Parent = nav,
    })
    local function navBtn(txt, page)
        local b = mk("TextButton", {
            Text = txt, TextSize = math.floor(13*scale), Font = Enum.Font.GothamBold,
            TextColor3 = C.dim, BackgroundTransparency = 1,
            Size = UDim2.new(0, math.floor(140*scale), 0, 36), Parent = nav,
        })
        round(b, 8)
        b.MouseButton1Click:Connect(function()
            showPage(page)
            for _, c in ipairs(nav:GetChildren()) do
                if c:IsA("TextButton") then c.TextColor3 = C.dim end
            end
            b.TextColor3 = C.accent3
        end)
        return b
    end
    local navPlayer   = navBtn("🎵 Плеер", pPlayer)
    local navSearch   = navBtn("🔍 Поиск", pSearch)
    local navSettings = navBtn("⚙ Настройки", pSettings)
    navPlayer.TextColor3 = C.accent3

    --=== ПРИВЯЗКА ЭКЗЕМПЛЯРОВ ===-------------------------------------
    ui = {
        main = main, content = content,
        nowPlaying = nowPlaying, statusLabel = statusLabel,
        bar = bar, fill = fill, time = time,
        play = playBtn, prev = prevBtn, nextB = nextBtn,
        volBar = volBar, volFill = volFill, volLabel = volLabel,
        scroll = scroll,
        searchBox = searchBox, searchBtn = searchBtn,
        searchStatus = searchStatus, results = results,
        artBig = artBig,
        btnSearch = btnSearch, btnSettings = btnSettings,
        showPage = showPage,
        pPlayer = pPlayer, pSearch = pSearch, pSettings = pSettings,
    }

    --=== ОБРАБОТЧИКИ ===-----------------------------------------------
    btnSearch.MouseButton1Click:Connect(function()
        showPage(pSearch)
        pcall(function() searchBox:CaptureFocus() end)
    end)
    btnSettings.MouseButton1Click:Connect(function() showPage(pSettings) end)

    playBtn.MouseButton1Click:Connect(function()
        if not snd then return end
        if snd.Playing then snd:Pause(); playBtn.Text = "▶"
        else snd:Play(); playBtn.Text = "⏸" end
    end)
    nextBtn.MouseButton1Click:Connect(nextTrack)
    prevBtn.MouseButton1Click:Connect(prevTrack)

    -- поиск
    local function doSearch()
        local q = searchBox.Text
        if not q or q == "" then return end
        searchStatus.Text = "Ищу «" .. q .. "»…"
        task.spawn(function()
            local list, err = scSearch(q)
            if list then
                renderSearchResults(list)
                searchStatus.Text = "Найдено: " .. tostring(#list)
            else
                searchStatus.Text = "Ошибка: " .. tostring(err)
            end
        end)
    end
    ui.doSearch = doSearch
    searchBtn.MouseButton1Click:Connect(doSearch)
    searchBox.FocusLost:Connect(function(enter)
        if enter then doSearch() end
    end)

    -- перемотка
    bar.MouseButton1Down:Connect(function()
        if not snd or snd.TimeLength <= 0 then return end
        local abs = bar.AbsolutePosition.X
        local sz  = bar.AbsoluteSize.X
        local p   = math.clamp((mouse.X - abs) / sz, 0, 1)
        snd.TimePosition = p * snd.TimeLength
    end)

    -- громкость
    volBar.MouseButton1Down:Connect(function()
        local abs = volBar.AbsolutePosition.X
        local sz  = volBar.AbsoluteSize.X
        local v   = math.clamp((mouse.X - abs) / sz, 0, 1)
        if snd then snd.Volume = v end
        volFill.Size = UDim2.new(v, 0, 1, 0)
        volLabel.Text = tostring(math.floor(v*100)) .. "%"
        CONFIG.DefaultVolume = v
    end)

    -- прогресс (вкл. автопереход)
    RunService.RenderStepped:Connect(function()
        if not snd then return end
        local dur = snd.TimeLength or 0
        local pos = snd.TimePosition or 0
        local p = (dur > 0) and (pos / dur) or 0
        ui.fill.Size = UDim2.new(p, 0, 1, 0)
        ui.time.Text = string.format("%d:%02d / %d:%02d",
            math.floor(pos/60), math.floor(pos%60),
            math.floor(dur/60), math.floor(dur%60))
    end)
end

--// ---------------------------------------------------------------------
--// Построение плейлиста (с обложками)
--// ---------------------------------------------------------------------
local function buildPlaylistUI()
    if not ui.scroll then return end
    for _, c in ipairs(ui.scroll:GetChildren()) do
        if c:IsA("TextButton") or c:IsA("Frame") then c:Destroy() end
    end

    for n, entry in ipairs(playlist) do
        local row = mk("TextButton", {
            AutoButtonColor = true, Text = "",
            BackgroundColor3 = C.card, BorderSizePixel = 0,
            Size = UDim2.new(1, -8, 0, 48), LayoutOrder = n,
            Parent = ui.scroll,
        })
        round(row, 8)

        -- мини-обложка
        local thumb = mk("ImageLabel", {
            Image = "", BackgroundColor3 = C.panel, BorderSizePixel = 0,
            ScaleType = Enum.ScaleType.Crop,
            Size = UDim2.new(0, 40, 0, 40),
            Position = UDim2.new(0, 4, 0.5, -20), Parent = row,
        })
        round(thumb, 6)

        -- текст
        local txt = mk("TextLabel", {
            Text = string.format("%d.  %s", n, entry.title or entry.url),
            TextSize = 13, Font = Enum.Font.Gotham, TextColor3 = C.text,
            BackgroundTransparency = 1,
            Size = UDim2.new(1, -60, 1, 0),
            Position = UDim2.new(0, 52, 0, 0),
            TextXAlignment = Enum.TextXAlignment.Left,
            TextTruncate = Enum.TextTruncate.AtEnd, Parent = row,
        })

        -- если есть обложка — грузим
        if entry.art and CONFIG.ShowArtwork then
            loadImage(thumb, entry.art)
        else
            thumb.Image = ""
            thumb.Text = "🎵"
        end

        row.MouseButton1Click:Connect(function() playIndex(n) end)
    end
end

--// ---------------------------------------------------------------------
--// Рендер результатов поиска (с обложками!)
--// ---------------------------------------------------------------------
local function renderSearchResults(list)
    local r = ui.results
    if not r then return end
    for _, c in ipairs(r:GetChildren()) do
        if c:IsA("TextButton") or c:IsA("TextLabel") or c:IsA("Frame") then c:Destroy() end
    end

    if not list or #list == 0 then
        mk("TextLabel", {
            Text = "😕 Ничего не найдено", TextSize = 14,
            Font = Enum.Font.Gotham, TextColor3 = C.dim,
            BackgroundTransparency = 1,
            Size = UDim2.new(1, -10, 0, 40), Parent = r,
        })
        return
    end

    for i, item in ipairs(list) do
        local row = mk("TextButton", {
            AutoButtonColor = true, Text = "",
            BackgroundColor3 = C.card, BorderSizePixel = 0,
            Size = UDim2.new(1, -6, 0, 60), LayoutOrder = i, Parent = r,
        })
        round(row, 10)

        -- Обложка
        local thumb = mk("ImageLabel", {
            Image = "", BackgroundColor3 = C.panel, BorderSizePixel = 0,
            ScaleType = Enum.ScaleType.Crop,
            Size = UDim2.new(0, 52, 0, 52),
            Position = UDim2.new(0, 4, 0.5, -26), Parent = row,
        })
        round(thumb, 8)
        if CONFIG.SearchArtwork and item.art then
            loadImage(thumb, item.art)
        end

        -- Название
        mk("TextLabel", {
            Text = item.title, TextSize = 14, Font = Enum.Font.GothamBold,
            TextColor3 = C.text, BackgroundTransparency = 1,
            Size = UDim2.new(1, -100, 0, 22),
            Position = UDim2.new(0, 64, 0, 6),
            TextXAlignment = Enum.TextXAlignment.Left,
            TextTruncate = Enum.TextTruncate.AtEnd, Parent = row,
        })

        -- Автор
        mk("TextLabel", {
            Text = "👤 " .. (item.artist or ""),
            TextSize = 12, Font = Enum.Font.Gotham,
            TextColor3 = C.dim, BackgroundTransparency = 1,
            Size = UDim2.new(1, -100, 0, 18),
            Position = UDim2.new(0, 64, 0, 28),
            TextXAlignment = Enum.TextXAlignment.Left,
            TextTruncate = Enum.TextTruncate.AtEnd, Parent = row,
        })

        -- Кнопка "+"
        local addBtn = mk("TextButton", {
            Text = "+", TextSize = 24, Font = Enum.Font.GothamBold,
            TextColor3 = C.text, BackgroundColor3 = C.accent,
            BorderSizePixel = 0,
            Size = UDim2.new(0, 34, 0, 34),
            Position = UDim2.new(1, -42, 0.5, -17), Parent = row,
        })
        round(addBtn, 8)

        -- По клику на строку — играть; по клику на "+" — добавить в плейлист
        row.MouseButton1Click:Connect(function()
            -- добавляем в плейлист и играем
            table.insert(playlist, { url = item.url, title = item.title, art = item.art })
            buildPlaylistUI()
            playIndex(#playlist)
            -- показываем страницу плеера
            if ui.showPage and ui.pPlayer then
                ui.showPage(ui.pPlayer)
            end
        end)
    end
end

--// ---------------------------------------------------------------------
--// Инициализация
--// ---------------------------------------------------------------------
local function init()
    -- Sound
    snd = Instance.new("Sound")
    snd.Name = "VD_SideMusic"
    snd.Parent = SoundService
    snd.Volume = CONFIG.DefaultVolume
    snd.Ended:Connect(function()
        if snd.SoundId ~= "" then nextTrack() end
    end)

    -- Строим UI
    buildUI()
    playlist = CONFIG.tracks
    buildPlaylistUI()

    -- Показать splash и потом запустить
    if CONFIG.SplashEnabled then
        showLoading(function()
            task.delay(0.5, function() playIndex(1) end)
        end)
    else
        task.delay(0.3, function() playIndex(1) end)
    end
end

init()