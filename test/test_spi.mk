SIM ?= icarus
TOPLEVEL_LANG ?= verilog

VERILOG_SOURCES += $(wildcard $(PWD)/../src/*.v) \
                   $(PWD)/../fpga/tt_wrapper.v $(PWD)/../fpga/spi_apb.v \
                   $(PWD)/spi_tb.v
COMPILE_ARGS += -DSYNTH_FPGA
TOPLEVEL = spi_tb
COCOTB_TEST_MODULES = spi_test

include $(shell cocotb-config --makefiles)/Makefile.sim
