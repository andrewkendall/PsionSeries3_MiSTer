-- Keys, waits and pictures for a running MAME Psion. Keys are found by the PC key
-- the driver itself assigns to them.
local M=manager.machine
local keys={}
for tag,port in pairs(M.ioport.ports) do for _,f in pairs(port.fields) do
  local seq=M.input:seq_to_tokens(f:input_seq("standard")); keys[seq:match("KEYCODE_%w+") or tag..f.mask]=f end end
local ALIAS={DOT="STOP",SEMICOLON="COLON",EQUAL="EQUALS",ENTER="ENTER",MENU="F11",ESC="ESC",PSION="LALT",SHIFT="LSHIFT",CTRL="LCONTROL",DEL="BACKSPACE",CAPS="CAPSLOCK",HELP="F10",["."]="STOP",[","]="COMMA",["-"]="MINUS",["="]="EQUALS",["/"]="SLASH",[";"]="COLON",[" "]="SPACE"}
local screen; for _,s in pairs(M.screens) do screen=s end
local co,resume=nil,0
function T() return M.time:as_double() end
function wait(s) coroutine.yield(s) end
local function fld(k) k=ALIAS[k] or k; return assert(keys["KEYCODE_"..k],"no key "..k) end
DOWN,UP=0.12,0.14
function key(combo) local t={} for k in combo:gmatch("[^+]+") do t[#t+1]=k end
  if combo=="+" then t={"="} end
  for i=1,#t do fld(t[i]):set_value(1); if i<#t then wait(0.06) end end
  wait(DOWN); for i=#t,1,-1 do fld(t[i]):set_value(0); if i>1 then wait(0.04) end end wait(UP) end
function shot(n) local e=screen:snapshot(n..".png"); if e then print("snap "..n.." "..tostring(e)) end end
function run(f) co=coroutine.create(f); sub=emu.add_machine_frame_notifier(function()
  if T()<resume then return end
  local ok,s=coroutine.resume(co); if not ok then print("ERROR "..tostring(s)) M:exit() return end
  if coroutine.status(co)=="dead" then M:exit() else resume=T()+(s or 0) end end) end
function screen_size() return screen.width,screen.height end
function screen_pixels() local p=screen:pixels() return p end
-- The core loads its clock with the host's time when the firmware clears it.
-- PSION_RTC does the same here, so both show the same date (ASIC9 machines).
local rtc=tonumber(os.getenv("PSION_RTC") or "")
local cpu=M.devices[":asic9:v30"] or M.devices[":asic9mx:v30"]
if rtc and cpu then
  rtc_tap=cpu.spaces["io"]:install_write_tap(0x80,0x83,"rtc",function(o,d)
    if d==0 then local t=rtc+math.floor(T()); return o==0x80 and (t&0xffff) or (t>>16) end end)
end
