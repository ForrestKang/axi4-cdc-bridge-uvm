`timescale 1ns/1ps
// Cascaded axi_cdc (Gray-code FIFOs) + unmodified MIT axi_adapter cross-width burst TB
// Runs 4 width configs (64->32, 32->16, 32->64, 64->8) under async 100 MHz <-> ~73 MHz clocks!
module axi4_width_worker #(
  parameter int    S_DW = 64,
  parameter int    M_DW = 32,
  parameter string TAG  = "w64_to_32"
) (
  output logic done,
  output int   checked,
  output int   errors
);
  localparam int AW   = 16;
  localparam int IDW  = 4;
  localparam int S_SW = S_DW / 8;
  localparam int M_SW = M_DW / 8;
  localparam logic [2:0] S_SIZE = $clog2(S_SW);
  localparam logic [2:0] M_SIZE = $clog2(M_SW);

  logic s_clk = 0, m_clk = 0, s_rst = 1, m_rst = 1;
  always #5.0   s_clk = ~s_clk;   // 100 MHz
  always #6.849 m_clk = ~m_clk;   // ~73 MHz

  logic [IDW-1:0]  s_awid=0, s_arid=0;
  logic [AW-1:0]   s_awaddr=0, s_araddr=0;
  logic [7:0]      s_awlen=0, s_arlen=0;
  logic [1:0]      s_awburst=2'b01, s_arburst=2'b01;
  logic            s_awvalid=0, s_wvalid=0, s_wlast=0, s_bready=1, s_arvalid=0, s_rready=1;
  wire             s_awready, s_wready, s_bvalid, s_arready, s_rvalid, s_rlast;
  logic [S_DW-1:0] s_wdata=0;
  wire  [S_DW-1:0] s_rdata;
  logic [S_SW-1:0] s_wstrb={S_SW{1'b1}};
  wire  [IDW-1:0]  s_bid, s_rid;
  wire  [1:0]      s_bresp, s_rresp;

  wire  [IDW-1:0]  m_awid, m_arid;
  wire  [AW-1:0]   m_awaddr, m_araddr;
  wire  [7:0]      m_awlen, m_arlen;
  wire  [2:0]      m_awsize, m_arsize;
  wire  [1:0]      m_awburst, m_arburst;
  wire             m_awvalid, m_wvalid, m_wlast, m_bready, m_arvalid, m_rready;
  logic            m_awready=1, m_wready=1, m_bvalid=0, m_arready=1, m_rvalid=0, m_rlast=0;
  wire  [M_DW-1:0] m_wdata;
  logic [M_DW-1:0] m_rdata=0;
  wire  [M_SW-1:0] m_wstrb;
  logic [IDW-1:0]  m_bid=0, m_rid=0;
  logic [1:0]      m_bresp=0, m_rresp=0;

  axi_cdc_bridge_top #(.ADDR_WIDTH(AW), .S_DATA_WIDTH(S_DW), .M_DATA_WIDTH(M_DW), .ID_WIDTH(IDW), .FORWARD_ID(1)) dut (
    .s_clk(s_clk), .s_rst(s_rst),
    .s_axi_awid(s_awid), .s_axi_awaddr(s_awaddr), .s_axi_awlen(s_awlen),
    .s_axi_awsize(S_SIZE), .s_axi_awburst(s_awburst), .s_axi_awlock(1'b0),
    .s_axi_awcache(4'd0), .s_axi_awprot(3'd0), .s_axi_awqos(4'd0), .s_axi_awregion(4'd0),
    .s_axi_awvalid(s_awvalid), .s_axi_awready(s_awready),
    .s_axi_wdata(s_wdata), .s_axi_wstrb(s_wstrb), .s_axi_wlast(s_wlast),
    .s_axi_wvalid(s_wvalid), .s_axi_wready(s_wready),
    .s_axi_bid(s_bid), .s_axi_bresp(s_bresp), .s_axi_bvalid(s_bvalid), .s_axi_bready(s_bready),
    .s_axi_arid(s_arid), .s_axi_araddr(s_araddr), .s_axi_arlen(s_arlen),
    .s_axi_arsize(S_SIZE), .s_axi_arburst(s_arburst), .s_axi_arlock(1'b0),
    .s_axi_arcache(4'd0), .s_axi_arprot(3'd0), .s_axi_arqos(4'd0), .s_axi_arregion(4'd0),
    .s_axi_arvalid(s_arvalid), .s_axi_arready(s_arready),
    .s_axi_rid(s_rid), .s_axi_rdata(s_rdata), .s_axi_rresp(s_rresp),
    .s_axi_rlast(s_rlast), .s_axi_rvalid(s_rvalid), .s_axi_rready(s_rready),
    .m_clk(m_clk), .m_rst(m_rst),
    .m_axi_awid(m_awid), .m_axi_awaddr(m_awaddr), .m_axi_awlen(m_awlen),
    .m_axi_awsize(m_awsize), .m_axi_awburst(m_awburst), .m_axi_awlock(),
    .m_axi_awcache(), .m_axi_awprot(), .m_axi_awqos(), .m_axi_awregion(),
    .m_axi_awvalid(m_awvalid), .m_axi_awready(m_awready),
    .m_axi_wdata(m_wdata), .m_axi_wstrb(m_wstrb), .m_axi_wlast(m_wlast),
    .m_axi_wvalid(m_wvalid), .m_axi_wready(m_wready),
    .m_axi_bid(m_bid), .m_axi_bresp(m_bresp), .m_axi_bvalid(m_bvalid), .m_axi_bready(m_bready),
    .m_axi_arid(m_arid), .m_axi_araddr(m_araddr), .m_axi_arlen(m_arlen),
    .m_axi_arsize(m_arsize), .m_axi_arburst(m_arburst), .m_axi_arlock(),
    .m_axi_arcache(), .m_axi_arprot(), .m_axi_arqos(), .m_axi_arregion(),
    .m_axi_arvalid(m_arvalid), .m_axi_arready(m_arready),
    .m_axi_rid(m_rid), .m_axi_rdata(m_rdata), .m_axi_rresp(m_rresp),
    .m_axi_rlast(m_rlast), .m_axi_rvalid(m_rvalid), .m_axi_rready(m_rready)
  );

  logic [7:0] smem [0:4095];
  logic [7:0] rmem [0:4095];
  logic [IDW-1:0] aw_id=0, ar_id=0;
  logic [AW-1:0]  aw_a=0, ar_a=0;
  logic [2:0]     aw_sz=M_SIZE, ar_sz=M_SIZE;
  logic [7:0]     ar_l=0;
  bit aw_act=0, ar_act=0;
  int wb=0, rb=0;

  always @(posedge m_clk) begin
    if (m_rst) begin
      aw_act=0; ar_act=0; wb=0; rb=0; m_bvalid<=0; m_rvalid<=0; m_rlast<=0;
    end else begin
      if (m_bvalid && m_bready) m_bvalid <= 0;
      if (m_awvalid && m_awready && !aw_act) begin aw_id=m_awid; aw_a=m_awaddr; aw_sz=m_awsize; aw_act=1; wb=0; end
      if (m_wvalid && m_wready && aw_act) begin
        int nb = 1 << int'(aw_sz);
        int al = int'(aw_a) & 12'hFFF;
        int ba = (al & ~(M_SW-1)) + wb * nb;
        int word_a = ba & ~(M_SW-1);
        for (int b = 0; b < M_SW; b++) if (m_wstrb[b]) smem[word_a + b] = m_wdata[b*8 +: 8];
        if (m_wlast) begin m_bid<=aw_id; m_bresp<=2'b00; m_bvalid<=1; aw_act=0; end else wb++;
      end
      if (m_arvalid && m_arready && !ar_act) begin
        int word_a; logic [M_DW-1:0] rv;
        ar_id=m_arid; ar_a=m_araddr; ar_l=m_arlen; ar_sz=m_arsize; ar_act=1; rb=0;
        word_a = (int'(ar_a) & 12'hFFF) & ~(M_SW-1);
        for (int b = 0; b < M_SW; b++) rv[b*8 +: 8] = smem[word_a + b];
        m_rid<=ar_id; m_rdata<=rv; m_rresp<=2'b00; m_rlast<=(ar_l==0); m_rvalid<=1;
      end else if (m_rvalid && m_rready) begin
        if (rb == int'(ar_l)) begin m_rvalid<=0; m_rlast<=0; ar_act=0; end
        else begin
          int nb = 1 << int'(ar_sz);
          int word_a; logic [M_DW-1:0] rv;
          rb++;
          word_a = ((int'(ar_a) & 12'hFFF) & ~(M_SW-1)) + rb * nb;
          word_a = word_a & ~(M_SW-1);
          for (int b = 0; b < M_SW; b++) rv[b*8 +: 8] = smem[word_a + b];
          m_rdata<=rv; m_rlast<=(rb==int'(ar_l));
        end
      end
    end
  end

  task automatic run_burst_pair(input logic [IDW-1:0] id, input logic [AW-1:0] addr, input int nbeats, input logic [7:0] seed_b);
    @(negedge s_clk);
    s_awid=id; s_awaddr=addr; s_awlen=nbeats-1; s_awburst=2'b01; s_awvalid=1;
    do @(posedge s_clk); while (!s_awready);
    @(negedge s_clk); s_awvalid=0;
    for (int bt = 0; bt < nbeats; bt++) begin
      logic [S_DW-1:0] d;
      for (int b = 0; b < S_SW; b++) begin
        d[b*8 +: 8] = seed_b + bt[7:0]*8'h10 + b[7:0];
        rmem[(int'(addr) & 12'hFFF) + bt*S_SW + b] = d[b*8 +: 8];
      end
      s_wdata=d; s_wstrb={S_SW{1'b1}}; s_wlast=(bt==nbeats-1); s_wvalid=1;
      do @(posedge s_clk); while (!s_wready);
      @(negedge s_clk);
    end
    s_wvalid=0; s_wlast=0;
    do @(posedge s_clk); while (!s_bvalid);
    if (s_bid !== id || s_bresp !== 2'b00) errors++;

    @(negedge s_clk);
    s_arid=id; s_araddr=addr; s_arlen=nbeats-1; s_arburst=2'b01; s_arvalid=1;
    do @(posedge s_clk); while (!s_arready);
    @(negedge s_clk); s_arvalid=0;
    for (int bt = 0; bt < nbeats; bt++) begin
      logic [S_DW-1:0] exp_d;
      for (int b = 0; b < S_SW; b++) exp_d[b*8 +: 8] = rmem[(int'(addr) & 12'hFFF) + bt*S_SW + b];
      do @(posedge s_clk); while (!s_rvalid);
      checked++;
      if (s_rid !== id || s_rresp !== 2'b00 || s_rdata !== exp_d || s_rlast !== (bt==nbeats-1)) begin
        errors++;
        $display("[WIDTH_ERR] %s id=%0h bt=%0d exp=0x%0h act=0x%0h", TAG, id, bt, exp_d, s_rdata);
      end
    end
  endtask

  initial begin
    done=0; checked=0; errors=0;
    foreach (smem[i]) begin smem[i]=0; rmem[i]=0; end
    #80; @(negedge s_clk); s_rst=0; @(negedge m_clk); m_rst=0; #30;
    run_burst_pair(4'h1, 16'h0100, 1, 8'h11);
    run_burst_pair(4'h2, 16'h0200, 2, 8'h31);
    run_burst_pair(4'h5, 16'h0400, 4, 8'h51);
    run_burst_pair(4'h9, 16'h0800, 8, 8'h91);
    $display("[WIDTH_RESULT] cfg=%s S_DW=%0d M_DW=%0d checked=%0d errors=%0d status=%s",
             TAG, S_DW, M_DW, checked, errors, (errors == 0 ? "PASS" : "FAIL"));
    done=1;
  end
endmodule

module axi4_bridge_width_tb;
  logic [3:0] done;
  int checked[4], errors[4];

  axi4_width_worker #(.S_DW(64), .M_DW(32), .TAG("w64_to_32")) u0(done[0], checked[0], errors[0]);
  axi4_width_worker #(.S_DW(32), .M_DW(16), .TAG("w32_to_16")) u1(done[1], checked[1], errors[1]);
  axi4_width_worker #(.S_DW(32), .M_DW(64), .TAG("w32_to_64")) u2(done[2], checked[2], errors[2]);
  axi4_width_worker #(.S_DW(64), .M_DW(8),  .TAG("w64_to_8"))  u3(done[3], checked[3], errors[3]);

  initial begin
    int tc = 0, te = 0;
    wait (&done);
    for (int i = 0; i < 4; i++) begin tc += checked[i]; te += errors[i]; end
    $display("[WIDTH_SUMMARY] configs=4 checked=%0d errors=%0d status=%s", tc, te, (te == 0 ? "PASS" : "FAIL"));
    if (te != 0) $fatal(1, "Cross-width bridge burst check failed");
    $finish;
  end
  initial #500000 $fatal(1, "Width TB timeout");
endmodule
