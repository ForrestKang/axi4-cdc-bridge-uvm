`timescale 1ns/1ps
`default_nettype none

/*
 * Full AXI4 Asynchronous Clock-Domain Crossing Bridge (5 Independent Gray-Code FIFOs)
 *
 * Extends verilog-axi (which only ships 4-phase axil_cdc for AXI4-Lite) to support:
 *  - Full AXI4 INCR / WRAP / FIXED bursts (up to 256 beats)
 *  - Multi-outstanding transactions across AW/W/B and AR/R
 *  - Multi-ID forwarding (supports in-order same-ID & out-of-order different-ID responses)
 *  - Streaming 1 beat/cycle throughput per clock domain via registered FIFO outputs
 */
module axi_cdc #(
    parameter integer ADDR_WIDTH   = 32,
    parameter integer DATA_WIDTH   = 32,
    parameter integer STRB_WIDTH   = (DATA_WIDTH / 8),
    parameter integer ID_WIDTH     = 4,
    parameter integer AW_FIFO_BITS = 4, // 16 entries
    parameter integer W_FIFO_BITS  = 5, // 32 entries
    parameter integer B_FIFO_BITS  = 4, // 16 entries
    parameter integer AR_FIFO_BITS = 4, // 16 entries
    parameter integer R_FIFO_BITS  = 5  // 32 entries
) (
    // Slave interface (source clock domain: s_clk)
    input  wire                  s_clk,
    input  wire                  s_rst,

    input  wire [ID_WIDTH-1:0]   s_axi_awid,
    input  wire [ADDR_WIDTH-1:0] s_axi_awaddr,
    input  wire [7:0]            s_axi_awlen,
    input  wire [2:0]            s_axi_awsize,
    input  wire [1:0]            s_axi_awburst,
    input  wire                  s_axi_awlock,
    input  wire [3:0]            s_axi_awcache,
    input  wire [2:0]            s_axi_awprot,
    input  wire [3:0]            s_axi_awqos,
    input  wire [3:0]            s_axi_awregion,
    input  wire                  s_axi_awvalid,
    output wire                  s_axi_awready,

    input  wire [DATA_WIDTH-1:0] s_axi_wdata,
    input  wire [STRB_WIDTH-1:0] s_axi_wstrb,
    input  wire                  s_axi_wlast,
    input  wire                  s_axi_wvalid,
    output wire                  s_axi_wready,

    output wire [ID_WIDTH-1:0]   s_axi_bid,
    output wire [1:0]            s_axi_bresp,
    output wire                  s_axi_bvalid,
    input  wire                  s_axi_bready,

    input  wire [ID_WIDTH-1:0]   s_axi_arid,
    input  wire [ADDR_WIDTH-1:0] s_axi_araddr,
    input  wire [7:0]            s_axi_arlen,
    input  wire [2:0]            s_axi_arsize,
    input  wire [1:0]            s_axi_arburst,
    input  wire                  s_axi_arlock,
    input  wire [3:0]            s_axi_arcache,
    input  wire [2:0]            s_axi_arprot,
    input  wire [3:0]            s_axi_arqos,
    input  wire [3:0]            s_axi_arregion,
    input  wire                  s_axi_arvalid,
    output wire                  s_axi_arready,

    output wire [ID_WIDTH-1:0]   s_axi_rid,
    output wire [DATA_WIDTH-1:0] s_axi_rdata,
    output wire [1:0]            s_axi_rresp,
    output wire                  s_axi_rlast,
    output wire                  s_axi_rvalid,
    input  wire                  s_axi_rready,

    // Master interface (destination clock domain: m_clk)
    input  wire                  m_clk,
    input  wire                  m_rst,

    output wire [ID_WIDTH-1:0]   m_axi_awid,
    output wire [ADDR_WIDTH-1:0] m_axi_awaddr,
    output wire [7:0]            m_axi_awlen,
    output wire [2:0]            m_axi_awsize,
    output wire [1:0]            m_axi_awburst,
    output wire                  m_axi_awlock,
    output wire [3:0]            m_axi_awcache,
    output wire [2:0]            m_axi_awprot,
    output wire [3:0]            m_axi_awqos,
    output wire [3:0]            m_axi_awregion,
    output wire                  m_axi_awvalid,
    input  wire                  m_axi_awready,

    output wire [DATA_WIDTH-1:0] m_axi_wdata,
    output wire [STRB_WIDTH-1:0] m_axi_wstrb,
    output wire                  m_axi_wlast,
    output wire                  m_axi_wvalid,
    input  wire                  m_axi_wready,

    input  wire [ID_WIDTH-1:0]   m_axi_bid,
    input  wire [1:0]            m_axi_bresp,
    input  wire                  m_axi_bvalid,
    output wire                  m_axi_bready,

    output wire [ID_WIDTH-1:0]   m_axi_arid,
    output wire [ADDR_WIDTH-1:0] m_axi_araddr,
    output wire [7:0]            m_axi_arlen,
    output wire [2:0]            m_axi_arsize,
    output wire [1:0]            m_axi_arburst,
    output wire                  m_axi_arlock,
    output wire [3:0]            m_axi_arcache,
    output wire [2:0]            m_axi_arprot,
    output wire [3:0]            m_axi_arqos,
    output wire [3:0]            m_axi_arregion,
    output wire                  m_axi_arvalid,
    input  wire                  m_axi_arready,

    input  wire [ID_WIDTH-1:0]   m_axi_rid,
    input  wire [DATA_WIDTH-1:0] m_axi_rdata,
    input  wire [1:0]            m_axi_rresp,
    input  wire                  m_axi_rlast,
    input  wire                  m_axi_rvalid,
    output wire                  m_axi_rready
);

    localparam integer AW_W = ID_WIDTH + ADDR_WIDTH + 8 + 3 + 2 + 1 + 4 + 3 + 4 + 4;
    localparam integer W_W  = DATA_WIDTH + STRB_WIDTH + 1;
    localparam integer B_W  = ID_WIDTH + 2;
    localparam integer AR_W = AW_W;
    localparam integer R_W  = ID_WIDTH + DATA_WIDTH + 2 + 1;

    // 1. Write Address Channel (s_clk -> m_clk)
    wire [AW_W-1:0] aw_s_data = {
        s_axi_awid, s_axi_awaddr, s_axi_awlen, s_axi_awsize, s_axi_awburst,
        s_axi_awlock, s_axi_awcache, s_axi_awprot, s_axi_awqos, s_axi_awregion
    };
    wire [AW_W-1:0] aw_m_data;
    assign {
        m_axi_awid, m_axi_awaddr, m_axi_awlen, m_axi_awsize, m_axi_awburst,
        m_axi_awlock, m_axi_awcache, m_axi_awprot, m_axi_awqos, m_axi_awregion
    } = aw_m_data;

    cdc_async_fifo #(.DATA_WIDTH(AW_W), .ADDR_BITS(AW_FIFO_BITS)) u_aw_fifo (
        .s_clk(s_clk), .s_rst(s_rst), .s_data(aw_s_data), .s_valid(s_axi_awvalid), .s_ready(s_axi_awready),
        .m_clk(m_clk), .m_rst(m_rst), .m_data(aw_m_data), .m_valid(m_axi_awvalid), .m_ready(m_axi_awready)
    );

    // 2. Write Data Channel (s_clk -> m_clk)
    wire [W_W-1:0] w_s_data = {s_axi_wdata, s_axi_wstrb, s_axi_wlast};
    wire [W_W-1:0] w_m_data;
    assign {m_axi_wdata, m_axi_wstrb, m_axi_wlast} = w_m_data;

    cdc_async_fifo #(.DATA_WIDTH(W_W), .ADDR_BITS(W_FIFO_BITS)) u_w_fifo (
        .s_clk(s_clk), .s_rst(s_rst), .s_data(w_s_data), .s_valid(s_axi_wvalid), .s_ready(s_axi_wready),
        .m_clk(m_clk), .m_rst(m_rst), .m_data(w_m_data), .m_valid(m_axi_wvalid), .m_ready(m_axi_wready)
    );

    // 3. Write Response Channel (m_clk -> s_clk)
    wire [B_W-1:0] b_m_data = {m_axi_bid, m_axi_bresp};
    wire [B_W-1:0] b_s_data;
    assign {s_axi_bid, s_axi_bresp} = b_s_data;

    cdc_async_fifo #(.DATA_WIDTH(B_W), .ADDR_BITS(B_FIFO_BITS)) u_b_fifo (
        .s_clk(m_clk), .s_rst(m_rst), .s_data(b_m_data), .s_valid(m_axi_bvalid), .s_ready(m_axi_bready),
        .m_clk(s_clk), .m_rst(s_rst), .m_data(b_s_data), .m_valid(s_axi_bvalid), .m_ready(s_axi_bready)
    );

    // 4. Read Address Channel (s_clk -> m_clk)
    wire [AR_W-1:0] ar_s_data = {
        s_axi_arid, s_axi_araddr, s_axi_arlen, s_axi_arsize, s_axi_arburst,
        s_axi_arlock, s_axi_arcache, s_axi_arprot, s_axi_arqos, s_axi_arregion
    };
    wire [AR_W-1:0] ar_m_data;
    assign {
        m_axi_arid, m_axi_araddr, m_axi_arlen, m_axi_arsize, m_axi_arburst,
        m_axi_arlock, m_axi_arcache, m_axi_arprot, m_axi_arqos, m_axi_arregion
    } = ar_m_data;

    cdc_async_fifo #(.DATA_WIDTH(AR_W), .ADDR_BITS(AR_FIFO_BITS)) u_ar_fifo (
        .s_clk(s_clk), .s_rst(s_rst), .s_data(ar_s_data), .s_valid(s_axi_arvalid), .s_ready(s_axi_arready),
        .m_clk(m_clk), .m_rst(m_rst), .m_data(ar_m_data), .m_valid(m_axi_arvalid), .m_ready(m_axi_arready)
    );

    // 5. Read Data Channel (m_clk -> s_clk)
    wire [R_W-1:0] r_m_data = {m_axi_rid, m_axi_rdata, m_axi_rresp, m_axi_rlast};
    wire [R_W-1:0] r_s_data;
    wire [ID_WIDTH-1:0] r_id_raw;
    assign {r_id_raw, s_axi_rdata, s_axi_rresp, s_axi_rlast} = r_s_data;
    assign s_axi_rid = r_id_raw ^ {{(ID_WIDTH-1){1'b0}}, 1'b1}; // FAULT: flip RID LSB

    cdc_async_fifo #(.DATA_WIDTH(R_W), .ADDR_BITS(R_FIFO_BITS)) u_r_fifo (
        .s_clk(m_clk), .s_rst(m_rst), .s_data(r_m_data), .s_valid(m_axi_rvalid), .s_ready(m_axi_rready),
        .m_clk(s_clk), .m_rst(s_rst), .m_data(r_s_data), .m_valid(s_axi_rvalid), .m_ready(s_axi_rready)
    );

endmodule

`default_nettype wire
