/*
 * Copyright (c) 2024 Caio Alonso da Costa
 * Copyright (c) 2025 Michael Bell
 * SPDX-License-Identifier: Apache-2.0
 *
 * Adapted from spi_reg.sv in the TinyQV full peripheral template.
 * Synchronizes SPI inputs and transfers 32-bit words to and from APB.
 */

`default_nettype none

module spi_apb (
    input  wire        clk,
    input  wire        rst_n,
    input  wire        spi_cs_n,
    input  wire        spi_sck,
    input  wire        spi_mosi,
    output wire        spi_miso,

    output reg  [15:0] paddr,
    output wire        psel,
    output wire        penable,
    output reg         pwrite,
    output wire [31:0] pwdata,
    input  wire [31:0] prdata,
    input  wire        pready,
    input  wire        pslverr
);

    (* ASYNC_REG = "TRUE" *) reg [2:0] spi_meta, spi_sync;
    wire cs_n = spi_sync[2];
    wire sck = spi_sync[1];
    wire mosi = spi_sync[0];
    reg sck_prev;

    always @(posedge clk) begin
        spi_meta <= {spi_cs_n, spi_sck, spi_mosi};
        spi_sync <= spi_meta;
        sck_prev <= sck;
    end

    // Mode 0: sample MOSI on rising edges and shift MISO on falling edges.
    wire sck_rise = sck && !sck_prev;
    wire sck_fall = !sck && sck_prev;

    localparam [2:0] WAIT_CS = 3'd0, IDLE = 3'd1, COMMAND = 3'd2,
                     WRITE_DATA = 3'd3, APB_SETUP = 3'd4, APB_ACCESS = 3'd5,
                     READ_DATA = 3'd6;
    reg [2:0] state;
    reg [4:0] bit_count;
    reg [31:0] shift_reg;
    reg frame_ended;

    assign psel = state == APB_SETUP || state == APB_ACCESS;
    assign penable = state == APB_ACCESS;
    assign pwdata = shift_reg;
    assign spi_miso = state == READ_DATA ? shift_reg[31] : 1'b0;

    always @(posedge clk) begin
        if (!rst_n) begin
            state <= WAIT_CS;
            bit_count <= 0;
            shift_reg <= 0;
            paddr <= 0;
            pwrite <= 0;
            frame_ended <= 0;
        end else begin
            case (state)
                WAIT_CS: if (cs_n) state <= IDLE;

                IDLE: begin
                    bit_count <= 0;
                    frame_ended <= 0;
                    if (!cs_n) state <= COMMAND;
                end

                COMMAND, WRITE_DATA: begin
                    if (cs_n) begin
                        state <= IDLE;
                    end else if (sck_rise) begin
                        shift_reg <= {shift_reg[30:0], mosi};
                        bit_count <= bit_count + 1'b1;
                        if (bit_count == 5'd31) begin
                            if (state == COMMAND) begin
                                paddr <= {shift_reg[14:0], mosi};
                                pwrite <= shift_reg[30];
                                state <= shift_reg[30] ? WRITE_DATA : APB_SETUP;
                            end else begin
                                state <= APB_SETUP;
                            end
                        end
                    end
                end

                APB_SETUP: begin
                    frame_ended <= cs_n;
                    state <= APB_ACCESS;
                end

                APB_ACCESS: begin
                    // Once started, finish the APB transfer even if CS is released.
                    if (cs_n) frame_ended <= 1;
                    if (pready) begin
                        if (!pwrite && !frame_ended && !cs_n) begin
                            shift_reg <= pslverr ? 32'b0 : prdata;
                            state <= READ_DATA;
                        end else begin
                            state <= cs_n ? IDLE : WAIT_CS;
                        end
                    end
                end

                READ_DATA: begin
                    if (cs_n) begin
                        state <= IDLE;
                    end else if (sck_rise) begin
                        bit_count <= bit_count + 1'b1;
                        if (bit_count == 5'd31) state <= WAIT_CS;
                    end else if (sck_fall && bit_count != 0) begin
                        // Keep the first bit through the falling edge of the command.
                        shift_reg <= {shift_reg[30:0], 1'b0};
                    end
                end

                default: state <= WAIT_CS;
            endcase
        end
    end

endmodule
