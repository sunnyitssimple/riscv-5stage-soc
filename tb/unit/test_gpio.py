import cocotb
from cocotb.clock import Clock
from cocotb.triggers import RisingEdge, Timer

OFF_OUT     = 0x00
OFF_IN      = 0x04
OFF_OUT_SET = 0x08
OFF_OUT_CLR = 0x0C
OFF_OUT_TGL = 0x10


async def reset_dut(dut):
    dut.rst_n.value = 0
    dut.ren_i.value = 0
    dut.raddr_i.value = 0
    dut.wen_i.value = 0
    dut.wstrb_i.value = 0
    dut.waddr_i.value = 0
    dut.wdata_i.value = 0
    dut.gpio_in_i.value = 0
    await RisingEdge(dut.clk)
    await RisingEdge(dut.clk)
    await Timer(1, unit="ns")
    dut.rst_n.value = 1
    await Timer(1, unit="ns")


async def mmio_write(dut, off: int, val: int, strb: int = 0xF):
    dut.wen_i.value = 1
    dut.wstrb_i.value = strb
    dut.waddr_i.value = off
    dut.wdata_i.value = val & 0xFFFFFFFF
    await RisingEdge(dut.clk)
    await Timer(1, unit="ns")
    dut.wen_i.value = 0


async def mmio_read(dut, off: int) -> int:
    dut.ren_i.value = 1
    dut.raddr_i.value = off
    await RisingEdge(dut.clk)
    await Timer(1, unit="ns")
    dut.ren_i.value = 0
    return int(dut.rdata_o.value)


@cocotb.test()
async def test_gpio_out_and_atomic_ops(dut):
    cocotb.start_soon(Clock(dut.clk, 10, unit="ns").start())
    await reset_dut(dut)

    # 1. Reset state
    assert int(dut.gpio_out_o.value) == 0
    assert await mmio_read(dut, OFF_OUT) == 0
    assert await mmio_read(dut, OFF_IN) == 0

    # 2. Direct OUT write (upper 16 bits ignored) + readback
    await mmio_write(dut, OFF_OUT, 0xFFFF_A55A)
    assert int(dut.gpio_out_o.value) == 0xA55A
    assert await mmio_read(dut, OFF_OUT) == 0x0000_A55A

    # 3. Byte-strobed writes preserve the other byte
    await mmio_write(dut, OFF_OUT, 0x0000_003C, strb=0b0001)
    assert int(dut.gpio_out_o.value) == 0xA53C
    await mmio_write(dut, OFF_OUT, 0x0000_4200, strb=0b0010)
    assert int(dut.gpio_out_o.value) == 0x423C

    # 4. Atomic SET / CLR / TGL
    await mmio_write(dut, OFF_OUT_SET, 0x0003)
    assert int(dut.gpio_out_o.value) == 0x423F
    await mmio_write(dut, OFF_OUT_CLR, 0x400F)
    assert int(dut.gpio_out_o.value) == 0x0230
    await mmio_write(dut, OFF_OUT_TGL, 0x0FF0)
    assert int(dut.gpio_out_o.value) == 0x0DC0

    # Byte-strobed TGL only affects enabled byte
    await mmio_write(dut, OFF_OUT_TGL, 0xFFFF, strb=0b0001)
    assert int(dut.gpio_out_o.value) == 0x0D3F

    # 5. Unmapped offset write & read
    await mmio_write(dut, 0x0040, 0xFFFF)
    assert int(dut.gpio_out_o.value) == 0x0D3F
    assert await mmio_read(dut, 0x0040) == 0

    dut._log.info("Passed GPIO OUT, byte-strobe, and atomic SET/CLR/TGL checks.")


@cocotb.test()
async def test_gpio_input_synchronizer(dut):
    cocotb.start_soon(Clock(dut.clk, 10, unit="ns").start())
    await reset_dut(dut)

    # Change external switch pins
    dut.gpio_in_i.value = 0xBEEF
    await Timer(1, unit="ns")

    # After 1 clock edge, value is only in sync1_q -> IN read must still see old 0
    assert await mmio_read(dut, OFF_IN) == 0x0000

    # After 2nd clock edge, sync2_q latches 0xBEEF; next read returns 0xBEEF
    await RisingEdge(dut.clk)
    await Timer(1, unit="ns")
    assert await mmio_read(dut, OFF_IN) == 0xBEEF

    # Verify update to new pattern after 2 sync clocks
    dut.gpio_in_i.value = 0x1234
    await RisingEdge(dut.clk)
    await RisingEdge(dut.clk)
    await Timer(1, unit="ns")
    assert await mmio_read(dut, OFF_IN) == 0x1234

    dut._log.info("Passed GPIO 2-flop input synchronizer checks.")
