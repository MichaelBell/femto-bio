`timescale 1ns/1ps
`default_nettype none

module spi_tb;
    reg clk;
    reg rst_n;
    reg spi_cs_n;
    reg spi_sck;
    reg spi_mosi;
    wire [7:4] uio;
    wire spi_miso;
    wire gpio12 = uio[4];

    tt_ecp5_wrapper dut (
        .clk(clk),
        .rst_n(rst_n),
        .miso(spi_miso),
        .spi_cs_n(spi_cs_n),
        .spi_sck(spi_sck),
        .spi_mosi(spi_mosi),
        .ui_in(8'b0),
        .uo_out(),
        .uio(uio),
        .led(),
        .an()
    );
endmodule
