`timescale 1ns/1ps
`default_nettype none

/*
 * Cascaded AXI4 Asynchronous CDC & Cross-Width Bridge
 *   s_clk (S_DATA_WIDTH) --[axi_cdc Gray-code FIFOs]--> m_clk (S_DATA_WIDTH) --[axi_adapter]--> m_clk (M_DATA_WIDTH)
 *
 * Uses unmodified MIT upstream axi_adapter.v (verified via SHA256SUMS).
 */
module axi_cdc_bridge_top #(
    parameter integer ADDR_WIDTH   = 16,
    parameter integer S_DATA_WIDTH = 64,
    parameter integer S_STRB_WIDTH = (S_DATA_WIDTH / 8),
    parameter integer M_DATA_WIDTH = 32,
    parameter integer M_STRB_WIDTH = (M_DATA_WIDTH / 8),
    parameter integer ID_WIDTH     = 4,
    parameter integer FORWARD_ID   = 1
) (
    // Slave side (s_clk)
    input  wire                    s_clk,
    input  wire                    s_rst,
    input  wire [ID_WIDTH-1:0]     s_axi_awid,
    input  wire [ADDR_WIDTH-1:0]   s_axi_awaddr,
    input  wire [7:0]              s_axi_awlen,
    input  wire [2:0]              s_axi_awsize,
    input  wire [1:0]              s_axi_awburst,
    input  wire                    s_axi_awlock,
    input  wire [3:0]              s_axi_awcache,
    input  wire [2:0]              s_axi_awprot,
    input  wire [3:0]              s_axi_awqos,
    input  wire [3:0]              s_axi_awregion,
    input  wire                    s_axi_awvalid,
    output wire                    s_axi_awready,
    input  wire [S_DATA_WIDTH-1:0] s_axi_wdata,
    input  wire [S_STRB_WIDTH-1:0] s_axi_wstrb,
    input  wire                    s_axi_wlast,
    input  wire                    s_axi_wvalid,
    output wire                    s_axi_wready,
    output wire [ID_WIDTH-1:0]     s_axi_bid,
    output wire [1:0]              s_axi_bresp,
    output wire                    s_axi_bvalid,
    input  wire                    s_axi_bready,
    input  wire [ID_WIDTH-1:0]     s_axi_arid,
    input  wire [ADDR_WIDTH-1:0]   s_axi_araddr,
    input  wire [7:0]              s_axi_arlen,
    input  wire [2:0]              s_axi_arsize,
    input  wire [1:0]              s_axi_arburst,
    input  wire                    s_axi_arlock,
    input  wire [3:0]              s_axi_arcache,
    input  wire [2:0]              s_axi_arprot,
    input  wire [3:0]              s_axi_arqos,
    input  wire [3:0]              s_axi_arregion,
    input  wire                    s_axi_arvalid,
    output wire                    s_axi_arready,
    output wire [ID_WIDTH-1:0]     s_axi_rid,
    output wire [S_DATA_WIDTH-1:0] s_axi_rdata,
    output wire [1:0]              s_axi_rresp,
    output wire                    s_axi_rlast,
    output wire                    s_axi_rvalid,
    input  wire                    s_axi_rready,

    // Master side (m_clk)
    input  wire                    m_clk,
    input  wire                    m_rst,
    output wire [ID_WIDTH-1:0]     m_axi_awid,
    output wire [ADDR_WIDTH-1:0]   m_axi_awaddr,
    output wire [7:0]              m_axi_awlen,
    output wire [2:0]              m_axi_awsize,
    output wire [1:0]              m_axi_awburst,
    output wire                    m_axi_awlock,
    output wire [3:0]              m_axi_awcache,
    output wire [2:0]              m_axi_awprot,
    output wire [3:0]              m_axi_awqos,
    output wire [3:0]              m_axi_awregion,
    output wire                    m_axi_awvalid,
    input  wire                    m_axi_awready,
    output wire [M_DATA_WIDTH-1:0] m_axi_wdata,
    output wire [M_STRB_WIDTH-1:0] m_axi_wstrb,
    output wire                    m_axi_wlast,
    output wire                    m_axi_wvalid,
    input  wire                    m_axi_wready,
    input  wire [ID_WIDTH-1:0]     m_axi_bid,
    input  wire [1:0]              m_axi_bresp,
    input  wire                    m_axi_bvalid,
    output wire                    m_axi_bready,
    output wire [ID_WIDTH-1:0]     m_axi_arid,
    output wire [ADDR_WIDTH-1:0]   m_axi_araddr,
    output wire [7:0]              m_axi_arlen,
    output wire [2:0]              m_axi_arsize,
    output wire [1:0]              m_axi_arburst,
    output wire                    m_axi_arlock,
    output wire [3:0]              m_axi_arcache,
    output wire [2:0]              m_axi_arprot,
    output wire [3:0]              m_axi_arqos,
    output wire [3:0]              m_axi_arregion,
    output wire                    m_axi_arvalid,
    input  wire                    m_axi_arready,
    input  wire [ID_WIDTH-1:0]     m_axi_rid,
    input  wire [M_DATA_WIDTH-1:0] m_axi_rdata,
    input  wire [1:0]              m_axi_rresp,
    input  wire                    m_axi_rlast,
    input  wire                    m_axi_rvalid,
    output wire                    m_axi_rready
);

    // Internal m_clk S_DATA_WIDTH AXI4 bus between axi_cdc and axi_adapter
    wire [ID_WIDTH-1:0]     mid_awid, mid_bid, mid_arid, mid_rid;
    wire [ADDR_WIDTH-1:0]   mid_awaddr, mid_araddr;
    wire [7:0]              mid_awlen, mid_arlen;
    wire [2:0]              mid_awsize, mid_arsize, mid_awprot, mid_arprot;
    wire [1:0]              mid_awburst, mid_arburst, mid_bresp, mid_rresp;
    wire                    mid_awlock, mid_arlock;
    wire [3:0]              mid_awcache, mid_arcache, mid_awqos, mid_arqos, mid_awregion, mid_arregion;
    wire                    mid_awvalid, mid_awready, mid_wlast, mid_wvalid, mid_wready;
    wire [S_DATA_WIDTH-1:0] mid_wdata, mid_rdata;
    wire [S_STRB_WIDTH-1:0] mid_wstrb;
    wire                    mid_bvalid, mid_bready, mid_arvalid, mid_arready, mid_rlast, mid_rvalid, mid_rready;

    axi_cdc #(
        .ADDR_WIDTH(ADDR_WIDTH),
        .DATA_WIDTH(S_DATA_WIDTH),
        .STRB_WIDTH(S_STRB_WIDTH),
        .ID_WIDTH(ID_WIDTH)
    ) u_cdc (
        .s_clk(s_clk), .s_rst(s_rst),
        .s_axi_awid(s_axi_awid), .s_axi_awaddr(s_axi_awaddr), .s_axi_awlen(s_axi_awlen),
        .s_axi_awsize(s_axi_awsize), .s_axi_awburst(s_axi_awburst), .s_axi_awlock(s_axi_awlock),
        .s_axi_awcache(s_axi_awcache), .s_axi_awprot(s_axi_awprot), .s_axi_awqos(s_axi_awqos),
        .s_axi_awregion(s_axi_awregion), .s_axi_awvalid(s_axi_awvalid), .s_axi_awready(s_axi_awready),
        .s_axi_wdata(s_axi_wdata), .s_axi_wstrb(s_axi_wstrb), .s_axi_wlast(s_axi_wlast),
        .s_axi_wvalid(s_axi_wvalid), .s_axi_wready(s_axi_wready),
        .s_axi_bid(s_axi_bid), .s_axi_bresp(s_axi_bresp), .s_axi_bvalid(s_axi_bvalid), .s_axi_bready(s_axi_bready),
        .s_axi_arid(s_axi_arid), .s_axi_araddr(s_axi_araddr), .s_axi_arlen(s_axi_arlen),
        .s_axi_arsize(s_axi_arsize), .s_axi_arburst(s_axi_arburst), .s_axi_arlock(s_axi_arlock),
        .s_axi_arcache(s_axi_arcache), .s_axi_arprot(s_axi_arprot), .s_axi_arqos(s_axi_arqos),
        .s_axi_arregion(s_axi_arregion), .s_axi_arvalid(s_axi_arvalid), .s_axi_arready(s_axi_arready),
        .s_axi_rid(s_axi_rid), .s_axi_rdata(s_axi_rdata), .s_axi_rresp(s_axi_rresp),
        .s_axi_rlast(s_axi_rlast), .s_axi_rvalid(s_axi_rvalid), .s_axi_rready(s_axi_rready),

        .m_clk(m_clk), .m_rst(m_rst),
        .m_axi_awid(mid_awid), .m_axi_awaddr(mid_awaddr), .m_axi_awlen(mid_awlen),
        .m_axi_awsize(mid_awsize), .m_axi_awburst(mid_awburst), .m_axi_awlock(mid_awlock),
        .m_axi_awcache(mid_awcache), .m_axi_awprot(mid_awprot), .m_axi_awqos(mid_awqos),
        .m_axi_awregion(mid_awregion), .m_axi_awvalid(mid_awvalid), .m_axi_awready(mid_awready),
        .m_axi_wdata(mid_wdata), .m_axi_wstrb(mid_wstrb), .m_axi_wlast(mid_wlast),
        .m_axi_wvalid(mid_wvalid), .m_axi_wready(mid_wready),
        .m_axi_bid(mid_bid), .m_axi_bresp(mid_bresp), .m_axi_bvalid(mid_bvalid), .m_axi_bready(mid_bready),
        .m_axi_arid(mid_arid), .m_axi_araddr(mid_araddr), .m_axi_arlen(mid_arlen),
        .m_axi_arsize(mid_arsize), .m_axi_arburst(mid_arburst), .m_axi_arlock(mid_arlock),
        .m_axi_arcache(mid_arcache), .m_axi_arprot(mid_arprot), .m_axi_arqos(mid_arqos),
        .m_axi_arregion(mid_arregion), .m_axi_arvalid(mid_arvalid), .m_axi_arready(mid_arready),
        .m_axi_rid(mid_rid), .m_axi_rdata(mid_rdata), .m_axi_rresp(mid_rresp),
        .m_axi_rlast(mid_rlast), .m_axi_rvalid(mid_rvalid), .m_axi_rready(mid_rready)
    );

    axi_adapter #(
        .ADDR_WIDTH(ADDR_WIDTH),
        .S_DATA_WIDTH(S_DATA_WIDTH),
        .S_STRB_WIDTH(S_STRB_WIDTH),
        .M_DATA_WIDTH(M_DATA_WIDTH),
        .M_STRB_WIDTH(M_STRB_WIDTH),
        .ID_WIDTH(ID_WIDTH),
        .FORWARD_ID(FORWARD_ID)
    ) u_adapter (
        .clk(m_clk), .rst(m_rst),
        .s_axi_awid(mid_awid), .s_axi_awaddr(mid_awaddr), .s_axi_awlen(mid_awlen),
        .s_axi_awsize(mid_awsize), .s_axi_awburst(mid_awburst), .s_axi_awlock(mid_awlock),
        .s_axi_awcache(mid_awcache), .s_axi_awprot(mid_awprot), .s_axi_awqos(mid_awqos),
        .s_axi_awregion(mid_awregion), .s_axi_awuser(1'b0), .s_axi_awvalid(mid_awvalid), .s_axi_awready(mid_awready),
        .s_axi_wdata(mid_wdata), .s_axi_wstrb(mid_wstrb), .s_axi_wlast(mid_wlast),
        .s_axi_wuser(1'b0), .s_axi_wvalid(mid_wvalid), .s_axi_wready(mid_wready),
        .s_axi_bid(mid_bid), .s_axi_bresp(mid_bresp), .s_axi_buser(), .s_axi_bvalid(mid_bvalid), .s_axi_bready(mid_bready),
        .s_axi_arid(mid_arid), .s_axi_araddr(mid_araddr), .s_axi_arlen(mid_arlen),
        .s_axi_arsize(mid_arsize), .s_axi_arburst(mid_arburst), .s_axi_arlock(mid_arlock),
        .s_axi_arcache(mid_arcache), .s_axi_arprot(mid_arprot), .s_axi_arqos(mid_arqos),
        .s_axi_arregion(mid_arregion), .s_axi_aruser(1'b0), .s_axi_arvalid(mid_arvalid), .s_axi_arready(mid_arready),
        .s_axi_rid(mid_rid), .s_axi_rdata(mid_rdata), .s_axi_rresp(mid_rresp),
        .s_axi_rlast(mid_rlast), .s_axi_ruser(), .s_axi_rvalid(mid_rvalid), .s_axi_rready(mid_rready),

        .m_axi_awid(m_axi_awid), .m_axi_awaddr(m_axi_awaddr), .m_axi_awlen(m_axi_awlen),
        .m_axi_awsize(m_axi_awsize), .m_axi_awburst(m_axi_awburst), .m_axi_awlock(m_axi_awlock),
        .m_axi_awcache(m_axi_awcache), .m_axi_awprot(m_axi_awprot), .m_axi_awqos(m_axi_awqos),
        .m_axi_awregion(m_axi_awregion), .m_axi_awuser(), .m_axi_awvalid(m_axi_awvalid), .m_axi_awready(m_axi_awready),
        .m_axi_wdata(m_axi_wdata), .m_axi_wstrb(m_axi_wstrb), .m_axi_wlast(m_axi_wlast),
        .m_axi_wuser(), .m_axi_wvalid(m_axi_wvalid), .m_axi_wready(m_axi_wready),
        .m_axi_bid(m_axi_bid), .m_axi_bresp(m_axi_bresp), .m_axi_buser(1'b0), .m_axi_bvalid(m_axi_bvalid), .m_axi_bready(m_axi_bready),
        .m_axi_arid(m_axi_arid), .m_axi_araddr(m_axi_araddr), .m_axi_arlen(m_axi_arlen),
        .m_axi_arsize(m_axi_arsize), .m_axi_arburst(m_axi_arburst), .m_axi_arlock(m_axi_arlock),
        .m_axi_arcache(m_axi_arcache), .m_axi_arprot(m_axi_arprot), .m_axi_arqos(m_axi_arqos),
        .m_axi_arregion(m_axi_arregion), .m_axi_aruser(), .m_axi_arvalid(m_axi_arvalid), .m_axi_arready(m_axi_arready),
        .m_axi_rid(m_axi_rid), .m_axi_rdata(m_axi_rdata), .m_axi_rresp(m_axi_rresp),
        .m_axi_rlast(m_axi_rlast), .m_axi_ruser(1'b0), .m_axi_rvalid(m_axi_rvalid), .m_axi_rready(m_axi_rready)
    );

endmodule

`default_nettype wire
