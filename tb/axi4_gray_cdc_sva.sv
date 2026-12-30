`timescale 1ns/1ps
// Gray-code Asynchronous FIFO CDC Assertions (10 checkpoints across all 5 channels).
// Instantiated inside top.sv watching internal pointers & flags of u_cdc.u_*_fifo.
module axi4_gray_cdc_sva #(
  parameter int AW_PTR_W = 5,
  parameter int W_PTR_W  = 6,
  parameter int B_PTR_W  = 5,
  parameter int AR_PTR_W = 5,
  parameter int R_PTR_W  = 6
) (
  input logic                s_clk,
  input logic                s_rst,
  input logic                m_clk,
  input logic                m_rst,
  // AW FIFO (s_clk -> m_clk)
  input logic [AW_PTR_W-1:0] aw_wr_bin, aw_wr_gray, aw_rd_gray, aw_wr_g_s2, aw_rd_g_s2,
  input logic                aw_full, aw_empty, aw_push, aw_pop, aw_s_ready, aw_m_valid, aw_m_ready,
  // W FIFO (s_clk -> m_clk)
  input logic [W_PTR_W-1:0]  w_wr_bin, w_wr_gray, w_rd_gray, w_wr_g_s2, w_rd_g_s2,
  input logic                w_full, w_empty, w_push, w_pop, w_s_ready, w_m_valid, w_m_ready,
  // B FIFO (m_clk -> s_clk)
  input logic [B_PTR_W-1:0]  b_wr_bin, b_wr_gray, b_rd_gray, b_wr_g_s2, b_rd_g_s2,
  input logic                b_full, b_empty, b_push, b_pop, b_s_ready, b_m_valid, b_m_ready,
  // AR FIFO (s_clk -> m_clk)
  input logic [AR_PTR_W-1:0] ar_wr_bin, ar_wr_gray, ar_rd_gray, ar_wr_g_s2, ar_rd_g_s2,
  input logic                ar_full, ar_empty, ar_push, ar_pop, ar_s_ready, ar_m_valid, ar_m_ready,
  // R FIFO (m_clk -> s_clk)
  input logic [R_PTR_W-1:0]  r_wr_bin, r_wr_gray, r_rd_gray, r_wr_g_s2, r_rd_g_s2,
  input logic                r_full, r_empty, r_push, r_pop, r_s_ready, r_m_valid, r_m_ready
);

  int unsigned h1=0,h2=0,h3=0,h4=0,h5s=0,h5m=0,h6s=0,h6m=0,h7s=0,h7m=0,h8s=0,h8m=0,h9s=0,h9m=0,h10m=0,h10s=0;
  int unsigned f1=0,f2=0,f3=0,f4=0,f5s=0,f5m=0,f6s=0,f6m=0,f7s=0,f7m=0,f8s=0,f8m=0,f9s=0,f9m=0,f10aw=0,f10w=0,f10ar=0,f10b=0,f10r=0;
  logic [AW_PTR_W-1:0] p_aw_wg=0, p_aw_rg=0;
  logic [W_PTR_W-1:0]  p_w_wg=0,  p_w_rg=0;
  logic [B_PTR_W-1:0]  p_b_wg=0,  p_b_rg=0;
  logic [AR_PTR_W-1:0] p_ar_wg=0, p_ar_rg=0;
  logic [R_PTR_W-1:0]  p_r_wg=0,  p_r_rg=0;
  logic armed_s = 1'b0, armed_m = 1'b0;

  function automatic int popcnt6(input logic [5:0] v);
    int c = 0;
    for (int i = 0; i < 6; i++) if (v[i]) c++;
    return c;
  endfunction

  function automatic logic [5:0] b2g6(input logic [5:0] b);
    return (b >> 1) ^ b;
  endfunction

  always @(posedge s_clk) begin
    if (s_rst) begin
      armed_s <= 1'b0;
      p_aw_wg <= 0; p_w_wg <= 0; p_ar_wg <= 0; p_b_rg <= 0; p_r_rg <= 0;
    end else begin
      armed_s <= 1'b1;
      if (armed_s) begin
        if (aw_wr_gray !== p_aw_wg || w_wr_gray !== p_w_wg || ar_wr_gray !== p_ar_wg) begin
          h1++;
          if (popcnt6(6'(aw_wr_gray ^ p_aw_wg)) > 1 || popcnt6(6'(w_wr_gray ^ p_w_wg)) > 1 || popcnt6(6'(ar_wr_gray ^ p_ar_wg)) > 1) begin
            f1++; $error("AXI4_SVA_FAIL GRAY_01 Multi-bit transition on s_clk wr_gray");
          end
        end
        if (b_rd_gray !== p_b_rg || r_rd_gray !== p_r_rg) begin
          h4++;
          if (popcnt6(6'(b_rd_gray ^ p_b_rg)) > 1 || popcnt6(6'(r_rd_gray ^ p_r_rg)) > 1) begin
            f4++; $error("AXI4_SVA_FAIL GRAY_04 Multi-bit transition on s_clk rd_gray");
          end
        end
        h7s++;
        if ($isunknown({aw_rd_g_s2, w_rd_g_s2, ar_rd_g_s2, b_wr_g_s2, r_wr_g_s2})) begin
          f7s++; $error("AXI4_SVA_FAIL GRAY_07 X/Z on s_clk synchronized Gray pointer");
        end
        h8s++;
        if (aw_wr_gray !== AW_PTR_W'(b2g6(6'(aw_wr_bin))) || w_wr_gray !== W_PTR_W'(b2g6(6'(w_wr_bin))) || ar_wr_gray !== AR_PTR_W'(b2g6(6'(ar_wr_bin)))) begin
          f8s++; $error("AXI4_SVA_FAIL GRAY_08 s_clk wr_gray != bin2gray(wr_bin)");
        end
        if (aw_full || w_full || ar_full) begin
          h9s++;
          if ((aw_full && aw_s_ready) || (w_full && w_s_ready) || (ar_full && ar_s_ready)) begin
            f9s++; $error("AXI4_SVA_FAIL GRAY_09 s_ready high while FIFO full");
          end
        end
        h5s++;
        if ((aw_full && aw_push) || (w_full && w_push) || (ar_full && ar_push)) begin
          f5s++; $error("AXI4_SVA_FAIL GRAY_05 s_clk FIFO overflow (push while full)");
        end
        h6s++;
        if ((b_empty && b_pop) || (r_empty && r_pop)) begin
          f6s++; $error("AXI4_SVA_FAIL GRAY_06 s_clk FIFO underflow (pop while empty)");
        end
      end
      p_aw_wg <= aw_wr_gray; p_w_wg <= w_wr_gray; p_ar_wg <= ar_wr_gray;
      p_b_rg  <= b_rd_gray;  p_r_rg <= r_rd_gray;
    end
  end

  always @(posedge m_clk) begin
    if (m_rst) begin
      armed_m <= 1'b0;
      p_aw_rg <= 0; p_w_rg <= 0; p_ar_rg <= 0; p_b_wg <= 0; p_r_wg <= 0;
    end else begin
      armed_m <= 1'b1;
      if (armed_m) begin
        if (aw_rd_gray !== p_aw_rg || w_rd_gray !== p_w_rg || ar_rd_gray !== p_ar_rg) begin
          h2++;
          if (popcnt6(6'(aw_rd_gray ^ p_aw_rg)) > 1 || popcnt6(6'(w_rd_gray ^ p_w_rg)) > 1 || popcnt6(6'(ar_rd_gray ^ p_ar_rg)) > 1) begin
            f2++; $error("AXI4_SVA_FAIL GRAY_02 Multi-bit transition on m_clk rd_gray");
          end
        end
        if (b_wr_gray !== p_b_wg || r_wr_gray !== p_r_wg) begin
          h3++;
          if (popcnt6(6'(b_wr_gray ^ p_b_wg)) > 1 || popcnt6(6'(r_wr_gray ^ p_r_wg)) > 1) begin
            f3++; $error("AXI4_SVA_FAIL GRAY_03 Multi-bit transition on m_clk wr_gray");
          end
        end
        h7m++;
        if ($isunknown({aw_wr_g_s2, w_wr_g_s2, ar_wr_g_s2, b_rd_g_s2, r_rd_g_s2})) begin
          f7m++; $error("AXI4_SVA_FAIL GRAY_07 X/Z on m_clk synchronized Gray pointer");
        end
        h8m++;
        if (b_wr_gray !== B_PTR_W'(b2g6(6'(b_wr_bin))) || r_wr_gray !== R_PTR_W'(b2g6(6'(r_wr_bin)))) begin
          f8m++; $error("AXI4_SVA_FAIL GRAY_08 m_clk wr_gray != bin2gray(wr_bin)");
        end
        if (b_full || r_full) begin
          h9m++;
          if ((b_full && b_s_ready) || (r_full && r_s_ready)) begin
            f9m++; $error("AXI4_SVA_FAIL GRAY_09 m_clk s_ready high while FIFO full");
          end
        end
        h5m++;
        if ((b_full && b_push) || (r_full && r_push)) begin
          f5m++; $error("AXI4_SVA_FAIL GRAY_05 m_clk FIFO overflow (push while full)");
        end
        h6m++;
        if ((aw_empty && aw_pop) || (w_empty && w_pop) || (ar_empty && ar_pop)) begin
          f6m++; $error("AXI4_SVA_FAIL GRAY_06 m_clk FIFO underflow (pop while empty)");
        end
      end
      p_aw_rg <= aw_rd_gray; p_w_rg <= w_rd_gray; p_ar_rg <= ar_rd_gray;
      p_b_wg  <= b_wr_gray;  p_r_wg <= r_wr_gray;
    end
  end

  always @(posedge m_clk) if (!m_rst && ((aw_m_valid && !aw_m_ready) || (w_m_valid && !w_m_ready) || (ar_m_valid && !ar_m_ready))) h10m++;
  always @(posedge s_clk) if (!s_rst && ((b_m_valid && !b_m_ready) || (r_m_valid && !r_m_ready))) h10s++;

  a_g10_aw: assert property (@(posedge m_clk) disable iff (m_rst) (aw_m_valid && !aw_m_ready) |=> aw_m_valid)
    else begin f10aw++; $error("AXI4_SVA_FAIL GRAY_10 AW FIFO m_valid dropped"); end
  a_g10_w:  assert property (@(posedge m_clk) disable iff (m_rst) (w_m_valid && !w_m_ready) |=> w_m_valid)
    else begin f10w++; $error("AXI4_SVA_FAIL GRAY_10 W FIFO m_valid dropped"); end
  a_g10_ar: assert property (@(posedge m_clk) disable iff (m_rst) (ar_m_valid && !ar_m_ready) |=> ar_m_valid)
    else begin f10ar++; $error("AXI4_SVA_FAIL GRAY_10 AR FIFO m_valid dropped"); end
  a_g10_b:  assert property (@(posedge s_clk) disable iff (s_rst) (b_m_valid && !b_m_ready) |=> b_m_valid)
    else begin f10b++; $error("AXI4_SVA_FAIL GRAY_10 B FIFO m_valid dropped"); end
  a_g10_r:  assert property (@(posedge s_clk) disable iff (s_rst) (r_m_valid && !r_m_ready) |=> r_m_valid)
    else begin f10r++; $error("AXI4_SVA_FAIL GRAY_10 R FIFO m_valid dropped"); end

  final begin
    int unsigned hh[1:10];
    int unsigned ff[1:10];
    int unsigned trig = 0;
    int unsigned tf = 0;
    hh[1]=h1; hh[2]=h2; hh[3]=h3; hh[4]=h4; hh[5]=h5s+h5m; hh[6]=h6s+h6m; hh[7]=h7s+h7m; hh[8]=h8s+h8m; hh[9]=h9s+h9m; hh[10]=h10m+h10s;
    ff[1]=f1; ff[2]=f2; ff[3]=f3; ff[4]=f4; ff[5]=f5s+f5m; ff[6]=f6s+f6m; ff[7]=f7s+f7m; ff[8]=f8s+f8m; ff[9]=f9s+f9m; ff[10]=f10aw+f10w+f10ar+f10b+f10r;
    for (int i = 1; i <= 10; i++) begin
      if (hh[i] > 0) trig++;
      tf += ff[i];
      $display("[SVA_ITEM] id=GRAY_%02d hits=%0d fails=%0d", i, hh[i], ff[i]);
    end
    $display("[SVA_SUMMARY] group=gray_cdc total=10 triggered=%0d fails=%0d", trig, tf);
  end
endmodule
