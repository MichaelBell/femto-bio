`default_nettype none

`ifndef FEMTO_TB_NUM_CORES
`define FEMTO_TB_NUM_CORES 2
`endif

module tb #(parameter integer NUM_CORES=`FEMTO_TB_NUM_CORES, RAM_WIDTH=11) ();

    wire clk;
    wire rst_n;

    wire [31:0] gpio_out;
    wire [31:0] gpio_oe;
    wire uart_tx = gpio_out[3];
    reg uart_rx = 1'b0;
    reg [31:0] gpio_drive = 32'b0;
    wire [31:0] gpio_in = {gpio_drive[31:3], uart_rx, gpio_drive[1:0]};

    wire [15:0] paddr;
    wire psel;
    wire penable;
    wire pwrite;
    wire [31:0] pwdata;
    wire [31:0] prdata;
    wire pready;
    wire pslverr;

    reg apb_complete;
    reg apb_error;
    reg [31:0] apb_read_data;

    always @(posedge clk) begin
        apb_complete <= psel && penable && pready;
        apb_error <= pslverr;
        apb_read_data <= prdata;
    end
    
    femto_bio #(.NUM_CORES(NUM_CORES), .RAM_WIDTH(RAM_WIDTH)) dut (
        .clk(clk),
        .rst_n(rst_n),
        .gpio_out(gpio_out),
        .gpio_oe(gpio_oe),
        .gpio_in(gpio_in),
        .paddr(paddr),
        .psel(psel),
        .penable(penable),
        .pwrite(pwrite),
        .pwdata(pwdata),
        .prdata(prdata),
        .pready(pready),
        .pslverr(pslverr)
    );

endmodule
