#!/usr/bin/env python3
"""
Automated regression runner for AXI4 Gray-Code Async FIFO CDC & Cross-Width Bridge UVM 1.2.
Enforces 2-thread limits, portable Vivado lookup, per-batch xcrg functional coverage union
(avoiding Vivado Windows re-merge hang), and clean duration_s vs parse_duration_s reporting.
"""
import argparse
import json
import os
import re
import shutil
import subprocess
import sys
import time
from collections import defaultdict
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
_xvlog_found = shutil.which("xvlog.bat") or shutil.which("xvlog")
_default_vivado_root = str(Path(_xvlog_found).resolve().parent.parent) if _xvlog_found else ""
VIVADO_ROOT = Path(os.environ.get("XILINX_VIVADO", _default_vivado_root)) if os.environ.get("XILINX_VIVADO", _default_vivado_root) else Path(".")
VIVADO_BIN = Path(os.environ.get("VIVADO_BIN", str(VIVADO_ROOT / "bin")))

ENV = os.environ.copy()
for k in ("OMP_NUM_THREADS", "OPENBLAS_NUM_THREADS", "MKL_NUM_THREADS", "NUMEXPR_NUM_THREADS"):
    ENV[k] = "2"
if str(VIVADO_ROOT) != ".":
    ENV["XILINX_VIVADO"] = str(VIVADO_ROOT)

RTL_CDC = ["rtl/cdc_async_fifo.v", "rtl/axi_cdc.v"]
RTL_FULL = RTL_CDC + ["rtl/axi_adapter_wr.v", "rtl/axi_adapter_rd.v", "rtl/axi_adapter.v", "rtl/axi_cdc_bridge_top.v"]
TB_SRCS = ["tb/axi4_s_if.sv", "tb/axi4_m_if.sv", "tb/axi4_proto_sva.sv", "tb/axi4_gray_cdc_sva.sv", "tb/axi4_pkg.sv", "tb/top.sv"]

# (replace_target, replacement_file, test_to_run, detector_label, regex_pattern, min_hits)
FAULT_VARIANTS = {
    "fault_gray_multibit": ("rtl/cdc_async_fifo.v", "rtl_fault/fault_gray_multibit/cdc_async_fifo.v", "smoke_test",                  "GRAY_01/08",      r"GRAY_01|GRAY_08",                   1),
    "fault_fifo_overflow": ("rtl/cdc_async_fifo.v", "rtl_fault/fault_fifo_overflow/cdc_async_fifo.v", "fifo_full_empty_stress_test", "GRAY_05/09/SB",   r"GRAY_05|GRAY_09|SB_WR_DATA|SB_RD_CDC|SB_MISMATCH|M_TIMEOUT", 1),
    "fault_id_corrupt":    ("rtl/axi_cdc.v",        "rtl_fault/fault_id_corrupt/axi_cdc.v",           "smoke_test",                  "Scoreboard/MON",  r"SB_ID_MISS|MON_R_ORPHAN|M_TIMEOUT", 1),
    "fault_wlast_drop":    ("rtl/axi_cdc.v",        "rtl_fault/fault_wlast_drop/axi_cdc.v",           "smoke_test",                  "M_SVA_14/M_TO",   r"M_SVA_14|TIMEOUT_ERR|M_TIMEOUT",  1),
    "fault_hang":          ("rtl/axi_cdc.v",        "rtl_fault/fault_hang/axi_cdc.v",                 "smoke_test",                  "Watchdog/M_TO",   r"TIMEOUT_ERR|WATCHDOG|M_TIMEOUT",  1),
}

DIRECTED_TESTS = [
    ("smoke_test",                  5.0,  10.0, 0),
    ("burst_incr_test",             5.0,  10.0, 0),
    ("burst_wrap_test",             5.0,  10.0, 0),
    ("burst_fixed_test",            5.0,  10.0, 0),
    ("boundary_4kb_test",           5.0,  10.0, 0),
    ("unaligned_narrow_test",       5.0,  10.0, 0),
    ("multi_outstanding_wr_test",   5.0,  10.0, 0),
    ("multi_outstanding_rd_test",   5.0,  10.0, 0),
    ("ooo_multi_id_rd_test",        5.0,  10.0, 0),
    ("ooo_multi_id_wr_test",        5.0,  10.0, 0),
    ("same_id_order_test",          5.0,  10.0, 0),
    ("fifo_full_empty_stress_test", 5.0,  10.0, 0),
    ("master_backpressure_test",    5.0,  10.0, 0),
    ("slave_wait_test",             5.0,  10.0, 0),
    ("err_slverr_test",             5.0,  10.0, 0),
    ("err_decerr_test",             5.0,  10.0, 0),
    ("cdc_fast_to_slow_test",       5.0,  10.0, 0),
    ("cdc_async_nonint_test",       5.0,  6.849, 0),
    ("cdc_slow_to_fast_test",       10.0, 5.0,  0),
    ("cdc_near_equal_test",         5.0,  5.155, 0),
    ("mid_cdc_reset_test",          5.0,  10.0, 0),
    ("perf_streaming_test",         5.0,  10.0, 0),
    ("perf_light_test",             5.0,  10.0, 0),
    ("perf_heavy_test",             5.0,  10.0, 0),
    ("passive_agent_test",          5.0,  10.0, 0),
    ("random_test",                 5.0,  10.0, 32),
]


def run_cmd(cmd, cwd, timeout=240):
    t0 = time.time()
    p = subprocess.run(cmd, cwd=str(cwd), env=ENV, stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
                       text=True, encoding="utf-8", errors="replace", timeout=timeout)
    return p.returncode, p.stdout, round(time.time() - t0, 2)


def run_xsim_cmd(args, cwd, timeout=240):
    parts = [f'"{VIVADO_BIN / "xsim.bat"}"'] + args
    cmd_str = 'cmd.exe /d /c "' + " ".join(parts) + '"'
    return run_cmd(cmd_str, cwd, timeout=timeout)


def compile_xsim(tag, files, bdir, enable_cc=False, top="top"):
    bdir.mkdir(parents=True, exist_ok=True)
    abs_files = [str(ROOT / f) for f in files]
    rc, out, dt1 = run_cmd([str(VIVADO_BIN / "xvlog.bat"), "-sv", "-L", "uvm", *abs_files, "--log", "compile.log"], bdir)
    if rc != 0:
        return False, out[-1800:], dt1
    elab = [str(VIVADO_BIN / "xelab.bat"), "--mt", "2", "-L", "uvm", "-timescale", "1ns/1ps", "-s", "snapshot", top, "--log", "elab.log"]
    if enable_cc:
        elab[3:3] = ["-cc_type", "sbct", "-cov_db_name", f"{tag}_cc", "-cov_db_dir", "cc_dir"]
    rc, out, dt2 = run_cmd(elab, bdir, timeout=240)
    if rc != 0 or "Built simulation snapshot snapshot" not in out:
        return False, out[-1800:], round(dt1 + dt2, 2)
    return True, "OK", round(dt1 + dt2, 2)


def parse_log(text):
    m = {"uvm_error": 0, "uvm_fatal": 0, "wr_bursts": 0, "rd_bursts": 0, "total_beats": 0,
         "checked": 0, "mismatches": 0, "sva": {}, "perf": None, "cov_inst": 0.0}
    e = re.search(r"^UVM_ERROR\s*:\s*(\d+)", text, re.M)
    f = re.search(r"^UVM_FATAL\s*:\s*(\d+)", text, re.M)
    if e: m["uvm_error"] = int(e.group(1))
    if f: m["uvm_fatal"] = int(f.group(1))
    sb = re.search(r"\[SB\]\s*wr_bursts=(\d+)\s+rd_bursts=(\d+)\s+total_beats=(\d+)\s+checked=(\d+)\s+mismatches=(\d+)", text)
    if sb:
        m["wr_bursts"], m["rd_bursts"], m["total_beats"], m["checked"], m["mismatches"] = [int(x) for x in sb.groups()]
    for sid, h, fl in re.findall(r"\[SVA_ITEM\]\s*id=(\S+)\s+hits=(\d+)\s+fails=(\d+)", text):
        m["sva"][sid] = {"hits": int(h), "fails": int(fl)}
    pf = re.search(
        r"\[PERF_SUMMARY\]\s*bursts=(\d+)\s+beats=(\d+)\s+bytes=(\d+)\s+s_cycles=(\d+)\s+"
        r"avg_wr_lat=([\d.]+)\s+avg_rd_lat=([\d.]+)\s+avg_lat=([\d.]+)\s+"
        r"p95_lat=(\d+)\s+p99_lat=(\d+)\s+max_lat=(\d+)\s+thr_bpc=([\d.]+)\s+thr_mbs=([\d.]+)\s+"
        r"max_wr_os=(\d+)\s+max_rd_os=(\d+)\s+ooo_wr=(\d+)\s+ooo_rd=(\d+)", text)
    if pf:
        m["perf"] = {
            "bursts": int(pf.group(1)), "beats": int(pf.group(2)), "bytes": int(pf.group(3)),
            "s_cycles": int(pf.group(4)), "avg_wr_lat": float(pf.group(5)), "avg_rd_lat": float(pf.group(6)),
            "avg_lat": float(pf.group(7)), "p95_lat": int(pf.group(8)), "p99_lat": int(pf.group(9)),
            "max_lat": int(pf.group(10)), "thr_bpc": float(pf.group(11)), "thr_mbs": float(pf.group(12)),
            "max_wr_os": int(pf.group(13)), "max_rd_os": int(pf.group(14)),
            "ooo_wr": int(pf.group(15)), "ooo_rd": int(pf.group(16)),
        }
    cv = re.search(r"\[COV_SUMMARY\]\s*overall=([\d.]+)%", text)
    if cv: m["cov_inst"] = float(cv.group(1))
    return m


def classify_status(rc, txt, mt):
    ok = (rc == 0 and "UVM Report Summary" in txt and mt["uvm_error"] == 0 and mt["uvm_fatal"] == 0 and "AXI4_SVA_FAIL" not in txt)
    if ok: return "PASS"
    if "AXI4_SVA_FAIL" in txt: return "SVA_ERR"
    if "TIMEOUT_ERR" in txt or "WATCHDOG" in txt or "M_TIMEOUT" in txt: return "TIMEOUT_ERR"
    if any(k in txt for k in ("SB_MISMATCH", "SB_WR_DATA", "SB_RD_CDC", "SB_WR_HDR", "SB_RD_HDR", "SB_ID_MISS", "MON_R_ORPHAN", "MON_B_ORPHAN")):
        return "DATA_MISMATCH"
    return "UVM_ERR"


def run_one(bdir, test, seed, n_ops, s_half, m_half, log_dir, fc_dir=None, extra=None, tag=None):
    tag = tag or f"{test}_s{seed}"
    log_file = log_dir / f"{tag}.log"
    args = [
        "snapshot", "-R", "-sv_seed", str(seed),
        "-testplusarg", f'"UVM_TESTNAME={test}"',
        "-testplusarg", f'"SEED={seed}"',
        "-testplusarg", f'"N_OPS={n_ops}"',
        "-testplusarg", f'"S_HALF_NS={s_half}"',
        "-testplusarg", f'"M_HALF_NS={m_half}"',
        "--log", f'"{log_file}"',
    ]
    if fc_dir is not None:
        args.extend(["-cov_db_name", tag, "-cov_db_dir", f'"{str(fc_dir).replace(os.sep, "/")}"'])
    if extra:
        for ea in extra:
            args.extend(["-testplusarg", f'"{ea}"'])
    rc, out, dt = run_xsim_cmd(args, bdir, timeout=240)
    if not log_file.exists():
        log_file.write_text(out, encoding="utf-8", errors="replace")
    txt = log_file.read_text(encoding="utf-8", errors="replace")
    mt = parse_log(txt)
    status = classify_status(rc, txt, mt)
    return {"test": test, "tag": tag, "seed": seed, "n_ops": n_ops, "s_half": s_half, "m_half": m_half,
            "rc": rc, "duration_s": dt, "status": status, "log": str(log_file), "metrics": mt}


def extract_cc(cc_dir, rep_dir, db_name):
    rep_dir.mkdir(parents=True, exist_ok=True)
    run_cmd([
        str(VIVADO_BIN / "xcrg.bat"),
        "-cc_dir", str(cc_dir.resolve()).replace(os.sep, "/"),
        "-cc_db", db_name,
        "-cc_report", str(rep_dir.resolve()).replace(os.sep, "/"),
        "-log", str((rep_dir / "xcrg_cc.log").resolve()).replace(os.sep, "/"),
    ], rep_dir, timeout=120)
    return parse_cc_html(rep_dir / "codeCoverageReport" / "modules.html")


def parse_cc_html(mod_html):
    modules = {}
    if mod_html.exists():
        ht = mod_html.read_text(encoding="utf-8", errors="replace")
        for r in re.findall(r"<tr[^>]*>(.*?)</tr>", ht, re.S):
            cells = [re.sub(r"<[^>]+>", "", c).strip() for c in re.findall(r"<t[hd][^>]*>(.*?)</t[hd]>", r, re.S)]
            if len(cells) >= 8 and any(cells[1].startswith(p) for p in ("cdc_async_fifo", "axi_cdc")):
                modules[cells[1]] = {
                    "statement": float(cells[4]), "branch": float(cells[5]),
                    "condition": float(cells[6]), "toggle": float(cells[7]),
                }
    return {"html": str(mod_html) if mod_html.exists() else "", "modules": modules}


def parse_fc_batch_reports(rep_dir, num_dbs=0):
    reports = sorted(rep_dir.glob("r_b*/functionalCoverageReport/xcrg_func_cov_report.txt"))
    if not reports:
        single = rep_dir / "functionalCoverageReport" / "xcrg_func_cov_report.txt"
        if single.exists():
            reports = [single]
    if not reports:
        return {"rc": 1, "dbs": num_dbs, "batches": 0, "overall_pct": 0.0, "items": {}}
    expected = {}
    uncovered_sets = {}
    for rp in reports:
        txt = rp.read_text(encoding="utf-8", errors="replace")
        for line in txt.splitlines():
            if ("_cp_" in line or "_cx_" in line) and "Table tag" not in line and "Cover Point Table" not in line:
                toks = [t.strip() for t in line.split(",")]
                if len(toks) >= 6:
                    try: expected[toks[0]] = int(toks[2])
                    except ValueError: pass
        cur_name, in_uncov = None, False
        batch_uncov = defaultdict(set)
        for raw in txt.splitlines():
            s = raw.strip()
            m_tag = re.search(r"Table tag\s*:\s*,\s*.*?\.(?:cg_axi4_)?(cp_\w+|cx_\w+)", s)
            if m_tag: cur_name, in_uncov = m_tag.group(1), False; continue
            if cur_name and s.startswith("Uncovered bins"): in_uncov = True; continue
            if in_uncov:
                if not s or s.startswith(("Covered bins", "Table tag", "Summary")): in_uncov = False; continue
                if s.startswith("Name,"): continue
                bk = s.split(",", 1)[0].strip()
                if bk: batch_uncov[cur_name].add(bk)
        for nm in expected:
            bset = batch_uncov.get(nm, set())
            if nm not in uncovered_sets: uncovered_sets[nm] = set(bset)
            else: uncovered_sets[nm] &= bset
    items = {nm: round(100.0 * (ec - len(uncovered_sets.get(nm, set()))) / ec, 4) for nm, ec in expected.items() if ec > 0}
    overall = round(sum(items.values()) / max(len(items), 1), 4) if items else 0.0
    return {"rc": 0, "dbs": num_dbs, "batches": len(reports), "overall_pct": overall, "items": items}


def extract_fc_batched(fc_dir, rep_dir):
    rep_dir.mkdir(parents=True, exist_ok=True)
    covdb = fc_dir / "xsim.covdb"
    names = sorted(p.name for p in covdb.iterdir() if p.is_dir()) if covdb.exists() else []
    if not names:
        return {"rc": 1, "dbs": 0, "batches": 0, "overall_pct": 0.0, "items": {}}
    fc_posix = str(fc_dir.resolve()).replace(os.sep, "/")
    batch_size = 30
    if len(names) > batch_size:
        for bi in range(0, len(names), batch_size):
            ch = names[bi:bi + batch_size]
            bname = f"b{bi // batch_size}"
            bdir = (rep_dir / bname).resolve()
            rdir = (rep_dir / f"r_{bname}").resolve()
            cmd = [str(VIVADO_BIN / "xcrg.bat")]
            for n in ch:
                cmd.extend(["-cov_db_dir", fc_posix, "-cov_db_name", n])
            cmd.extend(["-merge_dir", str(bdir).replace(os.sep, "/"), "-merge_db_name", bname,
                        "-report_dir", str(rdir).replace(os.sep, "/"), "-report_format", "text",
                        "-log", str((rep_dir / f"{bname}.log").resolve()).replace(os.sep, "/")])
            run_cmd(cmd, rep_dir, timeout=180)
        return parse_fc_batch_reports(rep_dir, num_dbs=len(names))
    cmd = [str(VIVADO_BIN / "xcrg.bat")]
    for n in names:
        cmd.extend(["-cov_db_dir", fc_posix, "-cov_db_name", n])
    cmd.extend(["-merge_dir", str((rep_dir / "merged").resolve()).replace(os.sep, "/"), "-merge_db_name", "merged_fc",
                "-report_dir", str(rep_dir.resolve()).replace(os.sep, "/"), "-report_format", "text",
                "-log", str((rep_dir / "xcrg_fc.log").resolve()).replace(os.sep, "/")])
    rc, _, _ = run_cmd(cmd, rep_dir, timeout=180)
    res = parse_fc_batch_reports(rep_dir, num_dbs=len(names))
    res["rc"] = rc
    return res


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--sim", choices=["xsim", "vcs"], default="xsim")
    ap.add_argument("--suite", choices=["smoke", "full"], default="full")
    ap.add_argument("--skip-build", action="store_true")
    ap.add_argument("--no-faults", action="store_true")
    ap.add_argument("--parse-only", action="store_true")
    ap.add_argument("--out", default=str(ROOT / "runs" / "full_regression"))
    args = ap.parse_args()

    if args.sim == "vcs":
        sys.exit(subprocess.call(["bash", str(ROOT / "scripts" / "run_vcs.sh")]))

    out_dir = Path(args.out).resolve()
    logs_dir, rep_dir, fc_dir = out_dir / "logs", out_dir / "reports", out_dir / "fc"
    t0 = time.time()

    def build_jobs():
        jobs = [(t, 17, nops, sh, mh, t) for t, sh, mh, nops in DIRECTED_TESTS]
        if args.suite == "full":
            ratios = [(5.0, 10.0), (5.0, 6.849), (10.0, 5.0)]
            for idx, seed in enumerate(range(101, 161)):
                sh, mh = ratios[idx % 3]
                jobs.append(("random_test", seed, 40, sh, mh, f"rand_s{seed}"))
        return jobs

    if args.parse_only:
        jobs = build_jobs()
        results = []
        for test, seed, nops, sh, mh, tag in jobs:
            lf = logs_dir / f"{tag}.log"
            txt = lf.read_text(encoding="utf-8", errors="replace") if lf.exists() else ""
            mt = parse_log(txt)
            st = classify_status(0 if lf.exists() else 1, txt, mt)
            results.append({"test": test, "tag": tag, "seed": seed, "n_ops": nops, "s_half": sh, "m_half": mh,
                            "rc": 0 if st == "PASS" else 1, "duration_s": 0.0, "status": st, "log": str(lf), "metrics": mt})
        plog = logs_dir / "width_4cfg.log"
        ptxt = plog.read_text(encoding="utf-8", errors="replace") if plog.exists() else ""
        width_cfgs = [{"cfg": m.group(1), "S_DW": int(m.group(2)), "M_DW": int(m.group(3)),
                       "checked": int(m.group(4)), "errors": int(m.group(5)), "status": m.group(6)}
                      for m in re.finditer(r"\[WIDTH_RESULT\]\s*cfg=(\S+)\s+S_DW=(\d+)\s+M_DW=(\d+)\s+checked=(\d+)\s+errors=(\d+)\s+status=(\S+)", ptxt)]
        fault_res = []
        for fname, (_, rep, ftest, det, pat, minh) in FAULT_VARIANTS.items():
            lf = logs_dir / f"{fname}.log"
            if not lf.exists(): continue
            ftxt = lf.read_text(encoding="utf-8", errors="replace")
            mt = parse_log(ftxt)
            st = classify_status(0, ftxt, mt)
            hits = len(re.findall(pat, ftxt))
            det_ok = (st != "PASS") and (hits >= minh)
            fault_res.append({"fault": fname, "rtl": rep, "test": ftest, "detector": det, "pattern_hits": hits,
                              "status": "FAULT_DETECTED" if det_ok else "MISSED", "sim_status": st, "log": str(lf)})
        cc_data = parse_cc_html(rep_dir / "cc_axi4" / "codeCoverageReport" / "modules.html")
        covdb = fc_dir / "xsim.covdb"
        ndbs = len([p for p in covdb.iterdir() if p.is_dir()]) if covdb.exists() else 0
        fc_data = parse_fc_batch_reports(rep_dir / "fc_axi4", num_dbs=ndbs)
    else:
        if args.skip_build and out_dir.exists():
            for d in (logs_dir, rep_dir, fc_dir):
                if d.exists(): shutil.rmtree(d, ignore_errors=True)
        else:
            if out_dir.exists(): shutil.rmtree(out_dir, ignore_errors=True)
            out_dir.mkdir(parents=True, exist_ok=True)
        for d in (logs_dir, rep_dir, fc_dir):
            d.mkdir(parents=True, exist_ok=True)

        print(f"[INFO] Output dir: {out_dir} (suite={args.suite}, skip_build={args.skip_build}, no_faults={args.no_faults})", flush=True)
        b_main = out_dir / "build" / "axi4"
        if not (args.skip_build and (b_main / "xsim.dir" / "snapshot").exists()):
            print("[BUILD] axi4 (with sbct code coverage)...", flush=True)
            ok, msg, dt = compile_xsim("axi4", RTL_CDC + TB_SRCS, b_main, enable_cc=True)
            if not ok: print(f"[ERROR] axi4 compile failed:\n{msg}", flush=True); sys.exit(1)
            print(f"  OK ({dt}s)", flush=True)
        else:
            print("[BUILD] axi4 (reused)", flush=True)

        b_width = out_dir / "build" / "width"
        if not (args.skip_build and (b_width / "xsim.dir" / "snapshot").exists()):
            print("[BUILD] width (4 cross-width configs)...", flush=True)
            ok, msg, dt = compile_xsim("width", RTL_FULL + ["tb/axi4_bridge_width_tb.sv"], b_width, enable_cc=False, top="axi4_bridge_width_tb")
            if not ok: print(f"[ERROR] width compile failed:\n{msg}", flush=True); sys.exit(1)
            print(f"  OK ({dt}s)", flush=True)
        else:
            print("[BUILD] width (reused)", flush=True)

        if not args.no_faults:
            for fname, (tgt, rep, _, _, _, _) in FAULT_VARIANTS.items():
                bf = out_dir / "build" / fname
                if not (args.skip_build and (bf / "xsim.dir" / "snapshot").exists()):
                    print(f"[BUILD] {fname}...", flush=True)
                    frtl = [rep if f == tgt else f for f in RTL_CDC]
                    ok, msg, dt = compile_xsim(fname, frtl + TB_SRCS, bf, enable_cc=False)
                    if not ok: print(f"[ERROR] {fname} compile failed:\n{msg}", flush=True); sys.exit(1)
                    print(f"  OK ({dt}s)", flush=True)
                else:
                    print(f"[BUILD] {fname} (reused)", flush=True)

        jobs = build_jobs()
        print(f"[RUN] Executing {len(jobs)} UVM jobs sequentially...", flush=True)
        results = []
        for idx, (test, seed, nops, sh, mh, tag) in enumerate(jobs, 1):
            r = run_one(b_main, test, seed, nops, sh, mh, logs_dir, fc_dir=fc_dir, tag=tag)
            results.append(r)
            if idx == 1 or idx % 10 == 0 or idx == len(jobs) or r["status"] != "PASS":
                print(f"  [{idx}/{len(jobs)}] {tag} -> {r['status']} ({r['duration_s']}s)", flush=True)

        print("[RUN] Cascaded 4-width async bridge TB...", flush=True)
        plog = logs_dir / "width_4cfg.log"
        rc, pout, _ = run_xsim_cmd(["snapshot", "-R", "--log", f'"{plog}"'], b_width, timeout=180)
        if not plog.exists(): plog.write_text(pout, encoding="utf-8", errors="replace")
        ptxt = plog.read_text(encoding="utf-8", errors="replace")
        width_cfgs = [{"cfg": m.group(1), "S_DW": int(m.group(2)), "M_DW": int(m.group(3)),
                       "checked": int(m.group(4)), "errors": int(m.group(5)), "status": m.group(6)}
                      for m in re.finditer(r"\[WIDTH_RESULT\]\s*cfg=(\S+)\s+S_DW=(\d+)\s+M_DW=(\d+)\s+checked=(\d+)\s+errors=(\d+)\s+status=(\S+)", ptxt)]

        fault_res = []
        if not args.no_faults:
            print("[RUN] 5-type fault injection suite...", flush=True)
            for fname, (_, rep, ftest, det, pat, minh) in FAULT_VARIANTS.items():
                extra = ["WATCHDOG_NS=40000"] if fname in ("fault_hang", "fault_wlast_drop") else None
                r = run_one(out_dir / "build" / fname, ftest, 17, 0, 5.0, 10.0, logs_dir, extra=extra, tag=fname)
                ftxt = Path(r["log"]).read_text(encoding="utf-8", errors="replace")
                hits = len(re.findall(pat, ftxt))
                det_ok = (r["status"] != "PASS") and (hits >= minh)
                print(f"  [{fname}] sim={r['status']} hits={hits} -> {'FAULT_DETECTED' if det_ok else 'MISSED'}", flush=True)
                fault_res.append({"fault": fname, "rtl": rep, "test": ftest, "detector": det, "pattern_hits": hits,
                                  "status": "FAULT_DETECTED" if det_ok else "MISSED", "sim_status": r["status"], "log": r["log"]})

        print("[COV] Extracting xcrg code & merged functional coverage...", flush=True)
        cc_data = extract_cc(b_main / "cc_dir", rep_dir / "cc_axi4", "axi4_cc")
        fc_data = extract_fc_batched(fc_dir, rep_dir / "fc_axi4")

    sva_tot = defaultdict(lambda: {"hits": 0, "fails": 0})
    perf_wait, perf_clk = {}, {}
    tot_wb = tot_rb = tot_bt = tot_chk = tot_mm = seeds = ooo_wr = ooo_rd = 0
    max_wr_os = max_rd_os = 0
    distinct, fails = set(), []
    for r in results:
        mt = r["metrics"]
        tot_wb += mt["wr_bursts"]; tot_rb += mt["rd_bursts"]; tot_bt += mt["total_beats"]
        tot_chk += mt["checked"]; tot_mm += mt["mismatches"]
        if r["test"] == "random_test" and r["seed"] >= 100: seeds += 1
        distinct.add(r["test"])
        if r["status"] != "PASS": fails.append({"tag": r["tag"], "status": r["status"], "log": r["log"]})
        for sid, sd in mt["sva"].items():
            sva_tot[sid]["hits"] += sd["hits"]; sva_tot[sid]["fails"] += sd["fails"]
        if mt["perf"]:
            ooo_wr += mt["perf"]["ooo_wr"]; ooo_rd += mt["perf"]["ooo_rd"]
            max_wr_os = max(max_wr_os, mt["perf"]["max_wr_os"])
            max_rd_os = max(max_rd_os, mt["perf"]["max_rd_os"])
        if r["test"].startswith("perf_") and mt["perf"]:
            perf_wait[r["test"]] = mt["perf"]
        if r["test"].startswith("cdc_") and mt["perf"]:
            perf_clk[r["test"]] = {**mt["perf"], "s_half_ns": r["s_half"], "m_half_ns": r["m_half"]}

    total_runs = len(results)
    total_pass = total_runs - len(fails)
    f_det = sum(1 for f in fault_res if f["status"] == "FAULT_DETECTED")
    w_ok = sum(1 for c in width_cfgs if c["status"] == "PASS")
    elapsed_s = round(time.time() - t0, 2)

    summary = {
        "timestamp": time.strftime("%Y-%m-%d %H:%M:%S"),
        "simulator": "Vivado Simulator 2025.2 (XSim)",
        "mode": "parse_only" if args.parse_only else "full_run",
        ("parse_duration_s" if args.parse_only else "duration_s"): elapsed_s,
        "totals": {
            "distinct_uvm_tests": len(distinct),
            "total_uvm_runs": total_runs,
            "total_pass": total_pass,
            "total_fail": len(fails),
            "pass_rate_pct": round(100.0 * total_pass / max(total_runs, 1), 2),
            "random_seeds": seeds,
            "wr_bursts": tot_wb,
            "rd_bursts": tot_rb,
            "wide_bursts_checked": tot_chk,
            "total_beats": tot_bt,
            "mismatches": tot_mm,
            "max_wr_outstanding_observed": max_wr_os,
            "max_rd_outstanding_observed": max_rd_os,
            "ooo_wr_completions": ooo_wr,
            "ooo_rd_completions": ooo_rd,
            "width_configs_total": len(width_cfgs),
            "width_configs_passed": w_ok,
            "faults_total": len(fault_res),
            "faults_detected": f_det,
            "sva_total": len(sva_tot),
            "sva_triggered": sum(1 for v in sva_tot.values() if v["hits"] > 0),
            "sva_fails": sum(v["fails"] for v in sva_tot.values()),
        },
        "sva_totals": dict(sorted(sva_tot.items())),
        "perf_by_wait": perf_wait,
        "perf_by_clock_ratio": perf_clk,
        "code_coverage_xcrg": cc_data,
        "func_coverage_xcrg": fc_data,
        "width_configs": width_cfgs,
        "fault_injection": fault_res,
        "failures": fails,
    }
    (out_dir / "regression_results.json").write_text(json.dumps(summary, indent=2, ensure_ascii=False), encoding="utf-8")

    dur_line = f"- Summary Parse Duration: {elapsed_s} s" if args.parse_only else f"- Simulation Duration: {elapsed_s} s"
    md = [
        "# AXI4 Gray-Code Async FIFO CDC Regression Summary",
        f"- Simulator: {summary['simulator']}",
        dur_line,
        f"- Distinct UVM Tests: {len(distinct)} | Total Runs: {total_runs} (PASS={total_pass}, FAIL={len(fails)}, {summary['totals']['pass_rate_pct']}%)",
        f"- Random Seeds: {seeds}",
        f"- Wide Bursts Checked: {tot_chk} (WR={tot_wb}, RD={tot_rb}, Beats={tot_bt}, Mismatches={tot_mm})",
        f"- Max Outstanding: WR={max_wr_os}, RD={max_rd_os} | OOO Completions: WR={ooo_wr}, RD={ooo_rd}",
        f"- Cross-Width Configs: {w_ok}/{len(width_cfgs)}",
        f"- Fault Injections Detected: {f_det}/{len(fault_res)}",
        f"- SVA Checkpoints: {summary['totals']['sva_triggered']}/{summary['totals']['sva_total']} triggered, {summary['totals']['sva_fails']} fails",
        f"- Merged Functional Coverage (xcrg): {fc_data.get('overall_pct', 0)}%",
    ]
    (out_dir / "summary.md").write_text("\n".join(md) + "\n", encoding="utf-8")
    print("\n".join(md), flush=True)
    if fails or (not args.no_faults and f_det != len(fault_res)) or w_ok != len(width_cfgs):
        sys.exit(1)
    print("[SUCCESS] AXI4 CDC regression passed 100%!", flush=True)


if __name__ == "__main__":
    main()
