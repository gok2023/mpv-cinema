-- One process per playback queue. Only the current window holds user choices.
local mp = require 'mp'
local utils = require 'mp.utils'
local ai = dofile(mp.find_config_file('cinema/inference.lua'))
local make_plan = dofile(mp.find_config_file('cinema/renderer.lua'))
local hud = dofile(mp.find_config_file('cinema/hud.lua'))
local panel = dofile(mp.find_config_file('cinema/panel.lua'))
local watch_load = dofile(mp.find_config_file('cinema/guard.lua'))
local function get(k,d) return mp.get_property_native(k,d) end
local function say(key,title,detail,state) panel.notify(key,title,detail or '',state) end
local loaded, timer, verify, plan, settle, tip
local introduced = false
local initial_deint = get('deinterlace', 'auto')
local ready = {hd=ai.available('hd'), sd=ai.available('sd'), span=ai.available('span')}
local function fresh(mode, queue)
    return {mode=mode or 'auto', sr='auto', motion=queue and 'queue' or 'original',
        tier=0, boost=false, repair='auto', chroma='auto', ready=ready}
end
local s = fresh()
local function reset_load()
    s.tier, s.boost, s.block, s.no_raise = 0, false, nil, false
    settle()
end

local smooth = false
local function set_mix(on)
    if smooth == on then return end
    smooth = on
    mp.set_property('video-sync', on and 'display-resample' or 'audio')
    mp.set_property_bool('interpolation', on)
    settle()
end

local bands = {
    default = {1,32,16,12}, live = {1,20,12,3}, sd = {1,20,12,4}, animation = {1,28,16,6},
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
    set_mix(p.smooth == true)
    if p.deband and (not plan or plan.band ~= p.band or not plan.deband) then
        local band = bands[p.band or 'default']
        for i, name in ipairs({'iterations', 'threshold', 'range', 'grain'}) do
            mp.set_property_number('deband-' .. name, band[i])
        end
    end
end

-- Set just our shader's parameter, keeping any user parameters intact.
local texture_key = 'repair/preserve_texture'
local original_texture = get('glsl-shader-opts', {})[texture_key]
local function set_texture(p)
    local options = get('glsl-shader-opts', {})
    local value = p.repair and (p.keep_texture and '1' or '0') or original_texture
    if options[texture_key] == value then return end
    options[texture_key] = value
    if next(options) then mp.set_property_native('glsl-shader-opts', options)
    else mp.set_property('glsl-shader-opts', '') end
end

local function apply(p)
    local same_ai = p.ai and plan and p.ai == plan.ai and p.engine == plan.engine
    if not same_ai then ai.stop() end
    color_policy(p)
    if p.repair or (plan and plan.repair) then set_texture(p) end
    local paths = {}
    for _, file in ipairs(p.files) do
        local dir = file == 'repair.glsl' and '~~/cinema/' or '~~/shaders/'
        local path = mp.command_native({'expand-path', dir .. file})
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
        settle()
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
        settle()
    end
    if p.ai and not same_ai then
        local problem = ai.start(p.ai, p.engine)
        if problem then return problem end
        settle()
    end
    if not current and p.vpp then
        if not mp.commandv('vf', 'add', '@cinema_vsr:d3d11vpp=' .. p.vpp) then
            return '无法启用视频处理器'
        end
        settle()
    end
    if get('deband') ~= p.deband then mp.set_property_bool('deband', p.deband) end
end

-- A selected profile and an active upscaler are different things. Recompute
-- on every resize and route change, including when RIFE takes the GPU budget.
local function scale_status(p)
    if p.protected or p.format_lock then return 'locked',p.source .. ' · 画面保护中' end
    if p.compare then return 'compare','原片对照中' end
    if p.sr == 'off' then return 'off','使用基础缩放' end
    local extra = p.spatial and p.spatial ~= 'chroma' and p.spatial ~= 'ssim' and p.spatial ~= 'clean'
    local vpp = p.vpp and p.vpp:find('scaling-mode=nvidia',1,true)
    if extra or vpp or p.active == 'span' then return 'on',p.scaler end
    if p.tier > 0 then return 'waiting',p.reason end
    if p.interlaced and p.field_note and not p.field_sr then return 'waiting',p.field_note end
    if p.phase == '点对点' then return 'waiting','当前为原始尺寸，无需放大' end
    if p.phase == '缩小' then return 'waiting','画面正在缩小，无需放大' end
    if p.ratio < 1.45 then return 'waiting',('当前 %.2f×，放大至少 1.45× 后生效'):format(p.ratio) end
    if p.rate > 65 or p.rate < 10 then return 'waiting','当前帧率不适合额外放大' end
    return 'waiting','高分辨率画面保留原有细节'
end

local function refresh()
    if not loaded then return end
    local v = get('video-params')
    if not v then return end
    local p = make_plan(v,s)
    if not p then return end
    local err = apply(p)
    if err then
        s.tier, s.block, s.no_raise = 2, err, true
        p = make_plan(v,s)
        plan = nil
        apply(p)
    end
    if p.active == 'rtxhdr' and (not plan or plan.vpp ~= p.vpp) then
        if verify then verify:kill() end
        verify = mp.add_timeout(1.6, function()
            if not s.rtx_hdr or not plan or plan.vpp ~= p.vpp then return end
            if get('video-out-params/gamma') ~= 'pq' then
                s.rtx_hdr = false
                refresh()
                say('HDR','已恢复 SDR','驱动未提供 PQ 输出')
            end
        end)
    end
    if s.no_raise then p.can_boost = false end
    if s.block and not p.protected and not p.compare then p.reason = s.block end
    p.sr_state, p.sr_detail = scale_status(p)
    p.preferred, p.rtx_request = s.chroma, s.rtx_hdr
    p.manual_band = s.deband ~= nil
    p.rife_ready = p.rife_key and ready[p.rife_key] or false
    p.has_rife = ready.hd or ready.sd
    p.span_ready = p.can_span and ready.span or false
    plan = p
    mp.set_property_native('user-data/cinema', p)
    hud.update(p)
    panel.update(p)
end

settle = watch_load({
    current = function() return loaded and plan end,
    confirmed = ai.confirmed,
    lower = function(p, invalid)
        s.boost, s.no_raise = false, true
        if p.boosted then
            refresh()
            say('自动','已恢复稳定档',plan.scaler)
            return
        end
        if invalid then
            s.block, s.tier = '推理未生效 · 已回退', 1
        elseif p.ai == 'rife' and p.tier == 0 and p.spatial ~= 'chroma' and p.spatial ~= 'clean' then
            -- Keep interpolated frames first. Release their neural scaler.
            s.tier = 1
        elseif p.ai then
            s.block, s.tier = '推理超出预算 · 已回退', 1
            if p.tier > 0 then s.tier = 2 end
        else
            s.tier = (p.vpp or p.tier > 0) and 2 or 1
        end
        refresh()
        say('自动', plan.reason, (plan.ai == 'rife' and '保留补帧  ·  ' or '') .. plan.scaler)
    end,
    raise = function(level)
        s.boost, s.no_raise = level, true
        refresh()
    end
})

local function schedule()
    if timer then timer:kill() end
    if loaded then timer = mp.add_timeout(0.14, refresh) end
end
-- Observe scalar routing inputs only. Dynamic HDR metadata can change every
-- frame and would continually postpone a debounced full video-params observer.
for _, prop in ipairs({'osd-dimensions', 'hwdec-current', 'container-fps', 'video-params/w',
        'video-params/h', 'video-params/crop-w', 'video-params/crop-h', 'video-params/rotate',
        'video-params/pixelformat', 'video-params/hw-pixelformat', 'video-params/primaries',
        'video-target-params/gamma', 'video-target-params/primaries', 'video-params/gamma', 'video-params/colormatrix', 'current-tracks/video/dolby-vision-profile',
        'media-title', 'metadata/genre', 'metadata/title', 'video-params/colorlevels',
        'current-tracks/video/demux-bitrate', 'current-tracks/video/title', 'file-size', 'deinterlace', 'deinterlace-active', 'speed'}) do
    mp.observe_property(prop, 'native', schedule)
end
mp.observe_property('video-frame-info/interlaced', 'bool', schedule)
-- After a seek or a runtime toggle the output estimate may contain old frames.
-- Only re-evaluate when a double-rate result has actually appeared or vanished.
local misses = 0
mp.add_periodic_timer(0.5,function()
    if not loaded or not plan or not plan.deint or plan.protected or plan.format_lock
        or plan.fps <= 0 or get('seeking') or get('paused-for-cache') then
        misses = 0
        return
    end
    local ratio = get('estimated-vf-fps',0)/plan.fps
    if ratio >= 1.75 and ratio <= 2.25 then
        misses = 0
        if not plan.fields then refresh() end
    elseif plan.fields and ratio > 0 and not get('pause') then
        misses = misses+1
        if misses >= 3 then misses=0 refresh() end
    else misses = 0 end
end)
mp.register_event('playback-restart', schedule)
-- One unobtrusive keyboard hint per fresh player window. Do not compete with
-- a user action, a paused frame, native HDR, or a later episode's subtitles.
mp.register_event('playback-restart',function()
    if introduced or not loaded then return end
    introduced = true
    tip = mp.add_timeout(1.35,function()
        tip = nil
        if not plan or not loaded or plan.protected or plan.format_lock or get('pause')
            or get('user-data/uosc/menu/type') or hud.visible() then return end
        say('P','画质与动态  ·  自动匹配'..plan.content,'F3 电影与剧集    F4 动漫    F9 播放信息')
    end)
end)
local function dismiss_tip()
    introduced=true
    if tip then tip:kill() tip=nil end
end
mp.register_event('file-loaded', function()
    loaded = true
    settle()
    schedule()
end)
mp.register_event('end-file', function()
    loaded = false
    dismiss_tip()
    if timer then timer:kill() end
    if verify then verify:kill() end
    s = fresh(s.mode, s.motion == 'queue')
    settle()
    apply({files={}, active='clean', deband=false})
    if get('deinterlace') ~= initial_deint then mp.set_property_native('deinterlace', initial_deint) end
    plan = nil
    mp.set_property_native('user-data/cinema', {})
    hud.update(nil)
    panel.update(nil)
end)

local categories = {film='真人', anime='动漫', auto='自动识别'}
local scales = {auto='自动匹配', off='关闭额外放大', art='ArtCNN', lines='Anime4K 柔和修复',
    film='NNEDI3', web='FSRCNNX', rtx='RTX 视频超分', span='AnimeJaNai'}
local chromas = {auto='自动匹配', cfl='CfL Prediction', krig='KrigBilateral', lite='CfL Lite', native='EWA Lanczos'}
local motions = {original='原始帧率', mix='时域混合', rife='AI 补帧 ×2', queue='本次连播 · 智能补帧'}
local function actual()
    if plan.protected then return plan.reason end
    if plan.compare then return '原片对照' end
    local extra = plan.ai == 'rife' and '  ·  RIFE ×2' or (plan.smooth and '  ·  时域混合' or '')
    return plan.scaler .. extra
end
local function apply_choice(key,title,state)
    s.compare = false
    reset_load()
    refresh()
    if key then
        if s.block then say(key,'处理未生效',s.block,'off')
        else say(key,title,actual(),state) end
    end
end

local function scale_feedback(previous)
    local state = plan.sr_state
    local note = plan.ai == 'rife' and '  ·  补帧保持开启' or ''
    local detail = plan.sr_detail .. note
    if state == 'off' then
        say('超分','超分已关闭',detail,'off')
    elseif s.block then
        say('超分','超分未开启',s.block,'off')
    elseif s.sr == 'auto' and previous ~= 'auto' and previous ~= 'off' then
        -- Clearing an override can still leave the very same scaler in auto.
        local title = scales[previous] .. ' 已关闭'
        if previous == plan.spatial then
            title,detail = '手动超分已关闭','自动仍用 ' .. plan.scaler .. '  ·  Ctrl+F6 全关'
        else
            detail = (state=='on' and '自动超分  ·  ' or '自动待用  ·  ') .. detail
        end
        say('超分',title,detail,'off')
    elseif state == 'on' then
        local title = s.sr=='rtx' and 'RTX 超分请求已开启' or '超分已开启'
        if plan.active=='span' then title = 'AnimeJaNai 超分已开启' end
        if plan.waiting_sr then detail = plan.scaler .. '  ·  ' .. scales[s.sr] .. ' 待用' end
        say('超分',title,detail,'on')
    else
        say('超分','超分已开启 · 待用',detail,'waiting')
    end
end

local function motion_choice(value)
    local previous = s.motion
    s.motion = value
    apply_choice()
    if value=='original' then
        local title = ({mix='时域混合已关闭',rife='AI 补帧已关闭',queue='连播补帧已关闭'})[previous]
        say('动态',title or '原始帧率','保留原始帧率  ·  '..actual(),'off')
    elseif value=='mix' then
        say('F8','时域混合已开启',actual(),'on')
    elseif s.block then
        say('AI','AI 补帧未开启',s.block,'off')
    elseif plan.ai == 'rife' then
        local title = value=='queue' and '连播补帧已开启' or 'AI 补帧已开启'
        say('AI',title,('%s  ·  %.2f → %.2f fps'):format(plan.model,plan.fps,plan.rate),'on')
    else
        say('AI','连播补帧已开启 · 待用',plan.ai_limit or '本集跳过，下集继续判断','waiting')
    end
end
local function unavailable(detail)
    say('提示','当前设置保持不变',detail)
    return false
end
local function compared(p)
    local parts = {}
    if p.sr_state == 'on' then parts[#parts+1] = p.scaler
    elseif p.spatial == 'ssim' then parts[#parts+1] = 'kSSIM' end
    if p.repair then parts[#parts+1] = '修复' end
    if p.deband then parts[#parts+1] = '去色带' end
    if p.ai == 'rife' then parts[#parts+1] = '补帧' end
    if p.smooth then parts[#parts+1] = '时域混合' end
    if p.active == 'rtxhdr' then parts[#parts+1] = 'RTX HDR' end
    if #parts == 0 and #p.files > 0 then return '仅暂停 ' .. p.chroma .. ' 色度重建' end
    if #parts == 0 then return '当前没有附加处理，画面相同' end
    return '暂停 ' .. table.concat(parts, ' / ')
end
local function act(action, value)
    dismiss_tip()
    if action == 'info' then
        panel.close()
        hud.toggle(plan)
        return
    end
    if not plan then return unavailable('等待视频画面') end
    if action == 'type' and categories[value] then
        s.mode = value
        apply_choice(({auto='F1',film='F3',anime='F4'})[value],categories[value] .. '  ·  本次窗口')
        return
    end
    local cancel_queue = action == 'motion' and value == 'original' and s.motion == 'queue'
    if (plan.protected or plan.format_lock) and not cancel_queue then
        if action == 'scale' then return say('超分','超分未开启',plan.sr_detail,'off') end
        if action == 'motion' then return say('动态','动态增强未开启',plan.sr_detail,'off') end
        return unavailable(plan.reason)
    end
    if action == 'compare' then
        local detail = compared(plan)
        s.compare = not s.compare
        settle()
        refresh()
        say('F2',s.compare and '原片对照 · 再按恢复' or '已恢复画质处理',
            s.compare and detail or actual(),s.compare and 'on' or 'off')
    elseif action == 'reset' then
        s = fresh(s.mode)
        mp.set_property_native('deinterlace', initial_deint)
        apply_choice('自动','已恢复自动画质与原始帧率')
    elseif action == 'scale' then
        -- Restoring an earlier choice never forces an incompatible model. The
        -- renderer holds it until the window and motion budget allow it again.
        local restore = value == 'toggle' and s.sr == 'off'
        if value == 'toggle' then value = restore and (s.restore_sr or 'auto') or 'off' end
        if not scales[value] then return end
        local previous = s.sr
        local function reject(detail)
            say('超分',scales[value] .. ' 未开启',detail,'off')
        end
        if not restore and value ~= 'off' and value ~= 'auto' then
            if plan.ai == 'rife' then return reject('补帧中可选自动或基础缩放') end
            if value == 'span' then
                if plan.ai_limit then return reject(plan.ai_limit) end
                if not plan.can_span then return reject('需要 1280 × 720 逐行 SDR 并放大至少 1.45 倍') end
                if not ready.span then return reject('未安装 AnimeJaNai 推理组件') end
            end
            local post = plan.field_request and value == 'web'
            if plan.interlaced and not post then
                return reject(plan.field_request and '反交错后可用自动超分或 F6' or plan.field_note or plan.sr_detail)
            end
            if not plan.enlarge and not post then return reject('需要放大至少 1.45 倍的高清或标清逐行片源') end
            if value == 'rtx' and not plan.available_rtx then return reject('RTX 超分需要原生 D3D11 硬解') end
        end
        if value == 'off' and s.sr ~= 'off' then s.restore_sr = s.sr end
        s.sr = value
        if value ~= 'off' and not restore then s.rtx_hdr = false end
        apply_choice()
        scale_feedback(previous)
    elseif action == 'motion' and motions[value] then
        if value == 'rife' and not plan.rife_ready then
            return say('AI','AI 补帧未开启',plan.ai_limit or '本机未安装对应的 RIFE 引擎','off')
        end
        if value == 'mix' and (plan.interlaced or plan.fps*get('speed',1) > 65 or plan.fps < 10) then
            return say('F8','时域混合未开启','需要常规帧率逐行片源','off')
        end
        motion_choice(value)
    elseif action == 'rtx_hdr' then
        if not s.rtx_hdr then
            if not plan.hdr_available then return unavailable('需要逐行 BT.709、D3D11 硬解与 PQ 输出') end
            if plan.ai then return unavailable('请先关闭 AI 模型') end
        end
        s.rtx_hdr = not s.rtx_hdr
        apply_choice('HDR', s.rtx_hdr and 'RTX HDR 请求已开启' or 'RTX HDR 已关闭',
            s.rtx_hdr and 'on' or 'off')
    elseif action == 'deint' then
        mp.set_property('deinterlace', get('deinterlace') == false and 'auto' or 'no')
        local off = get('deinterlace') == false
        apply_choice()
        local note = off and '隔行视频可能出现梳齿' or
            (plan.interlaced and '确认场率后自动匹配超分' or '逐行画面保持原样')
        say('隔行',off and '反交错已关闭' or '自动反交错已开启',note,off and 'off' or 'on')
    elseif action == 'repair' then
        if not plan.repairable then return unavailable('适用于常规帧率的 8 位逐行 SDR') end
        if value ~= 'auto' and value ~= 'off' and value ~= 'on' then return end
        s.repair = value
        apply_choice()
        local detail = plan.repair and '按区域减弱噪点与块边界' or '保留源纹理'
        local title = value=='auto' and '片源修复已恢复自动' or '片源修复'
        if s.block then say('修复','修复未开启',s.block,'off')
        else say('修复',title .. (plan.repair and ' · 开启' or ' · 关闭'),detail,plan.repair and 'on' or 'off') end
    elseif action == 'deband' or action == 'chroma' then
        if plan.ai or plan.vpp then return unavailable('独立视频处理正在接管此项') end
        if action == 'deband' then
            if value == 'auto' then s.deband = nil else s.deband = not plan.deband end
            apply_choice('F10',s.deband == nil and '去色带已恢复自动'
                or (s.deband and '去色带已开启' or '去色带已关闭'),s.deband ~= nil and (s.deband and 'on' or 'off'))
        elseif chromas[value] then
            s.chroma = value
            apply_choice('色度', chromas[value])
        end
    end
end

local function picture(page)
    dismiss_tip()
    if not plan then return unavailable('等待视频画面') end
    if hud.visible() then hud.toggle(plan) end
    if plan.protected or plan.format_lock then page = 'main' end
    panel.toggle(plan,act,page)
end
mp.register_script_message('picture',function() picture('main') end)
mp.register_script_message('advanced',function() picture('tune') end)
mp.register_script_message('preset',function(id)
    if categories[id] then act('type',id)
    elseif id == 'clean' then act('compare')
    elseif scales[id] then act('scale',s.sr == id and 'auto' or id) end
end)
mp.register_script_message('upscale',function(id) act('scale',id) end)
mp.register_script_message('ai',function(id)
    if id == 'rife' then
        local on = s.motion == 'rife' or s.motion == 'queue'
        act('motion', on and 'original' or 'rife')
    elseif id == 'span' then act('scale',s.sr == 'span' and 'auto' or 'span') end
end)
mp.register_script_message('rtx_hdr',function() act('rtx_hdr') end)
mp.register_script_message('motion',function() act('motion',s.motion == 'mix' and 'original' or 'mix') end)
mp.register_script_message('deband',function(arg) act('deband',arg) end)
mp.register_script_message('deint',function() act('deint') end)
mp.register_script_message('info',function() act('info') end)
mp.register_script_message('chroma',function(id)
    if id then act('chroma',id) else picture('chroma') end
end)

local function menu(kind, title, items)
    mp.commandv('script-message-to', 'uosc', 'open-menu', utils.format_json({
        type='cinema-' .. kind, title=title, items=items
    }))
end
-- Keep indexes owned by the caller. The regular playlist editor also
-- permits reordering, deletion and copying private proxy URLs.
mp.register_script_message('queue', function()
    dismiss_tip()
    panel.close()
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
    if #items == 0 then say('选集','暂无播放队列') else menu('queue', '选集', items) end
end)
