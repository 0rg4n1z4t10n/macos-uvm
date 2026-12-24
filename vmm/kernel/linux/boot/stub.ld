SECTIONS
{
	. = at;
	.text : { *(.start) *(.text*) *(.rodata*) *(.data*) }
	.bss : { *(.bss*) *(COMMON) }
	/DISCARD/ : { *(.comment*) *(.note*) *(.eh_frame*) }
}
