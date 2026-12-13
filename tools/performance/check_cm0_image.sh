#!/bin/sh
set -eu

if [ "$#" -ne 2 ]; then
    echo "usage: $0 firmware.elf firmware.bin" >&2
    exit 2
fi

elf_path=$1
bin_path=$2
tool_prefix=${CROSS_COMPILE:-arm-none-eabi-}
readelf_cmd=${tool_prefix}readelf
objdump_cmd=${tool_prefix}objdump

header=$($readelf_cmd -h "$elf_path")
printf '%s\n' "$header" | grep -q 'Class:.*ELF32'
printf '%s\n' "$header" | grep -q "Data:.*little endian"
printf '%s\n' "$header" | grep -q 'Machine:.*ARM'
printf '%s\n' "$header" | grep -q 'Flags:.*EABI'

entry=$($readelf_cmd -h "$elf_path" | awk '/Entry point address:/ {print $4}')
set -- $(od -An -tx4 -N8 "$bin_path")
stack_word=$1
reset_word=$2

[ "$stack_word" = "20003ff0" ] || {
    echo "unexpected initial SP: 0x$stack_word" >&2
    exit 1
}

entry_value=$((entry))
reset_value=$((0x$reset_word))
[ "$entry_value" -eq "$reset_value" ] || {
    echo "entry/reset mismatch: entry=$entry reset=0x$reset_word" >&2
    exit 1
}
[ $((reset_value & 1)) -eq 1 ] || {
    echo "reset vector is not a Thumb address: 0x$reset_word" >&2
    exit 1
}
[ "$reset_value" -lt 16384 ] || {
    echo "reset vector is outside the 16 KiB program ROM window" >&2
    exit 1
}

vector_size=$($objdump_cmd -h "$elf_path" | awk '$2 == ".isr_vector" {print $3}')
[ "$vector_size" = "000000c0" ] || {
    echo "unexpected vector table size: $vector_size" >&2
    exit 1
}

echo "CM0 image OK: SP=0x$stack_word reset=0x$reset_word vectors=0x$vector_size"
