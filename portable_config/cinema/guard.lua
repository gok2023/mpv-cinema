-- Sample completed playback intervals. Avoid counting compilation, rebuffer,
-- seek and filter reinitialization against the sustained frame budget.
local mp = require 'mp'
local function get(k, d) return mp.get_property_native(k, d) end

return function(controller)
    local last, warm_until, good, bad, failed, overload
    local function reset()
        last, good, bad, failed, overload = nil, 0, 0, 0, 0
    end
    local function settle()
        reset()
        warm_until = mp.get_time() + 2.5
    end
    settle()
    mp.register_event('seek', settle)
    mp.register_event('playback-restart', settle)
    for _, key in ipairs({'pause', 'paused-for-cache', 'speed'}) do
        mp.observe_property(key, 'native', settle)
    end
    mp.add_periodic_timer(2, function()
        local p = controller.current()
        local now = mp.get_time()
        if not p or p.protected or p.format_lock or p.compare or p.tier >= 2
            or (p.active == 'clean' and not p.deband and not p.smooth)
            or get('pause') or get('seeking') or get('paused-for-cache') or get('speed', 1) ~= 1
            or now < warm_until then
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
        last = {clock=now, pos=pt, drops=drops, late=late, mistimed=mistimed}
        if not before then return end
        local dt, advance, delta = now-before.clock, pt-before.pos, drops-before.drops
        if dt < 1.4 or dt > 3.1 or advance < 0 or advance > dt+1.2 or delta < 0 then
            reset()
            return
        end
        local sync = math.abs(get('avsync', 0))
        if p.ai then failed = controller.confirmed(p) and 0 or failed + 1 end
        -- vo-passes covers drawing, not the decoder, TensorRT or the driver's VPP.
        local n, ms, peak = 0, 0, 0
        if p.can_boost or not (p.ai or p.vpp) then
            for _, pass in ipairs(get('vo-passes', {}).fresh or {}) do
                ms = ms + (pass.avg or 0)/1e6
                peak = peak + (pass.peak or pass.avg or 0)/1e6
                if (pass.avg or 0) > 0 then n = math.max(n, pass.count or 0) end
            end
        end
        local load = ms * p.rate / 1000
        local stalled = p.ai and (sync > 0.120 or (advance < dt*0.70 and delta > 0))
        -- Timing errors and delayed vsyncs can accumulate while VO drop
        -- counters stay at zero. Ignore isolated misses at mode changes.
        local late_frames = late-before.late
        local timing = mistimed-before.mistimed
        local misses = display_sync and (late_frames >= math.max(6,dt*get('display-fps',60)*0.035)
            or (timing >= 4 and late_frames >= 3))
        bad = (delta >= 3 or stalled or misses) and bad + 1 or 0
        -- Avoid proactive downgrades just because the GPU has downclocked.
        overload = (load > 0.95 and n >= 48 and delta > 0) and overload + 1 or 0
        -- Promotion is a trial. Undo it before stepping down from the proven
        -- baseline. Never escalate again after a failed trial in the same file.
        if p.boosted and (delta >= 2 or sync > 0.080 or (load > 0.78 and n >= 32)) then
            settle()
            controller.lower(p, false)
            return
        end
        if failed >= 2 or bad >= 2 or overload >= 3 then
            local invalid = failed >= 2
            settle()
            controller.lower(p, invalid)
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
        if p.can_boost and delta == 0 and advance > dt*0.94 and sync <= 0.030
            and n >= 48 and load > 0 and load < cap and peak*p.rate/1000 < worst then
            good = good+1
        else
            good = 0
        end
        if good >= (fast and 6 or 4) then
            settle()
            controller.raise(p.can_boost)
        end
    end)
    return settle
end
