# rcvt_axi_rd_seg_fsm Architecture / FSM 設計草案

- A1.0（2026-12-25，Functional v1 已實作）
- 需求基準：[specification.md](specification.md) v0.25。
- 此文件保留設計階段的分析；實際 v1 架構與驗證結果見 §7，非 timing sign-off。

## 1. Architecture overview

採用 Single Active AR。把「資料接收的順序」、「AXI 輸出 beat 的順序」及「AR 釋放時機」分開追蹤，避免 BL8 的未使用資料或 WRAP 回繞造成 Scheduler pending。高頻目標下以 register 切分 control / datapath，不把 Cache 資料選擇、RSP 累積、AXI 位址運算及 R_FIFO Ready 放在單一長組合路徑。

```text
 Read Buffer --> AR Context & Address Plan --> Receive address / cache index
                     |                                    |
                     |                       Scheduler request (passive)
                     |                           /                 \
                     |                 Cache read (T+1)       RSP FIFO (2 words)
                     |                           \                 /
                     |                       Ingress / block-valid control
                     |                                    |
                     |                       Aligned block storage
                     |                                    |
                     + --> AXI Beat Address --> Collection / Segment
                                                          |
                                                 R beat output register
                                             RVALID/RDATA/RLAST/RRESP
                                                          |
                                                       R_FIFO
                                                          |
                                            accepted final beat / tag delete
                                                         |
                                             AR retire + Read Buffer pop
```

## 2. AR lifecycle control（FSM 提案）

| State | 功能 | 下一狀態 |
|---|---|---|
| IDLE | 無 active AR；保留 RSP 初始接收空間。Read Buffer Valid 到來時鎖存 AR field，不 dequeue。 | ACTIVE |
| ACTIVE | 與 Scheduler/Cache/RSP 依規格握手；依實際 AXI Beat Address 輸出；並追蹤必要的完整物理 BL4/BL8 接收量。 | RETIRE_WAIT：最後一筆 RVALID&&RREADY 成功後 |
| RETIRE_WAIT | 保留 AR 完成狀態與 context，等 Scheduler artag_del_valid_i。 | IDLE：同拍完成 artag_del_ready_o 和 rd_buf_ready_o 對應握手 |

Tag Delete 與 Read Buffer dequeue 必須同拍，兩個上游 Valid 都保證保持。實作可用 Registered state/ready 避免組合長路徑；不可提前讓下一筆 AR 覆蓋 active context。已確認 RSP/Cache request 與 RSP FIFO transfer 不會早於 rd_buf_valid_i；但允許同拍到達，IDLE 必須能同拍鎖存 AR context 並 capture 第一筆 RSP FIFO Data，不可等 ACTIVE 下一拍才具接收能力。

## 3. Data ingress（獨立控制）

設 D = DRAM_BURST_WIDTH、H = RSP_FIFO_WIDTH = D/2。

### RSP receive controller

- 保留一筆完整 D-bit 容量，因 tile_rsp_rd_ready_i 由 parent 驅動，不能由本模組抑制 transfer。
- 當前 request 維護半筆計數/valid。第一次 transfer 將 H bits 放低半部，第二次放高半部，產生完整 aligned D-bit block。
- 不得將兩次 transfer 混用來自不同 request。第二次成功接收後，若下一筆完整 D-bit ingress 空間確保可用，允許 T 或 T+1 assert rsp_path_ready_o；空間不足保留 pending_ack，不遺失目前 block。
- ACK 完成後下拍撤除；下一 request 只能在前筆 ACK 完成後由 Scheduler 發出。
- 優先使用獨立 ingress capture 與 downstream processing storage，當已完成 block 被移交或不再需要、空間清出後可 ACK，即使 R_FIFO 長 stall 仍可阻止下一筆 request 造成 overwrite。
- 預設一筆 RSP ingress D=4096 bits，不強制 reset data，只 reset metadata；processing/storage 精確容量依 WRAP receive-plan 待定。

### Cache receive controller

- 從目前「應接收的」aligned block address 計算 cache_addr_o；對應 sch_data_valid_i[n] 且有接收空間才發 cache_ready_o。
- 握手後將讀取中的地址/index 鎖存，T+1 將 D-bit cache_data_i capture；ack 到相同 item n 的 sch_data_ready_o，握手完成後撤除。
- Cache read 必須在 handshake 時預留下一拍的 Data 空間；不能讓下一組 RSP 或其他 Cache return 覆蓋已預留空間。
- Scheduler 保證 Cache data return 與 RSP FIFO transfer 不同拍。Scheduler 保證 RSP Path Valid 先到，故 RSP request 優先；當 RSP 尚未完成接收/回應時不搶先處理 Cache request。Cache 仍依目前要接收的 address 選對應 item，不任意選其他 valid bit。
- 本模組被動處理 Scheduler 請求，不主動要求 Scheduler 重送、也不得任意跳過 request。

## 4. Address / data processing（提案）

三個不同的位址/計數概念，不應共用同一 counter：

| Context | 用途 |
|---|---|
| beat_addr / beat_count | 對應實際輸出 AXI beat；只在 R_FIFO 握手成功時前進。 |
| receive_block_addr / planned block count | 對應 Scheduler 實際到達的 BL4-width aligned 資料，含 BL8 padding half。不能由 R_FIFO beat_count 單獨推算。 |
| block metadata / lane mask | 標示已 capture 的 aligned block、可重用範圍、collection word 中已取得的資料 lane。 |

AR context：ar_addr, arlen（實際 beats）, ar_size, arburst；arorder 不用。AXI Beat Address 採 INCR（首拍可 unaligned，後續按 beat size alignment 遞增）或 WRAP（依合法 wrap boundary 回繞）。上游保證合法 AR，故不另做硬體 error response。

### 4.1 Aligned block storage

- BL4：一個物理 burst 對應一個 D-bit block。
- BL8：一個物理 burst 對應兩個 D-bit block，低 address half → 高 address half；如果 AR 不使用其中一半，仍 capture/ACK 後可丟棄，不輸出 R beat。
- 建議 processing store 初始以兩個 D-bit slot 為基本 BL8 組裝能力，配合各自 aligned address tag/valid；跨物理 burst 的 WRAP 重訪由 Scheduler 重送（已確認），可釋放第一次資料。同一物理 burst 內 WRAP 也會重送，故不需跨回繞保留第一次的 block。實際深度依 collection 與 ingress/ACK 需求決定，尚未定案。
- 若收集到最終 R beat 後仍有 BL8 padding half，將 R payload 暫存於輸出級（尚未 assert RVALID/RLAST），優先釋放已不用的 block storage，允許後續 required half 被接收和 ACK。避免等待 RLAST 才釋放 storage、又等待 storage 才回覆 Scheduler 的循環等待。

### 4.2 Collection / Segment

- AXI_DATA_WIDTH < D：自已取得 block 的 aligned word 挑選固定切片，按 beat_addr 的 offset（避免任意寬度 barrel shifter）。
- AXI_DATA_WIDTH == D：對應 aligned block。
- AXI_DATA_WIDTH > D：按各 block address 在 AXI word 的相對 lane 組合；用 received mask 判斷需要的有效 lane 均已到齊，未取得的無效 lane 填 0，已取得的 lane 保留原始資料。
- Narrow / unaligned 只改變有效 lane 與地址步進，不將所有資料移到 lane 0。
- 一個 AXI word 的 assembly register 與 R output register 可合併（低面積）或分離（較易 pipeline）；初版建議先至少獨立保持 stalled output，具體 FF 數量/吞吐量未確定。
- RVALID 不等待 RREADY；輸出保持於 stall，只有 RVALID&&RREADY 才算 push；最後 Beat Counter=arlen-1 時 RLAST=1，且 BL8 的最後必要實體 burst 所有 half 已接收與必要 Scheduler handshake 已完成。不得因為最後輸出已準備而跳過 padding。
- RRESP 固定 OKAY。控制、valid/ready、address reset 清 0；寬 Data Register 不強制 reset。

## 5. Architecture 上游契約待確認（阻擋精確 receive-plan 的問題）

| ID | 問題 |
|---|---|
| A-Q01 | 已確認：跨物理 burst 後 WRAP 回繞重訪先前 burst，Scheduler 會重送。例 BL8 ARSIZE=7, arlen=16, ARADDR=0x1200：physical 0x1000 → 0x1400 → 0x1000（重送），各物理 BL8 內低 half → 高 half。無需保留第一份資料跨回繞使用。WRAP 完全在同一物理 burst 內時也會在回繞點重送（例 BL8、4 beats、ARSIZE=7、ARADDR=0x1100，回繞至 0x1000 會重送 physical 0x1000）。因此接受重訪資料而不跨回繞保留第一次的 block；即使物理 base 相同，wrap epoch 改變仍須重新接收/ACK。 |
| A-Q02 | 已確認：rsp_path_valid_i、sch_data_valid_i 或 RSP FIFO transfer 不會比 rd_buf_valid_i 更早出現；同拍到達可同時鎖存 AR context 及 RSP 第一筆。 |
| A-Q03 | 已確認：Scheduler 保證 rsp_path_valid_i 早於 sch_data_valid_i 到達（有 RSP 請求時）；RSP 優先。RSP 完成對應接收及 handshake 後，再依 receive address 選對應 Cache Item。 |
| A-Q04 | 已確認 AXI_DATA_WIDTH、DRAM_DATA_WIDTH 為 8..1024 bits 的 2 次方、CACHE_ENTRY_NUM 至少 2 且為 2 次方、ARLEN_WIDTH 預設 9 並可依支援 beat 數調整。TIME_TAG_WIDTH 保持原 parameter；效能目標（允許 bubbles/pipeline latency）、實際 Buffer 深度仍待定。 |

上述問題確認前不寫入功能 RTL；不將 staging 建議的位寬視為已承諾。

## 6. Directed verification plan（尚未執行）

| Case | 驗證重點 |
|---|---|
| AR fields/width | 已在 make check 四組介面測試完成；功能測試再檢查內容與實際 beat 數。 |
| BL4 Cache / RSP | Cache T+1；RSP 兩個 H-bit word 低/高 half；正確 tag/address、每 request 正確 ACK 一次。 |
| BL8 前半、後半、全 burst | 低→高接收，padding half 也必須 ACK；最後 RLAST 不能早於完整接收。 |
| INCR / WRAP | aligned、unaligned、narrow、full-width、wrap boundary，依每個 beat 地址驗證 RDATA 有效 lane。 |
| Width ratio | AXI <、=、> D，collection 所需 blocks、未收到的無效 lane=0、已收到無效 lane保留。 |
| R_FIFO stall | 持續 Ready=0，RVALID / payload 穩定、延後 RSP ACK，恢復後 no loss/duplicate；不得因 BL8 末半或最後 beat 造成 circular wait。 |
| Scheduler contract | 多個 pending cache valid 僅取正確 address index，第二次 RSP request 不可提前、Cache return 與 RSP transfer 互斥。 |
| Retirement | 最後 accepted RLAST 才進 retire；延遲 tag valid 時不得 dequeue，兩個 Ready 同拍完成。 |
| Reset | 低有效非同步，valid/control 清零，資料暫存器不要求 reset。 |

功能測試應使用 scoreboard 記錄每個 AR 預期的 valid bytes 與 accepted beat，計數每個 Scheduler request 與 ACK，獨立記錄每次 RSP FIFO transfer 以檢查 no drop/duplicate。包含 timeout 防止 hang；最終用 make sim/check 驗證，合成與 STA 再行評估。

## 7. Functional v1 實作與結果

- 獨立 Cache/RSP ingress：各一個 D-bit raw capture buffer；RSP 半筆/完整 metadata；Cache 固定一拍 inflight。僅在完整資料被 processing window 接收或丟棄後回覆、釋放 RSP ingress。前已開始的 Cache handshake 屬已 committed，否則 RSP priority。
- Processing window 使用 W=max(AXI_DATA_WIDTH,D)，地址對齊 W/8，chunk-valid mask（W/D），已取得的 D-bit chunk 保存於對應 offset。Segment 選固定切片；Collection 依 chunk valid 放入對應 output word，未取得無效 lane 為 0。跨 window 或 WRAP epoch 切換清 mask；不須跨回繞保留舊 block。
- Receive plan 以 AR 的 contiguous 範圍擴展到物理 BL4/BL8 boundary；WRAP 分成回繞前/後兩段，接收計數依每次 Scheduler ACK 推進。即使 physical base 相同也重送、重新接收。
- 輸出有獨立 register，stall 穩定；若下一 beat 同一已準備 window 可在本拍 handshake 同時載入，跨 Burst 等待允許空拍。最後一 beat 等所有 planned block request ACK，含 BL8 未用 half。
- AR state IDLE/ACTIVE/RETIRE，Tag Delete 與 Read Buffer Ready 同拍完成。寬資料不 reset，control reset。
- 功能回歸包含 default、equal、collection、wide collection、min AXI segment 共五組。120 個 completed AR、2310 beats、3825 logical block ACK，以及每組 async reset/recovery，全部 PASS。Yosys 結構檢查 0 problems，尚未 timing sign-off。
- 實際 RTL / 測試：rtl/rcvt_axi_rd_seg_fsm.sv、tb/tb_rcvt_axi_rd_seg_fsm_function.sv。完整結果見 verification_report.md。