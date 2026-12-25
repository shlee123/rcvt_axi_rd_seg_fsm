# Port inventory (updated 2026-12-25)

| Direction | Signal | Width expression | Default bits |
|---|---|---|---:|
| input | `clk_i` | 1 | 1 |
| input | `rst_n_i` | 1 | 1 |
| input | `burst_mode` | 1 | 1 |
| input | `sch_data_valid_i` | CACHE_ENTRY_NUM | 32 |
| output reg | `sch_data_ready_o` | CACHE_ENTRY_NUM | 32 |
| input | `artag_del_valid_i` | 1 | 1 |
| output reg | `artag_del_ready_o` | 1 | 1 |
| input | `cache_data_i` | DRAM_BURST_WIDTH | 4096 |
| input | `cache_valid_i` | 1 | 1 |
| output reg | `cache_ready_o` | 1 | 1 |
| output reg | `cache_addr_o` | CACHE_ENTRY_NUM_LOG2 | 5 |
| input | `rsp_path_valid_i` | 1 | 1 |
| output reg | `rsp_path_ready_o` | 1 | 1 |
| input | `tile_rsp_rd_data_i` | RSP_FIFO_WIDTH | 2048 |
| input | `tile_rsp_rd_ready_i` | 1 | 1 |
| input | `tile_rsp_rd_valid_i` | 1 | 1 |
| input | `rd_buf_data_i` | AR_FIFO_WIDTH | 51 |
| input | `rd_buf_valid_i` | 1 | 1 |
| output reg | `rd_buf_ready_o` | 1 | 1 |
| input | `rd_cvt_rready_i` | 1 | 1 |
| output | `rd_cvt_rvalid_o` | 1 | 1 |
| output reg | `rd_cvt_rdata_o` | AXI_DATA_WIDTH | 1024 |
| output reg | `rd_cvt_rlast_o` | 1 | 1 |
| output reg | `rd_cvt_rresp_o` | 2 | 2 |

Note: `tile_rsp_rd_ready_i` is an input and `rd_cvt_rvalid_o` is an output net exactly as shown. Behavior and AR FIFO bit fields are defined in specification.md v0.19; this table is the port inventory.
