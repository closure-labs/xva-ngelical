ENTRY(xe_entry)
SECTIONS {
    . = 0;
    .text : { KEEP(*(.entry)) *(.text*) *(.rodata*) }
    .forbidden : { *(.bss*) *(.data*) *(.got*) *(COMMON) }
    ASSERT(SIZEOF(.forbidden) == 0, "flat agent must have no globals or GOT")
    /DISCARD/ : { *(.comment) *(.note*) *(.eh_frame*) }
}
