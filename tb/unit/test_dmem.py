import cocotb
from cocotb.clock import Clock
from cocotb.triggers import RisingEdge, Timer


@cocotb.test()
async def test_dmem_sync_read_and_byte_writes(dut):
    cocotb.start_soon(Clock(dut.clk, 10, unit="ns").start())

    dut.ren_i.value = 0
    dut.raddr_i.value = 0
    dut.wen_i.value = 0
    dut.wstrb_i.value = 0
    dut.waddr_i.value = 0
    dut.wdata_i.value = 0
    await RisingEdge(dut.clk)

    # 1. Write full word 0x11223344 at 0x10000010 (word index 4)
    dut.wen_i.value = 1
    dut.wstrb_i.value = 0xF
    dut.waddr_i.value = 0x10000010
    dut.wdata_i.value = 0x11223344
    await RisingEdge(dut.clk)
    dut.wen_i.value = 0

    # 2. Issue synchronous read; verify 1-cycle latency
    dut.ren_i.value = 1
    dut.raddr_i.value = 0x10000010
    await RisingEdge(dut.clk)
    await Timer(1, unit="ns")
    assert int(dut.rdata_o.value) == 0x11223344, f"Word read mismatch: 0x{int(dut.rdata_o.value):08x}"

    # 3. Byte write to lane 1 only (0xAA) + simultaneous read of word 4 on read port
    dut.wen_i.value = 1
    dut.wstrb_i.value = 0b0010
    dut.waddr_i.value = 0x10000010
    dut.wdata_i.value = 0x0000AA00
    # Also write word 5 on the next cycle while reading updated word 4 (dual-port test)
    await RisingEdge(dut.clk)

    dut.wen_i.value = 1
    dut.wstrb_i.value = 0xF
    dut.waddr_i.value = 0x10000014
    dut.wdata_i.value = 0xCAFEBABE
    dut.ren_i.value = 1
    dut.raddr_i.value = 0x10000010
    await RisingEdge(dut.clk)
    await Timer(1, unit="ns")
    assert int(dut.rdata_o.value) == 0x1122AA44, (
        f"Byte-strobe write corrupted neighbors: 0x{int(dut.rdata_o.value):08x}"
    )

    # 4. Read back word 5 written during simultaneous dual-port access
    dut.wen_i.value = 0
    dut.ren_i.value = 1
    dut.raddr_i.value = 0x10000014
    await RisingEdge(dut.clk)
    await Timer(1, unit="ns")
    assert int(dut.rdata_o.value) == 0xCAFEBABE, (
        f"Dual-port write mismatch: 0x{int(dut.rdata_o.value):08x}"
    )

    dut._log.info("Passed DMEM 1-cycle sync read, byte-strobe, and dual-port checks.")
