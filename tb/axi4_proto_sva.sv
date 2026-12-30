`timescale 1ns/1ps
// Parameterized AXI4 Full 5-channel protocol SVA (14 checkpoints per side).
// Instantiated on both s_clk side (TAG="S") and m_clk side (TAG="M") => 28 checkpoints total.
module axi4_proto_sva #(
  parameter int    ADDR_WIDTH = 16,
  parameter int    DATA_WIDTH = 32,
  parameter int    STRB_WIDTH = (DATA_WIDTH/8),
  parameter int    ID_WIDTH   = 4,
  parameter string TAG        = "S"
) (
  input logic                  clk,
  input logic                  rst,
  input logic [ID_WIDTH-1:0]   awid,
  input logic [ADDR_WIDTH-1:0] awaddr,
  input logic [7:0]            awlen,
  input logic [2:0]            awsize,
  input logic [1:0]            awburst,
  input logic                  awvalid,
  input logic                  awready,
  input logic [DATA_WIDTH-1:0] wdata,
  input logic [STRB_WIDTH-1:0] wstrb,
  input logic                  wlast,
  input logic                  wvalid,
  input logic                  wready,
  input logic [ID_WIDTH-1:0]   bid,
  input logic [1:0]            bresp,
  input logic                  bvalid,
  input logic                  bready,
  input logic [ID_WIDTH-1:0]   arid,
  input logic [ADDR_WIDTH-1:0] araddr,
  input logic [7:0]            arlen,
  input logic [2:0]            arsize,
  input logic [1:0]            arburst,
  input logic                  arvalid,
  input logic                  arready,
  input logic [ID_WIDTH-1:0]   rid,
  input logic [DATA_WIDTH-1:0] rdata,
  input logic [1:0]            rresp,
  input logic                  rlast,
  input logic                  rvalid,
  input logic                  rready
);

  logic past_rst = 1'b0;
  int unsigned h[1:14];
  int unsigned f01=0,f02=0,f03=0,f04=0,f05=0,f06=0,f07=0,f08=0,f09=0,f10=0,f11=0,f12b=0,f12r=0,f13w=0,f13r=0,f14w=0,f14r=0;
  initial begin
    for (int i = 1; i <= 14; i++) h[i] = 0;
  end

  // Track INCR 4KB boundary & WLAST/RLAST beat count
  int unsigned aw_len_q[$];
  int unsigned w_beat_cnt = 0;
  int unsigned ar_len_by_id[0:(1<<ID_WIDTH)-1][$];
  int unsigned r_cnt_by_id[0:(1<<ID_WIDTH)-1];
  logic        wlast_err_pulse = 1'b0;
  logic        rlast_err_pulse = 1'b0;

  always @(posedge clk) begin
    past_rst <= rst;
    wlast_err_pulse <= 1'b0;
    rlast_err_pulse <= 1'b0;
    if (rst) begin
      if (past_rst) h[11]++;
      aw_len_q.delete();
      w_beat_cnt = 0;
      for (int id = 0; id < (1<<ID_WIDTH); id++) begin
        ar_len_by_id[id].delete();
        r_cnt_by_id[id] = 0;
      end
    end else begin
      if (awvalid && !awready) begin h[1]++; h[2]++; end
      if (wvalid  && !wready)  begin h[3]++; h[4]++; end
      if (bvalid  && !bready)  begin h[5]++; h[6]++; end
      if (arvalid && !arready) begin h[7]++; h[8]++; end
      if (rvalid  && !rready)  begin h[9]++; h[10]++; end
      if (bvalid  || rvalid)   begin h[12]++; end

      if (awvalid && awready) begin
        h[13]++;
        aw_len_q.push_back(awlen);
      end
      if (arvalid && arready) begin
        h[13]++;
        ar_len_by_id[ar_id_idx(arid)].push_back(arlen);
      end
      if (wvalid && wready) begin
        if (aw_len_q.size() > 0) begin
          int unsigned exp_l = aw_len_q[0];
          if (wlast && (w_beat_cnt != exp_l)) wlast_err_pulse <= 1'b1;
          if (!wlast && (w_beat_cnt == exp_l)) wlast_err_pulse <= 1'b1;
          if (wlast) begin
            h[14]++;
            void'(aw_len_q.pop_front());
            w_beat_cnt = 0;
          end else begin
            w_beat_cnt++;
          end
        end
      end
      if (rvalid && rready) begin
        int unsigned ri = ar_id_idx(rid);
        if (ar_len_by_id[ri].size() > 0) begin
          int unsigned exp_rl = ar_len_by_id[ri][0];
          if (rlast && (r_cnt_by_id[ri] != exp_rl)) rlast_err_pulse <= 1'b1;
          if (!rlast && (r_cnt_by_id[ri] == exp_rl)) rlast_err_pulse <= 1'b1;
          if (rlast) begin
            h[14]++;
            void'(ar_len_by_id[ri].pop_front());
            r_cnt_by_id[ri] = 0;
          end else begin
            r_cnt_by_id[ri]++;
          end
        end
      end
    end
  end

  function automatic int unsigned ar_id_idx(input logic [ID_WIDTH-1:0] id);
    return ($isunknown(id)) ? 0 : int'(id);
  endfunction

  function automatic bit check_4kb_ok(input logic [ADDR_WIDTH-1:0] addr, input logic [7:0] len,
                                      input logic [2:0] size, input logic [1:0] burst);
    int unsigned start_off, total_bytes;
    if (burst != 2'b01) return 1'b1;
    start_off   = int'(addr) & 12'hFFF;
    total_bytes = (int'(len) + 1) << int'(size);
    return (start_off + total_bytes) <= 4096;
  endfunction

  a_01: assert property (@(posedge clk) disable iff (rst) (awvalid && !awready) |=> awvalid)
    else begin f01++; $error("AXI4_SVA_FAIL %s_SVA_01 AWVALID dropped", TAG); end
  a_02: assert property (@(posedge clk) disable iff (rst) (awvalid && !awready) |=> $stable({awid, awaddr, awlen, awsize, awburst}))
    else begin f02++; $error("AXI4_SVA_FAIL %s_SVA_02 AW payload changed", TAG); end
  a_03: assert property (@(posedge clk) disable iff (rst) (wvalid && !wready) |=> wvalid)
    else begin f03++; $error("AXI4_SVA_FAIL %s_SVA_03 WVALID dropped", TAG); end
  a_04: assert property (@(posedge clk) disable iff (rst) (wvalid && !wready) |=> $stable({wdata, wstrb, wlast}))
    else begin f04++; $error("AXI4_SVA_FAIL %s_SVA_04 W payload changed", TAG); end
  a_05: assert property (@(posedge clk) disable iff (rst) (bvalid && !bready) |=> bvalid)
    else begin f05++; $error("AXI4_SVA_FAIL %s_SVA_05 BVALID dropped", TAG); end
  a_06: assert property (@(posedge clk) disable iff (rst) (bvalid && !bready) |=> $stable({bid, bresp}))
    else begin f06++; $error("AXI4_SVA_FAIL %s_SVA_06 B payload changed", TAG); end
  a_07: assert property (@(posedge clk) disable iff (rst) (arvalid && !arready) |=> arvalid)
    else begin f07++; $error("AXI4_SVA_FAIL %s_SVA_07 ARVALID dropped", TAG); end
  a_08: assert property (@(posedge clk) disable iff (rst) (arvalid && !arready) |=> $stable({arid, araddr, arlen, arsize, arburst}))
    else begin f08++; $error("AXI4_SVA_FAIL %s_SVA_08 AR payload changed", TAG); end
  a_09: assert property (@(posedge clk) disable iff (rst) (rvalid && !rready) |=> rvalid)
    else begin f09++; $error("AXI4_SVA_FAIL %s_SVA_09 RVALID dropped", TAG); end
  a_10: assert property (@(posedge clk) disable iff (rst) (rvalid && !rready) |=> $stable({rid, rdata, rresp, rlast}))
    else begin f10++; $error("AXI4_SVA_FAIL %s_SVA_10 R payload changed", TAG); end
  a_11: assert property (@(posedge clk) (rst && past_rst) |-> (!awvalid && !wvalid && !bvalid && !arvalid && !rvalid))
    else begin f11++; $error("AXI4_SVA_FAIL %s_SVA_11 VALID high during reset", TAG); end
  a_12b: assert property (@(posedge clk) disable iff (rst) bvalid |-> !$isunknown({bid, bresp}))
    else begin f12b++; $error("AXI4_SVA_FAIL %s_SVA_12 B has X/Z", TAG); end
  a_12r: assert property (@(posedge clk) disable iff (rst) rvalid |-> !$isunknown({rid, rdata, rresp, rlast}))
    else begin f12r++; $error("AXI4_SVA_FAIL %s_SVA_12 R has X/Z", TAG); end
  a_13w: assert property (@(posedge clk) disable iff (rst) (awvalid && awready) |-> check_4kb_ok(awaddr, awlen, awsize, awburst))
    else begin f13w++; $error("AXI4_SVA_FAIL %s_SVA_13 AW INCR crosses 4KB boundary addr=0x%0h len=%0d size=%0d", TAG, awaddr, awlen, awsize); end
  a_13r: assert property (@(posedge clk) disable iff (rst) (arvalid && arready) |-> check_4kb_ok(araddr, arlen, arsize, arburst))
    else begin f13r++; $error("AXI4_SVA_FAIL %s_SVA_13 AR INCR crosses 4KB boundary addr=0x%0h len=%0d size=%0d", TAG, araddr, arlen, arsize); end
  a_14w: assert property (@(posedge clk) disable iff (rst) !wlast_err_pulse)
    else begin f14w++; $error("AXI4_SVA_FAIL %s_SVA_14 WLAST beat count mismatch", TAG); end
  a_14r: assert property (@(posedge clk) disable iff (rst) !rlast_err_pulse)
    else begin f14r++; $error("AXI4_SVA_FAIL %s_SVA_14 RLAST beat count mismatch", TAG); end

  final begin
    int unsigned trig = 0, tf = 0;
    int unsigned ff[1:14];
    ff[1]=f01; ff[2]=f02; ff[3]=f03; ff[4]=f04; ff[5]=f05; ff[6]=f06; ff[7]=f07;
    ff[8]=f08; ff[9]=f09; ff[10]=f10; ff[11]=f11; ff[12]=f12b+f12r; ff[13]=f13w+f13r; ff[14]=f14w+f14r;
    for (int i = 1; i <= 14; i++) begin
      if (h[i] > 0) trig++;
      tf += ff[i];
      $display("[SVA_ITEM] id=%s_SVA_%02d hits=%0d fails=%0d", TAG, i, h[i], ff[i]);
    end
    $display("[SVA_SUMMARY] group=proto_%s total=14 triggered=%0d fails=%0d", TAG, trig, tf);
  end
endmodule
