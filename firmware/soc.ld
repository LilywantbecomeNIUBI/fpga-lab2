ENTRY(_start)
SECTIONS {
 . = 0;
 .text : { *(.init) *(.text*) }
 ASSERT(. <= 0x4000, "IMEM overflow")
 . = 0x6000;
 .data : { *(.rodata*) *(.data*) *(.sdata*) }
 .bss : { *(.bss*) *(.sbss*) }
 ASSERT(. <= 0x7000, "data overlaps stack")
}
