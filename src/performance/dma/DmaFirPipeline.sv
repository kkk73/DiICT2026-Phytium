`default_nettype none

// Four-bank direct MEMORY -> FIR -> MEMORY data path. The parent owns channel
// CSRs, scheduling and the shared AXI master; this block owns only the pipe
// banks, cursors and fill/send/collect/drain state.
module DmaFirPipeline #(
    parameter bit BramInput = 1'b1
) (
    input logic          Clk,
    input logic          ResetN,
    input logic          Start,
    input logic  [2:0]   StartChan,
    input logic  [31:0]  StartSrc,
    input logic  [31:0]  StartDst,
    input logic  [31:0]  StartLen,
    input logic          StartClear,

    output logic         Busy,
    output logic [2:0]   Chan,
    output logic         RdCmdValid,
    input logic          RdCmdReady,
    output logic [31:0]  RdCmdAddr,
    output logic [2:0]   RdCmdSize,
    output logic [7:0]   RdCmdLen,
    input logic          RdPhase,
    input logic          RdSeen,
    input logic          RdBusValid,
    input logic          RdBeatEvt,
    input logic  [4:0]   RdBeat,
    input logic  [31:0]  RdDataLocal,
    input logic          RdDone,
    input logic          RdError,
    output logic         WrCmdValid,
    input logic          WrCmdReady,
    output logic [31:0]  WrCmdAddr,
    output logic [2:0]   WrCmdSize,
    output logic [7:0]   WrCmdLen,
    output logic         WrDataValid,
    output logic [31:0]  WrDataLocal,
    input logic          WrDataPhase,
    input logic          WrRespPhase,
    input logic          WrBusReady,
    input logic          WrRespValid,
    input logic          WrBeatEvt,
    input logic  [4:0]   WrBeat,
    input logic          WrDone,
    input logic          WrError,

    output logic         FirInValid,
    input logic          FirInReady,
    output logic [15:0]  FirInData,
    output logic         FirInLast,
    input logic          FirOutValid,
    output logic         FirOutReady,
    input logic  [15:0]  FirOutData,
    input logic  [31:0]  FirOutEpoch,
    output logic         FirClearValid,
    input logic          FirClearReady,

    output logic         ServiceEvt,
    output logic         ReadEvt,
    output logic         WriteEvt,
    output logic [4:0]   WriteBeats,
    output logic [6:0]   WriteBytes,
    output logic         EpochEvt,
    output logic [31:0]  EpochValue,
    output logic         ClearEvt,
    output logic         Retire,
    output logic         RetireError,
    output logic         RetireDone,
    output logic [3:0]   FailCode,
    output logic [31:0]  DstRemaining,
    output logic [20:0]  PerfEvent
);
    function automatic logic SeqBefore(input logic [7:0] Left, Right);
        logic signed [7:0] Difference;
        Difference = $signed(Left - Right);
        return Difference <= 0;
    endfunction

    logic        [15:0]  InputSample;
    // The FIR returns 16-bit samples; pair them into 32-bit BRAM words so
    // the AXI write side can read one complete beat per cycle.
    logic        [15:0]  CollectLo;
    logic        [31:0]  OutRdData;
    logic                OutWrEn, OutRdEn, OutRdBank;
    logic        [3:0]   OutRdAddr;
    logic        [31:0]  OutWrData;
    // Payload banks are not reset; their state becomes readable only after
    // the complete valid input/output byte range has been written.
    logic        [1:0]   InState [0:1];
    logic        [1:0]   OutState [0:1];
    // At most two banks are outstanding. Signed modular comparison keeps
    // their ordering valid when the eight-bit sequence number wraps.
    logic        [7:0]   InSeq [0:1];
    logic                InBlock [0:1];
    logic        [7:0]   OutSeq [0:1];
    logic        [6:0]   InBytes [0:1];
    logic        [6:0]   OutBytes [0:1];
    logic        [4:0]   OutBeats [0:1];
    logic        [2:0]   OutAxsize [0:1];

    logic        [7:0]   SeqNext;
    logic                ClearPending;
    logic                PipeError;
    logic        [3:0]   PipeFailCode;
    logic        [31:0]  SrcCursorReg;
    logic        [31:0]  SrcLeft;
    logic        [11:0]  DstPageOffset;
    logic        [31:0]  CommittedCursor;
    logic        [31:0]  DstLeft;
    logic                SendActive;
    logic                SendBank;
    logic                SendBlock;
    logic        [4:0]   SendPos;
    logic        [5:0]   SendSamples;
    logic                CollectActive;
    logic                CollectBank;
    logic        [5:0]   CollectCount;
    // sent_samples/recv_samples are compared only within one scheduling
    // quantum.  A quantum contains at most 318 bytes, and every chunk is an
    // even number of bytes, so at most 159 samples can be observed.  They
    // are reset at start before the next quantum.
    logic        [7:0]   SentSamples;
    logic        [7:0]   RecvSamples;
    logic                FillBank;
    logic        [31:0]  FillAddr;
    logic                FillBusy;
    logic        [6:0] PreparedBytes;
    logic              PreparedValid;
    logic        [7:0] FillLen, DrainLen;
    logic        [2:0] FillSize, DrainSize;
    logic                FillFinalEvt;
    logic                DrainBank;

    logic                DrainBusy;
    logic                RDataActive, WDataActive;

    // DMA_PIPE_PERF v2 fields 0..15 retain their meanings. v3 appends:
    // 16 W source gap, 17 R data active, 18 W data active, 19 RW union
    // active, 20 RW overlap active. R active begins at first RVALID and
    // ends with the accepted RLAST. W active spans DRAIN_W after AW through
    // the accepted final W beat. The active classifications partition each
    // corresponding AXI data phase into handshake/backpressure/gap cycles.
    // All other event classifications may overlap.
    // DMA_PIPE_PERF v2 CSR order (event classifications can overlap):
    //  0 window cycles (monitor), 1 R first-beat wait, 2 R inter-beat bubble,
    //  3 accepted R beats, 4 AR address wait, 5 AW address wait,
    //  6 accepted W beats, 7 W backpressure, 8 B response wait,
    //  9 FIR input handshakes, 10 FIR input starvation, 11 FIR output
    // handshakes, 12 FIR output wait, 13 FIR output backpressure,
    // 14 R-channel backpressure, 15 quantum scheduler gap (monitor).
    always_comb begin
        RDataActive = RdPhase && (RdSeen || RdBusValid);
        // DRAIN_W is entered only after AW handshake and exited on the final
        // accepted W beat. WVALID is currently continuously asserted there;
        // the source-gap counter remains observational if that changes later.
        WDataActive = WrDataPhase;
        PerfEvent = '0;
        PerfEvent[1] = RdPhase && !RdSeen && !RdBusValid;
        PerfEvent[2] = RdPhase && RdSeen && !RdBusValid;
        PerfEvent[3] = ReadEvt;
        PerfEvent[4] = RdCmdValid && !RdPhase && !RdCmdReady;
        PerfEvent[5] = WrCmdValid && !WrDataPhase && !WrRespPhase && !WrCmdReady;
        PerfEvent[6] = WrBeatEvt;
        PerfEvent[7] = WrDataPhase && WrDataValid && !WrBusReady;
        PerfEvent[8] = WrRespPhase && !WrRespValid;
        PerfEvent[9] = FirInValid && FirInReady;
        PerfEvent[10] = Busy && !ClearPending && FirInReady && !FirInValid &&
            (SendActive || InState[0] != 0 || InState[1] != 0 ||
             (SrcLeft != 0));
        PerfEvent[11] = EpochEvt;
        PerfEvent[12] = CollectActive && FirOutReady && !FirOutValid;
        PerfEvent[13] = FirOutValid && !FirOutReady;
        PerfEvent[14] = 1'b0;
        PerfEvent[16] = WDataActive && !WrDataValid;
        PerfEvent[17] = RDataActive;
        PerfEvent[18] = WDataActive;
        PerfEvent[19] = RDataActive || WDataActive;
        PerfEvent[20] = RDataActive && WDataActive;
    end

    assign OutWrEn = EpochEvt &&
        (CollectCount[1] || (({1'b0, CollectCount} + 7'd2) >= OutBytes[CollectBank]));
    assign OutWrData = CollectCount[1] ? {FirOutData, CollectLo} :
                                            {16'd0, FirOutData};
    // Read beat zero while taking ownership of a completed output bank.
    // Subsequent reads are issued on accepted W beats, so WDATA remains
    // stable throughout arbitrary AXI write backpressure.
    always_comb begin
        OutRdEn = 1'b0;
        OutRdBank = DrainBank;
        OutRdAddr = WrBeat[3:0] + 4'd1;
        if (Busy && !PipeError && !DrainBusy &&
            (OutState[0] == 2 || OutState[1] == 2)) begin
            OutRdEn = 1'b1;
            OutRdBank = (OutState[0] == 2 && OutState[1] != 2) ? 1'b0 :
                          (OutState[1] == 2 && OutState[0] != 2) ? 1'b1 :
                          (OutSeq[0] <= OutSeq[1]) ? 1'b0 : 1'b1;
            OutRdAddr = 4'd0;
        end else if (Busy && WrBeatEvt &&
                     WrBeat + 5'd1 < OutBeats[DrainBank]) begin
            OutRdEn = 1'b1;
        end
    end

    DmaBuffer #(.Banks(2)) OutputRam (
        .Clk(Clk),
        .WrEn(OutWrEn),
        .WrBank(CollectBank),
        .WrAddr(CollectCount[5:2]),
        .WrDataLocal(OutWrData),
        .RdEn(OutRdEn),
        .RdBank(OutRdBank),
        .RdAddr(OutRdAddr),
        .RdDataLocal(OutRdData)
    );

    generate
        if (BramInput) begin : GenBramInput
            logic        [31:0]  RamRdData;
            logic                RamRdEn;
            logic                RamRdBank;
            logic        [3:0]   RamRdAddr;

            // Prefetch word zero on the edge that reserves a READY bank for
            // sending. Read the next pair on each accepted odd sample.
            always_comb begin
                logic                Ib;
                Ib = 1'b0;
                RamRdEn = 1'b0;
                RamRdBank = 1'b0;
                RamRdAddr = 4'd0;
                if (!PipeError && !ClearPending && !SendActive &&
                    (InState[0] == 2 || InState[1] == 2) &&
                    (OutState[0] == 0 || OutState[1] == 0)) begin
                    Ib = (InState[0] == 2 && InState[1] != 2) ? 1'b0 :
                         (InState[1] == 2 && InState[0] != 2) ? 1'b1 :
                         (SeqBefore(InSeq[0], InSeq[1]) ? 1'b0 : 1'b1);
                    RamRdEn = 1'b1;
                    RamRdBank = Ib;
                end else if (SendActive && FirInValid && FirInReady &&
                             SendPos[0] && ({1'b0, SendPos} + 6'd1) < SendSamples) begin
                    RamRdEn = 1'b1;
                    RamRdBank = SendBank;
                    RamRdAddr = SendPos[4:1] + 4'd1;
                end
            end

            DmaBuffer #(.Banks(2)) InputRam (
                .Clk(Clk),
                .WrEn(ReadEvt && RdBeat < 5'd16),
                .WrBank(FillBank),
                .WrAddr(RdBeat[3:0]),
                .WrDataLocal(RdDataLocal),
                .RdEn(RamRdEn),
                .RdBank(RamRdBank),
                .RdAddr(RamRdAddr),
                .RdDataLocal(RamRdData)
            );
            always_comb InputSample = SendPos[0] ? RamRdData[31:16] :
                                                       RamRdData[15:0];
        end else begin : GenFfInput
            logic        [511:0] InData [0:1];
            always_ff @(posedge Clk) begin
                if (ReadEvt && RdBeat < 5'd16)
                    InData[FillBank][RdBeat*32 +: 32] <= RdDataLocal;
            end
            always_comb InputSample = InData[SendBank][SendPos*16 +: 16];
        end
    endgenerate

    // A chunk is capped at 64 bytes. A 4 KiB boundary can therefore reduce
    // it only when the address lies in the page's final 64-byte region.
    // Seven-bit arithmetic is sufficient for the complete min/round path.
    function automatic logic [6:0] ChunkBytes(
        input logic  [31:0]  Remain,
        input logic  [11:0]  SrcAddress,
        input logic  [11:0]  DstAddress
    );
        logic        [6:0]   Limit;
        logic        [6:0]   BytesToPageEnd;
        begin
            Limit = (Remain[31:6] != 0) ? 7'd64 :
                                               {1'b0, Remain[5:0]};
            if (SrcAddress[11:6] == 6'h3f) begin
                BytesToPageEnd = 7'd64 - {1'b0, SrcAddress[5:0]};
                if (BytesToPageEnd < Limit) Limit = BytesToPageEnd;
            end
            if (DstAddress[11:6] == 6'h3f) begin
                BytesToPageEnd = 7'd64 - {1'b0, DstAddress[5:0]};
                if (BytesToPageEnd < Limit) Limit = BytesToPageEnd;
            end
            if (Limit > 7'd4) Limit = {Limit[6:2], 2'b00};
            else if (Limit == 7'd3) Limit = 7'd2;
            if (Limit == 0) Limit = 7'd1;
            ChunkBytes = Limit < 2 ? 7'd2 : {Limit[6:1], 1'b0};
        end
    endfunction

    // Valid lengths are 1, 2, or a multiple of four through 64. Decode
    // each bank once; all AXI and completion logic shares this metadata.
    always_comb begin
        for (int Bank = 0; Bank < 2; Bank++) begin
            OutBeats[Bank] = (OutBytes[Bank][6:2] != 0) ?
                              OutBytes[Bank][6:2] : 5'd1;
            OutAxsize[Bank] = (OutBytes[Bank][6:2] != 0) ? 3'd2 :
                               (OutBytes[Bank][1] ? 3'd1 : 3'd0);
        end
    end

    always_comb begin
        FillFinalEvt = Busy && RdDone && !RdError;
        ServiceEvt = Busy && (!FillBusy || FillFinalEvt) && !PipeError &&
                      PreparedValid && SrcLeft != 0 &&
                      (InState[0] == 0 || InState[1] == 0);

        RdCmdValid = Busy && FillBusy;
        RdCmdAddr = FillAddr;
        RdCmdSize = FillSize;
        RdCmdLen = FillLen;
        WrCmdValid = Busy && DrainBusy;
        WrCmdAddr = CommittedCursor;
        WrCmdSize = DrainSize;
        WrCmdLen = DrainLen;
        WrDataValid = Busy && DrainBusy;
        WrDataLocal = OutRdData;
        if (OutAxsize[DrainBank] == 3'd1) begin
            WrDataLocal = CommittedCursor[1] ? {OutRdData[15:0], 16'd0} :
                                      {16'd0, OutRdData[15:0]};
        end else if (OutAxsize[DrainBank] == 3'd0) begin
            case (CommittedCursor[1:0])
                2'd0: WrDataLocal = {24'd0, OutRdData[7:0]};
                2'd1: WrDataLocal = {16'd0, OutRdData[7:0], 8'd0};
                2'd2: WrDataLocal = {8'd0, OutRdData[7:0], 16'd0};
                default: WrDataLocal = {OutRdData[7:0], 24'd0};
            endcase
        end
        FirInValid = Busy && SendActive;
        FirInData = InputSample;
        FirInLast = Busy && SendActive && SendBlock && (({1'b0, SendPos} + 6'd1) >= SendSamples);
        FirOutReady = Busy && CollectActive && {1'b0, CollectCount} < OutBytes[CollectBank];
        FirClearValid = Busy && ClearPending;

        // A valid final R handshake can also reserve the other free bank.
        // This overlaps next-block setup with retirement of the current bank.
        ReadEvt = Busy && RdBeatEvt;
        WriteEvt = Busy && WrDone && !WrError;
        WriteBeats = OutBeats[DrainBank];
        WriteBytes = OutBytes[DrainBank];
        EpochEvt = Busy && CollectActive && FirOutValid && FirOutReady;
        EpochValue = FirOutEpoch;
        ClearEvt = Busy && ClearPending && FirClearValid && FirClearReady;

        Retire = Busy && !ClearPending && !SendActive && !CollectActive &&
                 !FillBusy && !DrainBusy &&
                 InState[0] == 0 && InState[1] == 0 &&
                 OutState[0] == 0 && OutState[1] == 0 &&
                 SentSamples == RecvSamples &&
                 ((SrcLeft == 0) || PipeError);
        RetireError = Retire && PipeError;
        RetireDone = Retire && !PipeError;
        FailCode = PipeFailCode;
        DstRemaining = DstLeft;
    end

    always_ff @(posedge Clk or negedge ResetN) begin
        if (!ResetN) begin
            Busy <= 1'b0;
            Chan <= 0;
            ClearPending <= 1'b0;
            PipeError <= 1'b0;
            PipeFailCode <= 0;
            SrcCursorReg <= 0;
            SrcLeft <= 0;
            DstPageOffset <= 0;
            CommittedCursor <= 0;
            DstLeft <= 0;
            SendActive <= 1'b0;
            SendBank <= 0;
            SendBlock <= 1'b0;
            SendPos <= 0;
            SendSamples <= 0;
            CollectActive <= 1'b0;
            CollectBank <= 0;
            CollectCount <= 0;
            CollectLo <= 0;
            SentSamples <= 0;
            RecvSamples <= 0;
            FillLen <= 0; DrainLen <= 0; FillSize <= 0; DrainSize <= 0;
            PreparedBytes <= 0; PreparedValid <= 0;
            FillBank <= 0;
            FillAddr <= 0;
            FillBusy <= 1'b0;
            DrainBank <= 0;
            DrainBusy <= 1'b0;
            SeqNext <= 0;
            InState[0] <= 0; InState[1] <= 0;
            OutState[0] <= 0; OutState[1] <= 0;
            InSeq[0] <= 0; InSeq[1] <= 0;
            InBlock[0] <= 1'b0; InBlock[1] <= 1'b0;
            OutSeq[0] <= 0; OutSeq[1] <= 0;
            InBytes[0] <= 0; InBytes[1] <= 0;
            OutBytes[0] <= 0; OutBytes[1] <= 0;
        end else if (Start && !Busy) begin
            Busy <= 1'b1;
            Chan <= StartChan;
            ClearPending <= StartClear;
            PipeError <= 1'b0;
            PipeFailCode <= 0;
            SrcCursorReg <= StartSrc;
            PreparedBytes <= ChunkBytes(StartLen, StartSrc[11:0], StartDst[11:0]);
            PreparedValid <= 1;
            SrcLeft <= StartLen;
            FillAddr <= 0;
            DstPageOffset <= StartDst[11:0];
            CommittedCursor <= StartDst;
            DstLeft <= StartLen;
            SendActive <= 1'b0;
            SendBlock <= 1'b0;
            CollectActive <= 1'b0;
            SentSamples <= 0;
            RecvSamples <= 0;
            FillBusy <= 1'b0;
            DrainBusy <= 1'b0;
            InState[0] <= 0; InState[1] <= 0;
            InBlock[0] <= 1'b0; InBlock[1] <= 1'b0;
            OutState[0] <= 0; OutState[1] <= 0;
            SeqNext <= 0;
        end else if (Busy) begin
            if (!PreparedValid && SrcLeft != 0) begin
                PreparedBytes <= ChunkBytes(SrcLeft, SrcCursorReg[11:0], DstPageOffset);
                PreparedValid <= 1;
            end
            if (RdDone) begin
                FillBusy <= 1'b0;
                if (RdError) begin
                    InState[FillBank] <= 0;
                    PipeError <= 1'b1;
                    if (!PipeError) PipeFailCode <= 6;
                end else begin
                    InState[FillBank] <= 2;
                end
            end

            if (ServiceEvt) begin
                logic                Fb;
                logic        [6:0]   Cb;
                Fb = (InState[0] == 0) ? 1'b0 : 1'b1;
                Cb = PreparedBytes;
                PreparedValid <= 0;
                FillBank <= Fb;
                FillAddr <= SrcCursorReg;
                FillBusy <= 1'b1;
                // 先寄存AXI编码，避免bank长度经减法和选择器传播到crossbar。
                FillLen <= Cb[6:2] == 0 ? 8'd0 : {3'd0, Cb[6:2]} - 8'd1;
                FillSize <= Cb[6:2] != 0 ? 3'd2 : 3'd1;
                InBytes[Fb] <= Cb;
                InSeq[Fb] <= SeqNext;
                InBlock[Fb] <= (SrcLeft <= Cb);
                SeqNext <= SeqNext + 8'd1;
                InState[Fb] <= 1;
                SrcCursorReg <= SrcCursorReg + {25'd0, Cb};
                SrcLeft <= SrcLeft - {25'd0, Cb};
                // Only the page offset is needed for the next reservation.
                DstPageOffset <= DstPageOffset + {5'd0, Cb};
            end

            if (!PipeError && !ClearPending && !SendActive &&
                (InState[0] == 2 || InState[1] == 2) &&
                (OutState[0] == 0 || OutState[1] == 0)) begin
                logic                Ib;
                logic                Ob;
                Ib = (InState[0] == 2 && InState[1] != 2) ? 1'b0 :
                     (InState[1] == 2 && InState[0] != 2) ? 1'b1 :
                     (SeqBefore(InSeq[0], InSeq[1]) ? 1'b0 : 1'b1);
                Ob = (OutState[0] == 0) ? 1'b0 : 1'b1;
                SendBank <= Ib;
                SendPos <= 0;
                SendSamples <= InBytes[Ib][6:1];
                SendBlock <= InBlock[Ib];
                SendActive <= 1'b1;
                InState[Ib] <= 3;
                OutState[Ob] <= 1;
                OutBytes[Ob] <= InBytes[Ib];
                OutSeq[Ob] <= InSeq[Ib];
            end

            // Sending reserves an output bank before the first FIR input
            // sample is issued. Collect independently selects the oldest
            // reservation, so a later block can start while an earlier
            // block is still being collected.
            if (!CollectActive && (OutState[0] == 1 || OutState[1] == 1)) begin
                logic                Cb;
                Cb = (OutState[0] == 1 && OutState[1] != 1) ? 1'b0 :
                     (OutState[1] == 1 && OutState[0] != 1) ? 1'b1 :
                     (SeqBefore(OutSeq[0], OutSeq[1]) ? 1'b0 : 1'b1);
                CollectBank <= Cb;
                CollectCount <= 0;
                CollectActive <= 1'b1;
            end

            if (SendActive && FirInValid && FirInReady) begin
                SentSamples <= SentSamples + 8'd1;
                if (({1'b0, SendPos} + 6'd1) >= SendSamples) begin
                    SendActive <= 1'b0;
                    InState[SendBank] <= 0;
                end else SendPos <= SendPos + 5'd1;
            end
            if (EpochEvt) begin
                RecvSamples <= RecvSamples + 8'd1;
                if (!CollectCount[1]) CollectLo <= FirOutData;
                if (({1'b0, CollectCount} + 7'd2) >= OutBytes[CollectBank]) begin
                    CollectActive <= 1'b0;
                    OutState[CollectBank] <= 2;
                end else CollectCount <= CollectCount + 6'd2;
            end
            if (ClearEvt) ClearPending <= 1'b0;

            if (PipeError) begin
                if (!FillBusy) begin
                    if (InState[0] == 2) InState[0] <= 0;
                    if (InState[1] == 2) InState[1] <= 0;
                end
                if (!DrainBusy && !CollectActive) begin
                    if (OutState[0] == 2) OutState[0] <= 0;
                    if (OutState[1] == 2) OutState[1] <= 0;
                end
            end

            if (!PipeError && !DrainBusy && (OutState[0] == 2 || OutState[1] == 2)) begin
                logic                Db;
                Db = (OutState[0] == 2 && OutState[1] != 2) ? 1'b0 :
                     (OutState[1] == 2 && OutState[0] != 2) ? 1'b1 :
                     (SeqBefore(OutSeq[0], OutSeq[1]) ? 1'b0 : 1'b1);
                DrainLen <= {3'd0, OutBeats[Db]} - 8'd1;
                DrainSize <= OutAxsize[Db];
                DrainBank <= Db;
                OutState[Db] <= 3;
                DrainBusy <= 1'b1;
            end
            if (WrDone) begin
                DrainBusy <= 1'b0;
                if (WrError) begin
                    PipeError <= 1'b1;
                    if (!PipeError) PipeFailCode <= 7;
                    OutState[DrainBank] <= 0;
                end else begin
                    DstLeft <= DstLeft - {25'd0, OutBytes[DrainBank]};
                    CommittedCursor <= CommittedCursor + {25'd0, OutBytes[DrainBank]};
                    OutState[DrainBank] <= 0;
                end
            end

            if (Retire) Busy <= 1'b0;
        end
    end
endmodule

`default_nettype wire
