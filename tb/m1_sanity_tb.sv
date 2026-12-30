`timescale 1ns/1ps
/*
 * Milestone 1 Sanity Testbench
 *  1) axi_cdc (32-bit, async 100 MHz <-> 73 MHz):
 *     - 4-beat INCR Burst write & readback
 *     - 2-ID multi-outstanding read requests with deliberate Out-of-Order (ID 2 before ID 1) return!
 *  2) axi_cdc_bridge_top (64-bit @ 100 MHz -> 32-bit @ 73 MHz, cascaded MIT axi_adapter):
 *     - 2-beat 64-bit INCR Burst downsized to 4-beat 32-bit burst, readback byte-exact check!
 */
module m1_sanity_tb;

  logic s_clk = 1'b0, m_clk = 1'b0;
  logic s_rst = 1'b1, m_rst = 1'b1;
  always #5.0   s_clk = ~s_clk;   // 100 MHz
  always #6.849 m_clk = ~m_clk;   // ~73 MHz (non-integer async ratio)

  int errors = 0;

  // ------------------------------------------------------------------
  // Test 1: axi_cdc (32-bit) Burst + Multi-ID Out-of-Order Read
  // ------------------------------------------------------------------
  logic [3:0]  c_s_awid=0, c_s_arid=0;
  logic [15:0] c_s_awaddr=0, c_s_araddr=0;
  logic [7:0]  c_s_awlen=0, c_s_arlen=0;
  logic [2:0]  c_s_awsize=3'd2, c_s_arsize=3'd2;
  logic [1:0]  c_s_awburst=2'b01, c_s_arburst=2'b01;
  logic        c_s_awvalid=0, c_s_wvalid=0, c_s_wlast=0, c_s_bready=1, c_s_arvalid=0, c_s_rready=1;
  wire         c_s_awready, c_s_wready, c_s_bvalid, c_s_arready, c_s_rvalid, c_s_rlast;
  logic [31:0] c_s_wdata=0;
  logic [3:0]  c_s_wstrb=4'hF;
  wire  [3:0]  c_s_bid, c_s_rid;
  wire  [1:0]  c_s_bresp, c_s_rresp;
  wire  [31:0] c_s_rdata;

  wire  [3:0]  c_m_awid, c_m_arid;
  wire  [15:0] c_m_awaddr, c_m_araddr;
  wire  [7:0]  c_m_awlen, c_m_arlen;
  wire  [2:0]  c_m_awsize, c_m_arsize;
  wire  [1:0]  c_m_awburst, c_m_arburst;
  wire         c_m_awvalid, c_m_wvalid, c_m_wlast, c_m_bready, c_m_arvalid, c_m_rready;
  logic        c_m_awready=1, c_m_wready=1, c_m_bvalid=0, c_m_arready=1, c_m_rvalid=0, c_m_rlast=0;
  wire  [31:0] c_m_wdata;
  wire  [3:0]  c_m_wstrb;
  logic [3:0]  c_m_bid=0, c_m_rid=0;
  logic [1:0]  c_m_bresp=0, c_m_rresp=0;
  logic [31:0] c_m_rdata=0;

  axi_cdc #(.ADDR_WIDTH(16), .DATA_WIDTH(32), .ID_WIDTH(4)) u_cdc_dut (
    .s_clk(s_clk), .s_rst(s_rst),
    .s_axi_awid(c_s_awid), .s_axi_awaddr(c_s_awaddr), .s_axi_awlen(c_s_awlen),
    .s_axi_awsize(c_s_awsize), .s_axi_awburst(c_s_awburst), .s_axi_awlock(1'b0),
    .s_axi_awcache(4'd0), .s_axi_awprot(3'd0), .s_axi_awqos(4'd0), .s_axi_awregion(4'd0),
    .s_axi_awvalid(c_s_awvalid), .s_axi_awready(c_s_awready),
    .s_axi_wdata(c_s_wdata), .s_axi_wstrb(c_s_wstrb), .s_axi_wlast(c_s_wlast),
    .s_axi_wvalid(c_s_wvalid), .s_axi_wready(c_s_wready),
    .s_axi_bid(c_s_bid), .s_axi_bresp(c_s_bresp), .s_axi_bvalid(c_s_bvalid), .s_axi_bready(c_s_bready),
    .s_axi_arid(c_s_arid), .s_axi_araddr(c_s_araddr), .s_axi_arlen(c_s_arlen),
    .s_axi_arsize(c_s_arsize), .s_axi_arburst(c_s_arburst), .s_axi_arlock(1'b0),
    .s_axi_arcache(4'd0), .s_axi_arprot(3'd0), .s_axi_arqos(4'd0), .s_axi_arregion(4'd0),
    .s_axi_arvalid(c_s_arvalid), .s_axi_arready(c_s_arready),
    .s_axi_rid(c_s_rid), .s_axi_rdata(c_s_rdata), .s_axi_rresp(c_s_rresp),
    .s_axi_rlast(c_s_rlast), .s_axi_rvalid(c_s_rvalid), .s_axi_rready(c_s_rready),
    .m_clk(m_clk), .m_rst(m_rst),
    .m_axi_awid(c_m_awid), .m_axi_awaddr(c_m_awaddr), .m_axi_awlen(c_m_awlen),
    .m_axi_awsize(c_m_awsize), .m_axi_awburst(c_m_awburst), .m_axi_awlock(),
    .m_axi_awcache(), .m_axi_awprot(), .m_axi_awqos(), .m_axi_awregion(),
    .m_axi_awvalid(c_m_awvalid), .m_axi_awready(c_m_awready),
    .m_axi_wdata(c_m_wdata), .m_axi_wstrb(c_m_wstrb), .m_axi_wlast(c_m_wlast),
    .m_axi_wvalid(c_m_wvalid), .m_axi_wready(c_m_wready),
    .m_axi_bid(c_m_bid), .m_axi_bresp(c_m_bresp), .m_axi_bvalid(c_m_bvalid), .m_axi_bready(c_m_bready),
    .m_axi_arid(c_m_arid), .m_axi_araddr(c_m_araddr), .m_axi_arlen(c_m_arlen),
    .m_axi_arsize(c_m_arsize), .m_axi_arburst(c_m_arburst), .m_axi_arlock(),
    .m_axi_arcache(), .m_axi_arprot(), .m_axi_arqos(), .m_axi_arregion(),
    .m_axi_arvalid(c_m_arvalid), .m_axi_arready(c_m_arready),
    .m_axi_rid(c_m_rid), .m_axi_rdata(c_m_rdata), .m_axi_rresp(c_m_rresp),
    .m_axi_rlast(c_m_rlast), .m_axi_rvalid(c_m_rvalid), .m_axi_rready(c_m_rready)
  );

  // Simple OOO-capable slave for axi_cdc test
  logic [7:0] c_mem [0:4095];
  typedef struct { logic [3:0] id; logic [15:0] addr; logic [7:0] len; } req_t;
  req_t c_ar_q[$];
  logic [3:0]  c_aw_id_q[$];
  logic [15:0] c_aw_a_q[$];
  int c_wr_beat = 0;

  always @(posedge m_clk) begin
    if (m_rst) begin
      c_ar_q.delete(); c_aw_id_q.delete(); c_aw_a_q.delete();
      c_m_bvalid <= 0; c_m_rvalid <= 0; c_wr_beat = 0;
    end else begin
      if (c_m_bvalid && c_m_bready) c_m_bvalid <= 0;
      if (c_m_awvalid && c_m_awready) begin
        c_aw_id_q.push_back(c_m_awid);
        c_aw_a_q.push_back(c_m_awaddr);
      end
      if (c_m_wvalid && c_m_wready && c_aw_a_q.size() > 0) begin
        int a = int'(c_aw_a_q[0]) + c_wr_beat * 4;
        for (int b = 0; b < 4; b++) if (c_m_wstrb[b]) c_mem[a + b] = c_m_wdata[b*8 +: 8];
        if (c_m_wlast) begin
          c_m_bid    <= c_aw_id_q.pop_front();
          void'(c_aw_a_q.pop_front());
          c_m_bresp  <= 2'b00;
          c_m_bvalid <= 1'b1;
          c_wr_beat  = 0;
        end else begin
          c_wr_beat++;
        end
      end
      if (c_m_arvalid && c_m_arready) begin
        req_t r; r.id = c_m_arid; r.addr = c_m_araddr; r.len = c_m_arlen;
        c_ar_q.push_back(r);
      end
    end
  end

  // OOO read responder: wait until 2 read requests arrive, return the SECOND (ID 2) first!
  initial begin
    wait (!m_rst);
    wait (c_ar_q.size() == 2);
    for (int qi = 1; qi >= 0; qi--) begin
      req_t r = c_ar_q[qi];
      for (int bt = 0; bt <= r.len; bt++) begin
        int a = int'(r.addr) + bt * 4;
        logic [31:0] d = {c_mem[a+3], c_mem[a+2], c_mem[a+1], c_mem[a]};
        @(negedge m_clk);
        c_m_rid <= r.id; c_m_rdata <= d; c_m_rresp <= 2'b00;
        c_m_rlast <= (bt == r.len); c_m_rvalid <= 1'b1;
        do @(posedge m_clk); while (!c_m_rready);
      end
      @(negedge m_clk); c_m_rvalid <= 0; c_m_rlast <= 0;
    end
  end

  // ------------------------------------------------------------------
  // Test 2: axi_cdc_bridge_top (64-bit -> 32-bit width-downsize burst)
  // ------------------------------------------------------------------
  logic [3:0]  b_s_awid=0, b_s_arid=0;
  logic [15:0] b_s_awaddr=0, b_s_araddr=0;
  logic [7:0]  b_s_awlen=0, b_s_arlen=0;
  logic        b_s_awvalid=0, b_s_wvalid=0, b_s_wlast=0, b_s_bready=1, b_s_arvalid=0, b_s_rready=1;
  wire         b_s_awready, b_s_wready, b_s_bvalid, b_s_arready, b_s_rvalid, b_s_rlast;
  logic [63:0] b_s_wdata=0;
  wire  [63:0] b_s_rdata;
  wire  [3:0]  b_s_bid, b_s_rid;
  wire  [1:0]  b_s_bresp, b_s_rresp;

  wire  [3:0]  b_m_awid, b_m_arid;
  wire  [15:0] b_m_awaddr, b_m_araddr;
  wire  [7:0]  b_m_awlen, b_m_arlen;
  wire  [2:0]  b_m_awsize, b_m_arsize;
  wire  [1:0]  b_m_awburst, b_m_arburst;
  wire         b_m_awvalid, b_m_wvalid, b_m_wlast, b_m_bready, b_m_arvalid, b_m_rready;
  logic        b_m_awready=1, b_m_wready=1, b_m_bvalid=0, b_m_arready=1, b_m_rvalid=0, b_m_rlast=0;
  wire  [31:0] b_m_wdata;
  wire  [3:0]  b_m_wstrb;
  logic [3:0]  b_m_bid=0, b_m_rid=0;
  logic [1:0]  b_m_bresp=0, b_m_rresp=0;
  logic [31:0] b_m_rdata=0;

  axi_cdc_bridge_top #(.ADDR_WIDTH(16), .S_DATA_WIDTH(64), .M_DATA_WIDTH(32), .ID_WIDTH(4)) u_br_dut (
    .s_clk(s_clk), .s_rst(s_rst),
    .s_axi_awid(b_s_awid), .s_axi_awaddr(b_s_awaddr), .s_axi_awlen(b_s_awlen),
    .s_axi_awsize(3'd3), .s_axi_awburst(2'b01), .s_axi_awlock(1'b0),
    .s_axi_awcache(4'd0), .s_axi_awprot(3'd0), .s_axi_awqos(4'd0), .s_axi_awregion(4'd0),
    .s_axi_awvalid(b_s_awvalid), .s_axi_awready(b_s_awready),
    .s_axi_wdata(b_s_wdata), .s_axi_wstrb(8'hFF), .s_axi_wlast(b_s_wlast),
    .s_axi_wvalid(b_s_wvalid), .s_axi_wready(b_s_wready),
    .s_axi_bid(b_s_bid), .s_axi_bresp(b_s_bresp), .s_axi_bvalid(b_s_bvalid), .s_axi_bready(b_s_bready),
    .s_axi_arid(b_s_arid), .s_axi_araddr(b_s_araddr), .s_axi_arlen(b_s_arlen),
    .s_axi_arsize(3'd3), .s_axi_arburst(2'b01), .s_axi_arlock(1'b0),
    .s_axi_arcache(4'd0), .s_axi_arprot(3'd0), .s_axi_arqos(4'd0), .s_axi_arregion(4'd0),
    .s_axi_arvalid(b_s_arvalid), .s_axi_arready(b_s_arready),
    .s_axi_rid(b_s_rid), .s_axi_rdata(b_s_rdata), .s_axi_rresp(b_s_rresp),
    .s_axi_rlast(b_s_rlast), .s_axi_rvalid(b_s_rvalid), .s_axi_rready(b_s_rready),
    .m_clk(m_clk), .m_rst(m_rst),
    .m_axi_awid(b_m_awid), .m_axi_awaddr(b_m_awaddr), .m_axi_awlen(b_m_awlen),
    .m_axi_awsize(b_m_awsize), .m_axi_awburst(b_m_awburst), .m_axi_awlock(),
    .m_axi_awcache(), .m_axi_awprot(), .m_axi_awqos(), .m_axi_awregion(),
    .m_axi_awvalid(b_m_awvalid), .m_axi_awready(b_m_awready),
    .m_axi_wdata(b_m_wdata), .m_axi_wstrb(b_m_wstrb), .m_axi_wlast(b_m_wlast),
    .m_axi_wvalid(b_m_wvalid), .m_axi_wready(b_m_wready),
    .m_axi_bid(b_m_bid), .m_axi_bresp(b_m_bresp), .m_axi_bvalid(b_m_bvalid), .m_axi_bready(b_m_bready),
    .m_axi_arid(b_m_arid), .m_axi_araddr(b_m_araddr), .m_axi_arlen(b_m_arlen),
    .m_axi_arsize(b_m_arsize), .m_axi_arburst(b_m_arburst), .m_axi_arlock(),
    .m_axi_arcache(), .m_axi_arprot(), .m_axi_arqos(), .m_axi_arregion(),
    .m_axi_arvalid(b_m_arvalid), .m_axi_arready(b_m_arready),
    .m_axi_rid(b_m_rid), .m_axi_rdata(b_m_rdata), .m_axi_rresp(b_m_rresp),
    .m_axi_rlast(b_m_rlast), .m_axi_rvalid(b_m_rvalid), .m_axi_rready(b_m_rready)
  );

  logic [7:0] b_mem [0:4095];
  logic [3:0] b_aw_id; logic [15:0] b_aw_a; bit b_aw_act = 0; int b_wb = 0;
  logic [3:0] b_ar_id; logic [15:0] b_ar_a; logic [7:0] b_ar_l; bit b_ar_act = 0; int b_rb = 0;
  int b_narrow_wr_beats = 0, b_narrow_rd_beats = 0;

  always @(posedge m_clk) begin
    if (m_rst) begin
      b_aw_act = 0; b_ar_act = 0; b_m_bvalid <= 0; b_m_rvalid <= 0; b_wb = 0; b_rb = 0;
    end else begin
      if (b_m_bvalid && b_m_bready) b_m_bvalid <= 0;
      if (b_m_awvalid && b_m_awready) begin b_aw_id = b_m_awid; b_aw_a = b_m_awaddr; b_aw_act = 1; b_wb = 0; end
      if (b_m_wvalid && b_m_wready && b_aw_act) begin
        int a = int'(b_aw_a) + b_wb * 4;
        for (int b = 0; b < 4; b++) if (b_m_wstrb[b]) b_mem[a + b] = b_m_wdata[b*8 +: 8];
        b_narrow_wr_beats++;
        if (b_m_wlast) begin
          b_m_bid <= b_aw_id; b_m_bresp <= 2'b00; b_m_bvalid <= 1'b1; b_aw_act = 0;
        end else b_wb++;
      end
      if (b_m_arvalid && b_m_arready && !b_ar_act) begin
        b_ar_id = b_m_arid; b_ar_a = b_m_araddr; b_ar_l = b_m_arlen; b_ar_act = 1; b_rb = 0;
        b_m_rid <= b_ar_id;
        b_m_rdata <= {b_mem[b_ar_a+3], b_mem[b_ar_a+2], b_mem[b_ar_a+1], b_mem[b_ar_a]};
        b_m_rresp <= 2'b00; b_m_rlast <= (b_ar_l == 0); b_m_rvalid <= 1'b1;
      end else if (b_m_rvalid && b_m_rready) begin
        b_narrow_rd_beats++;
        if (b_rb == b_ar_l) begin b_m_rvalid <= 0; b_m_rlast <= 0; b_ar_act = 0; end
        else begin
          int a; b_rb++; a = int'(b_ar_a) + b_rb * 4;
          b_m_rdata <= {b_mem[a+3], b_mem[a+2], b_mem[a+1], b_mem[a]};
          b_m_rlast <= (b_rb == b_ar_l);
        end
      end
    end
  end

  // Main stimulus & checkers
  initial begin
    int got_id[$];
    logic [31:0] exp_d [0:7];
    logic [63:0] exp_b [0:1];
    foreach (c_mem[i]) c_mem[i] = 8'h00;
    foreach (b_mem[i]) b_mem[i] = 8'h00;
    exp_d[0] = 32'h1122_3300; exp_d[1] = 32'h1122_3301; exp_d[2] = 32'h1122_3302; exp_d[3] = 32'h1122_3303;
    exp_d[4] = 32'hAABB_CC10; exp_d[5] = 32'hAABB_CC11; exp_d[6] = 32'hAABB_CC12; exp_d[7] = 32'hAABB_CC13;
    exp_b[0] = 64'h8877_6655_4433_2211; exp_b[1] = 64'hFFEEDDCC_BBAA9988;

    #80; @(negedge s_clk); s_rst = 0; @(negedge m_clk); m_rst = 0; #30;

    // --- Test 1a: Two 4-beat INCR bursts (ID 1 @ 0x0100, ID 2 @ 0x0200) ---
    for (int t = 0; t < 2; t++) begin
      @(negedge s_clk);
      c_s_awid = t + 1; c_s_awaddr = (t == 0) ? 16'h0100 : 16'h0200; c_s_awlen = 8'd3; c_s_awvalid = 1'b1;
      do @(posedge s_clk); while (!c_s_awready);
      @(negedge s_clk); c_s_awvalid = 0;
      for (int bt = 0; bt < 4; bt++) begin
        c_s_wdata = exp_d[t*4 + bt]; c_s_wstrb = 4'hF; c_s_wlast = (bt == 3); c_s_wvalid = 1'b1;
        do @(posedge s_clk); while (!c_s_wready);
        @(negedge s_clk);
      end
      c_s_wvalid = 0; c_s_wlast = 0;
      do @(posedge s_clk); while (!c_s_bvalid);
      if (c_s_bid !== (t + 1) || c_s_bresp !== 2'b00) begin errors++; $display("[ERR] T1 B resp mismatch"); end
    end

    // --- Test 1b: Issue BOTH reads back-to-back (ID 1 then ID 2); expect OOO return (ID 2 first!) ---
    for (int t = 0; t < 2; t++) begin
      @(negedge s_clk);
      c_s_arid = t + 1; c_s_araddr = (t == 0) ? 16'h0100 : 16'h0200; c_s_arlen = 8'd3; c_s_arvalid = 1'b1;
      do @(posedge s_clk); while (!c_s_arready);
      @(negedge s_clk); c_s_arvalid = 0;
    end
    for (int burst_i = 0; burst_i < 2; burst_i++) begin
      int exp_id = (burst_i == 0) ? 2 : 1; // OOO: ID 2 returns first!
      int base   = (exp_id == 1) ? 0 : 4;
      for (int bt = 0; bt < 4; bt++) begin
        do @(posedge s_clk); while (!c_s_rvalid);
        if (c_s_rid !== exp_id[3:0] || c_s_rdata !== exp_d[base + bt] || c_s_rlast !== (bt == 3)) begin
          errors++;
          $display("[ERR] T1 OOO R mismatch burst=%0d bt=%0d rid=%0d (exp %0d) data=0x%08h (exp 0x%08h)",
                   burst_i, bt, c_s_rid, exp_id, c_s_rdata, exp_d[base + bt]);
        end
      end
      got_id.push_back(exp_id);
    end
    $display("[M1_CHECK] axi_cdc 4-beat INCR Burst + Multi-ID OOO (returned order %0d -> %0d) errors=%0d",
             got_id[0], got_id[1], errors);

    // --- Test 2: axi_cdc_bridge_top (64 -> 32 downsize 2-beat -> 4-beat burst) ---
    @(negedge s_clk);
    b_s_awid = 4'h5; b_s_awaddr = 16'h0300; b_s_awlen = 8'd1; b_s_awvalid = 1'b1;
    do @(posedge s_clk); while (!b_s_awready);
    @(negedge s_clk); b_s_awvalid = 0;
    for (int bt = 0; bt < 2; bt++) begin
      b_s_wdata = exp_b[bt]; b_s_wlast = (bt == 1); b_s_wvalid = 1'b1;
      do @(posedge s_clk); while (!b_s_wready);
      @(negedge s_clk);
    end
    b_s_wvalid = 0; b_s_wlast = 0;
    do @(posedge s_clk); while (!b_s_bvalid);
    if (b_s_bid !== 4'h5 || b_s_bresp !== 2'b00) begin errors++; $display("[ERR] T2 B mismatch bid=%0h", b_s_bid); end

    @(negedge s_clk);
    b_s_arid = 4'h7; b_s_araddr = 16'h0300; b_s_arlen = 8'd1; b_s_arvalid = 1'b1;
    do @(posedge s_clk); while (!b_s_arready);
    @(negedge s_clk); b_s_arvalid = 0;
    for (int bt = 0; bt < 2; bt++) begin
      do @(posedge s_clk); while (!b_s_rvalid);
      if (b_s_rid !== 4'h7 || b_s_rdata !== exp_b[bt] || b_s_rlast !== (bt == 1)) begin
        errors++;
        $display("[ERR] T2 R mismatch bt=%0d rid=%0h data=0x%016h exp=0x%016h", bt, b_s_rid, b_s_rdata, exp_b[bt]);
      end
    end
    $display("[M1_CHECK] axi_cdc_bridge_top 64->32 burst (narrow wr=%0d rd=%0d beats) errors=%0d",
             b_narrow_wr_beats, b_narrow_rd_beats, errors);

    if (errors == 0 && b_narrow_wr_beats == 4 && b_narrow_rd_beats == 4)
      $display("[M1_PASS] Milestone 1 async Gray-code axi_cdc + MIT axi_adapter sanity PASSED!");
    else begin
      $display("[M1_FAIL] errors=%0d wr_beats=%0d rd_beats=%0d", errors, b_narrow_wr_beats, b_narrow_rd_beats);
      $fatal(1, "M1 sanity failed");
    end
    $finish;
  end

  initial #20000 $fatal(1, "M1 sanity timeout");
endmodule
