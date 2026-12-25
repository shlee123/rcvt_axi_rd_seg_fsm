`timescale 1ns/1ps
// Pin-level functional scoreboard. Scheduler generates ordered physical
// burst visits from actual AXI beat addresses, including WRAP re-visits.
module rcvt_function_case #(
    parameter integer AXI_W=1024, DRAM_W=1024, CASE_ID=0
)(output reg done);
    localparam integer A_BYTES=AXI_W/8, D_WIDTH=4*DRAM_W,
                       D_BYTES=D_WIDTH/8, R_WIDTH=2*DRAM_W,
                       R_BYTES=R_WIDTH/8, CACHE_N=32, IDX_W=$clog2(CACHE_N),
                       ALOG=$clog2(A_BYTES), ARLEN_W=9, TAG_W=5,
                       AR_W=32+ARLEN_W+2+3+TAG_W;
    reg clk=0;
    always #5 clk=~clk;
    reg rst_n=1, mode=0;
    reg [CACHE_N-1:0] sch_valid=0;
    wire [CACHE_N-1:0] sch_ready;
    reg tag_valid=0;
    wire tag_ready;
    reg [D_WIDTH-1:0] cache_data=0;
    reg cache_valid=0;
    wire cache_ready;
    wire [IDX_W-1:0] cache_index;
    reg rsp_valid=0;
    wire rsp_ready;
    reg [R_WIDTH-1:0] tile_data=0;
    reg tile_ready=0, tile_valid=0;
    reg [AR_W-1:0] ar_data=0;
    reg ar_valid=0;
    wire ar_ready;
    reg rready=0;
    wire rvalid, rlast;
    wire [AXI_W-1:0] rdata;
    wire [1:0] rresp;
    rcvt_axi_rd_seg_fsm #(.AXI_DATA_WIDTH(AXI_W),.DRAM_DATA_WIDTH(DRAM_W),
                         .ARLEN_WIDTH(ARLEN_W),.TIME_TAG_WIDTH(TAG_W),
                         .CACHE_ENTRY_NUM(CACHE_N)) dut(
        .clk_i(clk),.rst_n_i(rst_n),.burst_mode(mode),
        .sch_data_valid_i(sch_valid),.sch_data_ready_o(sch_ready),
        .artag_del_valid_i(tag_valid),.artag_del_ready_o(tag_ready),
        .cache_data_i(cache_data),.cache_valid_i(cache_valid),.cache_ready_o(cache_ready),
        .cache_addr_o(cache_index),.rsp_path_valid_i(rsp_valid),.rsp_path_ready_o(rsp_ready),
        .tile_rsp_rd_data_i(tile_data),.tile_rsp_rd_ready_i(tile_ready),
        .tile_rsp_rd_valid_i(tile_valid),.rd_buf_data_i(ar_data),.rd_buf_valid_i(ar_valid),
        .rd_buf_ready_o(ar_ready),.rd_cvt_rready_i(rready),.rd_cvt_rvalid_o(rvalid),
        .rd_cvt_rdata_o(rdata),.rd_cvt_rlast_o(rlast),.rd_cvt_rresp_o(rresp)
    );
    integer blocks[0:4095];
    integer block_count, acknowledged, receive_beats, transaction_count=0;
    integer rsp_transfers, rsp_acks, cache_acks;
    integer cycle_count=0, stall_mode=0, begin_cycle=0;
    reg running=0;
    reg source_done=0;
    reg was_stall=0;
    reg [AXI_W-1:0] held_data;
    reg held_last;
    reg [1:0] held_resp;
    integer total_beats=0, total_blocks=0, stall_cycles=0;
    integer total_rsp=0, total_cache=0, delayed_rsp_acks=0;
    integer txn_stall_run=0, txn_max_stall=0, txn_last_stalls=0, txn_delayed_rsp=0;
    integer cov_phase=0;
    // Measured stalls, not the requested stimulus profile, determine coverage.

    function automatic [7:0] mem_byte(input integer address);
        reg [31:0] mix;
        begin
            mix = 32'(address) ^ (32'(address)>>7) ^
                  (32'(address)>>15) ^ (32'(address)*32'h45d9f3b) ^
                  (32'(transaction_count)*32'h9e3779b9);
            mem_byte = mix[7:0] ^ mix[15:8] ^ mix[23:16] ^ mix[31:24];
        end
    endfunction
    function automatic [D_WIDTH-1:0] cache_word(input integer address);
        integer j;
        begin
            for(j=0;j<D_BYTES;j=j+1) cache_word[j*8+:8]=mem_byte(address+j);
        end
    endfunction
    function automatic [R_WIDTH-1:0] rsp_word(input integer address);
        integer j;
        begin
            for(j=0;j<R_BYTES;j=j+1) rsp_word[j*8+:8]=mem_byte(address+j);
        end
    endfunction
    function automatic integer next_beat(input integer address, size_bytes, count, first, kind);
        integer n,boundary;
        begin
            n=((address/size_bytes)+1)*size_bytes;
            if(kind==2) begin
                boundary=(first/(size_bytes*count))*(size_bytes*count);
                if(n==boundary+size_bytes*count) n=boundary;
            end
            next_beat=n;
        end
    endfunction

    always @(negedge clk) begin
        if (!rst_n || !running) rready=0;
        else if(stall_mode==0) rready=1;
        else if(stall_mode==1) rready=(cycle_count%7 != 3 && cycle_count%7 != 4);
        else if(stall_mode==2) begin
            if(cycle_count-begin_cycle<35) rready=0;
            else rready=(cycle_count%5 != 2);
        end else if(stall_mode==3) rready=(txn_max_stall>=2);
        else if(stall_mode==4) rready=(txn_max_stall>=35);
        else rready=!(rvalid && rlast && txn_last_stalls<3);
    end
    always @(posedge clk) begin
        cycle_count=cycle_count+1;
        if (!rst_n) was_stall=0;
        else begin
            if(was_stall && (rvalid!==1'b1 || rdata!==held_data ||
                             rlast!==held_last || rresp!==held_resp))
                $fatal(1,"case %0d transaction %0d output changed during stall",CASE_ID,transaction_count);
            was_stall=rvalid && !rready;
            if(was_stall) begin
                held_data=rdata; held_last=rlast; held_resp=rresp;
                stall_cycles=stall_cycles+1;
                txn_stall_run=txn_stall_run+1;
                if(txn_stall_run>txn_max_stall) txn_max_stall=txn_stall_run;
                if(rlast) txn_last_stalls=txn_last_stalls+1;
            end else txn_stall_run=0;
            if(rsp_valid && (cache_ready || sch_ready!='0))
                $fatal(1,"case %0d Cache processed before RSP completion",CASE_ID);
            // LAST must not be presented early, even when RREADY is low.
            if(running && rvalid && rlast && acknowledged!=block_count)
                $fatal(1,"case %0d RLAST presented before all source ACKs (%0d/%0d)",
                       CASE_ID,acknowledged,block_count);
            if(ar_ready!==tag_ready)
                $fatal(1,"case %0d AR and tag ready differ",CASE_ID);
            if((ar_ready || tag_ready) && (!tag_valid || !ar_valid))
                $fatal(1,"case %0d premature retire",CASE_ID);
        end
    end

    task automatic send_rsp(input integer address, gap, next_cache_addr);
        integer w;
        reg ack_seen;
        begin
            ack_seen=0;
            rsp_valid=1;
            tile_ready=1;
            tile_valid=1;
            tile_data=rsp_word(address);
            @(posedge clk);
            rsp_transfers=rsp_transfers+1;
            if(rsp_ready)
                $fatal(1,"case %0d RSP ready at first half",CASE_ID);
            @(negedge clk);
            tile_valid=0;
            tile_ready=0;
            if(next_cache_addr>=0) sch_valid[(next_cache_addr/D_BYTES)%CACHE_N]=1;
            for(w=0;w<gap;w=w+1) begin
                @(posedge clk);
                if(rsp_ready)
                    $fatal(1,"case %0d RSP ready before second half",CASE_ID);
                @(negedge clk);
            end
            tile_valid=1;
            tile_ready=1;
            tile_data=rsp_word(address+R_BYTES);
            @(posedge clk);
            rsp_transfers=rsp_transfers+1;
            ack_seen=rsp_ready;
            @(negedge clk);
            tile_valid=0; tile_ready=0; tile_data='0;
            w=0;
            while(!ack_seen) begin
                @(posedge clk);
                ack_seen=rsp_ready;
                if(!ack_seen) begin
                    w=w+1;
                    if(w>5000) $fatal(1,"case %0d RSP ack timeout txn=%0d block=%h",CASE_ID,transaction_count,address);
                    @(negedge clk);
                end
            end
            if(w>0) begin
                delayed_rsp_acks=delayed_rsp_acks+1;
                txn_delayed_rsp=txn_delayed_rsp+1;
            end
            acknowledged=acknowledged+1;
            rsp_acks=rsp_acks+1;
            total_rsp=total_rsp+1;
            // All acknowledgments marked before next output's capture.
            if(!clk) begin
                // immediate ack case already at negedge
            end else @(negedge clk);
            rsp_valid=0;
            @(posedge clk);
            if(rsp_ready) $fatal(1,"case %0d RSP ready did not deassert",CASE_ID);
            @(negedge clk);
        end
    endtask
    task automatic send_cache(input integer address);
        integer idx,w;
        reg seen;
        begin
            idx=(address/D_BYTES)%CACHE_N;
            sch_valid='0; sch_valid[idx]=1;
            cache_valid=1; cache_data='x;
            seen=0;w=0;
            while(!seen) begin
                @(posedge clk);
                seen=cache_ready;
                if(seen && cache_index!=IDX_W'(idx))
                    $fatal(1,"case %0d cache index expected %0d actual %0d",CASE_ID,idx,cache_index);
                if(sch_ready != '0)
                    $fatal(1,"case %0d scheduler acknowledged before cache capture",CASE_ID);
                if(!seen) begin
                    w=w+1;if(w>5000) $fatal(1,"case %0d cache request timeout txn=%0d block=%h index=%0d actual=%0d",CASE_ID,transaction_count,address,idx,cache_index);
                    @(negedge clk);
                end
            end
            // Data appears one cycle after read handshake.
            @(negedge clk); cache_valid=0;cache_data=cache_word(address);
            @(posedge clk);
            if(cache_ready) $fatal(1,"case %0d cache_ready held after handshake",CASE_ID);
            seen=sch_ready[idx];
            w=0;
            while(!seen) begin
                @(negedge clk);
                @(posedge clk);
                if(sch_ready!='0 && !sch_ready[idx])
                    $fatal(1,"case %0d wrong Scheduler cache ack",CASE_ID);
                seen=sch_ready[idx];
                w=w+1;if(w>5000) $fatal(1,"case %0d cache ack timeout txn=%0d block=%h",CASE_ID,transaction_count,address);
            end
            acknowledged=acknowledged+1;
            cache_acks=cache_acks+1;total_cache=total_cache+1;
            @(negedge clk);sch_valid='0;cache_data='0;
            @(posedge clk);
            if(sch_ready!='0) $fatal(1,"case %0d Scheduler ready not cleared",CASE_ID);
            @(negedge clk);
        end
    endtask

    // Mode is a configuration pin fixed after initialization.
    // Reinitialize while idle when changing modes in the testbench.
    task automatic configure_mode(input integer bl8);
        begin
            if(mode!==1'(bl8)) begin
                #1 rst_n=0;
                mode=1'(bl8);
                repeat(2) @(negedge clk);
                rst_n=1;
            end
        end
    endtask

    task automatic run_ar(input integer first, length, size, kind, bl8, source_profile, stall_profile);
        integer bytes,phys,addr,upper,base,last_base,old_addr,j,k,phys_step;
        integer expected_addr,expected_end,bus_base,lane,w,bidx,prev_addr,prev_w;
        reg possible_lane;
        reg [7:0] expected_byte;
        begin
            @(negedge clk);
            configure_mode(bl8);
            transaction_count=transaction_count+1;
            bytes=1<<size; phys=bl8?2*D_BYTES:D_BYTES;
            if(length<1 || size>ALOG || (kind!=1 && kind!=2) ||
               (kind==2 && ((length!=2 && length!=4 && length!=8 && length!=16) || first%bytes!=0)))
                $fatal(1,"illegal TB stimulus");
            // Independently derive the incoming physical visit sequence by
            // walking each actual AXI beat and each physical region it touches.
            addr=first;old_addr=first;last_base=-1;block_count=0;
            for(j=0;j<length;j=j+1) begin
                if(j>0 && addr<old_addr) last_base=-1;
                upper=(addr/bytes)*bytes+bytes-1;
                base=(addr/phys)*phys;
                for(phys_step=base;phys_step<=upper;phys_step=phys_step+phys) begin
                    if(phys_step!=last_base) begin
                        blocks[block_count]=phys_step;block_count=block_count+1;
                        if(bl8) begin blocks[block_count]=phys_step+D_BYTES;block_count=block_count+1;end
                        last_base=phys_step;
                    end
                end
                old_addr=addr;addr=next_beat(addr,bytes,length,first,kind);
            end
            acknowledged=0;receive_beats=0;rsp_transfers=0;rsp_acks=0;cache_acks=0;source_done=0;
            txn_stall_run=0;txn_max_stall=0;txn_last_stalls=0;txn_delayed_rsp=0;
            stall_mode=stall_profile;begin_cycle=cycle_count;running=1;
            ar_data={TAG_W'(0),3'(size),2'(kind),ARLEN_W'(length),32'(first)};
            ar_valid=1;
            $display("CASE %0d AR %0d addr=%h len=%0d size=%0d kind=%0d BL%0d blocks=%0d src=%0d stall=%0d",
                       CASE_ID,transaction_count,first,length,size,kind,bl8?8:4,block_count,source_profile,stall_profile);
            fork
                begin : source
                    integer b;
                    for(b=0;b<block_count;b=b+1) begin
                        if(cov_phase==4 && b==1) repeat(20) @(negedge clk);
                        if(source_profile==0 || (source_profile==2 && b%3==0))
                            send_rsp(blocks[b],b%2,(source_profile==2 && b+1<block_count && (b+1)%3!=0) ? blocks[b+1] : -1);
                        else send_cache(blocks[b]);
                    end
                    source_done=1;
                end
                begin : sink
                    expected_addr=first;w=0;prev_addr=-1;prev_w=-1;
                    while(receive_beats<length) begin
                        @(posedge clk);
                        if(rvalid && rready) begin
                            if(rresp!==2'b00 || rlast!==(receive_beats==length-1))
                                $fatal(1,"case %0d txn %0d beat %0d last/resp mismatch",CASE_ID,transaction_count,receive_beats);
                            if(rlast && acknowledged!=block_count)
                                $fatal(1,"case %0d premature RLAST acked=%0d expected=%0d",CASE_ID,acknowledged,block_count);
                            bus_base=(expected_addr/A_BYTES)*A_BYTES;
                            expected_end=(expected_addr/bytes)*bytes+bytes-1;
                            for(lane=0;lane<A_BYTES;lane=lane+1) begin
                                expected_byte=mem_byte(bus_base+lane);
                                if((bus_base+lane>=expected_addr && bus_base+lane<=expected_end) || AXI_W<=D_WIDTH) begin
                                    if(rdata[lane*8+:8]!==expected_byte)
                                        $fatal(1,"case %0d txn %0d beat %0d addr=%h lane=%0d got=%h exp=%h",CASE_ID,transaction_count,receive_beats,expected_addr,lane,rdata[lane*8+:8],expected_byte);
                                end else begin
                                    possible_lane=0;
                                    for(bidx=0;bidx<block_count;bidx=bidx+1)
                                        if(bus_base+lane>=blocks[bidx] && bus_base+lane<blocks[bidx]+D_BYTES) possible_lane=1;
                                    if(!possible_lane && rdata[lane*8+:8]!==8'h00) $fatal(1,"case %0d unfetched lane not zero",CASE_ID);
                                    if(possible_lane && rdata[lane*8+:8]!==expected_byte && rdata[lane*8+:8]!==8'h00) $fatal(1,"case %0d invalid lane neither original nor zero",CASE_ID);
                                end
                            end
                            if(transaction_count==1 && AXI_W<=D_WIDTH && receive_beats>0 && expected_addr/D_BYTES==prev_addr/D_BYTES && w!=prev_w+1)
                                $fatal(1,"case %0d avoidable bubble within prepared block",CASE_ID);
                            prev_addr=expected_addr;prev_w=w;
                            receive_beats=receive_beats+1;
                            total_beats=total_beats+1;
                            expected_addr=next_beat(expected_addr,bytes,length,first,kind);
                        end
                        w=w+1;if(w>20000) $fatal(1,"case %0d R timeout txn=%0d recv=%0d planAck=%0d",CASE_ID,transaction_count,receive_beats,acknowledged);
                    end
                    repeat(3) begin
                        @(negedge clk);
                        @(posedge clk);
                        if(rvalid || ar_ready || tag_ready) $fatal(1,"case %0d extra R beat or premature tag release",CASE_ID);
                    end
                    @(negedge clk);tag_valid=1;
                    w=0;
                    do begin
                        @(posedge clk);
                        w=w+1;if(w>5000) $fatal(1,"case %0d tag delete timeout",CASE_ID);
                    end while(!(tag_ready && ar_ready));
                    @(negedge clk);tag_valid=0;ar_valid=0;
                end
            join
            if(!source_done || acknowledged!=block_count || cache_acks+rsp_acks!=block_count ||
               rsp_transfers!=2*rsp_acks || receive_beats!=length)
                $fatal(1,"case %0d count mismatch",CASE_ID);
            total_blocks=total_blocks+block_count;
            running=0;
            @(posedge clk);
            if(rvalid || tag_ready || ar_ready || rsp_ready || sch_ready!='0)
                $fatal(1,"case %0d idle not quiescent",CASE_ID);
            $display("CASE %0d AR %0d PASS: beats=%0d blocks=%0d RSP=%0d Cache=%0d",CASE_ID,transaction_count,receive_beats,acknowledged,rsp_acks,cache_acks);
            // Emit only when the complete transaction passed every check.
            $display("COV %0d %0d %0d %0d %0d %0d %0d %0d %0d %0d %0d %0d %0d %0d %0d",
                     CASE_ID,cov_phase,transaction_count,bl8,kind,size,first%bytes!=0,
                     rsp_acks,cache_acks,txn_max_stall,txn_last_stalls,receive_beats,
                     acknowledged,txn_delayed_rsp,first);
        end
    endtask

    // Abort an active, output-stalled AR with async reset and check that
    // control/valid returns to reset state; the following AR must start clean.
    task automatic reset_stalled_ar;
        integer saved_rsp,wait_cycles;
        begin
            @(negedge clk);
            configure_mode(0);
            saved_rsp=total_rsp;
            block_count=1;
            acknowledged=0;rsp_transfers=0;rsp_acks=0;cache_acks=0;
            txn_stall_run=0;txn_max_stall=0;txn_last_stalls=0;txn_delayed_rsp=0;
            stall_mode=2;begin_cycle=cycle_count;running=1;
            ar_data={TAG_W'(0),3'(0),2'b01,ARLEN_W'(1),32'h000a0000};
            ar_valid=1;
            send_rsp('ha0000,0,-1);
            wait_cycles=0;
            while(!rvalid) begin
                @(negedge clk);
                wait_cycles=wait_cycles+1;
                if(wait_cycles>20) $fatal(1,"reset test never produced stalled RVALID");
            end
            if(rready) $fatal(1,"reset test did not stall output");
            #1 rst_n=0;
            #1;
            if(rvalid!==0 || rlast!==0 || rsp_ready!==0 || cache_ready!==0 ||
               ar_ready!==0 || tag_ready!==0 || sch_ready!=='0 || cache_index!=='0)
                $fatal(1,"case %0d asynchronous reset during R stall failed",CASE_ID);
            ar_valid=0;tag_valid=0;tile_valid=0;tile_ready=0;rsp_valid=0;
            sch_valid='0;cache_valid=0;running=0;
            total_rsp=saved_rsp;
            repeat(2) @(negedge clk);
            rst_n=1;
            $display("CASE %0d async reset while stalled PASS",CASE_ID);
        end
    endtask

    integer ri,rsize,rkind,rlen,rbase,rstart;
    integer cb,ck,cs,cp,ca,cstall,cbytes,cphys,cfirst,clength;
    // BL x burst type x every legal ARSIZE x alignment x actual source x
    // backpressure. WRAP is size-aligned and revisits physical bursts.
    // INCR deliberately crosses a physical boundary so mixed source is real.
    task automatic cover_matrix;
        begin
            cov_phase=1;
            for(cb=0;cb<2;cb=cb+1)
              for(ck=1;ck<=2;ck=ck+1)
                for(cs=0;cs<=ALOG;cs=cs+1)
                  for(ca=0;ca<2;ca=ca+1)
                    if(ca==0 || (ck==1 && cs>0))
                      for(cp=0;cp<3;cp=cp+1)
                        for(cstall=0;cstall<3;cstall=cstall+1) begin
                            cbytes=1<<cs;cphys=cb?2*D_BYTES:D_BYTES;
                            clength=4;
                            if(ck==2) cfirst='h20000+cbytes; // non-zero wrap offset
                            else cfirst='h20000+((cphys>cbytes)?cphys-cbytes:0)+ca;
                            run_ar(cfirst,clength,cs,ck,cb,cp,
                                   cstall==0?0:(cstall==1?3:4));
                        end
            // Explicit stall on LAST, independent of the first-beat stall bins.
            cov_phase=2;
            for(cb=0;cb<2;cb=cb+1)
              for(cp=0;cp<3;cp=cp+1)
                run_ar('h30000+A_BYTES,4,ALOG,2,cb,cp,5);
            // Additional independent length/boundary bins; do not multiply
            // all lengths into the primary cross or generate illegal WRAP.
            cov_phase=3;
            for(cb=0;cb<2;cb=cb+1) begin
                for(cs=0;cs<4;cs=cs+1) begin
                    clength=2<<cs;
                    run_ar('h40000+A_BYTES,clength,ALOG,2,cb,cs%2,0);
                end
                for(cs=0;cs<4;cs=cs+1) begin
                    case(cs)
                        0: clength=1;
                        1: clength=2;
                        2: clength=255;
                        3: clength=256;
                    endcase
                    // Single-byte INCR, ending exactly at 4 KiB page end.
                    run_ar('h51000-clength,clength,0,1,cb,cs%2,0);
                end
            end
            // BL8 single byte: only one half needed for AXI; the other must
            // still be accepted and ACKed before RLAST is even presented.
            // Delay the second half 20 cycles, both lower and upper starts.
            cov_phase=4;
            for(ca=0;ca<2;ca=ca+1)
              for(cp=0;cp<3;cp=cp+1)
                run_ar('h60000+ca*D_BYTES,1,0,1,1,cp,4);
        end
    endtask
    reg [31:0] rng;
    initial begin
        rng=32'h243f6a88+32'(CASE_ID);
        done=0;
        #2 rst_n=0; #2;
        if(rvalid!==0 || rlast!==0 || rsp_ready!==0 || cache_ready!==0 ||
           ar_ready!==0 || tag_ready!==0 || sch_ready!=='0 || cache_index!=='0)
            $fatal(1,"case %0d reset mismatch",CASE_ID);
        repeat(2) @(negedge clk);
        rst_n=1;
        run_ar('h1000,8,ALOG,1,0,0,0);
        run_ar('h2003,11,ALOG<2?ALOG:2,1,0,1,1);
        run_ar('h3000,1,ALOG<2?ALOG:2,1,1,2,1);
        run_ar('h3000+D_BYTES,1,ALOG<2?ALOG:2,1,1,0,2);
        run_ar('h4000+4*A_BYTES,16,ALOG,2,1,2,1);
        run_ar('h5002,4,0,2,1,1,0);
        run_ar('h6000+D_BYTES-1,8,ALOG<2?ALOG:2,1,0,2,2);
        run_ar('h7000,12,ALOG,1,1,0,2);
        run_ar('h8000,256,0,1,0,2,1);
        run_ar('h9000+2*A_BYTES,4,ALOG,2,0,2,1);
        run_ar('hafff,1,ALOG,1,1,2,1);
        // Deterministic pseudo-random legal AXI traffic with reproducible seed.
        for (ri=0;ri<12;ri=ri+1) begin
            rng=(rng*32'd1664525)+32'd1013904223;
            rsize=int'(rng[7:0])%(ALOG+1);
            rkind=(rng[11])?2:1;
            rlen=(rkind==2)?(2<<(rng[13:12])):(1+int'(rng[20:16]));
            rbase='hb000+(ri*'h1000);
            if(rkind==2)
                rstart=rbase+((int'(rng[27:21])%rlen)<<rsize);
            else
                rstart=rbase+int'(rng[30:24]); // range + length*size stays within 4K except max len=32 +128
            if(rkind==1 && ((rstart-rbase)+(rlen*(1<<rsize))>4096))
                rlen=1;
            run_ar(rstart,rlen,rsize,rkind,int'(rng[15]),int'(rng[4:3])%3,int'(rng[2:1])%3);
        end
        reset_stalled_ar();
        run_ar('ha1000,4,ALOG,1,0,2,0);
        cover_matrix();
        $display("FUNCTION CASE %0d PASS (%0d-bit AXI / %0d-bit DRAM burst): AR=%0d Rbeats=%0d blocks=%0d RSP=%0d Cache=%0d stalls=%0d delayed_ack=%0d",
                     CASE_ID,AXI_W,D_WIDTH,transaction_count,total_beats,total_blocks,total_rsp,total_cache,stall_cycles,delayed_rsp_acks);
        done=1;
    end
endmodule

module tb_rcvt_axi_rd_seg_fsm_function;
    initial if ($test$plusargs("WAVE")) begin
        $dumpfile("build/rcvt_axi_rd_seg_fsm_function.vcd");
        $dumpvars(0, default_case);
    end
    wire done0,done1,done2,done3,done4;
    rcvt_function_case #(.AXI_W(1024),.DRAM_W(1024),.CASE_ID(0)) default_case(done0);
    rcvt_function_case #(.AXI_W(128),.DRAM_W(32),.CASE_ID(1)) equal_case(done1);
    rcvt_function_case #(.AXI_W(256),.DRAM_W(32),.CASE_ID(2)) collection_case(done2);
    rcvt_function_case #(.AXI_W(1024),.DRAM_W(8),.CASE_ID(3)) wide_collection_case(done3);
    rcvt_function_case #(.AXI_W(8),.DRAM_W(1024),.CASE_ID(4)) min_axi_segment_case(done4);
    initial begin
        wait(done0 && done1 && done2 && done3 && done4);
        $display("FUNCTIONAL CHECK PASS (all configurations)");
        $finish;
    end
    initial begin
        #10000000;
        $fatal(1,"Global simulation timeout");
    end
endmodule