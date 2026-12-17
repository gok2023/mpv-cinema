-- One playback session per queue. Never open media or persist proxy URLs here.
local mp = require 'mp'
local utils = require 'mp.utils'
local function get(name, fallback) return mp.get_property_native(name, fallback) end
local function send(name, ...) return {'script-message-to', 'cinema', name, ...} end
local function show(text, ms) mp.osd_message(text, ms or 1800) end

local modes = {
    {id='auto', label='自动匹配', hint='F1'},
    {id='clean', label='原片 · 高质量缩放', hint='F2'},
    {id='film', label='电影 · NNEDI3', hint='F3', files={'nnedi3-nns32-win8x4.hook'}},
    {id='anime', label='动漫 · 清晰放大', hint='F4', files={'Anime4K_Upscale_CNN_x2_L.glsl'}},
    {id='lines', label='动漫 · 线条修复', hint='F5', files={
        'Anime4K_Clamp_Highlights.glsl', 'Anime4K_Restore_CNN_Soft_M.glsl',
        'Anime4K_Upscale_CNN_x2_M.glsl'}},
    {id='web', label='网剧 · FSRCNNX', hint='F6', files={'FSRCNNX_x2_16-0-4-1.glsl'}},
    {id='rtx', label='视频超分 · NVIDIA', hint='F7'},
}
local lookup = {}
for _, mode in ipairs(modes) do lookup[mode.id] = mode end

local selected, active, note = 'auto', nil, ''
local loaded, smooth, deband = false, false, false
local timer, blocked, lastDrops, lastCheck, badWindows
local function has_vsr()
    for _, filter in ipairs(get('vf', {})) do
        if filter.label == 'cinema_vsr' then return true end
    end
    return false
end

local function reset_guard()
    lastDrops, lastCheck, badWindows = nil, mp.get_time(), 0
end

local function set_mode(id)
    if active == id then return end
    if has_vsr() then mp.commandv('vf', 'remove', '@cinema_vsr') end
    local paths = {}
    for _, file in ipairs(lookup[id].files or {}) do
        local path = mp.command_native({'expand-path', '~~/shaders/' .. file})
        if not utils.file_info(path) then
            paths, id, blocked = {}, 'clean', '滤镜文件缺失'
            break
        end
        paths[#paths + 1] = path
    end
    if #paths == 0 then mp.commandv('change-list', 'glsl-shaders', 'clr', '')
    else mp.set_property_native('glsl-shaders', paths) end
    if id == 'rtx' then
        local ok = mp.commandv('vf', 'add', '@cinema_vsr:d3d11vpp=scale=2:scaling-mode=nvidia')
        if not ok then id, blocked = 'clean', '显卡不支持此滤镜' end
    end
    active = id
    reset_guard()
end

-- Decide from the decoded frame before any video processor and the actual
-- on-screen rectangle. Window size alone would overestimate letterboxed video.
local function choose(v)
    local w, h = v.w or 0, v.h or 0
    if selected == 'clean' then return 'clean', '' end
    if blocked then return 'clean', blocked end
    if v.gamma == 'pq' or v.gamma == 'hlg' or v['dolby-vision'] or v.primaries == 'bt.2020' then
        return 'clean', 'HDR 或广色域保护'
    end
    if w > 1920 or h > 1080 then return 'clean', '高分辨率片源' end
    if w <= 0 or h <= 0 or (v.rotate or 0) % 180 ~= 0 or v.colormatrix == 'rgb' then
        return 'clean', '当前格式无需增强'
    end
    local osd = get('osd-dimensions', {})
    local destW = (osd.w or 0) - (osd.ml or 0) - (osd.mr or 0)
    local destH = (osd.h or 0) - (osd.mt or 0) - (osd.mb or 0)
    if math.min(destW / w, destH / h) < 1.45 then return 'clean', '放大不足 1.45 倍' end
    if selected == 'rtx' and get('hwdec-current') ~= 'd3d11va' then
        return 'clean', 'RTX 需 D3D11 原生硬解'
    end
    if selected ~= 'auto' then return selected, '' end
    local fps = get('container-fps', 0)
    if fps > 32 then return 'clean', '高帧率片源' end
    -- Only trust explicit category markers. Never infer anime from language.
    local title = (mp.get_property('media-title', '') .. ' ' .. mp.get_property('metadata/genre', '')):lower()
    if title:find('动漫') or title:find('番剧') or title:find('%f[%a]anime%f[%A]') then
        return 'anime', '动漫标签'
    end
    if w <= 1280 and h <= 720 then return 'web', '低分辨率' end
    return 'film', '高清放大'
end

local function refresh()
    if not loaded then return end
    local v = get('video-params')
    if not v then return end
    local id, reason = choose(v)
    set_mode(id)
    note = blocked or reason
    mp.set_property_native('user-data/cinema', {
        selected=selected, active=active, reason=note, smooth=smooth, deband=deband
    })
end
local function schedule()
    if timer then timer:kill() end
    if loaded then timer = mp.add_timeout(0.16, refresh) end
end
mp.observe_property('osd-dimensions', 'native', schedule)
mp.observe_property('video-params', 'native', schedule)
mp.observe_property('hwdec-current', 'string', schedule)
mp.register_event('file-loaded', function()
    loaded, blocked = true, nil
    schedule()
end)
mp.register_event('end-file', function()
    loaded, blocked = false, nil
    if timer then timer:kill() end
    set_mode('clean')
    active = nil
    mp.set_property_bool('deband', false)
    deband = false
end)

-- Ignore shader compilation, seeking and cache stalls. Back off only if two
-- consecutive playback intervals drop frames. A new selection retries.
mp.register_event('seek', reset_guard)
mp.add_periodic_timer(2, function()
    if not loaded or not active or active == 'clean' or get('pause') or get('seeking')
        or get('paused-for-cache') or get('speed', 1) ~= 1 then
        reset_guard()
        return
    end
    if mp.get_time() - lastCheck < 2 then return end
    local drops = get('frame-drop-count', 0) + get('decoder-frame-drop-count', 0)
    badWindows = lastDrops and drops - lastDrops >= 3 and badWindows + 1 or 0
    lastDrops = drops
    if badWindows >= 2 then
        blocked = '连续掉帧，已恢复高质量缩放'
        refresh()
        show(blocked)
    end
end)

local function describe()
    local label = active and lookup[active].label or '等待画面'
    return label .. (note ~= '' and '  ·  ' .. note or '')
end
mp.register_script_message('preset', function(id)
    if not lookup[id] then return end
    selected, blocked = id, nil
    reset_guard()
    refresh()
    show((id == 'auto' and '自动  /  ' or '') .. describe())
end)
mp.register_script_message('motion', function()
    smooth = not smooth
    mp.set_property('video-sync', smooth and 'display-resample' or 'audio')
    mp.set_property_bool('interpolation', smooth)
    reset_guard()
    refresh()
    show(smooth and '显示同步  ·  时域混合' or '原始帧率  ·  音频同步')
end)
mp.register_script_message('deband', function()
    if not loaded then return end
    deband = not deband
    mp.set_property_bool('deband', deband)
    refresh()
    show(deband and '轻度去色带  ·  仅本集' or '已关闭去色带')
end)
local function menu(kind, title, items)
    mp.commandv('script-message-to', 'uosc', 'open-menu', utils.format_json({
        type='cinema-' .. kind, title=title, items=items
    }))
end
mp.register_script_message('picture', function()
    local items = {}
    for _, mode in ipairs(modes) do
        items[#items+1] = {title=mode.label, hint=mode.hint, active=mode.id == selected,
                           value=send('preset', mode.id)}
    end
    items[#items].separator = true
    items[#items+1] = {title='平滑动态', hint='F8', active=smooth, value=send('motion')}
    items[#items+1] = {title='轻度去色带 · 本集', hint='F10', active=deband, value=send('deband')}
    items[#items+1] = {title='当前播放信息', hint='F9', value=send('info')}
    menu('picture', '画质与动态', items)
end)

-- Keep indexes owned by the caller. The regular playlist editor also
-- permits reordering, deletion and copying private proxy URLs.
mp.register_script_message('queue', function()
    local items = {}
    for n, entry in ipairs(get('playlist', {})) do
        local name = entry.title
        if entry.current then name = mp.get_property('media-title') or name end
        if not name and not entry.filename:find('://', 1, true) then
            local _, base = utils.split_path(entry.filename)
            name = base
        end
        if not name or name:find('://', 1, true) then name = '队列第 ' .. n .. ' 项' end
        items[n] = {title=name, hint=tostring(n), active=entry.current or false,
                    value={'set', 'playlist-pos-1', tostring(n)}}
    end
    if #items == 0 then show('暂无播放队列') else menu('queue', '选集', items) end
end)

mp.register_script_message('info', function()
    local v, t = get('video-params', {}), get('video-target-params', {})
    local function color(p)
        local trc = ({pq='PQ', hlg='HLG', ['bt.1886']='SDR'})[p.gamma] or p.gamma or '—'
        return (p.primaries or '—') .. '  ' .. trc
    end
    show(table.concat({
        describe(),
        ('片源   %d × %d   %.3f fps   %s'):format(v.w or 0, v.h or 0, get('container-fps', 0), color(v)),
        ('输出   %d × %d   %.2f Hz   %s'):format(t.w or 0, t.h or 0, get('display-fps', 0), color(t)),
        ('解码   %s   ·   %s   ·   %s'):format(get('hwdec-current') or '软件', get('current-vo','—'), get('current-ao','无音频')),
        ('丢帧   渲染 %d    解码 %d    缓存 %.1f 秒'):format(get('frame-drop-count',0),
            get('decoder-frame-drop-count',0), get('demuxer-cache-duration',0)),
        (smooth and '平滑动态' or '原始帧率') .. (deband and '   ·   轻度去色带' or '')
    }, '\n'), 5200)
end)
