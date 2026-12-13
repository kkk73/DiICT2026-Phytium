    // ------------------------------------------------------------------------
    // Shared AXI memory model.  It deliberately separates AW/W and AR/R,
    // inserts bounded pseudo-random backpressure, and holds all payload fields.
    // ------------------------------------------------------------------------
    logic               WrActive, BValidQ, RdActive, RValidQ;
    logic               HoldReadAddress=0, HoldWriteAddress=0;
    logic        [31:0] WrAddr, RdAddr;
    logic        [2:0]  WrSize, RdSize;
    logic        [1:0]  WrBurst, RdBurst;
    logic        [7:0]  WrLen, WrBeat, RdLen, RdBeat;
    logic        [1:0]  BRespQ, RRespQLocal;
    logic        [31:0] RDataQLocal;
    logic               RLastQ;
    logic               WrBad, RdBadLocal;
    logic               RdGap;

    always_comb begin
        MAwReady = !HoldWriteAddress && !WrActive && !BValidQ && (RandState[0] || RandState[4]);
        MWReady = WrActive && !BValidQ && (RandState[1] || RandState[5]);
        MBValid = BValidQ; MBResp = BRespQ;
        MArReady = !HoldReadAddress && !RdActive && !RValidQ && (RandState[2] || RandState[6]);
        MRValid = RValidQ; MRData = RDataQLocal; MRResp = RRespQLocal; MRLast = RLastQ;
    end

    function automatic [31:0] ReadWord(input logic [31:0] A,
                                                                            input logic  [2:0]  Size);
        logic        [31:0] D;
        int                 K;
        begin
            D = 32'd0;
            for (K = 0; K < 4; K++)
                if (K < (1 << Size)) D[K*8 +: 8] = MemGet(A + K);
            ReadWord = D;
        end
    endfunction

    function automatic bit DescriptorCandidate(input logic [31:0] A);
        int                 Index;
        begin
            DescriptorCandidate = 1'b0;
            for (Index = 0; Index < 32; Index++) begin
                if (Index < DescCount && A == WrittenDescAddr[Index])
                    DescriptorCandidate = 1'b1;
            end
        end
    endfunction

    task automatic StoreWord(input logic [31:0] A, input logic [2:0] Size,
                                                        input logic  [31:0] D);
        int                 K;
        begin
            case (Size)
                3'd0: MemPut(A, D[(A[1:0] * 8) +: 8]);
                3'd1: begin
                    if (A[1]) begin
                        MemPut(A, D[23:16]);
                        MemPut(A + 1, D[31:24]);
                    end else begin
                        MemPut(A, D[7:0]);
                        MemPut(A + 1, D[15:8]);
                    end
                end
                default: for (K = 0; K < 4; K++) MemPut(A + K, D[K*8 +: 8]);
            endcase
        end
    endtask

    always_ff @(posedge ACLK or negedge ARESETn) begin
        if (!ARESETn) begin
            RandState <= Seed; WrActive <= 1'b0; BValidQ <= 1'b0;
            RdActive <= 1'b0; RValidQ <= 1'b0; RdGap <= 1'b0;
            WrAddr <= 0; RdAddr <= 0; WrSize <= 0; RdSize <= 0;
            WrBurst <= 0; RdBurst <= 0; WrLen <= 0; WrBeat <= 0;
            RdLen <= 0; RdBeat <= 0; BRespQ <= Okay; RRespQLocal <= Okay;
            RDataQLocal <= 0; RLastQ <= 0; WrBad <= 0; RdBadLocal <= 0;
        end else begin
            RandState <= LfsrNext(RandState);
            if (MArValid && MAwValid) OverlapCycles = OverlapCycles + 1;
            if (MAwValid && MAwReady) begin
                AxiWriteBursts = AxiWriteBursts + 1;
                if (int'(MAwLen) + 1 > MaxWriteLen) MaxWriteLen = int'(MAwLen) + 1;
                if (MAwSize > 3'd2 || (MAwBurst != 2'b00 && MAwBurst != 2'b01) ||
                        MAwLen > 8'd15 || (MAwAddr & ((1 << MAwSize) - 1)) != 0 ||
                        ((MAwBurst == 2'b01) && ({1'b0,MAwAddr[11:0]} + (({5'd0,MAwLen} + 13'd1) << MAwSize) > 13'h1000)))
                    Fail("DMA master emitted invalid AW shape");
                WrActive <= 1'b1; WrAddr <= MAwAddr; WrSize <= MAwSize;
                WrBurst <= MAwBurst; WrLen <= MAwLen; WrBeat <= 0;
                WrBad <= !MemValid(MAwAddr) || InjectWriteError;
                InjectWriteError <= 1'b0;
            end
            if (MWValid && MWReady) begin
                if (!WrBad) StoreWord(WrAddr, WrSize, MWData);
                if (MWLast || (WrBeat == WrLen)) begin
                    WrActive <= 1'b0; BValidQ <= 1'b1;
                    BRespQ <= (WrBad || (MWLast != (WrBeat == WrLen))) ? Decerr : Okay;
                    TotalAxiWrites = TotalAxiWrites + int'(WrBeat) + 1;
                end else begin
                    WrBeat <= WrBeat + 1'b1;
                    if (WrBurst == 2'b01) WrAddr <= WrAddr + (1 << WrSize);
                end
            end
            if (BValidQ && MBReady) BValidQ <= 1'b0;
            if (MArValid && MArReady) begin
                AxiReadBursts = AxiReadBursts + 1;
                if (int'(MArLen) + 1 > MaxReadLen) MaxReadLen = int'(MArLen) + 1;
                if (MArSize > 3'd2 || (MArBurst != 2'b00 && MArBurst != 2'b01) ||
                        MArLen > 8'd15 || (MArAddr & ((1 << MArSize) - 1)) != 0 ||
                        ((MArBurst == 2'b01) && ({1'b0,MArAddr[11:0]} + (({5'd0,MArLen} + 13'd1) << MArSize) > 13'h1000)))
                    Fail("DMA master emitted invalid AR shape");
                if (DescriptorCandidate(MArAddr)) begin
                    if (MArSize != 3'd2 || MArBurst != 2'b01 || MArLen != 8'd5)
                        Fail($sformatf("descriptor fetch shape addr=%h size=%0d burst=%0d len=%0d",
                                                      MArAddr, MArSize, MArBurst, MArLen));
                    DescriptorFetches = DescriptorFetches + 1;
                end
                RdActive <= 1'b1; RdAddr <= MArAddr; RdSize <= MArSize;
                RdBurst <= MArBurst; RdLen <= MArLen; RdBeat <= 0;
                RdBadLocal <= !MemValid(MArAddr) || InjectReadError;
                TotalAxiReads = TotalAxiReads + int'(MArLen) + 1;
                InjectReadError <= 1'b0; RdGap <= 1'b1;
            end
            if (RdActive && !RValidQ && !RdGap) begin
                RValidQ <= 1'b1; RDataQLocal <= ReadWord(RdAddr, RdSize);
                RRespQLocal <= RdBadLocal ? Decerr : Okay; RLastQ <= (RdBeat == RdLen);
            end
            if (RdGap) RdGap <= 1'b0;
            if (RValidQ && MRReady) begin
                RValidQ <= 1'b0;
                if (RdBeat == RdLen) RdActive <= 1'b0;
                else begin
                    RdBeat <= RdBeat + 1'b1;
                    if (RdBurst == 2'b01) RdAddr <= RdAddr + (1 << RdSize);
                    RdGap <= RandState[7];
                end
            end
        end
    end

    // Isolate throughput evidence from later injected-error tests.  The global
    // address-overlap counter is intentionally diagnostic only: a rejected
    // speculative read changes it without changing successful copy bandwidth.
    always @(posedge ACLK) begin
        if (ARESETn && MemCopyCapture) begin
            MemCopyCycles = MemCopyCycles + 1;
            if (MRValid && MRReady) MemRBeats = MemRBeats + 1;
            if (MWValid && MWReady) MemWBeats = MemWBeats + 1;
            if (MRValid && MRReady && MWValid && MWReady)
                MemRwOverlap = MemRwOverlap + 1;
            if (MArValid && MAwValid)
                MemAddrOverlap = MemAddrOverlap + 1;
        end
    end

    // UART input data is held until the DMA accepts it.
    logic [7:0] UartRxQ [0:4095], UartTxSeen [0:4095];
    integer UartRxCount, UartTxCount, UartRxHead, UartRxTail, UartRxModel;
    logic [31:0] StreamRand;
    logic UartRxHold;
    logic [7:0] UartDataQ;
    assign UartTxReady = StreamRand[1] || StreamRand[4];
    assign UartRxValid = UartRxHold;
    assign UartRxData = UartDataQ;
    task automatic QueueUartRx(input logic [7:0] D);
        if (UartRxModel >= 4096) Fail("UART RX queue overflow");
        UartRxQ[UartRxTail] = D; UartRxTail = (UartRxTail+1) % 4096; UartRxModel++;
    endtask
    always @(negedge ACLK) begin
        if (!ARESETn) StreamRand = Seed;
        else StreamRand = LfsrNext(StreamRand);
    end
    always @(posedge ACLK) begin
        if (!ARESETn) begin
            UartRxHold <= 0;
            UartRxHead = 0; UartRxTail = 0; UartRxModel = 0;
        end else begin
            if (UartTxValid && UartTxReady) begin
                UartTxSeen[UartTxCount] = UartTxData; UartTxCount++;
            end
            if (UartRxHold && UartRxReady) begin
                UartRxHold <= 0; UartRxHead = (UartRxHead+1) % 4096;
                UartRxModel--; UartRxCount++;
            end else if (!UartRxHold && UartRxModel != 0) begin
                UartRxHold <= 1; UartDataQ <= UartRxQ[UartRxHead];
            end
        end
    end

    // Protocol monitor.  Every valid payload is stable while its ready is low.
    logic               MonAwStalled, MonWStalled, MonArStalled, MonBStalled;
    logic               MonRStalled, MonUartStalled;
    logic        [31:0] MonAwAddr, MonWData, MonArAddr, MonRData;
    logic        [1:0]  MonAwBurst, MonArBurst, MonBResp, MonRResp;
    logic        [2:0]  MonAwSize, MonArSize;
    logic        [7:0]  MonAwLen, MonArLen;
    logic               MonWLast, MonRLast;
    logic        [7:0]  MonUartData;

    always_ff @(posedge ACLK or negedge ARESETn) begin
        if (!ARESETn) begin
            MonAwStalled <= 1'b0; MonWStalled <= 1'b0; MonArStalled <= 1'b0;
            MonBStalled <= 1'b0; MonRStalled <= 1'b0; 
            MonUartStalled <= 1'b0;
            MonAwAddr <= 0; MonWData <= 0; MonArAddr <= 0; MonRData <= 0;
            MonAwBurst <= 0; MonArBurst <= 0; MonBResp <= 0; MonRResp <= 0;
            MonAwSize <= 0; MonArSize <= 0; MonAwLen <= 0; MonArLen <= 0;
            MonWLast <= 0; MonRLast <= 0;  
            MonUartData <= 0;
        end else begin
            if (MonAwStalled && (!MAwValid || MAwAddr !== MonAwAddr ||
                    MAwSize !== MonAwSize || MAwBurst !== MonAwBurst || MAwLen !== MonAwLen))
                Fail("m_aw payload changed under backpressure");
            if (MonWStalled && (!MWValid || MWData !== MonWData || MWLast !== MonWLast))
                Fail("m_w payload changed under backpressure");
            if (MonArStalled && (!MArValid || MArAddr !== MonArAddr ||
                    MArSize !== MonArSize || MArBurst !== MonArBurst || MArLen !== MonArLen))
                Fail($sformatf("m_ar payload changed under backpressure old=%h/%0d/%0d/%0d new=%h/%0d/%0d/%0d ready=%b",
                                              MonArAddr, MonArSize, MonArBurst, MonArLen,
                                              MArAddr, MArSize, MArBurst, MArLen, MArReady));
            if (MonBStalled && (!SBValid || SBResp !== MonBResp))
                Fail("s_b response changed under backpressure");
            if (MonRStalled && (!SRValid || SRData !== MonRData ||
                    SRResp !== MonRResp || SRLast !== MonRLast))
                Fail("s_r payload changed under backpressure");
            if (MonUartStalled && (!UartTxValid || UartTxData !== MonUartData))
                Fail("uart_tx changed under backpressure");
            MonAwStalled <= MAwValid && !MAwReady; MonAwAddr <= MAwAddr; MonAwSize <= MAwSize;
            MonAwBurst <= MAwBurst; MonAwLen <= MAwLen; MonWStalled <= MWValid && !MWReady;
            MonWData <= MWData; MonWLast <= MWLast; MonArStalled <= MArValid && !MArReady;
            MonArAddr <= MArAddr; MonArSize <= MArSize; MonArBurst <= MArBurst;
            MonArLen <= MArLen; MonBStalled <= SBValid && !SBReady; MonBResp <= SBResp;
            MonRStalled <= SRValid && !SRReady; MonRData <= SRData; MonRResp <= SRResp;
            MonRLast <= SRLast;  
              MonUartStalled <= UartTxValid && !UartTxReady;
            MonUartData <= UartTxData;
        end
    end

