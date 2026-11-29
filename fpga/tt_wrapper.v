/*
 * Copyright (c) 2025 Michael Bell
 * SPDX-License-Identifier: Apache-2.0
 */

`default_nettype none

module tt_ecp5_wrapper (
    input  wire [7:0] ui_in,    // Dedicated inputs
    output wire [7:0] uo_out,   // Dedicated outputs
    inout  wire [7:4] uio,      // Bidir ios
    inout  wire       miso,      // SPI interface
    input  wire       spi_cs_n,
    input  wire       spi_sck,
    input  wire       spi_mosi,
    input  wire       clk,
    input  wire       rst_n,
    output wire       led,
    inout  wire [5:0] an
);

    wire [7:4] uio_in;
    wire [5:0] an_in;
    wire [5:0] an_out;
    wire [5:0] an_oe;
    wire [31:0] gpio_out;
    wire [31:0] gpio_oe;
    (* ASYNC_REG = "TRUE" *) reg [17:0] gpio_meta, gpio_sync;

    // This seems to work correctly.  Instantiating TRELLIS_IO seems not to work!
    genvar i;
    generate
        for (i = 4; i < 8; i = i + 1) begin
            assign uio[i] = gpio_oe[i+8] ? gpio_out[i+8] : 1'bz;
            assign uio_in[i] = uio[i];
        end
    endgenerate
    generate
        for (i = 0; i < 6; i = i + 1) begin
            assign an[i] = an_oe[i] ? an_out[i] : 1'bz;
            assign an_in[i] = an[i];
        end
    endgenerate

    always @(posedge clk) begin
        gpio_meta <= {an_in, ui_in, uio_in};
        gpio_sync <= gpio_meta;
    end

    wire [15:0] paddr;
    wire        psel;
    wire        penable;
    wire        pwrite;
    wire [31:0] pwdata;
    wire [31:0] prdata;
    wire        pready;
    wire        pslverr;

    wire spi_miso;
    // Release MISO immediately on CS. The Verilator loop warning is from
    // reading and driving different bits of the same inout vector.
    /* verilator lint_off UNOPTFLAT */
    assign miso = (rst_n && !spi_cs_n) ? spi_miso : 1'bz;
    /* verilator lint_on UNOPTFLAT */

    spi_apb i_spi_apb (
        .clk(clk),
        .rst_n(rst_n),
        .spi_cs_n(spi_cs_n),
        .spi_sck(spi_sck),
        .spi_mosi(spi_mosi),
        .spi_miso(spi_miso),

        .paddr(paddr),
        .psel(psel),
        .penable(penable),
        .pwrite(pwrite),
        .pwdata(pwdata),
        .prdata(prdata),
        .pready(pready),
        .pslverr(pslverr)
    );

    femto_bio i_bio(
        .clk(clk),
        .rst_n(rst_n),
        .gpio_out(gpio_out),
        .gpio_oe(gpio_oe),
        .gpio_in({2'b0, gpio_sync, 12'b0}),

        .paddr(paddr),
        .psel(psel),
        .penable(penable),
        .pwrite(pwrite),
        .pwdata(pwdata),
        .prdata(prdata),
        .pready(pready),
        .pslverr(pslverr)
    );

    assign an_out = gpio_out[29:24];
    assign an_oe  = gpio_oe[29:24];

    assign led = gpio_out[31];
    assign uo_out = gpio_out[7:0];

    wire _unused_gpio = &{1'b0, gpio_out[30], gpio_out[23:16], gpio_out[11:8],
                          gpio_oe[31:30], gpio_oe[23:16], gpio_oe[11:0]};

endmodule
