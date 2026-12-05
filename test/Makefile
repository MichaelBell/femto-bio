TESTS := test_femto test_femto_four_cores test_quark test_ram test_spi
FIFO_PROGRAMS := fifo_producer fifo_relay
FEMTO_PROGRAMS := blink event event_request event_reply $(FIFO_PROGRAMS) primes uart_rx uart_tx uart_tx_numbers
FEMTO_IMAGES := $(addprefix ../bioasm/,$(addsuffix .hex,$(FEMTO_PROGRAMS)))
FOUR_CORE_IMAGES := $(addprefix ../bioasm/,$(addsuffix .hex,blink $(FIFO_PROGRAMS) fifo_transform))

.PHONY: all $(TESTS)

all:
	$(MAKE) --keep-going $(TESTS)

test_femto: $(FEMTO_IMAGES)

test_femto_four_cores: $(FOUR_CORE_IMAGES)
	$(MAKE) -f test_femto.mk PWD="$(CURDIR)" SIM_BUILD=sim_build/$@ \
		COCOTB_RESULTS_FILE=sim_build/$@/results.xml NUM_CORES=4 \
		COCOTB_TEST_MODULES=femto_four_core_test

$(filter-out test_femto_four_cores,$(TESTS)):
	$(MAKE) -f $@.mk PWD="$(CURDIR)" SIM_BUILD=sim_build/$@ \
		COCOTB_RESULTS_FILE=sim_build/$@/results.xml

$(sort $(FEMTO_IMAGES) $(FOUR_CORE_IMAGES)): ../bioasm/%.hex: ../bioasm/%.s
	$(MAKE) -C ../bioasm PROJECT_NAME=$* $*.hex
