TESTS := test_femto test_quark test_ram test_spi
FEMTO_PROGRAMS := blink event primes uart_rx uart_tx uart_tx_numbers
FEMTO_IMAGES := $(addprefix ../bioasm/,$(addsuffix .hex,$(FEMTO_PROGRAMS)))

.PHONY: all $(TESTS)

all:
	$(MAKE) --keep-going $(TESTS)

test_femto: $(FEMTO_IMAGES)

$(TESTS):
	$(MAKE) -f $@.mk PWD="$(CURDIR)" SIM_BUILD=sim_build/$@ \
		COCOTB_RESULTS_FILE=sim_build/$@/results.xml

$(FEMTO_IMAGES): ../bioasm/%.hex: ../bioasm/%.s
	$(MAKE) -C ../bioasm PROJECT_NAME=$* $*.hex
