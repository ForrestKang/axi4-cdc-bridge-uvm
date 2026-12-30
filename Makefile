# Unified Makefile for AXI4 Gray-Code Async FIFO CDC & Cross-Width Bridge UVM 1.2
SIM        ?= vcs
TEST       ?= smoke_test
SEED       ?= 17
N_OPS      ?= 40
S_HALF_NS  ?= 5.0
M_HALF_NS  ?= 10.0
COV        ?= 1
OUT_DIR    ?= build_make
VIVADO_BIN ?= $(XILINX_VIVADO)/bin

RTL_CDC  = rtl/cdc_async_fifo.v rtl/axi_cdc.v
RTL_FULL = $(RTL_CDC) rtl/axi_adapter_wr.v rtl/axi_adapter_rd.v rtl/axi_adapter.v rtl/axi_cdc_bridge_top.v
TB_SRCS  = tb/axi4_s_if.sv tb/axi4_m_if.sv tb/axi4_proto_sva.sv tb/axi4_gray_cdc_sva.sv tb/axi4_pkg.sv tb/top.sv

VCS_COV = $(if $(filter 1,$(COV)),-cm line+cond+fsm+tgl+branch -cm_dir $(OUT_DIR)/cov.vdb,)

.PHONY: compile run width regress cov clean

compile:
	mkdir -p $(OUT_DIR)
ifeq ($(SIM),vcs)
	vcs -full64 -sverilog -ntb_opts uvm-1.2 -timescale=1ns/1ps -debug_access+all \
	  -top top $(VCS_COV) $(RTL_CDC) $(TB_SRCS) -o $(OUT_DIR)/simv -l $(OUT_DIR)/compile.log
else
	cd $(OUT_DIR) && $(VIVADO_BIN)/xvlog.bat -sv -L uvm $(addprefix ../,$(RTL_CDC) $(TB_SRCS)) --log compile.log
	cd $(OUT_DIR) && $(VIVADO_BIN)/xelab.bat --mt 2 -L uvm -timescale 1ns/1ps \
	  $(if $(filter 1,$(COV)),-cc_type sbct -cov_db_name axi4_cc -cov_db_dir cc_dir,) \
	  -s snapshot top --log elab.log
endif

run:
ifeq ($(SIM),vcs)
	$(OUT_DIR)/simv +UVM_TESTNAME=$(TEST) +SEED=$(SEED) +N_OPS=$(N_OPS) \
	  +S_HALF_NS=$(S_HALF_NS) +M_HALF_NS=$(M_HALF_NS) +ntb_random_seed=$(SEED) \
	  $(if $(filter 1,$(COV)),-cm line+cond+fsm+tgl+branch -cm_dir $(OUT_DIR)/cov.vdb -cm_name $(TEST)_$(SEED),) \
	  -l $(OUT_DIR)/$(TEST)_$(SEED).log
else
	cd $(OUT_DIR) && $(VIVADO_BIN)/xsim.bat snapshot -R -sv_seed $(SEED) \
	  -testplusarg "UVM_TESTNAME=$(TEST)" -testplusarg "SEED=$(SEED)" -testplusarg "N_OPS=$(N_OPS)" \
	  -testplusarg "S_HALF_NS=$(S_HALF_NS)" -testplusarg "M_HALF_NS=$(M_HALF_NS)" \
	  --log $(TEST)_$(SEED).log
endif

width:
	mkdir -p $(OUT_DIR)/width
ifeq ($(SIM),vcs)
	vcs -full64 -sverilog -timescale=1ns/1ps -top axi4_bridge_width_tb $(RTL_FULL) tb/axi4_bridge_width_tb.sv \
	  -o $(OUT_DIR)/width/simv -l $(OUT_DIR)/width/compile.log
	$(OUT_DIR)/width/simv -l $(OUT_DIR)/width/width.log
else
	cd $(OUT_DIR)/width && $(VIVADO_BIN)/xvlog.bat -sv $(addprefix ../../,$(RTL_FULL) tb/axi4_bridge_width_tb.sv) --log compile.log
	cd $(OUT_DIR)/width && $(VIVADO_BIN)/xelab.bat --mt 2 -timescale 1ns/1ps -s snapshot axi4_bridge_width_tb --log elab.log
	cd $(OUT_DIR)/width && $(VIVADO_BIN)/xsim.bat snapshot -R --log width.log
endif

regress:
ifeq ($(SIM),vcs)
	bash scripts/run_vcs.sh
else
	python scripts/run_regression.py --sim xsim --suite full
endif

cov:
ifeq ($(SIM),vcs)
	urg -full64 -dir $(OUT_DIR)/cov.vdb -report $(OUT_DIR)/urg_report -format both
else
	$(VIVADO_BIN)/xcrg.bat -cov_db_dir $(OUT_DIR)/cc_dir -report_dir $(OUT_DIR)/cc_rep -report_format html
endif

clean:
	rm -rf $(OUT_DIR)
