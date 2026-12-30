#!/usr/bin/env bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"
command -v vcs >/dev/null || { echo "vcs not found on PATH" >&2; exit 3; }

OUT="${OUT_DIR:-$HOME/axi4-cdc-runs/$(date +%Y%m%d_%H%M%S)}"
mkdir -p "$OUT/logs"

RTL=(rtl/cdc_async_fifo.v rtl/axi_cdc.v)
TB=(tb/axi4_s_if.sv tb/axi4_m_if.sv tb/axi4_proto_sva.sv tb/axi4_gray_cdc_sva.sv tb/axi4_pkg.sv tb/top.sv)

vcs -full64 -sverilog -ntb_opts uvm-1.2 -timescale=1ns/1ps -debug_access+all \
  -cm line+cond+fsm+tgl+branch -cm_dir "$OUT/cov.vdb" -top top \
  "${RTL[@]}" "${TB[@]}" -o "$OUT/simv" -l "$OUT/logs/compile.log"

TESTS=(
  smoke_test burst_incr_test burst_wrap_test burst_fixed_test boundary_4kb_test
  unaligned_narrow_test multi_outstanding_wr_test multi_outstanding_rd_test
  ooo_multi_id_rd_test ooo_multi_id_wr_test same_id_order_test fifo_full_empty_stress_test
  master_backpressure_test slave_wait_test err_slverr_test err_decerr_test
  cdc_fast_to_slow_test cdc_async_nonint_test cdc_slow_to_fast_test cdc_near_equal_test
  mid_cdc_reset_test perf_streaming_test perf_light_test perf_heavy_test passive_agent_test
)

pass=0; fail=0
for t in "${TESTS[@]}"; do
  sh="5.0"; mh="10.0"
  case "$t" in
    cdc_async_nonint_test) sh="5.0"; mh="6.849" ;;
    cdc_slow_to_fast_test) sh="10.0"; mh="5.0" ;;
    cdc_near_equal_test)   sh="5.0"; mh="5.155" ;;
  esac
  if "$OUT/simv" +UVM_TESTNAME="$t" +S_HALF_NS="$sh" +M_HALF_NS="$mh" +ntb_random_seed=17 \
      -cm line+cond+fsm+tgl+branch -cm_dir "$OUT/cov.vdb" -cm_name "$t" \
      -l "$OUT/logs/${t}.log"; then
    if grep -q '^UVM_ERROR *: *0$' "$OUT/logs/${t}.log" && ! grep -q 'AXI4_SVA_FAIL' "$OUT/logs/${t}.log"; then
      pass=$((pass+1)); echo "PASS $t"
    else
      fail=$((fail+1)); echo "FAIL $t"
    fi
  else
    fail=$((fail+1)); echo "FAIL $t"
  fi
done

if command -v urg >/dev/null; then
  urg -full64 -dir "$OUT/cov.vdb" -report "$OUT/urg_report" -format both
fi
echo "VCS_SUMMARY PASS=$pass FAIL=$fail"
(( fail == 0 ))
