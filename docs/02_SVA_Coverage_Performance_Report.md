# SVA 断言、覆盖率与性能实测报告

> 所有数值均直接提取自 [`docs/regression_results.json`](regression_results.json)（Windows Vivado Simulator 2025.2 XSim 全量 86 次回归，总耗时 `1272.06 s`）。

## 1. 全量回归汇总

- **UVM 回归**：`26` 个独立用例，`86 / 86 PASS (100.0%)`（26 定向/专项 + 60 随机种子 `101..160`）
- **宽端 Burst 核验**：`3,958` 笔（`WR=2,707`, `RD=1,251`），累计 `22,180` 拍，`0` mismatch
- **并发与乱序**：`max_wr_os=8`, `max_rd_os=8`, `ooo_wr=2,233`, `ooo_rd=929`
- **跨位宽级联**：`4 / 4 PASS`（`w32_to_64`, `w64_to_32`, `w32_to_16`, `w64_to_8`，各 `15` 次读拍检查 `0` error）
- **故障注入**：`5 / 5 FAULT_DETECTED`

## 2. 38 条 SVA 断言实测统计（32/38 触发，0 fail）

### 2.1 Gray-Code 异步 FIFO 专项断言（10/10 触发，0 fail）

| 断言 ID | 检查内容 | 触发次数 (`hits`) | 失败次数 (`fails`) |
|---|---|---:|---:|
| `GRAY_01` | `s_clk` 域 `aw/w/ar` `wr_gray` 每次跳变仅 1 bit | 16,173 | 0 |
| `GRAY_02` | `m_clk` 域 `aw/w/ar` `rd_gray` 每次跳变仅 1 bit | 17,416 | 0 |
| `GRAY_03` | `m_clk` 域 `b/r` `wr_gray` 每次跳变仅 1 bit | 10,197 | 0 |
| `GRAY_04` | `s_clk` 域 `b/r` `rd_gray` 每次跳变仅 1 bit | 10,197 | 0 |
| `GRAY_05` | 双域全部 5 个 FIFO 严禁满写（overflow） | 164,217 | 0 |
| `GRAY_06` | 双域全部 5 个 FIFO 严禁空读（underflow） | 164,217 | 0 |
| `GRAY_07` | 2-FF 同步后的格雷码指针无 X/Z | 164,217 | 0 |
| `GRAY_08` | 写域 `wr_gray == bin2gray(wr_bin)` | 164,217 | 0 |
| `GRAY_09` | 任一 FIFO 满态时 `s_ready` 必须为 0 | 8,353 | 0 |
| `GRAY_10` | 寄存输出级 `m_valid && !m_ready` 下保持 `m_valid` | 22,359 | 0 |

### 2.2 AXI4 双端协议断言（`S` 端 10/14 触发，`M` 端 12/14 触发，0 fail）

| 检查项 | 含义 | `S_SVA` (`s_clk`) hits | `M_SVA` (`m_clk`) hits | fails |
|---|---|---:|---:|---:|
| `SVA_01` | `AWVALID` 等待期间保持有效 | 0 | 441 | 0 |
| `SVA_02` | `AW` 载荷等待期间保持稳定 | 0 | 441 | 0 |
| `SVA_03` | `WVALID` 等待期间保持有效 | 7,891 | 21,523 | 0 |
| `SVA_04` | `W` 载荷等待期间保持稳定 | 7,891 | 21,523 | 0 |
| `SVA_05` | `BVALID` 等待期间保持有效 | 63 | 0 | 0 |
| `SVA_06` | `B` 载荷等待期间保持稳定 | 63 | 0 | 0 |
| `SVA_07` | `ARVALID` 等待期间保持有效 | 0 | 408 | 0 |
| `SVA_08` | `AR` 载荷等待期间保持稳定 | 0 | 408 | 0 |
| `SVA_09` | `RVALID` 等待期间保持有效 | 171 | 303 | 0 |
| `SVA_10` | `R` 载荷等待期间保持稳定 | 171 | 303 | 0 |
| `SVA_11` | 复位持续期间 5 通道 `VALID` 全低 | 681 | 584 | 0 |
| `SVA_12` | `BVALID`/`RVALID` 有效期间响应与数据无 X/Z | 10,431 | 10,500 | 0 |
| `SVA_13` | `INCR` Burst 不跨越 4 KB 地址边界 | 3,959 | 3,958 | 0 |
| `SVA_14` | `WLAST`/`RLAST` 与 `awlen`/`arlen` 拍数严格一致 | 3,958 | 3,958 | 0 |

**6 个 0-hit 项的架构原因说明（不粉饰分母）**：
- `S_SVA_01/02`、`S_SVA_07/08`（`s_clk` 端 `AW`/`AR` 等待）：`u_aw_fifo` 与 `u_ar_fifo` 深度均为 `16`，当前验证配置 `max_outstanding = 8 < 16`，因此 `s_axi_awready`/`s_axi_arready` 在正常传输中无需拉低反压。
- `M_SVA_05/06`（`m_clk` 端 `B` 等待）：`u_b_fifo` 深度为 `16 > max_outstanding = 8`，`m_axi_bready` 始终可接收响应。
- 若后续验证场景提高 `max_outstanding > 16` 或缩小 `AW/AR/B` FIFO 深度，这 6 条断言将自动生效检查。

## 3. 功能覆盖率（`xcrg` 合并 86 库 / 3 批精确并集 = 100.0%）

| 覆盖项 | 类型 | 覆盖率 |
|---|---|---:|
| `cp_op`（WRITE / READ） | Coverpoint (2 bins) | **100.0%** |
| `cp_burst`（FIXED / INCR / WRAP） | Coverpoint (3 bins) | **100.0%** |
| `cp_len`（1 / 2–4 / 5–8 / 9–16 beats） | Coverpoint (4 bins) | **100.0%** |
| `cp_size`（1 / 2 / 4 B） | Coverpoint (3 bins) | **100.0%** |
| `cp_align`（aligned / unaligned） | Coverpoint (2 bins) | **100.0%** |
| `cp_resp`（OKAY / SLVERR / DECERR） | Coverpoint (3 bins) | **100.0%** |
| `cp_outstanding`（single / multi >= 2） | Coverpoint (2 bins) | **100.0%** |
| `cp_ooo`（in-order / OOO seen） | Coverpoint (2 bins) | **100.0%** |
| `cp_m_stall`（0 / 1–5 / >= 6 cycles） | Coverpoint (3 bins) | **100.0%** |
| `cx_op_burst`（op × burst） | Cross (6 bins) | **100.0%** |
| `cx_op_resp`（op × resp） | Cross (6 bins) | **100.0%** |
| `cx_op_size`（op × size） | Cross (6 bins) | **100.0%** |
| **合计（12 项 / 42 bins）** | — | **100.0%** |

## 4. 代码覆盖率（`xcrg -cc_db`，Vivado `sbct`）

| 模块实例 | Statement | Branch | Condition | Toggle | 说明 |
|---|---:|---:|---:|---:|---|
| `cdc_async_fifo(DATA_WIDTH=37,ADDR_BITS=5)`（`u_w_fifo`） | **93.55%** | **88.89%** | 50.00% | **96.07%** | 高吞吐写数据通路，翻转覆盖达 96.07% |
| `cdc_async_fifo(DATA_WIDTH=39,ADDR_BITS=5)`（`u_r_fifo`） | **93.55%** | **88.89%** | 50.00% | **88.63%** | 读数据通路 |
| `cdc_async_fifo(DATA_WIDTH=6)`（`u_b_fifo`） | **93.55%** | **88.89%** | 50.00% | **67.66%** | 写响应通路（4-bit ID + 2-bit BRESP） |
| `cdc_async_fifo(DATA_WIDTH=49)`（`u_aw_fifo`/`u_ar_fifo`） | **93.55%** | **88.89%** | 50.00% | 17.20% | `lock/cache/prot/qos/region` 侧带在 TB 中恒 0 |
| `axi_cdc(ADDR_WIDTH=16)` | 0.00% | 0.00% | 0.00% | 31.38% | 纯结构例化顶层，无过程语句/分支/条件 |

**未覆盖项根因**：
- **Statement（93.55% = 29/31）与 Branch（88.89%）**：唯一未执行的 2 条语句位于 `cdc_async_fifo.v` 静态参数检查 `initial begin if (ADDR_BITS < 2) begin $error(...); $finish; end end`。本设计中 `ADDR_BITS ∈ {4, 5}`，该编译期保护分支在运行期不可达；排除该保护分支后，**运行时语句覆盖率 = 100.0%（29/29）**。
- **Condition（50.00%）**：来自 Vivado `sbct` 对布尔组合与隐式缺失分支的统计口径。

## 5. 性能实测分析

### 5.1 不同反压强度（`100→50 MHz`, 64 Bursts = 1,024 beats = 4,096 B, `max_os=8`）

| 测试用例 | 统计 `s_clk` 周期 | 平均写延迟 (cyc) | 平均读延迟 (cyc) | 平均延迟 (cyc) | P95 / P99 / Max (cyc) | 吞吐 (`B/cyc`) | 吞吐 (`MB/s`) |
|---|---:|---:|---:|---:|---:|---:|---:|
| `perf_streaming_test`（无反压） | 2,159 | 228.50 | 242.50 | 235.50 | 271 / 271 / 271 | **1.8972** | **189.72** |
| `perf_light_test`（轻度反压） | 4,143 | 456.94 | 461.06 | 459.00 | 543 / 547 / 547 | **0.9887** | **98.87** |
| `perf_heavy_test`（重度反压） | 11,317 | 1,252.19 | 1,254.88 | 1,253.53 | 1,453 / 1,459 / 1,461 | **0.3619** | **36.19** |

### 5.2 不同异步时钟比（无反压，48 Bursts = 768 beats = 3,072 B, `max_os=8`）

| 测试用例 | `s_clk → m_clk` | `s_clk` 周期 | 平均延迟 (cyc) | P95 / Max (cyc) | 吞吐 (`B/cyc`) | 实测吞吐 (`MB/s`) | 相对瓶颈峰值利用率 |
|---|---|---:|---:|---:|---:|---:|---:|
| `cdc_fast_to_slow_test` | `100 → 50 MHz` | 1,631 | 226.33 | 271 / 271 | 1.8835 | **188.35** | **94.2%**（受 50 MHz 从端 200 MB/s 限制） |
| `cdc_async_nonint_test` | `100 → 73 MHz` | 1,121 | 154.27 | 186 / 186 | 2.7404 | **274.04** | **93.9%**（受 73 MHz 从端 292 MB/s 限制） |
| `cdc_slow_to_fast_test` | `50 → 100 MHz` | 810 | 111.25 | 135 / 135 | **3.7926** | **189.63** | **94.8%**（受 50 MHz 源端 200 MB/s 限制） |
| `cdc_near_equal_test` | `100 → 97 MHz` | 862 | 117.42 | 139 / 140 | 3.5638 | **356.38** | **91.9%**（受 97 MHz 从端 388 MB/s 限制） |

### 5.3 与 4 相握手 `axil_cdc` 基线对比（`100→50 MHz`）

| 反压档位 | 4 相握手 `axil_cdc` (`MB/s`) | 格雷码 FIFO `axi_cdc` (`MB/s`) | 提升倍率 |
|---|---:|---:|---:|
| 无反压 | 9.28 | **189.72** | **20.4×** |
| 轻度反压 | 6.60 | **98.87** | **15.0×** |
| 重度反压 | 1.73 | **36.19** | **20.9×** |

## 6. 故障注入验证（5/5 `FAULT_DETECTED`）

| 故障名称 | 故障文件 | 运行用例 | 检出机制 | 仿真分类 | 命中数 | 结论 |
|---|---|---|---|---|---:|---|
| `fault_gray_multibit` | `rtl_fault/fault_gray_multibit/cdc_async_fifo.v` | `smoke_test` | `GRAY_01/08` | `SVA_ERR` | 78 | `FAULT_DETECTED` |
| `fault_fifo_overflow` | `rtl_fault/fault_fifo_overflow/cdc_async_fifo.v` | `fifo_full_empty_stress_test` | `GRAY_05/09/SB` | `SVA_ERR` | 110 | `FAULT_DETECTED` |
| `fault_id_corrupt` | `rtl_fault/fault_id_corrupt/axi_cdc.v` | `smoke_test` | Scoreboard/MON | `DATA_MISMATCH` | 5 | `FAULT_DETECTED` |
| `fault_wlast_drop` | `rtl_fault/fault_wlast_drop/axi_cdc.v` | `smoke_test` | `M_SVA_14/M_TO` | `SVA_ERR` | 5 | `FAULT_DETECTED` |
| `fault_hang` | `rtl_fault/fault_hang/axi_cdc.v` | `smoke_test` | Watchdog/`M_TO` | `TIMEOUT_ERR` | 4 | `FAULT_DETECTED` |
