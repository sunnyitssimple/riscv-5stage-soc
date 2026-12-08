# Top-level Makefile for 5-Stage RISC-V SoC
SHELL := /bin/bash
BUILD_DIR  := build
REPORT_DIR := reports/sim
RTL_INC    := -Irtl/core -y rtl/core -y rtl/periph -y rtl/soc
RTL_SRCS   := $(wildcard rtl/core/*.sv rtl/periph/*.sv rtl/soc/*.sv)
SYS_TB     := tb/system/tb_soc.sv

VERILATOR  := verilator
IVERILOG   := iverilog
VVP        := vvp
PYTHON     := python3

.PHONY: all lint sim regress report clean

all: lint regress

$(BUILD_DIR):
	mkdir -p $(BUILD_DIR)

lint: $(BUILD_DIR)
	@echo "=== Running Verilator Lint ==="
	@rm -f $(BUILD_DIR)/lint.log
	@set -o pipefail; \
	for f in $(RTL_SRCS); do \
		echo "Linting $$f"; \
		$(VERILATOR) --lint-only -Wall $(RTL_INC) "$$f" 2>&1 | tee -a $(BUILD_DIR)/lint.log || exit 1; \
	done

sim: $(BUILD_DIR)
	@echo "=== Running System Simulation (cp1_cpi_load_use) ==="
	./scripts/build_sw.sh $(BUILD_DIR)/sw/sim cp1_cpi_load_use sw/tests/cp1_cpi_load_use.S
	$(IVERILOG) -g2012 -Wall -Irtl/core -o $(BUILD_DIR)/tb_soc.vvp $(RTL_SRCS) $(SYS_TB)
	$(VVP) $(BUILD_DIR)/tb_soc.vvp \
		+IMEM=$(BUILD_DIR)/sw/sim/cp1_cpi_load_use_imem.hex \
		+DMEM=$(BUILD_DIR)/sw/sim/cp1_cpi_load_use_dmem.hex \
		+TRACE=$(BUILD_DIR)/sim_trace.log \
		+VCD=$(BUILD_DIR)/sim.vcd | tee $(BUILD_DIR)/sim.log

regress: $(BUILD_DIR)
	@echo "=== Running Full Regression ==="
	$(PYTHON) scripts/run_regress.py

report: $(BUILD_DIR)
	@echo "=== Collecting Reports ==="
	mkdir -p $(REPORT_DIR)
	@for f in lint.log sim.log regress.log; do \
		if [ -f "$(BUILD_DIR)/$$f" ]; then \
			cp "$(BUILD_DIR)/$$f" "$(REPORT_DIR)/$$f"; \
			echo "Copied $(BUILD_DIR)/$$f -> $(REPORT_DIR)/$$f"; \
		fi; \
	done

clean:
	rm -rf $(BUILD_DIR) obj_dir sim_build
	
formal:
	mkdir -p build/formal reports/formal
	bash -o pipefail -c "sby -f --prefix build/formal/riscv_core formal/riscv_core.sby | tee reports/formal/sby_run.log"
