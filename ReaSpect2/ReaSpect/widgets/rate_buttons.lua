local api=require('ReaSpect.core.reaper_api')
local selection=require('ReaSpect.core.item_selection')
local hardware=require('ReaSpect.widgets.hardware')
local prop=require('ReaSpect.widgets.property')
local tempo=require('ReaSpect.core.loop_tempo')
local M={}

local function set_rate(take,rate)
  local item=reaper.GetMediaItemTake_Item(take)
  local span=api.item.length(item)*api.take.rate(take)
  rate=math.max(.01,math.min(100,rate))
  if api.take.set_rate(take,rate) then
    local actual=api.take.rate(take)
    if actual>0 then api.item.set_length(item,span/actual) end
  end
end
local function display(n)
  return ('%.2f'):format(n):gsub('%.?0+$','')
end
function M.draw(ctx,takes,item)
  local info=item and tempo.read(item,takes[1])
  if info then
    local estimated=info.kind=='estimate'
    local hint=('Source BPM (%s). Enter the original tempo to match the project at %s BPM. Right-click to clear a saved BPM.'):format(info.kind,display(info.project))
    local title=info.scanning and 'Scanning…' or info.kind=='audio' and 'Audio BPM' or estimated and 'Est. BPM' or 'Source BPM'
    prop.number(ctx,title,'##source_bpm',info.source,function(value)
      selection.edit(takes,'Set loop BPM and match project',function(take)
        tempo.save(take,info,value)
        set_rate(take,info.project/value)
      end)
    end,'%.2f',{step=1,drag_step=.1,min=1,max=999,commit_on_finish=true,tooltip=hint})
    if reaper.ImGui_IsItemClicked(ctx,1) and info.kind=='saved' then
      selection.edit(takes,'Clear source BPM',function(take) tempo.save(take,info,nil) end)
    end
  end
  local label=info and (display(info.source*info.rate)..' BPM') or 'Rate'
  prop.row(ctx,label,function()
    local width=math.max(1,(reaper.ImGui_GetContentRegionAvail(ctx)-(info and 8 or 4))/(info and 3 or 2))
    local function button(id,label,factor,action)
      if hardware.button(ctx,id,nil,label,width,22,false,nil,
          action..' each current playback rate. Resize from the start to keep the same audio and repeats.') then
        selection.edit(takes,action..' take playback rate',function(take)
          if info and info.kind=='estimate' and not info.scanning then tempo.save(take,info,info.source) end
          set_rate(take,api.take.rate(take)*factor)
        end)
      end
    end
    button('##rate_half','0.5x',.5,'Halve')
    reaper.ImGui_SameLine(ctx,0,4)
    if info then
      if hardware.button(ctx,'##rate_match',nil,'Match',width,22,false,nil,
          'Match project tempo at event start · '..display(info.project)..' BPM. Resize to keep the same repeats.') then
        selection.edit(takes,'Match loop to project tempo',function(take)
          if info.kind=='estimate' and not info.scanning then tempo.save(take,info,info.source) end
          set_rate(take,info.project/info.source)
        end)
      end
      reaper.ImGui_SameLine(ctx,0,4)
    end
    button('##rate_double','2x',2,'Double')
  end,{min_field=info and 3*(reaper.ImGui_CalcTextSize(ctx,'Match')+5)+8 or nil})
end
return M
