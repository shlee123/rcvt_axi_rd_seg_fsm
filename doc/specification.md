# rcvt_axi_rd_seg_fsm 設計規格書

- 版本：v0.25 Functional v1
- 日期：2026-12-25（Asia/Taipei）
- 正式模組名稱：`rcvt_axi_rd_seg_fsm`
- 狀態：功能 RTL v1 已實作，五組功能模擬及四組介面測試通過；未做正式 ASIC 合成或 STA。
- RTL：`../rtl/rcvt_axi_rd_seg_fsm.sv`
- IO 詳細清單：[io_ports.md](io_ports.md)

## 1. 規格維護方式

「Confirmed」為 Tony 明確確認的要求；「Partial/Open」為待確認項目，不能自行補入功能假設。2026-12-25 的新決定取代先前衝突的數值或時序；修訂歷史僅供追蹤，並非同時有效的需求。

## 2. 功能與系統定位

- 本模組是 parent `axi_rd_cvt` 的子模組，依 Read Buffer 提供的 AR 資訊與 Scheduler 發出的資料請求，被動接收 DRAM Read Data，進行 alignment、collection/segment，再將 AXI R beats 推入 R_FIFO；不主動向 Scheduler 發出資料請求。
- DRAM Read Data 來源為 Cache 或 RSP FIFO，由 Scheduler 決定。每個 Scheduler request 都必須完整回應，即使內部已有資料也不可跳過。
- 第一版採 Single Active AR；下一筆 AR 留在 Read Buffer，前一筆最後 R beat push 且 AR Tag Delete / Read Buffer dequeue 同拍完成後，才進入下一筆。
- 目標 AXI clock 200 MHz–1 GHz；尚未建立 STA 或功能效能量測。parent/Scheduler 的內部邏輯、實際 AR Tag 管理、DRAM/ECC error 處理不在 scope。

## 3. 已確認介面與參數

IF-001：模組及專案名稱為 `rcvt_axi_rd_seg_fsm`。
IF-002：24 個 ports（14 inputs、10 outputs），名稱/方向維持原照片。
IF-003：依 2026-12-25 確認調整參數；共 14 個 parameter。使用 named parameter override。

| Parameter | Default / Expression | Default value |
|---|---|---:|
| AXI_DATA_WIDTH | 1024 | 1024 |
| DRAM_BURST_ADDR | 25 | 25 |
| DRAM_DATA_WIDTH | 1024 | 1024 |
| DRAM_BURST_WIDTH | 4*DRAM_DATA_WIDTH | 4096 |
| DRAM_BURST_BYTES | DRAM_BURST_WIDTH/8 | 512 |
| DRAM_BURST_BYTES_LOG2 | $clog2(DRAM_BURST_BYTES) | 9 |
| DRAM_DATA_BYTES | DRAM_DATA_WIDTH/8 | 128 |
| DRAM_CH | 4 | 4 |
| RSP_FIFO_WIDTH | 2*DRAM_DATA_WIDTH | 2048 |
| TIME_TAG_WIDTH | 5 | 5 |
| ARLEN_WIDTH | 9 | 9 |
| AR_FIFO_WIDTH | 32+ARLEN_WIDTH+2+3+TIME_TAG_WIDTH | 51 |
| CACHE_ENTRY_NUM | 32 | 32 |
| CACHE_ENTRY_NUM_LOG2 | $clog2(CACHE_ENTRY_NUM) | 5 |

Localparams：DRAM_BURST8_WIDTH = 2*DRAM_BURST_WIDTH（8192），DRAM_BURST8_BYTES = 2*DRAM_BURST_BYTES（1024），DRAM_BURST8_BYTES_LOG2 = $clog2(DRAM_BURST8_BYTES)（10）；AXI_DRAM_RATIO 保留原定義（AXI/DRAM_BURST 比大於等於 1 時為比值，否則為 1）。
AXI_DATA_WIDTH / DRAM_BURST_WIDTH 比例限制為 2 的整數次方，包括 1:4、1:2、1:1、2:1、4:1 等。AXI_DATA_WIDTH、DRAM_DATA_WIDTH 合法為 8..1024 bits、2 的整數次方；CACHE_ENTRY_NUM 至少 2 且為 2 的整數次方；ARLEN_WIDTH 預設 9，可依最大支援 Beat 數調整。TIME_TAG_WIDTH 保留既有 parameter，完整其餘獨立 override 約束待確認，不得破壞上述寬度關係。

### 3.1 Read Buffer packed fields

從 LSB 至 MSB：

| Field | Indexed part select | 預設 range | 說明 |
|---|---|---|---|
| ar_addr | [0+:32] | [31:0] | AXI AR 起始位址 |
| arlen | [32+:ARLEN_WIDTH] | [40:32] | 實際 Beat 數（AXI ARLEN+1），不是原始零基 ARLEN |
| arburst | [32+ARLEN_WIDTH+:2] | [42:41] | INCR/WRAP |
| ar_size | [34+ARLEN_WIDTH+:3] | [45:43] | AXI Beat size |
| arorder | [37+ARLEN_WIDTH+:TIME_TAG_WIDTH] | [50:46] | 不是 AR tag，保留欄位，目前不用處理 |

start_addr 是先前誤寫，刪除，不另占 bit。總寬度必須涵蓋最高位元。

### 3.2 個別 Pin 定義

| ID | Pin | Direction | Width | 定義 | 狀態 |
|---|---|---|---:|---|---|
| PIN-001 | clk_i | input | 1 | AXI Clock domain，200 MHz–1 GHz。 | Confirmed |
| PIN-002 | rst_n_i | input | 1 | 低有效非同步 Reset；所有 Valid、Ready、控制狀態及 Address（含 RLAST/RRESP）清零；RDATA 與內部 Data Register 不強制 reset，僅 Valid=1 時要求資料正確。reset release/timescale 待確認。 | Confirmed |
| PIN-003 | burst_mode | input | 1 | DDR2 BL4=0（default），BL8=1；初始化後固定。 | Confirmed |
| PIN-004 | sch_data_valid_i | input | CACHE_ENTRY_NUM | 每 bit 表示對應 Cache item 有效；允許 multi-valid，各 valid 保持到對應 ready 握手完成。選擇依目前所需 aligned address。 | Confirmed |
| PIN-005 | sch_data_ready_o | output reg | CACHE_ENTRY_NUM | 成功取得 item n Data 後 assert ready[n]；與 valid[n] 同拍為 1 完成握手後下一拍 deassert。 | Confirmed |
| PIN-006 | artag_del_valid_i | input | 1 | Scheduler 於對應 AR 全部 R Data push 後發出 tag delete valid；保持直到握手。 | Confirmed |
| PIN-007 | artag_del_ready_o | output reg | 1 | 對應 AR 的最後 R beat 成功 push 後等待 valid，再與 rd_buf_ready_o 同拍回應並完成兩個握手；握手完成後撤除。實際 Tag 識別/刪除由 Scheduler 負責。 | Confirmed |
| PIN-008 | cache_data_i | input | DRAM_BURST_WIDTH | Cache read handshake T 拍後 T+1 資料有效；低位元對應低位址，依 DRAM_DATA_WIDTH 線性遞增。 | Confirmed |
| PIN-009 | cache_valid_i | input | 1 | 與 cache_ready_o 同拍為 1 完成 read handshake；資料下一拍才有效。 | Confirmed |
| PIN-010 | cache_ready_o | output reg | 1 | 當目標 item n 的 sch_data_valid_i[n]=1 且有接收空間時可 assert；與 cache_valid_i 握手後撤除，下一拍接收 Data。 | Confirmed |
| PIN-011 | cache_addr_o | output reg | CACHE_ENTRY_NUM_LOG2 | current_addr[DRAM_BURST_BYTES_LOG2+:CACHE_ENTRY_NUM_LOG2]，預設 [13:9]；僅接收所需 item n，其他 valid bit 不代表可任意處理。 | Confirmed |
| PIN-012 | rsp_path_valid_i | input | 1 | Scheduler 的 RSP Path request，保持至握手；同一時間最多一筆未回應 request，不自行限制其 burst 次序。 | Confirmed |
| PIN-013 | rsp_path_ready_o | output reg | 1 | 第一筆 FIFO transfer 不回覆；第二筆完整接收且已保留足夠接收下一筆完整 DRAM_BURST_WIDTH 的 Buffer 空間才 assert。空間足時可於第二筆 T 或 T+1 assert，不足允許延後；與 valid 握手後下一拍撤除。 | Confirmed |
| PIN-014 | tile_rsp_rd_data_i | input | RSP_FIFO_WIDTH | Valid=1 同拍 Data 有效；低位元對低位址。每 word 為 2*DRAM_DATA_WIDTH，兩次 FIFO transfer 組合一個 BL4 單位。 | Confirmed |
| PIN-015 | tile_rsp_rd_ready_i | input | 1 | 由 parent axi_rd_cvt 產生，scope 外；與 valid 同拍為 1 即完成 FIFO transfer。本模組無法阻擋，必須保證能接收。 | Confirmed |
| PIN-016 | tile_rsp_rd_valid_i | input | 1 | 高時同拍 Data 有效；與 ready 同拍為 1 完成 transfer。 | Confirmed |
| PIN-017 | rd_buf_data_i | input | AR_FIFO_WIDTH | AR packed fields 見 §3.1；與 valid 同拍有效且保持至 ready handshake。 | Confirmed |
| PIN-018 | rd_buf_valid_i | input | 1 | Valid 拉高後維持且 Data 不變，直到 rd_buf_ready_o 握手。 | Confirmed |
| PIN-019 | rd_buf_ready_o | output reg | 1 | Single Active AR 最後 R beat push 完且 Tag Delete 握手可完成，與 artag_del_ready_o 同拍回覆，Read Buffer 進到下一筆。 | Confirmed |
| PIN-020 | rd_cvt_rready_i | input | 1 | R FIFO ready；僅與 RVALID 同拍為 1 才成功 push 一個 R beat。 | Confirmed |
| PIN-021 | rd_cvt_rvalid_o | output | 1 | 資料準備好才 assert，不等待 RREADY；stall 時維持 RVALID、RDATA、RLAST、RRESP 不變直到握手。 | Confirmed |
| PIN-022 | rd_cvt_rdata_o | output reg | AXI_DATA_WIDTH | 依實際 AXI Beat Address 組合/切割 bus aligned word。有效 lane 必須正確；已接收但無效的 lane 保留原始資料，未取得且無效的 lane 填 0。 | Confirmed |
| PIN-023 | rd_cvt_rlast_o | output reg | 1 | beat_count 從 0 起，最後 beat 為 arlen-1；BL8 必須完整接收最後所屬實體 BL8 並回應必要 Scheduler request 才可輸出最後 beat。stall 期間保持 RLAST。 | Confirmed |
| PIN-024 | rd_cvt_rresp_o | output reg | 2 | 固定 2'b00 (OKAY)，與 RVALID 同拍有效；不實作非法 AR/ECC/DRAM error。 | Confirmed |

## 4. 功能與 upstream contract

### 4.1 資料來源及物理 Burst

- 固定基本處理單位：DRAM_BURST_WIDTH = 4*DRAM_DATA_WIDTH，預設 4096 bits / 512 bytes。BL4/BL8 都維持此單位。
- BL8 是 8*DRAM_DATA_WIDTH，Scheduler 將其拆成兩個獨立 BL4-width request/handshake；同一實體 BL8 內依 Address 遞增，先低 half 再高 half，即使 AR 從高 half 開始。例如 BL8 base 0x1000：0x1000 → 0x1200。
- RSP FIFO 兩筆 transfer 組成一個 BL4-width 單位；兩筆皆高低位元對應連續位址，例 base 0x1000，第一筆 low/high 0x1000/0x1080，第二筆 low/high 0x1100/0x1180。Cache 以同樣 linear ordering 提供一個 BL4-width 單位。
- Scheduler 保證 Cache 成功 read handshake 後 T+1 的資料 return 不會與 RSP FIFO transfer 同拍。這是 arrival 互斥，不表示兩個 request valid 必然不可能同時為 1。Scheduler 保證有 RSP request 時 rsp_path_valid_i 比 sch_data_valid_i 早到；本模組優先處理 RSP，完成對應接收及握手後才依目前 receive address 處理 Cache。
- RSP Ready 在完成第二筆 transfer 且有下一筆完整資料的接收空間時才回覆，必要時延後；Scheduler 未收到前筆回應前不得發下一筆。因 RSP FIFO ready 由 parent 產生，模組本身必須保留接收容量，不可假設 parent 替它阻擋 FIFO pop。
- Cache 路徑可由本模組 cache_ready_o 控制是否接收。Scheduler request 與 RSP FIFO transfer 不會早於對應 rd_buf_valid_i，同拍到達時必須具備接收能力。
- 每個 Scheduler 請求都必須完成相應握手；不得主動發 request 或跳過未使用的資料請求。

### 4.2 AXI Read Data

- 支援 INCR / WRAP，不支援 FIXED；INCR 支援非 ARSIZE alignment 起始位址；支援合法 full-width 與 narrow transfer。預設 AXI_DATA_WIDTH=1024 bits 時 ARSIZE=0..7。
- ARLEN 欄位是實際 Beat 數。以實際 AXI Beat Address 為準；WRAP 跳回 wrap boundary 時 Scheduler 也依實際 AXI 所需 aligned block 順序提供資料（同一實體 BL8 內按低→高）。若跨 physical burst 後 WRAP 回繞重訪先前的 physical burst，Scheduler 會重送，不需保留第一份資料供跨回繞使用。即使整筆 WRAP 位於同一物理 burst，回繞時 Scheduler 也會重新送一次，不能將相同 aligned base 當成已接收的舊 request。
- AXI_DATA_WIDTH 小於 DRAM_BURST_WIDTH 時 segment，大於時 collection，等於時直接對應。比例限 2 的整數次方。若 AXI word 某些無效 lane 未收到 DRAM Data，填 0；已收到的 lane 保留原資料。
- BL4 僅需接收 Scheduler 為該 AR 提供的必要完整 BL4 單位，不為無效 lane 額外等待。BL8 必須完整接收實體 BL8 的兩個 BL4 單位及回應必要 Scheduler 請求，否則 Scheduler pending valid 可能 halt；未被 AXI 使用的 half 可在完成接收及握手後丟棄。最後一 beat 必須等待該 BL8 接收完成再輸出 RLAST。
- 僅 RVALID && RREADY 推進輸出 Beat Counter、Address 及下一筆對應 Data；stall 期間 output payload 穩定。
- 所有 AR 合法性由上游負責；RRESP 固定 OKAY。TB 需檢查合法 ARSIZE、INCR/WRAP、WRAP length/alignment 及邊界規則。
- 最後一筆 R beat 成功 push（非 downstream AXI R drain）後等待/保持 completion；Tag Delete valid 出現時同拍完成 artag_del_ready_o 與 rd_buf_ready_o 握手。Tag 管理由 Scheduler 負責。

## 5. Architecture / FSM / Timing（Functional v1）

架構：[architecture_draft.md](architecture_draft.md) A1.0。Single Active AR，獨立 Cache/RSP ingress buffer、一組 aligned processing window（max(AXI_DATA_WIDTH, DRAM_BURST_WIDTH)）及獨立 R output register；接收計畫按物理 burst 擴展與 WRAP epoch 追蹤，最後完整接收/ACK 後才准許 RLAST，AR tag 與 rd_buf 同拍 retire。跨 Burst 若下一筆未備妥允許空拍；已準備之 block 內目標連續輸出。在未做 STA 前不宣稱 1 GHz。
 
## 6. 驗證紀錄

| ID | 方法 | 結果 |
|---|---|---|
| IF-001 | 本機路徑、module、檔名 | PASS |
| IF-002 / IF-003 | Verilator lint、Icarus named-port/field-layout | PASS（4 interface cases） |
| Functional | Icarus pin-level scoreboard | PASS（5 configurations、120 AR、2310 R beats、3825 blocks、5 reset/recovery） |
| Structural | Yosys read/hierarchy/proc/check | 0 problems（預設參數；僅結構） |
| Q-02 | Icarus timescale | 目前 RTL 無 explicit timescale；TB 為 1ns/1ps |
| ASIC/STA/Integration | 尚未執行 | 待驗證 |

詳見 [verification_report.md](verification_report.md)，功能模擬不等於完整 coverage、製程合成或 STA。尚待實際 parent/Scheduler integration、reset release、詳細時序及效能評估。

## 7. Revision History

| 版本 | 日期 | 內容 |
|---|---|---|
| v0.1 | 2026-12-23 | 建立初版規格書；記錄已確認名稱、原始 port/parameter 宣告、IO 檢查結果及待確認問題。 |
| v0.2 | 2026-12-23 | PIN-001: clk_i AXI Clock domain，200 MHz–1 GHz。 |
| v0.3 | 2026-12-23 | PIN-002: rst_n_i 低有效、非同步 Reset。 |
| v0.4 | 2026-12-23 | PIN-003: burst_mode BL4/BL8 選擇，default = 0。 |
| v0.5 | 2026-12-23 | PIN-003: burst_mode 初始化後固定，不動態切換。 |
| v0.6 | 2026-12-23 | PIN-004/005: Scheduler Cache Item valid 與對應 ready。 |
| v0.7 | 2026-12-23 | PIN-004/005: multi-valid 允許；ready 成功取得對應 Item cache data 後 assert。 |
| v0.8 | 2026-12-23 | PIN-005: ready 與 valid 同時為 1 完成握手後，ready deassert。 |
| v0.9 | 2026-12-23 | PIN-006/007: AR tag 隨 AR transfer；全部對應 R DATA push 後發出刪除握手。 |
| v0.10 | 2026-12-23 | PIN-011: cache_addr_o 與對應 sch_data_valid_i[n] 配合，cache_addr_o = n。資料握手時序待確認。 |
| v0.11 | 2026-12-23 | PIN-008/009/010: Cache Read 握手為 valid/ready 同拍為 1，下一拍 data 有效。 |
| v0.12 | 2026-12-23 | PIN-012/013: RSP FIFO 資料來源與 Scheduler RSP Path 握手；取到資料後回應 ready，通常在首個 DRAM burst 發出請求。 |
| v0.13 | 2026-12-23 | PIN-012/013: Scheduler 決定 RSP Path 請求，本模組被動接收且不限制 burst 次序；握手完成後 valid/ready 皆於下一拍 deassert。 |
| v0.14 | 2026-12-23 | PIN-014/015/016: RSP FIFO 提前備妥資料，valid 高時同拍 data 有效；FIFO valid/ready 握手完成觸發 rsp_path_ready_o。 |
| v0.15 | 2026-12-23 | PIN-013/015: FIFO ready 由 parent axi_rd_cvt 產生（scope 外）；FIFO 第 T 拍握手，rsp_path_ready_o 可於 T 或 T+1 拍 assert。 |
| v0.16 | 2026-12-23 | PIN-017: Read Buffer 儲存 AXI AR transaction 資訊；bit field 定義及 PIN-018/019 握手待確認。 |
| v0.17 | 2026-12-23 | PIN-017/018: rd_buf_valid_i = 1 時，rd_buf_data_i 同拍有效。 |
| v0.18 | 2026-12-23 | PIN-020–024: AXI R 輸出送往 R FIFO，rready/rvalid 握手；RLAST/RRESP 與 RVALID 同拍有效；資料切割與 Response 規則待補。 |
| v0.19 | 2026-12-25 | 整合 12/25 確認事項：AR packed layout、DRAM/RSP 寬度、各介面握手、Single Active AR、INCR/WRAP、BL8 完整接收及 collection/segment；取代先前衝突時序/數值。 |
| v0.20 | 2026-12-25 | 確認 WRAP 跨物理 burst 的回繞重訪會由 Scheduler 重送。 |
| v0.21 | 2026-12-25 | 確認同一物理 burst 內 WRAP 回繞亦由 Scheduler 重送。 |
| v0.22 | 2026-12-25 | 確認 Scheduler request/RSP FIFO transfer 不早於對應 rd_buf_valid_i。 |
| v0.23 | 2026-12-25 | 確認 RSP Path Valid 先於 Cache Valid、RSP request 優先。 |
| v0.24 | 2026-12-25 | 確認 AXI/DRAM Data Width、Cache Entry Num 與 ARLEN_WIDTH 合法範圍。 |
| v0.25 | 2026-12-25 | 確認跨 Burst 等待允許空拍；功能 RTL v1、self-checking TB、120 AR/2310 R beats/3825 blocks 模擬通過；Yosys 結構檢查 0 problems。 |
