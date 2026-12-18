-- One playback session per queue. Never open media or persist proxy URLs here.
local mp = require 'mp'
local utils = require 'mp.utils'
local ai = dofile(mp.find_config_file('cinema/inference.lua'))
local make_plan = dofile(mp.find_config_file('cinema/renderer.lua'))
local hud = dofile(mp.find_config_file('cinema/hud.lua'))
local function get(name, fallback) return mp.get_property_native(name, fallback) end
local function send(name, ...) return {'script-message-to', 'cinema', name, ...} end
local function show(text, ms) mp.osd_message(text, (ms or 1800) / 1000) end

local modes = {
    {id='auto', label='按标签识别', hint='F1', separator=true},
    {id='film', label='真人 · 自动匹配', hint='F3'},
    {id='anime', label='动漫 · 自动匹配', hint='F4'},
    {id='clean', label='原片对照', hint='F2'},
    {id='lines', label='线条修复 · Anime4K', hint='F5'},
    {id='web', label='细节放大 · FSRCNNX', hint='F6'},
    {id='rtx', label='视频超分 · NVIDIA', hint='F7'},
}
local lookup = {}
for _, mode in ipairs(modes) do lookup[mode.id] = mode end

-- Store exactly one of three tokens. No file names, servers or track IDs.
local opts = {remember=true}
require('mp.options').read_options(opts, 'cinema')
local choice = mp.command_native({'expand-path', '~~/cinema-mode.txt'})
local category = {film=true, anime=true, auto=true}
local preference = 'auto'
if opts.remember then
    local f = io.open(choice, 'rb')
    if f then
        local id = f:read(12)
        f:close()
        if category[id] then preference = id end
    end
end
local function remember(id)
    if not category[id] or preference == id then return true end
    preference = id
    if not opts.remember then return true end
    local f = io.open(choice, 'wb')
    if not f then return false end
    local ok = f:write(id)
    return f:close() and ok
end
local selected, smooth = preference, false
local loaded, tier, preferred = false, 0, 'auto'
local plan, timer, forced_deband, blocked
local request_hdr, verify = false, nil
local request_ai
local boost, promoted = false, false
local lastDrops, lastCheck, badWindows, goodWindows, failedChecks
local function reset_guard()
    lastDrops, lastCheck, badWindows, goodWindows, failedChecks = nil, mp.get_time(), 0, 0, 0
end
local function motion(on)
    smooth = on
    mp.set_property('video-sync', on and 'display-resample' or 'audio')
    mp.set_property_bool('interpolation', on)
    reset_guard()
end

local bands = {
    default = {1,32,16,12}, live = {1,24,14,8},
    animation = {1,28,16,6}, ['animation-low'] = {2,32,18,8},
}
local source_mode = false
local function color_policy(p)
    -- In a PQ -> PQ chain send the source mastering and light level metadata.
    -- No rolling peak estimate or extra perceptual gamut compression.
    local enable = p.source_hdr == true
    if source_mode ~= enable then
        source_mode = enable
        mp.set_property('target-colorspace-hint-mode', enable and 'source' or 'target')
        mp.set_property('hdr-compute-peak', enable and 'no' or 'auto')
        mp.set_property('gamut-mapping-mode', enable and 'clip' or 'auto')
    end
    if p.protected and smooth then motion(false) end
    if p.deband and (not plan or plan.band ~= p.band or not plan.deband) then
        local band = bands[p.band or 'default']
        for i, name in ipairs({'iterations', 'threshold', 'range', 'grain'}) do
            mp.set_property_number('deband-' .. name, band[i])
        end
    end
end

local function apply(p)
    if not p.ai or not plan or p.ai ~= plan.ai then ai.stop() end
    color_policy(p)
    local paths = {}
    for _, file in ipairs(p.files) do
        local path = mp.command_native({'expand-path', '~~/shaders/' .. file})
        if not utils.file_info(path) then return '缺少着色器 · 已回退' end
        paths[#paths+1] = path
    end
    local current = false
    for _, filter in ipairs(get('vf', {})) do
        if filter.label == 'cinema_vsr' then current = true break end
    end
    if current and (not p.vpp or not plan or p.vpp ~= plan.vpp) then
        mp.commandv('vf', 'remove', '@cinema_vsr')
        current = false
        reset_guard()
    end
    -- NNEDI3's two passes each declare a half-pixel offset. At exactly 2x
    -- libplacebo otherwise skips the final sampling pass that corrects it.
    local resize_only = p.active ~= 'film'
    if get('scaler-resizes-only') ~= resize_only then
        mp.set_property_bool('scaler-resizes-only', resize_only)
    end
    if not plan or table.concat(p.files, '|') ~= table.concat(plan.files, '|') then
        if #paths == 0 then mp.commandv('change-list', 'glsl-shaders', 'clr', '')
        elseif not mp.set_property_native('glsl-shaders', paths) then return '着色器加载失败' end
        reset_guard()
    end
    if p.ai and (not plan or p.ai ~= plan.ai) then
        local problem = ai.start(p.ai, p.engine)
        if problem then return problem end
        reset_guard()
    end
    if not current and p.vpp then
        if not mp.commandv('vf', 'add', '@cinema_vsr:d3d11vpp=' .. p.vpp) then
            return '无法启用视频处理器'
        end
        reset_guard()
    end
    if get('deband') ~= p.deband then mp.set_property_bool('deband', p.deband) end
end

local function refresh()
    if not loaded then return end
    local v = get('video-params')
    if not v then return end
    -- A decoder can expose the previous frame during file-loaded. Re-read
    -- after playback-restart, including a true -> false transition.
    local function build()
        return make_plan(v, {mode=selected, tier=tier, deband=forced_deband,
            rtx_hdr=request_hdr, chroma=preferred, boost=boost, ai=request_ai})
    end
    local p = build()
    if not p then return end
    if not p.ai then request_ai = nil end
    if p.active ~= 'rtxhdr' then request_hdr = false end
    local err = apply(p)
    if err then
        tier, blocked, request_hdr, request_ai = 2, err, false, nil
        p = build()
        plan = nil
        apply(p)
    end
    p.smooth = smooth
    if not p.protected then p.reason = blocked or p.reason end
    if p.active == 'rtxhdr' and (not plan or plan.vpp ~= p.vpp) then
        if verify then verify:kill() end
        verify = mp.add_timeout(1.35, function()
            if not request_hdr or not plan or plan.vpp ~= p.vpp then return end
            if get('video-out-params/gamma') ~= 'pq' then
                request_hdr = false
                refresh()
                show('驱动未提供 PQ 输出，已恢复原画质')
            end
        end)
    end
    plan = p
    mp.set_property_native('user-data/cinema', p)
    hud.update(p)
end
local function schedule()
    if timer then timer:kill() end
    if loaded then timer = mp.add_timeout(0.14, refresh) end
end
-- Observe scalar routing inputs only. Dynamic HDR metadata can change every
-- frame and would continually postpone a debounced full video-params observer.
for _, prop in ipairs({'osd-dimensions', 'hwdec-current', 'container-fps', 'video-params/w',
        'video-params/h', 'video-params/crop-w', 'video-params/crop-h', 'video-params/rotate',
        'video-params/pixelformat', 'video-params/hw-pixelformat', 'video-params/primaries',
        'video-target-params/gamma', 'video-target-params/primaries', 'video-params/gamma', 'video-params/colormatrix', 'video-params/dolby-vision',
        'media-title', 'metadata/genre', 'deinterlace', 'speed', 'video-rotate'}) do
    mp.observe_property(prop, 'native', schedule)
end
mp.observe_property('video-frame-info/interlaced', 'bool', schedule)
mp.register_event('playback-restart', schedule)
local initial_deint = get('deinterlace', 'auto')
mp.register_event('file-loaded', function()
    loaded = true
    schedule()
end)
mp.register_event('end-file', function()
    loaded, tier, forced_deband, blocked = false, 0, nil, nil
    if timer then timer:kill() end
    if verify then verify:kill() end
    request_ai, request_hdr, boost, promoted = nil, false, false, false
    selected, preferred = preference, 'auto'
    if smooth then motion(false) end
    reset_guard()
    apply({files={}, active='clean', deband=false})
    if get('deinterlace') ~= initial_deint then mp.set_property_native('deinterlace', initial_deint) end
    plan = nil
    mp.set_property_native('user-data/cinema', {})
    hud.update(nil)
end)

-- Recover from real, sustained drops. Never climb back after an overload
-- within this item. A single optional promotion is allowed only when enough
-- render samples, A/V sync and three consecutive clean intervals all agree.
reset_guard()
mp.register_event('seek', reset_guard)
mp.observe_property('pause', 'bool', reset_guard)
mp.observe_property('paused-for-cache', 'bool', reset_guard)
mp.observe_property('speed', 'number', reset_guard)
mp.add_periodic_timer(2, function()
    if not plan or plan.protected or tier >= 2 or (plan.active == 'clean' and not plan.auto_deband)
        or get('pause') or get('seeking') or get('paused-for-cache') or get('speed', 1) ~= 1 then
        reset_guard()
        return
    end
    if mp.get_time() - lastCheck < 2 then return end
    local drops = get('frame-drop-count', 0) + get('decoder-frame-drop-count', 0)
    local delta = lastDrops and drops - lastDrops
    lastDrops = drops
    if not delta or delta < 0 then return end
    if plan.ai then
        failedChecks = ai.confirmed(plan) and 0 or failedChecks + 1
    end
    local stressed = delta >= 3 or (plan.ai and math.abs(get('avsync', 0)) > 0.12)
    badWindows = stressed and badWindows + 1 or 0
    if failedChecks >= 2 then
        request_ai, blocked, tier = nil, '推理未生效 · 已回退', 1
        reset_guard()
        refresh()
        show(plan.reason)
        return
    end
    if badWindows >= 2 then
        request_ai = nil
        tier = (plan.vpp or tier == 1) and 2 or 1
        boost, promoted = false, true
        reset_guard()
        refresh()
        show(plan.reason)
        return
    end
    if not plan.can_boost or promoted or smooth or delta > 0 or math.abs(get('avsync', 0)) > 0.035 then
        goodWindows = 0
        return
    end
    local fresh, ms, n = get('vo-passes', {}).fresh or {}, 0, 0
    for _, pass in ipairs(fresh) do
        ms = ms + (pass.avg or 0) / 1e6
        if (pass.avg or 0) > 0 then n = math.max(n, pass.count or 0) end
    end
    goodWindows = n >= 48 and ms > 0 and ms * plan.rate < 420 and goodWindows + 1 or 0
    if goodWindows >= 3 then
        boost, promoted = true, true
        reset_guard()
        refresh()
    end
end)

mp.register_script_message('preset', function(id)
    if not lookup[id] then return end
    if plan and plan.protected and not category[id] then
        show('HDR / 广色域 · 已保护原画面')
        return
    end
    request_ai = nil
    selected, tier, blocked, request_hdr = id, 0, nil, false
    local saved = remember(id)
    boost, promoted = false, false
    if category[id] or id == 'clean' then
        preferred, forced_deband = 'auto', nil
        if smooth then motion(false) end
    end
    reset_guard()
    refresh()
    show(lookup[id].label .. (saved and '' or ' · 仅本次') .. (plan and ('  /  ' .. plan.reason) or ''))
end)
mp.register_script_message('ai', function(id)
    if not plan or (id ~= 'rife' and id ~= 'span') then return end
    if plan.protected then show('HDR / 广色域 · 保留原画面') return end
    if request_ai == id then
        request_ai = nil
        reset_guard()
        refresh()
        show('已恢复原画质')
        return
    end
    if id == 'span' and not plan.can_span then
        show('动漫超分需放大 720p 逐行 BT.709 SDR，原速 20–25 fps', 3000)
        return
    end
    if not plan.rife_key then
        show('需 720p 或 1080p 逐行 BT.709 SDR，原速 20–25 fps', 3000)
        return
    end
    if not ai.available(id == 'span' and 'span' or plan.rife_key) then
        show('未安装对应的本机推理引擎')
        return
    end
    if smooth then motion(false) end
    request_ai, request_hdr, tier, blocked = id, false, 0, nil
    boost, promoted = false, false
    reset_guard()
    refresh()
    show(plan.reason .. '  ·  仅本集')
end)
mp.register_script_message('rtx_hdr', function()
    if not plan then return end
    if not request_hdr and not plan.hdr_available then
        show('需逐行 BT.709 SDR、原生 D3D11 硬解与 PQ 输出')
        return
    end
    request_ai = nil
    request_hdr = not request_hdr
    reset_guard()
    refresh()
    show(request_hdr and 'RTX 视频 HDR  ·  仅本集' or (blocked or '已恢复原画质'))
end)
mp.register_script_message('motion', function()
    if not plan then return end
    if plan.protected then show('HDR / 广色域 · 保留原始帧率') return end
    request_ai = nil
    motion(not smooth)
    refresh()
    show(smooth and '显示同步  ·  时域混合' or '原始帧率  ·  音频同步')
end)
mp.register_script_message('deband', function(arg)
    if not plan then return end
    if plan.protected then show('HDR / 广色域 · 保留原始渐变') return end
    if plan.ai or plan.vpp then show('当前模式使用独立视频处理') return end
    if arg == 'auto' then forced_deband = nil else forced_deband = not plan.deband end
    refresh()
    show((forced_deband == nil and '跟随片源' or '仅本集') .. (plan.deband and '  ·  轻度去色带' or '  ·  去色带关闭'))
end)
mp.register_script_message('deint', function()
    if not plan then return end
    mp.set_property('deinterlace', get('deinterlace') == false and 'auto' or 'no')
    refresh()
    show(get('deinterlace') == false and '反交错关闭  ·  仅本集' or '自动检测隔行信号')
end)
mp.register_script_message('info', function() hud.toggle(plan) end)

local function menu(kind, title, items)
    mp.commandv('script-message-to', 'uosc', 'open-menu', utils.format_json({
        type='cinema-' .. kind, title=title, items=items
    }))
end
local chroma_modes = {
    {id='auto', title='自动匹配', hint='随片源调整'},
    {id='cfl', title='CfL Prediction', hint='亮度引导'},
    {id='krig', title='KrigBilateral', hint='双边重建'},
    {id='lite', title='CfL Lite', hint='轻量'},
    {id='native', title='EWA Lanczos', hint='内置'}
}
mp.register_script_message('chroma', function(id)
    if plan and (plan.ai or plan.protected or plan.vpp) then show('当前模式已接管色度处理') return end
    local items = {}
    for _, c in ipairs(chroma_modes) do
        if c.id == id then
            preferred, tier, blocked = id, 0, nil
            reset_guard()
            refresh()
            show('色度偏好  ·  ' .. c.title .. '   /   ' .. (plan and plan.chroma or '等待画面'))
            return
        end
        items[#items+1] = {title=c.title, hint=c.hint, active=c.id == preferred, value=send('chroma', c.id)}
    end
    menu('chroma', '色度重建', items)
end)

local function mode_item(m)
    return {title=m.label, hint=m.hint, active=m.id == selected and not request_ai and not request_hdr,
        separator=m.separator, value=send('preset', m.id)}
end
mp.register_script_message('picture', function()
    local items = {mode_item(lookup.film), mode_item(lookup.anime), mode_item(lookup.auto)}
    local protected = plan and plan.protected
    if not protected then
        items[#items+1] = mode_item(lookup.clean)
        items[#items+1] = {title='手动画质与滤镜', hint='更多', value=send('advanced'), separator=true}
        if plan and plan.rife_key and ai.available(plan.rife_key) then
            items[#items+1] = {title='AI 补帧 · RIFE ×2', hint='Ctrl+F8', active=plan.ai == 'rife',
                value=send('ai', 'rife')}
        end
        items[#items+1] = {title='显示同步 · 时域混合', hint='F8', active=smooth, value=send('motion'), separator=true}
    end
    items[#items+1] = {title=hud.visible() and '关闭播放信息' or '显示播放信息', hint='F9', value=send('info')}
    menu('picture', protected and plan.reason or '画质与动态', items)
end)

mp.register_script_message('advanced', function()
    if not plan or plan.protected then return end
    local items = {mode_item(lookup.lines), mode_item(lookup.web), mode_item(lookup.rtx)}
    if plan.can_span and ai.available('span') then
        items[#items+1] = {title='动漫超分 · AnimeJaNai', hint='Ctrl+F4', active=plan.ai == 'span',
            value=send('ai', 'span')}
    end
    if plan.hdr_available then
        items[#items+1] = {title='RTX 视频 HDR', hint='Ctrl+F7', active=request_hdr, value=send('rtx_hdr')}
    end
    items[#items].separator = true
    if not plan.ai and not plan.vpp then
        items[#items+1] = {title='色度重建', hint='Ctrl+F3', value=send('chroma')}
        items[#items+1] = {title='轻度去色带' .. (forced_deband == nil and ' · 自动' or ' · 本集'),
            hint='F10', active=plan.deband, value=send('deband')}
        if forced_deband ~= nil then
            items[#items+1] = {title='恢复自动去色带', hint='Ctrl+F10', value=send('deband', 'auto')}
        end
    end
    items[#items+1] = {title='自动反交错', hint='Ctrl+D', active=get('deinterlace') ~= false,
        value=send('deint'), separator=true}
    items[#items+1] = {title='返回画质与动态', value=send('picture')}
    menu('advanced', '手动画质 · 仅本集', items)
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
