local m=manager.machine; local f=0; local cpu=m.devices[':maincpu']; local s=cpu.spaces['program']
local h=io.open('probe.bin','rb'); local b=h:read('*a'); h:close(); local marks={}; local R=m.devices[':amsram1meg']; local it; for k,v in pairs(R.items) do if k:find('pointer') then it=emu.item(v) end end
local T={0xa0ec,0xa0fa,0xa108,0xa11c,0xa128}
emu.register_frame_done(function() f=f+1
 if f==700 then
  for i=1,#b,2 do it:write(0xa000+i-1,b:byte(i)); it:write(0xa000+i,b:byte(i+1)) end
  for k,a in pairs(T) do marks[k]=s:install_read_tap(a,a+1,'t'..k,function() if T[k] then print('mark',k,string.format('%.9f',m.time:as_double())); T[k]=nil end end) end
  cpu.state['PC'].value=0xa000
 end
 if f==800 then local o='' for i=0xb100,0xb12e,2 do o=o..string.format('%04x ',it:read(i)*256+it:read(i+1)) end print(o); print(string.format('%04x',it:read(0xb1fe)*256+it:read(0xb1ff))); m:exit() end end)
