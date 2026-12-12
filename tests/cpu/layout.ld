ENTRY(_start)
SECTIONS {
 . = 0;
 .text : { *(.text*) }
 . = ALIGN(16);
 .data : { *(.rodata*) *(.data*) *(.sdata*) }
 .bss : { *(.bss*) *(.sbss*) }
}
