`timescale 1ns/1ps

package axi4_pkg;

  import uvm_pkg::*;
  `include "uvm_macros.svh"

  typedef enum logic       { WRITE, READ } op_e;
  typedef enum logic [1:0] { BURST_FIXED = 2'b00, BURST_INCR = 2'b01, BURST_WRAP = 2'b10 } burst_e;
  typedef enum int         { ERR_NONE = 0, ERR_ADDR_RANGE = 1 } err_mode_e;
  typedef logic [15:0]     addr16_t;

  // Exact AXI4 beat byte address progression (FIXED / INCR / WRAP, handles unaligned first beat)
  function automatic logic [15:0] axi4_beat_addr(
    input logic [15:0] start_addr,
    input logic [2:0]  size,
    input logic [1:0]  burst,
    input logic [7:0]  len,
    input int          beat_idx
  );
    int unsigned nbytes = 1 << int'(size);
    int unsigned aligned_start = int'(start_addr) & ~(nbytes - 1);
    if (burst == 2'b00) return start_addr; // FIXED
    if (burst == 2'b01) begin              // INCR
      if (beat_idx == 0) return start_addr;
      return addr16_t'(aligned_start + beat_idx * nbytes);
    end
    // WRAP (len+1 in {2,4,8,16})
    begin
      int unsigned wrap_len  = (int'(len) + 1) * nbytes;
      int unsigned wrap_base = int'(start_addr) & ~(wrap_len - 1);
      int unsigned off       = ((int'(start_addr) - wrap_base) + beat_idx * nbytes) % wrap_len;
      return addr16_t'(wrap_base + off);
    end
  endfunction

  // Compute legal AXI4 WSTRB for a 32-bit beat given byte addr & size
  function automatic logic [3:0] axi4_beat_strb(input logic [15:0] addr, input logic [2:0] size);
    int unsigned nbytes = 1 << int'(size);
    int unsigned lane   = int'(addr[1:0]);
    logic [3:0] s = 4'b0000;
    for (int b = 0; b < 4; b++) begin
      if (b >= lane && b < (lane + nbytes) && b < 4) s[b] = 1'b1;
    end
    return s;
  endfunction

  // ---------------------------------------------------------------
  // Shared Configuration Object
  // ---------------------------------------------------------------
  class axi4_cfg extends uvm_object;
    `uvm_object_utils(axi4_cfg)

    uvm_active_passive_enum m_is_active = UVM_ACTIVE;
    uvm_active_passive_enum s_is_active = UVM_ACTIVE;

    int max_outstanding   = 4;
    int m_watchdog_cycles = 600;
    int m_b_stall_cycles  = 0;
    int m_r_stall_cycles  = 0;

    // Slave randomized wait cycles (m_clk)
    int s_aw_wait_min = 0, s_aw_wait_max = 0;
    int s_w_wait_min  = 0, s_w_wait_max  = 0;
    int s_b_wait_min  = 0, s_b_wait_max  = 0;
    int s_ar_wait_min = 0, s_ar_wait_max = 0;
    int s_r_wait_min  = 0, s_r_wait_max  = 0;

    // Out-of-order response controls (preserves strict same-ID order!)
    bit ooo_enable       = 0;
    int ooo_hold_n       = 2;
    int ooo_hold_timeout = 80;

    // Error injection
    err_mode_e   err_mode    = ERR_NONE;
    logic [1:0]  err_resp    = 2'b10;
    logic [15:0] err_addr_lo = 16'hE000;
    logic [15:0] err_addr_hi = 16'hEFFF;

    // Optional byte-exact memory check on reads
    bit check_mem_on_rd = 1'b1;

    function new(string name = "axi4_cfg"); super.new(name); endfunction
  endclass

  // ---------------------------------------------------------------
  // Full AXI4 Burst Transaction
  // ---------------------------------------------------------------
  class axi4_txn extends uvm_sequence_item;
    `uvm_object_utils(axi4_txn)

    rand op_e         op;
    rand logic [3:0]  id;
    rand logic [15:0] addr;
    rand logic [7:0]  len;
    rand logic [2:0]  size;
    rand logic [1:0]  burst;
    rand logic [31:0] data_seed;
    logic [31:0] wdata [16];
    logic [3:0]  wstrb [16];

    logic [31:0] rdata [16];
    logic [1:0]  resp;
    logic [1:0]  rresp_beat [16];

    // Monitor metadata
    int m_stall_cycles;
    int latency_cycles;
    int inflight_at_issue;
    bit was_ooo;

    constraint c_legal_burst {
      burst inside {2'b00, 2'b01, 2'b10};
      size  inside {3'd0, 3'd1, 3'd2};
      len   inside {[8'd0:8'd15]};
      (burst == 2'b10) -> (len inside {8'd1, 8'd3, 8'd7, 8'd15});
      (burst == 2'b10 && size == 3'd1) -> (addr[0] == 1'b0);
      (burst == 2'b10 && size == 3'd2) -> (addr[1:0] == 2'b00);
      (burst == 2'b01) -> (({1'b0, addr[11:0]} + (({5'd0, len} + 13'd1) * ((size == 3'd0) ? 13'd1 : ((size == 3'd1) ? 13'd2 : 13'd4)))) <= 13'd4096);
    }

    function new(string name = "axi4_txn");
      super.new(name);
      op = WRITE; id = 0; addr = 0; len = 0; size = 3'd2; burst = 2'b01;
      resp = 2'b00; m_stall_cycles = 0; latency_cycles = 0; inflight_at_issue = 1; was_ooo = 0;
      for (int i = 0; i < 16; i++) begin wdata[i] = 0; wstrb[i] = 4'hF; rdata[i] = 0; rresp_beat[i] = 0; end
    endfunction

    function axi4_txn clone_copy();
      axi4_txn c = axi4_txn::type_id::create("c");
      c.op = op; c.id = id; c.addr = addr; c.len = len; c.size = size; c.burst = burst;
      c.resp = resp; c.m_stall_cycles = m_stall_cycles; c.latency_cycles = latency_cycles;
      c.inflight_at_issue = inflight_at_issue; c.was_ooo = was_ooo;
      for (int i = 0; i < 16; i++) begin
        c.wdata[i] = wdata[i]; c.wstrb[i] = wstrb[i];
        c.rdata[i] = rdata[i]; c.rresp_beat[i] = rresp_beat[i];
      end
      return c;
    endfunction
  endclass

  // ---------------------------------------------------------------
  // Master Agent (s_clk domain, drives axi4_s_if -> axi_cdc s_axi_*)
  // ---------------------------------------------------------------
  class axi4_m_sequencer extends uvm_sequencer #(axi4_txn);
    `uvm_component_utils(axi4_m_sequencer)
    function new(string name, uvm_component parent); super.new(name, parent); endfunction
  endclass

  class axi4_m_driver extends uvm_driver #(axi4_txn);
    `uvm_component_utils(axi4_m_driver)
    virtual axi4_s_if vif;
    axi4_cfg          cfg;

    axi4_txn aw_q[$], w_q[$], ar_q[$];
    int wr_inflight = 0, rd_inflight = 0;
    int dut_wait_b = 0, dut_wait_r = 0;

    function new(string name, uvm_component parent); super.new(name, parent); endfunction
    function void build_phase(uvm_phase phase);
      super.build_phase(phase);
      if (!uvm_config_db#(virtual axi4_s_if)::get(this, "", "s_vif", vif))
        `uvm_fatal("NOVIF", "s_vif not set")
      if (!uvm_config_db#(axi4_cfg)::get(this, "", "cfg", cfg))
        cfg = axi4_cfg::type_id::create("cfg");
    endfunction

    task drive_idle();
      vif.awid = 0; vif.awaddr = 0; vif.awlen = 0; vif.awsize = 3'd2; vif.awburst = 2'b01;
      vif.awlock = 0; vif.awcache = 0; vif.awprot = 0; vif.awqos = 0; vif.awregion = 0; vif.awvalid = 0;
      vif.wdata = 0; vif.wstrb = 0; vif.wlast = 0; vif.wvalid = 0;
      vif.bready = 0;
      vif.arid = 0; vif.araddr = 0; vif.arlen = 0; vif.arsize = 3'd2; vif.arburst = 2'b01;
      vif.arlock = 0; vif.arcache = 0; vif.arprot = 0; vif.arqos = 0; vif.arregion = 0; vif.arvalid = 0;
      vif.rready = 0;
    endtask

    task clear_state();
      aw_q.delete(); w_q.delete(); ar_q.delete();
      wr_inflight = 0; rd_inflight = 0; dut_wait_b = 0; dut_wait_r = 0;
    endtask

    task wait_all_done();
      int guard = 0;
      while (aw_q.size() > 0 || w_q.size() > 0 || ar_q.size() > 0 || wr_inflight > 0 || rd_inflight > 0) begin
        @(posedge vif.clk);
        if (vif.rst) begin clear_state(); return; end
        guard++;
        if (guard > 20000)
          `uvm_fatal("M_TIMEOUT", $sformatf("[TIMEOUT_ERR] wait_all_done stuck wr_inf=%0d rd_inf=%0d", wr_inflight, rd_inflight))
      end
    endtask

    task run_seq_pull();
      axi4_txn t;
      forever begin
        seq_item_port.get_next_item(t);
        wait (vif.rst === 1'b0);
        if (t.op == WRITE) begin
          while (wr_inflight >= cfg.max_outstanding) begin
            @(posedge vif.clk);
            if (vif.rst) break;
          end
          if (!vif.rst) begin
            axi4_txn tc = t.clone_copy();
            aw_q.push_back(tc);
            w_q.push_back(tc);
            wr_inflight++;
          end
        end else begin
          while (rd_inflight >= cfg.max_outstanding) begin
            @(posedge vif.clk);
            if (vif.rst) break;
          end
          if (!vif.rst) begin
            ar_q.push_back(t.clone_copy());
            rd_inflight++;
          end
        end
        seq_item_port.item_done();
      end
    endtask

    task run_aw_ch();
      axi4_txn t;
      forever begin
        @(negedge vif.clk);
        if (vif.rst) begin vif.awvalid <= 0; continue; end
        if (!vif.awvalid && aw_q.size() > 0) begin
          t = aw_q.pop_front();
          vif.awid    <= t.id;
          vif.awaddr  <= t.addr;
          vif.awlen   <= t.len;
          vif.awsize  <= t.size;
          vif.awburst <= t.burst;
          vif.awvalid <= 1'b1;
          do begin
            @(posedge vif.clk);
            if (vif.rst) break;
          end while (!vif.awready);
          @(negedge vif.clk);
          vif.awvalid <= 1'b0;
        end
      end
    endtask

    task run_w_ch();
      axi4_txn t;
      forever begin
        @(negedge vif.clk);
        if (vif.rst) begin vif.wvalid <= 0; vif.wlast <= 0; continue; end
        if (w_q.size() > 0) begin
          t = w_q.pop_front();
          for (int bt = 0; bt <= int'(t.len); bt++) begin
            if (vif.rst) break;
            vif.wdata  <= t.wdata[bt];
            vif.wstrb  <= t.wstrb[bt];
            vif.wlast  <= (bt == int'(t.len));
            vif.wvalid <= 1'b1;
            do begin
              @(posedge vif.clk);
              if (vif.rst) break;
            end while (!vif.wready);
            if (vif.rst) break;
            @(negedge vif.clk);
          end
          vif.wvalid <= 1'b0;
          vif.wlast  <= 1'b0;
        end
      end
    endtask

    task run_b_ch();
      int stall_rem = 0;
      forever begin
        @(negedge vif.clk);
        if (vif.rst) begin vif.bready <= 0; stall_rem = 0; dut_wait_b = 0; continue; end
        if (vif.bvalid && stall_rem > 0) begin
          vif.bready <= 1'b0;
          stall_rem--;
        end else begin
          vif.bready <= 1'b1;
        end
        @(posedge vif.clk);
        if (vif.rst) begin clear_state(); continue; end
        if (vif.bvalid && vif.bready) begin
          if (wr_inflight > 0) wr_inflight--;
          dut_wait_b = 0;
          stall_rem = cfg.m_b_stall_cycles;
        end else if (wr_inflight > 0 && vif.bready && !vif.bvalid && w_q.size() == 0 && aw_q.size() == 0) begin
          dut_wait_b++;
          if (dut_wait_b >= cfg.m_watchdog_cycles)
            `uvm_fatal("M_TIMEOUT", $sformatf("[TIMEOUT_ERR] B channel hung wr_inf=%0d wait=%0d", wr_inflight, dut_wait_b))
        end else if (!vif.bready) begin
          // Legal master backpressure excluded from watchdog
        end
      end
    endtask

    task run_ar_ch();
      axi4_txn t;
      forever begin
        @(negedge vif.clk);
        if (vif.rst) begin vif.arvalid <= 0; continue; end
        if (!vif.arvalid && ar_q.size() > 0) begin
          t = ar_q.pop_front();
          vif.arid    <= t.id;
          vif.araddr  <= t.addr;
          vif.arlen   <= t.len;
          vif.arsize  <= t.size;
          vif.arburst <= t.burst;
          vif.arvalid <= 1'b1;
          do begin
            @(posedge vif.clk);
            if (vif.rst) break;
          end while (!vif.arready);
          @(negedge vif.clk);
          vif.arvalid <= 1'b0;
        end
      end
    endtask

    task run_r_ch();
      int stall_rem = 0;
      forever begin
        @(negedge vif.clk);
        if (vif.rst) begin vif.rready <= 0; stall_rem = 0; dut_wait_r = 0; continue; end
        if (vif.rvalid && stall_rem > 0) begin
          vif.rready <= 1'b0;
          stall_rem--;
        end else begin
          vif.rready <= 1'b1;
        end
        @(posedge vif.clk);
        if (vif.rst) begin clear_state(); continue; end
        if (vif.rvalid && vif.rready) begin
          dut_wait_r = 0;
          if (vif.rlast) begin
            if (rd_inflight > 0) rd_inflight--;
            stall_rem = cfg.m_r_stall_cycles;
          end
        end else if (rd_inflight > 0 && vif.rready && !vif.rvalid) begin
          dut_wait_r++;
          if (dut_wait_r >= cfg.m_watchdog_cycles)
            `uvm_fatal("M_TIMEOUT", $sformatf("[TIMEOUT_ERR] R channel hung rd_inf=%0d wait=%0d", rd_inflight, dut_wait_r))
        end
      end
    endtask

    task run_phase(uvm_phase phase);
      drive_idle();
      fork
        run_seq_pull();
        run_aw_ch();
        run_w_ch();
        run_b_ch();
        run_ar_ch();
        run_r_ch();
      join
    endtask
  endclass

  class axi4_m_monitor extends uvm_monitor;
    `uvm_component_utils(axi4_m_monitor)
    virtual axi4_s_if vif;
    uvm_analysis_port #(axi4_txn) ap;

    int unsigned cycle_cnt = 0;
    int max_wr_inf = 0, max_rd_inf = 0;
    int ooo_wr_cnt = 0, ooo_rd_cnt = 0;
    int b_max_stall = 0, r_max_stall = 0;

    function new(string name, uvm_component parent);
      super.new(name, parent);
      ap = new("ap", this);
    endfunction
    function void build_phase(uvm_phase phase);
      super.build_phase(phase);
      if (!uvm_config_db#(virtual axi4_s_if)::get(this, "", "s_vif", vif))
        `uvm_fatal("NOVIF", "s_vif not set")
    endfunction

    task run_phase(uvm_phase phase);
      axi4_txn aw_pending_q[$];
      axi4_txn wr_q[$];
      axi4_txn rd_q[$];
      int unsigned wr_ts_q[$];
      int unsigned rd_ts_q[$];
      logic [3:0] aw_issue_ids[$];
      logic [3:0] ar_issue_ids[$];
      int w_beat_idx = 0;
      int r_beat_idx[16];
      int r_burst_stall[16];
      int wr_inf = 0, rd_inf = 0;
      int b_stall = 0, r_stall = 0, b_stall_hold = 0, r_stall_hold = 0;

      for (int i = 0; i < 16; i++) begin
        r_beat_idx[i] = 0;
        r_burst_stall[i] = 0;
      end

      forever begin
        @(posedge vif.clk);
        cycle_cnt++;
        if (vif.rst) begin
          aw_pending_q.delete(); wr_q.delete(); rd_q.delete(); wr_ts_q.delete(); rd_ts_q.delete();
          aw_issue_ids.delete(); ar_issue_ids.delete();
          for (int i = 0; i < 16; i++) begin
            r_beat_idx[i] = 0;
            r_burst_stall[i] = 0;
          end
          w_beat_idx = 0; wr_inf = 0; rd_inf = 0; b_stall = 0; r_stall = 0;
          continue;
        end

        // Latch stall BEFORE clearing
        b_stall_hold = b_stall;
        r_stall_hold = r_stall;
        if (vif.bvalid && !vif.bready) begin b_stall++; if (b_stall > b_max_stall) b_max_stall = b_stall; end
        else b_stall = 0;
        if (vif.rvalid && !vif.rready) begin r_stall++; if (r_stall > r_max_stall) r_max_stall = r_stall; end
        else r_stall = 0;

        if (vif.awvalid && vif.awready) begin
          axi4_txn t = axi4_txn::type_id::create("mon_aw");
          t.op = WRITE; t.id = vif.awid; t.addr = vif.awaddr;
          t.len = vif.awlen; t.size = vif.awsize; t.burst = vif.awburst;
          wr_inf++;
          if (wr_inf > max_wr_inf) max_wr_inf = wr_inf;
          t.inflight_at_issue = wr_inf;
          aw_pending_q.push_back(t);
          wr_q.push_back(t);
          wr_ts_q.push_back(cycle_cnt);
          aw_issue_ids.push_back(t.id);
        end

        if (vif.wvalid && vif.wready && aw_pending_q.size() > 0) begin
          axi4_txn wt = aw_pending_q[0];
          if (w_beat_idx < 16) begin
            wt.wdata[w_beat_idx] = vif.wdata;
            wt.wstrb[w_beat_idx] = vif.wstrb;
          end
          if (vif.wlast) begin
            void'(aw_pending_q.pop_front());
            w_beat_idx = 0;
          end else begin
            w_beat_idx++;
          end
        end

        if (vif.bvalid && vif.bready) begin
          logic [3:0] bid = vif.bid;
          int found = -1;
          for (int k = 0; k < wr_q.size(); k++) if (wr_q[k].id === bid) begin found = k; break; end
          if (found >= 0) begin
            axi4_txn bt = wr_q[found];
            int unsigned ts = wr_ts_q[found];
            wr_q.delete(found);
            wr_ts_q.delete(found);
            bt.resp = vif.bresp;
            bt.latency_cycles = int'(cycle_cnt - ts);
            bt.m_stall_cycles = b_stall_hold;
            if (aw_issue_ids.size() > 0) begin
              if (aw_issue_ids[0] !== bid) begin bt.was_ooo = 1'b1; ooo_wr_cnt++; end
              for (int k = 0; k < aw_issue_ids.size(); k++) begin
                if (aw_issue_ids[k] === bid) begin aw_issue_ids.delete(k); break; end
              end
            end
            if (wr_inf > 0) wr_inf--;
            ap.write(bt);
          end else begin
            `uvm_error("MON_B_ORPHAN", $sformatf("Unexpected BID=%0h with no pending write", bid))
          end
        end

        if (vif.arvalid && vif.arready) begin
          axi4_txn rt = axi4_txn::type_id::create("mon_ar");
          rt.op = READ; rt.id = vif.arid; rt.addr = vif.araddr;
          rt.len = vif.arlen; rt.size = vif.arsize; rt.burst = vif.arburst;
          rd_inf++;
          if (rd_inf > max_rd_inf) max_rd_inf = rd_inf;
          rt.inflight_at_issue = rd_inf;
          rd_q.push_back(rt);
          rd_ts_q.push_back(cycle_cnt);
          ar_issue_ids.push_back(rt.id);
        end

        if (vif.rvalid && vif.rready) begin
          logic [3:0] rid = vif.rid;
          int found = -1;
          for (int k = 0; k < rd_q.size(); k++) if (rd_q[k].id === rid) begin found = k; break; end
          if (found >= 0) begin
            axi4_txn rt = rd_q[found];
            int idx = r_beat_idx[rid];
            if (idx < 16) begin
              rt.rdata[idx]      = vif.rdata;
              rt.rresp_beat[idx] = vif.rresp;
            end
            if (vif.rresp != 2'b00) rt.resp = vif.rresp;
            if (r_stall_hold > r_burst_stall[rid]) r_burst_stall[rid] = r_stall_hold;
            if (vif.rlast) begin
              int unsigned ts = rd_ts_q[found];
              rd_q.delete(found);
              rd_ts_q.delete(found);
              r_beat_idx[rid] = 0;
              rt.latency_cycles = int'(cycle_cnt - ts);
              rt.m_stall_cycles = r_burst_stall[rid];
              r_burst_stall[rid] = 0;
              if (ar_issue_ids.size() > 0) begin
                if (ar_issue_ids[0] !== rid) begin rt.was_ooo = 1'b1; ooo_rd_cnt++; end
                for (int k = 0; k < ar_issue_ids.size(); k++) begin
                  if (ar_issue_ids[k] === rid) begin ar_issue_ids.delete(k); break; end
                end
              end
              if (rd_inf > 0) rd_inf--;
              ap.write(rt);
            end else begin
              r_beat_idx[rid]++;
            end
          end else begin
            `uvm_error("MON_R_ORPHAN", $sformatf("Unexpected RID=%0h with no pending read", rid))
          end
        end
      end
    endtask
  endclass

  class axi4_m_agent extends uvm_agent;
    `uvm_component_utils(axi4_m_agent)
    axi4_cfg         cfg;
    axi4_m_sequencer sqr;
    axi4_m_driver    drv;
    axi4_m_monitor   mon;

    function new(string name, uvm_component parent); super.new(name, parent); endfunction
    function void build_phase(uvm_phase phase);
      super.build_phase(phase);
      if (!uvm_config_db#(axi4_cfg)::get(this, "", "cfg", cfg))
        cfg = axi4_cfg::type_id::create("cfg");
      is_active = cfg.m_is_active;
      mon = axi4_m_monitor::type_id::create("mon", this);
      if (is_active == UVM_ACTIVE) begin
        uvm_config_db#(axi4_cfg)::set(this, "drv", "cfg", cfg);
        sqr = axi4_m_sequencer::type_id::create("sqr", this);
        drv = axi4_m_driver::type_id::create("drv", this);
      end
    endfunction
    function void connect_phase(uvm_phase phase);
      super.connect_phase(phase);
      if (is_active == UVM_ACTIVE)
        drv.seq_item_port.connect(sqr.seq_item_export);
    endfunction
  endclass

  // ---------------------------------------------------------------
  // Reactive Slave Agent (m_clk domain, drives axi4_m_if)
  // Supports independent 5-ch waits, true OOO multi-ID, same-ID order!
  // ---------------------------------------------------------------
  class s_req_obj extends uvm_object;
    `uvm_object_utils(s_req_obj)
    logic [3:0]  id;
    logic [15:0] addr;
    logic [7:0]  len;
    logic [2:0]  size;
    logic [1:0]  burst;
    logic [1:0]  resp;
    function new(string name = "s_req_obj"); super.new(name); id=0; addr=0; len=0; size=2; burst=1; resp=0; endfunction
  endclass

  class axi4_s_driver extends uvm_component;
    `uvm_component_utils(axi4_s_driver)
    virtual axi4_m_if vif;
    axi4_cfg          cfg;
    logic [7:0]       mem [0:65535];
    int unsigned      rng = 32'hC0DE_51A7;

    s_req_obj aw_q[$];
    s_req_obj b_pend_q[$];
    s_req_obj r_pend_q[$];
    int wr_beat = 0;

    function new(string name, uvm_component parent); super.new(name, parent); endfunction
    function void build_phase(uvm_phase phase);
      super.build_phase(phase);
      if (!uvm_config_db#(virtual axi4_m_if)::get(this, "", "m_vif", vif))
        `uvm_fatal("NOVIF", "m_vif not set")
      if (!uvm_config_db#(axi4_cfg)::get(this, "", "cfg", cfg))
        cfg = axi4_cfg::type_id::create("cfg");
      foreach (mem[i]) mem[i] = 8'h00;
    endfunction

    function int rand_between(int lo, int hi);
      if (hi <= lo) return lo;
      rng = rng ^ (rng << 13);
      rng = rng ^ (rng >> 17);
      rng = rng ^ (rng << 5);
      return lo + int'(rng % (hi - lo + 1));
    endfunction

    function logic [1:0] pick_resp(input logic [15:0] addr);
      if (cfg.err_mode == ERR_ADDR_RANGE && addr >= cfg.err_addr_lo && addr <= cfg.err_addr_hi)
        return cfg.err_resp;
      return 2'b00;
    endfunction

    // Pick index for OOO completion while strictly preserving same-ID FIFO order!
    function int pick_ooo_idx(ref s_req_obj q[$]);
      if (!cfg.ooo_enable || q.size() < 2) return 0;
      for (int i = q.size() - 1; i > 0; i--) begin
        bit dup_earlier = 0;
        for (int j = 0; j < i; j++) begin
          if (q[j].id == q[i].id) begin dup_earlier = 1; break; end
        end
        if (!dup_earlier) return i;
      end
      return 0;
    endfunction

    task reset_outputs();
      vif.awready = 0; vif.wready = 0; vif.bvalid = 0; vif.bid = 0; vif.bresp = 0;
      vif.arready = 0; vif.rvalid = 0; vif.rid = 0; vif.rdata = 0; vif.rresp = 0; vif.rlast = 0;
    endtask

    task run_aw_ch();
      int cd = 0;
      forever begin
        @(posedge vif.clk);
        if (vif.rst) begin aw_q.delete(); cd = 0; vif.awready <= 0; continue; end
        if (vif.awvalid && vif.awready) begin
          s_req_obj rq = s_req_obj::type_id::create("rq");
          rq.id = vif.awid; rq.addr = vif.awaddr; rq.len = vif.awlen;
          rq.size = vif.awsize; rq.burst = vif.awburst; rq.resp = pick_resp(vif.awaddr);
          aw_q.push_back(rq);
          vif.awready <= 1'b0;
          cd = rand_between(cfg.s_aw_wait_min, cfg.s_aw_wait_max);
        end else if (cd > 0) begin
          cd--; vif.awready <= 1'b0;
        end else begin
          vif.awready <= (aw_q.size() < 16);
        end
      end
    endtask

    task run_w_ch();
      int cd = 0;
      forever begin
        @(posedge vif.clk);
        if (vif.rst) begin wr_beat = 0; b_pend_q.delete(); cd = 0; vif.wready <= 0; continue; end
        if (vif.wvalid && vif.wready && aw_q.size() > 0) begin
          s_req_obj rq = aw_q[0];
          logic [15:0] ba = axi4_beat_addr(rq.addr, rq.size, rq.burst, rq.len, wr_beat);
          int unsigned word_base = int'(ba) & 32'hFFFC;
          if (rq.resp == 2'b00) begin
            for (int b = 0; b < 4; b++) if (vif.wstrb[b]) mem[word_base + b] = vif.wdata[b*8 +: 8];
          end
          if (vif.wlast) begin
            void'(aw_q.pop_front());
            b_pend_q.push_back(rq);
            wr_beat = 0;
          end else begin
            wr_beat++;
          end
          cd = rand_between(cfg.s_w_wait_min, cfg.s_w_wait_max);
          if (cd > 0 || aw_q.size() == 0) vif.wready <= 1'b0;
        end else if (cd > 0) begin
          cd--; vif.wready <= 1'b0;
        end else begin
          vif.wready <= (aw_q.size() > 0);
        end
      end
    endtask

    task run_b_ch();
      int cd = 0, hold_t = 0;
      forever begin
        @(posedge vif.clk);
        if (vif.rst) begin cd = 0; hold_t = 0; vif.bvalid <= 0; continue; end
        if (vif.bvalid && vif.bready) begin
          vif.bvalid <= 1'b0;
          cd = rand_between(cfg.s_b_wait_min, cfg.s_b_wait_max);
        end
        if (!vif.bvalid && b_pend_q.size() > 0) begin
          bit release_now = !cfg.ooo_enable || (b_pend_q.size() >= cfg.ooo_hold_n) || (hold_t >= cfg.ooo_hold_timeout);
          if (!release_now) hold_t++;
          else if (cd > 0) cd--;
          else begin
            int idx = pick_ooo_idx(b_pend_q);
            s_req_obj br = b_pend_q[idx];
            b_pend_q.delete(idx);
            vif.bid    <= br.id;
            vif.bresp  <= br.resp;
            vif.bvalid <= 1'b1;
            hold_t = 0;
          end
        end else if (b_pend_q.size() == 0) begin
          hold_t = 0;
        end
      end
    endtask

    task run_ar_ch();
      int cd = 0;
      forever begin
        @(posedge vif.clk);
        if (vif.rst) begin r_pend_q.delete(); cd = 0; vif.arready <= 0; continue; end
        if (vif.arvalid && vif.arready) begin
          s_req_obj rq = s_req_obj::type_id::create("rrq");
          rq.id = vif.arid; rq.addr = vif.araddr; rq.len = vif.arlen;
          rq.size = vif.arsize; rq.burst = vif.arburst; rq.resp = pick_resp(vif.araddr);
          r_pend_q.push_back(rq);
          vif.arready <= 1'b0;
          cd = rand_between(cfg.s_ar_wait_min, cfg.s_ar_wait_max);
        end else if (cd > 0) begin
          cd--; vif.arready <= 1'b0;
        end else begin
          vif.arready <= (r_pend_q.size() < 16);
        end
      end
    endtask

    task run_r_ch();
      int cd = 0, hold_t = 0, bt = 0;
      s_req_obj cur = null;
      forever begin
        @(posedge vif.clk);
        if (vif.rst) begin cur = null; bt = 0; cd = 0; hold_t = 0; vif.rvalid <= 0; vif.rlast <= 0; continue; end
        if (vif.rvalid && vif.rready) begin
          if (vif.rlast) begin
            cur = null; bt = 0; vif.rvalid <= 0; vif.rlast <= 0;
            cd = rand_between(cfg.s_r_wait_min, cfg.s_r_wait_max);
          end else begin
            bt++;
            cd = rand_between(cfg.s_r_wait_min, cfg.s_r_wait_max);
            if (cd > 0) vif.rvalid <= 0;
            else begin
              logic [15:0] ba = axi4_beat_addr(cur.addr, cur.size, cur.burst, cur.len, bt);
              int unsigned wb = int'(ba) & 32'hFFFC;
              vif.rid    <= cur.id;
              vif.rdata  <= (cur.resp == 2'b00) ? {mem[wb+3], mem[wb+2], mem[wb+1], mem[wb]} : 32'hEEEE_EEEE;
              vif.rresp  <= cur.resp;
              vif.rlast  <= (bt == int'(cur.len));
              vif.rvalid <= 1'b1;
            end
          end
        end
        if (!vif.rvalid && cur != null) begin
          if (cd > 0) cd--;
          else begin
            logic [15:0] ba = axi4_beat_addr(cur.addr, cur.size, cur.burst, cur.len, bt);
            int unsigned wb = int'(ba) & 32'hFFFC;
            vif.rid    <= cur.id;
            vif.rdata  <= (cur.resp == 2'b00) ? {mem[wb+3], mem[wb+2], mem[wb+1], mem[wb]} : 32'hEEEE_EEEE;
            vif.rresp  <= cur.resp;
            vif.rlast  <= (bt == int'(cur.len));
            vif.rvalid <= 1'b1;
          end
        end else if (!vif.rvalid && cur == null && r_pend_q.size() > 0) begin
          bit release_now = !cfg.ooo_enable || (r_pend_q.size() >= cfg.ooo_hold_n) || (hold_t >= cfg.ooo_hold_timeout);
          if (!release_now) hold_t++;
          else if (cd > 0) cd--;
          else begin
            int idx = pick_ooo_idx(r_pend_q);
            logic [15:0] ba; int unsigned wb;
            cur = r_pend_q[idx]; r_pend_q.delete(idx); bt = 0; hold_t = 0;
            ba = axi4_beat_addr(cur.addr, cur.size, cur.burst, cur.len, 0);
            wb = int'(ba) & 32'hFFFC;
            vif.rid    <= cur.id;
            vif.rdata  <= (cur.resp == 2'b00) ? {mem[wb+3], mem[wb+2], mem[wb+1], mem[wb]} : 32'hEEEE_EEEE;
            vif.rresp  <= cur.resp;
            vif.rlast  <= (cur.len == 0);
            vif.rvalid <= 1'b1;
          end
        end else if (r_pend_q.size() == 0) begin
          hold_t = 0;
        end
      end
    endtask

    task run_phase(uvm_phase phase);
      reset_outputs();
      fork
        run_aw_ch();
        run_w_ch();
        run_b_ch();
        run_ar_ch();
        run_r_ch();
      join
    endtask
  endclass

  class axi4_s_monitor extends uvm_monitor;
    `uvm_component_utils(axi4_s_monitor)
    virtual axi4_m_if vif;
    uvm_analysis_port #(axi4_txn) ap;

    function new(string name, uvm_component parent);
      super.new(name, parent);
      ap = new("ap", this);
    endfunction
    function void build_phase(uvm_phase phase);
      super.build_phase(phase);
      if (!uvm_config_db#(virtual axi4_m_if)::get(this, "", "m_vif", vif))
        `uvm_fatal("NOVIF", "m_vif not set")
    endfunction

    task run_phase(uvm_phase phase);
      axi4_txn aw_pending_q[$];
      axi4_txn wr_q[$];
      axi4_txn rd_q[$];
      int w_beat_idx = 0;
      int r_beat_idx[16];
      for (int i = 0; i < 16; i++) r_beat_idx[i] = 0;
      forever begin
        @(posedge vif.clk);
        if (vif.rst) begin
          aw_pending_q.delete(); wr_q.delete(); rd_q.delete(); w_beat_idx = 0;
          for (int i = 0; i < 16; i++) r_beat_idx[i] = 0;
          continue;
        end
        if (vif.awvalid && vif.awready) begin
          axi4_txn t = axi4_txn::type_id::create("s_aw");
          t.op = WRITE; t.id = vif.awid; t.addr = vif.awaddr;
          t.len = vif.awlen; t.size = vif.awsize; t.burst = vif.awburst;
          aw_pending_q.push_back(t); wr_q.push_back(t);
        end
        if (vif.wvalid && vif.wready && aw_pending_q.size() > 0) begin
          axi4_txn wt = aw_pending_q[0];
          if (w_beat_idx < 16) begin wt.wdata[w_beat_idx] = vif.wdata; wt.wstrb[w_beat_idx] = vif.wstrb; end
          if (vif.wlast) begin void'(aw_pending_q.pop_front()); w_beat_idx = 0; end else w_beat_idx++;
        end
        if (vif.bvalid && vif.bready) begin
          int found = -1;
          for (int k = 0; k < wr_q.size(); k++) if (wr_q[k].id === vif.bid) begin found = k; break; end
          if (found >= 0) begin
            axi4_txn bt = wr_q[found]; wr_q.delete(found); bt.resp = vif.bresp; ap.write(bt);
          end
        end
        if (vif.arvalid && vif.arready) begin
          axi4_txn rt = axi4_txn::type_id::create("s_ar");
          rt.op = READ; rt.id = vif.arid; rt.addr = vif.araddr;
          rt.len = vif.arlen; rt.size = vif.arsize; rt.burst = vif.arburst;
          rd_q.push_back(rt);
        end
        if (vif.rvalid && vif.rready) begin
          int found = -1;
          for (int k = 0; k < rd_q.size(); k++) if (rd_q[k].id === vif.rid) begin found = k; break; end
          if (found >= 0) begin
            axi4_txn rt = rd_q[found];
            int idx = r_beat_idx[vif.rid];
            if (idx < 16) begin rt.rdata[idx] = vif.rdata; rt.rresp_beat[idx] = vif.rresp; end
            if (vif.rresp != 2'b00) rt.resp = vif.rresp;
            if (vif.rlast) begin rd_q.delete(found); r_beat_idx[vif.rid] = 0; ap.write(rt); end
            else r_beat_idx[vif.rid]++;
          end
        end
      end
    endtask
  endclass

  class axi4_s_agent extends uvm_agent;
    `uvm_component_utils(axi4_s_agent)
    axi4_cfg       cfg;
    axi4_s_driver  drv;
    axi4_s_monitor mon;

    function new(string name, uvm_component parent); super.new(name, parent); endfunction
    function void build_phase(uvm_phase phase);
      super.build_phase(phase);
      if (!uvm_config_db#(axi4_cfg)::get(this, "", "cfg", cfg))
        cfg = axi4_cfg::type_id::create("cfg");
      is_active = cfg.s_is_active;
      mon = axi4_s_monitor::type_id::create("mon", this);
      if (is_active == UVM_ACTIVE) begin
        uvm_config_db#(axi4_cfg)::set(this, "drv", "cfg", cfg);
        drv = axi4_s_driver::type_id::create("drv", this);
      end
    endfunction
  endclass

  // ---------------------------------------------------------------
  // Out-of-Order Per-ID Scoreboard (checks both CDC integrity & ref_mem!)
  // ---------------------------------------------------------------
  `uvm_analysis_imp_decl(_src)
  `uvm_analysis_imp_decl(_dst)

  class axi4_scoreboard extends uvm_scoreboard;
    `uvm_component_utils(axi4_scoreboard)
    uvm_analysis_imp_src #(axi4_txn, axi4_scoreboard) src_imp;
    uvm_analysis_imp_dst #(axi4_txn, axi4_scoreboard) dst_imp;

    axi4_cfg cfg;
    logic [7:0] ref_mem [0:65535];
    axi4_txn dst_wr_q[$];
    axi4_txn dst_rd_q[$];
    int n_wr = 0, n_rd = 0, n_beats = 0, n_checked = 0, n_errors = 0;

    function new(string name, uvm_component parent);
      super.new(name, parent);
      src_imp = new("src_imp", this);
      dst_imp = new("dst_imp", this);
    endfunction

    function void build_phase(uvm_phase phase);
      super.build_phase(phase);
      if (!uvm_config_db#(axi4_cfg)::get(this, "", "cfg", cfg))
        cfg = axi4_cfg::type_id::create("cfg");
      foreach (ref_mem[i]) ref_mem[i] = 8'h00;
    endfunction

    function void on_reset();
      dst_wr_q.delete();
      dst_rd_q.delete();
    endfunction

    function void write_dst(axi4_txn t);
      if (t.op == WRITE) dst_wr_q.push_back(t);
      else               dst_rd_q.push_back(t);
    endfunction

    function void write_src(axi4_txn t);
      int bt_cnt = int'(t.len) + 1;
      int found = -1;
      n_beats += bt_cnt;
      if (t.op == WRITE) begin
        n_wr++;
        for (int k = 0; k < dst_wr_q.size(); k++) if (dst_wr_q[k].id === t.id) begin found = k; break; end
        if (found < 0) begin
          n_errors++;
          `uvm_error("SB_ID_MISS", $sformatf("WR id=%0h addr=0x%04h missing on dst side", t.id, t.addr))
          return;
        end
        begin
          axi4_txn dt = dst_wr_q[found];
          dst_wr_q.delete(found);
          if (dt.addr !== t.addr || dt.len !== t.len || dt.size !== t.size || dt.burst !== t.burst || dt.resp !== t.resp) begin
            n_errors++;
            `uvm_error("SB_WR_HDR", $sformatf("WR id=%0h hdr mismatch src(a=0x%04h l=%0d r=%b) dst(a=0x%04h l=%0d r=%b)",
                                              t.id, t.addr, t.len, t.resp, dt.addr, dt.len, dt.resp))
          end
          for (int bt = 0; bt < bt_cnt; bt++) begin
            if (dt.wdata[bt] !== t.wdata[bt] || dt.wstrb[bt] !== t.wstrb[bt]) begin
              n_errors++;
              `uvm_error("SB_WR_DATA", $sformatf("WR id=%0h bt=%0d src=0x%08h/%b dst=0x%08h/%b",
                                                 t.id, bt, t.wdata[bt], t.wstrb[bt], dt.wdata[bt], dt.wstrb[bt]))
            end
            if (t.resp == 2'b00) begin
              logic [15:0] ba = axi4_beat_addr(t.addr, t.size, t.burst, t.len, bt);
              int unsigned wb = int'(ba) & 32'hFFFC;
              for (int b = 0; b < 4; b++) if (t.wstrb[bt][b]) ref_mem[wb + b] = t.wdata[bt][b*8 +: 8];
            end
          end
          n_checked++;
        end
      end else begin
        n_rd++;
        for (int k = 0; k < dst_rd_q.size(); k++) if (dst_rd_q[k].id === t.id) begin found = k; break; end
        if (found < 0) begin
          n_errors++;
          `uvm_error("SB_ID_MISS", $sformatf("RD id=%0h addr=0x%04h missing on dst side", t.id, t.addr))
          return;
        end
        begin
          axi4_txn dt = dst_rd_q[found];
          dst_rd_q.delete(found);
          if (dt.addr !== t.addr || dt.len !== t.len || dt.size !== t.size || dt.burst !== t.burst || dt.resp !== t.resp) begin
            n_errors++;
            `uvm_error("SB_RD_HDR", $sformatf("RD id=%0h hdr mismatch src(a=0x%04h l=%0d r=%b) dst(a=0x%04h l=%0d r=%b)",
                                              t.id, t.addr, t.len, t.resp, dt.addr, dt.len, dt.resp))
          end
          for (int bt = 0; bt < bt_cnt; bt++) begin
            if (dt.rdata[bt] !== t.rdata[bt] || dt.rresp_beat[bt] !== t.rresp_beat[bt]) begin
              n_errors++;
              `uvm_error("SB_RD_CDC", $sformatf("RD id=%0h bt=%0d CDC corrupt src=0x%08h dst=0x%08h",
                                                t.id, bt, t.rdata[bt], dt.rdata[bt]))
            end
            if (cfg.check_mem_on_rd && t.resp == 2'b00) begin
              logic [15:0] ba = axi4_beat_addr(t.addr, t.size, t.burst, t.len, bt);
              int unsigned wb = int'(ba) & 32'hFFFC;
              logic [31:0] exp_d = {ref_mem[wb+3], ref_mem[wb+2], ref_mem[wb+1], ref_mem[wb]};
              if (t.rdata[bt] !== exp_d) begin
                n_errors++;
                `uvm_error("SB_MISMATCH", $sformatf("RD id=%0h a=0x%04h bt=%0d exp=0x%08h act=0x%08h",
                                                    t.id, ba, bt, exp_d, t.rdata[bt]))
              end
            end
          end
          n_checked++;
        end
      end
    endfunction

    function void report_phase(uvm_phase phase);
      `uvm_info("SB", $sformatf("wr_bursts=%0d rd_bursts=%0d total_beats=%0d checked=%0d mismatches=%0d",
                n_wr, n_rd, n_beats, n_checked, n_errors), UVM_LOW)
    endfunction
  endclass

  // ---------------------------------------------------------------
  // Functional Coverage (12 items, target 100.0% merged)
  // ---------------------------------------------------------------
  class axi4_cov extends uvm_subscriber #(axi4_txn);
    `uvm_component_utils(axi4_cov)
    axi4_txn cur_t;

    covergroup cg_axi4;
      cp_op: coverpoint cur_t.op {
        bins wr = {WRITE};
        bins rd = {READ};
      }
      cp_burst: coverpoint cur_t.burst {
        bins b_fixed = {2'b00};
        bins b_incr  = {2'b01};
        bins b_wrap  = {2'b10};
      }
      cp_len: coverpoint cur_t.len {
        bins l_one   = {0};
        bins l_short = {[1:3]};
        bins l_mid   = {[4:7]};
        bins l_long  = {[8:15]};
      }
      cp_size: coverpoint cur_t.size {
        bins sz1 = {3'd0};
        bins sz2 = {3'd1};
        bins sz4 = {3'd2};
      }
      cp_align: coverpoint cur_t.addr[1:0] {
        bins aligned   = {2'd0};
        bins unaligned = {[2'd1:2'd3]};
      }
      cp_resp: coverpoint cur_t.resp {
        bins okay   = {2'b00};
        bins slverr = {2'b10};
        bins decerr = {2'b11};
      }
      cp_outstanding: coverpoint cur_t.inflight_at_issue {
        bins single_os = {[0:1]};
        bins multi_os  = {[2:$]};
      }
      cp_ooo: coverpoint cur_t.was_ooo {
        bins in_order = {1'b0};
        bins ooo_seen = {1'b1};
      }
      cp_m_stall: coverpoint cur_t.m_stall_cycles {
        bins st_none  = {0};
        bins st_short = {[1:5]};
        bins st_long  = {[6:$]};
      }
      cx_op_burst: cross cp_op, cp_burst;
      cx_op_resp:  cross cp_op, cp_resp;
      cx_op_size:  cross cp_op, cp_size;
    endgroup

    function new(string name, uvm_component parent);
      super.new(name, parent);
      cg_axi4 = new();
    endfunction
    function void write(axi4_txn t);
      cur_t = t;
      cg_axi4.sample();
    endfunction
    function void report_phase(uvm_phase phase);
      `uvm_info("COV_SUMMARY", $sformatf("overall=%.2f%%", cg_axi4.get_inst_coverage()), UVM_LOW)
    endfunction
  endclass

  // ---------------------------------------------------------------
  // Performance Monitor (s_clk cycles, latency P95/P99/Max, MB/s)
  // ---------------------------------------------------------------
  class axi4_perf extends uvm_subscriber #(axi4_txn);
    `uvm_component_utils(axi4_perf)
    int wr_lat[$], rd_lat[$], all_lat[$];
    int total_bytes = 0, total_beats = 0;
    axi4_m_monitor mon_ref;

    function new(string name, uvm_component parent); super.new(name, parent); endfunction
    function void write(axi4_txn t);
      int bt = int'(t.len) + 1;
      all_lat.push_back(t.latency_cycles);
      if (t.op == WRITE) wr_lat.push_back(t.latency_cycles);
      else               rd_lat.push_back(t.latency_cycles);
      total_beats += bt;
      total_bytes += bt * (1 << int'(t.size));
    endfunction
    function real avg_q(ref int q[$]);
      real s = 0; if (q.size() == 0) return 0;
      foreach (q[i]) s += q[i]; return s / q.size();
    endfunction
    function int pct_q(ref int q[$], input real p);
      int sq[$]; if (q.size() == 0) return 0;
      sq = q; sq.sort(); return sq[int'(p * (sq.size() - 1))];
    endfunction
    function void report_phase(uvm_phase phase);
      int span = (mon_ref != null && mon_ref.cycle_cnt > 10) ? int'(mon_ref.cycle_cnt - 10) : 1;
      int ooo_w = (mon_ref != null) ? mon_ref.ooo_wr_cnt : 0;
      int ooo_r = (mon_ref != null) ? mon_ref.ooo_rd_cnt : 0;
      int max_w = (mon_ref != null) ? mon_ref.max_wr_inf : 0;
      int max_r = (mon_ref != null) ? mon_ref.max_rd_inf : 0;
      real thr_bpc = real'(total_bytes) / real'(span);
      real s_half = 5.0;
      real s_mhz;
      void'($value$plusargs("S_HALF_NS=%f", s_half));
      s_mhz = (s_half > 0.0) ? (500.0 / s_half) : 100.0;
      `uvm_info("PERF_SUMMARY", $sformatf(
        "bursts=%0d beats=%0d bytes=%0d s_cycles=%0d avg_wr_lat=%.2f avg_rd_lat=%.2f avg_lat=%.2f p95_lat=%0d p99_lat=%0d max_lat=%0d thr_bpc=%.4f thr_mbs=%.2f max_wr_os=%0d max_rd_os=%0d ooo_wr=%0d ooo_rd=%0d",
        all_lat.size(), total_beats, total_bytes, span, avg_q(wr_lat), avg_q(rd_lat), avg_q(all_lat),
        pct_q(all_lat, 0.95), pct_q(all_lat, 0.99), pct_q(all_lat, 1.0), thr_bpc, thr_bpc * s_mhz,
        max_w, max_r, ooo_w, ooo_r), UVM_LOW)
    endfunction
  endclass

  // ---------------------------------------------------------------
  // Environment (2 standard agents)
  // ---------------------------------------------------------------
  class axi4_env extends uvm_env;
    `uvm_component_utils(axi4_env)
    axi4_cfg        cfg;
    axi4_m_agent    m_agent;
    axi4_s_agent    s_agent;
    axi4_scoreboard sb;
    axi4_cov        cov;
    axi4_perf       perf;

    function new(string name, uvm_component parent); super.new(name, parent); endfunction
    function void build_phase(uvm_phase phase);
      super.build_phase(phase);
      if (!uvm_config_db#(axi4_cfg)::get(this, "", "cfg", cfg))
        cfg = axi4_cfg::type_id::create("cfg");
      uvm_config_db#(axi4_cfg)::set(this, "m_agent", "cfg", cfg);
      uvm_config_db#(axi4_cfg)::set(this, "s_agent", "cfg", cfg);
      uvm_config_db#(axi4_cfg)::set(this, "sb", "cfg", cfg);
      m_agent = axi4_m_agent::type_id::create("m_agent", this);
      s_agent = axi4_s_agent::type_id::create("s_agent", this);
      sb      = axi4_scoreboard::type_id::create("sb", this);
      cov     = axi4_cov::type_id::create("cov", this);
      perf    = axi4_perf::type_id::create("perf", this);
    endfunction
    function void connect_phase(uvm_phase phase);
      super.connect_phase(phase);
      m_agent.mon.ap.connect(sb.src_imp);
      s_agent.mon.ap.connect(sb.dst_imp);
      m_agent.mon.ap.connect(cov.analysis_export);
      m_agent.mon.ap.connect(perf.analysis_export);
      perf.mon_ref = m_agent.mon;
    endfunction
  endclass

  // ---------------------------------------------------------------
  // Standard UVM Sequences
  // ---------------------------------------------------------------
  class axi4_base_seq extends uvm_sequence #(axi4_txn);
    `uvm_object_utils(axi4_base_seq)
    function new(string name = "axi4_base_seq"); super.new(name); endfunction

    task send_burst(input op_e op, input logic [3:0] id, input logic [15:0] addr,
                    input logic [7:0] len, input logic [2:0] size, input logic [1:0] burst,
                    input logic [31:0] seed_pat = 32'h1122_3300);
      axi4_txn t = axi4_txn::type_id::create("t");
      start_item(t);
      t.op = op; t.id = id; t.addr = addr; t.len = len; t.size = size; t.burst = burst;
      for (int bt = 0; bt <= int'(len); bt++) begin
        logic [15:0] ba = axi4_beat_addr(addr, size, burst, len, bt);
        t.wdata[bt] = seed_pat ^ (bt * 32'h0101_0001) ^ (int'(id) << 16);
        t.wstrb[bt] = axi4_beat_strb(ba, size);
      end
      finish_item(t);
    endtask
  endclass

  class axi4_smoke_seq extends axi4_base_seq;
    `uvm_object_utils(axi4_smoke_seq)
    bit is_rd = 0;
    function new(string name = "axi4_smoke_seq"); super.new(name); endfunction
    task body();
      if (!is_rd) send_burst(WRITE, 4'h1, 16'h0100, 8'd3, 3'd2, 2'b01, 32'hA5A5_0000);
      else        send_burst(READ,  4'h1, 16'h0100, 8'd3, 3'd2, 2'b01);
    endtask
  endclass

  class axi4_burst_suite_seq extends axi4_base_seq;
    `uvm_object_utils(axi4_burst_suite_seq)
    logic [1:0] btype = 2'b01;
    bit is_rd = 0;
    function new(string name = "axi4_burst_suite_seq"); super.new(name); endfunction
    task body();
      int lens[4];
      lens[0] = 0; lens[1] = 3; lens[2] = 7; lens[3] = 15;
      foreach (lens[i]) begin
        int unsigned len_v = (btype == 2'b10 && lens[i] == 0) ? 1 : lens[i];
        logic [15:0] a = 16'h0200 + i * 16'h0100;
        if (!is_rd) send_burst(WRITE, i[3:0], a, len_v[7:0], 3'd2, btype, 32'h3344_0000 + i * 16'h100);
        else        send_burst(READ,  i[3:0], a, len_v[7:0], 3'd2, btype);
      end
    endtask
  endclass

  class axi4_boundary_4kb_seq extends axi4_base_seq;
    `uvm_object_utils(axi4_boundary_4kb_seq)
    bit is_rd = 0;
    function new(string name = "axi4_boundary_4kb_seq"); super.new(name); endfunction
    task body();
      if (!is_rd) begin
        // Exact end at 0x0FFF (4KB boundary without crossing!)
        send_burst(WRITE, 4'h2, 16'h0FC0, 8'd15, 3'd2, 2'b01, 32'h4B00_0000);
        // Exact start at 0x1000
        send_burst(WRITE, 4'h3, 16'h1000, 8'd7,  3'd2, 2'b01, 32'h4B10_0000);
      end else begin
        send_burst(READ,  4'h2, 16'h0FC0, 8'd15, 3'd2, 2'b01);
        send_burst(READ,  4'h3, 16'h1000, 8'd7,  3'd2, 2'b01);
      end
    endtask
  endclass

  class axi4_unaligned_seq extends axi4_base_seq;
    `uvm_object_utils(axi4_unaligned_seq)
    bit is_rd = 0;
    function new(string name = "axi4_unaligned_seq"); super.new(name); endfunction
    task body();
      // 1-byte and 2-byte transfers + unaligned INCR start offsets
      if (!is_rd) begin
        send_burst(WRITE, 4'h0, 16'h0400, 8'd3, 3'd0, 2'b01, 32'h1100_0000);
        send_burst(WRITE, 4'h1, 16'h0411, 8'd3, 3'd0, 2'b01, 32'h2200_0000);
        send_burst(WRITE, 4'h2, 16'h0422, 8'd3, 3'd1, 2'b01, 32'h3300_0000);
        send_burst(WRITE, 4'h3, 16'h0433, 8'd2, 3'd2, 2'b01, 32'h4400_0000);
      end else begin
        send_burst(READ,  4'h0, 16'h0400, 8'd3, 3'd0, 2'b01);
        send_burst(READ,  4'h1, 16'h0411, 8'd3, 3'd0, 2'b01);
        send_burst(READ,  4'h2, 16'h0422, 8'd3, 3'd1, 2'b01);
        send_burst(READ,  4'h3, 16'h0433, 8'd2, 3'd2, 2'b01);
      end
    endtask
  endclass

  class axi4_multi_os_wr_seq extends axi4_base_seq;
    `uvm_object_utils(axi4_multi_os_wr_seq)
    int n_bursts = 8;
    function new(string name = "axi4_multi_os_wr_seq"); super.new(name); endfunction
    task body();
      for (int i = 0; i < n_bursts; i++)
        send_burst(WRITE, i[3:0], 16'h0800 + i * 16'h40, 8'd3, 3'd2, 2'b01, 32'h8800_0000 + i * 16'h10);
    endtask
  endclass

  class axi4_multi_os_rd_seq extends axi4_base_seq;
    `uvm_object_utils(axi4_multi_os_rd_seq)
    int n_bursts = 8;
    function new(string name = "axi4_multi_os_rd_seq"); super.new(name); endfunction
    task body();
      for (int i = 0; i < n_bursts; i++)
        send_burst(READ, i[3:0], 16'h0800 + i * 16'h40, 8'd3, 3'd2, 2'b01);
    endtask
  endclass

  class axi4_same_id_seq extends axi4_base_seq;
    `uvm_object_utils(axi4_same_id_seq)
    bit is_rd = 0;
    function new(string name = "axi4_same_id_seq"); super.new(name); endfunction
    task body();
      // Same ID (5) pipelined writes to same range, then same ID reads after B completes
      if (!is_rd) begin
        for (int i = 0; i < 4; i++)
          send_burst(WRITE, 4'h5, 16'h0C00, 8'd3, 3'd2, 2'b01, 32'h5500_0000 + i * 32'h1111);
      end else begin
        for (int i = 0; i < 4; i++)
          send_burst(READ,  4'h5, 16'h0C00, 8'd3, 3'd2, 2'b01);
      end
    endtask
  endclass

  class axi4_fifo_stress_seq extends axi4_base_seq;
    `uvm_object_utils(axi4_fifo_stress_seq)
    bit is_rd = 0;
    function new(string name = "axi4_fifo_stress_seq"); super.new(name); endfunction
    task body();
      // Push >32 beats rapidly to saturate W FIFO (depth 32) and AW FIFO
      if (!is_rd) begin
        for (int i = 0; i < 10; i++)
          send_burst(WRITE, i[3:0], 16'h1000 + i * 16'h40, 8'd15, 3'd2, 2'b01, 32'hF1F0_0000 + i * 16'h100);
      end else begin
        for (int i = 0; i < 10; i++)
          send_burst(READ,  i[3:0], 16'h1000 + i * 16'h40, 8'd15, 3'd2, 2'b01);
      end
    endtask
  endclass

  class axi4_err_seq extends axi4_base_seq;
    `uvm_object_utils(axi4_err_seq)
    function new(string name = "axi4_err_seq"); super.new(name); endfunction
    task body();
      send_burst(WRITE, 4'h9, 16'hE000, 8'd3, 3'd2, 2'b01, 32'hDEAD_0000);
      send_burst(READ,  4'h9, 16'hE000, 8'd3, 3'd2, 2'b01);
      send_burst(WRITE, 4'hA, 16'hE040, 8'd0, 3'd2, 2'b01, 32'hBEEF_0000);
      send_burst(READ,  4'hA, 16'hE040, 8'd0, 3'd2, 2'b01);
    endtask
  endclass

  class axi4_perf_stream_seq extends axi4_base_seq;
    `uvm_object_utils(axi4_perf_stream_seq)
    int n_bursts = 32;
    bit is_rd = 0;
    function new(string name = "axi4_perf_stream_seq"); super.new(name); endfunction
    task body();
      if (!is_rd) begin
        for (int i = 0; i < n_bursts; i++)
          send_burst(WRITE, i[3:0], 16'h2000 + (i % 16) * 16'h40, 8'd15, 3'd2, 2'b01, 32'h7000_0000 + i);
      end else begin
        for (int i = 0; i < n_bursts; i++)
          send_burst(READ,  i[3:0], 16'h2000 + (i % 16) * 16'h40, 8'd15, 3'd2, 2'b01);
      end
    endtask
  endclass

  class axi4_random_seq extends axi4_base_seq;
    `uvm_object_utils(axi4_random_seq)
    int n_ops = 40;
    int seed  = 17;
    function new(string name = "axi4_random_seq"); super.new(name); endfunction
    task body();
      axi4_txn rt = axi4_txn::type_id::create("rt");
      rt.srandom((seed == 0) ? 1 : seed);
      for (int i = 0; i < n_ops; i++) begin
        logic [15:0] slot_addr = 16'h3000 + i * 16'h40;
        if (!rt.randomize() with { addr == slot_addr; len inside {[0:7]}; })
          `uvm_fatal("RAND_FAIL", "axi4_txn randomize failed")
        for (int bt = 0; bt <= int'(rt.len); bt++) begin
          logic [15:0] ba = axi4_beat_addr(rt.addr, rt.size, rt.burst, rt.len, bt);
          rt.wstrb[bt] = axi4_beat_strb(ba, rt.size);
        end
        send_burst(WRITE, rt.id, rt.addr, rt.len, rt.size, rt.burst, rt.data_seed);
      end
    endtask
  endclass

  class axi4_random_rd_seq extends axi4_base_seq;
    `uvm_object_utils(axi4_random_rd_seq)
    function new(string name = "axi4_random_rd_seq"); super.new(name); endfunction
    task body();
      // Read back each distinct slot deterministically after writes complete (no RAW race)
      for (int i = 0; i < 16; i++)
        send_burst(READ, i[3:0], 16'h3000 + i * 16'h40, 8'd3, 3'd2, 2'b01);
    endtask
  endclass

  // ---------------------------------------------------------------
  // Base Test & 26 Distinct UVM Tests
  // ---------------------------------------------------------------
  class axi4_base_test extends uvm_test;
    `uvm_component_utils(axi4_base_test)
    axi4_cfg          cfg;
    axi4_env          env;
    virtual axi4_s_if s_vif;

    function new(string name = "axi4_base_test", uvm_component parent = null); super.new(name, parent); endfunction
    virtual function void configure_cfg(); endfunction
    function void build_phase(uvm_phase phase);
      super.build_phase(phase);
      cfg = axi4_cfg::type_id::create("cfg");
      configure_cfg();
      uvm_config_db#(axi4_cfg)::set(this, "env", "cfg", cfg);
      env = axi4_env::type_id::create("env", this);
      void'(uvm_config_db#(virtual axi4_s_if)::get(this, "", "s_vif", s_vif));
    endfunction
    task drain_and_settle();
      env.m_agent.drv.wait_all_done();
      #200;
    endtask
  endclass

  class smoke_test extends axi4_base_test;
    `uvm_component_utils(smoke_test)
    function new(string name = "smoke_test", uvm_component parent = null); super.new(name, parent); endfunction
    task run_phase(uvm_phase phase);
      axi4_smoke_seq ws = axi4_smoke_seq::type_id::create("ws");
      axi4_smoke_seq rs = axi4_smoke_seq::type_id::create("rs");
      rs.is_rd = 1;
      phase.raise_objection(this);
      ws.start(env.m_agent.sqr); env.m_agent.drv.wait_all_done();
      rs.start(env.m_agent.sqr); drain_and_settle();
      phase.drop_objection(this);
    endtask
  endclass

  class burst_incr_test extends axi4_base_test;
    `uvm_component_utils(burst_incr_test)
    function new(string name = "burst_incr_test", uvm_component parent = null); super.new(name, parent); endfunction
    task run_phase(uvm_phase phase);
      axi4_burst_suite_seq ws = axi4_burst_suite_seq::type_id::create("ws");
      axi4_burst_suite_seq rs = axi4_burst_suite_seq::type_id::create("rs");
      ws.btype = 2'b01; rs.btype = 2'b01; rs.is_rd = 1;
      phase.raise_objection(this);
      ws.start(env.m_agent.sqr); env.m_agent.drv.wait_all_done();
      rs.start(env.m_agent.sqr); drain_and_settle();
      phase.drop_objection(this);
    endtask
  endclass

  class burst_wrap_test extends axi4_base_test;
    `uvm_component_utils(burst_wrap_test)
    function new(string name = "burst_wrap_test", uvm_component parent = null); super.new(name, parent); endfunction
    task run_phase(uvm_phase phase);
      axi4_burst_suite_seq ws = axi4_burst_suite_seq::type_id::create("ws");
      axi4_burst_suite_seq rs = axi4_burst_suite_seq::type_id::create("rs");
      ws.btype = 2'b10; rs.btype = 2'b10; rs.is_rd = 1;
      phase.raise_objection(this);
      ws.start(env.m_agent.sqr); env.m_agent.drv.wait_all_done();
      rs.start(env.m_agent.sqr); drain_and_settle();
      phase.drop_objection(this);
    endtask
  endclass

  class burst_fixed_test extends axi4_base_test;
    `uvm_component_utils(burst_fixed_test)
    function new(string name = "burst_fixed_test", uvm_component parent = null); super.new(name, parent); endfunction
    task run_phase(uvm_phase phase);
      axi4_burst_suite_seq ws = axi4_burst_suite_seq::type_id::create("ws");
      axi4_burst_suite_seq rs = axi4_burst_suite_seq::type_id::create("rs");
      ws.btype = 2'b00; rs.btype = 2'b00; rs.is_rd = 1;
      phase.raise_objection(this);
      ws.start(env.m_agent.sqr); env.m_agent.drv.wait_all_done();
      rs.start(env.m_agent.sqr); drain_and_settle();
      phase.drop_objection(this);
    endtask
  endclass

  class boundary_4kb_test extends axi4_base_test;
    `uvm_component_utils(boundary_4kb_test)
    function new(string name = "boundary_4kb_test", uvm_component parent = null); super.new(name, parent); endfunction
    task run_phase(uvm_phase phase);
      axi4_boundary_4kb_seq ws = axi4_boundary_4kb_seq::type_id::create("ws");
      axi4_boundary_4kb_seq rs = axi4_boundary_4kb_seq::type_id::create("rs"); rs.is_rd = 1;
      phase.raise_objection(this);
      ws.start(env.m_agent.sqr); env.m_agent.drv.wait_all_done();
      rs.start(env.m_agent.sqr); drain_and_settle();
      phase.drop_objection(this);
    endtask
  endclass

  class unaligned_narrow_test extends axi4_base_test;
    `uvm_component_utils(unaligned_narrow_test)
    function new(string name = "unaligned_narrow_test", uvm_component parent = null); super.new(name, parent); endfunction
    task run_phase(uvm_phase phase);
      axi4_unaligned_seq ws = axi4_unaligned_seq::type_id::create("ws");
      axi4_unaligned_seq rs = axi4_unaligned_seq::type_id::create("rs"); rs.is_rd = 1;
      phase.raise_objection(this);
      ws.start(env.m_agent.sqr); env.m_agent.drv.wait_all_done();
      rs.start(env.m_agent.sqr); drain_and_settle();
      phase.drop_objection(this);
    endtask
  endclass

  class multi_outstanding_wr_test extends axi4_base_test;
    `uvm_component_utils(multi_outstanding_wr_test)
    function new(string name = "multi_outstanding_wr_test", uvm_component parent = null); super.new(name, parent); endfunction
    virtual function void configure_cfg(); cfg.max_outstanding = 8; cfg.s_b_wait_min = 3; cfg.s_b_wait_max = 6; endfunction
    task run_phase(uvm_phase phase);
      axi4_multi_os_wr_seq ws = axi4_multi_os_wr_seq::type_id::create("ws");
      axi4_multi_os_rd_seq rs = axi4_multi_os_rd_seq::type_id::create("rs");
      phase.raise_objection(this);
      ws.start(env.m_agent.sqr); env.m_agent.drv.wait_all_done();
      rs.start(env.m_agent.sqr); drain_and_settle();
      if (env.m_agent.mon.max_wr_inf < 2) `uvm_error("OS_CHK", "Expected max_wr_inf >= 2")
      phase.drop_objection(this);
    endtask
  endclass

  class multi_outstanding_rd_test extends axi4_base_test;
    `uvm_component_utils(multi_outstanding_rd_test)
    function new(string name = "multi_outstanding_rd_test", uvm_component parent = null); super.new(name, parent); endfunction
    virtual function void configure_cfg(); cfg.max_outstanding = 8; cfg.s_r_wait_min = 3; cfg.s_r_wait_max = 6; endfunction
    task run_phase(uvm_phase phase);
      axi4_multi_os_wr_seq ws = axi4_multi_os_wr_seq::type_id::create("ws");
      axi4_multi_os_rd_seq rs = axi4_multi_os_rd_seq::type_id::create("rs");
      phase.raise_objection(this);
      ws.start(env.m_agent.sqr); env.m_agent.drv.wait_all_done();
      rs.start(env.m_agent.sqr); drain_and_settle();
      if (env.m_agent.mon.max_rd_inf < 2) `uvm_error("OS_CHK", "Expected max_rd_inf >= 2")
      phase.drop_objection(this);
    endtask
  endclass

  class ooo_multi_id_rd_test extends axi4_base_test;
    `uvm_component_utils(ooo_multi_id_rd_test)
    function new(string name = "ooo_multi_id_rd_test", uvm_component parent = null); super.new(name, parent); endfunction
    virtual function void configure_cfg(); cfg.max_outstanding = 8; cfg.ooo_enable = 1; cfg.ooo_hold_n = 3; endfunction
    task run_phase(uvm_phase phase);
      axi4_multi_os_wr_seq ws = axi4_multi_os_wr_seq::type_id::create("ws");
      axi4_multi_os_rd_seq rs = axi4_multi_os_rd_seq::type_id::create("rs");
      phase.raise_objection(this);
      ws.start(env.m_agent.sqr); env.m_agent.drv.wait_all_done();
      rs.start(env.m_agent.sqr); drain_and_settle();
      if (env.m_agent.mon.ooo_rd_cnt == 0) `uvm_error("OOO_CHK", "Expected real OOO read completions > 0")
      phase.drop_objection(this);
    endtask
  endclass

  class ooo_multi_id_wr_test extends axi4_base_test;
    `uvm_component_utils(ooo_multi_id_wr_test)
    function new(string name = "ooo_multi_id_wr_test", uvm_component parent = null); super.new(name, parent); endfunction
    virtual function void configure_cfg(); cfg.max_outstanding = 8; cfg.ooo_enable = 1; cfg.ooo_hold_n = 3; endfunction
    task run_phase(uvm_phase phase);
      axi4_multi_os_wr_seq ws = axi4_multi_os_wr_seq::type_id::create("ws");
      axi4_multi_os_rd_seq rs = axi4_multi_os_rd_seq::type_id::create("rs");
      phase.raise_objection(this);
      ws.start(env.m_agent.sqr); env.m_agent.drv.wait_all_done();
      rs.start(env.m_agent.sqr); drain_and_settle();
      if (env.m_agent.mon.ooo_wr_cnt == 0) `uvm_error("OOO_CHK", "Expected real OOO write completions > 0")
      phase.drop_objection(this);
    endtask
  endclass

  class same_id_order_test extends axi4_base_test;
    `uvm_component_utils(same_id_order_test)
    function new(string name = "same_id_order_test", uvm_component parent = null); super.new(name, parent); endfunction
    virtual function void configure_cfg(); cfg.max_outstanding = 4; cfg.ooo_enable = 1; cfg.ooo_hold_n = 3; endfunction
    task run_phase(uvm_phase phase);
      axi4_same_id_seq ws = axi4_same_id_seq::type_id::create("ws");
      axi4_same_id_seq rs = axi4_same_id_seq::type_id::create("rs"); rs.is_rd = 1;
      phase.raise_objection(this);
      ws.start(env.m_agent.sqr); env.m_agent.drv.wait_all_done();
      rs.start(env.m_agent.sqr); drain_and_settle();
      phase.drop_objection(this);
    endtask
  endclass

  class fifo_full_empty_stress_test extends axi4_base_test;
    `uvm_component_utils(fifo_full_empty_stress_test)
    function new(string name = "fifo_full_empty_stress_test", uvm_component parent = null); super.new(name, parent); endfunction
    virtual function void configure_cfg();
      cfg.max_outstanding = 8; cfg.s_w_wait_min = 1; cfg.s_w_wait_max = 4; cfg.s_aw_wait_max = 4;
      cfg.m_r_stall_cycles = 12;
    endfunction
    task run_phase(uvm_phase phase);
      axi4_fifo_stress_seq ws = axi4_fifo_stress_seq::type_id::create("ws");
      axi4_fifo_stress_seq rs = axi4_fifo_stress_seq::type_id::create("rs"); rs.is_rd = 1;
      phase.raise_objection(this);
      ws.start(env.m_agent.sqr); env.m_agent.drv.wait_all_done();
      rs.start(env.m_agent.sqr); drain_and_settle();
      phase.drop_objection(this);
    endtask
  endclass

  class master_backpressure_test extends axi4_base_test;
    `uvm_component_utils(master_backpressure_test)
    function new(string name = "master_backpressure_test", uvm_component parent = null); super.new(name, parent); endfunction
    virtual function void configure_cfg(); cfg.m_b_stall_cycles = 24; cfg.m_r_stall_cycles = 24; endfunction
    task run_phase(uvm_phase phase);
      axi4_multi_os_wr_seq ws = axi4_multi_os_wr_seq::type_id::create("ws");
      axi4_multi_os_rd_seq rs = axi4_multi_os_rd_seq::type_id::create("rs");
      ws.n_bursts = 3; rs.n_bursts = 3;
      phase.raise_objection(this);
      ws.start(env.m_agent.sqr); env.m_agent.drv.wait_all_done();
      rs.start(env.m_agent.sqr); drain_and_settle();
      if (env.m_agent.mon.b_max_stall < 10 || env.m_agent.mon.r_max_stall < 10)
        `uvm_error("STALL_CHK", $sformatf("Expected stall >= 10 got b=%0d r=%0d", env.m_agent.mon.b_max_stall, env.m_agent.mon.r_max_stall))
      phase.drop_objection(this);
    endtask
  endclass

  class slave_wait_test extends axi4_base_test;
    `uvm_component_utils(slave_wait_test)
    function new(string name = "slave_wait_test", uvm_component parent = null); super.new(name, parent); endfunction
    virtual function void configure_cfg();
      cfg.max_outstanding = 4;
      cfg.m_b_stall_cycles = 3; cfg.m_r_stall_cycles = 3;
      cfg.s_aw_wait_min = 1; cfg.s_aw_wait_max = 4; cfg.s_w_wait_min = 1; cfg.s_w_wait_max = 3;
      cfg.s_b_wait_min = 1; cfg.s_b_wait_max = 4; cfg.s_ar_wait_min = 1; cfg.s_ar_wait_max = 4;
      cfg.s_r_wait_min = 1; cfg.s_r_wait_max = 3;
    endfunction
    task run_phase(uvm_phase phase);
      axi4_multi_os_wr_seq ws = axi4_multi_os_wr_seq::type_id::create("ws");
      axi4_multi_os_rd_seq rs = axi4_multi_os_rd_seq::type_id::create("rs");
      ws.n_bursts = 6; rs.n_bursts = 6;
      phase.raise_objection(this);
      ws.start(env.m_agent.sqr); env.m_agent.drv.wait_all_done();
      rs.start(env.m_agent.sqr); drain_and_settle();
      phase.drop_objection(this);
    endtask
  endclass

  class err_slverr_test extends axi4_base_test;
    `uvm_component_utils(err_slverr_test)
    function new(string name = "err_slverr_test", uvm_component parent = null); super.new(name, parent); endfunction
    virtual function void configure_cfg(); cfg.err_mode = ERR_ADDR_RANGE; cfg.err_resp = 2'b10; endfunction
    task run_phase(uvm_phase phase);
      axi4_err_seq s = axi4_err_seq::type_id::create("s");
      phase.raise_objection(this); s.start(env.m_agent.sqr); drain_and_settle(); phase.drop_objection(this);
    endtask
  endclass

  class err_decerr_test extends axi4_base_test;
    `uvm_component_utils(err_decerr_test)
    function new(string name = "err_decerr_test", uvm_component parent = null); super.new(name, parent); endfunction
    virtual function void configure_cfg(); cfg.err_mode = ERR_ADDR_RANGE; cfg.err_resp = 2'b11; endfunction
    task run_phase(uvm_phase phase);
      axi4_err_seq s = axi4_err_seq::type_id::create("s");
      phase.raise_objection(this); s.start(env.m_agent.sqr); drain_and_settle(); phase.drop_objection(this);
    endtask
  endclass

  class cdc_fast_to_slow_test extends axi4_base_test;
    `uvm_component_utils(cdc_fast_to_slow_test)
    function new(string name = "cdc_fast_to_slow_test", uvm_component parent = null); super.new(name, parent); endfunction
    virtual function void configure_cfg(); cfg.max_outstanding = 8; endfunction
    task run_phase(uvm_phase phase);
      axi4_perf_stream_seq ws = axi4_perf_stream_seq::type_id::create("ws");
      axi4_perf_stream_seq rs = axi4_perf_stream_seq::type_id::create("rs");
      ws.n_bursts = 24; rs.n_bursts = 24; rs.is_rd = 1;
      phase.raise_objection(this);
      ws.start(env.m_agent.sqr); env.m_agent.drv.wait_all_done();
      rs.start(env.m_agent.sqr); drain_and_settle();
      phase.drop_objection(this);
    endtask
  endclass

  class cdc_async_nonint_test extends cdc_fast_to_slow_test;
    `uvm_component_utils(cdc_async_nonint_test)
    function new(string name = "cdc_async_nonint_test", uvm_component parent = null); super.new(name, parent); endfunction
  endclass

  class cdc_slow_to_fast_test extends cdc_fast_to_slow_test;
    `uvm_component_utils(cdc_slow_to_fast_test)
    function new(string name = "cdc_slow_to_fast_test", uvm_component parent = null); super.new(name, parent); endfunction
  endclass

  class cdc_near_equal_test extends cdc_fast_to_slow_test;
    `uvm_component_utils(cdc_near_equal_test)
    function new(string name = "cdc_near_equal_test", uvm_component parent = null); super.new(name, parent); endfunction
  endclass

  class mid_cdc_reset_test extends axi4_base_test;
    `uvm_component_utils(mid_cdc_reset_test)
    function new(string name = "mid_cdc_reset_test", uvm_component parent = null); super.new(name, parent); endfunction
    task run_phase(uvm_phase phase);
      axi4_multi_os_wr_seq pre_s = axi4_multi_os_wr_seq::type_id::create("pre_s");
      axi4_smoke_seq rec_ws = axi4_smoke_seq::type_id::create("rec_ws");
      axi4_smoke_seq rec_rs = axi4_smoke_seq::type_id::create("rec_rs"); rec_rs.is_rd = 1;
      pre_s.n_bursts = 4;
      phase.raise_objection(this);
      fork
        pre_s.start(env.m_agent.sqr);
        begin
          wait (s_vif.wvalid === 1'b1);
          #25;
          s_vif.rst_req = 1'b1;
          #160;
          env.m_agent.drv.clear_state();
          env.sb.on_reset();
          s_vif.rst_req = 1'b0;
        end
      join
      #80;
      rec_ws.start(env.m_agent.sqr); env.m_agent.drv.wait_all_done();
      rec_rs.start(env.m_agent.sqr);
      drain_and_settle();
      phase.drop_objection(this);
    endtask
  endclass

  class perf_streaming_test extends axi4_base_test;
    `uvm_component_utils(perf_streaming_test)
    function new(string name = "perf_streaming_test", uvm_component parent = null); super.new(name, parent); endfunction
    virtual function void configure_cfg(); cfg.max_outstanding = 8; endfunction
    task run_phase(uvm_phase phase);
      axi4_perf_stream_seq ws = axi4_perf_stream_seq::type_id::create("ws");
      axi4_perf_stream_seq rs = axi4_perf_stream_seq::type_id::create("rs");
      ws.n_bursts = 32; rs.n_bursts = 32; rs.is_rd = 1;
      phase.raise_objection(this);
      ws.start(env.m_agent.sqr); env.m_agent.drv.wait_all_done();
      rs.start(env.m_agent.sqr); drain_and_settle();
      phase.drop_objection(this);
    endtask
  endclass

  class perf_light_test extends perf_streaming_test;
    `uvm_component_utils(perf_light_test)
    function new(string name = "perf_light_test", uvm_component parent = null); super.new(name, parent); endfunction
    virtual function void configure_cfg();
      cfg.max_outstanding = 8;
      cfg.s_aw_wait_max = 2; cfg.s_w_wait_max = 1; cfg.s_b_wait_max = 2; cfg.s_ar_wait_max = 2; cfg.s_r_wait_max = 1;
    endfunction
  endclass

  class perf_heavy_test extends perf_streaming_test;
    `uvm_component_utils(perf_heavy_test)
    function new(string name = "perf_heavy_test", uvm_component parent = null); super.new(name, parent); endfunction
    virtual function void configure_cfg();
      cfg.max_outstanding = 8;
      cfg.s_aw_wait_min = 4; cfg.s_aw_wait_max = 8; cfg.s_w_wait_min = 2; cfg.s_w_wait_max = 5;
      cfg.s_b_wait_min = 4; cfg.s_b_wait_max = 8; cfg.s_ar_wait_min = 4; cfg.s_ar_wait_max = 8;
      cfg.s_r_wait_min = 2; cfg.s_r_wait_max = 5;
    endfunction
  endclass

  class passive_agent_test extends axi4_base_test;
    `uvm_component_utils(passive_agent_test)
    axi4_cfg        p_cfg;
    axi4_m_agent    p_agt;
    axi4_scoreboard p_sb;
    function new(string name = "passive_agent_test", uvm_component parent = null); super.new(name, parent); endfunction
    function void build_phase(uvm_phase phase);
      super.build_phase(phase);
      p_cfg = axi4_cfg::type_id::create("p_cfg"); p_cfg.m_is_active = UVM_PASSIVE;
      uvm_config_db#(axi4_cfg)::set(this, "p_agt", "cfg", p_cfg);
      uvm_config_db#(axi4_cfg)::set(this, "p_sb",  "cfg", p_cfg);
      p_agt = axi4_m_agent::type_id::create("p_agt", this);
      p_sb  = axi4_scoreboard::type_id::create("p_sb", this);
    endfunction
    function void connect_phase(uvm_phase phase);
      super.connect_phase(phase);
      p_agt.mon.ap.connect(p_sb.src_imp);
      env.s_agent.mon.ap.connect(p_sb.dst_imp);
    endfunction
    task run_phase(uvm_phase phase);
      axi4_burst_suite_seq ws = axi4_burst_suite_seq::type_id::create("ws");
      axi4_burst_suite_seq rs = axi4_burst_suite_seq::type_id::create("rs"); rs.is_rd = 1;
      phase.raise_objection(this);
      ws.start(env.m_agent.sqr); env.m_agent.drv.wait_all_done();
      rs.start(env.m_agent.sqr); drain_and_settle();
      if (p_sb.n_checked != 8 || p_sb.n_errors != 0)
        `uvm_error("PASSIVE_CHK", $sformatf("p_sb checked=%0d errs=%0d", p_sb.n_checked, p_sb.n_errors))
      phase.drop_objection(this);
    endtask
  endclass

  class random_test extends axi4_base_test;
    `uvm_component_utils(random_test)
    function new(string name = "random_test", uvm_component parent = null); super.new(name, parent); endfunction
    virtual function void configure_cfg();
      cfg.max_outstanding = 4;
      cfg.s_aw_wait_max = 2; cfg.s_w_wait_max = 2; cfg.s_b_wait_max = 2;
      cfg.s_ar_wait_max = 2; cfg.s_r_wait_max = 2;
      cfg.ooo_enable = 1; cfg.ooo_hold_n = 2;
    endfunction
    task run_phase(uvm_phase phase);
      axi4_random_seq    ws = axi4_random_seq::type_id::create("ws");
      axi4_random_rd_seq rs = axi4_random_rd_seq::type_id::create("rs");
      int n = 32, sd = 17;
      void'($value$plusargs("N_OPS=%d", n));
      void'($value$plusargs("SEED=%d", sd));
      ws.n_ops = n; ws.seed = sd;
      phase.raise_objection(this);
      ws.start(env.m_agent.sqr);
      env.m_agent.drv.wait_all_done();
      rs.start(env.m_agent.sqr);
      drain_and_settle();
      phase.drop_objection(this);
    endtask
  endclass

endpackage
