SHELL := /bin/bash
.SHELLFLAGS := -eu -o pipefail -c
TOP ?= rcvt_axi_rd_seg_fsm
TB ?= tb_rcvt_axi_rd_seg_fsm
RTL ?= rtl/$(TOP).sv
TB_SRC ?= tb/$(TB).sv
BUILD := build
WAVE := $(BUILD)/$(TOP)_function.vcd
FUNC_TB := tb_$(TOP)_function
FUNC_TB_SRC := tb/$(FUNC_TB).sv
SIM_ARGS ?=
IVERILOG ?= iverilog
VVP ?= vvp
VERILATOR ?= verilator
YOSYS ?= yosys
GTKWAVE ?= gtkwave
PYTHON ?= python3
COV_SCRIPT := sim/check_functional_coverage.py

.PHONY: all help versions check io_check functional_check sim coverage lint synth gate_sim wave clean
all: check
help:
	@echo 'Functional v1: make check / make sim / make coverage / make io_check / make lint / make wave'
	@echo 'Synthesis/gate_sim are not yet configured for this functional implementation.'
versions:
	$(IVERILOG) -V | sed -n '1p'
	$(VERILATOR) --version
	$(YOSYS) -V
check: versions lint io_check functional_check
$(BUILD):
	mkdir -p $(BUILD)
# Unused reserved ARORDER fields and legacy parameters are intentional.
lint: | $(BUILD)
	$(VERILATOR) --lint-only --top-module $(TOP) -Wall -Wno-UNUSEDSIGNAL -Wno-UNUSEDPARAM $(RTL) 2>&1 | tee $(BUILD)/lint.log
io_check: | $(BUILD)
	$(IVERILOG) -g2012 -Wall -s $(TB) -o $(BUILD)/io_simv $(RTL) $(TB_SRC) 2>&1 | tee $(BUILD)/compile.log
	$(VVP) $(BUILD)/io_simv | tee $(BUILD)/io_check.log
	grep -q 'IO CHECK PASS' $(BUILD)/io_check.log
$(BUILD)/functional_simv: $(RTL) $(FUNC_TB_SRC) | $(BUILD)
	$(IVERILOG) -g2012 -Wall -s $(FUNC_TB) -o $@ $(RTL) $(FUNC_TB_SRC) 2>&1 | tee $(BUILD)/functional_compile.log
functional_check: $(BUILD)/functional_simv
	$(VVP) $(BUILD)/functional_simv $(SIM_ARGS) | tee $(BUILD)/functional_check.log
	grep -q 'FUNCTIONAL CHECK PASS' $(BUILD)/functional_check.log
	$(PYTHON) $(COV_SCRIPT) $(BUILD)/functional_check.log --out $(BUILD)
sim: functional_check
coverage: functional_check
wave: $(BUILD)/functional_simv
	$(VVP) $(BUILD)/functional_simv +WAVE | tee $(BUILD)/functional_check.log
	grep -q 'FUNCTIONAL CHECK PASS' $(BUILD)/functional_check.log
	$(PYTHON) $(COV_SCRIPT) $(BUILD)/functional_check.log --out $(BUILD)
	$(GTKWAVE) $(WAVE)
synth gate_sim:
	@echo 'Not enabled: functional ASIC synthesis/gate simulation flow not configured yet.' >&2
	@exit 1
clean:
	rm -f -- $(BUILD)/io_simv $(BUILD)/functional_simv $(WAVE) $(BUILD)/$(TOP).vcd $(BUILD)/compile.log $(BUILD)/functional_compile.log $(BUILD)/io_check.log $(BUILD)/functional_check.log $(BUILD)/lint.log $(BUILD)/functional_coverage.csv $(BUILD)/functional_coverage.md
