MEMORY
{
  rom (rx) : ORIGIN = 0x6000, LENGTH = 0x2000
  ram (wx) : ORIGIN = 0xa000, LENGTH = 0x6000
}

SECTIONS
{
  .text : { start.o(.text) *(.text .text.*) *(.rodata .rodata.*) . = ALIGN(2); } > rom
  .data : { __data_start = .; *(.data) . = ALIGN(2); __data_end = .; } > ram AT > rom
  __data_load = LOADADDR(.data);
  .bss : { __bss_start = .; *(.bss) *(COMMON) . = ALIGN(2); } > ram
  _end = .;
  PROVIDE(unused_name = .);
}
