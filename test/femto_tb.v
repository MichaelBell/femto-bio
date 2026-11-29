`default_nettype none

module tb ();

    wire clk;
    wire rst_n;

    wire [31:0] gpio_out;
    wire [31:0] gpio_oe;
    wire [31:0] gpio_in;

    wire uart_tx = gpio_out[3];
    reg uart_rx;
    assign gpio_in[2] = uart_rx;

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
    
    femto_bio dut (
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
