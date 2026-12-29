-- Walk every menu item of every application; write a linear script (steps) and an index.
local HERE=os.getenv("HERE")
local OUT=os.getenv("OUT")
dofile(HERE.."/lib.lua")
local steps=assert(io.open(OUT.."/steps","w")); local index=assert(io.open(OUT.."/index","w"))
local W,H=screen_size()
local THR=(W==480) and 500 or 220
local key0,wait0,shot0=key,wait,shot
local function st(s) steps:write(s,"\n") steps:flush() end
function K(k) st("key "..k) key0(k) end
function P(s) st("wait "..s) wait0(s) end
function S(n,info) st("shot "..n) shot0(n) index:write(n,"\t",info or "","\n") index:flush() end
-- type text, one recorded key at a time, on the keyboard this ROM expects
local LAY=os.getenv("LAYOUT") or "uk"
local SWAP=({fr={a="q",q="a",w="z",z="w",m="SEMICOLON"},de={y="z",z="y"}})[LAY] or {}
local SYM={[" "]="SPACE",["."]="DOT",[","]="COMMA",["-"]="MINUS",["/"]="SLASH",["*"]="SEMICOLON",[":"]="SHIFT+SEMICOLON",["+"]="EQUAL",["="]="SHIFT+EQUAL",["("]="SHIFT+9",[")"]="SHIFT+0",[string.char(34)]="SHIFT+2"}
for c,k in pairs(({fr={["."]="SHIFT+COMMA",["*"]="SHIFT+MINUS",["/"]="SHIFT+DOT",[","]="M"},de={["*"]="SLASH",["/"]="EQUAL",["-"]="SEMICOLON",["+"]="MINUS"},
  es={["*"]="SHIFT+EQUAL",["/"]="SHIFT+7",["-"]="SLASH"}})[LAY] or {}) do SYM[c]=k end
_G.LAY=LAY
function X(s) for c in s:gmatch(".") do
  if c:match("%a") then local l=c:lower(); l=(SWAP[l] or l):upper(); K(c:match("%u") and "SHIFT+"..l or l)
  elseif c:match("%d") then K(LAY=="fr" and "SHIFT+"..c or c) else K(assert(SYM[c],"no key for "..c)) end end end
-- number of differing pixels inside a box
local function diff(a,b,x0,y0,x1,y1)
  if #a~=#b then return 1e9 end
  local n=0; for y=y0 or 0,(y1 or H)-1 do local o=y*W*4; local i,j=o+(x0 or 0)*4+1,o+(x1 or W)*4
    if a:sub(i,j)~=b:sub(i,j) then for p=i,j,4 do if a:byte(p)~=b:byte(p) then n=n+1 end end end end return n end
local function box(a,b,ytop,ybot) local x0,y0,x1,y1=W,H,0,0
  for y=ytop,(ybot or H)-1 do local o=y*W*4; if a:sub(o+1,o+W*4)~=b:sub(o+1,o+W*4) then
    for x=0,W-1 do if a:byte(o+x*4+1)~=b:byte(o+x*4+1) then if x<x0 then x0=x end if x>x1 then x1=x end if y<y0 then y0=y end y1=y end end end end
  return x0,y0,x1+1,y1+1 end
local BAR=(W==480) and 27 or 13
local grab=function() return (screen_pixels()) end
local function settle(max) -- wait until two looks a quarter second apart agree
  local a,same=grab(),0; for i=1,max or 24 do wait0(0.2); local b=grab(); if diff(a,b)<THR/4 then same=same+1 if same==2 then return b,i*0.2 end else same=0 end a=b end return a,(max or 24)*0.2 end
local function pause(min,max) if min>0 then wait0(min) end local g,t=settle(max); st("wait "..string.format("%.2f",min+t)); return g end
local function menus(app,open)
  local base=pause(0)
  K("MENU"); local first=pause(0.3)
  if diff(base,first)<THR then K("ESC") base=pause(0.5) K("MENU") first=pause(0.3) end   -- a dialog came with the application
  if diff(base,first)<THR then S(app..".nomenu","menu key does nothing"); return end
  -- the menu may reopen where it was left: find the bars by going round once
  local m={}
  -- a clock showing seconds at the right: leave it out of every comparison
  local BX=W; do local g0=grab() local lo=W for i=1,6 do wait0(0.45) local x0=box(g0,grab(),0) if x0<lo then lo=x0 end end
    if lo<W and lo>W*0.6 then BX=lo-math.floor(W/8) end end st("wait 2.7")
  local cur=first
  local BL,BR=BX,0
  for i=1,12 do
    if i>1 and diff(cur,m[1].bar,0,0,BX,BAR)<60 then break end
    m[i]={bar=cur}; if START==0 then S(string.format("%s.m%d",app,i),"menu") end
    -- items
    local items={cur}
    for n=1,16 do K("DOWN"); local g=pause(0.15,8); if diff(g,items[1],0,0,BX,H)<THR/3 then break end items[#items+1]=g; end
    -- dropdown box: everything that changes while the highlight moves, widened
    local x0,y0,x1,y1=W,H,0,0
    if i>1 then local a,_,c=box(m[i-1].bar,m[i].bar,0,BAR) BL=math.min(BL,a) BR=math.max(BR,math.min(c,BX)) end
    for n=2,#items do local a,b,c,d=box(items[n-1],items[n],BAR); if a<x0 then x0=a end if b<y0 then y0=b end if c>x1 then x1=c end if d>y1 then y1=d end end
    if #items==1 then x0,y0,x1,y1=box(items[1],base,BAR) end
    -- a ticking clock can stretch the box; keep it, the threshold allows for it
    m[i].items=items; m[i].b={x0,y0,math.min(x1,BX),y1}
    K("RIGHT"); cur=pause(0.2,8)
  end
  if #m<2 then BL,BR=0,BX end
  print(string.format("%s: %d menus",app,#m)); 
  K("ESC"); pause(0.3)
  -- which tab / which row is highlighted: the closest of the pictures taken above
  local function tab(g) local best,bd=0,1e9 for k=1,#m do local d=diff(g,m[k].bar,BL,0,BR,BAR) if d<bd then best,bd=k,d end end return bd<THR and best or 0 end
  for k=1,#m do local M=m[k]; M.strip={}
    for n=1,#M.items do local o=M.items[n%#M.items+1]; local o2=M.items[(n+1)%#M.items+1]
      if #M.items==2 then o2=o end
      local r={} for y=BAR,H-1 do local i,j=(y*W+M.b[1])*4+1,(y*W+M.b[3])*4
        if diff(M.items[n],o,M.b[1],y,M.b[3],y+1)>20 and (#M.items<3 or diff(M.items[n],o2,M.b[1],y,M.b[3],y+1)>20) then r[#r+1]=y end end
      M.strip[n]={r=r,o=o} end end
  local function row(g,mi) local M=m[mi]; if #M.items==1 then return 1 end
    for n=1,#M.items do local on,off=0,0 for _,y in ipairs(M.strip[n].r) do
        on=on+diff(g,M.items[n],M.b[1],y,M.b[3],y+1); off=off+diff(g,M.strip[n].o,M.b[1],y,M.b[3],y+1) end
      if on<off then return n end end return 0 end
  local function goto_item(mi,ni)
    K("MENU"); local g=pause(0.3,8)
    for i=1,#m+2 do local t=tab(g); if t==mi then break end if t==0 or i==#m+2 then return false end K("RIGHT") g=pause(0.12,6) end
    for i=1,#m[mi].items+2 do if row(g,mi)==ni then return true end K("DOWN") g=pause(0.1,6) end
    return false
  end
  for mi=1,#m do for ni=1,#m[mi].items do
    if mi*100+ni<START then goto continue end
    if not goto_item(mi,ni) then
      for i=1,3 do K("ESC") pause(0.3,8) end open()
      if not goto_item(mi,ni) then
        shot0(string.format("LOST.%s.m%d.i%d",app,mi,ni))
        if mi*100+ni==START then index:write(string.format("%s.m%d.i%d\tLOST\n",app,mi,ni)); print("RESTART "..(mi*100+ni+1)) steps:close() index:close() manager.machine:exit() coroutine.yield(1e9) end
        -- the item before this one trapped the keyboard: carry on from a fresh boot
        print("RESTART "..(mi*100+ni)); steps:close() index:close() manager.machine:exit() coroutine.yield(1e9)
      end
    end
    K("ENTER"); pause(0.6,24)
    S(string.format("%s.m%d.i%d",app,mi,ni),"item")
    K("ESC"); local g=pause(0.4,12)
    if diff(g,base,0,0,BX,H)>THR then K("ESC") g=pause(0.4,12)
      if diff(g,base,0,0,BX,H)>THR then open(); g=pause(0.2,8); base=g end end
    ::continue::
  end end
end
START=tonumber(os.getenv("START") or "0")
local BOOT=tonumber(os.getenv("BOOT") or "22")
local only=os.getenv("ONLY") or ""
_G.K,_G.P,_G.S,_G.X=K,P,S,X
local fill=dofile(HERE.."/apps.lua")
run(function()
  P(BOOT)
  if fill.start then fill.start() end
  pause(0); S("system.home","screen")
  -- applications beyond the visible row
  for _,a in ipairs(fill.apps) do local name,k=a[1],a[2]
    if only=="" or (","..only..","):find(","..name..",",1,true) then
      local open=function() if type(k)=='string' then K(k) else k() end pause(2.0) end
      open(); if a[3] then a[3]() end
      if START==0 then if name~="system" then S(name..".screen","screen") end
      K("HELP"); pause(0.8); S(name..".help","help"); K("ESC"); pause(0.5) end
      menus(name,open)
    end end
  steps:close() index:close()
end)
