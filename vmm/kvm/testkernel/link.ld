ENTRY(_start)
PHDRS { image PT_LOAD FLAGS(7); }
SECTIONS
{
	. = 0x100000;
	.text : { KEEP(*(.multiboot)) *(.text .text.*) } :image
	.rodata : ALIGN(16) { *(.rodata .rodata.*) } :image
	.checks : ALIGN(16) { checks_start = .; KEEP(*(SORT(.checks.*))) checks_end = .; } :image
	/* .bss goes into the file: uvm-vmm's loader puts the multiboot info
	   right after the file's bytes and ignores p_memsz. */
	.data : ALIGN(4096) { *(.data .data.*) *(.bss .bss.*) *(COMMON) LONG(0) } :image
	image_end = .;
	/DISCARD/ : { *(.comment) *(.note.*) *(.eh_frame*) }
}
