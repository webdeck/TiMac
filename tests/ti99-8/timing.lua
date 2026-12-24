local m=manager.machine; local f=0; local cpu=m.devices[':maincpu']; local sp=cpu.spaces['program']
local h=io.open('timing.bin','rb'); local b=h:read('a'); h:close()
local names={}; for w in ('nop sramrd rom0rd dramrd dramwr dramwd vdprd vdpst vdpwr gromrd gromwr grom2 vdp2 vdpgrom sound cart rom1 mapload mapst sprd mpy cru'):gmatch('%S+') do names[#names+1]=w end
local t0; local k=0; local started=false
tap=sp:install_write_tap(0x87fe,0x87ff,'mk',function(o,d,mask)
 if not started or o~=0x87ff then return end
 local t=m.time:as_double()
 if t0 then k=k+1; print(string.format('T %s %.2f',names[k],(t-t0)*10738635/4/256)); t0=nil; if k==#names then m:exit() end else t0=t end end)
emu.register_frame_done(function() f=f+1
 if f==300 then
  local r=emu.item(m.devices[':sram8'] and m.devices[':sram8'].items['0/m_pointer'] or 0)
  for i=1,#b do r:write(0x500+i-1,b:byte(i)) end
  cpu.state['WP'].value=0x8480; cpu.state['PC'].value=0x8500; started=true
 end
 if f>400 then print('timeout k='..k..' pc='..string.format('%x',cpu.state['PC'].value)); m:exit() end end)
