local r=reaper
local prefs=require('ReaSpect.core.persistence')
local theme=require('ReaSpect.core.theme')
local meter=require('ReaSpect.widgets.meter')
local fx=require('ReaSpect.widgets.master_fx')
local visible_rows=0
local positions={'Top','Under Track','Under Event','Bottom'}
local M={enabled=prefs.get_bool('master_visible',true),position=prefs.get('master_position','Top')}
local hold={0,0}
local owner
local last_time,last_label
local levels={}
-- Instant attack, time-based release. Peak holds and numeric values stay raw.
local function falling(key,value,elapsed)
  local previous=levels[key]
  if previous and elapsed then value=math.max(value,previous-36*elapsed) end
  levels[key]=value
  return value
end
local function choose(name)
  M.position=name
  prefs.set('master_position',name)
end
function M.settings(ctx)
  if r.ImGui_BeginCombo(ctx,'Master meter',M.enabled and M.position or 'Off') then
    if r.ImGui_Selectable(ctx,'Off',not M.enabled) then
      M.enabled=false
      prefs.set_bool('master_visible',false)
    end
    for _,name in ipairs(positions) do
      if r.ImGui_Selectable(ctx,name,M.enabled and name==M.position) then
        choose(name)
        M.enabled=true
        prefs.set_bool('master_visible',true)
      end
    end
    r.ImGui_EndCombo(ctx)
  end
end

-- Keep the splitter math in the original coordinate system. Only the
-- displayed inspector bodies are shortened, never the channel strip.
function M.plan(names,heights,minimum,px,line,focused)
  if not M.enabled then return end
  local height=math.ceil(math.max(px(36),2*line))
  local cost=height+math.ceil(px(2))
  local room=0
  local slot=0
  for i,name in ipairs(names) do
    if focused or name~='channel' then room=room+math.max(0,heights[name]-minimum[name]) end
    if M.position=='Bottom' or name=='track' and M.position~='Top'
      or name=='item' and M.position=='Under Event' then slot=i end
  end
  if room<cost then return end
  local count,single_switch=fx.prepare()
  local row=(count>1 or single_switch) and line or px(10)+px(2)
  visible_rows=math.min(count,math.floor((room-cost)/row))
  cost=cost+visible_rows*row
  local cut={}
  local left=cost
  for _,name in ipairs({'item','track','channel'}) do
    if heights[name] and (focused or name~='channel') then
      cut[name]=math.min(left,heights[name]-minimum[name])
      left=left-cut[name]
      minimum[name]=minimum[name]+cut[name]
    end
  end
  return slot,height,cut
end

local function db(x) return x>0 and 20*math.log(x,10) or -150 end
local function text(v) return v<=-100 and '-inf' or ('%.1f'):format(v) end
local function fraction(v) return math.max(0,math.min(1,(v+60)/66)) end
local function master_db(key,default)
  if r.get_config_var_string then
    local ok,value=r.get_config_var_string(key)
    if ok and tonumber(value) then return tonumber(value)/10 end
  end
  return default
end
local function loudness_label(track)
  -- Master display settings are independent of the ordinary track VU flags.
  if r.get_config_var_string then
    local ok,s=r.get_config_var_string('mvu_rmsmode')
    if ok and tonumber(s) then
      -- Stereo RMS (49 with peak + loudness display) shares bit 16
      -- with LUFS-S. Keep bit 32 when decoding the master mode.
      local kind=tonumber(s)&56
      if kind==48 then return 'S-RMS' end
      kind=kind&24
      if kind==8 then return 'LUFS-M' end
      if kind==16 or kind==24 then return 'LUFS-S' end
      return 'C-RMS'
    end
  end
  local mode=math.floor(r.GetMediaTrackInfo_Value(track,'I_VUMODE'))&30
  if mode==4 then return 'S-RMS' end
  return mode==12 and 'LUFS-M' or (mode==16 or mode==20) and 'LUFS-S' or 'C-RMS'
end
local function settings_menu(ctx)
  if not r.ImGui_BeginMenu(ctx,'Master meter settings') then return end
  local mode=r.SNM_GetIntConfigVar and r.SNM_GetIntConfigVar('mvu_rmsmode',-1) or -1
  if mode>=0 and r.SNM_SetIntConfigVar then
    r.ImGui_TextDisabled(ctx,'REAPER master loudness')
    for _,option in ipairs({
      {'LUFS-M (momentary)',8},{'LUFS-S (short-term)',16},
      {'Combined RMS',0},{'Stereo RMS',48}
    }) do
      if r.ImGui_MenuItem(ctx,option[1],'',(mode&56)==option[2]) then
        r.SNM_SetIntConfigVar('mvu_rmsmode',(mode&~56)|option[2])
      end
    end
  else
    r.ImGui_TextDisabled(ctx,'Right-click the REAPER master VU for LUFS / RMS')
  end
  r.ImGui_EndMenu(ctx)
end

function M.draw(ctx,height,accent)
  local track=r.GetMasterTrack(0)
  local w=r.ImGui_GetContentRegionAvail(ctx)
  if not track or w<2 then r.ImGui_Dummy(ctx,1,height);return end
  local px=theme.px

  local x,y=r.ImGui_GetCursorScreenPos(ctx)
  local dl=r.ImGui_GetWindowDrawList(ctx)
  local reset=r.ImGui_InvisibleButton(ctx,'##master_strip',w,height)
  if owner~=track or reset then owner=track;hold={0,0};last_time=nil end
  local label=loudness_label(track)
  local now=r.time_precise and r.time_precise()
  local elapsed=now and last_time and now-last_time
  if elapsed and (elapsed<0 or elapsed>.25) then elapsed=nil end
  local outer_elapsed=last_label==label and elapsed or nil
  last_time,last_label=now,label
  local p={r.Track_GetPeakInfo(track,0),r.Track_GetPeakInfo(track,1)}
  local outer={r.Track_GetPeakInfo(track,1024),r.Track_GetPeakInfo(track,1025)}
  local gr=meter.read_gain_reduction(track)
  local rect=r.ImGui_DrawList_AddRectFilled
  local function right(edge,cy,s,color)
    local tw,th=r.ImGui_CalcTextSize(ctx,s)
    r.ImGui_DrawList_AddText(dl,edge-tw,cy-th/2,color,s)
  end
  local gap=px(4)
  local digit,smallest=0,math.huge
  for n=0,9 do
    local width=r.ImGui_CalcTextSize(ctx,tostring(n))
    digit=math.max(digit,width)
    smallest=math.min(smallest,width)
  end
  local dot=r.ImGui_CalcTextSize(ctx,'.')
  local sign=math.max(r.ImGui_CalcTextSize(ctx,'+'),(r.ImGui_CalcTextSize(ctx,'-')))
  local peak_width=sign+3*digit+dot
  local col=math.max(peak_width,(r.ImGui_CalcTextSize(ctx,label)))+2*gap
  local loud=w>col+peak_width+px(94)
  local nums=w>peak_width+px(64)
  local labels=w>px(64)
  local start=x+(labels and px(18) or math.min(w/4,gap))
  local edge=x+w-(loud and col or 0)
  local function peak_text(cy,s,color)
    local cursor=edge-gap
    if smallest==digit or s=='-inf' then return right(cursor,cy,s,color) end
    -- Give proportional fonts fixed digit cells, anchored at the divider.
    for j=#s,1,-1 do
      local ch=s:sub(j,j)
      right(cursor,cy,ch,color)
      cursor=cursor-(ch=='.' and dot or digit)
    end
  end
  local span=math.max(1,edge-start-(nums and peak_width+2*gap or gap))
  rect(dl,x,y,x+w,y+height,0x101316FF,px(3))
  local mid=y+height/2
  local u=height/36
  local white=0xE9EDF1FF
  local yellow=0xFFD000FF
  local mix=meter.mix_color
  local reference=master_db('mvu_rmsoffs2',14)
  -- RMS shares the peak dB scale. Move the color boundaries instead of
  -- boosting the bars by the master's display reference. Keep LUFS intact.
  local rms=label=='S-RMS' or label=='C-RMS'
  local shift=rms and reference or 0
  local outer_zero=fraction(-shift)
  local threshold=fraction(master_db('mvu_rmsred',4)-shift)
  local outer_color=mix(accent,0x182248FF,.32)
  local shadow=mix(accent,0x111936FF,.52)
  local high=mix(accent,0xFFC4E9FF,.56)
  local zero=fraction(0)
  local peak_ticks={-48,-36,-24,-18,-12,-6,0}
  local function bar(v,offset,h,outer_bar)
    local top=y+offset*u
    local limit=fraction(outer_bar and not rms and v>-100 and v+reference or v)
    rect(dl,start,top,start+span,top+h*u,0x292D32FF)
    if outer_bar then
      -- Pink begins at the display reference. The native red threshold
      -- is a separate limit, normally four dB farther up the scale.
      local normal=math.min(limit,outer_zero,threshold)
      if normal>0 then rect(dl,start,top,start+span*normal,top+h*u,outer_color) end
      if math.min(limit,threshold)>outer_zero then
        rect(dl,start+span*outer_zero,top,start+span*math.min(limit,threshold),top+h*u,0xFFB8F4FF)
      end
      if limit>threshold then
        rect(dl,start+span*threshold,top,start+span*limit,top+h*u,0xD7657AFF)
      end
      return
    end
    if limit<=0 then return end
    local function segment(a,b,from,to)
      if limit<=a then return end
      local last=math.min(limit,b)
      local tip=mix(from,to,(last-a)/(b-a))
      r.ImGui_DrawList_AddRectFilledMultiColor(dl,start+span*a,top,start+span*last,top+h*u,from,tip,tip,from)
    end
    segment(0,fraction(-12),shadow,accent)
    segment(fraction(-12),fraction(-5),accent,high)
    segment(fraction(-5),zero,high,0xFFCA72FF)
    segment(zero,1,0xFFCA72FF,0xEB5953FF)
  end
  for i=1,2 do
    local level=db(p[i])
    hold[i]=math.max(hold[i],p[i])
    local peak=db(hold[i])
    local cy=mid+(i==1 and -8 or 8)*u
    bar(falling(i+2,db(outer[i]),outer_elapsed),i==1 and 3 or 27,4,true)
    local offset=i==1 and 9 or 18
    bar(falling(i,level,elapsed),offset,7,false)
    if span>=px(90) then
      for _,tick in ipairs(peak_ticks) do
        local tx=start+span*fraction(tick)
        rect(dl,tx,y+offset*u,tx+1,y+(offset+7)*u,tick==0 and 0xFFFFFF80 or 0xFFFFFF26)
      end
    end
    if peak> -60 then
      local mark=start+span*fraction(peak)
      rect(dl,mark-1,y+offset*u,mark,y+(offset+7)*u,white)
    end
    if labels then right(start-gap,cy,i==1 and 'L' or 'R',0xBABFC6FF) end
    if peak>0 then
      local left=nums and start+span+u or start+span-3*u
      rect(dl,left,cy-8*u,edge-u,cy+8*u,0xC93438FF,2*u)
    end
    if nums then peak_text(cy,
      peak>0 and ('%+.1f'):format(peak) or text(peak),peak>0 and 0xFFFFFFFF or white) end
  end
  if loud then
    rect(dl,edge,y+gap,edge+1,y+height-gap,0x454951FF)
    right(x+w-gap,mid-8*u,text(db(math.max(outer[1],outer[2]))),white)
    right(x+w-gap,mid+8*u,label,0xBBC0C6FF)
  end
  if gr and gr>0 then rect(dl,start+span*(1-math.min(1,gr/24)),y+33*u,start+span,y+35*u,yellow) end
  if r.ImGui_IsItemHovered(ctx) then
    r.ImGui_SetTooltip(ctx,'Master • Left-click to reset peaks • Right-click for master FX and pins • Outer bars follow master loudness mode'..
      (gr and '' or '\nGain reduction unavailable'))
  end
  fx.menu(ctx,track,settings_menu)
  fx.draw(ctx,track,visible_rows)
end
return M
