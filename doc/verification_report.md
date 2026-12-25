# rcvt_axi_rd_seg_fsm 功能模擬驗證報告

- 日期：2026-12-25（Asia/Taipei）
- 版本：Functional RTL v1；規格 v0.25、架構 A1.0。
- 執行環境：本機 WSL2 Ubuntu 24.04，Icarus Verilog 12.0、Verilator 5.020、Yosys 0.33。
- 指令：`make check SIM_ARGS=+WAVE`；功能模擬：`make sim`。
- 結果：**PASS**（四組介面測試、五組功能配置、120 筆完成的 AR、2310 個成功 R beats、3825 個 DRAM block requests；另有 5 次 active/stalled AR reset/恢復測試）。

## 1. Functional scoreboard 結果

| Case | AXI_DATA_WIDTH | DRAM_BURST_WIDTH | AR 完成 | R Beat | RSP ACK | Cache ACK | DRAM blocks | Stall cycles |
|---|---:|---:|---:|---:|---:|---:|---:|---:|
| 預設 Segment | 1024 | 4096 | 24 | 418 | 34 | 27 | 61 | 309 |
| Equal | 128 | 128 | 24 | 477 | 83 | 74 | 157 | 350 |
| Collection | 256 | 128 | 24 | 414 | 100 | 67 | 167 | 312 |
| Wide Collection | 1024 | 32 | 24 | 513 | 1536 | 1861 | 3397 | 235 |
| Minimum AXI Segment | 8 | 4096 | 24 | 488 | 26 | 17 | 43 | 327 |
| **Total** | | | **120** | **2310** | **1779** | **2046** | **3825** | **1533** |

每筆 RSP ACK 對應兩次 FIFO word transfer；scoreboard 逐 byte 核對資料、RLAST、RRESP、實際 Beat 數、每筆 Scheduler ACK 計數、stall 時訊號穩定性與 Tag Delete / Read Buffer dequeue 同拍完成。表內不計 abort-reset 的未完成 AR；各配置均額外測試一次 stalled output 被非同步 reset 中斷後重新交易。

## 2. 涵蓋範圍

- BL4、BL8、未用 half 的接收與 ACK、BL8 最後 RLAST gating。
- Cache 固定 T+1 read latency；RSP 兩次 transfer、ACK 不早於第二筆、backpressure 時延後 ACK。
- RSP valid 優先、其尚未完成時 next Cache item valid pending；Cache address index。
- INCR full/narrow/unaligned、4 KB 尾端、WRAP 重訪同一或不同物理 burst、256 beats。
- 5 組資料寬度比例、每組 12 筆可重現的 pseudo-random 合法 AR，另外 directed cases。
- 無效且未接收的 lane 為 0，已接收 lane 保留原資料；長時間 RREADY=0、output payload stable、跨 Burst 允許等待、已準備資料可連續輸出。
- Reset 清控制，寬 Data 不需 reset；遲到的 tag delete、同拍 AR dequeue。

## 3. Tool checks 與限制

- Verilator lint：PASS，未使用 reserved fields / legacy parameter 抑制；undriven 檢查未抑制。
- Icarus interface/field layout：四組 PASS。
- Icarus functional：5 組 PASS，log 出現 `FUNCTIONAL CHECK PASS (all configurations)`。
- Yosys `read_verilog -sv -DSYNTHESIS; hierarchy -check; proc; check`：預設參數結構檢查 0 problems；並非完整製程合成。
- Icarus 提示 RTL 沒有 explicit timescale，TB 已設定 1ns/1ps；不影響本 clock-cycle functional check。尚未進行 ASIC 合成、gate-level simulation、STA、formal 或與實際 Parent/Scheduler 整合，也未證明 1 GHz 時序或所有合法配置均通過。

## 4. 本機輸出

- RTL：`rtl/rcvt_axi_rd_seg_fsm.sv`
- TB：`tb/tb_rcvt_axi_rd_seg_fsm_function.sv`
- Logs：`build/functional_check.log`、`build/functional_compile.log`、`build/io_check.log`、`build/lint.log`、`build/yosys_structure.log`
- 波形（預設配置）：`build/rcvt_axi_rd_seg_fsm_function.vcd`
- `make wave` 可用 GTKWave 開啟 functional waveform。

## 5. Functional Coverage Matrix 補強（2026-12-26，台灣）

- 實際執行 `make check`：Lint、4 組 IO、5 組功能回歸及 coverage gate 全部 PASS。
- 原 120 筆 AR regression 重新執行後命中 107/1422 個交叉 bins (7.52%)；新增 directed matrix 達 1422/1422 (100%)。
- 交叉項目：5 組參數 × BL4/BL8 × INCR/WRAP × 所有合法 ARSIZE × size alignment × 實際 Cache/RSP/Mixed ACK × 實際 RVALID/RREADY stall。排除 size 不對齊 WRAP、單 byte unaligned 等不合法/不可能情況。
- 另外完成 30/30 個 RLAST stall bins（實際連續至少 3 cycles）、80/80 個 burst length / 4 KiB 邊界 bins、5/5 非同步 reset recovery、5/5 delayed RSP ACK configuration。
- 1682 筆 AR、13588 筆 R beats、24878 筆 DRAM blocks（11148 RSP ACK、13730 Cache ACK）均通過 scoreboard；額外 5 次 reset abort 不計入 AR 完成數。
- Coverage 僅計算已完成且通過 scoreboard 的交易，不計算僅發送 stimulus 的交易；實際 ACK 及 backpressure 分類由 monitor 取得。刻意移除一筆唯一 target bin 的 negative gate 測試，正確回報 1421/1422 與 FAIL。
- burst_mode 測試改為在 reset 期間切換，符合初始化後固定的規格。RTL 本身未修改。
- `make coverage`（亦包含在 `make sim` / `make check`）會自動產生 `build/functional_coverage.csv`、`build/functional_coverage.md`，未達目標時回傳失敗。
- 本次驗證快照：`doc/functional_coverage.md`、`doc/functional_coverage.csv`。
- 100% 僅指本次定義之 functional bins，不代表 code coverage、所有 AXI 32-bit address / 參數 / 時序交叉組合、正式合成、STA 或與實際 parent/Scheduler 整合完成。
- 另新增 BL8 單 byte 交易、第二個 BL4 延遲 20 cycles（低/高半段起始 × 三種資料來源 × 五組位寬）30/30 PASS，在 RREADY=0 時也檢查 RLAST 不可提前 assert。
