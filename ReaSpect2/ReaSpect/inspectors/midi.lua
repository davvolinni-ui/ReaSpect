local hardware=require('ReaSpect.widgets.hardware')
local api=require('ReaSpect.core.reaper_api')
local prop=require('ReaSpect.widgets.property')
local selection=require('ReaSpect.core.item_selection')
local actions=require('ReaSpect.core.item_actions')
local controls=require('ReaSpect.widgets.controls')
local M={}

function M.draw(ctx,state,items)
  local takes=selection.takes(items)
  if #takes==0 then return end
  local targets=('%d MIDI take%s on this track'):format(#takes,#takes==1 and '' or 's')
  prop.dual_number(ctx,'Transpose','##midipitch',selection.shared(takes,api.take.pitch),
    'Rate','##midirate',selection.shared(takes,api.take.rate),
    function(v) selection.edit(takes,'Set MIDI take transpose',api.take.set_pitch,math.floor(v+0.5)) end,
    function(v) selection.edit(takes,'Set MIDI take rate',api.take.set_rate,v) end,
    '%+.0f st','%.3f x',{step=1,quantum=1,min=-127,max=127,default=0,
      targets=targets,on_delta=selection.delta_editor(takes,'Adjust MIDI transpose',api.take.pitch,api.take.set_pitch,-127,127,1),tooltip='Transpose MIDI take playback in semitones.'},
    {step=0.01,drag_step=0.005,min=0.01,max=100,default=1,targets=targets,on_delta=selection.delta_editor(takes,'Adjust MIDI rate',api.take.rate,api.take.set_rate,0.01,100),tooltip='MIDI take playback rate. Event boundaries stay in place.'})
  local width=reaper.ImGui_GetContentRegionAvail(ctx)
  local w=math.min(44,width*.2)
  local function octave(step,name)
    local hit=hardware.button(ctx,'##'..name,nil,step>0 and '+12' or '−12',w,26,false,nil,'Click: '..(step>0 and 'up' or 'down')..' one octave · Wheel: octaves')
    local n=controls.detents(controls.wheel_delta(ctx))
    if n~=0 then step=n*12 end
    if hit or n~=0 then
      selection.delta_editor(takes,'Transpose MIDI by octave',api.take.pitch,api.take.set_pitch,-127,127,1)(step)
    end
  end
  octave(-12,'octave-down')
  if actions.available('midi_editor') then
    reaper.ImGui_SameLine(ctx,0,4)
    if hardware.button(ctx,'##event_midi_editor','piano-roll',width<280 and 'MIDI editor' or 'Open MIDI editor',width-w*2-8,26,false) then
      actions.queue('midi_editor',items)
    end
  end
  reaper.ImGui_SameLine(ctx,0,4)
  octave(12,'octave-up')
  -- Audio channel modes are not MIDI output-channel remapping. Keep note
  -- editing and channel assignment in REAPER's dedicated MIDI editor.
  if reaper.MIDI_CountEvts then
    local notes,cc=0,0
    for _,take in ipairs(takes) do
      local ok,n,c=reaper.MIDI_CountEvts(take)
      if ok then notes=notes+n;cc=cc+c end
    end
    local counts=string.format('%d notes · %d CC',notes,cc)
    prop.note(ctx,(#takes==1 and 'Source' or #takes..' takes')..' · '..counts,counts)
  end
end

return M
