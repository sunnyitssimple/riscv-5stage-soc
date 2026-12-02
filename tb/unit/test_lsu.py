import random
import cocotb
from cocotb.triggers import Timer

MEM_BYTE, MEM_HALF, MEM_WORD = 0, 1, 2
MASK32 = 0xFFFFFFFF


def sext(val: int, bits: int) -> int:
    sign_bit = 1 << (bits - 1)
    return (((val & ((1 << bits) - 1)) ^ sign_bit) - sign_bit) & MASK32


def apply_strobed_write(mem_word: int, wen: int, wstrb: int, wdata: int) -> int:
    """Simulate a 32-bit BRAM word write with 4 byte-enable strobes."""
    if not wen:
        return mem_word
    out = mem_word
    for lane in range(4):
        if (wstrb >> lane) & 1:
            mask = 0xFF << (lane * 8)
            out = (out & ~mask) | (wdata & mask)
    return out


def golden_lsu(valid, ren, wen, size, unsigned, squash, addr, sdata, rdata):
    addr &= MASK32
    sdata &= MASK32
    rdata &= MASK32
    off = addr & 0x3

    if size == MEM_BYTE:
        mis = 0
    elif size == MEM_HALF:
        mis = off & 1
    elif size == MEM_WORD:
        mis = int(off != 0)
    else:
        mis = 0

    load_mis = int(bool(valid) and bool(ren) and bool(mis))
    store_mis = int(bool(valid) and bool(wen) and bool(mis))

    # Load formatting
    if size == MEM_BYTE:
        b = (rdata >> (off * 8)) & 0xFF
        load_data = b if unsigned else sext(b, 8)
    elif size == MEM_HALF:
        h = (rdata >> (16 if (off & 2) else 0)) & 0xFFFF
        load_data = h if unsigned else sext(h, 16)
    elif size == MEM_WORD:
        load_data = rdata
    else:
        load_data = 0

    # Store formatting
    raw_strb = 0
    wdata = 0
    if size == MEM_BYTE:
        raw_strb = 1 << off
        wdata = (sdata & 0xFF) << (off * 8)
    elif size == MEM_HALF:
        if off == 0:
            raw_strb = 0x3
            wdata = sdata & 0xFFFF
        elif off == 2:
            raw_strb = 0xC
            wdata = (sdata & 0xFFFF) << 16
    elif size == MEM_WORD:
        if off == 0:
            raw_strb = 0xF
            wdata = sdata

    dmem_wen = int(bool(valid) and bool(wen) and (not store_mis) and (not squash))
    dmem_wstrb = raw_strb if dmem_wen else 0
    return load_data, dmem_wen, addr, wdata, dmem_wstrb, load_mis, store_mis


async def drive_and_check(dut, valid, ren, wen, size, unsigned, squash, addr, sdata, rdata):
    dut.valid_i.value = valid
    dut.mem_ren_i.value = ren
    dut.mem_wen_i.value = wen
    dut.mem_size_i.value = size
    dut.mem_unsigned_i.value = unsigned
    dut.trap_squash_i.value = squash
    dut.addr_i.value = addr & MASK32
    dut.store_data_i.value = sdata & MASK32
    dut.mem_rdata_i.value = rdata & MASK32
    await Timer(1, unit="ns")

    exp = golden_lsu(valid, ren, wen, size, unsigned, squash, addr, sdata, rdata)
    got = (
        int(dut.load_data_o.value),
        int(dut.dmem_wen_o.value),
        int(dut.dmem_waddr_o.value),
        int(dut.dmem_wdata_o.value),
        int(dut.dmem_wstrb_o.value),
        int(dut.load_misaligned_o.value),
        int(dut.store_misaligned_o.value),
    )
    assert got == exp, (
        f"LSU MISMATCH: v={valid} ren={ren} wen={wen} sz={size} u={unsigned} sq={squash} "
        f"addr=0x{addr:08x} sdata=0x{sdata:08x} rdata=0x{rdata:08x}\n"
        f"  exp={tuple(hex(x) for x in exp)}\n"
        f"  got={tuple(hex(x) for x in got)}"
    )
    return got


@cocotb.test()
async def test_lsu_loads_all_sizes_offsets(dut):
    # Bytes mix negative (0x81, 0xFE) and positive (0x7A, 0x05) values
    word = 0x817AFE05
    base = 0x10000040

    for size in (MEM_BYTE, MEM_HALF, MEM_WORD):
        for unsigned in (0, 1):
            if size == MEM_WORD and unsigned == 1:
                continue
            for off in range(4):
                await drive_and_check(dut, 1, 1, 0, size, unsigned, 0, base + off, 0, word)
                # Bubble must never raise load_misaligned_o
                await drive_and_check(dut, 0, 1, 0, size, unsigned, 0, base + off, 0, word)

    dut._log.info("Passed all load sizes, sign/zero extensions, offsets, and alignment checks.")


@cocotb.test()
async def test_lsu_stores_preserve_neighbors_and_squash(dut):
    base = 0x10000100
    init_word = 0x11223344

    # 1. Byte stores at every offset must modify ONLY that single byte
    expected_sb = [
        0x112233AA,  # offset 0
        0x1122AA44,  # offset 1
        0x11AA3344,  # offset 2
        0xAA223344,  # offset 3
    ]
    for off in range(4):
        _, wen, _, wdata, wstrb, _, mis = await drive_and_check(
            dut, 1, 0, 1, MEM_BYTE, 0, 0, base + off, 0xDEADBEAA, 0
        )
        assert mis == 0
        new_word = apply_strobed_write(init_word, wen, wstrb, wdata)
        assert new_word == expected_sb[off], (
            f"SB offset {off} corrupted neighbor bytes: exp=0x{expected_sb[off]:08x}, got=0x{new_word:08x}"
        )

    # 2. Halfword stores at offsets 0 and 2 preserve the other halfword; 1 and 3 trap & block write
    for off, exp_word, exp_mis in [
        (0, 0x1122BEEF, 0),
        (1, init_word,  1),
        (2, 0xBEEF3344, 0),
        (3, init_word,  1),
    ]:
        _, wen, _, wdata, wstrb, _, mis = await drive_and_check(
            dut, 1, 0, 1, MEM_HALF, 0, 0, base + off, 0xCAFEBEEF, 0
        )
        assert mis == exp_mis
        new_word = apply_strobed_write(init_word, wen, wstrb, wdata)
        assert new_word == exp_word, (
            f"SH offset {off} mismatch: exp=0x{exp_word:08x}, got=0x{new_word:08x}"
        )

    # 3. Word stores at offset 0 replace all 4 bytes; offsets 1..3 trap & leave memory untouched
    for off in range(4):
        _, wen, _, wdata, wstrb, _, mis = await drive_and_check(
            dut, 1, 0, 1, MEM_WORD, 0, 0, base + off, 0xDEADBEEF, 0
        )
        new_word = apply_strobed_write(init_word, wen, wstrb, wdata)
        exp_word = 0xDEADBEEF if off == 0 else init_word
        assert mis == int(off != 0)
        assert new_word == exp_word

    # 4. Trap squash (CP2) and invalid bubble must block aligned stores completely
    for valid, squash in [(1, 1), (0, 0), (0, 1)]:
        _, wen, _, wdata, wstrb, _, _ = await drive_and_check(
            dut, valid, 0, 1, MEM_WORD, 0, squash, base, 0xDEADBEEF, 0
        )
        assert wen == 0 and wstrb == 0
        assert apply_strobed_write(init_word, wen, wstrb, wdata) == init_word

    dut._log.info("Passed all store neighbor-byte preservation, alignment, and squash checks.")


@cocotb.test()
async def test_lsu_random_2k(dut):
    rng = random.Random(202609)
    for _ in range(2000):
        valid = rng.randint(0, 1)
        kind = rng.randrange(3)
        ren = int(kind == 1)
        wen = int(kind == 2)
        size = rng.choice([MEM_BYTE, MEM_HALF, MEM_WORD])
        unsigned = rng.randint(0, 1)
        squash = rng.randint(0, 1)
        addr = rng.getrandbits(32)
        sdata = rng.getrandbits(32)
        rdata = rng.getrandbits(32)
        await drive_and_check(dut, valid, ren, wen, size, unsigned, squash, addr, sdata, rdata)

    dut._log.info("Passed 2000 randomized LSU vectors with 0 mismatches.")
