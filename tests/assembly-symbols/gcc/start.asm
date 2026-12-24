# Cartridge header and startup: copies .data to RAM, clears .bss, calls main
  .text
  byte 0xAA, 0x01, 0x00, 0x00
  data 0x0000
  data program
  data 0x0000
  data 0x0000
program:
  data 0x0000
  data _start
  byte 8
  text "GCC TEST"
  even

  def _start
_start:
  limi 0
  lwpi >8300
  li sp, >4000
  li r1, __data_load
  li r2, __data_start
copy:
  ci r2, __data_end
  jhe clear
  mov *r1+, *r2+
  jmp copy
clear:
  li r2, __bss_start
zero:
  ci r2, _end
  jhe run
  clr *r2+
  jmp zero
run:
  bl @main
done:
  jmp done
