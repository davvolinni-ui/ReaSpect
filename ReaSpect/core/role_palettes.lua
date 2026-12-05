-- Musical role presets are selected independently of track palettes.
-- Shade positions are semantic IDs, never track order or enabled-role count.
local track_palettes=require('ReaSpect.core.palettes')
local M={}
M.presets={
  {id='rps',name='RPS',colors={Drums=0x679AB6,Bass=0x398780,Guitars=0x28C6B2,Keys=0x81B0C8,Orchestral=0x7888AB,Vocals=0xB2BCED,Utility=0x70818C},reference=0xB5C4CD,buses=0x373737},
  {id='rps2',name='RPS2',colors={Drums=0x538D9E,Bass=0x3E8882,Guitars=0x70A89A,Keys=0x82AFBF,Orchestral=0x859DA4,Vocals=0xA0C7BD,Utility=0x718890},reference=0xBBCBD0,buses=0x373737},
  {id='classic',name='Classic',colors={Drums=0xC68A48,Bass=0x73965B,Guitars=0x588DB8,Keys=0x8A79B6,Orchestral=0xAC9864,Vocals=0xE1A3BC,Utility=0x579F98},reference=0x92979E,buses=0x373737},
  {id='cool',name='Cool',colors={Drums=0x579FD0,Bass=0x9275CB,Guitars=0x48ADAA,Keys=0xC676A1,Orchestral=0x82A66C,Vocals=0xEAC36F,Utility=0xAA6D7C},reference=0x94A0AC,buses=0x373737},
  {id='neon',name='Neon',colors={Drums=0xEB4B91,Bass=0x36C7CD,Guitars=0x95C83D,Keys=0xEF943C,Orchestral=0x518DEA,Vocals=0xD897F5,Utility=0xD8C947},reference=0xADB4BF,buses=0x373737},
  {id='soft',name='Soft',colors={Drums=0xB6A2D8,Bass=0xA6BE8F,Guitars=0xD9AD8C,Keys=0x91B7D6,Orchestral=0xD0C58D,Vocals=0xE5B8CA,Utility=0x8AC3BA},reference=0xB2B6BF,buses=0x373737},
  {id='earth',name='Earth',colors={Drums=0xB46F53,Bass=0x8B945A,Guitars=0x648D85,Keys=0xB59B55,Orchestral=0xAD8190,Vocals=0xC3ACCA,Utility=0x63829C},reference=0x92918B,buses=0x373737},
  {id='charcoal',name='Charcoal',colors={Drums=0x444444,Bass=0x313131,Guitars=0x535353,Keys=0x666666,Orchestral=0x707070,Vocals=0xB5B5B5,Utility=0x555555},reference=0xA5A5A5,buses=0x373737},
}
-- Fixed identity positions within the same 0–40% tint range as folder shades.
local positions={drums=0,kick=0.05,snare=0.10,toms=0.15,hats=0.20,cymbals=0.25,overheads=0.30,room=0.35,percussion=0.40,
  bass=0,synth_bass=0.20,sub=0.40,electric=0,acoustic=0.20,lead_guitar=0.40,
  keys=0,piano=0.08,ep=0.16,organ=0.24,synth=0.32,pads=0.40,strings=0,brass=0.20,woodwinds=0.40,
  lead_vocal=0,backing=0.08,doubles=0.16,harmonies=0.24,adlibs=0.32,choir=0.40,returns=0,fx=0.20,buses=0,reference=0}
local fallbacks={
  rps={0x586670,0x70818C,0x527082,0x5A879D,0x398780,0x899AA5},
  rps2={0x677C86,0x478683,0x477D8D,0x60847E,0x7B929B,0x65AAA4},
  classic={0x788393,0x92979E,0x8A9383,0x9D9184,0x938797,0x809895},
  cool={0x718B9F,0x8796AA,0x8D84A2,0x809D99,0xA29589,0xA18898},
  neon={0x7B8FA8,0x9CA9B8,0x759E9F,0xA691AC,0xA6A17D,0x9A889D},
  soft={0xA0A7B9,0xB2B6BF,0xACB9AE,0xC0B2A4,0xB6AABE,0xA6BCBA},
  earth={0x7D8584,0x92918B,0x8B937B,0xA08A78,0x937F8C,0x7B9294},
  charcoal={0x3A3A3A,0x4B4B4B,0x5C5C5C,0x6D6D6D,0x7E7E7E,0x8F8F8F},
}
for _,preset in ipairs(M.presets) do preset.fallback=fallbacks[preset.id] end

local function tint(rgb,amount)
  local function channel(value) return math.floor(value+(255-value)*amount+0.5) end
  return (channel((rgb>>16)&255)<<16)|(channel((rgb>>8)&255)<<8)|channel(rgb&255)
end

local function vocal_color(rgb,dark)
  local brightness=((rgb>>16)&255)*.2126+((rgb>>8)&255)*.7152+(rgb&255)*.0722
  local minimum=dark and 165 or 185
  return brightness<minimum and tint(rgb,(minimum-brightness)/(255-brightness)) or rgb
end

-- Coordinate unmatched tracks with the original swatches for each edition.
local graphite={
  {id='original',name='Original',fallback={1,5,8,10,12,14}},
  {id='amethyst',name='Amethyst',fallback={4,6,9,10,12,16}},
  {id='cobalt',name='Cobalt',fallback={1,2,8,10,13,16}},
  {id='ember',name='Ember',fallback={1,2,4,5,7,14}},
  {id='rose-quartz',name='Rose Quartz',fallback={1,2,6,8,12,14}},
  {id='volt',name='Volt',fallback={1,2,5,6,10,12}},
}
local track_by_name={}
for _,palette in ipairs(track_palettes) do track_by_name[palette.name]=palette end
for _,edition in ipairs(graphite) do
  for _,dark in ipairs({false,true}) do
    local name='Graphite - '..edition.name..(dark and ' (Dark)' or '')
    local palette=assert(track_by_name[name], 'Missing track palette: '..name)
    local bases,fallback=palette.project_family_colors,{}
    local colors={Drums=bases.Drums,Bass=bases.Bass,Guitars=bases.Guitars,Keys=bases.Keys,
      Orchestral=bases.Orchestral,Vocals=vocal_color(bases.Vocals,dark),Utility=bases['Sound Design']}
    for i,slot in ipairs(edition.fallback) do fallback[i]=palette.colors[slot] end
    M.presets[#M.presets+1]={id='graphite-'..edition.id..(dark and '-dark' or ''),name=name,colors=colors,
      buses=0x373737,reference=bases.Reference,fallback=fallback}
  end
end

function M.find(id)
  id=({studio='classic',muted='cool',vivid='neon',pastel='soft'})[id] or id
  for _,preset in ipairs(M.presets) do if preset.id==id then return preset end end
end
function M.shade(rgb,id)
  local amount=positions[id]
  if amount==nil then
    -- Stable supplementary shades for user-created roles, independent of order.
    local hash=0;for i=1,#tostring(id) do hash=(hash*31+tostring(id):byte(i))%65521 end
    amount=({0.08,0.16,0.24,0.32,0.40})[hash%5+1]
  end
  return tint(rgb,amount)
end
function M.color(id,role,flat)
  local preset=M.find(id)
  if not preset then return end
  if role.id=='reference' then return preset.reference end
  if role.id=='buses' or role.id=='drums' then return preset.buses end
  if role.id=='returns' then return 0x626262 end
  local base=preset.colors[role.group]
  return base and (flat and base or M.shade(base,role.id))
end
return M
