`default_nettype none

// 六通道共享描述符执行器。配置、任务控制、payload流水和观察计数分别维护。
module DmaController #(
    parameter bit EnablePerfCounters = 1'b1,
    parameter int WideDataBits = 32,
    parameter int DataBytes = 16384
) (
    output WideTypes::RequestT WideRequest,
    /* verilator lint_off UNUSEDSIGNAL */
    input WideTypes::ResponseT WideResponse,
    /* verilator lint_on UNUSEDSIGNAL */
    input logic         ACLK,
    input logic         ARESETn,

    input logic         SAwValid,
    output logic        SAwReady,
    input logic  [31:0] SAwAddr,
    input logic  [2:0]  SAwSize,
    input logic  [1:0]  SAwBurst,
    input logic  [7:0]  SAwLen,
    input logic         SWValid,
    output logic        SWReady,
    input logic  [31:0] SWData,
    input logic         SWLast,
    output logic        SBValid,
    input logic         SBReady,
    output logic [1:0]  SBResp,
    input logic         SArValid,
    output logic        SArReady,
    input logic  [31:0] SArAddr,
    input logic  [2:0]  SArSize,
    input logic  [1:0]  SArBurst,
    input logic  [7:0]  SArLen,
    output logic        SRValid,
    input logic         SRReady,
    output logic [31:0] SRData,
    output logic [1:0]  SRResp,
    output logic        SRLast,

    output logic        MAwValid,
    input logic         MAwReady,
    output logic [31:0] MAwAddr,
    output logic [2:0]  MAwSize,
    output logic [1:0]  MAwBurst,
    output logic [7:0]  MAwLen,
    output logic        MWValid,
    input logic         MWReady,
    output logic [31:0] MWData,
    output logic        MWLast,
    input logic         MBValid,
    output logic        MBReady,
    input logic  [1:0]  MBResp,
    output logic        MArValid,
    input logic         MArReady,
    output logic [31:0] MArAddr,
    output logic [2:0]  MArSize,
    output logic [1:0]  MArBurst,
    output logic [7:0]  MArLen,
    input logic         MRValid,
    output logic        MRReady,
    input logic  [31:0] MRData,
    input logic  [1:0]  MRResp,
    input logic         MRLast,

    output logic        FirInValid,
    input logic         FirInReady,
    output logic [15:0] FirInData,
    output logic        FirInLast,
    input logic         FirOutValid,
    output logic        FirOutReady,
    input logic  [15:0] FirOutData,
    input logic  [31:0] FirOutEpoch,
    output logic        UartTxValid,
    /* verilator lint_off UNUSEDSIGNAL */
    input logic         UartTxReady,
    output logic [7:0]  UartTxData,
    input logic         UartRxValid,
    output logic        UartRxReady,
    input logic  [7:0]  UartRxData,
    output logic        FirClearValid,
    input logic         FirClearReady,
    output logic        Irq
);
    import DmaTypes::*;
    EngineStateT EngState;
    logic [31:0]       ChSrc [0:5], ChDst [0:5], ChLen [0:5], ChCfg [0:5], ChDesc [0:5];
    logic [5:0]        Running, EngSelect;
    logic              GlobalEnable, EngValid;
    logic [2:0]        EngChan, RrNext;
    logic [31:0]       ActSrc, ActDst, ActRemain, ActCfg, ActDescAddr, ActNext;
    logic              ActDescMode, TaskError, DescError, DescMagicValid;
    logic [3:0]        FailCode;
    logic [2:0]        DescIndex;
    logic [31:0]       DescWords [0:4];
    logic              DescriptorPayloadValid;
    logic              CsrWrCommit, CsrWriteAllowed, PipePerfClear;
    logic [31:0]       CsrWrAddr, CsrWrData, CsrReadData;
    logic [31:0]       TotalPayload, TotalReadBeats, TotalWriteBeats, TotalWaitCycles;
    logic [31:0]       PipePerfCount [0:20];
    logic [20:0]       PerfEvent, PipeEvents;
    logic              MemStart, MemActive, MemFinish, MemFailEvt;
    logic [3:0]        MemFailCode;
    logic              MemReadEvt, MemWriteEvt;
    logic [4:0]        MemWriteBeats;
    logic [6:0]        MemWriteBytes;
    logic              MemRdValid, MemWrValid, MemoryPayloadValid;
    logic [31:0]       MemRdAddr, MemWrAddr, MemWrData;
    logic [2:0]        MemRdSize, MemWrSize;
    logic [7:0]        MemRdLen, MemWrLen;
    logic              PipeStart, PipeMode, PipeRetire, PipeErrorEvt;
    logic [3:0]        PipeFailCode;
    logic              PipeReadEvt, PipeWriteEvt;
    logic [4:0]        PipeWriteBeats;
    logic [6:0]        PipeWriteBytes;
    logic              FpRdValid, FpRdReady, FpWrValid, FpWrReady, FpWValid;
    logic [31:0]       FpRdAddr, FpWrAddr, PipeWrData;
    logic [2:0]        FpRdSize, FpWrSize;
    logic [7:0]        FpRdLen, FpWrLen;
    logic              AxiRdValid, AxiRdReady, AxiRdSource;
    logic [31:0]       AxiRdAddr;
    logic [2:0]        AxiRdSize;
    logic [7:0]        AxiRdLen;
    logic              AxiRdOwner, AxiRdPhase, AxiRdSeen, AxiREvt;
    logic [4:0]        AxiRdBeat;
    logic              AxiRdDone, AxiRdError;
    logic              AxiWrValid, AxiWrReady, AxiWrSource, AxiPayloadValid;
    logic [31:0]       AxiWrAddr, AxiWrData;
    logic [2:0]        AxiWrSize;
    logic [7:0]        AxiWrLen;
    logic              AxiWrOwner, AxiWPhase, AxiBPhase, AxiAwEvt, AxiWEvt;
    logic              AxiWrDone, AxiWrError;
    logic [4:0]        AxiWrBeat;
    logic              AxiArValid, AxiRReady;
    logic [31:0]       AxiArAddr;
    logic [2:0]        AxiArSize;
    logic [1:0]        AxiArBurst;
    logic [7:0]        AxiArLen;

    localparam int WideShift = $clog2(WideDataBits/8);
    localparam int DataAddrBits = $clog2(DataBytes);
    logic WideEligible, WideActive, WideStart, WideFinish, WideError;
    logic [3:0] WideFailCode;
    logic [20:0] WideEvents;
    logic WideReadEvent, WideWriteEvent;
    logic [4:0] WideWriteBeats;
    logic [8:0] WideWriteBytes;
    // CPU/CSR/FIR and local SRAM keep their original 32-bit path.
    assign WideEligible = WideDataBits > 32 && !ActCfg[18] && ActCfg[4] && ActCfg[5] &&
        ActSrc[31:DataAddrBits] == (32-DataAddrBits)'(32'h60000000 >> DataAddrBits) &&
        ActDst[31:DataAddrBits] == (32-DataAddrBits)'(32'h60000000 >> DataAddrBits) &&
        ActSrc[WideShift-1:0] == 0 && ActDst[WideShift-1:0] == 0 && ActRemain[WideShift-1:0] == 0;
    assign WideActive = EngState == EWideMemory;
    assign WideStart = EngState == EPrep && WideEligible;
    generate if (WideDataBits > 32) begin : GWide
        DmaWideCopy #(.DataBits(WideDataBits)) UCopy (
            .Clk(ACLK), .ResetN(ARESETn), .Start(WideStart), .Active(WideActive),
            .Source(ActSrc), .Destination(ActDst), .Length(ActRemain),
            .Finish(WideFinish), .Error(WideError), .FailCode(WideFailCode),
            .Request(WideRequest), .Response(WideResponse), .Events(WideEvents),
            .ReadEvent(WideReadEvent), .WriteEvent(WideWriteEvent),
            .WriteBeats(WideWriteBeats), .WriteBytes(WideWriteBytes)
        );
    end else begin : GNarrow
        assign WideRequest='0;
        assign WideFinish=0; assign WideError=0; assign WideFailCode=0;
        assign WideEvents=0; assign WideReadEvent=0; assign WideWriteEvent=0;
        assign WideWriteBeats=0; assign WideWriteBytes=0;
    end endgenerate

    assign EngValid = EngState != EIdle;
    assign MemActive = EngState == EMemory;
    assign MemStart = EngState == EPrep && !ActCfg[18] && !WideEligible;
    assign PipeStart = EngState == EPrep && ActCfg[18];
    assign UartTxValid = 0;
    assign UartTxData = 0;
    assign UartRxReady = 0;

    // Descriptor validation completes before either payload path is started.
    assign DescriptorPayloadValid =
        ValidPayloadCfg(DescWords[3], DescWords[2], DescWords[0], DescWords[1], 1'b1) &&
        (DescWords[3][16] || DescWords[4] == 0) &&
        (DescWords[4] == 0 || ValidDescAddress(DescWords[4]));

    // One descriptor is the scheduling unit. The selected channel remains
    // stable through all its bursts; only completion accesses its status bank.
    always_ff @(posedge ACLK or negedge ARESETn) begin
        if (!ARESETn) begin
            EngState <= EIdle; EngChan <= 0; EngSelect <= 0; RrNext <= 0;
            ActSrc <= 0; ActDst <= 0; ActRemain <= 0; ActCfg <= 0;
            ActDescAddr <= 0; ActNext <= 0; ActDescMode <= 0;
            TaskError <= 0; FailCode <= 0;
            DescError <= 0; DescMagicValid <= 0; DescIndex <= 0;
            for (int Word = 0; Word < 5; Word++) DescWords[Word] <= 0;
        end else begin
            case (EngState)
                EIdle: if (GlobalEnable) begin
                    RrNext <= RrNext == 5 ? 3'd0 : RrNext + 3'd1;
                    if (Running[RrNext]) begin
                        EngChan <= RrNext;
                        EngSelect <= 6'b000001 << RrNext;
                        ActSrc <= ChSrc[RrNext]; ActDst <= ChDst[RrNext];
                        ActRemain <= ChLen[RrNext]; ActCfg <= ChCfg[RrNext];
                        ActDescAddr <= ChDesc[RrNext]; ActNext <= 0;
                        ActDescMode <= ChCfg[RrNext][6];
                        TaskError <= 0; FailCode <= 0;
                        EngState <= ECheck;
                    end
                end
                ECheck: begin
                    if (ActDescMode) begin
                        if (ValidLaunchCfg(ActCfg) && ValidDescAddress(ActDescAddr)) begin
                            DescIndex <= 0; DescError <= 0; DescMagicValid <= 0;
                            EngState <= EDescAr;
                        end else begin
                            TaskError <= 1; FailCode <= 1; EngState <= EFinish;
                        end
                    end else if (ValidPayloadCfg(ActCfg, ActRemain, ActSrc, ActDst, 1'b0)) begin
                        EngState <= EPrep;
                    end else begin
                        TaskError <= 1; FailCode <= 1; EngState <= EFinish;
                    end
                end
                EDescAr: if (MArValid && MArReady) EngState <= EDescR;
                EDescR: if (MRValid && MRReady) begin
                    if (DescError || MRResp != 0 || ((DescIndex == 5) != MRLast)) begin
                        DescError <= 1;
                        // Even malformed bursts keep their owner until actual RLAST.
                        if (MRLast) begin
                            TaskError <= 1; FailCode <= 3; EngState <= EFinish;
                        end else if (DescIndex != 7) DescIndex <= DescIndex + 1'b1;
                    end else begin
                        if (DescIndex < 5) DescWords[DescIndex] <= MRData;
                        else DescMagicValid <= MRData == 32'h444d_4131;
                        if (MRLast) EngState <= EDescValidate;
                        else DescIndex <= DescIndex + 1'b1;
                    end
                end
                EDescValidate: begin
                    if (!DescMagicValid || !DescriptorPayloadValid) begin
                        TaskError <= 1;
                        FailCode <= !DescMagicValid ? 4'd4 : 4'd1;
                        EngState <= EFinish;
                    end else begin
                        ActSrc <= DescWords[0]; ActDst <= DescWords[1];
                        ActRemain <= DescWords[2]; ActCfg <= DescWords[3];
                        ActNext <= DescWords[4];
                        EngState <= EPrep;
                    end
                end
                EPrep: EngState <= ActCfg[18] ? EFir : (WideEligible ? EWideMemory : EMemory);
                EWideMemory: if (WideFinish) begin
                    TaskError <= WideError; FailCode <= WideFailCode; EngState <= EFinish;
                end
                EMemory: if (MemFinish) begin
                    TaskError <= MemFailEvt; FailCode <= MemFailCode;
                    EngState <= EFinish;
                end
                EFir: if (PipeRetire) begin
                    TaskError <= PipeErrorEvt; FailCode <= PipeFailCode;
                    EngState <= EFinish;
                end
                EFinish: EngState <= EIdle;
                default: EngState <= EIdle;
            endcase
        end
    end

    DmaRegisters #(.DataBits(WideDataBits)) URegisters (
        .Clk(ACLK), .ResetN(ARESETn), .ReadAddr(SArAddr), .ReadData(CsrReadData),
        .WriteCommit(CsrWrCommit), .WriteAddr(CsrWrAddr), .WriteData(CsrWrData),
        .WriteAllowed(CsrWriteAllowed), .Source(ChSrc), .Destination(ChDst),
        .Length(ChLen), .Config(ChCfg), .Descriptor(ChDesc), .Running(Running),
        .GlobalEnable(GlobalEnable), .PerfClear(PipePerfClear), .Irq(Irq),
        .NextChannel(RrNext), .ActiveChannel(EngChan), .Active(EngValid),
        .FinishSelect(EngSelect), .Finish(EngState == EFinish),
        .FinishError(TaskError), .FinishCode(FailCode),
        .FinishNext(ActDescMode && ActCfg[16] ? ActNext : 32'd0),
        .FinishDoneIrq(ActCfg[7]), .FinishErrorIrq(ActCfg[8]),
        .TotalPayload(TotalPayload), .TotalReadBeats(TotalReadBeats),
        .TotalWriteBeats(TotalWriteBeats), .TotalWaitCycles(TotalWaitCycles),
        .PerfCount(PipePerfCount)
    );

    // The public AXI signals are observed for both memory copy and FIR jobs.
    // All counters accumulate since explicit clear; no event controls the DUT.
    always_comb begin
        PerfEvent = PipeMode ? PipeEvents : 21'd0;
        PerfEvent[1] = AxiRdPhase && !AxiRdSeen && !MRValid;
        PerfEvent[2] = AxiRdPhase && AxiRdSeen && !MRValid;
        PerfEvent[3] = MRValid && MRReady;
        PerfEvent[4] = MArValid && !MArReady;
        PerfEvent[5] = MAwValid && !MAwReady;
        PerfEvent[6] = MWValid && MWReady;
        PerfEvent[7] = AxiWPhase && MWValid && !MWReady;
        PerfEvent[8] = AxiBPhase && !MBValid;
        PerfEvent[14] = AxiRdPhase && MRValid && !MRReady;
        PerfEvent[15] = 0; // No block-level preemption remains.
        PerfEvent[16] = AxiWPhase && !MWValid;
        PerfEvent[17] = AxiRdPhase && (AxiRdSeen || MRValid);
        PerfEvent[18] = AxiWPhase;
        PerfEvent[19] = PerfEvent[17] || PerfEvent[18];
        PerfEvent[20] = PerfEvent[17] && PerfEvent[18];
        if (WideActive) PerfEvent = WideEvents;
    end
    DmaMonitor #(.Enable(EnablePerfCounters)) UMonitor (
        .Clk(ACLK), .ResetN(ARESETn), .Clear(PipePerfClear),
        .Active(MemActive || EngState == EFir || WideActive), .EventFlags(PerfEvent),
        .ReadEvent((MRValid && MRReady) || WideReadEvent), .WriteEvent(PipeWriteEvt || MemWriteEvt || WideWriteEvent),
        .WriteBeats(WideActive ? WideWriteBeats : (PipeMode ? PipeWriteBeats : MemWriteBeats)),
        .PayloadEvent(PipeWriteEvt || MemWriteEvt || WideWriteEvent),
        .PayloadBytes(WideActive ? WideWriteBytes : (PipeMode ? 9'(PipeWriteBytes) : 9'(MemWriteBytes))),
        .Count(PipePerfCount), .TotalPayload(TotalPayload), .TotalReadBeats(TotalReadBeats),
        .TotalWriteBeats(TotalWriteBeats), .TotalWaitCycles(TotalWaitCycles)
    );

    /* verilator lint_off PINCONNECTEMPTY */
    assign AxiRdValid = PipeMode ? FpRdValid :
                              (MemActive && MemRdValid);
    assign AxiRdSource = PipeMode;
    assign AxiRdAddr = PipeMode ? FpRdAddr : MemRdAddr;
    assign AxiRdSize = PipeMode ? FpRdSize : MemRdSize;
    assign AxiRdLen = PipeMode ? FpRdLen : MemRdLen;
    assign FpRdReady = PipeMode && AxiRdReady;

    assign AxiWrValid = PipeMode ? FpWrValid :
                              (MemActive && MemWrValid);
    assign AxiWrSource = PipeMode;
    assign AxiWrAddr = PipeMode ? FpWrAddr : MemWrAddr;
    assign AxiWrSize = PipeMode ? FpWrSize : MemWrSize;
    assign AxiWrLen = PipeMode ? FpWrLen : MemWrLen;
    assign AxiPayloadValid = AxiWrOwner ? FpWValid : MemoryPayloadValid;
    assign AxiWrData = AxiWrOwner ? PipeWrData : MemWrData;
    assign FpWrReady = PipeMode && AxiWrReady;

    DmaAxiMaster UAxiRw (
        .Clk(ACLK), .ResetN(ARESETn),
        .RdCmdValid(AxiRdValid), .RdCmdReady(AxiRdReady),
        .RdCmdOwner(AxiRdSource), .RdCmdAddr(AxiRdAddr),
        .RdCmdSize(AxiRdSize), .RdCmdLen(AxiRdLen),
        .RdOwner(AxiRdOwner), .RdPhase(AxiRdPhase), .RdSeen(AxiRdSeen),
        .RdBeatEvt(AxiREvt), .RdBeat(AxiRdBeat),
        .RdDone(AxiRdDone), .RdError(AxiRdError),
        .WrCmdValid(AxiWrValid), .WrCmdReady(AxiWrReady),
        .WrCmdOwner(AxiWrSource), .WrCmdAddr(AxiWrAddr),
        .WrCmdSize(AxiWrSize), .WrCmdLen(AxiWrLen),
        .WrDataValid(AxiPayloadValid), .WrDataLocal(AxiWrData),
        .WrOwner(AxiWrOwner), .WrDataPhase(AxiWPhase),
        .WrRespPhase(AxiBPhase), .WrAwEvt(AxiAwEvt),
        .WrBeatEvt(AxiWEvt), .WrBeat(AxiWrBeat),
        .WrDone(AxiWrDone), .WrError(AxiWrError),
        .MAwValid(MAwValid), .MAwReady(MAwReady), .MAwAddr(MAwAddr),
        .MAwSize(MAwSize), .MAwBurst(MAwBurst), .MAwLen(MAwLen),
        .MWValid(MWValid), .MWReady(MWReady), .MWData(MWData),
        .MWLast(MWLast), .MBValid(MBValid), .MBReady(MBReady),
        .MBResp(MBResp), .MArValid(AxiArValid), .MArReady(MArReady),
        .MArAddr(AxiArAddr), .MArSize(AxiArSize), .MArBurst(AxiArBurst),
        .MArLen(AxiArLen), .MRValid(MRValid), .MRReady(AxiRReady),
        .MRResp(MRResp), .MRLast(MRLast)
    );

    DmaMemoryPipeline UMemPipe (
        .ACLK(ACLK), .ARESETn(ARESETn), .Start(MemStart), .Active(MemActive),
        .StartChan(EngChan), .StartSrc(ActSrc), .StartDst(ActDst), .StartLen(ActRemain),
        .StartSrcInc(ActCfg[4]), .StartDstInc(ActCfg[5]),
        .Chan(), .SrcCursor(), .DstCursor(),
        .SrcRemaining(), .DstRemaining(),
        .Finish(MemFinish), .ServiceEvt(),
        .ReadEvt(MemReadEvt), .WriteEvt(MemWriteEvt), .WriteBeats(MemWriteBeats),
        .WriteBytes(MemWriteBytes), .FailEvt(MemFailEvt), .FailCode(MemFailCode),
        .RdCmdValid(MemRdValid),
        .RdCmdAddr(MemRdAddr), .RdCmdSize(MemRdSize),
        .RdCmdLen(MemRdLen),
        .RdBeatEvt(AxiREvt && !AxiRdOwner), .RdBeat(AxiRdBeat[3:0]),
        .RdDataLocal(MRData), .RdDone(AxiRdDone && !AxiRdOwner),
        .RdError(AxiRdError && !AxiRdOwner),
        .WrCmdValid(MemWrValid),
        .WrCmdAddr(MemWrAddr), .WrCmdSize(MemWrSize),
        .WrCmdLen(MemWrLen), .WrDataValid(MemoryPayloadValid),
        .WrDataLocal(MemWrData), .WrAwEvt(AxiAwEvt && !AxiWrSource),
        .WrBeatEvt(AxiWEvt && !AxiWrOwner), .WrBeat(AxiWrBeat),
        .WrDone(AxiWrDone && !AxiWrOwner), .WrError(AxiWrError && !AxiWrOwner)
    );

    DmaCsrBus UCsrBus (
        .ACLK(ACLK), .ARESETn(ARESETn),
        .SAwValid(SAwValid), .SAwReady(SAwReady), .SAwAddr(SAwAddr),
        .SAwSize(SAwSize), .SAwBurst(SAwBurst), .SAwLen(SAwLen),
        .SWValid(SWValid), .SWReady(SWReady), .SWData(SWData), .SWLast(SWLast),
        .SBValid(SBValid), .SBReady(SBReady), .SBResp(SBResp),
        .SArValid(SArValid), .SArReady(SArReady), .SArAddr(SArAddr),
        .SArSize(SArSize), .SArBurst(SArBurst), .SArLen(SArLen),
        .SRValid(SRValid), .SRReady(SRReady), .ReadData(CsrReadData),
        .SRData(SRData), .SRResp(SRResp), .SRLast(SRLast),
        .WriteAllowed(CsrWriteAllowed), .WriteCommit(CsrWrCommit), .WriteAddr(CsrWrAddr), .WriteDataLocal(CsrWrData)
    );

    DmaFirPipeline UFpPipe (
        .Clk(ACLK), .ResetN(ARESETn), .Start(PipeStart), .StartChan(EngChan),
        .StartSrc(ActSrc), .StartDst(ActDst), .StartLen(ActRemain),
        .StartClear(ActCfg[9]),
        .Busy(PipeMode), .Chan(),
        .RdCmdValid(FpRdValid), .RdCmdReady(FpRdReady),
        .RdCmdAddr(FpRdAddr), .RdCmdSize(FpRdSize),
        .RdCmdLen(FpRdLen),
        .RdPhase(AxiRdPhase && AxiRdOwner), .RdSeen(AxiRdSeen),
        .RdBusValid(MRValid), .RdBeatEvt(AxiREvt && AxiRdOwner),
        .RdBeat(AxiRdBeat), .RdDataLocal(MRData),
        .RdDone(AxiRdDone && AxiRdOwner), .RdError(AxiRdError && AxiRdOwner),
        .WrCmdValid(FpWrValid), .WrCmdReady(FpWrReady),
        .WrCmdAddr(FpWrAddr), .WrCmdSize(FpWrSize),
        .WrCmdLen(FpWrLen), .WrDataValid(FpWValid),
        .WrDataLocal(PipeWrData), .WrDataPhase(AxiWPhase && AxiWrOwner),
        .WrRespPhase(AxiBPhase && AxiWrOwner), .WrBusReady(MWReady),
        .WrRespValid(MBValid), .WrBeatEvt(AxiWEvt && AxiWrOwner),
        .WrBeat(AxiWrBeat), .WrDone(AxiWrDone && AxiWrOwner),
        .WrError(AxiWrError && AxiWrOwner),
        .FirInValid(FirInValid), .FirInReady(FirInReady),
        .FirInData(FirInData), .FirInLast(FirInLast),
        .FirOutValid(FirOutValid), .FirOutReady(FirOutReady),
        .FirOutData(FirOutData), .FirOutEpoch(FirOutEpoch),
        .FirClearValid(FirClearValid), .FirClearReady(FirClearReady),
        .ServiceEvt(), .ReadEvt(PipeReadEvt), .WriteEvt(PipeWriteEvt),
        .WriteBeats(PipeWriteBeats), .WriteBytes(PipeWriteBytes),
        .EpochEvt(), .EpochValue(), .ClearEvt(),
        .Retire(PipeRetire), .RetireError(PipeErrorEvt),
        .RetireDone(), .FailCode(PipeFailCode),
        .DstRemaining(),
        .PerfEvent(PipeEvents)
    );

    /* verilator lint_on PINCONNECTEMPTY */

    assign MArValid = EngState == EDescAr || AxiArValid;
    assign MArAddr = EngState == EDescAr ? ActDescAddr : AxiArAddr;
    assign MArSize = EngState == EDescAr ? 3'd2 : AxiArSize;
    assign MArBurst = EngState == EDescAr ? 2'b01 : AxiArBurst;
    assign MArLen = EngState == EDescAr ? 8'd5 : AxiArLen;
    assign MRReady = EngState == EDescR || AxiRReady;
endmodule

`default_nettype wire
