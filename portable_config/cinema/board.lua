-- A right-hand settings drawer. Work in virtual OSD coordinates so that
-- keyboard and mouse use the same layout on HiDPI and portrait windows.
local mp = require 'mp'
local assdraw = require 'mp.assdraw'
local board = {}
local overlay = mp.create_osd_overlay('ass-events')
overlay.z = 110
local bubble = mp.create_osd_overlay('ass-events')
bubble.z = 112
local ink, pale, gold, mint = 'FAF7F4','D7C5B7','9AD3EE','C4E4A1'
local dark, line, dim, focus = '21150E','443326','A09180','423326'
local W = 584
local function fit(s, em, limit)
    local used, pieces = 0, {}
    for ch in tostring(s or ''):gmatch('[%z\1-\127\194-\244][\128-\191]*') do
        local f = #ch == 1 and (ch == ' ' and 0.30 or 0.56) or 1
        if (used+f)*em > limit then return table.concat(pieces)..'…',limit end
        used = used+f
        pieces[#pieces+1] = ch
    end
    return table.concat(pieces),used*em
end
local function canvas(o)
    local w,h = mp.get_osd_size()
    if not w or not h or w <= 0 or h <= 0 then return end
    local scale = math.min(h/1000,w/662)
    o.res_x,o.res_y = math.floor(w/scale+0.5),math.floor(h/scale+0.5)
    local a = assdraw.ass_new()
    local c = {w=o.res_x,h=o.res_y,sx=o.res_x/w,sy=o.res_y/h}
    function c.box(x,y,width,height,r,color,alpha)
        a:new_event()
        a:pos(x,y)
        a:an(7)
        a:append(('{\\bord0\\shad0\\1c&H%s&\\1a&H%s&}'):format(color,alpha or '00'))
        a:draw_start()
        if r == 0 then a:rect_cw(0,0,width,height)
        else a:round_rect_cw(0,0,width,height,r) end
        a:draw_stop()
    end
    function c.text(x,y,msg,size,color,bold,align,limit)
        local val = fit(msg,size,limit or 520)
        local face = val:find('[\128-\255]') and 'Microsoft YaHei UI' or 'Segoe UI'
        a:new_event()
        a:pos(x,y)
        a:an(align or 4)
        a:append(('{\\fn%s\\fs%d\\bord0\\shad0\\b%d\\q2\\1c&H%s&}'):format(face,size,bold and 1 or 0,color))
        a:append(mp.command_native({'escape-ass',val}))
    end
    function c.arrow(x,y,direction,col)
        a:new_event()
        a:pos(x,y)
        a:an(7)
        a:append(('{\\bord0\\shad0\\1c&H%s&}'):format(col))
        a:draw_start()
        local function pt(x1,y1) a:line_to(direction>0 and x1 or 12-x1,y1) end
        a:move_to(direction>0 and 2 or 10,0)
        pt(11,9) pt(2,18) pt(0,16) pt(7,9) pt(0,2)
        a:draw_stop()
    end
    function c.show()
        o.data = a.text
        o:update()
    end
    return c
end
local function base(c,x,y,w,h)
    c.box(x-1,y-1,w+2,h+2,21,'B6A393','8C')
    c.box(x,y,w,h,20,dark,'06')
end

function board.draw(page,idx,message)
    local c = canvas(overlay)
    if not c then return end
    local count = #page.items
    local extra = page.status and 62 or 0
    local row = math.min(91,math.floor((708-extra)/count))
    local height = 196 + extra + count*row
    local x = c.w - W - math.min(42, math.floor(c.w*0.04))
    local y = math.floor((c.h-height)/2)
    local top = y+121+extra
    local B,T = c.box,c.text
    base(c,x,y,W,height)
    if page.parent then c.arrow(x+31,y+32,-1,gold)
    else
        for i,dx in ipairs({6,16,9}) do
            local ry=y+28+12*(i-1)
            B(x+29,ry,27,2,1,gold)
            B(x+29+dx,ry-3,5,8,2,gold)
        end
    end
    T(x+(page.parent and 58 or 74),y+41,page.title,31,ink,true)
    B(x+W-68,y+22,40,38,11,focus)
    T(x+W-48,y+40,'×',30,pale,false,5)
    if page.status then
        local tone = page.caution and gold or mint
        T(x+W-86,y+41,page.format,20,pale,false,6,255)
        B(x+22,y+74,W-44,93,13,'392921')
        B(x+39,y+96,12,12,6,tone)
        T(x+64,y+102,page.status,24,tone,true,4,454)
        T(x+39,y+138,page.desc,20,ink,false,4,493)
    else
        T(x+31,y+87,page.desc,21,pale,false,4,510)
        B(x+28,y+112,W-56,1,0,line)
    end
    for i,v in ipairs(page.items) do
        local y0,hot = top+(i-1)*row, i==idx
        local accent = v.disabled and dim or (hot and gold or ink)
        local muted = v.disabled and dim or pale
        if hot then
            B(x+16,y0+2,W-32,row-4,12,focus)
            B(x+18,y0+row/2-14,4,28,2,v.disabled and dim or gold)
        end
        local center = y0+row/2
        local main_y = v.note and center-14 or center
        T(x+34,main_y,v.title,24,accent,hot or v.active,4,290)
        if v.note then T(x+34,center+17,v.note,20,muted,false,4,504) end
        local right=x+W-34
        if v.number then
            local fill = hot and '2D2015' or line
            B(right-150,main_y-17,42,34,8,fill)
            B(right-42,main_y-17,42,34,8,fill)
            T(right-129,main_y,'−',25,accent,true,5)
            T(right-75,main_y,v.number==0 and '0' or ('%+g'):format(v.number),22,accent,true,5)
            T(right-21,main_y,'+',25,accent,true,5)
        end
        if v.page then
            c.arrow(right-11,main_y-9,1,v.disabled and dim or (hot and gold or pale))
            right=right-29
        end
        if v.active then
            B(right-12,main_y-6,12,12,6,mint)
            right=right-24
        end
        if v.key then
            local keywidth = math.max(49,15 + #v.key*11)
            B(right-keywidth,main_y-15,keywidth,30,7,hot and '2D2015' or line)
            T(right-keywidth/2,main_y,v.key,19,v.disabled and dim or gold,true,5)
            right=right-keywidth-16
        end
        if v.value then T(right,main_y,v.value,22,v.disabled and dim or (v.live and mint or ink),false,6,244) end
    end
    local foot=y+height-62
    B(x+28,foot,W-56,1,0,line)
    if message then T(x+31,foot+28,message,20,gold,false,4,510)
    else
        T(x+31,foot+28,page.items[idx].number and '← →  调整       Enter  还原' or '↑ ↓  选择       Enter  确认',20,pale)
        T(x+W-31,foot+28,page.parent and 'Esc  返回' or 'Esc  关闭',20,pale,false,6)
    end
    c.show()
    return {x=x,y=y,width=W,height=height,row=row,top=top,n=count,sx=c.sx,sy=c.sy}
end
function board.toast(key,title,detail,state)
    local c = canvas(bubble)
    if not c then return end
    local _,tw=fit(title,24,413)
    local _,dw=fit(detail,20,413)
    local w=math.floor(math.max(375,math.min(570,154+math.max(tw,dw))))
    local x,y=34,76
    if mp.get_property_bool('user-data/cinema-hud-open',false) then
        x=math.max(30, c.w-w-34)
    end
    base(c,x,y,w,100)
    local tint = state=='on' and mint or (state=='waiting' and gold or ink)
    if state then
        local active, pending = state=='on', state=='waiting'
        c.box(x+22,y+33,64,34,17,active and mint or (pending and gold or '78685B'))
        c.box(x+(active and 56 or (pending and 41 or 26)),y+37,26,26,13,(active or pending) and dark or ink)
    else
        c.box(x+21,y+25,66,50,11,focus)
        c.text(x+54,y+50,key,22,gold,true,5,62)
    end
    c.text(x+108,y+33,title,24,tint,true,4,w-134)
    c.text(x+108,y+66,detail,20,pale,false,4,w-134)
    c.show()
end
function board.hide() overlay:remove() end
function board.dismiss() bubble:remove() end
return board
