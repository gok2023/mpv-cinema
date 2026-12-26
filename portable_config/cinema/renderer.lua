-- Determine every choice from the decoded input. The output of a filter must
-- never become the source of the next decision (especially RIFE and VPP).
local mp = require 'mp'
local function get(key, default) return mp.get_property_native(key, default) end
local function positive(x, fallback) return x and x > 0 and x or fallback end

local function identify(track)
    -- Only return flags. The caller's media URL and titles never enter user-data.
    local title = mp.get_property('media-title', '')
    if title:find('://',1,true) then title = '' end
    local filename = mp.get_property('filename', '')
    local path = mp.get_property('path', '')
    local bd = path:match('^bd://') or path:match('^bluray://')
    if path:find('://', 1, true) then filename = '' end
    local tags = (title .. ' ' .. filename .. ' ' .. (track.title or '') .. ' '
        .. mp.get_property('metadata/title', '') .. ' ' .. mp.get_property('metadata/genre', '')):lower()
    local anime = tags:find('动漫') or tags:find('番剧') or tags:find('动画') or tags:find('動畫')
        or tags:find('新番') or tags:find('アニメ') or tags:find('%f[%a]anime%f[%A]')
        or tags:find('%f[%a]animation%f[%A]') or tags:find('%f[%a]subsplease%f[%A]')
        or tags:find('喵萌奶茶屋') or tags:find('桜都字幕组') or tags:find('桜都字幕組')
    local disc = bd or filename:lower():match('%.mpls$')
        or tags:find('bdmv') or tags:find('原盘') or tags:find('原盤')
        or tags:find('%f[%a]remux%f[%A]') or tags:find('bdremux')
    -- A .m2ts container or a BluRay tag alone can also indicate a re-encode.
    local bluray = filename:lower():match('%.m2ts$') or tags:find('blu[ ._%-]?ray')
    return not not anime, not not disc, not not bluray
end

local function bitrate(track)
    local meta = track.metadata or {}
    local bits = tonumber(track['demux-bitrate']) or 0
    if bits <= 0 then bits = tonumber(meta.BPS or meta['BPS-eng'] or meta.bps) or 0 end
    return math.max(0, bits)
end

local function average(track)
    local bits = bitrate(track)
    if bits > 0 then return bits, 'track' end
    local duration, size = get('duration',0), get('file-size',0)
    if duration < 5 or size <= 0 or track.external then return 0, 'none' end
    -- A file-wide average is an upper bound. Exclude only muxed audio with
    -- plausible declared rates. Don't charge an external dub to this stream.
    local total, audio = size*8/duration, 0
    for _, t in ipairs(get('track-list',{})) do
        if not t.external then
            if t.type == 'video' and t.id ~= track.id and not t.image and not t.albumart then
                return 0, 'none'
            elseif t.type == 'audio' then
                local seconds = tonumber(t['demux-duration']) or duration
                if seconds <= 0 then seconds = duration end
                audio = audio + bitrate(t)*math.min(1,seconds/duration)
            end
        end
    end
    if audio > 0 and audio < total*0.80 then return total-audio, 'estimate' end
    return total, 'file'
end

local function classify(w, h, fps, fmt, track, disc, bdtag)
    local eight = fmt == 'nv12' or fmt == 'nv21' or fmt:match('^yuvj?420p$') ~= nil
    local bits, origin = average(track)
    local codec = (track.codec or get('video-format') or ''):lower()
    local factor = ({av1=0.55, hevc=0.65, vp9=0.72, mpeg2video=1.5})[codec] or 1
    local fullhd = (w >= 1856 and w <= 1920 and h >= 680 and h <= 1088)
        or (h == 1080 and w >= 1280 and w <= 1920)
    local quality, kind = 'unknown', '规格匹配'
    local scale = math.sqrt(w*h/(1920*1080)*math.max(10,fps)/24)
    local reference = 3000000*factor*scale
    local valid = fps >= 10 and fps <= 65 and h >= 240 and h <= 1088 and w <= 1920
    local high = bits >= (origin == 'track' and 12000000 or 16000000)*factor*scale
    if bits > 0 and valid then
        quality = 'normal'
        if not disc and eight and bits < reference then
            quality = bits < reference*0.55 and 'very-low' or 'low'
        end
    end
    local low = quality == 'low' or quality == 'very-low'
    local preserve = disc or high or not eight or (fullhd and not low and (bdtag or bits <= 0))
    if w > 1920 or h > 1088 then kind = '高分辨率'
    elseif disc then kind = '原盘标记'
    elseif low then kind = quality == 'very-low' and '极低码率' or '低码率'
    elseif high then kind = '高码率'
    elseif bdtag then kind = '蓝光来源'
    elseif fullhd and not eight then kind = '高清保真'
    elseif fullhd and bits <= 0 then kind = '高清 · 码率未知'
    elseif fullhd then kind = '常规高清'
    elseif w <= 1280 and h <= 720 then kind = '中低分辨率' end
    return quality, bits, origin, preserve, kind, fullhd, eight and valid
end

local function make(v, s, provisional)
    local selected, tier, sr = s.mode, s.tier, s.sr
    local deint_active = get('deinterlace-active', false)
    local interlaced = deint_active or get('video-frame-info/interlaced', false)
    local osd = get('osd-dimensions', {})
    local outw = (osd.w or 0) - (osd.ml or 0) - (osd.mr or 0)
    local outh = (osd.h or 0) - (osd.mt or 0) - (osd.mb or 0)
    local w, h = positive(v['crop-w'], v.w), positive(v['crop-h'], v.h)
    if not w or not h or math.min(outw, outh, w, h) <= 0 then return end
    -- video-params already includes the user rotation override.
    local rotated = (v.rotate or 0) % 180 ~= 0
    local x, y = outw / w, outh / h
    if rotated then x, y = outw / h, outh / w end
    local r, largest = math.min(x, y), math.max(x, y)
    local up, down = r > 1.001, largest < 0.999
    local native = r >= 0.999 and largest <= 1.001
    local phase = native and '点对点' or (up and '放大' or (down and '缩小' or '适配'))
    local fmt = v['hw-pixelformat'] or v.pixelformat or ''
    local subsampled = fmt == 'nv12' or fmt == 'nv21' or fmt:match('^p0[01]')
        or fmt:find('420') or fmt:find('422') or fmt:match('^p2[012]')
    local track = get('current-tracks/video', {})
    local dv = v.colormatrix == 'dolbyvision' or (tonumber(track['dolby-vision-profile']) or 0) > 0
    local hdr = v.gamma == 'pq' or v.gamma == 'hlg' or dv
        or v.primaries == 'bt.2020' or v.primaries == 'display-p3' or v.primaries == 'dci-p3'
    local fps, speed = get('container-fps', 0), get('speed', 1)
    -- D3D11 can keep the interlaced input flag even after double-rate output.
    -- Auto alone is not evidence. Require the active filter AND its frame rate.
    local deint = interlaced and deint_active and get('deinterlace') ~= false
    local output_fps = deint and get('estimated-vf-fps', 0) or 0
    local fields = deint and fps > 0 and output_fps >= fps*1.75 and output_fps <= fps*2.25
    local rate = fps * (deint and 2 or 1) * speed
    local marker, disc, bdtag = identify(track)
    local anime = selected == 'anime' or (selected == 'auto' and marker)
    local quality, avg, origin, preserve, kind, fullhd, repairable = classify(w, h, fps, fmt, track, disc, bdtag)
    local compressed = quality == 'low' or quality == 'very-low'
    local p = {
        marked=marker, content=anime and '动漫' or '真人', quality=quality, average=avg,
        origin=origin, preserve=preserve, source=kind, fullhd=fullhd, sr=sr, motion=s.motion,
        repair_mode=s.repair, repair=false, selected=selected, active='clean', phase=phase, ratio=r, x=x, y=y, tier=tier,
        deint=deint, fields=fields, width=outw, height=outh, files={}, reason='', rate=rate, fps=fps, interlaced=interlaced,
        deband=false, auto_deband=false, chroma=subsampled and 'EWA Lanczos' or '无需重建',
        scaler=native and '原生像素' or (down and 'Hermite' or 'EWA LanczosSharp')
    }
    local function file(name) p.files[#p.files+1] = name end
    local function basic(text) p.reason = text return p end
    if hdr then
        p.protected = true
        local target = get('video-target-params/gamma')
        local pq = v.gamma == 'pq' and v.primaries == 'bt.2020' and not dv
        local sdr = target=='bt.1886' or target=='srgb' or (target or ''):match('^gamma[12]%.%d$')
        p.map_sdr = pq and sdr and get('current-vo')=='gpu-next' or false
        p.source_hdr = pq and target == 'pq' and get('video-target-params/primaries') == 'bt.2020'
        p.source = dv and 'Dolby Vision' or (v.gamma == 'hlg' and 'HLG'
            or (v.gamma == 'pq' and v.primaries == 'bt.2020' and 'HDR10' or 'HDR / 广色域'))
        if p.map_sdr then return basic('HDR10 → SDR') end
        return basic(p.source_hdr and 'HDR10 · 源元数据' or (p.source .. ' 保护'))
    end
    if rotated or v.colormatrix == 'rgb' or fmt:find('rgb') or fmt:find('gbr') or track.image then
        p.format_lock = true
        return basic('保留源格式')
    end
    local large = w > 1920 or h > 1088
    local twice = up and r >= 1.45 and not large
    p.enlarge = twice and not interlaced and rate >= 10 and rate <= 65
    p.can_mix = not interlaced and fps >= 10 and rate >= 10 and rate <= 65
    -- Fractional HD scaling (notably 1080p on a 1440p display). The zoom
    -- shader draws directly at the target size. Keep 2x models separate.
    p.can_zoom = s.ready.zoom and not large and not interlaced and w >= 1280
        and r >= 1.25 and largest < 1.45 and not compressed and rate >= 10 and rate <= 32
        and v.colormatrix == 'bt.709' and subsampled and true or false
    p.field_request = twice and interlaced and get('deinterlace') ~= false
        and fps*speed >= 5 and fps*speed <= 32.5
    p.field_sr = p.field_request and fields
    if interlaced then
        if get('deinterlace') == false then p.field_note = '反交错已关 · Ctrl+D 恢复自动'
        elseif not fields and p.field_request then
            p.field_note = sr == 'web' and '已选 FSRCNNX 16 · 确认倍帧后启用' or '未确认倍帧 · 暂用基础缩放'
        elseif fps*speed > 32.5 or fps*speed < 5 then p.field_note = '反交错后帧率超出范围' end
    end
    p.available_rtx = p.enlarge and get('hwdec-current') == 'd3d11va'
    p.hdr_available = not interlaced and v.gamma == 'bt.1886' and v.primaries == 'bt.709'
        and get('hwdec-current') == 'd3d11va' and get('video-target-params/gamma') == 'pq'

    if interlaced then p.ai_limit = '该模型仅支持原生逐行片源'
    elseif speed ~= 1 then p.ai_limit = '恢复原速后可用'
    elseif fps < 20 or fps > 25.1 then p.ai_limit = '适用于 20 至 25 fps 的电影与动画'
    elseif v.gamma ~= 'bt.1886' or v.primaries ~= 'bt.709' or v.colormatrix ~= 'bt.709'
        or v.colorlevels ~= 'limited' then p.ai_limit = '需要 BT.709 有限范围 SDR'
    elseif fmt ~= 'yuv420p' and fmt ~= 'nv12' and fmt ~= 'p010' and fmt ~= 'yuv420p10' then
        p.ai_limit = '需要 4∶2∶0 片源'
    elseif (w ~= 1920 and w ~= 1280) or h < w/2.8 or h > w*9/16 or w ~= v.w or h ~= v.h or h%2 ~= 0 then
        p.ai_limit = '适用于 720p 或 1080p 宽银幕'
    else
        p.rife_key = w == 1920 and 'hd' or 'sd'
        p.can_span = w == 1280 and h == 720 and twice
    end
    if s.compare then p.compare=true return basic('原片对照') end
    if interlaced and not fields then
        return basic(get('deinterlace') == false and '反交错已关' or '等待场率确认')
    end
    if tier >= 2 then
        if not s.block then
            p.economy = true
            if up then p.scaler = '双线性' end
            if subsampled then p.chroma = '双线性' end
        end
        return basic('负载保护 · 基础缩放')
    end
    local want_rife = s.motion == 'rife' or s.motion == 'queue'
    local rife = want_rife and p.rife_key and s.ready[p.rife_key] and not s.block
    if rife then
        p.ai, p.engine, rate = 'rife', p.rife_key, rate * 2
        p.rate, p.model = rate, w == 1920 and 'RIFE 4.6' or 'RIFE 4.15 Lite'
    end
    p.smooth = s.motion == 'mix' and p.can_mix
    if not rife and tier == 0 and not s.block then
        if sr == 'span' and p.can_span and s.ready.span then
            p.ai, p.engine, p.active, p.chroma = 'span', 'span', 'span', '4∶4∶4 · 10 bit'
            p.scaler = 'SPAN ×2' .. (r > 2.001 and ' + EWA' or (r < 1.999 and ' + Hermite' or ''))
            return basic('AnimeJaNai 3.1')
        end
        if s.rtx_hdr and p.hdr_available then
            p.active, p.chroma = 'rtxhdr', 'D3D11 视频处理器'
            p.vpp = 'nvidia-true-hdr=yes'
            if twice and sr ~= 'off' then
                p.vpp = 'scale=2:scaling-mode=nvidia:' .. p.vpp
                p.scaler = 'RTX VSR ×2'
            end
            return basic('RTX 视频 HDR')
        end
        if sr == 'rtx' and p.available_rtx then
            p.active, p.scaler, p.chroma = 'rtx', 'RTX VSR ×2', 'D3D11 视频处理器'
            p.vpp = 'scale=2:scaling-mode=nvidia'
            return basic('RTX 视频超分')
        end
    end

    -- Correction is independent of the super-resolution switch. Restrict the
    -- automatic pass to likely compressed SDR and unprotected, small sources.
    local light = rate > 32 or tier > 0 or deint or rate < 10
    local route = sr == 'off' and (s.restore_sr or 'auto') or sr
    local auto = route == 'auto' or route == 'span' or route == 'rtx'
    local id = 'clean'
    p.repairable = repairable and not interlaced and not rife and rate >= 10 and rate <= 32
    if p.repairable and tier == 0 then
        local candidate = not preserve and not down and (compressed or (h <= 576 and not bdtag))
        p.repair = s.repair == 'on' or (s.repair == 'auto' and candidate and route ~= 'lines')
        if p.repair then
            p.keep_texture = not anime and h > 576
            file('repair.glsl')
        end
    end
    if not rife and tier == 0 and s.deband ~= nil then p.deband = s.deband end
    if s.deband == nil and auto and tier == 0 and compressed and p.repairable and not down then
        p.deband, p.auto_deband = true, true
        p.band = anime and 'animation' or (h > 576 and 'live' or 'sd')
    end
    if p.field_sr then
        if tier > 0 then id = 'lite'
        elseif route == 'web' then id = 'web'
        else id = compressed and 'lite' or 'compact' end
    elseif p.enlarge then
        if rife then
            if tier == 0 then
                if not anime or (fullhd and preserve) then id = 'lite'
                elseif w <= 1280 and not compressed then id = 'art'
                else id = 'anime' end
            end
        elseif tier == 1 then
            if rate <= 32 and anime and not preserve then id = 'anime'
            elseif rate <= 32 and not compressed and not p.smooth then id = 'compact'
            else id = 'lite' end
        elseif not auto then id = route
        elseif rate > 32 then
            id = anime and not preserve and 'anime' or (compressed and 'lite' or 'compact')
        elseif anime then
            if compressed and p.repair then id = 'animation_dn'
            elseif preserve then id = 'web'
            else id = 'anime' end
        elseif compressed then
            id = quality == 'very-low' and p.repair and 'denoise' or 'film'
        else id = 'web' end
    elseif p.can_zoom and route == 'auto' and tier == 0 and not rife and not p.smooth and not p.repair then
        id = 'zoom'
    end

    -- At 160 Hz v-sync leaves 6.25 ms per refresh. Blend frames from a
    -- cheaper reconstruction instead of missing deadlines at high refresh.
    local paced = p.smooth and auto and tier == 0 and get('display-fps', 0) >= 100
        and (outw*outh >= 2560*1440 or w*h >= 1920*800)
    if paced and id == 'web' then id = 'compact' end

    -- No stronger noise removal, extra motion or HDR conversion on promotion.
    -- Treat inferred frames and driver work as unmeasured GPU costs.
    local opportunity
    if sr == 'auto' and tier == 0 and speed == 1 and not p.smooth and not rife then
        if rate > 25.1 and rate <= 32 and (id == 'film' or id == 'anime') then
            opportunity = 'normal'
        elseif rate > 32 and rate <= 65 and not compressed and (id == 'compact' or id == 'anime') then
            opportunity = 'fast'
        end
    end
    local boosted = opportunity ~= nil and s.boost == opportunity
    p.can_boost = not boosted and opportunity or false
    p.boosted = boosted
    if boosted and opportunity == 'fast' then
        if id == 'compact' then id = 'web' end
        light = false
    end
    if provisional then
        id, p.can_boost, p.boosted = 'lite', false, false
    end
    local prefer_cfl = id ~= 'art' and id ~= 'lines' and id ~= 'clean'
    if sr == 'off' then id = 'clean' end
    local top = not paced and rate > 0 and (rate <= 25.1 or boosted)
    -- LUMA precedes CHROMA. MAIN hooks consume the combined image.
    if id == 'film' then
        local n = paced and 32 or (top and 128 or 64)
        file(('nnedi3-nns%d-win8x4.hook'):format(n))
        p.scaler, p.reason = 'NNEDI3 · ' .. n, compressed and '柔和放大' or '插值放大'
    elseif id == 'compact' then
        file('FSRCNNX_x2_8-0-4-1.glsl')
        p.scaler, p.reason = 'FSRCNNX · 8', fields and '反交错后放大' or (paced and '高刷平滑' or '高帧率放大')
    elseif id == 'web' then
        file('FSRCNNX_x2_16-0-4-1.glsl')
        p.scaler, p.reason = 'FSRCNNX · 16', fields and '反交错后放大' or (preserve and '保留细节' or '细节放大')
    elseif id == 'denoise' then
        file('ArtCNN_C4F16_DN.glsl')
        p.scaler, p.reason = 'ArtCNN · DN', '压缩修复'
    elseif id == 'art' then
        file('ArtCNN_C4F16.glsl')
        p.scaler, p.reason = 'ArtCNN · C4F16', '中性放大'
    elseif id == 'zoom' then
        file('ravu-zoom-ar-r3.hook')
        p.scaler, p.reason = 'RAVU Zoom · R3', '按显示尺寸放大'
    elseif id == 'lite' then
        file('ravu-lite-ar-r3.hook')
        p.scaler, p.reason = 'RAVU Lite · R3', fields and '反交错后放大' or '轻量放大'
    end
    if subsampled and rate <= 65 and w <= 4096 and h <= 2304 then
        local method = s.chroma
        if tier > 0 or rife or (light and method == 'auto') then method = 'lite'
        elseif method == 'auto' then
            method = prefer_cfl and 'cfl' or 'krig'
        end
        if method == 'lite' then
            file('CfL_Prediction_Lite.glsl')
            p.chroma = 'CfL Lite'
        elseif method == 'cfl' then
            file('CfL_Prediction_RT.glsl')
            p.chroma = 'CfL Prediction'
        elseif method == 'krig' then
            file('KrigBilateral.glsl')
            p.chroma = 'KrigBilateral'
        end
    end
    if id == 'animation_dn' then
        file('Anime4K_Upscale_Denoise_CNN_x2_VL.glsl')
        p.scaler, p.reason = 'Anime4K · Denoise VL', '压缩修复'
    elseif id == 'anime' then
        local size = light and 'L' or (top and 'UL' or 'VL')
        file('Anime4K_Upscale_CNN_x2_' .. size .. '.glsl')
        p.scaler, p.reason = 'Anime4K · CNN ' .. size, '动画线条'
    elseif id == 'lines' then
        file('Anime4K_Clamp_Highlights.glsl')
        local size = light and 'M' or 'VL'
        file('Anime4K_Restore_CNN_Soft_' .. size .. '.glsl')
        file('Anime4K_Upscale_CNN_x2_' .. size .. '.glsl')
        p.scaler, p.reason = 'Anime4K · Soft ' .. size, compressed and '压缩修复' or '柔和修复'
    elseif id == 'clean' then
        if down and largest <= 0.95 and not light and w <= 4096 and h <= 2304 then
            file('kSSIM_dscale_md.glsl')
            id, p.scaler = 'ssim', 'Hermite + kSSIM'
        elseif #p.files > 0 then id = 'chroma' end
        if deint then p.reason = '隔行转逐行'
        elseif down then p.reason = '窗口缩小'
        elseif native then p.reason = '原生分辨率'
        elseif sr == 'off' then p.reason = '仅基础放大'
        elseif rate > 32 then p.reason = '高帧率'
        else p.reason = '匹配显示区域' end
    end
    p.spatial = id
    if sr ~= 'auto' and sr ~= 'off' and sr ~= id then p.waiting_sr = true end
    if rife then
        p.active, p.reason = 'rife', p.model .. ' ×2'
    else
        p.active = id
    end
    if tier > 0 then p.reason = '负载保护 · 轻量' end
    if boosted then
        p.reason = '余量充足 · 已升档'
    end
    return p
end

return make
