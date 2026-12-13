// Application DMA: memory and UART transfers, protocol checks and rejected legacy FIR commands.
//
// The environment is intentionally transaction based.  The control port is
// driven as an AXI-subset slave, while the DMA master sees a byte-addressable
// SRAM model and a paced UART endpoint. Removed FIR commands must fail
// without payload traffic or destination changes.
/* verilator lint_off TIMESCALEMOD */
/* verilator lint_off BLKSEQ */
/* verilator lint_off SYNCASYNCNET */
/* verilator lint_off INITIALDLY */

module TbDma;
    localparam logic [31:0] DmaBase = 32'h4003_0000;
    localparam logic [31:0] SramBase = 32'h2000_0000;
    localparam int MemBytes = 65536;
    localparam int Nch = 6;
    localparam int Timeout = 10000;
    localparam logic [31:0] Seed = 32'h5eed_0406;
    localparam logic [1:0] Okay = 2'b00;
    localparam logic [1:0] Decerr = 2'b11;

    logic               ACLK;
    logic               ARESETn;

    logic               SAwValid, SAwReady;
    logic        [31:0] SAwAddr;
    logic        [2:0]  SAwSize;
    logic        [1:0]  SAwBurst;
    logic        [7:0]  SAwLen;
    logic               SWValid, SWReady;
    logic        [31:0] SWData;
    logic               SWLast;
    logic               SBValid, SBReady;
    logic        [1:0]  SBResp;
    logic               SArValid, SArReady;
    logic        [31:0] SArAddr;
    logic        [2:0]  SArSize;
    logic        [1:0]  SArBurst;
    logic        [7:0]  SArLen;
    logic               SRValid, SRReady;
    logic        [31:0] SRData;
    logic        [1:0]  SRResp;
    logic               SRLast;

    logic               MAwValid, MAwReady;
    logic        [31:0] MAwAddr;
    logic        [2:0]  MAwSize;
    logic        [1:0]  MAwBurst;
    logic        [7:0]  MAwLen;
    logic               MWValid, MWReady;
    logic        [31:0] MWData;
    logic               MWLast;
    logic               MBValid, MBReady;
    logic        [1:0]  MBResp;
    logic               MArValid, MArReady;
    logic        [31:0] MArAddr;
    logic        [2:0]  MArSize;
    logic        [1:0]  MArBurst;
    logic        [7:0]  MArLen;
    logic               MRValid, MRReady;
    logic        [31:0] MRData;
    logic        [1:0]  MRResp;
    logic               MRLast;

    logic               UartTxValid, UartTxReady;
    logic        [7:0]  UartTxData;
    logic               UartRxValid, UartRxReady;
    logic        [7:0]  UartRxData;
    logic               Irq;

    DmaController Dut (
        .ACLK(ACLK), .ARESETn(ARESETn),
        .SAwValid(SAwValid), .SAwReady(SAwReady), .SAwAddr(SAwAddr),
        .SAwSize(SAwSize), .SAwBurst(SAwBurst), .SAwLen(SAwLen),
        .SWValid(SWValid), .SWReady(SWReady), .SWData(SWData),
        .SWLast(SWLast), .SBValid(SBValid), .SBReady(SBReady),
        .SBResp(SBResp), .SArValid(SArValid), .SArReady(SArReady),
        .SArAddr(SArAddr), .SArSize(SArSize), .SArBurst(SArBurst),
        .SArLen(SArLen), .SRValid(SRValid), .SRReady(SRReady),
        .SRData(SRData), .SRResp(SRResp), .SRLast(SRLast),
        .MAwValid(MAwValid), .MAwReady(MAwReady), .MAwAddr(MAwAddr),
        .MAwSize(MAwSize), .MAwBurst(MAwBurst), .MAwLen(MAwLen),
        .MWValid(MWValid), .MWReady(MWReady), .MWData(MWData),
        .MWLast(MWLast), .MBValid(MBValid), .MBReady(MBReady),
        .MBResp(MBResp), .MArValid(MArValid), .MArReady(MArReady),
        .MArAddr(MArAddr), .MArSize(MArSize), .MArBurst(MArBurst),
        .MArLen(MArLen), .MRValid(MRValid), .MRReady(MRReady),
        .MRData(MRData), .MRResp(MRResp), .MRLast(MRLast),

        .UartTxValid(UartTxValid), .UartTxReady(UartTxReady),
        .UartTxData(UartTxData), .UartRxValid(UartRxValid),
        .UartRxReady(UartRxReady), .UartRxData(UartRxData),
        .Irq(Irq)
    );

    always #5 ACLK = ~ACLK;

    logic        [7:0]  Mem [0:MemBytes-1];
    logic        [31:0] RandState;
    integer             Errors;
    integer             TotalAxiReads, TotalAxiWrites;
    integer             AxiReadBursts, AxiWriteBursts, MaxReadLen, MaxWriteLen, OverlapCycles;
    logic               MemCopyCapture;
    integer             MemCopyCycles, MemRBeats, MemWBeats;
    integer             MemRwOverlap, MemAddrOverlap;
    integer             DescCount, LoopCount, StopCount, ErrorCount;
    integer             DescriptorFetches;
    logic        [31:0] WrittenDescAddr [0:31];
    logic               InjectReadError, InjectWriteError;

    function automatic [31:0] LfsrNext(input [31:0] X);
        LfsrNext = {X[30:0], X[31] ^ X[21] ^ X[1] ^ X[0]};
    endfunction

    function automatic bit MemValid(input logic [31:0] A);
        MemValid = (A >= SramBase) && (A < SramBase + MemBytes);
    endfunction

    function automatic int MemIndex(input logic [31:0] A);
        MemIndex = int'(A - SramBase);
    endfunction

    function automatic [7:0] MemGet(input logic [31:0] A);
        if (MemValid(A)) MemGet = Mem[MemIndex(A)];
        else MemGet = 8'h00;
    endfunction

    task automatic MemPut(input logic [31:0] A, input logic [7:0] D);
        if (MemValid(A)) Mem[MemIndex(A)] = D;
    endtask

    task automatic Fail(input string Msg);
        begin
            Errors = Errors + 1;
            $display("[FAIL @%0t] %s", $time, Msg);
            $fatal(1, "DMA testbench failure");
        end
    endtask

    task automatic ExpectResp(input logic [1:0] Actual,
                                                          input logic  [1:0]  ExpectedLocal,
                                                          input string What);
        if (Actual !== ExpectedLocal)
            Fail($sformatf("%s response=%b expected=%b", What, Actual, ExpectedLocal));
    endtask

    task automatic WaitB(output logic [1:0] Resp);
        int                 unsigned N;
        begin
            N = 0;
            while (!SBValid) begin
                @(negedge ACLK); N++;
                if (N > Timeout) Fail("control B timeout");
            end
            Resp = SBResp;
            @(posedge ACLK);
        end
    endtask

    task automatic CsrWrite(input logic [31:0] Off,
                                                      input logic  [31:0] Data,
                                                      output logic [1:0]  Resp);
        int                 unsigned N;
        begin
            SBReady = 1'b1;
            SAwAddr = DmaBase + Off; SAwSize = 3'd2; SAwBurst = 2'b00;
            SAwLen = 8'd0; SAwValid = 1'b1;
            N = 0;
            while (!SAwReady) begin @(negedge ACLK); N++; if (N > Timeout) Fail("control AW timeout"); end
            @(posedge ACLK);
            @(negedge ACLK); SAwValid = 1'b0;
            SWData = Data; SWLast = 1'b1; SWValid = 1'b1;
            N = 0;
            while (!SWReady) begin @(negedge ACLK); N++; if (N > Timeout) Fail("control W timeout"); end
            @(posedge ACLK);
            @(negedge ACLK); SWValid = 1'b0;
            WaitB(Resp); @(negedge ACLK); SBReady = 1'b0;
        end
    endtask

    task automatic CsrWriteOk(input logic [31:0] Off, input logic [31:0] Data);
        logic        [1:0]  R;
        begin CsrWrite(Off, Data, R); ExpectResp(R, Okay, "CSR write"); end
    endtask

    task automatic CsrRead(input logic [31:0] Off,
                                                    output logic [31:0] Data,
                                                    output logic [1:0]  Resp);
        int                 unsigned N;
        begin
            SRReady = 1'b1; SArAddr = DmaBase + Off; SArSize = 3'd2;
            SArBurst = 2'b00; SArLen = 8'd0; SArValid = 1'b1;
            N = 0;
            while (!SArReady) begin @(negedge ACLK); N++; if (N > Timeout) Fail("control AR timeout"); end
            @(posedge ACLK);
            @(negedge ACLK); SArValid = 1'b0; N = 0;
            while (!SRValid) begin @(negedge ACLK); N++; if (N > Timeout)
                Fail("control R timeout"); end
            Data = SRData; Resp = SRResp;
            @(posedge ACLK);
            @(negedge ACLK); SRReady = 1'b0;
        end
    endtask

    task automatic CsrReadOk(input logic [31:0] Off, output logic [31:0] Data);
        logic        [1:0]  R;
        begin CsrRead(Off, Data, R); ExpectResp(R, Okay, "CSR read"); end
    endtask

    function automatic [31:0] ChOff(input int Ch, input int Off);
        ChOff = 32'h100 + (Ch * 32'h80) + Off;
    endfunction

    task automatic ChWrite(input int Ch, input int Off, input logic [31:0] Data);
        CsrWriteOk(ChOff(Ch, Off), Data);
    endtask

    task automatic ChRead(input int Ch, input int Off, output logic [31:0] Data);
        CsrReadOk(ChOff(Ch, Off), Data);
    endtask

    `include "tools/verify/unit/application/DmaModels.svh"

    function automatic [31:0] Cfg(input int SrcEp, input int DstEp,
                                                                input bit           SrcInc, input bit DstInc,
                                                                input bit           Desc, input bit IrqDone,
                                                                input bit           IrqError);
        Cfg = SrcEp | (DstEp << 2) | (SrcInc ? 32'h10 : 32'h0) |
                    (DstInc ? 32'h20 : 32'h0) | (Desc ? 32'h40 : 32'h0) |
                    (IrqDone ? 32'h80 : 32'h0) | (IrqError ? 32'h100 : 32'h0);
    endfunction

    task automatic ClearChannel(input int Ch);
        begin ChWrite(Ch, 32'h20, 32'h8); end
    endtask

    // CLEAR_STATUS is intentionally separate from global pending.  Every new
    // terminal-event wait starts by clearing both W1C bitmaps for that channel,
    // so a previous descriptor cannot satisfy a later wait_done poll.
    task automatic ClearChannelPending(input int Ch);
        begin
            CsrWriteOk(32'h10, 32'(1 << Ch));
            CsrWriteOk(32'h14, 32'(1 << Ch));
        end
    endtask

    task automatic DirectMemcpy(input int Ch, input int unsigned N,
                                                              input logic  [31:0] Src, input logic [31:0] Dst);
        int                 K; logic [31:0] St, Primary, AliasValue;
        begin
            ClearChannel(Ch); ClearChannelPending(Ch);
            ChWrite(Ch, 0, Src); ChWrite(Ch, 4, Dst);
            ChWrite(Ch, 8, N); ChWrite(Ch, 12, Cfg(0, 0, 1, 1, 0, 1, 1));
            ChWrite(Ch, 32'h20, 1);
            for (K = 0; K < Timeout; K++) begin
                ChRead(Ch, 32'h24, St);
                if ((St & 32'h10) != 0 || (St & 32'h20) != 0) break;
            end
            if (K == Timeout) Fail($sformatf("direct channel %0d timeout", Ch));
            if ((St & 32'h20) != 0) Fail($sformatf("direct channel %0d error", Ch));
            for (K = 0; K < N; K++)
                if (MemGet(Dst + K) !== MemGet(Src + K))
                    Fail($sformatf("memcpy byte mismatch ch=%0d byte=%0d", Ch, K));
            ChRead(Ch, 32'h00, Primary); ChRead(Ch, 32'h28, AliasValue);
            if (Primary !== AliasValue || Primary !== Src + N)
                Fail($sformatf("SRC/CUR_SRC live alias mismatch ch=%0d src=%h cur=%h",
                                              Ch, Primary, AliasValue));
            ChRead(Ch, 32'h04, Primary); ChRead(Ch, 32'h2c, AliasValue);
            if (Primary !== AliasValue || Primary !== Dst + N)
                Fail($sformatf("DST/CUR_DST live alias mismatch ch=%0d dst=%h cur=%h",
                                              Ch, Primary, AliasValue));
            ChRead(Ch, 32'h08, Primary); ChRead(Ch, 32'h30, AliasValue);
            if (Primary !== 0 || AliasValue !== 0)
                Fail($sformatf("LENGTH/REMAIN live alias mismatch ch=%0d len=%h remain=%h",
                                              Ch, Primary, AliasValue));
        end
    endtask

    task automatic WriteDesc(input logic [31:0] A, input logic [31:0] Src,
                                                        input logic  [31:0] Dst, input int unsigned N,
                                                        input logic  [31:0] Dc, input logic [31:0] Next,
                                                        input logic  [31:0] Epoch, input logic [31:0] Tag,
                                                        input logic  [31:0] Magic);
        logic        [31:0] W[0:7]; int I, B;
        begin
            W[0]=Src; W[1]=Dst; W[2]=N; W[3]=Dc; W[4]=Next; W[5]=Magic;
            // Padding remains inside the 32-byte slot but must never be fetched.
            W[6]=Epoch ^ 32'h5a5a_a5a5; W[7]=Tag ^ 32'ha5a5_5a5a;
            for (I=0; I<8; I++) for (B=0; B<4; B++) MemPut(A + I*4 + B, W[I][B*8 +: 8]);
            WrittenDescAddr[DescCount] = A;
            DescCount++;
        end
    endtask

    task automatic WaitDone(input int Ch, input bit ExpectError);
        logic        [31:0] P, E; int K;
        begin
            for (K=0; K<Timeout; K++) begin
                CsrReadOk(ExpectError ? 32'h14 : 32'h10, P);
                if (P[Ch]) break;
            end
            if (K == Timeout) begin
                ChRead(Ch, 32'h24, E);
                ChRead(Ch, 32'h50, P);
                begin : TimeoutDiag
                    logic        [31:0] Sched, Remain, CurDst, Payload;
                    CsrReadOk(32'h24, Sched);
                    ChRead(Ch, 32'h30, Remain); ChRead(Ch, 32'h2c, CurDst);
                    ChRead(Ch, 32'h3c, Payload);
                    Fail($sformatf("channel %0d pending timeout status=%h error=%0d sched=%h remain=%0d dst=%h payload=%0d uart_model=%0d hold=%b ready=%b",
                                                  Ch, E, P, Sched, Remain, CurDst, Payload,
                                                  UartRxModel, UartRxHold, UartRxReady));
                end
            end
            ChRead(Ch, 32'h24, E);
            if ((E & 32'hffff_8080) != 0) Fail("STATUS reserved bits are nonzero");
            if (ExpectError && (!E[5] || E[4])) Fail("error pending/status mismatch");
            if (!ExpectError && (E[5] || !E[4])) Fail("done pending/status mismatch");
        end
    endtask

    task automatic CompareRegion(input logic [31:0] A, input logic [7:0] V,
                                                                input int           unsigned N);
        int                 K; logic [7:0] ExpectedLocal;
        for (K=0; K<N; K++) begin
            ExpectedLocal = 8'(int'(V) + K);
            if (MemGet(A+K) !== ExpectedLocal)
            Fail($sformatf("region mismatch addr=%h offset=%0d", A, K));
        end
    endtask

    task automatic ReportStats;
        int                 C; logic [31:0] Payload, Service, WaitCycles;
        begin
            for (C = 0; C < Nch; C++) begin
                ChRead(C, 32'h3c, Payload); ChRead(C, 32'h4c, Service);
                ChRead(C, 32'h48, WaitCycles);
                $display("STAT ch%0d payload=%0d service=%0d wait=%0d", C, Payload, Service, WaitCycles);
            end
        end
    endtask

    `include "tools/verify/unit/application/DmaMemoryCases.svh"

    `include "tools/verify/unit/application/DmaProfileCases.svh"

    initial begin : Regression
        int                 I;
        ACLK=0; ARESETn=0; Errors=0; TotalAxiReads=0; TotalAxiWrites=0;
        DescCount=0; DescriptorFetches=0;
        LoopCount=0; StopCount=0; ErrorCount=0;
        AxiReadBursts=0; AxiWriteBursts=0; MaxReadLen=0; MaxWriteLen=0; OverlapCycles=0;
        MemCopyCapture=0; MemCopyCycles=0; MemRBeats=0; MemWBeats=0;
        MemRwOverlap=0; MemAddrOverlap=0;
        SAwValid=0; SWValid=0; SBReady=0; SArValid=0; SRReady=0;
        SAwAddr=0; SAwSize=0; SAwBurst=0; SAwLen=0; SWData=0; SWLast=0;
        SArAddr=0; SArSize=0; SArBurst=0; SArLen=0;
        InjectReadError=0; InjectWriteError=0;
        UartRxCount=0; UartTxCount=0; UartRxModel=0;
        for (I=0; I<MemBytes; I++) Mem[I]=0;
        repeat (5) @(posedge ACLK); ARESETn=1; repeat (3) @(posedge ACLK);
        CsrWriteOk(32'h8, 1); // GLOBAL_CONTROL.ENABLE
        TestCsrMatrix();
        TestReservedStats();
        TestTailLengths(); TestChannelFairness();
        TestDescriptors(); TestCircularStop();
        TestInvalidError(); TestStreamEndpoints(); TestPathIrq();
        TestRemovedPaths(); TestUartDescriptors(); TestMemoryFaults(); TestOfferedAddressFault();
        // Keep added scenarios after the original performance windows so their
        // random backpressure sequence stays comparable with the saved baseline.
        TestMemoryPageSplit();
        ReportStats();
        begin : GlobalStats
            logic        [31:0] PayloadTotal;
            CsrReadOk(32'h28, PayloadTotal);
            $display("PASS seed=%h payload=%0d axi_read=%0d axi_write=%0d read_bursts=%0d write_bursts=%0d max_read_len=%0d max_write_len=%0d overlap_cycles=%0d UARTtx=%0d UARTrx=%0d descriptors=%0d loops=%0d stops=%0d errors=%0d",
                              Seed, PayloadTotal, TotalAxiReads, TotalAxiWrites, AxiReadBursts,
                              AxiWriteBursts, MaxReadLen, MaxWriteLen, OverlapCycles,
                              UartTxCount, UartRxCount, DescCount,
                              LoopCount, StopCount, ErrorCount);
        end
        $finish;
    end
endmodule
