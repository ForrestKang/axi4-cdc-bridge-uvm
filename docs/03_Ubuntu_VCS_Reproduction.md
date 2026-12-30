# Ubuntu Linux VCS / Verdi / URG 复现指南

> **状态声明**：本项目在 Windows Vivado Simulator 2025.2 (XSim) 上完成全部实测与覆盖率收敛。`Makefile` 与 `scripts/run_vcs.sh` 已针对 Ubuntu Linux + Synopsys VCS / Verdi / URG 编写并保留统一接口，但**尚未在 Linux VCS 环境下实际执行**；迁移至具备 VCS License 的 Linux 主机后请按如下步骤运行并记录实测覆盖率。

## 1. 环境要求

- Ubuntu 20.04 / 22.04 LTS（x86_64）
- Synopsys VCS（支持 `-sverilog -ntb_opts uvm-1.2`）
- Synopsys URG（覆盖率报告生成）
- 可选：Verdi（波形调试，`-debug_access+all` 已默认开启）

## 2. 一键回归命令

```bash
# 方式一：使用 Makefile（默认 SIM=vcs）
make SIM=vcs regress

# 方式二：直接运行脚本
OUT_DIR=./runs/vcs_out bash scripts/run_vcs.sh
```

`scripts/run_vcs.sh` 会：
1. 编译 `rtl/cdc_async_fifo.v`、`rtl/axi_cdc.v` 与全部 `tb/` 文件（开启 `-cm line+cond+fsm+tgl+branch`）；
2. 顺序运行 25 个定向/专项 UVM 用例（含 `5/10`、`5/6.849`、`10/5`、`5/5.155` 四组异步时钟比），检查 `UVM_ERROR : 0` 与无 `AXI4_SVA_FAIL`；
3. 若 `urg` 可用，自动合并生成 `urg_report`（HTML + 文本报告）。

## 3. 单用例运行与级联跨位宽 TB

```bash
# 单独编译与运行指定用例/随机种子
make SIM=vcs compile
make SIM=vcs run TEST=ooo_multi_id_rd_test SEED=42

# 运行 4 组级联跨位宽异步桥接器 TB（64→32, 32→16, 32→64, 64→8）
make SIM=vcs width

# 仅生成 URG 覆盖率报告
make SIM=vcs cov
```

## 4. 说明

- 在 Linux VCS 上可直接对比 `xcrg` 与 `urg` 的 Condition/Branch/Toggle 统计差异，并将 `urg` 输出作为独立的 Linux VCS 实测结果补充，切勿与 Windows XSim 实测数据混淆。
