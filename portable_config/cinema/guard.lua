-- Sample completed playback intervals. Avoid counting compilation, rebuffer,
-- seek and filter reinitialization against the sustained frame budget.
local mp = require 'mp'
local function get(k, d) return mp.get_property_native(k, d) end

-- Compile costly or speculative shaders off the playback thread. gpu-next reads newly
-- cached passes on demand. No film frame, URL, IPC endpoint or playlist ever
-- goes to the short-lived helper. No scripts or user config are loaded there.
local compiled, job = {}, nil
local function prepared(candidate, refresh)
    if not candidate then return false end
    if not get('gpu-shader-cache') or get('current-vo')~='gpu-next'
        or get('current-gpu-context')~='d3d11' then return not candidate.boosted end
    -- Two-plane D3D11 surfaces and three-plane software frames compile
    -- different kernels. Only pass our fixed pixel-format names to lavfi.
    local pix = get('video-params/hw-pixelformat') or get('video-params/pixelformat')
    local fmt = ({nv12='nv12', p010='p010le', yuv420p10='yuv420p10le'})[pix] or 'yuv420p'
    if candidate.ai=='rife' then
        fmt = (pix=='p010' or pix=='yuv420p10') and 'yuv420p10le' or 'yuv420p'
    end
    local id = fmt..'|'..table.concat(candidate.files,'|') .. (candidate.deband and '+band' or '')
    if compiled[id] ~= nil then return compiled[id] end
    if job then return nil end
    local function path(p) return mp.command_native({'expand-path', p}) end
    local cache = get('gpu-shader-cache-dir','')
    local args = {
        path('~~exe_dir/mpv.exe'), '--no-config', '--no-load-scripts', '--no-osc', '--no-terminal',
        '--no-audio', '--no-sub', '--no-media-controls', '--stop-screensaver=no', '--no-icc-cache',
        '--no-save-watch-history', '--no-save-position-on-quit', '--no-resume-playback',
        '--priority=belownormal', '--profile=high-quality', '--vo=gpu-next', '--gpu-api=d3d11',
        '--gpu-context=d3d11', '--d3d11-output-mode=composition', '--d3d11-composition-size=640x360',
        '--d3d11-sync-interval=0', '--gpu-shader-cache=yes',
        '--gpu-shader-cache-dir='..path(cache ~= '' and cache or '~~cache/'),
        '--scale=ewa_lanczossharp', '--scale-antiring=0.6', '--cscale=ewa_lanczos',
        '--cscale-antiring=0.7', '--dscale=hermite', '--frames=2',
        candidate.deband and '--deband=yes' or '--deband=no',
        candidate.spatial=='film' and '--scaler-resizes-only=no' or '--scaler-resizes-only=yes',
    }
    if candidate.repair then
        args[#args+1] = '--glsl-shader-opts=repair/preserve_texture='..(candidate.keep_texture and '1' or '0')
    end
    for _, file in ipairs(candidate.files) do
        local dir = file == 'repair.glsl' and '~~/cinema/' or '~~/shaders/'
        args[#args+1] = '--glsl-shaders-append='..path(dir..file)
    end
    args[#args+1] = 'av://lavfi:color=c=black:s=320x180:r=24:d=0.25,format='..fmt..','
        ..'setparams=range=tv:color_primaries=bt709:color_trc=bt709:colorspace=bt709'
    local token = {}
    job = token
    local function finish(ok)
        if job ~= token then return end
        token.timeout:kill()
        compiled[id] = ok
        job = nil
        refresh()
    end
    token.request = mp.command_native_async({name='subprocess',args=args,playback_only=true},
        function(ok,result)
            finish(ok and result and result.status == 0 or false)
        end)
    token.timeout = mp.add_timeout(candidate.boosted and 12 or 45,function()
        if job == token then
            mp.abort_async_command(token.request)
            finish(false)
        end
    end)
    return nil
end
mp.register_event('end-file',function()
    if job then job.timeout:kill() job=nil end
    for key, ok in pairs(compiled) do if not ok then compiled[key]=nil end end
end)

return function(controller)
    local last, warm_until, good, bad, failed, repeated
    local function reset()
        last, good, bad, failed, repeated = nil, 0, 0, 0, 0
    end
    local function settle()
        reset()
        warm_until = mp.get_time() + 2.5
    end
    settle()
    mp.register_event('seek', settle)
    mp.register_event('playback-restart', settle)
    for _, key in ipairs({'pause', 'paused-for-cache', 'speed', 'window-minimized', 'display-fps'}) do
        mp.observe_property(key, 'native', settle)
    end
    mp.add_periodic_timer(2, function()
        local p = controller.current()
        local now = mp.get_time()
        local speed = get('speed', 1)
        -- A fallback is still a live playback session. Keep sampling even
        -- with every enhancement off so temporary contention is reversible.
        if not p or p.protected or p.format_lock or p.compare
            or (not p.restore_after and not p.restoring and not p.smooth and not p.deband
                and p.active == 'clean')
            or get('pause') or get('seeking') or get('paused-for-cache') or get('window-minimized')
            or speed <= 0 or now < warm_until then
            reset()
            return
        end
        local pt = get('time-pos')
        if not pt then reset() return end
        local before = last
        local drops = get('frame-drop-count', 0) + get('decoder-frame-drop-count', 0)
        local display_sync = p.smooth and get('display-sync-active', false)
        local late = display_sync and get('vo-delayed-frame-count', 0) or 0
        local mistimed = display_sync and get('mistimed-frame-count', 0) or 0
        last = {clock=now, pos=pt, drops=drops, late=late, mistimed=mistimed, synced=display_sync}
        if not before then return end
        local dt, advance, delta = now-before.clock, pt-before.pos, drops-before.drops
        advance = advance / speed
        if dt < 1.4 or dt > 3.1 or advance < 0 or advance > dt+1.2 or delta < 0
            or before.synced ~= display_sync or late < before.late or mistimed < before.mistimed then
            reset()
            return
        end
        local sync = math.abs(get('avsync', 0))
        if p.ai then failed = controller.confirmed(p) and 0 or failed + 1 end
        -- vo-passes covers drawing, not the decoder, TensorRT or the driver's VPP.
        local n, ms, tail, longest = nil, 0, 0, 0
        if p.can_boost or p.boosted or p.restore_after or p.restoring then
            for _, pass in ipairs(get('vo-passes', {}).fresh or {}) do
                ms = ms + (pass.avg or 0)/1e6
                if (pass.avg or 0) > 0 then
                    n = math.min(n or math.huge,pass.count or 0)
                    if p.can_boost or p.restore_after then
                        -- Peaks of different passes rarely come from the same
                        -- frame. Bound one slow pass AND the sum of p95s.
                        local peak = pass.peak or pass.avg
                        local samples = pass.samples or {}
                        longest = math.max(longest,peak)
                        if #samples >= 48 then
                            table.sort(samples)
                            tail = tail + samples[math.ceil(#samples*0.95)]
                        else tail = tail + peak end
                    end
                end
            end
        end
        n = n or 0
        local load, pressure = ms*p.rate/1000, math.max(longest,tail)*p.rate/1e9
        local stalled = p.ai and (sync > 0.120 or (advance < dt*0.70 and delta > 0))
        -- Timing errors and delayed vsyncs can accumulate while VO drop
        -- counters stay at zero. Ignore isolated misses at mode changes.
        local late_frames = late-before.late
        local timing = mistimed-before.mistimed
        local misses = display_sync and (late_frames >= math.max(6,dt*get('display-fps',60)*0.035)
            or (timing >= 4 and late_frames >= 3))
        bad = (delta >= 3 or stalled or misses) and bad + 1 or 0
        -- A single skipped frame occasionally happens on healthy playback.
        -- Smaller misses in three consecutive windows still deserve action.
        repeated = delta > 0 and repeated + 1 or 0
        local unsafe = delta >= 2 or misses or sync > 0.080
        if (p.boosted and (unsafe or (load > 0.78 and n >= 32)))
            or (p.restoring and (unsafe or (delta > 0 and load > 0.90))) then
            settle()
            controller.lower(p, false)
            return
        end
        if p.tier < 2 and (failed >= 2 or bad >= 2 or repeated >= 3) then
            local invalid = failed >= 2
            settle()
            controller.lower(p, invalid)
            return
        end

        -- Restoration is one step at a time, with room for the next shader.
        -- Confirm a trial before considering another step. New stalls cause
        -- the controller to back off further on the next attempt.
        local steady = delta == 0 and advance > dt*0.94 and advance < dt*1.06
            and sync <= 0.030 and late_frames <= 1 and timing == 0
        if p.restoring or p.restore_after then
            local room = n >= 48 and load > 0 and load < 0.50 and pressure < 1.20
            good = steady and (p.restoring or room) and good+1 or 0
            if p.restoring and good >= 3 then
                settle()
                controller.confirm()
            elseif not p.restoring and good >= p.restore_after then
                settle()
                controller.restore()
            end
            return
        end
        -- Up to 32 fps we only increase the size of the same model. High
        -- frame rates can require a much costlier scaler, so require a long,
        -- stable interval with ample headroom even on the slowest frames.
        local fast = p.can_boost == 'fast'
        local cap, worst = 0.35, 0.72
        if fast then
            cap, worst = 0.095, 0.28
            if p.spatial == 'compact' then cap, worst = 0.15, 0.38 end
        end
        if p.can_boost and steady and n >= 48 and load > 0 and load < cap and pressure < worst then
            good = good+1
        else
            good = 0
        end
        local required = fast and 6 or 4
        if good >= required-2 then
            local next_plan = controller.candidate(p.can_boost)
            if not next_plan or not next_plan.boosted or not prepared(next_plan,controller.refresh) then return end
        end
        if good >= required then
            settle()
            controller.raise(p.can_boost)
        end
    end)
    return settle, prepared
end
