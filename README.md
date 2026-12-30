# AXI4 异步 CDC（格雷码异步 FIFO）与跨位宽桥接器验证平台

对 MIT 开源仓库 `verilog-axi`（Alex Forencich）的功能扩展与 UVM 验证项目：

- **上游未修改 RTL**（经 `SHA256SUMS` 校验 4/4 OK）：`rtl/axi_adapter.v`、`axi_adapter_wr.v`、`axi_adapter_rd.v`、`COPYING`
- **新增可扩展 RTL**：
  - `rtl/cdc_async_fifo.v`：可综合双时钟格雷码异步 FIFO（Cummings 空满判据 + 寄存输出级，支持 1 beat/cycle 流式传输）
  - `rtl/axi_cdc.v`：5 通道独立格雷码异步 FIFO AXI4 跨时钟域桥（补齐 `verilog-axi` 缺失的全功能 `axi_cdc`，支持 Burst / Multi-Outstanding / 异 ID 乱序）
  - `rtl/axi_cdc_bridge_top.v`：`axi_cdc` + 原版 `axi_adapter` 级联双域跨位宽桥接器（默认 64-bit ↔ 32-bit）

## 分阶段推进计划

- [x] **Milestone 1**：解包 MIT `axi_adapter`、编写 5 通道格雷码 `axi_cdc`、跑通异步 100↔73 MHz Burst + 异 ID 乱序 + 64→32 位宽拆包冒烟验证
- [ ] **Milestone 2**：搭建精简双 Agent UVM 验证环境（AXI4 Master / 支持乱序返回的 Reactive Slave）+ 按 ID 分队列的 Out-of-Order Scoreboard
- [ ] **Milestone 3**：添加 AXI4 协议与格雷码单比特翻转/空满 SVA、4 KB 边界与 Burst/Outstanding 覆盖率模型、以及「4 相握手 vs 格雷码 FIFO」吞吐对比实验
- [ ] **Milestone 4**：5 类单点故障注入闭环、多随机种子回归、文档整理与面试走读

## 当前里程碑（Milestone 1）快速运行

```powershell
# 校验上游 MIT RTL
sha256sum -c SHA256SUMS

# Vivado XSim 运行 M1 冒烟测试
xvlog -sv rtl/cdc_async_fifo.v rtl/axi_cdc.v rtl/axi_adapter_wr.v rtl/axi_adapter_rd.v rtl/axi_adapter.v rtl/axi_cdc_bridge_top.v tb/m1_sanity_tb.sv
xelab --mt 2 -timescale 1ns/1ps -s m1_snap m1_sanity_tb
xsim m1_snap -R
```
