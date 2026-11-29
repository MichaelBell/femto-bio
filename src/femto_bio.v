/* Copyright 2026 (c) Michael Bell
   SPDX-License-Identifier: BSD-3-Clause
   
   A Femto-BIO CPU group.
   A 16-bit wide RAM internal to this instance is used for instruction/stack memory. */

`default_nettype none

// APB peripheral address map
// 0x0000 - 0x7FFF: Global Config
// 0x8000 - 0x9FFF: Core 0 program RAM
// 0xA000 - 0xBFFF: Core 1 program RAM
// 0xC000 - 0xDFFF: Core 2 program RAM
// 0xE000 - 0xFFFF: Core 3 program RAM

module femto_bio #(parameter RAM_WIDTH=11, parameter integer NUM_CORES=2) (
    `ifdef USE_POWER_PINS_FOR_RAM
    inout  wire VDD,
    inout  wire VSS,
    `endif

    input clk,
    input rst_n,

    output reg [31:0] gpio_out,
    output reg [31:0] gpio_oe,
    input  [31:0] gpio_in,

    // APB interface for configuration and program RAM
    input  [15:0] paddr,
    input         psel,
    input         penable,
    input         pwrite,
    input  [31:0] pwdata,
    output [31:0] prdata,
    output        pready,
    output        pslverr
);

    wire [31:0] prdata_core [NUM_CORES-1:0];
    wire [NUM_CORES-1:0] pready_core;
    reg  [NUM_CORES-1:0] core_enable;
    wire [NUM_CORES-1:0] core_sel;

    reg [31:0] gpio_data_out;
    reg [31:0] gpio_mask_out;
    reg [31:0] gpio_data_oe;
    reg [31:0] gpio_mask_oe;

    wire [31:0] fifo_rdata [3:0];
    wire [3:0] fifo_readable;
    wire [3:0] fifo_writable;
    wire [3:0] fifo_level [3:0];

    reg [23:0] event_flags_r;
    reg [23:0] event_flags_new;
    wire [31:24] event_flags_fifo;
    wire [31:0] event_flags = {event_flags_fifo, event_flags_r};

    wire [31:0] gpio_data_out_core [NUM_CORES-1:0];
    wire [31:0] gpio_mask_out_core [NUM_CORES-1:0];
    wire gpio_set_out_core [NUM_CORES-1:0];
    wire gpio_set_oe_core [NUM_CORES-1:0];

    wire [31:0] fifo_wdata_core [NUM_CORES-1:0];
    wire [3:0] fifo_wr_req_core [NUM_CORES-1:0];
    reg  [3:0] fifo_wr_grant_core [NUM_CORES-1:0];
    wire [3:0] fifo_rd_core [NUM_CORES-1:0];
    wire [3:0] host_fifo_wr;
    wire [3:0] host_fifo_rd;

    wire [23:0] event_flags_set_core [NUM_CORES-1:0];
    wire [23:0] event_flags_clr_core [NUM_CORES-1:0];
    wire [23:0] host_event_set;
    wire [23:0] host_event_clr;

    wire quantum [NUM_CORES-1:0];
    wire [NUM_CORES-1:0] qdiv_addr;
    wire set_qdiv [NUM_CORES-1:0];
    wire [23:0] div_out [NUM_CORES-1:0];
    wire set_extclock;
    reg [NUM_CORES-1:0] use_extclk;
    reg [5*NUM_CORES-1:0] extclk_gpio;

    integer i;
    genvar k, c;

    generate
    for(k = 0; k < NUM_CORES; k = k + 1) begin: cores
        wire div_quantum;
        wire [4:0] extclk_pin = extclk_gpio[5*k +: 5];
        wire extclk_pin_changed = set_extclock && (pwdata[4 + 5*k +: 5] != extclk_pin);
        reg [1:0] extclk_sync;
        reg extclk_prev;

        always @(posedge clk) begin
            if (!rst_n || extclk_pin_changed) begin
                // Start high so selecting an already-high pin cannot create an edge.
                extclk_sync <= 2'b11;
                extclk_prev <= 1'b1;
            end else begin
                extclk_sync <= {extclk_sync[0], gpio_in[extclk_pin]};
                extclk_prev <= extclk_sync[1];
            end
        end

        assign quantum[k] = use_extclk[k] ? (extclk_sync[1] & ~extclk_prev) : div_quantum;

        femto_bio_core #(.RAM_WIDTH(RAM_WIDTH), .CORE_ID(k)) i_femto_bio_core (
        `ifdef USE_POWER_PINS_FOR_RAM
        .VDD  (VDD),
        .VSS  (VSS),
        `endif

        .clk(clk),
        .rst_n(rst_n),
        .core_enable(core_enable[k]),

        .paddr(paddr[12:0]),
        .psel(psel && core_sel[k]),
        .penable(penable),
        .pwrite(pwrite),
        .pwdata(pwdata),
        .prdata(prdata_core[k]),
        .pready(pready_core[k]),

        .gpio_data_out(gpio_data_out_core[k]),
        .gpio_mask_out(gpio_mask_out_core[k]),
        .gpio_set_out(gpio_set_out_core[k]),
        .gpio_set_oe(gpio_set_oe_core[k]),
        .gpio_in(gpio_in),

        .fifo_wdata(fifo_wdata_core[k]),
        .fifo_wr_req(fifo_wr_req_core[k]),
        .fifo_rd(fifo_rd_core[k]),
        .fifo_rdata_0(fifo_rdata[0]),
        .fifo_rdata_1(fifo_rdata[1]),
        .fifo_rdata_2(fifo_rdata[2]),
        .fifo_rdata_3(fifo_rdata[3]),
        .fifo_readable(fifo_readable),
        .fifo_wr_grant(fifo_wr_grant_core[k]),

        .event_flags(event_flags),
        .event_flags_set(event_flags_set_core[k]),
        .event_flags_clr(event_flags_clr_core[k]),

        .quantum(quantum[k])
    );

    pio_divider i_pio_divider (
        .clk(clk),
        .reset(~rst_n),
        .div_int(pwdata[31:16]),
        .div_frac(pwdata[15:8]),
        .div_set(set_qdiv[k]),
        .div_out(div_out[k]),
        .penable(div_quantum)
    );
    end
    endgenerate

    always @(*) begin
        gpio_data_out = 32'b0;
        gpio_mask_out = 32'b0;
        gpio_data_oe = 32'b0;
        gpio_mask_oe = 32'b0;
        for (i = NUM_CORES-1; i >= 0; i = i - 1) begin
            if (gpio_set_oe_core[i]) begin
                gpio_mask_oe = gpio_mask_oe | gpio_mask_out_core[i];
                gpio_data_oe = (gpio_data_oe & ~gpio_mask_out_core[i]) | (gpio_data_out_core[i] & gpio_mask_out_core[i]);
            end
            if (gpio_set_out_core[i]) begin
                gpio_mask_out = gpio_mask_out | gpio_mask_out_core[i];
                gpio_data_out = (gpio_data_out & ~gpio_mask_out_core[i]) | (gpio_data_out_core[i] & gpio_mask_out_core[i]);
            end
        end
    end

    always @(*) begin
        event_flags_new = event_flags_r;
        for (i = NUM_CORES-1; i >= 0; i = i - 1) begin
            event_flags_new = (event_flags_new | event_flags_set_core[i]) & ~event_flags_clr_core[i];
        end
        event_flags_new = (event_flags_new | host_event_set) & ~host_event_clr;
    end

    always @(posedge clk) begin
        if (~rst_n)
            event_flags_r <= 24'b0;
        else
            event_flags_r <= event_flags_new;
    end

    // Placeholder - set event flags to empty and full for each FIFO, full BIO has this configurable.
    assign event_flags_fifo = {
        ~fifo_writable[3], ~fifo_readable[3],
        ~fifo_writable[2], ~fifo_readable[2],
        ~fifo_writable[1], ~fifo_readable[1],
        ~fifo_writable[0], ~fifo_readable[0]
    };

    always @(posedge clk) begin
        if (~rst_n) begin
            gpio_out <= 32'b0;
            gpio_oe <= 32'b0;
        end
        else begin
            gpio_out <= (gpio_out & ~gpio_mask_out) | (gpio_data_out & gpio_mask_out);
            gpio_oe <= (gpio_oe & ~gpio_mask_oe) | (gpio_data_oe & gpio_mask_oe);
        end
    end

    reg config_addr;
    wire apb_access = psel & penable;
    wire config_write = config_addr & apb_access & pwrite;
    wire config_read = config_addr & apb_access & ~pwrite;

    assign set_extclock = config_write & (paddr[14:0] == 15'h0044);

    always @(posedge clk) begin
        if (!rst_n) begin
            use_extclk <= 0;
            extclk_gpio <= 0;
        end else if (set_extclock) begin
            use_extclk <= pwdata[NUM_CORES-1:0];
            extclk_gpio <= pwdata[4 +: 5*NUM_CORES];
        end
    end
    
    generate
        for(k = 0; k < 4; k = k + 1) begin: fifos
            wire [NUM_CORES-1:0] core_fifo_reads;
            for (c = 0; c < NUM_CORES; c = c + 1) begin: read_requests
                assign core_fifo_reads[c] = fifo_rd_core[c][k];
            end
            wire fifo_rd = host_fifo_rd[k] | (|core_fifo_reads);

            // The host gets the write slot first, then cores in ascending ID order.
            reg [31:0] fifo_wdata;
            reg fifo_wr;
            always @(*) begin
                fifo_wdata = pwdata;
                fifo_wr = host_fifo_wr[k];
                for (i = 0; i < NUM_CORES; i = i + 1) begin
                    fifo_wr_grant_core[i][k] = 0;
                    if (fifo_wr_req_core[i][k] && !fifo_wr && fifo_writable[k]) begin
                        fifo_wdata = fifo_wdata_core[i];
                        fifo_wr = 1;
                        fifo_wr_grant_core[i][k] = 1;
                    end
                end
            end

            regfifo regfifo(
                .reset(~rst_n),
                .aclk(clk),
                .wdata(fifo_wdata),
                .we(fifo_wr),
                .writable(fifo_writable[k]),
                .re(fifo_rd),
                .readable(fifo_readable[k]),
                .rdata(fifo_rdata[k]),
                .level(fifo_level[k])
            );

            assign host_fifo_wr[k] = config_write & (paddr[14:0] == 15'h0010 + (4 * k));
            assign host_fifo_rd[k] = config_read & pready & (paddr[14:0] == 15'h0020 + (4 * k));
        end
    endgenerate

    reg [31:0] prdata_config;
    reg config_implemented;
    reg [NUM_CORES-1:0] core_addr;
    always @(posedge clk) begin
        if (~rst_n)
            config_addr <= 0;
        else
            config_addr <= ~paddr[15];
    end

    wire ram_selected = |core_addr;
    assign pready = apb_access & (~ram_selected | (|(core_addr & pready_core)));
    assign pslverr = apb_access & ~(ram_selected | (config_addr & config_implemented));

    wire [15:0] ram_size = 1 << RAM_WIDTH;
    wire [7:0] num_cores = NUM_CORES[7:0];
    always @(*) begin
        config_implemented = 1'b1;
        case (paddr[14:0])
            /* verilator lint_off WIDTHEXPAND */
            15'h0000: prdata_config = core_enable;  // ctrl
            /* verilator lint_on WIDTHEXPAND */
            15'h0004: prdata_config = {ram_size, num_cores, 8'h80};  // cfg
            15'h000c: prdata_config = {16'b0, fifo_level[3], fifo_level[2], fifo_level[1], fifo_level[0]};  // flevel
            15'h0020: prdata_config = fifo_rdata[0];
            15'h0024: prdata_config = fifo_rdata[1];
            15'h0028: prdata_config = fifo_rdata[2];
            15'h002c: prdata_config = fifo_rdata[3];
            15'h0040: prdata_config = event_flags;  // event status
            15'h0044: prdata_config = {
                8'b0, {(5*(4-NUM_CORES)){1'b0}}, extclk_gpio,
                {(4-NUM_CORES){1'b0}}, use_extclk
            };
            // Write-only FIFO and event registers read as zero.
            15'h0010, 15'h0014, 15'h0018, 15'h001c,
            15'h0038, 15'h003c: prdata_config = 32'b0;
            default: begin
                prdata_config = 32'b0;
                config_implemented = |qdiv_addr;
            end
        endcase

        for (i = 0; i < NUM_CORES; i = i + 1)
            if (qdiv_addr[i])
                prdata_config = {div_out[i], 8'b0};
    end

    reg [31:0] prdata_from_cores;
    always @(*) begin
        prdata_from_cores = 32'b0;
        for (i = NUM_CORES-1; i >= 0; i = i - 1) begin
            if (core_addr[i])
                prdata_from_cores = prdata_core[i];
        end
    end

    assign prdata = config_addr ? prdata_config : prdata_from_cores;

    generate
        for(k = 0; k < NUM_CORES; k = k + 1) begin: core_apb_wiring

        assign core_sel[k] = paddr[15] & (paddr[14:13] == k);

        assign qdiv_addr[k] = paddr[14:0] == 15'h0050 + (4 * k);
        assign set_qdiv[k] = config_write & qdiv_addr[k];

        always @(posedge clk) begin
            if (~rst_n)
                core_addr[k] <= 0;
            else
                core_addr[k] <= core_sel[k];
        end

        always @(posedge clk) begin
            if (~rst_n) begin
                core_enable[k] <= 1'b0;
            end
            else begin
                if (config_write & (paddr[14:0] == 15'b0)) begin
                    core_enable[k] <= pwdata[k];
                end
            end
        end
        end
    endgenerate

    assign host_event_set = config_write & (paddr[14:0] == 15'h0038) ? pwdata[23:0] : 24'b0;
    assign host_event_clr = config_write & (paddr[14:0] == 15'h003c) ? pwdata[23:0] : 24'b0;

endmodule
