import cocotb
from cocotb.clock import Clock
from cocotb.triggers import RisingEdge, Timer


async def reset_dut(dut):
    dut.rst_n.value = 0
    dut.core_ren_i.value = 0
    dut.core_raddr_i.value = 0
    dut.core_wen_i.value = 0
    dut.core_waddr_i.value = 0
    dut.core_wdata_i.value = 0
    dut.core_wstrb_i.value = 0
    dut.dmem_rdata_i.value = 0x1111_1111
    dut.clint_rdata_i.value = 0x2222_2222
    dut.uart_rdata_i.value = 0x3333_3333
    dut.gpio_rdata_i.value = 0x4444_4444
    await RisingEdge(dut.clk)
    await RisingEdge(dut.clk)
    await Timer(1, unit="ns")
    dut.rst_n.value = 1
    await Timer(1, unit="ns")


@cocotb.test()
async def test_bus_decode_isolation_and_read_mux(dut):
    cocotb.start_soon(Clock(dut.clk, 10, unit="ns").start())
    await reset_dut(dut)

    # (address, exp_slave_tuple (dmem, clint, uart, gpio), exp_rdata)
    cases = [
        (0x1000_0000, (1, 0, 0, 0), 0x1111_1111),  # DMEM base
        (0x1000_7FFC, (1, 0, 0, 0), 0x1111_1111),  # DMEM top word
        (0x1000_8000, (0, 0, 0, 0), 0x0000_0000),  # Just past 32 KB DMEM -> unmapped!
        (0x0200_4000, (0, 1, 0, 0), 0x2222_2222),  # CLINT mtimecmp
        (0x0200_BFF8, (0, 1, 0, 0), 0x2222_2222),  # CLINT mtime
        (0x2000_0008, (0, 0, 1, 0), 0x3333_3333),  # UART status
        (0x2001_0004, (0, 0, 0, 1), 0x4444_4444),  # GPIO IN
        (0x2002_0000, (0, 0, 0, 0), 0x0000_0000),  # Unmapped peripheral slot
        (0x4000_0000, (0, 0, 0, 0), 0x0000_0000),  # Testbench HALT_ADDR -> no slave selected!
        (0x0000_0000, (0, 0, 0, 0), 0x0000_0000),  # IMEM region -> unmapped on data bus
    ]

    for addr, exp_sel, exp_rdata in cases:
        # 1. Check read decode + 1-cycle synchronous read-return mux
        dut.core_ren_i.value = 1
        dut.core_raddr_i.value = addr
        dut.core_wen_i.value = 0
        await Timer(1, unit="ns")

        got_ren = (
            int(dut.dmem_ren_o.value),
            int(dut.clint_ren_o.value),
            int(dut.uart_ren_o.value),
            int(dut.gpio_ren_o.value),
        )
        assert got_ren == exp_sel, f"Read decode mismatch at 0x{addr:08x}: exp={exp_sel}, got={got_ren}"
        assert sum(got_ren) <= 1, f"Multiple read slaves selected at 0x{addr:08x}!"

        await RisingEdge(dut.clk)
        await Timer(1, unit="ns")
        dut.core_ren_i.value = 0
        got_rdata = int(dut.core_rdata_o.value)
        assert got_rdata == exp_rdata, (
            f"Read mux mismatch at 0x{addr:08x}: exp=0x{exp_rdata:08x}, got=0x{got_rdata:08x}"
        )

        # 2. Check write decode + offset/data/strobe forwarding
        dut.core_wen_i.value = 1
        dut.core_waddr_i.value = addr
        dut.core_wdata_i.value = 0xCAFE_BABE
        dut.core_wstrb_i.value = 0x5
        await Timer(1, unit="ns")

        got_wen = (
            int(dut.dmem_wen_o.value),
            int(dut.clint_wen_o.value),
            int(dut.uart_wen_o.value),
            int(dut.gpio_wen_o.value),
        )
        assert got_wen == exp_sel, f"Write decode mismatch at 0x{addr:08x}: exp={exp_sel}, got={got_wen}"
        assert int(dut.dmem_waddr_o.value) == addr
        assert int(dut.clint_waddr_o.value) == (addr & 0xFFFF)
        assert int(dut.uart_waddr_o.value) == (addr & 0xFFFF)
        assert int(dut.gpio_waddr_o.value) == (addr & 0xFFFF)
        assert int(dut.gpio_wdata_o.value) == 0xCAFE_BABE
        assert int(dut.gpio_wstrb_o.value) == 0x5
        dut.core_wen_i.value = 0

    dut._log.info("Passed bus decode isolation and 1-cycle read-return mux checks.")


@cocotb.test()
async def test_bus_simultaneous_read_and_write(dut):
    cocotb.start_soon(Clock(dut.clk, 10, unit="ns").start())
    await reset_dut(dut)

    # Simultaneous read from UART (EX stage) and write to GPIO (MEM stage)
    dut.core_ren_i.value = 1
    dut.core_raddr_i.value = 0x2000_0008
    dut.core_wen_i.value = 1
    dut.core_waddr_i.value = 0x2001_0000
    dut.core_wdata_i.value = 0x0000_00FF
    dut.core_wstrb_i.value = 0xF
    await Timer(1, unit="ns")

    assert int(dut.uart_ren_o.value) == 1 and int(dut.gpio_ren_o.value) == 0
    assert int(dut.gpio_wen_o.value) == 1 and int(dut.uart_wen_o.value) == 0

    await RisingEdge(dut.clk)
    await Timer(1, unit="ns")
    assert int(dut.core_rdata_o.value) == 0x3333_3333

    dut._log.info("Passed simultaneous cross-peripheral read/write check.")
