local mp = require 'mp'
local board = dofile(mp.find_config_file('cinema/board.lua'))
local panel = {}
local plan, act, current, box, page, idx, message, timeout
local format_notice = false
local shortcuts = {}
local chroma_names = {auto='自动',cfl='CfL',krig='Krig',lite='CfL Lite',native='EWA'}
local repair_names = {auto='自动',off='已关闭',on='已开启'}
local type_names = {auto='自动识别', film='电影与剧集', anime='动漫'}
local function rate(x)
    return x and x > 0 and ('%.3f'):format(x):gsub('0+$',''):gsub('%.$','') or '—'
end

local function size(w,h,fields)
    if w==3840 and h==2160 then return '4K' end
    if w*9==h*16 then return h .. (fields and 'i' or 'p') end
    return ('%d×%d'):format(w,h)
end

local function model(id,p)
    local v = mp.get_property_native('video-params',{})
    local deint = mp.get_property_native('deinterlace') ~= false
    local lock = p.protected or p.format_lock
    local data = {items={}}
    local function header(title,detail,parent)
        data.title, data.desc, data.parent = title,detail,parent
    end
    local function row(title,note,action,value,key,on,block)
        local r = {title=title,note=block or note,action=action,arg=value,key=key,
                   active=on and not block,disabled=block}
        data.items[#data.items+1] = r
        return r
    end
    local function link(title,note,sub,value,live,block)
        local r = row(title,note,nil,nil,nil,false,block)
        r.page,r.value,r.live = sub,value,live
    end
    local mode = p.selected == 'auto' and ('自动 · '..p.content) or type_names[p.selected]
    local ai_limit = p.ai_limit or (not p.rife_ready and '请在 Lllllvlv 的播放器管理中安装 AI 组件' or nil)
    local function limited(test,text) if test then return text end end
    if id == 'main' then
        header('画质与动态',p.explain)
        data.status = p.summary
        data.caution = p.blocked or p.tier>0 and not p.restoring
        data.format = size(v.w or 0,v.h or 0,p.interlaced)
        if p.phase~='点对点' then data.format=data.format..'  →  '..size(p.width,p.height) end
        local why = p.selected=='auto' and '类型不对时，按 F3 选真人，F4 选动漫'
            or '本次连播沿用这个选择，按 F1 恢复自动'
        link('影片类型',why,'type',mode)
        if lock then
            if p.map_sdr then
                link('HDR 转 SDR 映射','调整高光与暗部的呈现，仅本集有效','curve',p.curve_label,p.curve~='default')
                if p.curve and p.curve~='default' then
                    row(p.curve_compare and '恢复已选映射' or '对照原映射','切换播放器原有映射与本集选择','compare',nil,'F2',p.curve_compare)
                end
            end
            if p.motion=='queue' then
                row('关闭连播补帧','本集已跳过，下一集仍会自动判断','motion','original','Ctrl+F8')
            end
            row('播放信息','查看片源、画面输出和播放状态','info',nil,'F9')
            return data
        end
        local clarity = p.sr=='auto' and '自动增强' or '手动选择'
        local detail = '按画面大小和播放流畅度自动调整'
        if p.compare then clarity,detail='对照中','按 F2 回到之前的画质'
        elseif p.sr_state=='off' then clarity,detail='已关闭','保留基础缩放，补帧设置不变'
        elseif p.sr_state=='waiting' then clarity,detail='待用',p.sr_detail
        elseif p.waiting_sr then clarity,detail='自动增强','指定方案暂不可用，当前已自动匹配'
        elseif p.tier>0 then clarity='轻量增强'
        elseif p.vpp then clarity='已请求驱动增强' end
        link('画面清晰度',detail,'scale',clarity,p.sr_state=='on')
        local motion = '原始帧率'
        detail='保持原作节奏，喜欢更顺滑时可开启补帧'
        if p.ai=='rife' then
            motion = p.motion=='queue' and '连播补帧' or '本集补帧'
            detail='运动更连贯，遇到快切时可能出现残影'
        elseif p.smooth then motion,detail='轻柔平滑','减轻镜头横移时的抖动'
        elseif p.motion=='queue' then motion,detail='连播待用','本集暂不补帧，下一集自动判断'
        elseif p.motion~='original' and not p.compare then detail='当前条件不适合，已保留原始帧率' end
        link('运动流畅度',detail,'motion',motion,p.ai=='rife' or p.smooth)
        local custom = p.adjusted or p.repair_mode~='auto' or p.manual_band or p.preferred~='auto' or p.rtx_request or not deint
        link('画质细调','调整明暗与色彩、片源修复和隔行处理','tune',custom and '自定义' or '自动')
        row(p.compare and '恢复已选画质' or '原片对照',p.compare and '还原之前的画面与动态设置' or
            '暂时关闭增强，再按一次恢复','compare',nil,'F2',p.compare)
        row('播放信息','查看实际处理、掉帧和缓冲','info',nil,'F9')
        row('恢复自动画质','清除画面调整和补帧，保留影片类型','reset')
    elseif id=='curve' then
        header('HDR 转 SDR 映射','不改变系统 HDR 开关，换集或切回 HDR 输出后还原','main')
        row('跟随播放器','沿用启动时的映射方式，默认自动','curve','default',nil,p.curve=='default')
        row('BT.2390','平滑过渡到高光，适合对照明亮区域','curve','bt.2390',nil,p.curve=='bt.2390')
        row('BT.2446A','按标准曲线转换，适合母版正常的影片','curve','bt.2446a',nil,p.curve=='bt.2446a')
        row('Hable','侧重暗部与高光细节，画面可能偏暗','curve','hable',nil,p.curve=='hable')
    elseif id=='type' then
        header('影片类型','只需选择类型，画质会跟随片源自动调整','main')
        row('自动识别','优先识别动画标签，其余按真人处理','type','auto','F1',p.selected=='auto')
        row('电影与剧集','优先保留真实纹理与胶片颗粒','type','film','F3',p.selected=='film')
        row('动漫','高清原盘保留笔触，压缩片源柔和修复','type','anime','F4',p.selected=='anime')
    elseif id=='scale' then
        header('画面清晰度','本集设置，换集后重新自动匹配','main')
        row('自动增强','画面放大时改善细节，卡顿时优先保证流畅','scale','auto',nil,p.sr=='auto')
        row(p.sr=='off' and '恢复超分' or '关闭超分',p.sr=='off' and '恢复上次选择的放大方式' or
            '只保留基础缩放，不影响补帧和其他处理','scale','toggle','Ctrl+F6',p.sr=='off')
        local disabled
        if p.ai=='rife' then disabled='补帧时自动搭配合适的放大方式'
        elseif not p.enlarge and not p.field_request then
            disabled=p.spatial=='zoom' and '当前为小幅放大，已自动匹配' or '需要合适的片源和更大的显示区域'
        end
        link('手动指定算法','只在希望改变画面风格时使用','models',nil,false,disabled)
    elseif id=='models' then
        header('手动指定算法','本集  ·  '..p.scaler..'  ·  '..('%.2f×'):format(p.ratio),'scale')
        local capped = limited(p.ai=='rife','AI 补帧正在使用匹配的轻量超分')
        local gate = capped or limited(not p.enlarge,'需要不超过 1080p 的逐行画面放大至少 1.45×')
        local span = capped or p.ai_limit or limited(not p.can_span,'需要 1280 × 720 逐行 SDR 并放大至少 1.45×')
            or limited(not p.span_ready,'请在 Lllllvlv 的播放器管理中安装 AI 组件')
        if p.field_request then
            local scan = p.fields and ('已反交错  ·  '..rate(p.fps*2)..' fps  ·  '..p.scaler) or p.field_note
            header('手动指定算法',scan,'scale')
            row('细节放大 · FSRCNNX 16','保留反交错，手动提高放大规格','scale','web','F6',p.sr=='web')
            return data
        end
        if gate then
            local detail = capped or p.field_note
                or ((v.w or 0)>1920 or (v.h or 0)>1088) and '高分辨率片源保留原始细节'
                or '建议放大窗口或全屏，双轴至少放大 1.45×'
            row('手动超分待用',nil,nil,nil,nil,false,detail)
            return data
        end
        row('柔和放大 · NNEDI3','按方向插值，减少压缩纹理被放大','scale','film',nil,p.sr=='film',gate)
        row('中性放大 · ArtCNN','重建细线，保留原有笔触','scale','art',nil,p.sr=='art',gate)
        row('动漫超分 · AnimeJaNai','先放大到 1440p，再适配显示区域','scale','span','Ctrl+F4',p.sr=='span',span)
        row('柔和修复 · Anime4K','限制亮边，适合低清或压缩明显的动画','scale','lines','F5',p.sr=='lines',gate)
        row('细节放大 · FSRCNNX','适合清晰的电影、动画和高清原盘','scale','web','F6',p.sr=='web',gate)
        row('视频超分 · RTX','由 NVIDIA 驱动处理，请在驱动中启用','scale','rtx','F7',p.sr=='rtx',
            gate or limited(not p.available_rtx,'需要原生 D3D11 硬解'))
    elseif id=='motion' then
        header('运动流畅度','默认保留原作节奏，补帧后快切处可能有残影','main')
        row('原始帧率','保留电影和动画原有的运动节奏','motion','original',nil,p.motion=='original')
        row('轻柔平滑','仅本集  ·  减轻镜头横移时的抖动','motion','mix','F8',p.motion=='mix',
            limited(not p.can_mix,'当前片源或播放速度不适合此模式'))
        row('本集补帧','让运动更连贯，自动搭配清晰度增强',
            'motion','rife','Ctrl+F8',p.motion=='rife',ai_limit)
        row('本次连播 · 智能补帧','逐集判断是否适合补帧，不合适时自动跳过',
            'motion','queue',nil,p.motion=='queue',limited(not p.has_rife,'请在 Lllllvlv 的播放器管理中安装 AI 组件'))
    elseif id=='tune' then
        header('画质细调','修改仅对本集生效，其他处理继续自动匹配','main')
        link('明暗与色彩','调整亮度、对比度、伽马与饱和度','colors',p.adjusted and '已调整' or '初始值',p.adjusted)
        local dedicated = limited(p.ai or p.vpp,'当前由独立滤镜处理')
        local repair_lock = dedicated or limited(not p.repairable,'适合 32 fps 以内、至多 1080p 的 8 位逐行 SDR')
        local status = repair_names[p.repair_mode]
        if p.repair_mode=='auto' then status = p.repair and '自动 · 开启' or '自动 · 关闭' end
        link('片源修复',p.repair and '按区域减弱噪点与块边界，保护轮廓' or '保留颗粒与细节，启用时按区域判断',
            'repair',status,p.repair,repair_lock)
        link('色度重建',p.chroma,'chroma',chroma_names[p.preferred],false,dedicated)
        row('轻度去色带',p.manual_band and '本集自定义，可能影响颗粒' or '低码率 8 位画面原尺寸或放大时按需启用',
            'deband',nil,'F10',p.deband,dedicated)
        row('恢复自动去色带','按编码、码率和位深决定是否处理','deband','auto','Ctrl+F10',not p.manual_band,dedicated)
        local scan = p.fields and ('已将隔行视频转为 '..rate(p.fps*2)..' fps 逐行画面')
            or (p.interlaced and (deint and '正在确认输出场率' or '已关闭 · 隔行画面可能出现梳齿') or '当前是逐行画面，无需反交错')
        row('自动反交错',scan,'deint',nil,'Ctrl+D',deint)
        row('RTX 视频 HDR','转换 SDR 明暗与色彩，可能改变原片风格','rtx_hdr',nil,'Ctrl+F7',p.active=='rtxhdr',
            limited(p.ai,'请先关闭独立 AI 滤镜') or limited(not p.hdr_available,'需要 BT.709、D3D11 硬解和 PQ 输出'))
    elseif id=='colors' then
        header('明暗与色彩',p.compare and '正在对照原片，按 F2 回到调整后的画面' or '本集有效  ·  左右调整，Enter 还原当前项','tune')
        local function knob(name,title,note)
            local v = row(title,note,'adjust',name,nil,false,limited(p.compare,'对照中，按 F2 恢复调整'))
            v.number = mp.get_property_number(name,0)
        end
        knob('brightness','亮度','整体变暗或变亮，过高可能让黑色发灰')
        knob('contrast','对比度','调高可拉开明暗差距，过高可能丢失细节')
        knob('gamma','伽马','调节中间亮度，适合微调阴影层次')
        knob('saturation','饱和度','减弱或增强色彩，肤色过浓时可降低')
        row(p.compare and '恢复已选画质' or '原片对照','切换全部画质增强与原片','compare',nil,'F2',p.compare)
        row('只还原颜色','保留清晰度、修复与动态设置','reset_colors',nil,nil,false,
            limited(p.compare,'对照中，按 F2 恢复调整') or limited(not p.adjusted,'当前已经是初始值'))
    elseif id=='repair' then
        header('片源修复','仅本集  ·  不改变补帧、色度重建和去色带开关','tune')
        row('自动匹配','压缩明显或低清时按区域修复，原盘保留颗粒',
            'repair','auto',nil,p.repair_mode=='auto')
        row('关闭修复','保留原始纹理，自动放大器跳过降噪模型',
            'repair','off',nil,p.repair_mode=='off')
        row('开启局部修复','适合有噪点或方块的片源，可能减弱胶片颗粒',
            'repair','on',nil,p.repair_mode=='on')
    elseif id=='chroma' then
        header('色度重建','重建子采样的色彩细节，4∶4∶4 片源自动跳过','tune')
        for _,item in ipairs({
            {'auto','自动匹配','跟随片源和放大器调整'},
            {'cfl','CfL Prediction','利用亮度轮廓预测色度细节'},
            {'krig','KrigBilateral','适合动画线条与色彩交界'},
            {'lite','CfL Lite','降低高帧率下的重建负载'},
            {'native','EWA Lanczos','使用渲染器内置的色度缩放'}
        }) do row(item[2],item[3],'chroma',item[1],nil,p.preferred==item[1]) end
    end
    return data
end

local function draw()
    if not current or not plan then return end
    page = model(current, plan)
    idx = math.max(1, math.min(idx,#page.items))
    box = board.draw(page,idx,message)
end
local function clear_notice()
    if timeout then timeout:kill() timeout=nil end
    format_notice=false
    message=nil
    board.dismiss()
end
function panel.notify(key,title,detail,state)
    clear_notice()
    if current then
        message = key=='提示' and detail or (title .. (detail ~= '' and '  ·  '..detail or ''))
        draw()
    else board.toast(key,title,detail,state) end
    timeout=mp.add_timeout(key=='提示' and 3.0 or 2.1,function()
        clear_notice()
        draw()
    end)
end
local function show(id,child)
    clear_notice()
    current,idx = id,1
    page = model(id,plan)
    for i,v in ipairs(page.items) do
        if (child and v.page==child) or (not child and id~='main' and id~='tune' and v.active) then idx=i break end
    end
    mp.set_property('user-data/cinema-menu',id)
    draw()
end
local function move(n)
    if not page then return end
    idx=(idx-1+n)%#page.items+1
    clear_notice()
    draw()
end
local function back()
    if page and page.parent then show(page.parent,current)
    else panel.close() end
end
local function choose(step)
    if not page then return end
    local v=page.items[idx]
    if v.disabled then panel.notify('提示','暂不可用',v.disabled) return end
    if v.page then show(v.page) return end
    if v.number then act(v.action,v.arg,step or 0) return end
    local child,parent=current,page.parent
    if parent and current~='tune' and current~='colors' then show(parent,child) end
    act(v.action,v.arg)
end
local function hit(pos)
    if not box or not pos or not pos.x or not pos.y then return end
    local x,y=pos.x*box.sx,pos.y*box.sy
    if x<box.x or x>box.x+box.width or y<box.y or y>box.y+box.height then return 'out' end
    if y<box.y+73 then
        if x>box.x+box.width-86 then return 'close' end
        if page and page.parent and x<box.x+box.width-86 then return 'back' end
    end
    local index=math.floor((y-box.top)/box.row)+1
    if index>=1 and index<=box.n then
        if page.items[index].number then
            local right = box.x+box.width-34
            local center = box.top+(index-0.5)*box.row-14
            if math.abs(y-center)>17 then return index,nil,true end
            if x>=right-150 and x<=right-108 then return index,-1 end
            if x>=right-42 and x<=right then return index,1 end
            if x<right-108 or x>right-42 then return index,nil,true end
        end
        return index
    end
end
local lastx,lasty
local function hover(_,pos)
    if not current or not pos or not pos.hover then return end
    if pos.x==lastx and pos.y==lasty then return end
    lastx,lasty=pos.x,pos.y
    local item=hit(pos)
    if type(item)=='number' and idx~=item then idx=item draw() end
end
local function click()
    local item,step,focus=hit(mp.get_property_native('mouse-pos'))
    if type(item)=='number' then
        idx=item
        if focus then draw() else choose(step) end
    elseif item=='back' then back()
    elseif item=='out' or item=='close' then panel.close() end
end
local function bind(key,fn,repeatable)
    local name='cinema-drawer-'..key
    mp.add_forced_key_binding(key,name,fn,{repeatable=repeatable or false})
    shortcuts[#shortcuts+1]=name
end
local function capture()
    bind('UP',function() move(-1) end,true)
    bind('DOWN',function() move(1) end,true)
    bind('WHEEL_UP',function() move(-1) end)
    bind('WHEEL_DOWN',function() move(1) end)
    bind('ENTER',choose)
    bind('KP_ENTER',choose)
    bind('RIGHT',function() choose(1) end)
    bind('LEFT',function()
        if page and page.items[idx].number then choose(-1) else back() end
    end)
    bind('MBTN_LEFT',click)
    bind('MBTN_LEFT_DBL',function() end)
    for _,key in ipairs({'ESC','BS','MBTN_RIGHT'}) do bind(key,back) end
    local pos=mp.get_property_native('mouse-pos',{})
    lastx,lasty=pos.x,pos.y
    mp.observe_property('mouse-pos','native',hover)
end
local function uosc(elements) mp.commandv('script-message-to','uosc','disable-elements','cinema',elements) end
function panel.format(title,detail)
    local menu = mp.get_property('user-data/uosc/menu/type','')
    if current or (timeout and not format_notice) or menu~='' then return false end
    panel.notify('F9',title,detail)
    format_notice=true
    return true
end
function panel.close()
    clear_notice()
    if not current then return end
    current,box,page,idx=nil,nil,nil,nil
    mp.unobserve_property(hover)
    for _,key in ipairs(shortcuts) do mp.remove_key_binding(key) end
    shortcuts={}
    mp.set_property('user-data/cinema-menu','')
    board.hide()
    uosc('')
end
function panel.toggle(p,callback,id)
    if current then
        if id=='main' or current==id then panel.close()
        else show(id) end
        return
    end
    plan,act=p,callback
    mp.commandv('script-message-to','uosc','close-menu')
    uosc('volume,controls,timeline')
    show(id)
    capture()
end
function panel.update(p)
    plan=p
    if not plan then panel.close()
    elseif current then
        if current=='curve' and not p.map_sdr then show('main')
        elseif (p.protected or p.format_lock) and current~='main' and current~='type' and current~='curve' then show('main')
        else draw() end
    end
end
mp.observe_property('user-data/uosc/menu/type','native',function(_,value)
    if value and value~='' and current then panel.close() end
end)
mp.register_event('shutdown',panel.close)
return panel
