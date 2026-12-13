/* Project-owned Cortex-M0 linker layout for the CPU SoC. */
OUTPUT_FORMAT("elf32-littlearm")
OUTPUT_ARCH(arm)
ENTRY(Reset_Handler)

/* Shared memory map for the CPU SoC firmware images. */
MEMORY
{
    FLASH (rx)  : ORIGIN = 0x00000000, LENGTH = 0xf00
    /* The last 16 bytes of the physical 16 KiB SRAM are a monitor mailbox. */
    SRAM  (rwx) : ORIGIN = 0x20000000, LENGTH = 0x3ff0
}

_estack = ORIGIN(SRAM) + LENGTH(SRAM);
_mailbox = ORIGIN(SRAM) + 0x3ff0;

SECTIONS
{
    .isr_vector : ALIGN(4)
    {
        _svector = .;
        KEEP(*(.isr_vector))
        _evector = .;
    } > FLASH

    .text : ALIGN(4)
    {
        *(.text.Reset_Handler)
        *(.text*)
        *(.rodata*)
        . = ALIGN(4);
        _etext = .;
    } > FLASH

    .ARM.extab : ALIGN(4)
    {
        *(.ARM.extab*)
    } > FLASH

    .ARM.exidx : ALIGN(4)
    {
        __exidx_start = .;
        *(.ARM.exidx*)
        __exidx_end = .;
    } > FLASH

    _sidata = LOADADDR(.data);
    .data : ALIGN(4)
    {
        _sdata = .;
        *(.data*)
        . = ALIGN(4);
        _edata = .;
    } > SRAM AT > FLASH

    .bss (NOLOAD) : ALIGN(4)
    {
        _sbss = .;
        *(.bss*)
        *(COMMON)
        . = ALIGN(4);
        _ebss = .;
    } > SRAM

    _end = .;

    /DISCARD/ :
    {
        *(.comment)
        *(.note*)
    }
}

ASSERT((_evector - _svector) == 192, "Cortex-M0 vector table must contain 48 words")
ASSERT(_sidata < (ORIGIN(FLASH) + LENGTH(FLASH)), "FLASH image exceeds 16 KiB")
ASSERT(_end <= _estack, "SRAM data exceeds mailbox-safe 16 KiB")

BootManifest = 0xf00;
BootApplicationVectors = 0x1000;
