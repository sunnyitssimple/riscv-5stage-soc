#!/usr/bin/env bash
# Usage: ./scripts/build_sw.sh <out_dir> <program_name> <src1> [src2 ...]
set -euo pipefail

if [ "$#" -lt 3 ]; then
    echo "Usage: $0 <out_dir> <program_name> <src1> [src2 ...]" >&2
    exit 1
fi

OUT_DIR="$1"
NAME="$2"
shift 2

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
CROSS="${CROSS_COMPILE:-riscv-none-elf-}"
LINKER_SCRIPT="${LINKER_SCRIPT:-$ROOT_DIR/sw/common/link.ld}"

mkdir -p "$OUT_DIR"

ELF="$OUT_DIR/${NAME}.elf"
DUMP="$OUT_DIR/${NAME}.dump"
IMEM_BIN="$OUT_DIR/${NAME}_imem.bin"
DMEM_BIN="$OUT_DIR/${NAME}_dmem.bin"
IMEM_HEX="$OUT_DIR/${NAME}_imem.hex"
DMEM_HEX="$OUT_DIR/${NAME}_dmem.hex"

"${CROSS}gcc" \
    -march=rv32i_zicsr -mabi=ilp32 \
    -O2 -g -nostdlib -nostartfiles -ffreestanding \
    -Wall -Wextra \
    -T "$LINKER_SCRIPT" \
    -o "$ELF" "$@"

"${CROSS}objdump" -d -M no-aliases,numeric -S "$ELF" > "$DUMP"

"${CROSS}objcopy" -O binary --only-section=.text "$ELF" "$IMEM_BIN"
"${CROSS}objcopy" -O binary --only-section=.rodata --only-section=.data "$ELF" "$DMEM_BIN"

python3 "$ROOT_DIR/scripts/bin2hex.py" "$IMEM_BIN" "$IMEM_HEX"
python3 "$ROOT_DIR/scripts/bin2hex.py" "$DMEM_BIN" "$DMEM_HEX"

echo "Built $NAME -> $IMEM_HEX , $DMEM_HEX , $DUMP"
