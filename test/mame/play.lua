-- Play one step file (see ../psirun.py) on a MAME Psion.
dofile(os.getenv("HERE").."/lib.lua")
run(function()
  for token in io.open(os.getenv("STEPS")):read("a"):gmatch("%S+") do
    local c=token:sub(1,1)
    if c=="~" then wait(tonumber(token:sub(2)))
    elseif c=="@" then shot(token:sub(2))
    elseif token=="!reload" then manager.machine:hard_reset()
    else key(token) end
  end
end)
