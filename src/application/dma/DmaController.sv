`default_nettype none

// Six-channel DMA for the DiICT2026 AXI subset.
//
// UART transfers hold one byte; memory copies use a two-bank child pipeline.
// 应用版保留完成/错误和描述符状态，不包含FIR端点或性能统计。
module DmaController (
    input  logic                 ACLK,
    input  logic                 ARESETn,

    input  logic                 SAwValid,
    output logic                 SAwReady,
    input  logic        [31:0]   SAwAddr,
    input  logic        [2:0]    SAwSize,
    input  logic        [1:0]    SAwBurst,
    input  logic        [7:0]    SAwLen,
    input  logic                 SWValid,
    output logic                 SWReady,
    input  logic        [31:0]   SWData,
    input  logic                 SWLast,
    output logic                 SBValid,
    input  logic                 SBReady,
    output logic        [1:0]    SBResp,
    input  logic                 SArValid,
    output logic                 SArReady,
    input  logic        [31:0]   SArAddr,
    input  logic        [2:0]    SArSize,
    input  logic        [1:0]    SArBurst,
    input  logic        [7:0]    SArLen,
    output logic                 SRValid,
    input  logic                 SRReady,
    output logic        [31:0]   SRData,
    output logic        [1:0]    SRResp,
    output logic                 SRLast,

    output logic                 MAwValid,
    input  logic                 MAwReady,
    output logic        [31:0]   MAwAddr,
    output logic        [2:0]    MAwSize,
    output logic        [1:0]    MAwBurst,
    output logic        [7:0]    MAwLen,
    output logic                 MWValid,
    input  logic                 MWReady,
    output logic        [31:0]   MWData,
    output logic                 MWLast,
    input  logic                 MBValid,
    output logic                 MBReady,
    input  logic        [1:0]    MBResp,
    output logic                 MArValid,
    input  logic                 MArReady,
    output logic        [31:0]   MArAddr,
    output logic        [2:0]    MArSize,
    output logic        [1:0]    MArBurst,
    output logic        [7:0]    MArLen,
    input  logic                 MRValid,
    output logic                 MRReady,
    input  logic        [31:0]   MRData,
    input  logic        [1:0]    MRResp,
    input  logic                 MRLast,

    output logic                 UartTxValid,
    input  logic                 UartTxReady,
    output logic        [7:0]    UartTxData,
    input  logic                 UartRxValid,
    output logic                 UartRxReady,
    input  logic        [7:0]    UartRxData,
    output logic                 Irq
);
    localparam logic [1:0] RespOkay = 2'b00;
    localparam logic [10:0] FixedDescBudget = 11'd1024;
    import DmaTypes::*;

    logic        [31:0] ChSrc [0:5];
    logic        [31:0] ChDst [0:5];
    logic        [31:0] ChLen [0:5];
    logic        [31:0] ChCfg [0:5];
    // Configuration CSRs become live execution context after START.  The
    // legacy CUR_*/REMAIN and CUR_DESC CSRs below are read aliases, avoiding
    // a second 32-bit cursor bank per channel.
    logic        [31:0] ChDesc [0:5];
    logic        [31:0] ChLoop [0:5];
    logic        [31:0] ChCompleted [0:5];
    logic        [10:0] ChDescSteps [0:5];
    logic        [3:0]  ChErrorCode [0:5];
    logic        [5:0]  Running, Stopping, Stopped, Done, Error;
    logic        [5:0]  DonePending, ErrorPending;
    logic        [5:0]  DoneEnable, ErrorEnable;
    logic               GlobalEnable;
    logic        [2:0]  SchedPickChan;
    logic               SchedPickValid;
    logic        [2:0]  RrNext, RrLast;

    // Scalar transfers are UART bytes. Bulk memory copies bypass this byte.
    logic        [7:0] UnitData;
    localparam logic [2:0] UnitBytes = 3'd1;

    logic        [31:0] ActSrc, ActDst, ActRemain, ActDescAddr, ActNext;
    /* Configuration is deliberately kept as a complete word so reserved
       bits are carried into status/debug snapshots. */
    /* verilator lint_off UNUSEDSIGNAL */
    logic        [31:0] ActCfg;
    /* verilator lint_on UNUSEDSIGNAL */
    logic               ActDescMode;
    logic               DescError;
    // A source read burst remains owned by the DMA until its actual RLAST.
    // Remember an error seen before RLAST so the response channel can still
    // be drained without allowing the memory model/slave to remain active.
    logic               SrcReadError;
    logic        [2:0]  EngChan;
    logic               EngValid;
    logic        [3:0]  FailCode;
    logic        [2:0]  DescIndex;
    logic        [31:0] DescWords [0:4];
    logic               DescMagicValid;
    logic               DescLoaded [0:5];
    // Latched context for the descriptor currently being serviced by each
    // channel.  A payload unit may yield the shared engine after E_COMMIT;
    // when the channel is scheduled again, its context must come from the
    // descriptor rather than from the channel's launch configuration.
    logic        [31:0] DescNextCtx [0:5];

    // Independent memory fill/drain pipeline.  Each direction has its own
    // one-outstanding AXI state machine, so AR/R and AW/W/B may handshake in
    // the same cycle while the two banks carry adjacent chunks.
    logic               ParallelMode;
    logic               MemoryErrorPending, AxiIdle;
    logic        [3:0]  MemoryErrorCode;
    logic               MemStart, MemActive, MemStop;
    logic        [2:0]  MemChan;
    logic        [31:0] MemSrcCursor, MemDstCursor, MemSrcRemaining, MemDstRemaining;
    /* verilator lint_off UNUSEDSIGNAL */
    logic               MemFinish, MemStopFinish, MemServiceEvt, MemWriteEvt;
    /* verilator lint_on UNUSEDSIGNAL */
    logic        [6:0]  MemWriteBytes;
    logic               MemFailEvt;
    logic        [3:0]  MemFailCode;
    logic               MemRdValid;
    logic        [31:0] MemRdAddr;
    logic        [2:0]  MemRdSize;
    logic        [7:0]  MemRdLen;
    logic               MemWrValid, MemoryPayloadValid;
    logic        [31:0] MemWrAddr, MemWrData;
    logic        [2:0]  MemWrSize;
    logic        [7:0]  MemWrLen;

    // Memory copies use independent read and write burst controllers.
    logic               AxiRdValid;
    logic        [31:0] AxiRdAddr;
    logic        [2:0]  AxiRdSize;
    logic        [7:0]  AxiRdLen;
    logic               AxiREvt;
    logic        [3:0]  AxiRdBeat;
    logic               AxiRdDone, AxiRdError;
    logic               AxiWrValid;
    logic        [31:0] AxiWrAddr, AxiWrData;
    logic        [2:0]  AxiWrSize;
    logic        [7:0]  AxiWrLen;
    logic               AxiPayloadValid;
    logic               AxiAwEvt, AxiWEvt, AxiWrDone, AxiWrError;
    logic        [4:0]  AxiWrBeat;
    logic               AxiAwValid, AxiWValid, AxiBReady, AxiArValid, AxiRReady;
    logic        [31:0] AxiAwAddr, AxiWData, AxiArAddr;
    logic        [2:0]  AxiAwSize, AxiArSize;
    logic        [1:0]  AxiAwBurst, AxiArBurst;
    logic        [7:0]  AxiAwLen, AxiArLen;
    logic               AxiWLast;

    EngineStateT EngState;
    logic               CsrWrCommit;
    logic        [31:0] CsrWrAddr, CsrWrData;

    integer             I;

    logic               DescriptorPayloadValid;
    logic               ContextSrcWrite, ContextDstWrite, ContextLenWrite;
    logic        [2:0]  ContextChannel;
    logic        [31:0] ContextSrc, ContextDst, ContextLen;

    assign DescriptorPayloadValid =
        ValidPayloadCfg(DescWords[3], DescWords[2], DescWords[0], DescWords[1], 1'b1) &&
        (DescWords[3][16] || DescWords[4] == 0) &&
        (!DescWords[3][15] || ChLoop[EngChan] != 0) &&
        (!DescWords[3][16] || (DescWords[4] != 0 && ValidDescAddress(DescWords[4]))) &&
        (DescWords[3][15] || ChDescSteps[EngChan] < FixedDescBudget);

    // Only one hardware engine owns the channel context at a time. Select
    // its update before the channel register bank, rather than replicating
    // every engine's 32-bit data mux for each of the six channels.
    always_comb begin
        ContextChannel = EngChan;
        ContextSrcWrite = 1'b0;
        ContextDstWrite = 1'b0;
        ContextLenWrite = 1'b0;
        ContextSrc = ActSrc;
        ContextDst = ActDst;
        ContextLen = ActRemain;
        if (MemActive) begin
            ContextChannel = MemChan;
            if (MemWriteEvt) begin
                ContextLenWrite = 1'b1;
                ContextLen = MemDstRemaining - {25'd0, MemWriteBytes};
            end
            if (MemFinish) begin
                ContextSrcWrite = 1'b1;
                ContextDstWrite = 1'b1;
                ContextLenWrite = 1'b1;
                ContextSrc = MemSrcCursor;
                ContextDst = MemDstCursor;
                ContextLen = MemDstRemaining;
            end
        end else if (EngValid) begin
            case (EngState)
                EDescValidate: begin
                    if (ValidDescAddress(ActDescAddr) && DescMagicValid && DescriptorPayloadValid) begin
                        ContextSrcWrite = 1'b1;
                        ContextDstWrite = 1'b1;
                        ContextLenWrite = 1'b1;
                        ContextSrc = DescWords[0];
                        ContextDst = DescWords[1];
                        ContextLen = DescWords[2];
                    end
                end
                ECommit: begin
                    ContextSrcWrite = 1'b1;
                    ContextDstWrite = 1'b1;
                    ContextLenWrite = 1'b1;
                    if (ActCfg[1:0] == EpMem && ActCfg[4])
                        ContextSrc = ActSrc + {29'd0, UnitBytes};
                    if (ActCfg[3:2] == EpMem && ActCfg[5])
                        ContextDst = ActDst + {29'd0, UnitBytes};
                    ContextLen = ActRemain - {29'd0, UnitBytes};
                end
                default: begin end
            endcase
        end
    end

    // Find the first runnable channel at/after rr_next, then wrap once.
    // Both loops have constant indices, avoiding a general modulo-6 circuit.
    // One choice drives functional scheduling and optional observability.
    always_comb begin
        SchedPickValid = 1'b0;
        SchedPickChan = RrNext;
        for (int unsigned Channel = 0; Channel < 6; Channel++) begin
            if (!SchedPickValid && (3'(Channel) >= RrNext) && Running[Channel]) begin
                SchedPickValid = 1'b1;
                SchedPickChan = 3'(Channel);
            end
        end
        for (int unsigned Channel = 0; Channel < 6; Channel++) begin
            if (!SchedPickValid && Running[Channel]) begin
                SchedPickValid = 1'b1;
                SchedPickChan = 3'(Channel);
            end
        end
    end



    /* verilator lint_off UNUSEDSIGNAL */
    function automatic logic [31:0] CsrRead(input logic [31:0] Address);
        logic        [11:0] Off;
        logic        [6:0]  LocalOff;
        logic        [2:0]  Channel;
        logic               ChannelValid;
        logic        [31:0] StatusWord;
        begin
            CsrRead = 0;
            Off = Address[11:0];
            LocalOff = Off[6:0];
            Channel = 3'd0;
            ChannelValid = 1'b0;
            StatusWord = 32'd0;
            if (Address[31:16] == 16'h4003) begin
                case (Off)
                    12'h000: CsrRead = 32'h444d_4136;
                    12'h004: CsrRead = 32'h0003_0000;
                    12'h008: CsrRead = {30'd0, GlobalEnable, 1'b0};
                    12'h00c: CsrRead = {10'd0, Error, 10'd0, Running};
                    12'h010: CsrRead = {26'd0, DonePending};
                    12'h014: CsrRead = {26'd0, ErrorPending};
                    12'h018: CsrRead = {26'd0, DoneEnable};
                    12'h01c: CsrRead = {26'd0, ErrorEnable};
                    12'h020: CsrRead = {18'd0, (ErrorPending & ErrorEnable), 2'd0,
                                          (DonePending & DoneEnable)};
                    12'h024: CsrRead = {15'd0, EngValid, 5'd0, RrNext, 5'd0, RrLast};
                    12'h028: CsrRead = 0; // 原统计地址保留，功能版读零。
                    12'h02c: CsrRead = 0; // 原统计地址保留，功能版读零。
                    12'h030: CsrRead = 0; // 原统计地址保留，功能版读零。
                    12'h034: CsrRead = 0; // 原统计地址保留，功能版读零。
                    default: begin
                        if ((Off >= 12'h100) && (Off <= 12'h3d8) && (Off[1:0] == 0)) begin
                            // Select one channel before decoding its field so
                            // synthesis does not build six complete read words.
                            case (Off[9:7])
                                3'd2: begin Channel = 3'd0; ChannelValid = 1'b1; end
                                3'd3: begin Channel = 3'd1; ChannelValid = 1'b1; end
                                3'd4: begin Channel = 3'd2; ChannelValid = 1'b1; end
                                3'd5: begin Channel = 3'd3; ChannelValid = 1'b1; end
                                3'd6: begin Channel = 3'd4; ChannelValid = 1'b1; end
                                3'd7: begin Channel = 3'd5; ChannelValid = 1'b1; end
                                default: begin Channel = 3'd0; ChannelValid = 1'b0; end
                            endcase
                            if (ChannelValid) begin
                                StatusWord[1] = Running[Channel];
                                StatusWord[2] = Stopping[Channel];
                                StatusWord[3] = Stopped[Channel];
                                StatusWord[4] = Done[Channel];
                                StatusWord[5] = Error[Channel];
                                StatusWord[6] = ChCfg[Channel][6];
                                case (LocalOff)
                                    7'h00: CsrRead = ChSrc[Channel];
                                    7'h04: CsrRead = ChDst[Channel];
                                    7'h08: CsrRead = ChLen[Channel];
                                    7'h0c: CsrRead = ChCfg[Channel];
                                    7'h10: CsrRead = ChDesc[Channel];
                                    7'h14: CsrRead = ChLoop[Channel];
                                    7'h18: CsrRead = {21'd0, FixedDescBudget};
                                    7'h1c: CsrRead = 32'd0; // removed EXPECT_EPOCH
                                    7'h24: CsrRead = StatusWord;
                                    7'h28: CsrRead = ChSrc[Channel];
                                    7'h2c: CsrRead = ChDst[Channel];
                                    7'h30: CsrRead = ChLen[Channel];
                                    7'h34: CsrRead = ChDesc[Channel];
                                    7'h38: CsrRead = ChCompleted[Channel];
                                    // Removed per-channel performance counters.
                                    // Their legacy addresses remain read-only zero.
                                    7'h3c, 7'h40, 7'h44, 7'h48, 7'h4c: CsrRead = 32'd0;
                                    7'h50: CsrRead = {28'd0, ChErrorCode[Channel]};
                                    7'h54, 7'h58: CsrRead = 32'd0;
                                    default: CsrRead = 32'd0;
                                endcase
                            end
                        end
                    end
                endcase
            end
        end
    endfunction
    /* verilator lint_on UNUSEDSIGNAL */

    assign MemStart = EngValid && (EngState == EPrep) &&
                      ActCfg[1:0] == EpMem && ActCfg[3:2] == EpMem;
    assign MemActive = ParallelMode && !EngValid;
    assign MemStop = Stopping[MemChan] || MemoryErrorPending || MemFailEvt;
    assign AxiRdValid = MemActive && MemRdValid;
    assign AxiRdAddr = MemRdAddr;
    assign AxiRdSize = MemRdSize;
    assign AxiRdLen = MemRdLen;
    assign AxiWrValid = MemActive && MemWrValid;
    assign AxiWrAddr = MemWrAddr;
    assign AxiWrSize = MemWrSize;
    assign AxiWrLen = MemWrLen;
    assign AxiPayloadValid = MemoryPayloadValid;
    assign AxiWrData = MemWrData;

    DmaAxiMaster UAxiRw (
        .Clk(ACLK), .ResetN(ARESETn),
        .StopNew(MemoryErrorPending || MemFailEvt), .Idle(AxiIdle),
        .RdCmdValid(AxiRdValid),
        .RdCmdAddr(AxiRdAddr),
        .RdCmdSize(AxiRdSize), .RdCmdLen(AxiRdLen),
        .RdBeatEvt(AxiREvt), .RdBeat(AxiRdBeat),
        .RdDone(AxiRdDone), .RdError(AxiRdError),
        .WrCmdValid(AxiWrValid),
        .WrCmdAddr(AxiWrAddr),
        .WrCmdSize(AxiWrSize), .WrCmdLen(AxiWrLen),
        .WrDataValid(AxiPayloadValid), .WrDataLocal(AxiWrData),
        .WrAwEvt(AxiAwEvt),
        .WrBeatEvt(AxiWEvt), .WrBeat(AxiWrBeat),
        .WrDone(AxiWrDone), .WrError(AxiWrError),
        .MAwValid(AxiAwValid), .MAwReady(MAwReady), .MAwAddr(AxiAwAddr),
        .MAwSize(AxiAwSize), .MAwBurst(AxiAwBurst), .MAwLen(AxiAwLen),
        .MWValid(AxiWValid), .MWReady(MWReady), .MWData(AxiWData),
        .MWLast(AxiWLast), .MBValid(MBValid), .MBReady(AxiBReady),
        .MBResp(MBResp), .MArValid(AxiArValid), .MArReady(MArReady),
        .MArAddr(AxiArAddr), .MArSize(AxiArSize), .MArBurst(AxiArBurst),
        .MArLen(AxiArLen), .MRValid(MRValid), .MRReady(AxiRReady),
        .MRResp(MRResp), .MRLast(MRLast)
    );

    DmaMemoryPipeline UMemPipe (
        .ACLK(ACLK), .ARESETn(ARESETn), .Start(MemStart), .Active(MemActive),
        .StartChan(EngChan), .StartSrc(ActSrc), .StartDst(ActDst), .StartLen(ActRemain),
        .StartSrcInc(ActCfg[4]), .StartDstInc(ActCfg[5]), .Stop(MemStop),
        .Chan(MemChan), .SrcCursor(MemSrcCursor), .DstCursor(MemDstCursor),
        .SrcRemaining(MemSrcRemaining), .DstRemaining(MemDstRemaining),
        .Finish(MemFinish), .StopFinish(MemStopFinish), .ServiceEvt(MemServiceEvt),
        .WriteEvt(MemWriteEvt),
        .WriteBytes(MemWriteBytes), .FailEvt(MemFailEvt), .FailCode(MemFailCode),
        .RdCmdValid(MemRdValid),
        .RdCmdAddr(MemRdAddr), .RdCmdSize(MemRdSize),
        .RdCmdLen(MemRdLen),
        .RdBeatEvt(AxiREvt), .RdBeat(AxiRdBeat),
        .RdDataLocal(MRData), .RdDone(AxiRdDone),
        .RdError(AxiRdError),
        .WrCmdValid(MemWrValid),
        .WrCmdAddr(MemWrAddr), .WrCmdSize(MemWrSize),
        .WrCmdLen(MemWrLen), .WrDataValid(MemoryPayloadValid),
        .WrDataLocal(MemWrData), .WrAwEvt(AxiAwEvt),
        .WrBeatEvt(AxiWEvt), .WrBeat(AxiWrBeat),
        .WrDone(AxiWrDone), .WrError(AxiWrError)
    );

    DmaCsrBus UCsrBus (
        .ACLK(ACLK), .ARESETn(ARESETn),
        .SAwValid(SAwValid), .SAwReady(SAwReady), .SAwAddr(SAwAddr),
        .SAwSize(SAwSize), .SAwBurst(SAwBurst), .SAwLen(SAwLen),
        .SWValid(SWValid), .SWReady(SWReady), .SWData(SWData), .SWLast(SWLast),
        .SBValid(SBValid), .SBReady(SBReady), .SBResp(SBResp),
        .SArValid(SArValid), .SArReady(SArReady), .SArAddr(SArAddr),
        .SArSize(SArSize), .SArBurst(SArBurst), .SArLen(SArLen),
        .SRValid(SRValid), .SRReady(SRReady), .ReadData(CsrRead(SArAddr)),
        .SRData(SRData), .SRResp(SRResp), .SRLast(SRLast),
        .WriteCommit(CsrWrCommit), .WriteAddr(CsrWrAddr), .WriteDataLocal(CsrWrData)
    );

    assign MBReady = MemActive ? AxiBReady :
                      (EngState == EDstB);
    assign MRReady = MemActive ? AxiRReady :
                      ((EngState == ESrcR) || (EngState == EDescR));

    DmaBusMux UBusMux (
        .EngState(EngState), .EngValid(EngValid), .MemActive(MemActive),
        .ActSrc(ActSrc), .ActDst(ActDst), .ActDescAddr(ActDescAddr),
        .UnitData(UnitData),
        .BusAwValid(AxiAwValid), .BusAwAddr(AxiAwAddr), .BusAwSize(AxiAwSize),
        .BusAwBurst(AxiAwBurst), .BusAwLen(AxiAwLen), .BusWValid(AxiWValid),
        .BusWData(AxiWData), .BusWLast(AxiWLast), .BusArValid(AxiArValid),
        .BusArAddr(AxiArAddr), .BusArSize(AxiArSize), .BusArBurst(AxiArBurst),
        .BusArLen(AxiArLen),
       
        .MAwValid(MAwValid), .MAwAddr(MAwAddr), .MAwSize(MAwSize), .MAwBurst(MAwBurst),
        .MAwLen(MAwLen), .MWValid(MWValid), .MWData(MWData), .MWLast(MWLast),
        .MArValid(MArValid), .MArAddr(MArAddr), .MArSize(MArSize), .MArBurst(MArBurst),
        .MArLen(MArLen), .UartTxValid(UartTxValid),
        .UartTxData(UartTxData), .UartRxReady(UartRxReady)
    );

    assign Irq = (|(DonePending & DoneEnable)) || (|(ErrorPending & ErrorEnable));

    always_ff @(posedge ACLK or negedge ARESETn) begin
        if (!ARESETn) begin
            GlobalEnable <= 1'b0; DonePending <= 0; ErrorPending <= 0;
            DoneEnable <= 0; ErrorEnable <= 0;
            Running <= 0; Stopping <= 0; Stopped <= 0; Done <= 0; Error <= 0;

            RrNext <= 0; RrLast <= 0; EngValid <= 0; EngState <= EIdle;
            ParallelMode <= 1'b0;
            MemoryErrorPending <= 1'b0; MemoryErrorCode <= 4'd0;
            EngChan <= 0; FailCode <= 0; DescIndex <= 0;
            ActSrc <= 0; ActDst <= 0; ActRemain <= 0;
            ActDescAddr <= 0; ActNext <= 0; ActCfg <= 0;
            ActDescMode <= 0;
            DescError <= 1'b0; SrcReadError <= 1'b0;
            for (I = 0; I < 6; I = I + 1) begin
                ChSrc[I] <= 0; ChDst[I] <= 0; ChLen[I] <= 0; ChCfg[I] <= 0;
                ChDesc[I] <= 0; ChLoop[I] <= 0;
                ChCompleted[I] <= 0; ChDescSteps[I] <= 0; ChErrorCode[I] <= 0;
                DescLoaded[I] <= 1'b0; DescNextCtx[I] <= 0;

            end
            UnitData <= 0;
            DescWords[0] <= 0; DescWords[1] <= 0; DescWords[2] <= 0;
            DescWords[3] <= 0; DescWords[4] <= 0; DescMagicValid <= 1'b0;
        end else begin
            if (CsrWrCommit) begin
                    logic        [2:0]  Wc;
                    Wc = 3'((32'(CsrWrAddr[11:0]) - 32'h0000_0100) >> 7);
                    if (CsrWrAddr[31:16] == 16'h4003 && CsrWrAddr[11:0] >= 12'h100 &&
                        CsrWrAddr[11:0] <= 12'h3d8 && CsrWrAddr[6:0] == 7'h20) begin
                        if (CsrWrData[3:0] == 1) begin
                            Running[Wc] <= 1'b1; Stopping[Wc] <= 1'b0;
                            Stopped[Wc] <= 1'b0; Done[Wc] <= 1'b0; Error[Wc] <= 1'b0;
                            ChDescSteps[Wc] <= 0;
                            DescLoaded[Wc] <= 1'b0;
                            DescNextCtx[Wc] <= 0;

                            if (!((ChCfg[Wc][6] && ChCfg[Wc][31:18] == 0 && !ChCfg[Wc][17] &&
                                   !ChCfg[Wc][10] && !ChCfg[Wc][9] &&
                                   ValidDescAddress(ChDesc[Wc]) &&
                                   (!ChCfg[Wc][15] || ChLoop[Wc] != 0)) ||
                                  (!ChCfg[Wc][6] && ValidPayloadCfg(ChCfg[Wc], ChLen[Wc],
                                                                      ChSrc[Wc], ChDst[Wc], 1'b0)))) begin
                                Running[Wc] <= 1'b0; Error[Wc] <= 1'b1; ChErrorCode[Wc] <= 1;
                                if (ChCfg[Wc][8]) ErrorPending[Wc] <= 1'b1;
                            end
                        end else if (CsrWrData[3:0] == 4) begin
                            Stopping[Wc] <= 1'b1;
                        end else if (CsrWrData[3:0] == 8) begin
                            Running[Wc] <= 1'b0; Stopping[Wc] <= 1'b0;
                            Stopped[Wc] <= 1'b0; Done[Wc] <= 1'b0; Error[Wc] <= 1'b0;
                            ChErrorCode[Wc] <= 0;
                            DescLoaded[Wc] <= 1'b0;
                            DescNextCtx[Wc] <= 0;

                        end else if (CsrWrData[3:0] != 0) begin
                            Error[Wc] <= 1'b1; ChErrorCode[Wc] <= 1;
                        end
                    end else if (CsrWrAddr[15:8] == 8'h00) begin
                        case (CsrWrAddr[7:0])
                            8'h08: begin
                                if (CsrWrData[0]) GlobalEnable <= 1'b1;
                            end
                            8'h10: DonePending <= DonePending & ~CsrWrData[5:0];
                            8'h14: ErrorPending <= ErrorPending & ~CsrWrData[5:0];
                            8'h18: DoneEnable <= CsrWrData[5:0];
                            8'h1c: ErrorEnable <= CsrWrData[5:0];
                            default: begin end
                        endcase
                    end else if (CsrWrAddr[31:16] == 16'h4003 && CsrWrAddr[11:0] >= 12'h100 &&
                                 CsrWrAddr[11:0] <= 12'h3d8) begin
                        case (CsrWrAddr[6:0])
                            7'h00: ChSrc[Wc] <= CsrWrData;
                            7'h04: ChDst[Wc] <= CsrWrData;
                            7'h08: ChLen[Wc] <= CsrWrData;
                            7'h0c: ChCfg[Wc] <= CsrWrData;
                            7'h10: ChDesc[Wc] <= CsrWrData;
                            7'h14: ChLoop[Wc] <= CsrWrData;
                            7'h18: begin end // read-only compatibility CSR
                            7'h1c: begin end // removed EXPECT_EPOCH: writes ignored
                            default: begin end
                        endcase
                    end
            end

            if (ContextSrcWrite) ChSrc[ContextChannel] <= ContextSrc;
            if (ContextDstWrite) ChDst[ContextChannel] <= ContextDst;
            if (ContextLenWrite) ChLen[ContextChannel] <= ContextLen;

            if (!EngValid && !ParallelMode && GlobalEnable) begin
                integer             Pick;
                Pick = int'(SchedPickChan);
                if (SchedPickValid) begin
                    EngValid <= 1'b1; EngChan <= Pick[2:0]; RrLast <= Pick[2:0];
                    RrNext <= (Pick == 5) ? 3'd0 : 3'(Pick + 1);
                    if (ChCfg[Pick][6] && !DescLoaded[Pick]) begin
                        ActDescAddr <= ChDesc[Pick];
                        ActCfg <= ChCfg[Pick];
                        ActDescMode <= 1'b1;
                        DescIndex <= 0; DescError <= 1'b0;
                        EngState <= EDescAr;
                    end else if (DescLoaded[Pick]) begin
                        // A descriptor payload can span multiple scheduling
                        // turns.  Restore its live per-channel context;
                        // DESC_MODE is the one synthetic bit in ch_cfg.
                        ActSrc <= ChSrc[Pick]; ActDst <= ChDst[Pick]; ActRemain <= ChLen[Pick];
                        // ch_cfg carries the current descriptor config with
                        // DESC_MODE forced high to retain the channel mode.
                        ActCfg <= ChCfg[Pick] & 32'hffff_ffbf;
                        ActNext <= DescNextCtx[Pick];
                        ActDescMode <= 1'b1;
                        EngState <= EPrep;
                    end else begin
                        ActSrc <= ChSrc[Pick]; ActDst <= ChDst[Pick]; ActRemain <= ChLen[Pick];
                        ActCfg <= ChCfg[Pick]; ActDescMode <= ChCfg[Pick][6];
                        EngState <= EPrep;
                    end
                end
            end

            // A stream/descriptor engine may be promoted while the previous
            // parallel transaction is being retired (for example after an
            // AXI error).  Once eng_valid is set it owns the shared AXI
            // response channel; do not let the stale parallel_mode bit keep
            // selecting the p-side state machine.
            if (MemActive) begin
                if (MemFailEvt && !MemoryErrorPending) begin
                    MemoryErrorPending <= 1'b1;
                    MemoryErrorCode <= MemFailCode;
                end
                if (MemoryErrorPending && AxiIdle) begin
                    // Keep both response paths owned until every previously
                    // offered address and accepted transaction has completed.
                    FailCode <= MemoryErrorCode; EngChan <= MemChan; EngState <= EFail;
                    ParallelMode <= 1'b0; EngValid <= 1'b1;
                    MemoryErrorPending <= 1'b0;
                end
                if (MemFinish && !MemoryErrorPending && !MemFailEvt) begin
                    ParallelMode <= 1'b0;
                    if (MemStopFinish) begin
                        Running[MemChan] <= 1'b0; Stopping[MemChan] <= 1'b0; Stopped[MemChan] <= 1'b1;
                    end else if (MemSrcRemaining != 0) begin
                        // Quantum yield: live cursors above are the resume state.
                    end else if (ActDescMode) begin
                        DescLoaded[MemChan] <= 1'b0;
                        DescNextCtx[MemChan] <= 0;

                        ChCompleted[MemChan] <= SatAdd32(ChCompleted[MemChan], 32'd1);
                        ChDescSteps[MemChan] <= ChDescSteps[MemChan] + 1'b1;
                        if (ActCfg[16] && ActNext != 0 &&
                            ((!ActCfg[15] && (ChDescSteps[MemChan] + 1 < FixedDescBudget)) ||
                             (ActCfg[15] && (ChLoop[MemChan] > 1)))) begin
                            if (ActCfg[15]) ChLoop[MemChan] <= ChLoop[MemChan] - 1;
                            ChDesc[MemChan] <= ActNext;
                        end else begin
                            Running[MemChan] <= 1'b0; Stopped[MemChan] <= Stopping[MemChan]; Done[MemChan] <= 1'b1;
                            if (ActCfg[7]) DonePending[MemChan] <= 1'b1;
                        end
                    end else begin
                        Running[MemChan] <= 1'b0; Stopped[MemChan] <= Stopping[MemChan]; Done[MemChan] <= 1'b1;
                        if (ActCfg[7]) DonePending[MemChan] <= 1'b1;
                    end
                end
            end else if (EngValid) begin
                case (EngState)
                    // Descriptor fetch and validation.
                    EDescAr: begin
                        if (MArValid && MArReady)
                            EngState <= EDescR;
                    end
                    EDescR: if (MRValid && MRReady) begin
                        if (DescError || MRResp != RespOkay || ((DescIndex == 5) != MRLast)) begin
                            // A descriptor fetch is a six-beat burst.  If
                            // an early beat errors, keep RREADY asserted and
                            // drain through RLAST before entering E_FAIL.
                            if (MRResp != RespOkay || ((DescIndex == 5) != MRLast))
                                DescError <= 1'b1;
                            if (MRLast) begin
                                FailCode <= 3;
                                EngState <= EFail;
                                DescError <= 1'b0;
                            end else begin
                                DescIndex <= DescIndex + 1;
                            end
                        end else begin
                            case (DescIndex)
                                3'd0: DescWords[0] <= MRData;
                                3'd1: DescWords[1] <= MRData;
                                3'd2: DescWords[2] <= MRData;
                                3'd3: DescWords[3] <= MRData;
                                3'd4: DescWords[4] <= MRData;
                                3'd5: DescMagicValid <= (MRData == 32'h444d_4131);
                                default: begin end
                            endcase
                            if (DescIndex == 5)
                                EngState <= EDescValidate;
                            else
                                DescIndex <= DescIndex + 1;
                        end
                    end
                    EDescValidate: begin
                        if (!ValidDescAddress(ActDescAddr) || !DescMagicValid) begin
                            FailCode <= DescMagicValid ? 2 : 4;
                            EngState <= EFail;
                        end else if (!DescriptorPayloadValid) begin
                            FailCode <= (!DescWords[3][15] &&
                                (ChDescSteps[EngChan] >= FixedDescBudget)) ? 5 : 1;
                            EngState <= EFail;
                        end else begin
                            ActSrc <= DescWords[0];
                            ActDst <= DescWords[1];
                            ActRemain <= DescWords[2];
                            ActCfg <= DescWords[3];
                            ActNext <= DescWords[4];
                            ActDescMode <= 1'b1;
                            DescLoaded[EngChan] <= 1'b1;
                            ChCfg[EngChan] <= DescWords[3] | 32'h0000_0040;
                            DescNextCtx[EngChan] <= DescWords[4];

                            ChDesc[EngChan] <= ActDescAddr;
                            EngState <= EPrep;
                        end
                    end

                    // Select the child data path, then prepare one stream unit.
                    EPrep: begin
                        SrcReadError <= 1'b0;
                        if (ActCfg[1:0] == EpMem && ActCfg[3:2] == EpMem) begin
                            ParallelMode <= 1'b1; EngValid <= 1'b0;
                            // dma_mem_pipe captures its context on this edge.
                        end else if (Stopping[EngChan]) begin
                            Stopped[EngChan] <= 1'b1;
                            Running[EngChan] <= 1'b0;
                            Stopping[EngChan] <= 1'b0;
                            EngValid <= 1'b0;
                            EngState <= EIdle;
                        end else begin
                            EngState <= (ActCfg[1:0] == EpMem) ? ESrcAr : ESrcStream;
                        end
                    end
                    // Source transfer: memory read or stream endpoint intake.
                    ESrcAr: if (MArValid && MArReady) begin
                        SrcReadError <= 1'b0;
                        EngState <= ESrcR;
                    end
                    ESrcR: if (MRValid && MRReady) begin
                        if (SrcReadError || MRResp != RespOkay || !MRLast) begin
                            if (MRResp != RespOkay || !MRLast)
                                SrcReadError <= 1'b1;
                            // Even after an error, keep RREADY asserted until
                            // the slave's actual RLAST.  Only then may the
                            // engine enter E_FAIL and release the channel.
                            if (MRLast) begin
                                FailCode <= 6;
                                SrcReadError <= 1'b0;
                                EngState <= EFail;
                            end
                        end else begin
                            UnitData <= MRData[7:0];
                            EngState <= (ActCfg[3:2] == EpMem) ? EDstAw : EDstStream;
                        end
                    end
                    ESrcStream: begin
                        if (UartRxValid && UartRxReady) begin
                            UnitData <= UartRxData;
                            EngState <= EDstAw;
                        end
                    end

                    // Destination transfer and accepted-unit commit.
                    EDstAw: if (MAwValid && MAwReady) EngState <= EDstW;
                    EDstW: if (MWValid && MWReady) EngState <= EDstB;
                    EDstB: if (MBValid && MBReady) begin
                        if (MBResp != RespOkay) begin
                            FailCode <= 7;
                            EngState <= EFail;
                        end else begin
                            EngState <= ECommit;
                        end
                    end
                    EDstStream: begin
                        if (UartTxValid && UartTxReady) begin
                            EngState <= ECommit;
                        end
                    end
                    ECommit: begin
                        if ((ActCfg[1:0] == EpMem) && ActCfg[4])
                            ActSrc <= ActSrc + {29'd0, UnitBytes};
                        if ((ActCfg[3:2] == EpMem) && ActCfg[5])
                            ActDst <= ActDst + {29'd0, UnitBytes};
                        ActRemain <= ActRemain - {29'd0, UnitBytes};
                        if (ActRemain <= UnitBytes) begin
                            // The current descriptor context is retired whether
                            // the channel chains to another task or finishes.
                            DescLoaded[EngChan] <= 1'b0;
                            DescNextCtx[EngChan] <= 0;

                            if (ActDescMode) begin
                                ChCompleted[EngChan] <= SatAdd32(ChCompleted[EngChan], 32'd1);
                                ChDescSteps[EngChan] <= ChDescSteps[EngChan] + 1'b1;
                                if (ActCfg[16] && ActNext != 0 &&
                                    ((!ActCfg[15] && (ChDescSteps[EngChan] + 1 < FixedDescBudget)) ||
                                     (ActCfg[15] && (ChLoop[EngChan] > 1)))) begin
                                    if (ActCfg[15])
                                        ChLoop[EngChan] <= ChLoop[EngChan] - 1;
                                    ChDesc[EngChan] <= ActNext;
                                    EngValid <= 1'b0;
                                    EngState <= EIdle;
                                end else begin
                                    Running[EngChan] <= 1'b0;
                                    Stopped[EngChan] <= Stopping[EngChan];
                                    Done[EngChan] <= 1'b1;
                                    if (ActCfg[7])
                                        DonePending[EngChan] <= 1'b1;
                                    EngValid <= 1'b0;
                                    EngState <= EIdle;
                                end
                            end else begin
                                Running[EngChan] <= 1'b0;
                                Stopped[EngChan] <= Stopping[EngChan];
                                Done[EngChan] <= 1'b1;
                                if (ActCfg[7])
                                    DonePending[EngChan] <= 1'b1;
                                EngValid <= 1'b0;
                                EngState <= EIdle;
                            end
                        end else begin
                            EngValid <= 1'b0;
                            EngState <= EIdle;
                        end
                    end

                    // Report an engine failure only after any read response is drained.
                    EFail: begin
                        Running[EngChan] <= 1'b0;
                        Error[EngChan] <= 1'b1;
                        Stopped[EngChan] <= 1'b1;
                        if (ChErrorCode[EngChan] == 0)
                            ChErrorCode[EngChan] <= FailCode;
                        if (ActCfg[8])
                            ErrorPending[EngChan] <= 1'b1;
                        if (ActDescMode) begin
                            DescLoaded[EngChan] <= 1'b0;
                            DescNextCtx[EngChan] <= 0;

                        end
                        EngValid <= 1'b0;
                        EngState <= EIdle;
                    end
                    default: EngState <= EIdle;
                endcase
            end
        end
    end

endmodule

`default_nettype wire
