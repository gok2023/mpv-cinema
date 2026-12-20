local mp = require 'mp'
local board = dofile(mp.find_config_file('cinema/board.lua'))
local panel = {}
local plan, act, current, box, page, idx, message, timeout
local shortcuts = {}
local chroma_names = {auto='自动',cfl='CfL',krig='Krig',lite='CfL Lite',native='EWA'}
local repair_names = {auto='自动',off='已关闭',on='已开启'}
local type_names = {auto='自动识别', film='电影与剧集', anime='动漫'}
local function rate(x)
    return x and x > 0 and ('%.3f'):format(x):gsub('0+$',''):gsub('%.$','') or '—'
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
    local ai_limit = p.ai_limit or (not p.rife_ready and '未安装对应的本机引擎' or nil)
    local format = ('%d × %d   ·   %s fps   ·   %s'):format(v.w or 0,v.h or 0,rate(p.fps),p.source)
    local function limited(test,text) if test then return text end end
    if id == 'main' then
        header('画质与动态',format)
        local why = p.marked and '片名或标签含动画标记，可手动指定' or '未发现动画标记，默认按电影与剧集处理'
        link('内容类型',p.selected=='auto' and why or '仅当前窗口有效，关闭后自动复位','type',mode)
        if lock then
            local tag = p.source_hdr and '保留 HDR10 静态亮度信息' or p.reason
            row('播放信息',tag .. '  ·  ' .. p.phase,'info',nil,'F9')
            row('画面保护中',nil,nil,nil,nil,false,'不叠加超分、去色带或补帧')
            if p.motion=='queue' then
                row('关闭连播补帧','本集已跳过，未关闭则下一集继续判断','motion','original','Ctrl+F8')
            end
            return data
        end
        local base = p.phase=='点对点' and '原生像素' or (p.phase..(' %.2f×'):format(p.ratio))
        local output = p.scaler .. '  ·  ' .. base
        if p.waiting_sr then output = '当前 ' .. p.scaler .. '  ·  指定方案待用' end
        if p.tier > 0 then output = p.reason .. '  ·  ' .. p.scaler end
        local label = p.sr=='auto' and '自动 · 已开启' or '手动 · 已开启'
        if p.compare then label='对照中'
        elseif p.sr_state=='off' then label='已关闭'
        elseif p.sr_state=='waiting' then
            label,output='已开启 · 待用',p.sr_detail
        elseif p.tier > 0 then label='轻量 · 已开启'
        elseif p.ai == 'rife' then label='随补帧 · 已开启'
        elseif p.waiting_sr then label='自动 · 已开启'
        elseif p.active == 'rtxhdr' then label='RTX HDR' end
        link('超分与缩放',output,'scale',label,p.sr_state=='on')
        local m = p.ai == 'rife' and 'AI 补帧 ×2' or (p.smooth and '时域混合' or '原始帧率')
        local detail = '保持原作的运动节奏'
        if p.ai == 'rife' then
            detail = ('%s → %s fps  ·  %s'):format(rate(p.fps),rate(p.rate),p.model)
            if p.motion == 'queue' then detail=detail..'  ·  连播' end
        elseif p.smooth then detail='按显示刷新率混合相邻画面'
        elseif p.motion == 'queue' then detail='连播补帧待用  ·  '..(ai_limit or p.reason)
        elseif p.motion~='original' and not p.compare then detail=ai_limit or p.reason
        elseif p.rife_ready and not lock then detail='可选 RIFE  ·  '..rate(p.fps)..' → '..rate(p.fps*2)..' fps' end
        link('动态处理',detail,'motion',m,p.ai=='rife' or p.smooth)
        local tuning = p.chroma .. '  ·  ' .. (p.deband and '去色带开' or '去色带关')
        if p.repair then tuning=tuning..'  ·  局部修复' end
        if p.interlaced then tuning=tuning..(p.fields and '  ·  已反交错' or '  ·  隔行') end
        link('画质细调',tuning,'tune',
            (p.repair_mode~='auto' or p.manual_band or p.preferred~='auto' or p.rtx_request or not deint) and '自定义' or '自动')
        row(p.compare and '恢复已选画质' or '原片对照',p.compare and '还原刚才的超分和动态设置' or
            '暂时关闭增强，再按一次恢复','compare',nil,'F2',p.compare)
        row('播放信息','查看解码、输出、帧耗时和丢帧','info',nil,'F9')
        row('恢复自动画质','关闭补帧，清除自定义处理，保留内容类型','reset')
    elseif id=='type' then
        header('内容类型','按类型自动选择处理，只在这个播放窗口内生效','main')
        row('自动识别','优先识别动画标签，其余按真人处理','type','auto','F1',p.selected=='auto')
        row('电影与剧集','优先保留真实纹理与胶片颗粒','type','film','F3',p.selected=='film')
        row('动漫','高清原盘保留笔触，压缩片源柔和修复','type','anime','F4',p.selected=='anime')
    elseif id=='scale' then
        header('超分与缩放','仅本集  ·  '..p.scaler..'  ·  '..('%.2f×'):format(p.ratio),'main')
        local capped = limited(p.ai=='rife','AI 补帧正在使用匹配的轻量超分')
        local gate = capped or limited(not p.enlarge,'需要不超过 1080p 的逐行画面放大至少 1.45×')
        local span = capped or p.ai_limit or limited(not p.can_span,'需要 1280 × 720 逐行 SDR 并放大至少 1.45×')
            or limited(not p.span_ready,'未安装 AnimeJaNai 本机引擎')
        row('自动选档','依据片源、放大倍数和实时负载选择','scale','auto',nil,p.sr=='auto')
        row(p.sr=='off' and '超分已关闭' or '关闭超分',p.sr=='off'
            and '再次选择即可恢复之前的超分设置' or '保留基本缩放、色度和补帧',
            'scale','toggle','Ctrl+F6',p.sr=='off')
        if p.field_request then
            local scan = p.fields and ('已反交错  ·  '..rate(p.fps*2)..' fps  ·  '..p.scaler) or p.field_note
            header('超分与缩放',scan,'main')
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
        header('动态处理','补帧可能改变运镜与动画节奏，快切处可能有伪影','main')
        row('原始帧率','保留电影和动画原有的运动节奏','motion','original',nil,p.motion=='original')
        row('时域混合','仅本集  ·  缓解横移抖动，可能略有重影','motion','mix','F8',p.motion=='mix',
            limited(p.interlaced or p.fps<10 or p.fps*mp.get_property_number('speed',1)>65,'适合常规帧率逐行片源'))
        row('AI 补帧 ×2',('仅本集  ·  %s → %s fps，自动匹配超分'):format(rate(p.fps),rate(p.fps*2)),
            'motion','rife','Ctrl+F8',p.motion=='rife',ai_limit)
        row('本次连播 · 智能补帧','符合条件时自动使用 RIFE，HDR 或高帧率跳过',
            'motion','queue',nil,p.motion=='queue',limited(not p.has_rife,'未安装 RIFE 本机引擎'))
    elseif id=='tune' then
        header('画质细调','修改仅对本集生效，其他处理继续自动匹配','main')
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
local function choose()
    if not page then return end
    local v=page.items[idx]
    if v.disabled then panel.notify('提示','暂不可用',v.disabled) return end
    if v.page then show(v.page) return end
    local child,parent=current,page.parent
    if parent and current~='tune' then show(parent,child) end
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
    if index>=1 and index<=box.n then return index end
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
    local item=hit(mp.get_property_native('mouse-pos'))
    if type(item)=='number' then idx=item choose()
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
    bind('RIGHT',choose)
    bind('MBTN_LEFT',click)
    bind('MBTN_LEFT_DBL',function() end)
    for _,key in ipairs({'ESC','BS','LEFT','MBTN_RIGHT'}) do bind(key,back) end
    local pos=mp.get_property_native('mouse-pos',{})
    lastx,lasty=pos.x,pos.y
    mp.observe_property('mouse-pos','native',hover)
end
local function uosc(elements) mp.commandv('script-message-to','uosc','disable-elements','cinema',elements) end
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
        if (p.protected or p.format_lock) and current~='main' and current~='type' then show('main')
        else draw() end
    end
end
mp.observe_property('user-data/uosc/menu/type','native',function(_,value)
    if value and value~='' and current then panel.close() end
end)
mp.register_event('shutdown',panel.close)
return panel
