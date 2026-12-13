// FIR AXI slave endpoint: register control and sample-stream adaptation.
//
// This wrapper deliberately contains no FIR arithmetic.  It translates the
// project AXI subset into the ready/valid control and sample interfaces of
// the scalar-wrapped FFA datapath, and keeps AXI payloads registered whenever
// they are stalled.
module FirEndpoint #(
    parameter bit EnablePerfCounters = 1'b1
) (
    input logic         Clk,
    input logic         ResetN,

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

    output logic        Irq,

    // DMA末组触发未满三点的预览输出，不清历史，不推进补零历史。
    input logic         DmaInValid,
    output logic        DmaInReady,
    input logic  [15:0] DmaInData,
    input logic         DmaInLast,
    output logic        DmaOutValid,
    input logic         DmaOutReady,
    output logic [15:0] DmaOutData,
    output logic [31:0] DmaOutEpoch,
    input logic         DmaClearValid,
    output logic        DmaClearReady
);
    localparam logic [1:0] RespOkay   = 2'b00;
    localparam logic [1:0] RespSlverr = 2'b10;

    localparam logic [3:0] KindNone  = 4'd0;
    localparam logic [3:0] KindCtrl  = 4'd1;
    localparam logic [3:0] KindTaps = 4'd8;
    localparam logic [3:0] KindShift = 4'd2;
    localparam logic [3:0] KindCoeff = 4'd3;
    localparam logic [3:0] KindIrqst = 4'd4;
    localparam logic [3:0] KindIrqen = 4'd5;
    localparam logic [3:0] KindInput = 4'd6;

    localparam logic [1:0] WrIdle = 2'd0;
    localparam logic [1:0] WrData = 2'd1;
    localparam logic [1:0] WrResp = 2'd2;
    localparam logic [1:0] RdIdle = 2'd0;
    localparam logic [1:0] RdStatic = 2'd1;
    localparam logic [1:0] RdOutput = 2'd2;

    localparam logic [1:0] OutOwnerNone = 2'd0;
    localparam logic [1:0] OutOwnerAxi  = 2'd1;
    localparam logic [1:0] OutOwnerDma  = 2'd2;

    logic        [1:0]  WrState;
    logic        [1:0]  RdState;
    logic        [7:0]  WrLen;
    logic        [7:0]  WrIndex;
    logic               WrReqValid;
    logic        [3:0]  WrKindReg;
    logic        [5:0]  WrCoeffReg;

    logic        [7:0]  RdLen;
    logic        [7:0]  RdIndex;
    logic        [31:0] RdStaticData;
    logic        [1:0]  RdStaticResp;

    logic        [2:0]  IrqStatus;
    logic        [2:0]  IrqEnable;
    logic               FirValidD;
    logic               FirErrorD;
    logic        [31:0] LastOutputEpoch;

    logic               FirSValid;
    logic               FirSReady;
    logic signed [15:0] FirSData;
    logic               FirMValid;
    logic               FirMReady;
    logic signed [15:0] FirMData;
    logic        [31:0] FirMEpoch;
    logic               FirCoeffValid;
    logic               FirCoeffReady;
    logic        [5:0]  FirCoeffIndex;
    logic signed [15:0] FirCoeffData;
    logic               FirCommitValid;
    logic               FirValidReg;
    logic               FirCommitReady;
    logic               FirCommitDone;
    logic FirTapsValid, FirTapsReady;
    logic [6:0] FirActiveTaps, TapsShadow;
    logic               FirShiftValid;
    logic               FirShiftReady;
    logic               FirClearValid;
    logic               FirClearReady;
    logic               AxiClearRequest;
    logic               AxiClearReady;
    logic               FirBusy;
    logic               FirActiveBank;
    logic        [31:0] FirCoeffEpoch;
    logic               FirCommitPending;
    logic               FirConfigError;
    logic               FirClearStatus;
    logic        [31:0] FirAcceptedCount;
    logic        [31:0] FirProducedCount;
    logic        [31:0] FirActiveCycles;
    logic        [31:0] FirStallCycles;
    logic        [31:0] FirSaturationCount;

    logic        [31:0] AwEndAddr;
    logic        [31:0] ArEndAddr;
    logic               AwShapeValid;
    logic               ArShapeValid;
    logic               AwDecodeValid;
    logic               ArDecodeValid;
    logic        [3:0]  AwKind;
    logic        [5:0]  AwCoeffIndex;
    logic        [31:0] ArReadData;

    logic               WrBeatFire;
    logic               WrEarlyLast;
    logic               WrExpectedLast;
    logic               WrMissingLast;
    logic               WrDataError;
    logic               RdBeatFire;
    logic        [1:0]  OutputOwner;
    logic               WrEffectOk;
    logic               WrCtrlFormed;
    logic               WrShiftFormed;

    assign WrExpectedLast = WrIndex == WrLen;
    assign WrEarlyLast = SWLast && !WrExpectedLast;
    assign WrMissingLast = WrExpectedLast && !SWLast;

    assign FirCommitValid = FirValidReg;

    assign AwEndAddr = (SAwBurst == 2'b00)
                       ? SAwAddr : SAwAddr + {22'd0, SAwLen, 2'b00};
    assign ArEndAddr = (SArBurst == 2'b00)
                       ? SArAddr : SArAddr + {22'd0, SArLen, 2'b00};

    // All endpoint accesses are 32-bit naturally aligned.  The endpoint
    // checks the complete address as well as the local offset, so a direct
    // connection cannot accidentally create an alias outside 0x4002_xxxx.
    always_comb begin
        AwShapeValid = (SAwSize == 3'd2) && (SAwBurst == 2'b00 || SAwBurst == 2'b01)
                       && (SAwAddr[1:0] == 2'b00)
                       && (SAwAddr[31:16] == 16'h4002)
                       && (AwEndAddr[31:12] == SAwAddr[31:12])
                       && (AwEndAddr >= SAwAddr)
                       && !((SAwAddr[15:0] >= 16'h0400)
                            && (SAwAddr[15:0] <= 16'h07fc)
                            && (AwEndAddr[15:0] > 16'h07fc));
        ArShapeValid = (SArSize == 3'd2) && (SArBurst == 2'b00 || SArBurst == 2'b01)
                       && (SArAddr[1:0] == 2'b00)
                       && (SArAddr[31:16] == 16'h4002)
                       && (ArEndAddr[31:12] == SArAddr[31:12])
                       && (ArEndAddr >= SArAddr)
                       && !((SArAddr[15:0] >= 16'h0800)
                            && (SArAddr[15:0] <= 16'h0bfc)
                            && (ArEndAddr[15:0] > 16'h0bfc));

        AwDecodeValid = 1'b0;
        AwKind = KindNone;
        AwCoeffIndex = 6'd0;
        if (SAwAddr[15:0] == 16'h0004)
            AwKind = KindCtrl;
        else if (SAwAddr[15:0] == 16'h0038)
            AwKind = KindTaps;
        else if (SAwAddr[15:0] == 16'h000c)
            AwKind = KindShift;
        else if (SAwAddr[15:0] == 16'h0028)
            AwKind = KindIrqst;
        else if (SAwAddr[15:0] == 16'h002c)
            AwKind = KindIrqen;
        if (SAwAddr[15:0] >= 16'h0100 && SAwAddr[15:0] <= 16'h01a0
            && SAwAddr[1:0] == 2'b00) begin
            AwKind = KindCoeff;
            AwCoeffIndex = 6'(SAwAddr[8:2] - 7'd64);
        end else if (SAwAddr[15:0] >= 16'h0400 && SAwAddr[15:0] <= 16'h07fc
                     && SAwAddr[1:0] == 2'b00) begin
            AwKind = KindInput;
        end
        if (AwKind != KindNone)
            AwDecodeValid = 1'b1;

        ArDecodeValid = 1'b0;
        if (SArAddr[15:0] == 16'h0000 || SArAddr[15:0] == 16'h0008
            || SArAddr[15:0] == 16'h000c || SArAddr[15:0] == 16'h0010
            || SArAddr[15:0] == 16'h0014 || SArAddr[15:0] == 16'h0018
            || SArAddr[15:0] == 16'h001c || SArAddr[15:0] == 16'h0020
            || SArAddr[15:0] == 16'h0024 || SArAddr[15:0] == 16'h0028
            || SArAddr[15:0] == 16'h002c || SArAddr[15:0] == 16'h0030
            || SArAddr[15:0] == 16'h0038 || SArAddr[15:0] == 16'h003c
            || SArAddr[15:0] == 16'h0040 || SArAddr[15:0] == 16'h0034 || SArAddr[15:0] == 16'h0c00) begin
            ArDecodeValid = 1'b1;
        end else if (SArAddr[15:0] >= 16'h0800 && SArAddr[15:0] <= 16'h0bfc
                     && SArAddr[1:0] == 2'b00) begin
            ArDecodeValid = 1'b1;
        end

        ArReadData = 32'd0;
        case (SArAddr[15:0])
            16'h0000: ArReadData = 32'h4649_5231;
            16'h0008: ArReadData = {26'd0, FirMValid, FirSReady,
                                      FirConfigError, FirCommitPending,
                                      FirActiveBank, FirBusy};
            16'h000c: ArReadData = {27'd0, OutputShiftShadow};
            16'h0010: ArReadData = FirCoeffEpoch;
            16'h0014: ArReadData = FirAcceptedCount;
            16'h0018: ArReadData = FirProducedCount;
            16'h001c: ArReadData = FirActiveCycles;
            16'h0020: ArReadData = FirStallCycles;
            16'h0024: ArReadData = FirSaturationCount;
            16'h0028: ArReadData = {29'd0, IrqStatus};
            16'h002c: ArReadData = {29'd0, IrqEnable};
            16'h0030: ArReadData = 32'd3;
            16'h0034: ArReadData = 32'd12;
            16'h0038: ArReadData = {25'd0,TapsShadow};
            16'h003c: ArReadData = 32'd82;
            16'h0040: ArReadData = {25'd0,FirActiveTaps};
            16'h0c00: ArReadData = LastOutputEpoch;
            default:  ArReadData = 32'd0;
        endcase
    end

    // The actual shift register is internal to the FIR datapath.  Its value is
    // reset to 15 and can only be changed through the idle-only write below.
    // Keeping a wrapper copy makes OUTPUT_SHIFT reads deterministic without
    // adding a new core interface.
    logic        [4:0]  OutputShiftShadow;

    always_comb begin
        SAwReady = (WrState == WrIdle);
        SArReady = (RdState == RdIdle);


        WrCtrlFormed = WrReqValid && !WrEarlyLast && !WrMissingLast
                           && (SWData[31:3] == 29'd0)
                           && ((SWData[2:0] == 3'd0) || $onehot(SWData[2:0]));
        WrShiftFormed = WrReqValid && !WrEarlyLast && !WrMissingLast
                            && (WrKindReg == KindShift)
                            && (SWData[31:5] == 27'd0);

        SWReady = 1'b0;
        if (WrState == WrData) begin
            if (!WrReqValid)
                SWReady = 1'b1;
            else if (WrKindReg == KindInput) begin
                // An early WLAST is consumed only to recover the AXI
                // transaction; it must not inject a partial FIR sample.
                // DMA owns the stream whenever it presents either a sample
                // or an explicit clear request.  Keep the AXI W channel
                // backpressured rather than accepting a beat with no FIR
                // side effect.
                SWReady = (DmaInValid || DmaClearValid) ? 1'b0
                           : (WrEarlyLast ? 1'b1 : FirSReady);
            end else if (WrKindReg == KindCoeff)
                SWReady = FirCoeffReady;
            else if (WrKindReg == KindCtrl && SWValid
                     && (SWData[2:0] == 3'b010)
                     && (DmaInValid || DmaClearValid))
                SWReady = 1'b0;
            else
                SWReady = 1'b1;
        end
        WrBeatFire = SWValid && SWReady;

        // Fixed arbitration for the shared input/control sideband:
        // DMA clear > DMA sample > AXI input/clear.  A clear is explicit;
        // DmaInLast只组织输出，不改变输入/清历史的优先级。
        DmaInReady = FirSReady && !DmaClearValid;
        // DMA clear has priority over a simultaneous DMA sample.  The
        // sample remains held by dma_in_ready=0 until the clear handshakes.
        DmaClearReady = FirClearReady;
        AxiClearReady = FirClearReady
                              && !DmaInValid && !DmaClearValid;
        AxiClearRequest = (WrState == WrData) && SWValid
                               && WrCtrlFormed
                               && (WrKindReg == KindCtrl)
                               && (SWData[2:0] == 3'b010)
                               && !DmaInValid && !DmaClearValid;

        FirSValid = !DmaClearValid
                   && (DmaInValid
                       || ((WrState == WrData) && WrReqValid
                           && (WrKindReg == KindInput) && SWValid
                           && !WrEarlyLast && !WrMissingLast
                           && !DmaInValid));
        FirSData = DmaInValid ? $signed(DmaInData) : $signed(SWData[15:0]);

        FirCoeffValid = (WrState == WrData) && WrReqValid
                       && (WrKindReg == KindCoeff) && SWValid
                       && !WrEarlyLast && !WrMissingLast;
        FirCoeffIndex = WrCoeffReg;
        FirCoeffData = $signed(SWData[15:0]);

        WrEffectOk = WrReqValid && !WrEarlyLast
                         && !(WrKindReg == KindCtrl && !WrCtrlFormed)
                         && !(WrKindReg == KindCtrl && $onehot(SWData[2:0]) == 1'b1
                              && ((SWData[0] && !FirCommitReady)
                                  || (SWData[1] && !AxiClearReady)))
                         && !(WrKindReg == KindShift &&
                              (!WrShiftFormed || !FirShiftReady))
                         && !(WrKindReg == KindTaps &&
                              (SWData == 0 || SWData > 82 || !FirTapsReady));
        WrDataError = !WrEffectOk || WrMissingLast;

        FirTapsValid = WrState == WrData && WrReqValid && SWValid &&
                       !WrEarlyLast && !WrMissingLast && WrKindReg == KindTaps &&
                       SWData > 0 && SWData <= 82 && FirTapsReady;
        FirShiftValid = 1'b0;
        FirClearValid = 1'b0;
        FirClearStatus = 1'b0;
        if (DmaClearValid)
            FirClearValid = 1'b1;
        else if (AxiClearRequest)
            FirClearValid = 1'b1;
        if (WrState == WrData && SWValid && WrCtrlFormed
            && WrKindReg == KindCtrl
            && (SWData[2:0] == 3'b100))
            FirClearStatus = 1'b1;
        if (WrState == WrData && SWValid && WrShiftFormed
            && WrKindReg == KindShift
            && (SWData[31:5] == 27'd0))
            FirShiftValid = 1'b1;

        FirMReady = 1'b0;
        if (OutputOwner == OutOwnerDma)
            FirMReady = DmaOutReady;
        else if (OutputOwner == OutOwnerAxi)
            FirMReady = (RdState == RdOutput) && SRReady;

        DmaOutValid = (OutputOwner == OutOwnerDma) && FirMValid;
        DmaOutData  = $unsigned(FirMData);
        DmaOutEpoch = FirMEpoch;
        SRValid = 1'b0;
        SRData = RdStaticData;
        SRResp = RdStaticResp;
        SRLast = 1'b0;
        if (RdState == RdStatic) begin
            SRValid = 1'b1;
            SRLast = (RdIndex == RdLen);
        end else if (RdState == RdOutput) begin
            SRValid = (OutputOwner == OutOwnerAxi) && FirMValid;
            SRData = {16'd0, FirMData};
            SRResp = RespOkay;
            SRLast = (RdIndex == RdLen);
        end
        RdBeatFire = SRValid && SRReady;

        Irq = |(IrqStatus & IrqEnable);
    end

    FirScalar #(.EnablePerfCounters(EnablePerfCounters)) UFir (
        .Clk                 (Clk),
        .ResetN               (ResetN),
        .SValid             (FirSValid),
        .SReady             (FirSReady),
        .SData              (FirSData),
        .SLast              (DmaInValid ? DmaInLast : (WrExpectedLast && SWLast)),
        .MValid             (FirMValid),
        .MReady             (FirMReady),
        .MData              (FirMData),
        .MEpoch             (FirMEpoch),
        .TapsValid          (FirTapsValid),
        .TapsReady          (FirTapsReady),
        .TapsData           (SWData[6:0]),
        .ActiveTaps         (FirActiveTaps),
        .CoeffValid         (FirCoeffValid),
        .CoeffReady         (FirCoeffReady),
        .CoeffIndex         (FirCoeffIndex),
        .CoeffData          (FirCoeffData),
        .CommitValid        (FirCommitValid),
        .CommitReady        (FirCommitReady),
        .CommitDone         (FirCommitDone),
        .ShiftValid         (FirShiftValid),
        .ShiftReady         (FirShiftReady),
        .ShiftData          (SWData[4:0]),
        .StateClearValid   (FirClearValid),
        .StateClearReady   (FirClearReady),
        .Busy                (FirBusy),
        .ActiveBank         (FirActiveBank),
        .CoeffEpoch         (FirCoeffEpoch),
        .CommitPending      (FirCommitPending),
        .ConfigError        (FirConfigError),
        .ClearStatus        (FirClearStatus),
        .AcceptedCount      (FirAcceptedCount),
        .ProducedCount      (FirProducedCount),
        .ActiveCycles       (FirActiveCycles),
        .OutputStallCycles (FirStallCycles),
        .SaturationCount    (FirSaturationCount)
    );

    always_ff @(posedge Clk or negedge ResetN) begin
        if (!ResetN) begin
            WrState <= WrIdle;
            RdState <= RdIdle;
            WrLen <= 8'd0;
            WrIndex <= 8'd0;
            WrReqValid <= 1'b0;
            WrKindReg <= KindNone;
            WrCoeffReg <= 6'd0;
            FirValidReg <= 1'b0;
            SBValid <= 1'b0;
            SBResp <= RespOkay;
            RdLen <= 8'd0;
            RdIndex <= 8'd0;
            RdStaticData <= 32'd0;
            RdStaticResp <= RespOkay;
            OutputShiftShadow <= 5'd15;
            TapsShadow <= 81;
            IrqStatus <= 3'd0;
            IrqEnable <= 3'd0;
            FirValidD <= 1'b0;
            FirErrorD <= 1'b0;
            LastOutputEpoch <= 32'd0;
            OutputOwner <= OutOwnerNone;
        end else begin
            if (FirTapsValid) TapsShadow <= SWData[6:0];
            FirValidD <= FirMValid;
            FirErrorD <= FirConfigError;

            // Keep DMA ownership across consecutive output handshakes. A
            // pending valid sample retains its owner through backpressure;
            // release DMA only when the FIR output FIFO becomes empty.
            if (OutputOwner == OutOwnerNone) begin
                if (FirMValid && DmaOutReady)
                    OutputOwner <= OutOwnerDma;
                else if (FirMValid && RdState == RdOutput)
                    OutputOwner <= OutOwnerAxi;
            end else if (OutputOwner == OutOwnerDma) begin
                if (!FirMValid)
                    OutputOwner <= OutOwnerNone;
            end else if (OutputOwner == OutOwnerAxi) begin
                if (FirMValid && RdState == RdOutput && SRReady)
                    OutputOwner <= OutOwnerNone;
            end

            FirValidReg <= 1'b0;

            if (WrState == WrIdle && SAwValid && SAwReady) begin
                WrLen <= SAwLen;
                WrIndex <= 8'd0;
                WrReqValid <= AwShapeValid && AwDecodeValid
                              && ((SAwAddr[15:0] < 16'h0400)
                                  ? (SAwLen == 8'd0)
                                  : 1'b1);
                WrState <= WrData;
                // Decode values are recomputed from the address while AW is
                // presented; capture them explicitly for W-channel stability.
                WrKindReg <= AwKind;
                WrCoeffReg <= AwCoeffIndex;
            end

            if (WrState == WrData && WrBeatFire) begin
                if (WrReqValid && WrKindReg == KindIrqst && !WrDataError)
                    IrqStatus <= IrqStatus & ~SWData[2:0];
                if (WrReqValid && WrKindReg == KindIrqen && !WrDataError)
                    IrqEnable <= SWData[2:0];
                if (WrReqValid && WrKindReg == KindShift && !WrDataError)
                    OutputShiftShadow <= SWData[4:0];

                // Keep accepting a legal data-window burst until its final
                // beat.  Invalid requests are drained identically so that an
                // early WLAST or the expected length recovers the channel.
                if (WrExpectedLast || WrEarlyLast) begin
                    SBValid <= 1'b1;
                    SBResp <= WrDataError ? RespSlverr : RespOkay;
                    WrState <= WrResp;
                end else begin
                    WrIndex <= WrIndex + 8'd1;
                end
            end

            if (WrState == WrData && WrBeatFire && WrCtrlFormed
                && WrKindReg == KindCtrl && SWData[2:0] == 3'b001
                && FirCommitReady)
                FirValidReg <= 1'b1;

            if (WrState == WrResp && SBValid && SBReady) begin
                SBValid <= 1'b0;
                WrState <= WrIdle;
            end

            if (RdState == RdIdle && SArValid && SArReady) begin
                RdLen <= SArLen;
                RdIndex <= 8'd0;
                if (ArShapeValid && ArDecodeValid
                    && SArAddr[15:0] >= 16'h0800
                    && SArAddr[15:0] <= 16'h0bfc) begin
                    RdState <= RdOutput;
                end else begin
                    RdState <= RdStatic;
                    RdStaticData <= ArReadData;
                    RdStaticResp <= (ArShapeValid && ArDecodeValid
                                       && SArLen == 8'd0) ? RespOkay : RespSlverr;
                end
            end

            if (RdState == RdStatic && RdBeatFire) begin
                if (RdIndex == RdLen) begin
                    RdState <= RdIdle;
                end else begin
                    RdIndex <= RdIndex + 8'd1;
                end
            end
            if (RdState == RdOutput && RdBeatFire) begin
                LastOutputEpoch <= FirMEpoch;
                if (RdIndex == RdLen)
                    RdState <= RdIdle;
                else
                    RdIndex <= RdIndex + 8'd1;
            end

            // A newly observed event wins over a simultaneous W1C, avoiding a
            // lost interrupt at the exact empty-to-nonempty boundary.
            if (FirCommitDone)
                IrqStatus[0] <= 1'b1;
            if (FirConfigError && !FirErrorD)
                IrqStatus[1] <= 1'b1;
            if (FirMValid && !FirValidD)
                IrqStatus[2] <= 1'b1;
        end
    end
endmodule
