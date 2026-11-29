TARGET = femto-bio
TOP = tt_ecp5_wrapper

INITFILE ?= blink.hex
INIT_IMAGE = ../bioasm/$(INITFILE)

OBJS += tt_wrapper.v spi_apb.v ../src/*.v

all: ${TARGET}.bit

../bioasm/%.hex: ../bioasm/%.s
	$(MAKE) -C ../bioasm PROJECT_NAME=$* $*.hex

# ABC9 uses a 14 ns pre-route mapping target. The board clock is set in tt-ecp.lpf.
$(TARGET).ys: $(OBJS) Makefile $(INIT_IMAGE)
	yosys -p "scratchpad -set abc9.D 14000; synth_ecp5 -top ${TOP} -json $@" -DSYNTH_FPGA -DINIT_FILENAME=\"$(INIT_IMAGE)\" $(OBJS) > yosys.log
	@grep Warn yosys.log || true
	@grep Error yosys.log || true
	@egrep "[0-9]+ submodules" yosys.log | head -1
	@awk '/^=== design hierarchy ===$$/ { hierarchy = 1; ff = dpr = 0; next } \
	      hierarchy && $$2 == "TRELLIS_FF" { ff = $$1 } \
	      hierarchy && $$2 == "TRELLIS_DPR16X4" { dpr = $$1 } \
	      END { printf "%9d   TRELLIS_FF\n%9d   TRELLIS_DPR16X4\n", ff, dpr }' yosys.log
	@egrep "[0-9]+   LUT" yosys.log | head -1
	@echo	

$(TARGET)_out.config: $(TARGET).ys
	nextpnr-ecp5 --25k --package CABGA256 --speed 6 --json $< --textcfg $@ --lpf tt-ecp.lpf > nextpnr.log 2>& 1
	@grep Warn nextpnr.log || true
	@grep Error nextpnr.log || true
	@grep "Max frequency.*clk" nextpnr.log | tail -1
	@echo

$(TARGET).bit: $(TARGET)_out.config
	ecppack --svf ${TARGET}.svf $< $@

${TARGET}.svf: ${TARGET}.bit

prog: ${TARGET}.bit
	mpremote mount . + exec "import os; os.chdir('/'); import ecp_prog; ecp_prog.execute('/remote/$(TARGET).bit', 25000000)"

run: prog
	mpremote run test_femto.py

clean:
	rm -f *.svf *.bit *.config *.ys *.log

yosys: $(TARGET).ys

.PHONY: all prog run clean yosys
