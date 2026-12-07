# -----------------------------------------------------------------------------
# Power-state management and multi-clock subsystem verification
#
#   make sim                                build the UVM testbench (Verilator)
#   make run TEST=pm_random_test SEED=3     one test
#   make regress [SEEDS=4]                  every test x seeds
#   make lint                               RTL lint (synthesis view)
#   make bugs                               seeded-bug campaign
# -----------------------------------------------------------------------------
SHELL     := /bin/bash
ROOT      := $(abspath .)
BUILD     ?= $(ROOT)/build
RTL_DIR   ?= $(ROOT)/rtl
VERILATOR ?= verilator
JOBS      ?= $(shell nproc)
UVM_HOME  ?= $(ROOT)/third_party/uvm
TEST      ?= pm_smoke_test
SEED      ?= 1
SEEDS     ?= 3

RTL_SRCS = $(RTL_DIR)/pm_cells.sv $(RTL_DIR)/pm_async_fifo.sv $(RTL_DIR)/pm_domains.sv \
           $(RTL_DIR)/pm_ctrl.sv $(RTL_DIR)/pm_subsystem.sv
DV_SRCS  := dv/tb/pm_ifs.sv dv/sva/pm_sva.sv dv/tb/tb_top.sv
SIM      := $(BUILD)/obj/Vtb_top

VFLAGS := --binary --timing -j $(JOBS) --top-module tb_top -Mdir $(BUILD)/obj \
          --assert --coverage-user -O2 --timescale 1ns/1ps \
          -Wno-fatal -Wno-lint -Wno-style -Wno-SYMRSVDWORD -Wno-CONSTRAINTIGN \
          +define+UVM_NO_DPI +define+UVM_REPORT_DISABLE_FILE_LINE \
          +incdir+$(UVM_HOME)/src +incdir+$(ROOT)/dv/env +incdir+$(ROOT)/dv/tests

.PHONY: all sim run regress lint bugs uvm clean
all: sim

uvm:
	@./scripts/fetch_uvm.sh $(UVM_HOME)

sim: $(SIM)

$(SIM): $(RTL_SRCS) $(DV_SRCS) $(wildcard dv/env/*.svh dv/tests/*.svh) | uvm
	@mkdir -p $(BUILD)
	$(VERILATOR) $(VFLAGS) $(UVM_HOME)/src/uvm_pkg.sv $(RTL_SRCS) $(DV_SRCS) -o Vtb_top \
	  > $(BUILD)/build.log 2>&1 || (tail -40 $(BUILD)/build.log; exit 1)
	@echo "built $(SIM)"

run: sim
	@mkdir -p $(BUILD)/runs
	$(SIM) +UVM_TESTNAME=$(TEST) +verilator+seed+$(SEED) \
	  +verilator+coverage+file+$(BUILD)/runs/$(TEST)_$(SEED).dat | tee $(BUILD)/runs/$(TEST)_$(SEED).log
	@grep -q "TEST PASSED" $(BUILD)/runs/$(TEST)_$(SEED).log

regress: sim
	@./scripts/regress.sh $(SIM) $(BUILD)/regress $(SEEDS)

lint:
	$(VERILATOR) --lint-only -Wall -Wno-DECLFILENAME -Wno-SYNCASYNCNET -DSYNTHESIS \
	  $(RTL_SRCS) --top-module pm_subsystem

bugs:
	python3 scripts/mutation_test.py

clean:
	rm -rf $(BUILD)
