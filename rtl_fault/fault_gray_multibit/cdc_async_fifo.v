`timescale 1ns/1ps
`default_nettype none

/*
 * Synthesizable Dual-Clock Asynchronous FIFO with Gray-Code Pointers
 * and Registered AXI-Style VALID/READY Output Stage.
 *
 * Key design points (Cliff Cummings SNUG 2002 style):
 *  - Pointer width is (ADDR_BITS + 1) bits; extra MSB distinguishes full vs empty.
 *  - Binary pointers increment sequentially; Gray pointers cross clock domains via
 *    2-FF synchronizers so only 1 bit transitions per clock edge.
 *  - Full:  wr_gray == {~rd_gray_sync2[MSB:MSB-1], rd_gray_sync2[MSB-2:0]}
 *  - Empty: rd_gray == wr_gray_sync2
 *  - Registered output stage guarantees m_valid && !m_ready |=> m_valid && $stable(m_data)
 *    while sustaining 1 beat/cycle streaming throughput.
 */
module cdc_async_fifo #(
    parameter integer DATA_WIDTH = 32,
    parameter integer ADDR_BITS  = 4   // Depth = 2^ADDR_BITS (must be >= 2)
) (
    // Write clock domain
    input  wire                  s_clk,
    input  wire                  s_rst,
    input  wire [DATA_WIDTH-1:0] s_data,
    input  wire                  s_valid,
    output wire                  s_ready,

    // Read clock domain
    input  wire                  m_clk,
    input  wire                  m_rst,
    output wire [DATA_WIDTH-1:0] m_data,
    output wire                  m_valid,
    input  wire                  m_ready
);

    localparam integer DEPTH = (1 << ADDR_BITS);
    localparam integer PTR_W = ADDR_BITS + 1;

    // Storage array (inferred distributed/block RAM on FPGA)
    reg [DATA_WIDTH-1:0] mem [0:DEPTH-1];

    // Write-domain pointers
    reg [PTR_W-1:0] wr_bin  = {PTR_W{1'b0}};
    reg [PTR_W-1:0] wr_gray = {PTR_W{1'b0}};

    // Read-domain pointers
    reg [PTR_W-1:0] rd_bin  = {PTR_W{1'b0}};
    reg [PTR_W-1:0] rd_gray = {PTR_W{1'b0}};

    // 2-FF synchronizers crossing clock domains
    (* ASYNC_REG = "TRUE" *) reg [PTR_W-1:0] rd_gray_sync1 = {PTR_W{1'b0}};
    (* ASYNC_REG = "TRUE" *) reg [PTR_W-1:0] rd_gray_sync2 = {PTR_W{1'b0}};
    (* ASYNC_REG = "TRUE" *) reg [PTR_W-1:0] wr_gray_sync1 = {PTR_W{1'b0}};
    (* ASYNC_REG = "TRUE" *) reg [PTR_W-1:0] wr_gray_sync2 = {PTR_W{1'b0}};

    // Registered read output stage
    reg [DATA_WIDTH-1:0] m_data_reg  = {DATA_WIDTH{1'b0}};
    reg                  m_valid_reg = 1'b0;

    function [PTR_W-1:0] bin2gray;
        input [PTR_W-1:0] b;
        begin
            bin2gray = b; // FAULT: binary instead of Gray
        end
    endfunction

    // Cummings full & empty flags
    wire fifo_full  = (wr_gray == {~rd_gray_sync2[PTR_W-1:PTR_W-2], rd_gray_sync2[PTR_W-3:0]});
    wire fifo_empty = (rd_gray == wr_gray_sync2);

    // Write handshake (push)
    assign s_ready = !fifo_full && !s_rst;
    wire push = s_valid && s_ready;
    wire [PTR_W-1:0] wr_bin_next  = wr_bin + {{(PTR_W-1){1'b0}}, 1'b1};
    wire [PTR_W-1:0] wr_gray_next = bin2gray(wr_bin_next);

    // Read handshake (pop into registered output stage)
    wire pop = !fifo_empty && (!m_valid_reg || m_ready) && !m_rst;
    wire [PTR_W-1:0] rd_bin_next  = rd_bin + {{(PTR_W-1){1'b0}}, 1'b1};
    wire [PTR_W-1:0] rd_gray_next = bin2gray(rd_bin_next);

    assign m_data  = m_data_reg;
    assign m_valid = m_valid_reg;

    // Sanity check for minimum pointer width
    initial begin
        if (ADDR_BITS < 2) begin
            $error("cdc_async_fifo: ADDR_BITS (%0d) must be >= 2", ADDR_BITS);
            $finish;
        end
    end

    // Write clock domain logic
    always @(posedge s_clk) begin
        if (s_rst) begin
            wr_bin        <= {PTR_W{1'b0}};
            wr_gray       <= {PTR_W{1'b0}};
            rd_gray_sync1 <= {PTR_W{1'b0}};
            rd_gray_sync2 <= {PTR_W{1'b0}};
        end else begin
            // Synchronize read Gray pointer into write domain
            rd_gray_sync1 <= rd_gray;
            rd_gray_sync2 <= rd_gray_sync1;

            if (push) begin
                mem[wr_bin[ADDR_BITS-1:0]] <= s_data;
                wr_bin  <= wr_bin_next;
                wr_gray <= wr_gray_next;
            end
        end
    end

    // Read clock domain logic
    always @(posedge m_clk) begin
        if (m_rst) begin
            rd_bin        <= {PTR_W{1'b0}};
            rd_gray       <= {PTR_W{1'b0}};
            wr_gray_sync1 <= {PTR_W{1'b0}};
            wr_gray_sync2 <= {PTR_W{1'b0}};
            m_data_reg    <= {DATA_WIDTH{1'b0}};
            m_valid_reg   <= 1'b0;
        end else begin
            // Synchronize write Gray pointer into read domain
            wr_gray_sync1 <= wr_gray;
            wr_gray_sync2 <= wr_gray_sync1;

            if (pop) begin
                m_data_reg  <= mem[rd_bin[ADDR_BITS-1:0]];
                m_valid_reg <= 1'b1;
                rd_bin      <= rd_bin_next;
                rd_gray     <= rd_gray_next;
            end else if (m_ready) begin
                m_valid_reg <= 1'b0;
            end
        end
    end

endmodule

`default_nettype wire
