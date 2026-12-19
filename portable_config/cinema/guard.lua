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
        last = {clock=now, pos=pt, drops=drops}
        if not before then return end
        local dt, advance, delta = now-before.clock, pt-before.pos, drops-before.drops
        if dt < 1.4 or dt > 3.1 or advance < 0 or advance > dt+1.2 or delta < 0 then
            reset()
            return
        end
        local sync = math.abs(get('avsync', 0))
        if p.ai then failed = controller.confirmed(p) and 0 or failed + 1 end
        -- vo-passes covers drawing, not the decoder, TensorRT or the driver's VPP.
        local n, ms = 0, 0
        if p.can_boost or not (p.ai or p.vpp) then
            for _, pass in ipairs(get('vo-passes', {}).fresh or {}) do
                ms = ms + (pass.avg or 0)/1e6
                if (pass.avg or 0) > 0 then n = math.max(n, pass.count or 0) end
            end
        end
        local load = ms * p.rate / 1000
        local stalled = p.ai and (sync > 0.120 or (advance < dt*0.70 and delta > 0))
        bad = (delta >= 3 or stalled) and bad + 1 or 0
        -- Avoid proactive downgrades just because the GPU has downclocked.
        overload = (load > 0.95 and n >= 48 and delta > 0) and overload + 1 or 0
        if failed >= 2 or bad >= 2 or overload >= 3 then
            local invalid = failed >= 2
            settle()
            controller.lower(p, invalid)
            return
        end
        if p.can_boost and delta == 0 and advance > dt*0.9 and sync <= 0.035
            and n >= 48 and load > 0 and load < 0.42 then good = good+1 else good = 0 end
        if good >= 3 then
            settle()
            controller.raise(p)
        end
    end)
    return settle
end
