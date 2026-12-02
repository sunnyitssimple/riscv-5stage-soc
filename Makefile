# Top-level Makefile for 5-Stage RISC-V SoC

BUILD_DIR  := build
REPORT_DIR := reports/sim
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
	$(VERILATOR) --lint-only -Wall $(RTL_SRCS) 2>&1 | tee $(BUILD_DIR)/lint.log

sim: $(BUILD_DIR)
	@echo "=== Running System Simulation ==="
	$(IVERILOG) -g2012 -Wall -o $(BUILD_DIR)/tb_soc.vvp $(RTL_SRCS) $(SYS_TB)
	$(VVP) $(BUILD_DIR)/tb_soc.vvp | tee $(BUILD_DIR)/sim.log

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
