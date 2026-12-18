-- Classify the decoded picture, not the output of our own D3D11 video processor.
local mp = require 'mp'
local function get(key, default) return mp.get_property_native(key, default) end
local function positive(x, fallback) return x and x > 0 and x or fallback end

local function marked_anime()
    local title = (mp.get_property('media-title', '') .. ' ' .. mp.get_property('metadata/genre', '')):lower()
    return title:find('动漫') or title:find('番剧') or title:find('动画')
        or title:find('%f[%a]anime%f[%A]') or title:find('%f[%a]animation%f[%A]')
end

-- Read the declared stream average when possible. The entire file size is
-- only an upper bound (audio, attachments and other tracks are included).
-- Never treat a dark scene's momentary bitrate as a source-quality change.
local function classify(w, h, fps, fmt)
    local eight = fmt == 'nv12' or fmt == 'nv21' or fmt:match('^yuvj?420p$') ~= nil
    local track = get('current-tracks/video', {})
    local bits = tonumber(track['demux-bitrate']) or 0
    local duration, size = get('duration', 0), get('file-size', 0)
    if bits <= 0 and duration >= 5 and size > 0 then bits = size * 8 / duration end
    local codec = (track.codec or get('video-format') or ''):lower()
    local factor = ({av1=0.55, hevc=0.65, vp9=0.72, mpeg2video=1.5})[codec] or 1
    if not eight or bits <= 0 or fps < 10 or fps > 65 or h < 360 or h > 1080 or w > 1920 then
        return 'unknown', bits
    end
    local reference = 3000000 * factor * math.sqrt((w*h)/(1920*1080) * fps/24)
    if bits < reference * 0.55 then return 'very-low', bits end
    if bits < reference then return 'low', bits end
    return 'normal', bits
end

local function make(v, settings)
    local selected, tier = settings.mode, settings.tier
    local forced_deband = settings.deband
    local interlaced = get('video-frame-info/interlaced', false)
    local osd = get('osd-dimensions', {})
    local outw = (osd.w or 0) - (osd.ml or 0) - (osd.mr or 0)
    local outh = (osd.h or 0) - (osd.mt or 0) - (osd.mb or 0)
    local w, h = positive(v['crop-w'], v.w), positive(v['crop-h'], v.h)
    if not w or not h or math.min(outw, outh, w, h) <= 0 then return end
    local rotated = ((v.rotate or 0) + get('video-rotate', 0)) % 180 ~= 0
    local x, y = outw / w, outh / h
    if rotated then x, y = outw / h, outh / w end
    local r, largest = math.min(x, y), math.max(x, y)
    local up, down = r > 1.001, largest < 0.999
    local native = r >= 0.999 and largest <= 1.001
    local phase = native and '点对点' or (up and '放大' or (down and '缩小' or '适配'))
    local fmt = v['hw-pixelformat'] or v.pixelformat or ''
    local subsampled = fmt == 'nv12' or fmt == 'nv21' or fmt:match('^p0[01]')
        or fmt:find('420') or fmt:find('422') or fmt:match('^p2[012]')
    local hdr = v.gamma == 'pq' or v.gamma == 'hlg' or v['dolby-vision']
        or v.primaries == 'bt.2020' or v.primaries == 'display-p3' or v.primaries == 'dci-p3'
    local fps = get('container-fps', 0)
    local deint = interlaced and get('deinterlace') ~= false
    local rate = fps * (deint and 2 or 1) * get('speed', 1)
    local auto = selected == 'auto' or selected == 'anime' or selected == 'film'
    local anime = selected == 'anime' or (selected == 'auto' and not not marked_anime())
    local quality, avg = classify(w, h, fps, fmt)
    local compressed = quality == 'low' or quality == 'very-low'
    local p = {
        auto=auto, content=anime and '动漫' or '真人', quality=quality, average=avg,
        selected=selected, active='clean', phase=phase, ratio=r, x=x, y=y, tier=tier,
        width=outw, height=outh, files={}, reason='', rate=rate, interlaced=interlaced,
        deband=forced_deband == true, auto_deband=false, chroma=subsampled and 'EWA Lanczos' or '无需重建',
        scaler=native and '原生像素' or (down and 'Hermite' or 'EWA LanczosSharp')
    }
    local function file(name) p.files[#p.files+1] = name end
    local function basic(text)
        p.reason = text
        return p
    end

    if hdr then
        p.protected, p.deband = true, false
        -- Only request source metadata for a PQ -> PQ chain on an HDR output.
        -- Leave HLG, Dolby Vision and SDR displays to the standard color manager.
        p.source_hdr = v.gamma == 'pq' and v.primaries == 'bt.2020' and not v['dolby-vision']
            and get('video-target-params/gamma') == 'pq' and get('video-target-params/primaries') == 'bt.2020'
        return basic(p.source_hdr and 'HDR10 · 源元数据' or 'HDR / 广色域保护')
    end
    if tier >= 2 then
        p.deband = false
        return basic('负载保护 · 基础缩放')
    end
    if rotated or v.colormatrix == 'rgb' or fmt:find('rgb') or fmt:find('gbr')
        or get('current-tracks/video/image') then return basic('保留源格式') end

    local large = w > 1920 or h > 1080
    local light = rate > 32 or tier > 0 or deint or rate < 10
    local twice = up and r >= 1.45 and not large
    -- Opt-in, prebuilt paths. No extra neural scaler on interpolated frames.
    local compatible = not interlaced and v.gamma == 'bt.1886' and v.primaries == 'bt.709'
        and v.colormatrix == 'bt.709' and v.colorlevels == 'limited'
        and (fmt == 'yuv420p' or fmt == 'nv12' or fmt == 'p010' or fmt == 'yuv420p10')
        and w == v.w and h == v.h and w % 2 == 0 and h % 2 == 0
        and get('speed', 1) == 1 and fps >= 20 and fps <= 25.1 and not large
    if compatible and (w == 1920 or w == 1280) and h >= w / 2.8 and h <= w * 9/16 then
        p.rife_key = w == 1920 and 'hd' or 'sd'
        p.can_span = w == 1280 and h == 720 and twice
        if settings.ai == 'rife' or (settings.ai == 'span' and p.can_span) then
            p.ai, p.active, p.auto, p.deband = settings.ai, settings.ai, false, false
            if p.ai == 'span' then
                p.engine, p.chroma = 'span', '4:4:4 · 10 bit'
                p.scaler = 'SPAN ×2' .. (r > 2.001 and ' + EWA' or (r < 1.999 and ' + Hermite' or ''))
                return basic('AnimeJaNai 3.1')
            end
            p.engine, p.rate = p.rife_key, rate * 2
            return basic(w == 1920 and 'RIFE 4.6 ×2' or 'RIFE 4.15 Lite ×2')
        end
    end
    -- RTX Video HDR is an explicit, per-item creative effect. It has a
    -- separate RGB10 output path and never feeds SDR luma/chroma shaders.
    p.hdr_available = not interlaced and v.gamma == 'bt.1886' and v.primaries == 'bt.709'
        and get('hwdec-current') == 'd3d11va' and get('video-target-params/gamma') == 'pq'
    if settings.rtx_hdr and p.hdr_available then
        p.deband = false
        p.active, p.chroma = 'rtxhdr', 'D3D11 视频处理器'
        p.vpp = 'nvidia-true-hdr=yes'
        if twice then
            p.vpp = 'scale=2:scaling-mode=nvidia:' .. p.vpp
            p.scaler = 'RTX VSR ×2'
        end
        return basic('RTX 视频 HDR')
    end
    if selected == 'clean' then
        p.deband = forced_deband == true
        return basic('原片对照')
    end
    -- A higher compression ratio justifies a gentle, reversible correction.
    -- Preserve grain on higher-rate and 10-bit sources. Avoid extra work at 1:1.
    if forced_deband == nil and auto and tier == 0 and compressed and not deint
        and up and rate <= 32 then
        p.deband, p.auto_deband = true, true
        p.band = anime and (quality == 'very-low' and 'animation-low' or 'animation') or 'live'
    end
    local manual = not auto
    local id = 'clean'
    if twice and not interlaced and rate >= 10 and rate <= 65 then
        if manual then id = selected
        elseif rate <= 32 then
            if anime then
                id = (compressed or h <= 576) and 'lines' or 'anime'
            elseif compressed or (w <= 1280 and h <= 720) then id = 'web'
            else id = 'film' end
        end
    end
    if tier > 0 and id == 'web' then id = 'clean' end
    if tier > 0 and id == 'lines' then id = 'anime' end
    if tier > 0 and id == 'rtx' then id = 'clean' end
    p.can_boost = auto and tier == 0 and rate > 25.1 and rate <= 32
        and (id == 'film' or id == 'anime') and not settings.boost
    local top = rate > 0 and (rate <= 25.1 or settings.boost)
    if id == 'rtx' then
        if get('hwdec-current') ~= 'd3d11va' then return basic('RTX 需原生 D3D11 硬解') end
        p.active, p.scaler = 'rtx', 'RTX VSR ×2'
        p.reason, p.vpp = 'NVIDIA 视频处理器', 'scale=2:scaling-mode=nvidia'
        return p
    end

    -- Keep the hook order LUMA -> CHROMA -> MAIN -> POSTKERNEL. A single
    -- luma prescaler is enough, even when libplacebo must finish the resize.
    if id == 'film' then
        local n = (tier > 0 or rate > 32) and 32 or (top and 128 or 64)
        file(('nnedi3-nns%d-win8x4.hook'):format(n))
        p.scaler, p.reason = 'NNEDI3 · ' .. n, '高清细节'
    elseif id == 'web' then
        file('FSRCNNX_x2_16-0-4-1.glsl')
        p.scaler = 'FSRCNNX · 16'
        p.reason = compressed and '低码率放大' or '细节放大'
    end
    if subsampled and rate <= 65 and w <= 4096 and h <= 2304 then
        local method = settings.chroma
        if tier > 0 or (light and method == 'auto') then method = 'lite'
        elseif method == 'auto' then
            method = (id == 'film' or id == 'web') and 'cfl' or 'krig'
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
    if id == 'anime' then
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
        elseif up and r >= 1.08 and rate <= 65 and tier == 0 then
            file('QCOM_SGEDS_ms_RT.glsl')
            id, p.scaler = 'edge', 'EWA + SGEDS'
        elseif #p.files > 0 then id = 'chroma' end
        if deint then p.reason = '隔行转逐行'
        elseif rate > 32 then p.reason = '高帧率'
        elseif down then p.reason = '窗口缩小'
        elseif native then p.reason = '原生分辨率'
        elseif large then p.reason = '高分辨率'
        else p.reason = '匹配显示区域' end
        if manual then p.reason = '待用 · ' .. p.reason end
    end
    if tier > 0 then p.reason = '负载保护 · 轻量' end
    if settings.boost and tier == 0 and rate > 25.1 and (id == 'film' or id == 'anime') then
        p.reason = '余量充足 · 已升档'
    end
    p.active = id
    return p
end

return make
