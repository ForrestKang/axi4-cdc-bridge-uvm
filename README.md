# AXI4 异步 CDC（格雷码异步 FIFO）与跨位宽桥接器 UVM 1.2 验证平台

本项目在 MIT 开源仓库 `verilog-axi`（Alex Forencich）基础上进行功能扩展与模块级 UVM 1.2 验证：上游仓库仅提供单时钟 `axi_adapter` 与 4 相握手 AXI4-Lite `axil_cdc`，缺乏全功能 AXI4 异步跨时钟域桥。本项目新增可综合 5 通道格雷码异步 FIFO 桥 `axi_cdc`，并与未修改的原版 MIT `axi_adapter` 级联构成双域跨位宽桥接器 `axi_cdc_bridge_top`。

> **仿真环境声明**：本仓库所有实测数字均来自 **Windows Vivado Simulator 2025.2 (XSim) + `xcrg`** 全量回归（汇总见 [`docs/regression_results.json`](docs/regression_results.json)）。`Makefile` 与 `scripts/run_vcs.sh` 已按 Ubuntu VCS/Verdi/URG 流程备妥并完成语法检查，但**未在本 Windows 宿主机实跑 VCS**。

---

## 一、系统架构

```text
  s_clk domain (Master / Source)                  m_clk domain (Slave / Dest)
  ==============================                  ===========================
  +---------------+    +-----------------------------------------+    +----------------+
  | axi4_m_agent  |    |            axi_cdc (5x FIFO)            |    |  axi4_s_agent  |
  | Active/Passive|===>| AW FIFO (16x49b)  s_clk -> m_clk        |===>| Reactive Slave |
  | Multi-OS (8)  |===>| W  FIFO (32x37b)  s_clk -> m_clk        |===>| Indep. 5-ch    |
  | Legal-Stall   |<===| B  FIFO (16x6b)   m_clk -> s_clk        |<===| wait & OOO     |
  | Watchdog      |===>| AR FIFO (16x49b)  s_clk -> m_clk        |===>| same-ID FIFO   |
  |               |<===| R  FIFO (32x39b)  m_clk -> s_clk        |<===|                |
  +-------+-------+    +--------------------+--------------------+    +--------+-------+
          |  ap                             |  internal pointers               |  ap
          v                                 v                                  v
  +---------------+               +-------------------+               +----------------+
  | axi4_proto_sva|               | axi4_gray_cdc_sva |               | axi4_proto_sva |
  | TAG="S" (14)  |               | GRAY_01..10 (10)  |               | TAG="M" (14)   |
  +---------------+               +-------------------+               +----------------+
          \                                                                    /
           +-----> axi4_scoreboard (per-ID OOO + byte ref_mem) <--------------+
           +-----> axi4_cov (9 coverpoints + 3 crosses = 12 items)
           +-----> axi4_perf (avg / P95 / P99 / max lat, MB/s, max OS, OOO cnt)

  Cascaded Cross-Width Bridge (tb/axi4_bridge_width_tb.sv):
    s_clk (S_DW) --[axi_cdc]--> m_clk (S_DW) --[unmodified MIT axi_adapter]--> m_clk (M_DW)
```

### RTL 归属与完整性校验

| 文件 | 来源 | 说明 |
|---|---|---|
| `rtl/COPYING`、`rtl/axi_adapter.v`、`axi_adapter_wr.v`、`axi_adapter_rd.v` | 上游 MIT `verilog-axi`（未修改） | 由 [`SHA256SUMS`](SHA256SUMS) 锁定，校验 **4/4 OK** |
| `rtl/cdc_async_fifo.v` | 本项目新增（可综合） | Cliff Cummings 格雷码异步 FIFO，2-FF `ASYNC_REG` 同步链，寄存输出级支持 1 beat/cycle 流式传输 |
| `rtl/axi_cdc.v` | 本项目新增（可综合） | 5 通道独立 `cdc_async_fifo`，支持 INCR/WRAP/FIXED Burst、Multi-Outstanding 与异 ID 乱序 |
| `rtl/axi_cdc_bridge_top.v` | 本项目新增（可综合） | `axi_cdc` 与原版 `axi_adapter`（`FORWARD_ID=1`）级联双域跨位宽桥接器 |

---

## 二、全量回归实测结果（Vivado 2025.2 XSim）

以下指标均直接来自 [`docs/regression_results.json`](docs/regression_results.json)（总仿真耗时 `1272.06 s`）：

| 指标 | 实测结果 | 说明 |
|---|---|---|
| 独立 UVM 测试用例 | **26 个** | 25 个定向/专项用例 + 1 个参数化约束随机用例 `random_test` |
| 全量回归运行次数 | **86 / 86 PASS (100.0%)** | 26 个用例 + 60 个随机种子（`101..160`，轮询 3 组异步时钟比） |
| 宽端 Burst 核验量 | **3,958 笔（WR=2,707 / RD=1,251）** | 累计 **22,180 拍（beats）**，Scoreboard **`0` mismatch** |
| 并发与乱序观测 | **max_wr_os=8, max_rd_os=8** | 真实异 ID 乱序完成：**WR=2,233 笔，RD=929 笔** |
| 级联跨位宽异步回归 | **4 / 4 PASS** | `64→32`、`32→16`、`32→64`、`64→8`（`100 MHz ↔ ~73 MHz`），共 `60` 次读拍检查 `0` error |
| SVA 断言 | **32 / 38 触发，0 fail** | 6 个 0-hit 项为 `max_outstanding=8 < AW/AR/B FIFO depth=16` 下的架构预留（详见报告） |
| 功能覆盖率（`xcrg` 合并） | **100.0%（12/12 项，42/42 bins）** | 86 个覆盖库分 3 批合并并精确求 bin 并集 |
| 代码覆盖率（`xcrg` `sbct`） | `cdc_async_fifo` Statement **93.55%** / Branch **88.89%** | 未覆盖 2 条语句为静态参数保护 `if (ADDR_BITS < 2)` 内的 `$error`/`$finish`，运行时语句 **100%**；`u_w_fifo` Toggle **96.07%** |
| 单点故障注入检出 | **5 / 5 `FAULT_DETECTED`** | 覆盖格雷码多比特翻转、FIFO 溢出、RID 损坏、WLAST 丢失与 B 通道挂死 |

---

## 三、架构性能对比：格雷码异步 FIFO vs 4 相握手 CDC

在相同 `s_clk = 100 MHz`、`m_clk = 50 MHz`、32-bit 数据位宽条件下，对比本项目（`axi_cdc` 5 通道格雷码异步 FIFO，Multi-Outstanding=8）与前期 `axil-cdc-bridge-uvm` 基线（`axil_cdc` 4 相握手单笔阻塞传输）的吞吐实测：

| 负载场景 | 4 相握手 `axil_cdc` 基线（实测） | 格雷码 FIFO `axi_cdc`（实测） | 吞吐提升倍率 |
|---|---:|---:|---:|
| 无反压（`100→50 MHz`） | `9.28 MB/s`（`0.0928 B/cyc`） | **`189.72 MB/s`**（`1.8972 B/cyc`） | **20.4×** |
| 轻度反压（`100→50 MHz`） | `6.60 MB/s`（`0.0660 B/cyc`） | **`98.87 MB/s`**（`0.9887 B/cyc`） | **15.0×** |
| 重度反压（`100→50 MHz`） | `1.73 MB/s`（`0.0173 B/cyc`） | **`36.19 MB/s`**（`0.3619 B/cyc`） | **20.9×** |

在 `100→50 MHz` 无反压下，`axi_cdc` 达到从机 50 MHz 理论峰值（`200 MB/s`）的 **94.9%**；在 `50→100 MHz`（`cdc_slow_to_fast_test`）下达到源端 `3.7926 B/cycle`（32-bit 峰值 `4 B/cycle` 的 **94.8%**）。

> **说明**：两套基线的事务粒度不同（AXI4-Lite 单笔 4 B vs AXI4 16-beat Burst），上述吞吐对比用于量化「4 相阻塞握手」与「格雷码 FIFO 流式 Burst + Multi-Outstanding」两类 CDC 架构的端到端带宽差异。

---

## 四、随机回归捕获的验证平台缺陷（真实闭环）

首轮 60 种子全量回归检出 **12 个种子 / 15 处 `SB_MISMATCH`**（同时 `SB_WR_DATA`/`SB_RD_CDC`/`SB_ID_MISS` 均为 `0`，确认 DUT `axi_cdc` 无数据损坏）。通过 `rand_s114` 写轨迹定位到两处验证平台问题：

1. **`axi4_s_driver::run_w_ch()` 吞拍缺陷**：上一笔 Burst 的 `wlast` 握手使 `aw_q` 清空且随机等待周期 `cd == 0` 时，`wready` 未立即拉低，导致下一笔 Burst 的 `beat 0` 若先于 `AW` 抵达从机侧，会被 `wvalid && wready` 提前弹出丢弃，后续拍错位 1 拍写入。修复：`if (cd > 0 || aw_q.size() == 0) vif.wready <= 1'b0;`。
2. **`axi4_random_seq` 槽位回绕 WAW 碰撞**：`i % 32` 在 `n_ops=40` 且 `ooo_enable=1` 下会让 `i=0..7` 与 `i=32..39` 跨 ID 覆盖同址，导致 Scoreboard 按 B 返回乱序更新 `ref_mem` 与从机 W 写入序不一致。修复：改为独立槽位 `16'h3000 + i * 16'h40`。

修复后先复测 12 个曾失败种子（**12/12 PASS**），再重跑完整 86 次回归获得 **86/86 PASS（0 mismatch）**。

---

## 五、故障注入检出结果（5/5）

| 故障变体 | 注入缺陷 | 触发用例 | 检出机制 | 仿真状态 | 命中数 | 结论 |
|---|---|---|---|---|---:|---|
| `fault_gray_multibit` | `bin2gray = b`（二进制指针直接跨域） | `smoke_test` | `GRAY_01/08` | `SVA_ERR` | 78 | `FAULT_DETECTED` |
| `fault_fifo_overflow` | `s_ready = !s_rst`（旁路 `fifo_full`） | `fifo_full_empty_stress_test` | `GRAY_05/09/SB` | `SVA_ERR` | 110 | `FAULT_DETECTED` |
| `fault_id_corrupt` | 翻转 `s_axi_rid[0]` | `smoke_test` | Scoreboard/MON | `DATA_MISMATCH` | 5 | `FAULT_DETECTED` |
| `fault_wlast_drop` | 强制 `m_axi_wlast = 1'b0` | `smoke_test` | `M_SVA_14/M_TO` | `SVA_ERR` | 5 | `FAULT_DETECTED` |
| `fault_hang` | 强制 `s_axi_bvalid = 1'b0` | `smoke_test` | Watchdog/`M_TO` | `TIMEOUT_ERR` | 4 | `FAULT_DETECTED` |

---

## 六、快速复现

```powershell
# 1. 校验上游未修改 MIT 文件完整性
python -c "import hashlib, pathlib; [print(f, 'OK' if hashlib.sha256(pathlib.Path(f).read_bytes()).hexdigest()==h else 'FAIL') for l in pathlib.Path('SHA256SUMS').read_text().splitlines() if l.strip() for h,f in [l.split()]]"

# 2. Windows Vivado 2025.2 XSim 全量回归（86 runs + 4 width + 5 faults + xcrg）
python scripts/run_regression.py --sim xsim --suite full --out runs/full_regression

# 3. 仅跑冒烟回归（26 tests + 4 width，跳过故障注入）
python scripts/run_regression.py --sim xsim --suite smoke --no-faults --out runs/smoke
```

Ubuntu VCS/Verdi/URG 复现步骤见 [`docs/03_Ubuntu_VCS_Reproduction.md`](docs/03_Ubuntu_VCS_Reproduction.md)。

## 七、文档索引

- [`docs/01_Verification_Plan_and_Test_Points.md`](docs/01_Verification_Plan_and_Test_Points.md)：验证计划、测试点矩阵与 UVM/Scoreboard 设计
- [`docs/02_SVA_Coverage_Performance_Report.md`](docs/02_SVA_Coverage_Performance_Report.md)：38 条 SVA 详情、功能/代码覆盖率与性能分析报告
- [`docs/03_Ubuntu_VCS_Reproduction.md`](docs/03_Ubuntu_VCS_Reproduction.md)：Ubuntu Linux VCS/Verdi/URG 迁移复现指南
- [`docs/regression_results.json`](docs/regression_results.json)：全量回归脱敏结构化实测数据
