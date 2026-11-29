`timescale 1ns/1ps
`default_nettype none

module spi_tb;
    reg clk;
    reg rst_n;
    reg spi_cs_n;
    reg spi_sck;
    reg spi_mosi;
    wire [7:0] uio;
    wire spi_miso = uio[0];
    wire gpio12 = uio[4];

    assign uio[3:1] = {spi_mosi, spi_sck, spi_cs_n};

    tt_ecp5_wrapper dut (
        .clk(clk),
        .rst_n(rst_n),
        .ui_in(8'b0),
        .uo_out(),
        .uio(uio),
        .led(),
        .an()
    );
endmodule
