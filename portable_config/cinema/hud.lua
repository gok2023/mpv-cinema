-- A persistent ASS overlay independent of transient mp.osd_message notifications.
local mp = require 'mp'
local assdraw = require 'mp.assdraw'
local function get(k, d) return mp.get_property_native(k, d) end
local overlay = mp.create_osd_overlay('ass-events')
overlay.z = 10
local visible, plan, tick = false, nil, nil
local hud = {}

-- libass uses BGR colors.
local ink, muted, gold, mint, warn = 'FAF7F4', 'D7C5B7', '9AD3EE', 'C4E4A1', '8C9BFF'
local function color(p)
    local prim = ({['bt.709']='BT.709', ['bt.2020']='BT.2020', ['display-p3']='P3'})[p.primaries]
    local trc = ({pq='PQ', hlg='HLG', ['bt.1886']='SDR', srgb='sRGB'})[p.gamma]
    return (prim or p.primaries or '—') .. '  ·  ' .. (trc or p.gamma or '—')
end
local function compact(s, n)
    s = tostring(s or '—'):gsub('[\r\n]', ' ')
    return #s <= n and s or s:sub(1, n-1):gsub('[\194-\244][\128-\191]?$','') .. '…'
end
local function rate(n, suffix)
    if not n or n <= 0 then return '—' end
    return ('%.3f'):format(n):gsub('0+$', ''):gsub('%.$', '') .. suffix
end
local function audio_format()
    local audio, output = get('audio-params', {}), get('audio-out-params', {})
    local channels, out = audio['channel-count'], output['channel-count']
    local layout = channels and out and out~=channels and ('%d → %d 声道'):format(channels,out)
        or ((out or channels) and ('%d 声道'):format(out or channels) or '—')
    local codec = get('audio-codec-name',''):upper()
    codec = ({AC3='AC-3',EAC3='E-AC-3',TRUEHD='TrueHD'})[codec] or codec
    return codec,layout,(output.samplerate or audio.samplerate or 0)/1000
end

-- Use decoded signal properties, never title keywords or filenames.
function hud.format(p)
    local v = get('video-params', {})
    if not v.w or not v.h then return end
    local size = ('%d×%d'):format(v.w,v.h)
    if v.w*9==v.h*16 then size = v.h .. (p.interlaced and 'i' or 'p') end
    local codec = get('video-format',''):upper()
    local signal = p.protected and p.source or (v.gamma=='bt.1886' and 'SDR' or v.gamma)
    local title = {size}
    if signal then title[#title+1] = p.map_sdr and 'HDR10 → SDR' or signal end
    if codec~='' then title[#title+1] = codec=='H264' and 'H.264' or compact(codec,10) end
    local a, layout = audio_format()
    local detail = {}
    if p.fps>0 then detail[#detail+1] = rate(p.fps,' fps') end
    if a~='' then detail[#detail+1] = compact(a,12)..'  '..layout end
    detail[#detail+1] = 'P 调画质'
    return table.concat(title,'  ·  '),table.concat(detail,'  ·  ')
end
local function timing()
    local ns, passes = 0, get('vo-passes', {}).fresh or {}
    local names = {}
    for _, pass in ipairs(passes) do
        ns = ns + (pass.avg or 0)
        names[#names+1] = pass.desc or ''
    end
    return ns / 1e6, table.concat(names, ' ')
end

-- Only inspect draw passes while the information panel is open. The selected
-- filename alone does not prove that libplacebo ran a shader at this size.
local function scale_label(p, passes)
    if p.sr_state ~= 'on' then
        return ({off='超分关闭',waiting='超分待用',compare='原片对照'})[p.sr_state] or '缩放'
    end
    if p.vpp then return '驱动请求' end
    local active
    if p.active == 'span' then
        active = get('video-out-params/w')==2560 and get('video-out-params/h')==1440
    else
        local needles = {
            web='aggregation', compact='aggregation', film='NNEDI3 (combine_x',
            zoom='RAVU-Zoom-AR (luma, r3)', lite='RAVU-Lite-AR (step2', denoise='ArtCNN C4F16 DN (Depth-To-Space)',
            art='ArtCNN C4F16 (Depth-To-Space)', anime='Upscale-CNN-x2-',
            lines='Upscale-CNN-x2-', animation_dn='Upscale-Denoise-CNN-x2-'
        }
        local needle = needles[p.spatial]
        active = needle and passes:find(needle,1,true)
        if active and needle=='aggregation' then active=passes:find('feature map 1',1,true) end
        if active and needle:find('Upscale',1,true) then active=passes:find('Depth-to-Space',1,true) end
    end
    return active and '超分生效' or '超分待核'
end

local function draw()
    if not visible then return end
    local w, h = mp.get_osd_size()
    if not plan or not w or not h or h <= 0 or w <= 0 then overlay:remove() return end
    local p = plan
    local scale = math.min(h / 1000, w / 648)
    overlay.res_x, overlay.res_y = math.floor(w / scale + 0.5), math.floor(h / scale + 0.5)
    local ax, ay = math.min(42, math.floor(overlay.res_x * 0.035)), 76
    local a = assdraw.ass_new()
    local function box(x, y, width, height, radius, fill, alpha)
        a:new_event()
        a:pos(ax, ay)
        a:an(7)
        a:append(('{\\bord0\\shad0\\1c&H%s&\\1a&H%s&}'):format(fill, alpha or '00'))
        a:draw_start()
        if radius == 0 then a:rect_cw(x, y, x+width, y+height)
        else a:round_rect_cw(x, y, x+width, y+height, radius) end
        a:draw_stop()
    end
    local function text(x, y, value, size, fg, bold, align, face)
        a:new_event()
        a:pos(ax+x, ay+y)
        a:an(align or 4)
        a:append(('{\\fn%s\\fs%d\\bord0\\shad0\\b%d\\q2\\1c&H%s&}'):format(
            face or 'Microsoft YaHei UI', size or 24, bold and 1 or 0, fg or ink))
        a:append(mp.command_native({'escape-ass', tostring(value)}))
    end
    local function right(y, value, size, fg, bold)
        text(540, y, value, size, fg, bold, 6)
    end
    local function row(y, label, value)
        text(30, y, label, 22, muted)
        text(147, y, value, 23, ink)
    end

    local v, target = get('video-params', {}), get('video-target-params', {})
    local fps, hz = get('container-fps', 0), get('display-fps', 0)
    local ms, passes = timing()
    local fps_out = get('estimated-vf-fps', 0) * get('speed', 1)
    local budget = 1000 / math.max(0.01, fps_out > 0 and fps_out or p.rate)
    local valid = ms >= 0.05 and budget < 10000
    local ratio = valid and ms / budget or 0
    local tint = ratio > 0.9 and warn or (ratio > 0.7 and gold or mint)
    local pix = (v['hw-pixelformat'] or v.pixelformat or '—'):upper()
    local vid = (get('video-format') or '—'):upper()
    local decoder = get('hwdec-current')
    local hw = decoder and decoder ~= 'no' and decoder:upper() or '软件解码'
    local bitrate = get('video-bitrate', 0)
    local audio_fmt, layout, khz = audio_format()
    local ao = get('current-ao', '')
    local deint = p.fields and '已反交错' or (p.interlaced and (p.deint and '确认场率' or '隔行') or '逐行')
    local synced = p.smooth and get('display-sync-active',false)
    local motion = p.smooth and (synced and '轻柔平滑' or '等待显示同步') or '原始帧率'
    if p.fields then motion = rate(fps_out > 0 and fps_out or p.rate, ' fps') end
    if p.ai == 'rife' then
        motion = fps_out > fps * 1.7 and rate(fps_out, ' fps') or '补帧启动中'
    end
    local band = p.auto_deband and '自动去色带' or (p.deband and '轻去色带' or '去色带关')
    if p.repair then
        local ran = passes:find('Cinema / texture-aware luma',1,true)
            and passes:find('Cinema / texture-aware chroma',1,true)
        band = ran and (p.deband and '修复 + 去色带' or '局部修复') or '修复待核'
    end
    local badge = p.protected and '保护' or (p.compare and '对照' or
        ((p.selected=='auto' and '自动 · ' or '指定 · ') .. p.content))

    box(-1, -1, 572, 782, 21, 'B6A393', '94')
    box(0, 0, 570, 780, 20, '21150E', '0B')
    for i, n in ipairs({13,23,32,20}) do box(31+(i-1)*9, 57-n, 6, n, 3, gold) end
    text(82, 42, '播放信息', 30, ink, true)
    box(429, 24, 52, 36, 8, '4A3A30')
    text(455, 42, 'F9', 24, gold, true, 5, 'Segoe UI')
    right(42, '关闭', 22, muted)

    box(20, 81, 530, 134, 13, '392921')
    text(38, 108, '片源   ' .. rate(fps, ' fps'), 21, muted)
    text(324, 108, '显示区   ' .. rate(hz, ' Hz'), 21, muted)
    text(38, 148, ('%d × %d'):format(v.w or 0, v.h or 0), 36, ink, true, 4, 'Segoe UI')
    text(285, 148, '→', 33, gold, false, 5)
    text(324, 148, ('%d × %d'):format(p.width, p.height), 36, ink, true, 4, 'Segoe UI')
    text(38, 188, color(v), 22, ink)
    text(324, 188, color(target), 22, ink)

    text(30, 253, '画质匹配', 24, gold, true)
    local status = p.restoring and '试恢复中' or (p.restore_after and '流畅优先 · 待恢复' or p.reason)
    right(253, badge .. '  ·  ' .. status, 21, p.restoring and mint or (p.tier > 0 and warn or muted))
    local source = p.source
    if p.protected then
        source = p.source_hdr and 'BT.2020 / PQ   →   BT.2020 / PQ' or (color(v) .. '  →  ' .. color(target))
    elseif p.average > 0 then
        local via = p.origin == 'track' and '视频轨' or (p.origin == 'estimate' and '估算' or '整片估算')
        source = ('%s   ·   %s %.1f Mb/s'):format(source,via,p.average/1e6)
    end
    row(296, p.protected and '色彩路径' or '片源判断', source)
    local zoom = p.phase == '点对点' and '1:1' or ('%.2f×'):format(p.ratio)
    row(338, scale_label(p,passes), p.phase .. ' ' .. zoom .. '   ·   ' .. p.scaler)
    if p.source_hdr then
        local function level(k)
            local x = target[k]
            return x and x > 0 and ('%.0f'):format(x) or '—'
        end
        row(378, '输出元数据', ('母版 %s   ·   CLL %s   ·   FALL %s'):format(
            level('max-luma'), level('max-cll'), level('max-fall')))
        row(418, '处理', compact(pix, 12) .. '   ·   ' .. deint .. '   ·   ' .. motion)
    else
        row(378, '色度', compact(pix, 13) .. '   ·   ' .. p.chroma)
        row(418, '处理', deint .. '   ·   ' .. motion .. '   ·   ' .. band)
    end
    box(30, 449, 510, 1, 0, '554136')
    row(485, '解码', compact(vid, 10) .. '   ·   ' .. compact(hw, 16))
    if bitrate > 0 then right(485, ('%.1f Mb/s'):format(bitrate/1e6), 20, muted) end
    local tone = passes:match('([%w%.%-]+) tone map')
    local target_fmt = (target.pixelformat or '—'):upper()
    row(525, '输出', ('%s   ·   %s   ·   %s'):format(get('current-vo', '—'),
        (get('current-gpu-context') or '—'):upper(), target_fmt))
    if tone then right(525, tone, 20, muted) end
    row(565, '音频', ao == '' and '—' or ('%s  ·  %s  ·  %g kHz  ·  %s'):format(
        compact(audio_fmt, 8), layout, khz, ao:upper()))

    box(30, 596, 510, 1, 0, '554136')
    text(30, 631, p.ai and '渲染 · 不含推理' or (p.vpp and '渲染 · 不含 VPP' or 'GPU 新帧耗时'), 23, gold, true)
    right(631, valid and ('%.1f / %.1f ms'):format(ms, budget) or '等待采样', 24, valid and tint or muted, true)
    box(30, 659, 510, 7, 3, '554136')
    if valid then box(30, 659, math.max(7, 510*math.min(1, ratio)), 7, 3, tint) end
    local sync = get('avsync')
    if sync and math.abs(sync) < 0.0005 then sync = 0 end
    local cache = get('demuxer-cache-duration')
    local metrics = {
        {'渲染丢帧', get('frame-drop-count', 0)},
        {'解码丢帧', get('decoder-frame-drop-count', 0)},
        {'音画偏差', sync and ('%.0f ms'):format(sync*1000) or '—'},
        {'缓冲', cache and ('%.1f s'):format(cache) or '—'}
    }
    if synced then
        metrics[4] = {'延迟 / 错时', ('%d / %d'):format(get('vo-delayed-frame-count',0), get('mistimed-frame-count',0))}
    end
    for i, metric in ipairs(metrics) do
        local x = 30 + (i-1)*135
        text(x, 702, metric[1], 21, muted)
        text(x, 738, metric[2], #tostring(metric[2]) > 9 and 20 or 27, ink, true, 4, 'Segoe UI')
    end
    overlay.data = a.text
    overlay:update()
end

function hud.update(p)
    plan = p
    draw()
end
function hud.visible() return visible end
function hud.toggle(p)
    visible = not visible
    mp.set_property_bool('user-data/cinema-hud-open', visible)
    if visible then
        plan = p
        tick = mp.add_periodic_timer(0.75, draw)
        draw()
    else
        if tick then tick:kill() tick = nil end
        overlay:remove()
    end
end
return hud
