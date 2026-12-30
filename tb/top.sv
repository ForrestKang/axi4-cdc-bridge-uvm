`timescale 1ns/1ps

module top;
  import uvm_pkg::*;
  `include "uvm_macros.svh"
  import axi4_pkg::*;

  real s_half_ns = 5.0;
  real m_half_ns = 10.0;
  logic s_clk = 1'b0, m_clk = 1'b0;
  logic init_s_rst = 1'b1, init_m_rst = 1'b1;
  logic s_rst, m_rst;

  axi4_s_if s_if (.clk(s_clk), .rst(s_rst));
  axi4_m_if m_if (.clk(m_clk), .rst(m_rst));

  assign s_rst = init_s_rst || s_if.rst_req;
  assign m_rst = init_m_rst || s_if.rst_req;

  initial begin
    void'($value$plusargs("S_HALF_NS=%f", s_half_ns));
    void'($value$plusargs("M_HALF_NS=%f", m_half_ns));
    fork
      forever #(s_half_ns * 1ns) s_clk = ~s_clk;
      forever #(m_half_ns * 1ns) m_clk = ~m_clk;
    join
  end

  initial begin
    real hold_ns;
    #0.1;
    hold_ns = ((s_half_ns > m_half_ns) ? s_half_ns : m_half_ns) * 10.0;
    init_s_rst = 1'b1; init_m_rst = 1'b1;
    #(hold_ns * 1ns);
    @(negedge s_clk); init_s_rst = 1'b0;
    @(negedge m_clk); init_m_rst = 1'b0;
  end

  axi_cdc #(
    .ADDR_WIDTH(16),
    .DATA_WIDTH(32),
    .ID_WIDTH(4)
  ) dut (
    .s_clk(s_clk), .s_rst(s_rst),
    .s_axi_awid(s_if.awid), .s_axi_awaddr(s_if.awaddr), .s_axi_awlen(s_if.awlen),
    .s_axi_awsize(s_if.awsize), .s_axi_awburst(s_if.awburst), .s_axi_awlock(s_if.awlock),
    .s_axi_awcache(s_if.awcache), .s_axi_awprot(s_if.awprot), .s_axi_awqos(s_if.awqos),
    .s_axi_awregion(s_if.awregion), .s_axi_awvalid(s_if.awvalid), .s_axi_awready(s_if.awready),
    .s_axi_wdata(s_if.wdata), .s_axi_wstrb(s_if.wstrb), .s_axi_wlast(s_if.wlast),
    .s_axi_wvalid(s_if.wvalid), .s_axi_wready(s_if.wready),
    .s_axi_bid(s_if.bid), .s_axi_bresp(s_if.bresp), .s_axi_bvalid(s_if.bvalid), .s_axi_bready(s_if.bready),
    .s_axi_arid(s_if.arid), .s_axi_araddr(s_if.araddr), .s_axi_arlen(s_if.arlen),
    .s_axi_arsize(s_if.arsize), .s_axi_arburst(s_if.arburst), .s_axi_arlock(s_if.arlock),
    .s_axi_arcache(s_if.arcache), .s_axi_arprot(s_if.arprot), .s_axi_arqos(s_if.arqos),
    .s_axi_arregion(s_if.arregion), .s_axi_arvalid(s_if.arvalid), .s_axi_arready(s_if.arready),
    .s_axi_rid(s_if.rid), .s_axi_rdata(s_if.rdata), .s_axi_rresp(s_if.rresp),
    .s_axi_rlast(s_if.rlast), .s_axi_rvalid(s_if.rvalid), .s_axi_rready(s_if.rready),

    .m_clk(m_clk), .m_rst(m_rst),
    .m_axi_awid(m_if.awid), .m_axi_awaddr(m_if.awaddr), .m_axi_awlen(m_if.awlen),
    .m_axi_awsize(m_if.awsize), .m_axi_awburst(m_if.awburst), .m_axi_awlock(m_if.awlock),
    .m_axi_awcache(m_if.awcache), .m_axi_awprot(m_if.awprot), .m_axi_awqos(m_if.awqos),
    .m_axi_awregion(m_if.awregion), .m_axi_awvalid(m_if.awvalid), .m_axi_awready(m_if.awready),
    .m_axi_wdata(m_if.wdata), .m_axi_wstrb(m_if.wstrb), .m_axi_wlast(m_if.wlast),
    .m_axi_wvalid(m_if.wvalid), .m_axi_wready(m_if.wready),
    .m_axi_bid(m_if.bid), .m_axi_bresp(m_if.bresp), .m_axi_bvalid(m_if.bvalid), .m_axi_bready(m_if.bready),
    .m_axi_arid(m_if.arid), .m_axi_araddr(m_if.araddr), .m_axi_arlen(m_if.arlen),
    .m_axi_arsize(m_if.arsize), .m_axi_arburst(m_if.arburst), .m_axi_arlock(m_if.arlock),
    .m_axi_arcache(m_if.arcache), .m_axi_arprot(m_if.arprot), .m_axi_arqos(m_if.arqos),
    .m_axi_arregion(m_if.arregion), .m_axi_arvalid(m_if.arvalid), .m_axi_arready(m_if.arready),
    .m_axi_rid(m_if.rid), .m_axi_rdata(m_if.rdata), .m_axi_rresp(m_if.rresp),
    .m_axi_rlast(m_if.rlast), .m_axi_rvalid(m_if.rvalid), .m_axi_rready(m_if.rready)
  );

  axi4_proto_sva #(.ADDR_WIDTH(16), .DATA_WIDTH(32), .ID_WIDTH(4), .TAG("S")) sva_s (
    .clk(s_clk), .rst(s_rst),
    .awid(s_if.awid), .awaddr(s_if.awaddr), .awlen(s_if.awlen), .awsize(s_if.awsize), .awburst(s_if.awburst), .awvalid(s_if.awvalid), .awready(s_if.awready),
    .wdata(s_if.wdata), .wstrb(s_if.wstrb), .wlast(s_if.wlast), .wvalid(s_if.wvalid), .wready(s_if.wready),
    .bid(s_if.bid), .bresp(s_if.bresp), .bvalid(s_if.bvalid), .bready(s_if.bready),
    .arid(s_if.arid), .araddr(s_if.araddr), .arlen(s_if.arlen), .arsize(s_if.arsize), .arburst(s_if.arburst), .arvalid(s_if.arvalid), .arready(s_if.arready),
    .rid(s_if.rid), .rdata(s_if.rdata), .rresp(s_if.rresp), .rlast(s_if.rlast), .rvalid(s_if.rvalid), .rready(s_if.rready)
  );

  axi4_proto_sva #(.ADDR_WIDTH(16), .DATA_WIDTH(32), .ID_WIDTH(4), .TAG("M")) sva_m (
    .clk(m_clk), .rst(m_rst),
    .awid(m_if.awid), .awaddr(m_if.awaddr), .awlen(m_if.awlen), .awsize(m_if.awsize), .awburst(m_if.awburst), .awvalid(m_if.awvalid), .awready(m_if.awready),
    .wdata(m_if.wdata), .wstrb(m_if.wstrb), .wlast(m_if.wlast), .wvalid(m_if.wvalid), .wready(m_if.wready),
    .bid(m_if.bid), .bresp(m_if.bresp), .bvalid(m_if.bvalid), .bready(m_if.bready),
    .arid(m_if.arid), .araddr(m_if.araddr), .arlen(m_if.arlen), .arsize(m_if.arsize), .arburst(m_if.arburst), .arvalid(m_if.arvalid), .arready(m_if.arready),
    .rid(m_if.rid), .rdata(m_if.rdata), .rresp(m_if.rresp), .rlast(m_if.rlast), .rvalid(m_if.rvalid), .rready(m_if.rready)
  );

  axi4_gray_cdc_sva sva_gray (
    .s_clk(s_clk), .s_rst(s_rst), .m_clk(m_clk), .m_rst(m_rst),
    .aw_wr_bin(dut.u_aw_fifo.wr_bin), .aw_wr_gray(dut.u_aw_fifo.wr_gray), .aw_rd_gray(dut.u_aw_fifo.rd_gray),
    .aw_wr_g_s2(dut.u_aw_fifo.wr_gray_sync2), .aw_rd_g_s2(dut.u_aw_fifo.rd_gray_sync2),
    .aw_full(dut.u_aw_fifo.fifo_full), .aw_empty(dut.u_aw_fifo.fifo_empty), .aw_push(dut.u_aw_fifo.push), .aw_pop(dut.u_aw_fifo.pop),
    .aw_s_ready(dut.u_aw_fifo.s_ready), .aw_m_valid(dut.u_aw_fifo.m_valid), .aw_m_ready(dut.u_aw_fifo.m_ready),

    .w_wr_bin(dut.u_w_fifo.wr_bin), .w_wr_gray(dut.u_w_fifo.wr_gray), .w_rd_gray(dut.u_w_fifo.rd_gray),
    .w_wr_g_s2(dut.u_w_fifo.wr_gray_sync2), .w_rd_g_s2(dut.u_w_fifo.rd_gray_sync2),
    .w_full(dut.u_w_fifo.fifo_full), .w_empty(dut.u_w_fifo.fifo_empty), .w_push(dut.u_w_fifo.push), .w_pop(dut.u_w_fifo.pop),
    .w_s_ready(dut.u_w_fifo.s_ready), .w_m_valid(dut.u_w_fifo.m_valid), .w_m_ready(dut.u_w_fifo.m_ready),

    .b_wr_bin(dut.u_b_fifo.wr_bin), .b_wr_gray(dut.u_b_fifo.wr_gray), .b_rd_gray(dut.u_b_fifo.rd_gray),
    .b_wr_g_s2(dut.u_b_fifo.wr_gray_sync2), .b_rd_g_s2(dut.u_b_fifo.rd_gray_sync2),
    .b_full(dut.u_b_fifo.fifo_full), .b_empty(dut.u_b_fifo.fifo_empty), .b_push(dut.u_b_fifo.push), .b_pop(dut.u_b_fifo.pop),
    .b_s_ready(dut.u_b_fifo.s_ready), .b_m_valid(dut.u_b_fifo.m_valid), .b_m_ready(dut.u_b_fifo.m_ready),

    .ar_wr_bin(dut.u_ar_fifo.wr_bin), .ar_wr_gray(dut.u_ar_fifo.wr_gray), .ar_rd_gray(dut.u_ar_fifo.rd_gray),
    .ar_wr_g_s2(dut.u_ar_fifo.wr_gray_sync2), .ar_rd_g_s2(dut.u_ar_fifo.rd_gray_sync2),
    .ar_full(dut.u_ar_fifo.fifo_full), .ar_empty(dut.u_ar_fifo.fifo_empty), .ar_push(dut.u_ar_fifo.push), .ar_pop(dut.u_ar_fifo.pop),
    .ar_s_ready(dut.u_ar_fifo.s_ready), .ar_m_valid(dut.u_ar_fifo.m_valid), .ar_m_ready(dut.u_ar_fifo.m_ready),

    .r_wr_bin(dut.u_r_fifo.wr_bin), .r_wr_gray(dut.u_r_fifo.wr_gray), .r_rd_gray(dut.u_r_fifo.rd_gray),
    .r_wr_g_s2(dut.u_r_fifo.wr_gray_sync2), .r_rd_g_s2(dut.u_r_fifo.rd_gray_sync2),
    .r_full(dut.u_r_fifo.fifo_full), .r_empty(dut.u_r_fifo.fifo_empty), .r_push(dut.u_r_fifo.push), .r_pop(dut.u_r_fifo.pop),
    .r_s_ready(dut.u_r_fifo.s_ready), .r_m_valid(dut.u_r_fifo.m_valid), .r_m_ready(dut.u_r_fifo.m_ready)
  );

  initial begin
    uvm_config_db#(virtual axi4_s_if)::set(null, "*", "s_vif", s_if);
    uvm_config_db#(virtual axi4_m_if)::set(null, "*", "m_vif", m_if);
    run_test();
  end

  initial begin
    static longint wd_ns = 50_000_000;
    void'($value$plusargs("WATCHDOG_NS=%d", wd_ns));
    #(wd_ns * 1ns);
    `uvm_fatal("WATCHDOG", $sformatf("simulation time limit reached (%0d ns)", wd_ns))
  end
endmodule
