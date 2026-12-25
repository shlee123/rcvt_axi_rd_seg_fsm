`timescale 1ns/1ps
// Interface-only smoke check. No functional behavior is asserted.
module rcvt_axi_rd_seg_fsm_io_case #(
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
) ();
    reg                                  clk_i = '0;
    reg                                  rst_n_i = '0;
    reg                                  burst_mode = '0;
    reg   [CACHE_ENTRY_NUM-1:0]          sch_data_valid_i = '0;
    wire  [CACHE_ENTRY_NUM-1:0]          sch_data_ready_o;
    reg                                  artag_del_valid_i = '0;
    wire                                 artag_del_ready_o;
    reg   [DRAM_BURST_WIDTH-1:0]         cache_data_i = '0;
    reg                                  cache_valid_i = '0;
    wire                                 cache_ready_o;
    wire  [CACHE_ENTRY_NUM_LOG2-1:0]     cache_addr_o;
    reg                                  rsp_path_valid_i = '0;
    wire                                 rsp_path_ready_o;
    reg   [RSP_FIFO_WIDTH-1:0]           tile_rsp_rd_data_i = '0;
    reg                                  tile_rsp_rd_ready_i = '0;
    reg                                  tile_rsp_rd_valid_i = '0;
    reg   [AR_FIFO_WIDTH-1:0]            rd_buf_data_i = '0;
    reg                                  rd_buf_valid_i = '0;
    wire                                 rd_buf_ready_o;
    reg                                  rd_cvt_rready_i = '0;
    wire                                 rd_cvt_rvalid_o;
    wire  [AXI_DATA_WIDTH-1:0]           rd_cvt_rdata_o;
    wire                                 rd_cvt_rlast_o;
    wire  [1:0]                          rd_cvt_rresp_o;
    rcvt_axi_rd_seg_fsm #(
        .AXI_DATA_WIDTH(AXI_DATA_WIDTH),
        .DRAM_BURST_ADDR(DRAM_BURST_ADDR),
        .DRAM_BURST_WIDTH(DRAM_BURST_WIDTH),
        .DRAM_DATA_WIDTH(DRAM_DATA_WIDTH),
        .DRAM_CH(DRAM_CH),
        .RSP_FIFO_WIDTH(RSP_FIFO_WIDTH),
        .TIME_TAG_WIDTH(TIME_TAG_WIDTH),
        .ARLEN_WIDTH(ARLEN_WIDTH),
        .CACHE_ENTRY_NUM(CACHE_ENTRY_NUM)
    ) dut (
        .clk_i(clk_i),
        .rst_n_i(rst_n_i),
        .burst_mode(burst_mode),
        .sch_data_valid_i(sch_data_valid_i),
        .sch_data_ready_o(sch_data_ready_o),
        .artag_del_valid_i(artag_del_valid_i),
        .artag_del_ready_o(artag_del_ready_o),
        .cache_data_i(cache_data_i),
        .cache_valid_i(cache_valid_i),
        .cache_ready_o(cache_ready_o),
        .cache_addr_o(cache_addr_o),
        .rsp_path_valid_i(rsp_path_valid_i),
        .rsp_path_ready_o(rsp_path_ready_o),
        .tile_rsp_rd_data_i(tile_rsp_rd_data_i),
        .tile_rsp_rd_ready_i(tile_rsp_rd_ready_i),
        .tile_rsp_rd_valid_i(tile_rsp_rd_valid_i),
        .rd_buf_data_i(rd_buf_data_i),
        .rd_buf_valid_i(rd_buf_valid_i),
        .rd_buf_ready_o(rd_buf_ready_o),
        .rd_cvt_rready_i(rd_cvt_rready_i),
        .rd_cvt_rvalid_o(rd_cvt_rvalid_o),
        .rd_cvt_rdata_o(rd_cvt_rdata_o),
        .rd_cvt_rlast_o(rd_cvt_rlast_o),
        .rd_cvt_rresp_o(rd_cvt_rresp_o)
    );

    initial begin
        if (dut.AXI_DATA_WIDTH !== AXI_DATA_WIDTH) $fatal(1, "Parameter AXI_DATA_WIDTH mismatch");
        if (dut.DRAM_BURST_ADDR !== DRAM_BURST_ADDR) $fatal(1, "Parameter DRAM_BURST_ADDR mismatch");
        if (dut.DRAM_BURST_WIDTH !== DRAM_BURST_WIDTH) $fatal(1, "Parameter DRAM_BURST_WIDTH mismatch");
        if (dut.DRAM_BURST_BYTES !== DRAM_BURST_BYTES) $fatal(1, "Parameter DRAM_BURST_BYTES mismatch");
        if (dut.DRAM_BURST_BYTES_LOG2 !== DRAM_BURST_BYTES_LOG2) $fatal(1, "Parameter DRAM_BURST_BYTES_LOG2 mismatch");
        if (dut.DRAM_DATA_WIDTH !== DRAM_DATA_WIDTH) $fatal(1, "Parameter DRAM_DATA_WIDTH mismatch");
        if (dut.DRAM_DATA_BYTES !== DRAM_DATA_BYTES) $fatal(1, "Parameter DRAM_DATA_BYTES mismatch");
        if (dut.DRAM_CH !== DRAM_CH) $fatal(1, "Parameter DRAM_CH mismatch");
        if (dut.RSP_FIFO_WIDTH !== RSP_FIFO_WIDTH) $fatal(1, "Parameter RSP_FIFO_WIDTH mismatch");
        if (dut.TIME_TAG_WIDTH !== TIME_TAG_WIDTH) $fatal(1, "Parameter TIME_TAG_WIDTH mismatch");
        if (dut.ARLEN_WIDTH !== ARLEN_WIDTH) $fatal(1, "Parameter ARLEN_WIDTH mismatch");
        if (dut.AR_LAYOUT_WIDTH !== AR_FIFO_WIDTH) $fatal(1, "AR packed layout width mismatch");
        if (dut.AR_ADDR_LSB !== 0 || dut.ARLEN_LSB !== 32 || dut.ARBURST_LSB !== 32+ARLEN_WIDTH || dut.ARSIZE_LSB !== 34+ARLEN_WIDTH || dut.ARORDER_LSB !== 37+ARLEN_WIDTH) $fatal(1, "AR packed field offset mismatch");
        if (dut.AR_FIFO_WIDTH !== AR_FIFO_WIDTH) $fatal(1, "Parameter AR_FIFO_WIDTH mismatch");
        if (dut.CACHE_ENTRY_NUM !== CACHE_ENTRY_NUM) $fatal(1, "Parameter CACHE_ENTRY_NUM mismatch");
        if (dut.CACHE_ENTRY_NUM_LOG2 !== CACHE_ENTRY_NUM_LOG2) $fatal(1, "Parameter CACHE_ENTRY_NUM_LOG2 mismatch");
        if ($bits(dut.clk_i) != 1) $fatal(1, "Port clk_i width mismatch");
        if ($bits(dut.rst_n_i) != 1) $fatal(1, "Port rst_n_i width mismatch");
        if ($bits(dut.burst_mode) != 1) $fatal(1, "Port burst_mode width mismatch");
        if ($bits(dut.sch_data_valid_i) != CACHE_ENTRY_NUM) $fatal(1, "Port sch_data_valid_i width mismatch");
        if ($bits(dut.sch_data_ready_o) != CACHE_ENTRY_NUM) $fatal(1, "Port sch_data_ready_o width mismatch");
        if ($bits(dut.artag_del_valid_i) != 1) $fatal(1, "Port artag_del_valid_i width mismatch");
        if ($bits(dut.artag_del_ready_o) != 1) $fatal(1, "Port artag_del_ready_o width mismatch");
        if ($bits(dut.cache_data_i) != DRAM_BURST_WIDTH) $fatal(1, "Port cache_data_i width mismatch");
        if ($bits(dut.cache_valid_i) != 1) $fatal(1, "Port cache_valid_i width mismatch");
        if ($bits(dut.cache_ready_o) != 1) $fatal(1, "Port cache_ready_o width mismatch");
        if ($bits(dut.cache_addr_o) != CACHE_ENTRY_NUM_LOG2) $fatal(1, "Port cache_addr_o width mismatch");
        if ($bits(dut.rsp_path_valid_i) != 1) $fatal(1, "Port rsp_path_valid_i width mismatch");
        if ($bits(dut.rsp_path_ready_o) != 1) $fatal(1, "Port rsp_path_ready_o width mismatch");
        if ($bits(dut.tile_rsp_rd_data_i) != RSP_FIFO_WIDTH) $fatal(1, "Port tile_rsp_rd_data_i width mismatch");
        if ($bits(dut.tile_rsp_rd_ready_i) != 1) $fatal(1, "Port tile_rsp_rd_ready_i width mismatch");
        if ($bits(dut.tile_rsp_rd_valid_i) != 1) $fatal(1, "Port tile_rsp_rd_valid_i width mismatch");
        if ($bits(dut.rd_buf_data_i) != AR_FIFO_WIDTH) $fatal(1, "Port rd_buf_data_i width mismatch");
        if ($bits(dut.rd_buf_valid_i) != 1) $fatal(1, "Port rd_buf_valid_i width mismatch");
        if ($bits(dut.rd_buf_ready_o) != 1) $fatal(1, "Port rd_buf_ready_o width mismatch");
        if ($bits(dut.rd_cvt_rready_i) != 1) $fatal(1, "Port rd_cvt_rready_i width mismatch");
        if ($bits(dut.rd_cvt_rvalid_o) != 1) $fatal(1, "Port rd_cvt_rvalid_o width mismatch");
        if ($bits(dut.rd_cvt_rdata_o) != AXI_DATA_WIDTH) $fatal(1, "Port rd_cvt_rdata_o width mismatch");
        if ($bits(dut.rd_cvt_rlast_o) != 1) $fatal(1, "Port rd_cvt_rlast_o width mismatch");
        if ($bits(dut.rd_cvt_rresp_o) != 2) $fatal(1, "Port rd_cvt_rresp_o width mismatch");
        rd_buf_data_i = {{TIME_TAG_WIDTH{1'b1}}, 3'b101, 2'b10, {ARLEN_WIDTH{1'b1}}, 32'h1122aabb};
        #0;
        if (dut.rd_buf_data_i[dut.AR_ADDR_LSB+:32] !== 32'h1122aabb || dut.rd_buf_data_i[dut.ARLEN_LSB+:ARLEN_WIDTH] !== {ARLEN_WIDTH{1'b1}} || dut.rd_buf_data_i[dut.ARBURST_LSB+:2] !== 2'b10 || dut.rd_buf_data_i[dut.ARSIZE_LSB+:3] !== 3'b101 || dut.rd_buf_data_i[dut.ARORDER_LSB+:TIME_TAG_WIDTH] !== {TIME_TAG_WIDTH{1'b1}}) $fatal(1, "AR field placement mismatch");
        $display("IO widths PASS (AXI=%0d DRAM_BURST=%0d CACHE_ENTRIES=%0d RSP=%0d AR=%0d ARLEN=%0d TIME_TAG=%0d)", AXI_DATA_WIDTH, DRAM_BURST_WIDTH, CACHE_ENTRY_NUM, RSP_FIFO_WIDTH, AR_FIFO_WIDTH, ARLEN_WIDTH, TIME_TAG_WIDTH);
    end
endmodule

module tb_rcvt_axi_rd_seg_fsm;
    rcvt_axi_rd_seg_fsm_io_case default_case();
    rcvt_axi_rd_seg_fsm_io_case #(
        .AXI_DATA_WIDTH(64), .DRAM_BURST_ADDR(20),
        .DRAM_DATA_WIDTH(32), .DRAM_CH(4), .ARLEN_WIDTH(7),
        .TIME_TAG_WIDTH(7), .CACHE_ENTRY_NUM(16)
    ) segment_case();
    rcvt_axi_rd_seg_fsm_io_case #(
        .AXI_DATA_WIDTH(128), .DRAM_DATA_WIDTH(32),
        .ARLEN_WIDTH(8), .TIME_TAG_WIDTH(3), .CACHE_ENTRY_NUM(16)
    ) equal_case();
    rcvt_axi_rd_seg_fsm_io_case #(
        .AXI_DATA_WIDTH(256), .DRAM_DATA_WIDTH(32),
        .ARLEN_WIDTH(10), .TIME_TAG_WIDTH(6), .CACHE_ENTRY_NUM(8)
    ) collection_case();
    initial begin
        $dumpfile("build/rcvt_axi_rd_seg_fsm.vcd");
        $dumpvars(0, tb_rcvt_axi_rd_seg_fsm);
        #1;
        $display("IO CHECK PASS (interface and field layout only)");
        $finish;
    end
endmodule
