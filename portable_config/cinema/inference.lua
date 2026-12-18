-- Local-only TensorRT engines. The portable runtime is loaded on demand.
-- No global Python paths, no background server, no per-title engine builds.
local mp = require 'mp'
local utils = require 'mp.utils'
local root = mp.command_native({'expand-path', '~~/runtime-ai/'})
local script = mp.command_native({'expand-path', '~~/cinema/infer.vpy'})
local vs = utils.join_path(root, 'Lib/site-packages/vapoursynth/vsscript.dll')
local engines = {
    span='performance-1280x720.engine', hd='rife-1920x1088.engine',
    sd='rife_v4.15_lite-1280x736.engine'
}
local ready, running = false, nil
local ai = {}

local function exists(path)
    local f = utils.file_info(path)
    return f and f.is_file and f.size > 0
end

function ai.available(key)
    if not engines[key] or not exists(script) or not exists(vs) then return false end
    for _, file in ipairs({'python.exe', 'python3.dll', 'python314.dll', 'python314._pth',
            'runtime/vstrt.dll', 'runtime/vsmlrt-cuda/nvinfer_10.dll', 'runtime/' .. engines[key]}) do
        if not exists(utils.join_path(root, file)) then return false end
    end
    return true
end

function ai.stop()
    if not running then return end
    running = nil
    for _, f in ipairs(mp.get_property_native('vf', {})) do
        if f.label == 'cinema_ai' then
            mp.commandv('vf', 'remove', '@cinema_ai')
            break
        end
    end
end

function ai.start(mode, key)
    if running == mode then return end
    if not ai.available(key) then return '本地 AI 组件不完整' end
    if not ready then
        -- Load by absolute filename. mpv later requests the same VSScript.dll
        -- by basename. The wildcard loads the DLL without calling an entry point.
        local ok, result = pcall(package.loadlib, vs, '*')
        if not ok or not result then return '无法加载便携 VapourSynth' end
        ready = true
    end
    local spec = '@cinema_ai:vapoursynth=file=~~/cinema/infer.vpy'
        .. ':buffered-frames=6:concurrent-frames=2:user-data=' .. mode
    if not mp.commandv('vf', 'add', spec) then return '无法启动推理滤镜' end
    running = mode
end

function ai.confirmed(p)
    if p.ai == 'span' then
        return mp.get_property_number('video-out-params/w') == 2560
            and mp.get_property_number('video-out-params/h') == 1440
    end
    local actual = mp.get_property_number('estimated-vf-fps')
    return actual and actual > p.rate * 0.85 and actual < p.rate * 1.15
end

return ai
