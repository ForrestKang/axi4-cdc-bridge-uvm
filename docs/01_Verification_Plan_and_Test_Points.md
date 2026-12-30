# 验证计划与测试点矩阵（Verification Plan & Test Points）

## 1. 被测设计规格（DUT Specification）

| 模块 | 参数（默认验证配置） | 关键微架构特征 |
|---|---|---|
| `cdc_async_fifo` | `ADDR_BITS=4`（AW/AR/B，深度 16）/`5`（W/R，深度 32） | 二进制/格雷码双指针（`ADDR_BITS+1` 位），2-FF `ASYNC_REG` 同步器，Cummings 空满判据，寄存输出级支持 1 beat/cycle |
| `axi_cdc` | `ADDR_WIDTH=16`, `DATA_WIDTH=32`, `ID_WIDTH=4` | 5 通道独立异步 FIFO（AW/W/AR：`s_clk→m_clk`；B/R：`m_clk→s_clk`），支持 INCR/WRAP/FIXED、Multi-Outstanding、异 ID 乱序 |
| `axi_cdc_bridge_top` | 4 组位宽：`64→32`, `32→16`, `32→64`, `64→8` | `axi_cdc` + 原版未修改 MIT `axi_adapter`（`FORWARD_ID=1`）级联，验证跨时钟域与跨位宽拆包/拼包 |

## 2. 验证平台组件与核验机制

- **双 Agent UVM 1.2 环境（`tb/axi4_pkg.sv`）**：
  - `axi4_m_agent`（`s_clk` 域）：可配置 Active/Passive；Driver 内部 6 并发线程（`run_seq_pull` + AW/W/B/AR/R 五通道独立握手），支持 `max_outstanding` 流水线发送与**合法反压剔除型 Watchdog**（主机主动拉低 `bready`/`rready` 时不计超时）。
  - `axi4_s_agent`（`m_clk` 域）：Reactive Slave，支持 5 通道独立随机等待周期、地址区间错误响应注入（`SLVERR`/`DECERR`）及**严格保同 ID 序的异 ID 乱序返回**（`pick_ooo_idx`）。
- **按 ID 分组 Out-of-Order Scoreboard（`axi4_scoreboard`）**：
  - 双 `uvm_analysis_imp`（`_src` 采 `s_clk` 端、`_dst` 采 `m_clk` 端）按事务 ID 匹配，逐拍核验地址/长度/大小/Burst 类型/响应码、`wdata`/`wstrb` 与 `rdata`/`rresp`，确保跨 CDC 零比特损坏。
  - 同时维护 64 KB 字节级参考内存 `ref_mem`，在 `resp == OKAY` 时核对读回数据字节一致性。
  - 同址读写测试统一在写序列后调用 `wait_all_done()`（确保所有 `B` 响应完成、`ref_mem` 同步后发起 `AR`），避免 AXI4 独立通道下 `AR` 抢先于 `B` 导致的伪 RAW 竞争。
- **38 条 SVA 与内部指针断言**：
  - `axi4_proto_sva`（`TAG="S"` 与 `TAG="M"` 各 14 条，共 28 条）：五通道 valid 保持与载荷稳定、复位期间 VALID 清零、X/Z 检查、INCR 4 KB 边界检查、`WLAST`/`RLAST` 拍数严格匹配。
  - `axi4_gray_cdc_sva`（10 条）：5 通道写/读格雷码单比特跳变、满不写/空不读、同步后格雷码无 X/Z、`wr_gray == bin2gray(wr_bin)`、满态 `s_ready==0`、寄存输出 `m_valid` 保持。

## 3. 测试点矩阵与用例映射（26 个 UVM 用例 + 4 组位宽 + 60 种子）

| 类别 | UVM 测试用例 / TB | 时钟配置（`s_half / m_half` ns） | 验证目标 |
|---|---|---|---|
| 冒烟 | `smoke_test` | `5.0 / 10.0` (100→50 MHz) | 单笔 INCR 写后读端到端通路 |
| Burst 类型 | `burst_incr_test` / `burst_wrap_test` / `burst_fixed_test` | `5.0 / 10.0` | INCR/WRAP/FIXED × len={0/1, 3, 7, 15} 地址推进与数据一致 |
| 边界与窄传输 | `boundary_4kb_test` / `unaligned_narrow_test` | `5.0 / 10.0` | 4 KB 边界贴边（`0x0FC0..0x0FFF`、`0x1000`）；1 B / 2 B / 非对齐起始 `WSTRB` |
| Multi-Outstanding | `multi_outstanding_wr_test` / `multi_outstanding_rd_test` | `5.0 / 10.0` | 并发 `max_outstanding=8`，验证 `max_wr_os >= 2`、`max_rd_os >= 2` |
| 乱序与保序 | `ooo_multi_id_rd_test` / `ooo_multi_id_wr_test` / `same_id_order_test` | `5.0 / 10.0` | 异 ID 真实乱序返回（`ooo_wr > 0`, `ooo_rd > 0`）；同 ID=5 严格保序（`ooo == 0`） |
| 满空与反压 | `fifo_full_empty_stress_test` / `master_backpressure_test` / `slave_wait_test` | `5.0 / 10.0` | 饱和 W/R FIFO（触发 `GRAY_09`）；主机长反压（24 周期，验证 Watchdog 不误报）；从机全通道等待 |
| 错误响应 | `err_slverr_test` / `err_decerr_test` | `5.0 / 10.0` | `0xE000..0xEFFF` 注入 `SLVERR`/`DECERR` 并穿透 CDC 核验 |
| 异步时钟比 | `cdc_fast_to_slow_test` / `cdc_async_nonint_test` / `cdc_slow_to_fast_test` / `cdc_near_equal_test` | `5/10`, `5/6.849`, `10/5`, `5/5.155` | 快→慢、非整数比、慢→快、近似同频四类跨时钟比吞吐与零错误 |
| 复位恢复 | `mid_cdc_reset_test` | `5.0 / 10.0` | 传输中途拉高双域复位，清空状态后重新发起 Burst 恢复正常 |
| 性能扫描 | `perf_streaming_test` / `perf_light_test` / `perf_heavy_test` | `5.0 / 10.0` | 无反压、轻度反压、重度反压下统计延迟（avg/P95/P99/max）与 MB/s |
| 组件复用 | `passive_agent_test` | `5.0 / 10.0` | Passive 模式 `axi4_m_agent` 独立挂接 Monitor 与第二 Scoreboard 核验 8 笔事务 |
| 约束随机 | `random_test`（默认 + 60 种子 `101..160`） | 轮询 `5/10`, `5/6.849`, `10/5` | 随机 ID/len/size/burst/data_seed + 随机等待 + `ooo_enable=1`，每种子 `N_OPS=40` 写 + 16 槽位读回 |
| 级联跨位宽 | `tb/axi4_bridge_width_tb.sv` | `5.0 / 6.849` (100↔73 MHz) | `axi_cdc` + 原版 `axi_adapter`：`64→32`, `32→16`, `32→64`, `64→8`，每配置 1/2/4/8-beat Burst |
