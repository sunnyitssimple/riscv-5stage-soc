import cocotb
from cocotb.clock import Clock
from cocotb.triggers import RisingEdge, Timer

OFF_TXDATA = 0x00
OFF_RXDATA = 0x04
OFF_STATUS = 0x08
OFF_CLKDIV = 0x0C

STAT_TX_FULL  = 1 << 0
STAT_TX_EMPTY = 1 << 1
STAT_RX_VALID = 1 << 2
STAT_RX_FULL  = 1 << 3
STAT_TX_BUSY  = 1 << 4


async def reset_dut(dut):
    dut.rst_n.value = 0
    dut.ren_i.value = 0
    dut.raddr_i.value = 0
    dut.wen_i.value = 0
    dut.wstrb_i.value = 0
    dut.waddr_i.value = 0
    dut.wdata_i.value = 0
    dut.rx_i.value = 1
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


async def capture_tx_byte(dut, clkdiv: int, timeout_cycles: int = 500) -> int:
    """Sample a single 8N1 byte directly from dut.tx_o."""
    for _ in range(timeout_cycles):
        if int(dut.tx_o.value) == 0:
            break
        await RisingEdge(dut.clk)
        await Timer(1, unit="ns")
    else:
        raise AssertionError("Timed out waiting for TX start bit")

    # Advance to center of start bit and verify still low
    for _ in range(clkdiv // 2):
        await RisingEdge(dut.clk)
        await Timer(1, unit="ns")
    assert int(dut.tx_o.value) == 0, "TX start bit glitch"

    byte_val = 0
    for bit in range(8):
        for _ in range(clkdiv):
            await RisingEdge(dut.clk)
            await Timer(1, unit="ns")
        byte_val |= (int(dut.tx_o.value) & 1) << bit

    # Sample stop bit
    for _ in range(clkdiv):
        await RisingEdge(dut.clk)
        await Timer(1, unit="ns")
    assert int(dut.tx_o.value) == 1, "TX stop bit was not HIGH"
    return byte_val


async def drive_rx_frame(dut, byte_val: int, clkdiv: int, stop_bit: int = 1):
    """Bit-bang an 8N1 frame onto dut.rx_i."""
    bits = [0] + [(byte_val >> i) & 1 for i in range(8)] + [stop_bit]
    for b in bits:
        dut.rx_i.value = b
        for _ in range(clkdiv):
            await RisingEdge(dut.clk)
            await Timer(1, unit="ns")
    dut.rx_i.value = 1


@cocotb.test()
async def test_uart_reset_and_tx_frames(dut):
    cocotb.start_soon(Clock(dut.clk, 10, unit="ns").start())
    await reset_dut(dut)

    # 1. Reset values
    assert int(dut.tx_o.value) == 1, "tx_o must idle HIGH out of reset"
    assert await mmio_read(dut, OFF_CLKDIV) == 868
    assert await mmio_read(dut, OFF_STATUS) == STAT_TX_EMPTY
    assert await mmio_read(dut, OFF_RXDATA) == 0x80000000

    # 2. Test both CLKDIV=16 and clamped minimum CLKDIV=4 (writing 2 clamps to 4)
    for write_div, eff_div, msg in [
        (16, 16, b"RV32!"),
        (2,  4,  b"\x00\x55\xAA\xFF"),
    ]:
        await mmio_write(dut, OFF_CLKDIV, write_div)
        assert await mmio_read(dut, OFF_CLKDIV) == write_div

        # Start TX monitor concurrently before pushing bytes
        async def collect():
            return bytes([await capture_tx_byte(dut, eff_div) for _ in msg])

        rx_task = cocotb.start_soon(collect())
        for b in msg:
            await mmio_write(dut, OFF_TXDATA, b)

        got = await rx_task
        assert got == msg, f"TX mismatch (div={eff_div}): exp={msg!r}, got={got!r}"

        # Wait until transmitter finishes stop bit and returns idle
        for _ in range(eff_div * 2):
            st = await mmio_read(dut, OFF_STATUS)
            if (st & STAT_TX_EMPTY) and not (st & STAT_TX_BUSY):
                break
        assert (st & STAT_TX_EMPTY) and not (st & STAT_TX_BUSY), "TX did not return idle"

    dut._log.info("Passed UART reset, CLKDIV clamp, and 8N1 TX framing checks.")


@cocotb.test()
async def test_uart_rx_glitch_and_framing(dut):
    cocotb.start_soon(Clock(dut.clk, 10, unit="ns").start())
    await reset_dut(dut)
    await mmio_write(dut, OFF_CLKDIV, 16)

    # 1. Short 2-cycle low glitch on RX must be ignored
    dut.rx_i.value = 0
    await RisingEdge(dut.clk)
    await RisingEdge(dut.clk)
    dut.rx_i.value = 1
    for _ in range(30):
        await RisingEdge(dut.clk)
    assert (await mmio_read(dut, OFF_STATUS) & STAT_RX_VALID) == 0, "Glitch pushed garbage byte!"

    # 2. Frame with invalid stop bit (0) must be discarded
    await drive_rx_frame(dut, 0xA5, 16, stop_bit=0)
    for _ in range(20):
        await RisingEdge(dut.clk)
    assert (await mmio_read(dut, OFF_STATUS) & STAT_RX_VALID) == 0, "Framing error was not rejected!"

    # 3. Valid multi-byte burst received in exact FIFO order
    payload = [0x00, 0x55, 0xAA, 0xFF, 0x42]
    for b in payload:
        await drive_rx_frame(dut, b, 16, stop_bit=1)
        await RisingEdge(dut.clk)
        await RisingEdge(dut.clk)

    st = await mmio_read(dut, OFF_STATUS)
    assert (st & STAT_RX_VALID) != 0

    for exp in payload:
        val = await mmio_read(dut, OFF_RXDATA)
        assert val == exp, f"RX FIFO mismatch: exp=0x{exp:02x}, got=0x{val:08x}"

    # FIFO now empty again
    assert await mmio_read(dut, OFF_RXDATA) == 0x80000000
    assert (await mmio_read(dut, OFF_STATUS) & STAT_RX_VALID) == 0

    dut._log.info("Passed UART RX glitch rejection, bad-stop rejection, and FIFO readback.")


@cocotb.test()
async def test_uart_loopback_and_fifo_full(dut):
    cocotb.start_soon(Clock(dut.clk, 10, unit="ns").start())
    await reset_dut(dut)
    await mmio_write(dut, OFF_CLKDIV, 8)

    # Wire external loopback rx_i <= tx_o continuously
    running = True

    async def loopback():
        while running:
            dut.rx_i.value = int(dut.tx_o.value)
            await RisingEdge(dut.clk)
            await Timer(1, unit="ns")

    lb_task = cocotb.start_soon(loopback())

    # Push 18 bytes back-to-back:
    #   Byte 0 is immediately popped into the shifter on the next cycle,
    #   Bytes 1..16 fill the 16-entry FIFO (TX_FULL asserts!),
    #   Byte 17 is dropped cleanly because TX_FULL == 1.
    sent = []
    saw_full = False
    for i in range(18):
        st = await mmio_read(dut, OFF_STATUS)
        if st & STAT_TX_FULL:
            saw_full = True
            # Attempt overflow write (must be ignored safely)
            await mmio_write(dut, OFF_TXDATA, 0xEE)
        else:
            b = (0x30 + i) & 0xFF
            await mmio_write(dut, OFF_TXDATA, b)
            sent.append(b)

    assert saw_full, "TX_FULL never asserted during rapid burst!"
    assert len(sent) >= 16

    # Read back all transmitted bytes via RX FIFO
    received = []
    for _ in range(3000):
        st = await mmio_read(dut, OFF_STATUS)
        if st & STAT_RX_VALID:
            received.append(await mmio_read(dut, OFF_RXDATA))
            if len(received) == len(sent):
                break
        await RisingEdge(dut.clk)

    running = False
    await lb_task

    assert received == sent, f"Loopback mismatch:\n  sent={sent}\n  got ={received}"
    dut._log.info(f"Passed {len(sent)}-byte loopback burst and TX_FULL backpressure check.")
