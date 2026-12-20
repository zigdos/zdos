/* The RISC-V kernel as tools/build/elf2efi.zig takes it:
 * addresses from the start of the PE image, whose headers fill
 * the first page; code, read-only data, and data on pages of
 * their own. */
ENTRY(zdos_efi_start)

SECTIONS
{
    . = 0x1000;
    .text : { *(.text .text.*) }

    . = ALIGN(4096);
    .rodata : { *(.rodata .rodata.* .srodata .srodata.*) }
    .rela.dyn : { *(.rela.*) }

    . = ALIGN(4096);
    .data : {
        *(.data.rel.ro .data.rel.ro.*)
        *(.got .got.plt)
        *(.data .data.* .sdata .sdata.*)
    }
    .bss : { *(.sbss .sbss.* .bss .bss.*) *(COMMON) }

    /DISCARD/ : {
        *(.eh_frame*) *(.comment) *(.note*) *(.interp)
        *(.dynamic) *(.dynsym) *(.dynstr) *(.hash) *(.gnu.hash)
    }
}
