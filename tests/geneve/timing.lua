-- MAME: runs timing.bin (assembled from timing.a99) on the Geneve once the boot ROM waits for a key, and
-- prints its results as hex. See README.md. TIMING_BIN is the file's path.
local file = assert(io.open(os.getenv("TIMING_BIN"), "rb"))
local program = file:read("a")
local state = 0
local dram
emu.register_periodic(function()
  local t = manager.machine.time:as_double()
  if state == 0 and t > 9 then
    state = 1
    dram = emu.item(manager.machine.devices[":dram"].items["0/m_pointer"])
    for i = 1, #program do dram:write(i - 1, program:byte(i)) end
    dram:write(0x1f40, 0)
    -- B @>2000 after the boot ROM's wait loop, then a NOP for the loop's JEQ (it may be prefetched already)
    local rom = manager.machine.memory.regions[":maincpu"]
    for i, b in ipairs({0x04, 0x60, 0x20, 0x00}) do rom:write_u8(0x9a3 + i, b) end
    rom:write_u8(0x9a2, 0x10)
    rom:write_u8(0x9a3, 0x00)
  elseif state == 1 and dram:read(0x1f40) == 0xff then
    state = 2
    local r = {}
    for a = 0x1000, 0x1000 + 34 * 27 * 2 - 1 do r[#r + 1] = string.format("%02X", dram:read(a)) end
    print("RESULTS " .. table.concat(r))
    manager.machine:exit()
  end
end)
