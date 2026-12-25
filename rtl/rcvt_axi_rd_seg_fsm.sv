// Interface declarations and parameter defaults updated per confirmed specification v0.19.
// Functional v1 implementation: one active AR, passive Scheduler, collection/segment.
// See doc/specification.md. Functional verification required before integration.

module rcvt_axi_rd_seg_fsm #(
    parameter AXI_DATA_WIDTH            = 1024,
    parameter DRAM_BURST_ADDR           = 25,
    parameter DRAM_DATA_WIDTH           = 1024,
    parameter DRAM_BURST_WIDTH          = 4*DRAM_DATA_WIDTH,
    parameter DRAM_BURST_BYTES          = DRAM_BURST_WIDTH/8,
    parameter DRAM_BURST_BYTES_LOG2     = $clog2(DRAM_BURST_BYTES),
    parameter DRAM_DATA_BYTES           = DRAM_DATA_WIDTH/8,
    parameter DRAM_CH                   = 4,
    parameter RSP_FIFO_WIDTH            = 2*DRAM_DATA_WIDTH,
    parameter TIME_TAG_WIDTH            = 5,
    parameter ARLEN_WIDTH               = 9,
    parameter AR_FIFO_WIDTH             = 32+ARLEN_WIDTH+2+3+TIME_TAG_WIDTH,
    parameter CACHE_ENTRY_NUM           = 32,
    parameter CACHE_ENTRY_NUM_LOG2      = $clog2(CACHE_ENTRY_NUM)
)(
    input                                      clk_i,
    input                                      rst_n_i,

    input                                      burst_mode,
    input       [CACHE_ENTRY_NUM-1:0]          sch_data_valid_i,
    output reg  [CACHE_ENTRY_NUM-1:0]          sch_data_ready_o,

    input                                      artag_del_valid_i,
    output reg                                 artag_del_ready_o,

    input       [DRAM_BURST_WIDTH-1:0]         cache_data_i,
    input                                      cache_valid_i,
    output reg                                 cache_ready_o,
    output reg  [CACHE_ENTRY_NUM_LOG2-1:0]     cache_addr_o,

    input                                      rsp_path_valid_i, // Scheduler RSP FIFO request (held until response)
    output reg                                 rsp_path_ready_o,
    input       [RSP_FIFO_WIDTH-1:0]           tile_rsp_rd_data_i,
    input                                      tile_rsp_rd_ready_i,
    input                                      tile_rsp_rd_valid_i,

    input       [AR_FIFO_WIDTH-1:0]            rd_buf_data_i,
    input                                      rd_buf_valid_i,
    output reg                                 rd_buf_ready_o,

    input                                      rd_cvt_rready_i,
    output                                     rd_cvt_rvalid_o,
    output reg  [AXI_DATA_WIDTH-1:0]           rd_cvt_rdata_o,
    output reg                                 rd_cvt_rlast_o,
    output reg  [1:0]                          rd_cvt_rresp_o
);

    localparam DRAM_BURST8_WIDTH      = DRAM_BURST_WIDTH*2;
    localparam DRAM_BURST8_BYTES      = DRAM_BURST_BYTES*2;
    localparam DRAM_BURST8_BYTES_LOG2 = $clog2(DRAM_BURST8_BYTES);
    localparam AXI_DRAM_RATIO         = (AXI_DATA_WIDTH >= DRAM_BURST_WIDTH) ?
                                        (AXI_DATA_WIDTH / DRAM_BURST_WIDTH) : 1;

    // AR FIFO packed layout, LSB to MSB. ARORDER is reserved/unused.
    localparam AR_ADDR_LSB  = 0;
    localparam ARLEN_LSB    = AR_ADDR_LSB+32;
    localparam ARBURST_LSB  = ARLEN_LSB+ARLEN_WIDTH;
    localparam ARSIZE_LSB   = ARBURST_LSB+2;
    localparam ARORDER_LSB  = ARSIZE_LSB+3;
    localparam AR_LAYOUT_WIDTH = ARORDER_LSB+TIME_TAG_WIDTH;

    // First functional implementation. Independent ingress staging and AXI
    // output register provide backpressure without gating RVALID with RREADY.
    localparam integer AXI_BYTES = AXI_DATA_WIDTH/8;
    localparam integer AXI_BYTES_LOG2 = $clog2(AXI_BYTES);
    localparam integer WINDOW_WIDTH = (AXI_DATA_WIDTH > DRAM_BURST_WIDTH) ?
                                      AXI_DATA_WIDTH : DRAM_BURST_WIDTH;
    localparam integer WINDOW_BYTES = WINDOW_WIDTH/8;
    localparam integer WINDOW_CHUNKS = WINDOW_WIDTH/DRAM_BURST_WIDTH;
    localparam integer SLOT_BITS = (WINDOW_CHUNKS > 1) ? $clog2(WINDOW_CHUNKS) : 1;
    localparam [31:0] DRAM_MASK = DRAM_BURST_BYTES-1;
    localparam [31:0] WINDOW_MASK = WINDOW_BYTES-1;

    localparam [1:0] IDLE = 2'd0, ACTIVE = 2'd1, RETIRE = 2'd2;
    reg [1:0] state;
    reg [ARLEN_WIDTH-1:0] beat_count, beat_total;
    reg [31:0] beat_addr, beat_bytes, wrap_base, wrap_mask;
    reg [31:0] phase_start, phase_end, tail_start, tail_end;
    reg [31:0] receive_addr, receive_limit;
    reg wrap_enabled, wrap_tail, beat_epoch, receive_epoch, receive_done;

    // Two raw ingress buffers: parent RSP pop cannot be throttled directly;
    // Cache can be throttled by cache_ready_o. An initiated Cache read is
    // committed before another source, otherwise RSP request has priority.
    reg [DRAM_BURST_WIDTH-1:0] rsp_buffer, cache_buffer;
    reg rsp_half, rsp_full, cache_inflight, cache_full;
    reg [WINDOW_WIDTH-1:0] window_data;
    reg [WINDOW_CHUNKS-1:0] window_valid;
    reg rvalid_q;

    wire [31:0] in_addr = rd_buf_data_i[AR_ADDR_LSB+:32];
    wire [ARLEN_WIDTH-1:0] in_beats = rd_buf_data_i[ARLEN_LSB+:ARLEN_WIDTH];
    wire [1:0] in_burst = rd_buf_data_i[ARBURST_LSB+:2];
    wire [2:0] in_size = rd_buf_data_i[ARSIZE_LSB+:3];
    wire [31:0] in_beat_bytes = 32'd1 << in_size;
    wire [31:0] in_total_bytes = 32'(in_beats) << in_size;
    wire in_wrap = in_burst == 2'b10;
    wire [31:0] in_wrap_mask = in_total_bytes - 32'd1;
    wire [31:0] in_wrap_base = in_addr & ~in_wrap_mask;
    wire [31:0] in_first_end = in_wrap ? (in_wrap_base | in_wrap_mask) :
            ((in_addr & ~(in_beat_bytes-32'd1)) + in_total_bytes - 32'd1);
    wire [31:0] in_physical_mask = burst_mode ? 32'(DRAM_BURST8_BYTES-1) : DRAM_MASK;
    wire [31:0] in_last_half = burst_mode ? 32'(DRAM_BURST_BYTES) : 32'd0;
    wire [31:0] in_first_block = in_addr & ~in_physical_mask;
    wire [31:0] in_first_limit = (in_first_end & ~in_physical_mask) + in_last_half;
    wire [31:0] in_tail_limit = ((in_addr-32'd1) & ~in_physical_mask) + in_last_half;
    wire start_ar = (state==IDLE) && rd_buf_valid_i;

    // Receive plan: each monotonic AXI address range is expanded to its
    // complete physical BL4/BL8 boundaries. WRAP enters a fresh epoch,
    // including when both ranges share the same physical burst.
    wire [31:0] rx_low = receive_epoch ? tail_start : phase_start;
    wire [31:0] rx_high = receive_epoch ? tail_end : phase_end;
    wire rx_used = (receive_addr <= rx_high) &&
                   ((receive_addr | DRAM_MASK) >= rx_low);
    wire [31:0] beat_window = beat_addr & ~WINDOW_MASK;
    wire [31:0] receive_window = receive_addr & ~WINDOW_MASK;
    wire rx_matches = (receive_window==beat_window) && (receive_epoch==beat_epoch);
    wire can_consume = (state==ACTIVE) && !receive_done &&
                       (!rx_used || rx_matches);
    wire [CACHE_ENTRY_NUM_LOG2-1:0] receive_index =
                         CACHE_ENTRY_NUM_LOG2'(receive_addr >> DRAM_BURST_BYTES_LOG2);
    wire [SLOT_BITS-1:0] receive_slot = WINDOW_CHUNKS==1 ? {SLOT_BITS{1'b0}} :
                         SLOT_BITS'(receive_addr >> DRAM_BURST_BYTES_LOG2);

    wire cache_commit = cache_full && can_consume && sch_data_valid_i[receive_index];
    wire rsp_commit = !cache_inflight && !cache_full && rsp_full &&
                      can_consume && rsp_path_valid_i;
    wire commit = cache_commit || rsp_commit;
    wire load_window = commit && rx_used;
    wire [DRAM_BURST_WIDTH-1:0] committed_data =
                       cache_commit ? cache_buffer : rsp_buffer;

    wire fifo_fire = tile_rsp_rd_valid_i && tile_rsp_rd_ready_i;
    wire rsp_take = rst_n_i && fifo_fire && rsp_path_valid_i && !rsp_full &&
                    ((state==ACTIVE && !receive_done) || start_ar);
    wire cache_begin = cache_valid_i && cache_ready_o;

    always @* begin
        sch_data_ready_o = '0;
        if (rst_n_i && cache_commit)
            sch_data_ready_o[receive_index] = 1'b1;
        cache_addr_o = '0;
        if (rst_n_i && state==ACTIVE && !receive_done)
            cache_addr_o = receive_index;
        cache_ready_o = rst_n_i && state==ACTIVE && !receive_done &&
                       !cache_inflight && !cache_full &&
                       !rsp_path_valid_i && !rsp_half && !rsp_full &&
                       sch_data_valid_i[receive_index];
        rsp_path_ready_o = rst_n_i && rsp_commit;
        // Tag delete and AR buffer release are atomic.
        artag_del_ready_o = rst_n_i && state==RETIRE &&
                            artag_del_valid_i && rd_buf_valid_i;
        rd_buf_ready_o = artag_del_ready_o;
        rd_cvt_rresp_o = 2'b00;
    end

    // Output pipeline: when the current beat is accepted, evaluate the
    // following beat from the existing window to support consecutive beats.
    assign rd_cvt_rvalid_o = rvalid_q;
    wire rfire = rvalid_q && rd_cvt_rready_i;
    wire final_fire = rfire && rd_cvt_rlast_o;
    wire [31:0] step_addr = (beat_addr & ~(beat_bytes-32'd1)) + beat_bytes;
    wire [31:0] next_addr = wrap_enabled ?
                         (wrap_base | (step_addr & wrap_mask)) : step_addr;
    wire next_epoch = beat_epoch || (wrap_enabled && next_addr<beat_addr);
    wire [31:0] issue_addr = rfire ? next_addr : beat_addr;
    wire issue_epoch = rfire ? next_epoch : beat_epoch;
    wire [ARLEN_WIDTH-1:0] issue_count = rfire ? beat_count+{{(ARLEN_WIDTH-1){1'b0}},1'b1} : beat_count;
    wire [31:0] issue_window = issue_addr & ~WINDOW_MASK;
    wire [31:0] issue_end = (issue_addr & ~(beat_bytes-32'd1))+beat_bytes-32'd1;
    wire issue_last = issue_count == beat_total-{{(ARLEN_WIDTH-1){1'b0}},1'b1};
    wire [WINDOW_CHUNKS-1:0] required_chunks;
    genvar k;
    generate
        for (k=0; k<WINDOW_CHUNKS; k=k+1) begin : g_required
            wire [31:0] chunk_base = issue_window + 32'(k*DRAM_BURST_BYTES);
            assign required_chunks[k] = (issue_addr <= (chunk_base | DRAM_MASK)) &&
                                        (issue_end >= chunk_base);
        end
    endgenerate
    wire word_available = (issue_window==beat_window) && (issue_epoch==beat_epoch) &&
                          (required_chunks != '0) &&
                          ((window_valid & required_chunks)==required_chunks);
    wire issue = rst_n_i && state==ACTIVE && !final_fire &&
                 (!rvalid_q || rd_cvt_rready_i) && word_available &&
                 (!issue_last || receive_done);
    wire [AXI_DATA_WIDTH-1:0] issue_data;
    generate
        if (AXI_DATA_WIDTH < DRAM_BURST_WIDTH) begin : g_segment
            localparam integer SEG_BITS = $clog2(DRAM_BURST_WIDTH/AXI_DATA_WIDTH);
            wire [SEG_BITS-1:0] word_index = SEG_BITS'(issue_addr >> AXI_BYTES_LOG2);
            assign issue_data = window_data[word_index*AXI_DATA_WIDTH+:AXI_DATA_WIDTH];
        end else begin : g_collect
            for (k=0;k<WINDOW_CHUNKS;k=k+1) begin : g_lane
                assign issue_data[k*DRAM_BURST_WIDTH+:DRAM_BURST_WIDTH] =
                    window_valid[k] ? window_data[k*DRAM_BURST_WIDTH+:DRAM_BURST_WIDTH] : '0;
            end
        end
    endgenerate

    // Data registers deliberately do not use reset; metadata is reset below.
    always @(posedge clk_i) begin
        if (rsp_take && !rsp_half)
            rsp_buffer[0+:RSP_FIFO_WIDTH] <= tile_rsp_rd_data_i;
        if (rsp_take && rsp_half)
            rsp_buffer[RSP_FIFO_WIDTH+:RSP_FIFO_WIDTH] <= tile_rsp_rd_data_i;
        if (cache_inflight)
            cache_buffer <= cache_data_i;
        if (load_window)
            window_data[receive_slot*DRAM_BURST_WIDTH+:DRAM_BURST_WIDTH] <= committed_data;
        if (issue)
            rd_cvt_rdata_o <= issue_data;
    end

    always @(posedge clk_i or negedge rst_n_i) begin
        if (!rst_n_i) begin
            state <= IDLE;
            beat_count <= '0;
            beat_total <= '0;
            beat_addr <= '0;
            beat_bytes <= '0;
            wrap_base <= '0;
            wrap_mask <= '0;
            phase_start <= '0;
            phase_end <= '0;
            tail_start <= '0;
            tail_end <= '0;
            receive_addr <= '0;
            receive_limit <= '0;
            wrap_enabled <= 1'b0;
            wrap_tail <= 1'b0;
            beat_epoch <= 1'b0;
            receive_epoch <= 1'b0;
            receive_done <= 1'b0;
            cache_inflight <= 1'b0;
            cache_full <= 1'b0;
            rsp_half <= 1'b0;
            rsp_full <= 1'b0;
            window_valid <= '0;
            rvalid_q <= 1'b0;
            rd_cvt_rlast_o <= 1'b0;
        end else begin
            // RSP data may start on the same edge as the AR becomes valid.
            if (rsp_take) begin
                rsp_half <= !rsp_half;
                if (rsp_half)
                    rsp_full <= 1'b1;
            end
            if (rsp_commit)
                rsp_full <= 1'b0;

            if (cache_begin)
                cache_inflight <= 1'b1;
            if (cache_inflight) begin
                cache_inflight <= 1'b0;
                cache_full <= 1'b1;
            end
            if (cache_commit)
                cache_full <= 1'b0;

            if (load_window)
                window_valid[receive_slot] <= 1'b1;

            if (start_ar) begin
                state <= ACTIVE;
                beat_total <= in_beats;
                beat_count <= '0;
                beat_addr <= in_addr;
                beat_bytes <= in_beat_bytes;
                wrap_enabled <= in_wrap;
                wrap_base <= in_wrap_base;
                wrap_mask <= in_wrap_mask;
                phase_start <= in_addr;
                phase_end <= in_first_end;
                tail_start <= in_wrap_base;
                tail_end <= in_addr-32'd1;
                wrap_tail <= in_wrap && (in_addr!=in_wrap_base);
                receive_addr <= in_first_block;
                receive_limit <= in_first_limit;
                receive_done <= 1'b0;
                receive_epoch <= 1'b0;
                beat_epoch <= 1'b0;
                window_valid <= '0;
                rvalid_q <= 1'b0;
                rd_cvt_rlast_o <= 1'b0;
            end
            // Advance receive plan only after Scheduler acknowledgement.
            if (commit) begin
                if (receive_addr==receive_limit) begin
                    if (wrap_tail && !receive_epoch) begin
                        receive_epoch <= 1'b1;
                        receive_addr <= wrap_base & ~in_physical_mask;
                        receive_limit <= (tail_end & ~in_physical_mask)+in_last_half;
                    end else begin
                        receive_done <= 1'b1;
                    end
                end else begin
                    receive_addr <= receive_addr + 32'(DRAM_BURST_BYTES);
                end
            end
            // RDATA and metadata are held during a stalled output.
            if (rfire) begin
                rvalid_q <= 1'b0;
                rd_cvt_rlast_o <= 1'b0;
                if (final_fire) begin
                    state <= RETIRE;
                    window_valid <= '0;
                end else begin
                    beat_count <= beat_count+{{(ARLEN_WIDTH-1){1'b0}},1'b1};
                    beat_addr <= next_addr;
                    beat_epoch <= next_epoch;
                    if (((next_addr & ~WINDOW_MASK)!=beat_window) ||
                        next_epoch!=beat_epoch)
                        window_valid <= '0;
                end
            end
            if (issue) begin
                rvalid_q <= 1'b1;
                rd_cvt_rlast_o <= issue_last;
            end
            if (state==RETIRE && artag_del_ready_o && artag_del_valid_i &&
                rd_buf_ready_o && rd_buf_valid_i) begin
                state <= IDLE;
            end
        end
    end

`ifndef SYNTHESIS
    initial begin
        if (AXI_DATA_WIDTH<8 || AXI_DATA_WIDTH>1024 ||
            (AXI_DATA_WIDTH & (AXI_DATA_WIDTH-1))!=0 ||
            DRAM_DATA_WIDTH<8 || DRAM_DATA_WIDTH>1024 ||
            (DRAM_DATA_WIDTH & (DRAM_DATA_WIDTH-1))!=0 ||
            CACHE_ENTRY_NUM<2 || (CACHE_ENTRY_NUM & (CACHE_ENTRY_NUM-1))!=0 ||
            ARLEN_WIDTH<1 || TIME_TAG_WIDTH<1 ||
            DRAM_BURST_WIDTH!=4*DRAM_DATA_WIDTH ||
            RSP_FIFO_WIDTH!=2*DRAM_DATA_WIDTH ||
            DRAM_BURST_BYTES!=DRAM_BURST_WIDTH/8 ||
            DRAM_DATA_BYTES!=DRAM_DATA_WIDTH/8 ||
            DRAM_BURST_BYTES_LOG2!=$clog2(DRAM_BURST_BYTES) ||
            AR_FIFO_WIDTH!=AR_LAYOUT_WIDTH ||
            CACHE_ENTRY_NUM_LOG2!=$clog2(CACHE_ENTRY_NUM))
            $fatal(1, "Illegal rcvt_axi_rd_seg_fsm parameter combination");
    end
`endif
endmodule
