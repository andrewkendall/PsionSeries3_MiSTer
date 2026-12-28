-- How to open each application on each machine, and what to put in it first.
local F={}
local m=emu.romname()
local fam3=(m=="psion3" or m=="psion3s" or m=="pocketbk")
local function type_lines(t) for i,l in ipairs(t) do if i>1 then K("ENTER") end X(l) end P(0.5) end
local data=function() for _,p in ipairs{{"Ada Lovelace","0171 555 0100"},{"Charles Babbage","0171 555 0142"},{"Grace Hopper","0171 555 0199"}} do X(p[1]) K("DOWN") X(p[2]) K("TAB") P(1) end end
local word=function() type_lines{"Psion Series 3","The quick brown fox jumps over the lazy dog. This document was typed by the test suite.","A second paragraph."} end
local agenda=function() if fam3 then K("ENTER") P(1) K("ENTER") P(0.6) X("Dentist") K("ENTER") P(1) S("agenda.entry","dialog") K("ENTER") P(1) return end
  X("Dentist") P(1) K("ENTER") P(1.5) S("agenda.entry","dialog") K("ENTER") P(1.5) end
local calc=function() if LAY=="ru" then X("123") K("ENTER") P(1) return end X("12*3") K("ENTER") P(1) X("100/8") K("ENTER") P(1) end
local sheet=function() for _,v in ipairs{"12","30","21","45"} do X(v) K("DOWN") end P(0.5) end
local prog=function() X("Hello") K("ENTER") P(2) end
local function icon(n) return function() K("F1") P(1) for i=1,13 do K("LEFT") end for i=1,n do K("RIGHT") end P(0.5) K("ENTER") P(1) end end
local A={system={"F1"},data={"F2",data},word={"F3",word},agenda={"F4",agenda},time={"F5"},world={"F6"},calc={"F7",calc},sheet={"F8",sheet}}
local extra={psion3a={record=7,program=8},psion3a2={spell=7,patience=8,record=9,program=10},pocketbk2={spell=7,record=8,plotter=9,program=10},
 psion3c={jotter=7,spell=8,patience=9,files=10,sound=11,program=12},psion3={program=6},psion3a2_it={record=7,program=8},psion3mx_nl={jotter=7,patience=8,files=9,sound=10,program=11},psion3s={program=7},pocketbk={spell=5}}
extra.psion3mx=extra.psion3c; extra.psion3a2_de=extra.psion3a2_it; extra.psion3a2_ru=extra.psion3a2_it; extra.psion3mx_fr=extra.psion3mx_nl
local fam=m:gsub("_.*","")
for n,i in pairs(extra[m] or extra[fam]) do A[n]={icon(i),n=="program" and prog or n=="record" and function() S("record.new","dialog") K("ESC") P(1) end or nil} end
if m=="psion3" then A.sheet=nil end
if fam=="pocketbk" then A.sheet[1]="F4"; A.calc[1]="F6"; A.agenda=nil; A.world=nil end
F.apps={}
for n in os.getenv("ONLY"):gmatch("[^,]+") do assert(A[n],"no app "..n); F.apps[#F.apps+1]={n,A[n][1],A[n][2]} end
local lang=os.getenv("LANGKEYS")
F.start=function() if lang then for k in lang:gmatch("%S+") do K(k) P(0.4) end P(12) end end
return F
