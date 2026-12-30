-- One visible event, one bounded cache. Never build peak files on the UI thread.
local r=reaper
local hw=require('ReaSpect.widgets.hardware')
local px=require('ReaSpect.core.theme').px
local M={}
local cache={}
local function audio(c)
  local source=c.source
  if not source then c.message='No audio source';return end
  if c.stretch>0 then c.message='Stretch markers · no preview';return end
  local length,qn=r.GetMediaSourceLength(source)
  local origin,reverse=0,false
  if r.GetMediaSourceType(source)=='SECTION' then
    local ok
    if r.PCM_Source_GetSectionInfo then
      ok,origin,length,reverse=r.PCM_Source_GetSectionInfo(source)
    end
    source=ok and r.GetMediaSourceParent(source)
    if not source or r.GetMediaSourceType(source)=='SECTION' then c.message='Section · no preview';return end
  end
  local channels=r.GetMediaSourceNumChannels(source)
  if not length or length<=0 or qn or channels<1 or channels>8 or c.span<=0 then c.message='Peaks unavailable';return end
  local start,span=c.start,c.span
  c.period=length
  local wraps=c.loop and (start<0 or start+span>length+1e-10)
  local first,last=math.max(0,start),math.min(length,start+span)
  if wraps then first,last=0,length end
  if last<=first then c.message='Outside source';return end
  local n=c.n
  local readStart=origin+(reverse and length-last or first)
  local buf=r.new_array(2*n*channels)
  local count=r.PCM_Source_GetPeaks(source,n/(last-first),readStart,channels,n,0,buf)&0xfffff
  if count<n-1 then
    c.message='Waiting for peaks…'
    c.retry=r.time_precise()+3
    return
  end
  local data=buf.table()
  local bins,maximum={},0
  for i=0,count-1 do
    local peak=0
    for ch=1,channels do
      local k=i*channels+ch
      peak=math.max(peak,math.abs(data[k]),math.abs(data[k+n*channels]))
    end
    bins[reverse and count-i or i+1]=peak
    maximum=math.max(maximum,peak)
  end
  -- Reduce intervals, never iterate over repeats. Even a whole song made
  -- of a tiny loop costs at most one source scan per displayed column.
  local function range(a,b)
    if b<=first or a>=last then return 0 end
    local scale=count/(last-first)
    local lo=math.max(1,math.floor((a-first)*scale+1e-8)+1)
    local hi=math.min(count,math.ceil((b-first)*scale-1e-8))
    local peak=0
    for j=lo,math.max(lo,hi) do peak=math.max(peak,bins[j] or 0) end
    return peak
  end
  c.peaks,c.max={},.001
  local step=span/n
  for i=1,n do
    local a=start+(i-1)*step
    local peak
    if wraps and step>=length then peak=maximum
    elseif wraps then
      a=a%length
      peak=range(a,a+step)
      if a+step>length then peak=math.max(peak,range(0,a+step-length)) end
    else peak=range(a,a+step) end
    c.peaks[i]=peak
    c.max=math.max(c.max,peak)
  end
end

-- MIDI shows source notes, independent of loop repeats and playback transpose.
local function notes(c)
  local stop=math.min(c.total,c.index+96*c.stride)
  while c.index<stop do
    local ok,_,mute,a,b,_,pitch,vel=r.MIDI_GetNote(c.take,c.index)
    if ok then
      c.low=math.min(c.low,pitch)
      c.high=math.max(c.high,pitch)
      c.first=math.min(c.first,a)
      c.last=math.max(c.last,b)
      c.notes[#c.notes+1]={a,b,pitch,mute,vel}
    end
    c.index=c.index+c.stride
  end
end

function M.draw(ctx,item,take,midi,max_height)
  if not r.GetProjectStateChangeCount or not take then return end
  local w=r.ImGui_GetContentRegionAvail(ctx)
  if w<60 then return end
  local n=math.min(512,math.floor(w/2))
  local source=r.GetMediaItemTake_Source(take)
  local rev,start,span,stretch
  if midi then
    rev=r.GetProjectStateChangeCount(0)
  else
    start=r.GetMediaItemTakeInfo_Value(take,'D_STARTOFFS')
    span=r.GetMediaItemInfo_Value(item,'D_LENGTH')*r.GetMediaItemTakeInfo_Value(take,'D_PLAYRATE')
    stretch=r.GetTakeNumStretchMarkers(take)
  end
  local loop=not midi and r.GetMediaItemInfo_Value(item,'B_LOOPSRC')==1
  local now=r.time_precise()
  local c=cache
  if c.loop~=loop or c.item~=item or c.take~=take or c.source~=source or c.start~=start or c.span~=span or c.stretch~=stretch
    or c.n~=n or c.rev~=rev or c.midi~=midi then
    c={loop=loop,item=item,take=take,source=source,start=start,span=span,stretch=stretch,n=n,rev=rev,midi=midi,ready=now+0.09}
    cache=c
    if midi then
      local _,total=r.MIDI_CountEvts(take)
      c.total=total or 0
      c.stride=math.max(1,math.ceil(c.total/1536))
      c.index,c.notes,c.low,c.high,c.first,c.last=0,{},127,0,math.huge,-math.huge
      if c.total==0 then c.message='No notes in take' end
    end
  end
  if midi then
    notes(c)
  elseif (not c.loaded and now>=c.ready) or (c.retry and now>=c.retry) then
    c.retry=nil
    c.message=nil
    c.loaded=true
    local ok,err=pcall(audio,c)
    if not ok then c.message='Peaks unavailable';c.error=err;c.peaks=nil end
  end
  local _,avail=r.ImGui_GetContentRegionAvail(ctx)
  local h=px(avail<px(265) and 32 or avail<px(400) and 52 or 80)
  if max_height then h=math.max(px(32),math.min(h,math.floor(max_height))) end
  local x,y=r.ImGui_GetCursorScreenPos(ctx)
  local dl=r.ImGui_GetWindowDrawList(ctx)
  local accent=hw.accent()
  local rect=r.ImGui_DrawList_AddRectFilled
  rect(dl,x,y,x+w,y+h,0x121619FF,3)
  for i=1,15 do
    local xx=x+i*w/16
    rect(dl,xx,y,xx+1,y+h,i%4==0 and 0x2A3035FF or 0x1C2024FF)
  end
  if midi then
    local scale=(w-6)/math.max(1,c.last-c.first)
    local dy=(h-6)/math.max(8,c.high-c.low+1)
    for _,note in ipairs(c.notes) do
      local xx=x+3+(note[1]-c.first)*scale
      local yy=y+h/2+((c.high+c.low)/2-note[3])*dy
      local thick=math.max(1,math.min(3,dy*0.42))
      rect(dl,xx,yy-thick,math.max(xx+1,x+3+(note[2]-c.first)*scale-1),yy+thick,
        note[4] and 0x747C80FF or (accent&0xffffff00)|(100+note[5]),1)
    end
    if c.stride>1 then c.message='Sampled source notes' end
  else
    local function paint(drag)
      local view=c
      if drag then
        if not drag.view then
          local span=c.span*drag.span/drag.len
          local start=c.start+(drag.i==1 and 0 or c.span-span)
          drag.view={loop=c.loop,n=n,source=c.source,stretch=c.stretch,start=start,span=span}
          pcall(audio,drag.view)
        end
        view=drag.view
      end
      if not view.peaks then return end
      local mid=y+h/2
      for i,peak in ipairs(view.peaks) do
        local hh=math.max(0.5,(h/2-3)*peak/view.max)
        rect(dl,x+(i-1)*w/n,mid-hh,x+i*w/n,mid+hh,accent)
      end
      -- The fade drag view uses a different time scale on each edge.
      local line=r.ImGui_DrawList_AddLine
      if drag or not line then return end
      if c.loop and c.period and c.period*w/c.span>=px(12) then
        local step=c.period*w/c.span
        local first=(c.period-c.start%c.period)*w/c.span
        for dx=first,w-1,step do
          if dx>1 then
            for dy=2,h-2,px(7) do
              local bottom=y+math.min(h-1,dy+px(3))
              line(dl,x+dx,y+dy,x+dx,bottom,0x101418CC,px(2.5))
              line(dl,x+dx,y+dy,x+dx,bottom,0xFFFFFFCC,px(1))
            end
          end
        end
      end
      if r.GetPlayState and (r.GetPlayState()&3)==1 then
        local duration=r.GetMediaItemInfo_Value(item,'D_LENGTH')
        local elapsed=r.GetPlayPosition()-r.GetMediaItemInfo_Value(item,'D_POSITION')
        if elapsed>=0 and elapsed<duration then
          local pos=x+elapsed*w/duration
          line(dl,pos,y,pos,y+h,0x0C1015DD,px(3))
          line(dl,pos,y,pos,y+h,0xFFFFFFFF,px(1.2))
        end
      end
    end
    if r.ImGui_InvisibleButton then
      require('ReaSpect.widgets.fade_handles').draw(ctx,c,x,y,w,h,paint)
    else paint() end
  end
  if not midi and not c.loaded then c.message="Loading…" end
  if c.retry and r.ImGui_IsItemHovered and r.ImGui_IsItemHovered(ctx) then
    r.ImGui_SetTooltip(ctx,'Retrying every 3 seconds. Use REAPER Actions > Peaks: Build any missing peaks.')
  end
  if c.message then
    local tw,th=r.ImGui_CalcTextSize(ctx,c.message)
    local top=y+(h-th)/2
    rect(dl,x,top-1,x+math.min(w,tw+10),top+th+1,0x121619EE)
    r.ImGui_DrawList_AddText(dl,x+5,top,0xB5BDC3FF,c.message)
  end
  if c.retry and r.Main_OnCommandEx then
    local actions=require('ReaSpect.core.item_actions')
    if actions.available('peaks') and hw.button(ctx,'##missing_peaks',nil,'Build missing peaks',-1,nil,false,nil,'Ask REAPER to build missing peaks for this event') then
      if actions.queue('peaks',{item}) then c.retry=now end
    end
  end
  if midi then
    r.ImGui_Dummy(ctx,w,h)
    if r.ImGui_IsItemHovered(ctx) then
      r.ImGui_SetTooltip(ctx,'Take notes · fitted to note range, before playback transpose and looping.')
    end
  end
  return c,h
end
return M
