/* verilator lint_off PINCONNECTEMPTY */
`timescale 1ns/1ps
`default_nettype none

module TbDdrFir #(
    parameter bit SplitClock = 1'b0,
    parameter string DdrImage = "workspace/performance/firmware/firmware-board-ddr.hex",
    parameter bit EnablePerfCounters = 1'b1
);
    localparam logic [31:0] DdrBase = 32'h6000_0000;
    localparam logic [31:0] SrcAddr = 32'h6000_1000;
    localparam logic [31:0] DstAddr = 32'h6004_0000;
    localparam int DdrWords = 98304;
    localparam logic [31:0] PassMagic = 32'h534d_4f4b;
    localparam logic [31:0] FailPrefix = 32'h534d_4600;
    localparam string DefaultTxnFile = "tools/verify/transactions/square_avg9_smoke.txn";

    logic                 ACLK = 1'b0;
    logic                 ARESETn = 1'b0;
    logic                 UartTxPin;
    logic                 UartRxPin = 1'b1;
    logic          [31:0] MailboxValue;
    logic                 Lockup, BusError;
    logic          [31:0] CpuLastAwAddr, CpuLastArAddr;
    logic                 MemoryAwValid, MemoryAwReady;
    logic          [31:0] MemoryAwAddr;
    logic          [2:0]  MemoryAwSize;
    logic          [1:0]  MemoryAwBurst;
    logic          [7:0]  MemoryAwLen;
    logic                 MemoryWValid, MemoryWReady;
    logic          [31:0] MemoryWData;
    logic                 MemoryWLast;
    logic                 MemoryBValid, MemoryBReady;
    logic          [1:0]  MemoryBResp;
    logic                 MemoryArValid, MemoryArReady;
    logic          [31:0] MemoryArAddr;
    logic          [2:0]  MemoryArSize;
    logic          [1:0]  MemoryArBurst;
    logic          [7:0]  MemoryArLen;
    logic                 MemoryRValid, MemoryRReady;
    logic          [31:0] MemoryRData;
    logic          [1:0]  MemoryRResp;
    logic                 MemoryRLast;

    logic          [31:0] DdrMem [0:DdrWords-1];
    logic                 WrActive, RdActive;
    logic          [31:0] WrAddrQ, RdAddrQ;
    logic          [2:0]  WrSizeQ, RdSizeQ;
    logic          [1:0]  WrBurstQ, RdBurstQ;
    logic          [7:0]  WrLenQ, RdLenQ;
    logic          [8:0]  WrCount, RdCount;
    logic          [1:0]  RdWait;
    logic                 RdStallQ;
    logic          [31:0] RdstallData;
    logic                 RdstallLast;
    logic                 IdealprevHandshake;
    integer               CycleCount;
    integer               FirstRdCycle;
    integer               LastWrCycle;
    logic                 SawPayloadRead;
    logic                 SawPayloadWrite;
    logic                 WrIsPayload;
    integer               RdBurstCount;
    integer               WrBurstCount;
    integer               IdealBacktoback;
    integer               IdealContinuations;
    integer               IdealReadyLow;
    logic                 DdrIdeal;
    string DdrModeName;
    logic                 PerfActive;
    logic                 PerfDone;
    integer               PerfStartCycle;
    integer               PerfEndCycle;
    integer               PerfWindowCycles;
    integer               PerfRBeats;
    integer               PerfWBeats;
    integer               PerfAr;
    integer               PerfAw;
    integer               PerfFirIn;
    integer               PerfFirOut;
    integer               PerfRStall;
    integer               PerfWStall;
    integer               PerfFinStarve;
    integer               PerfFinBp;
    integer               PerfFinClear;
    integer               PerfFinCore;
    integer               PerfFinOther;
    integer               CauseDdr;
    integer               CauseInbank;
    integer               CauseOutbank;
    integer               CauseOther;
    integer               PerfFoutStarve;
    integer               PerfFoutBp;
    integer               HoldNone;
    integer               HoldAxi;
    integer               HoldDma;
    integer               PerfRfwOverlap;
    integer               PerfRdGap;
    integer               PerfRfOverlap;
    integer               PerfFwOverlap;
    integer               PerfOutwOverlap;
    integer               PayloadReadBytes;
    integer               PayloadWriteBytes;
    integer               PayloadReadBeats;
    integer               PayloadWriteBeats;
    integer               PayloadReadAr;
    integer               PayloadWriteAw;
    logic                 RdIsPayload;
    integer               Uartobsstartcycle;
    integer               Uartobsendcycle;
    integer               Uartobsstartbytes;
    logic                 Uartobsseen;
    logic                 UartTxPrev;
    logic                 InBp;
    logic                 BpClear;
    logic                 BpCore;
    logic                 BpOther;
    logic                 StarveEvt;
    logic                 CauseDdrEvt;
    logic                 CauseInbankEvt;
    logic                 CauseOutbankEvt;
    logic                 CauseOtherEvt;
    integer               Cycles;
    localparam int UartBitCycles = SplitClock ? 864 : 432;
    // 直接按串口字符数和分频计算等待时间，100 MHz 数据域仍是约 115200 baud。
    // 固定性能报告预留 2500 字节，每行 CSV 最多预留 32 字节。
    localparam int UartFixedReportBytes = 2500;
    localparam int UartReportGuardCycles = 500000;
    logic          [7:0]  UartLog [0:8191];
    integer               UartLogCount = 0;
    string TxnFile;
    string TxnCaseId;
    string ExtraToken;
    integer               TxnAmplitude;
    integer               TxnHalfPeriod;
    integer               TxnCount;
    integer               TxnQuiet;
    integer               TxnFd;
    integer               TxnFields;
    string TxnMode;
    string UartCaptureFile;
    integer               CaptureFd;
    integer               CaptureIndex;

    function automatic logic BurstCrossesPage(
        input logic    [31:0] Address,
        input logic    [2:0]  Size,
        input logic    [7:0]  Length
    );
        logic          [32:0] LastByte;
        begin
            LastByte = {1'b0, Address} + (({25'd0, Length} + 1'b1) << Size) - 1'b1;
            BurstCrossesPage = LastByte[31:12] != Address[31:12];
        end
    endfunction

    logic DataClock = 1'b0;
    always #5 DataClock = ~DataClock;
    always #(SplitClock ? 6.944 : 5.000) ACLK = ~ACLK;
    wire PeripheralClock = SplitClock ? DataClock : ACLK;

    CpuSystem #(.SplitClock(SplitClock), 
        .ProgramHex(DdrImage), .MemoryEnable(1'b1),
        .EnablePerfCounters(EnablePerfCounters)
    ) Dut (
        .WideRequest(), .WideResponse('0),
        .DataClk(PeripheralClock), .DataResetN(ARESETn),
        .ACLK(ACLK), .ARESETn(ARESETn),
        .CpuResetN(1'b1),
        .UartRxPin(UartRxPin), .DebugMailbox(MailboxValue),
        .DebugLockup(Lockup), .DebugBusError(BusError), .UartTxPin(UartTxPin),
        .MemoryAwValid(MemoryAwValid), .MemoryAwReady(MemoryAwReady),
        .MemoryAwAddr(MemoryAwAddr), .MemoryAwSize(MemoryAwSize),
        .MemoryAwBurst(MemoryAwBurst), .MemoryAwLen(MemoryAwLen),
        .MemoryWValid(MemoryWValid), .MemoryWReady(MemoryWReady),
        .MemoryWData(MemoryWData), .MemoryWLast(MemoryWLast),
        .MemoryBValid(MemoryBValid), .MemoryBReady(MemoryBReady), .MemoryBResp(MemoryBResp),
        .MemoryArValid(MemoryArValid), .MemoryArReady(MemoryArReady),
        .MemoryArAddr(MemoryArAddr), .MemoryArSize(MemoryArSize),
        .MemoryArBurst(MemoryArBurst), .MemoryArLen(MemoryArLen),
        .MemoryRValid(MemoryRValid), .MemoryRReady(MemoryRReady),
        .MemoryRData(MemoryRData), .MemoryRResp(MemoryRResp), .MemoryRLast(MemoryRLast)
    );

    assign MemoryAwReady = ARESETn && !WrActive && !MemoryBValid &&
                         (DdrIdeal || CycleCount[1:0] != 2'b00);
    assign MemoryWReady = ARESETn && WrActive &&
                        (DdrIdeal || CycleCount[2:0] != 3'b010);
    assign MemoryBResp = 2'b00;
    assign MemoryArReady = ARESETn && !RdActive && !MemoryRValid &&
                         (DdrIdeal || CycleCount[2:0] != 3'b011);
    assign MemoryRResp = 2'b00;

    // Keep the last CPU-side AXI addresses visible in failure messages.  This
    // is passive diagnostics only and does not affect the monitored bus.
    always_ff @(posedge PeripheralClock or negedge ARESETn) begin
        if (!ARESETn) begin
            CpuLastAwAddr <= 32'd0;
            CpuLastArAddr <= 32'd0;
        end else begin
            if (Dut.AwValid && Dut.AwReady)
                CpuLastAwAddr <= Dut.AwAddr;
            if (Dut.ArValid && Dut.ArReady)
                CpuLastArAddr <= Dut.ArAddr;
            if (Dut.BValid && Dut.BReady && Dut.BResp != 2'b00)
                $display("CPU AXI write error addr=0x%08x resp=%0d",
                         CpuLastAwAddr, Dut.BResp);
            if (Dut.RValid && Dut.RReady && Dut.RResp != 2'b00)
                $display("CPU AXI read error addr=0x%08x resp=%0d",
                         CpuLastArAddr, Dut.RResp);
        end
    end

    // Passive attribution of a blocked DMA sample at the FIR endpoint. The
    // endpoint gives DMA clear priority over data, then forwards fir_s_ready.
    assign InBp = Dut.USoc.FdInValid && !Dut.USoc.FdInReady;
    assign BpClear = InBp && Dut.USoc.FirClrValid;
    assign BpCore = InBp && !Dut.USoc.FirClrValid
                   && !Dut.USoc.UFir.FirSReady;
    assign BpOther = InBp && !Dut.USoc.FirClrValid
                    && Dut.USoc.UFir.FirSReady;

    // Mutually exclusive passive classification for a missing FIR input.
    // A completed input bank blocked by two occupied output banks is the
    // immediate cause even if another bank is filling concurrently. If a
    // complete bank and a free output bank coexist, classify the residual
    // bubble as dispatch/other. Only when no complete input bank is ready do
    // fill_busy and input-bank completeness distinguish DDR fill from wait.
    assign StarveEvt = PerfFirIn < TxnCount &&
                        !Dut.USoc.FdInValid && Dut.USoc.FdInReady;
    assign CauseOutbankEvt = StarveEvt &&
        ((Dut.USoc.UDma.UFpPipe.InState[0] == 2'd2) ||
         (Dut.USoc.UDma.UFpPipe.InState[1] == 2'd2)) &&
        (Dut.USoc.UDma.UFpPipe.OutState[0] != 2'd0) &&
        (Dut.USoc.UDma.UFpPipe.OutState[1] != 2'd0);
    assign CauseDdrEvt = StarveEvt && !CauseOutbankEvt &&
        (Dut.USoc.UDma.UFpPipe.InState[0] != 2'd2) &&
        (Dut.USoc.UDma.UFpPipe.InState[1] != 2'd2) &&
        Dut.USoc.UDma.UFpPipe.FillBusy;
    assign CauseInbankEvt = StarveEvt && !CauseOutbankEvt &&
        (Dut.USoc.UDma.UFpPipe.InState[0] != 2'd2) &&
        (Dut.USoc.UDma.UFpPipe.InState[1] != 2'd2) &&
        !Dut.USoc.UDma.UFpPipe.FillBusy;
    assign CauseOtherEvt = StarveEvt && !CauseDdrEvt &&
                             !CauseInbankEvt && !CauseOutbankEvt;

    initial begin
        DdrIdeal = $test$plusargs("DDR_IDEAL");
        if (DdrIdeal)
            DdrModeName = "zero_extra_wait";
        else
            DdrModeName = "wait";
    end

    task automatic UartSendByte(input logic [7:0] Value);
        integer               BitIndex;
        begin
            @(negedge PeripheralClock); UartRxPin = 1'b0;
            repeat (UartBitCycles) @(posedge PeripheralClock);
            for (BitIndex = 0; BitIndex < 8; BitIndex = BitIndex + 1) begin
                UartRxPin = Value[BitIndex];
                repeat (UartBitCycles) @(posedge PeripheralClock);
            end
            UartRxPin = 1'b1;
            repeat (UartBitCycles) @(posedge PeripheralClock);
        end
    endtask

    task automatic UartSendText(input string Value);
        integer               CharIndex;
        begin
            for (CharIndex = 0; CharIndex < Value.len(); CharIndex = CharIndex + 1)
                UartSendByte(Value[CharIndex]);
        end
    endtask

    task automatic UartCapture;
        logic          [7:0]  Value;
        integer               BitIndex;
        begin
            forever begin
                @(negedge UartTxPin);
                repeat (UartBitCycles / 2) @(posedge PeripheralClock);
                Value = 8'd0;
                for (BitIndex = 0; BitIndex < 8; BitIndex = BitIndex + 1) begin
                    repeat (UartBitCycles) @(posedge PeripheralClock);
                    Value[BitIndex] = UartTxPin;
                end
                repeat (UartBitCycles) @(posedge PeripheralClock);
                if (UartLogCount < 8192) begin
                    UartLog[UartLogCount] = Value;
                    UartLogCount = UartLogCount + 1;
                end
            end
        end
    endtask

    function automatic integer UartContains(input string Needle);
        integer               StartIndex, CharIndex;
        logic                 Matched;
        begin
            UartContains = 0;
            for (StartIndex = 0; StartIndex + Needle.len() <= UartLogCount; StartIndex = StartIndex + 1) begin
                Matched = 1'b1;
                for (CharIndex = 0; CharIndex < Needle.len(); CharIndex = CharIndex + 1)
                    if (UartLog[StartIndex + CharIndex] != Needle[CharIndex]) Matched = 1'b0;
                if (Matched) UartContains = 1;
            end
        end
    endfunction

    function automatic integer signed ExpectedInput(input integer SampleIndex);
        begin
            ExpectedInput = ((SampleIndex / TxnHalfPeriod) % 2 == 0) ?
                             TxnAmplitude : -TxnAmplitude;
        end
    endfunction

    function automatic logic signed [15:0] ExpectedAvg9(input integer SampleIndex);
        integer               Tap, SourceIndex;
        integer signed        Accumulator;
        integer signed        SampleValue;
        begin
            Accumulator = 0;
            for (Tap = 0; Tap < 9; Tap = Tap + 1) begin
                SourceIndex = SampleIndex - 36 - Tap;
                if (SourceIndex >= 0) begin
                    SampleValue = ExpectedInput(SourceIndex);
                    Accumulator = Accumulator + SampleValue * 3641;
                end
            end
            SourceIndex = SampleIndex - 40;
            if (SourceIndex >= 0) begin
                SampleValue = ExpectedInput(SourceIndex);
                Accumulator = Accumulator - SampleValue;
            end
            if (Accumulator < 0)
                ExpectedAvg9 = -(((-Accumulator) + 16384) >>> 15);
            else
                ExpectedAvg9 = (Accumulator + 16384) >>> 15;
        end
    endfunction

    function automatic logic [31:0] HashSample(
        input logic    [31:0] Hash,
        input logic    [15:0] Sample
    );
        logic          [31:0] NextHash;
        begin
            NextHash = (Hash ^ {24'd0, Sample[7:0]}) * 32'd16777619;
            HashSample = (NextHash ^ {24'd0, Sample[15:8]}) * 32'd16777619;
        end
    endfunction

    function automatic logic [31:0] ReadPayload(
        input logic    [31:0] Address,
        input logic    [2:0]  Size
    );
        logic          [31:0] WordData;
        integer               WordIndex;
        begin
            WordIndex = (Address - DdrBase) >> 2;
            WordData = DdrMem[WordIndex];
            case (Size)
                3'd0: ReadPayload = (WordData >> (Address[1:0] * 8)) & 32'hff;
                3'd1: ReadPayload = (WordData >> (Address[1] * 16)) & 32'hffff;
                default: ReadPayload = WordData;
            endcase
        end
    endfunction

    initial begin
        integer               Index;
        for (Index = 0; Index < DdrWords; Index = Index + 1)
            DdrMem[Index] = 32'd0;
        CycleCount = 0;
        RdBurstCount = 0;
        WrBurstCount = 0;
        PayloadReadBytes = 0;
        PayloadWriteBytes = 0;
        PayloadReadBeats = 0;
        PayloadWriteBeats = 0;
        PayloadReadAr = 0;
        PayloadWriteAw = 0;
        Uartobsstartcycle = 0;
        Uartobsendcycle = 0;
        Uartobsstartbytes = 0;
    end

    // UART is an observation channel only.  Record its first post-DDR TX
    // start separately so serialisation time cannot enter the DDR window.
    always_ff @(posedge PeripheralClock or negedge ARESETn) begin
        if (!ARESETn) begin
            UartTxPrev <= 1'b1;
            Uartobsseen <= 1'b0;
        end else begin
            if (!Uartobsseen && SawPayloadWrite && UartTxPrev && !UartTxPin) begin
                Uartobsseen <= 1'b1;
                Uartobsstartcycle <= CycleCount;
                Uartobsstartbytes <= UartLogCount;
            end
            UartTxPrev <= UartTxPin;
        end
    end

    // Passive data-window monitor. The start/end event definitions match the
    // legacy PERF_SYSTEM window exactly: first source AR handshake through
    // final payload B handshake, inclusive.
    always_ff @(posedge PeripheralClock or negedge ARESETn) begin : PerfMonitor
        logic                 StartEvent;
        logic                 EndEvent;
        if (!ARESETn) begin
            PerfActive <= 1'b0;
            PerfDone <= 1'b0;
            PerfStartCycle <= 0;
            PerfEndCycle <= 0;
            PerfWindowCycles <= 0;
            PerfRBeats <= 0;
            PerfWBeats <= 0;
            PerfAr <= 0;
            PerfAw <= 0;
            PerfFirIn <= 0;
            PerfFirOut <= 0;
            PerfRStall <= 0;
            PerfWStall <= 0;
            PerfFinStarve <= 0;
            PerfFinBp <= 0;
            PerfFinClear <= 0;
            PerfFinCore <= 0;
            PerfFinOther <= 0;
            CauseDdr <= 0;
            CauseInbank <= 0;
            CauseOutbank <= 0;
            CauseOther <= 0;
            PerfFoutStarve <= 0;
            PerfFoutBp <= 0;
            HoldNone <= 0;
            HoldAxi <= 0;
            HoldDma <= 0;
            PerfRfwOverlap <= 0;
            PerfRdGap <= 0;
            PerfRfOverlap <= 0;
            PerfFwOverlap <= 0;
            PerfOutwOverlap <= 0;
        end else if (!PerfDone) begin
            StartEvent = !PerfActive && MemoryArValid && MemoryArReady &&
                          MemoryArBurst == 2'b01 && MemoryArAddr == SrcAddr;
            EndEvent = PerfActive && MemoryBValid && MemoryBReady && WrIsPayload &&
                        (WrAddrQ + (32'd1 << WrSizeQ) >=
                         DstAddr + (TxnCount * 2));
            if (StartEvent) begin
                PerfActive <= 1'b1;
                PerfStartCycle <= CycleCount;
                PerfWindowCycles <= 1;
                PerfAr <= 1;
                PerfRBeats <= (MemoryRValid && MemoryRReady) ? 1 : 0;
                PerfWBeats <= (MemoryWValid && MemoryWReady) ? 1 : 0;
                PerfAw <= (MemoryAwValid && MemoryAwReady) ? 1 : 0;
                PerfFirIn <= (Dut.USoc.FdInValid && Dut.USoc.FdInReady) ? 1 : 0;
                PerfFirOut <= (Dut.USoc.FdOutValid && Dut.USoc.FdOutReady) ? 1 : 0;
                PerfRStall <= (MemoryRValid && !MemoryRReady) ? 1 : 0;
                PerfWStall <= (MemoryWValid && !MemoryWReady) ? 1 : 0;
                PerfFinStarve <= (PerfFirIn < TxnCount &&
                                    !Dut.USoc.FdInValid && Dut.USoc.FdInReady) ? 1 : 0;
                PerfFinBp <= InBp ? 1 : 0;
                PerfFinClear <= BpClear ? 1 : 0;
                PerfFinCore <= BpCore ? 1 : 0;
                PerfFinOther <= BpOther ? 1 : 0;
                CauseDdr <= CauseDdrEvt ? 1 : 0;
                CauseInbank <= CauseInbankEvt ? 1 : 0;
                CauseOutbank <= CauseOutbankEvt ? 1 : 0;
                CauseOther <= CauseOtherEvt ? 1 : 0;
                PerfFoutStarve <= (PerfFirOut < TxnCount &&
                                     !Dut.USoc.FdOutValid && Dut.USoc.FdOutReady) ? 1 : 0;
                PerfFoutBp <= (Dut.USoc.FdOutValid && !Dut.USoc.FdOutReady) ? 1 : 0;
                HoldNone <= (Dut.USoc.UFir.FirMValid &&
                                       !Dut.USoc.UFir.FirMReady &&
                                       Dut.USoc.UFir.OutputOwner == 2'd0) ? 1 : 0;
                HoldAxi <= (Dut.USoc.UFir.FirMValid &&
                                      !Dut.USoc.UFir.FirMReady &&
                                      Dut.USoc.UFir.OutputOwner == 2'd1) ? 1 : 0;
                HoldDma <= (Dut.USoc.UFir.FirMValid &&
                                      !Dut.USoc.UFir.FirMReady &&
                                      Dut.USoc.UFir.OutputOwner == 2'd2) ? 1 : 0;
                PerfRfwOverlap <= (MemoryRValid && MemoryRReady &&
                                     Dut.USoc.FdInValid && Dut.USoc.FdInReady &&
                                     MemoryWValid && MemoryWReady) ? 1 : 0;
                PerfRdGap <= (RdActive && !MemoryRValid) ? 1 : 0;
                PerfRfOverlap <= (MemoryRValid && MemoryRReady &&
                                    Dut.USoc.FdInValid && Dut.USoc.FdInReady) ? 1 : 0;
                PerfFwOverlap <= (Dut.USoc.FdInValid && Dut.USoc.FdInReady &&
                                    MemoryWValid && MemoryWReady) ? 1 : 0;
                PerfOutwOverlap <= (Dut.USoc.FdOutValid && Dut.USoc.FdOutReady &&
                                      MemoryWValid && MemoryWReady) ? 1 : 0;
            end else if (PerfActive) begin
                PerfWindowCycles <= PerfWindowCycles + 1;
                if (MemoryRValid && MemoryRReady) PerfRBeats <= PerfRBeats + 1;
                if (MemoryWValid && MemoryWReady) PerfWBeats <= PerfWBeats + 1;
                if (MemoryArValid && MemoryArReady) PerfAr <= PerfAr + 1;
                if (MemoryAwValid && MemoryAwReady) PerfAw <= PerfAw + 1;
                if (Dut.USoc.FdInValid && Dut.USoc.FdInReady) PerfFirIn <= PerfFirIn + 1;
                if (Dut.USoc.FdOutValid && Dut.USoc.FdOutReady) PerfFirOut <= PerfFirOut + 1;
                if (MemoryRValid && !MemoryRReady) PerfRStall <= PerfRStall + 1;
                if (MemoryWValid && !MemoryWReady) PerfWStall <= PerfWStall + 1;
                if (PerfFirIn < TxnCount && !Dut.USoc.FdInValid && Dut.USoc.FdInReady)
                    PerfFinStarve <= PerfFinStarve + 1;
                if (InBp) PerfFinBp <= PerfFinBp + 1;
                if (BpClear) PerfFinClear <= PerfFinClear + 1;
                if (BpCore) PerfFinCore <= PerfFinCore + 1;
                if (BpOther) PerfFinOther <= PerfFinOther + 1;
                if (CauseDdrEvt) CauseDdr <= CauseDdr + 1;
                if (CauseInbankEvt) CauseInbank <= CauseInbank + 1;
                if (CauseOutbankEvt) CauseOutbank <= CauseOutbank + 1;
                if (CauseOtherEvt) CauseOther <= CauseOther + 1;
                if (PerfFirOut < TxnCount && !Dut.USoc.FdOutValid && Dut.USoc.FdOutReady)
                    PerfFoutStarve <= PerfFoutStarve + 1;
                if (Dut.USoc.FdOutValid && !Dut.USoc.FdOutReady)
                    PerfFoutBp <= PerfFoutBp + 1;
                if (Dut.USoc.UFir.FirMValid && !Dut.USoc.UFir.FirMReady) begin
                    case (Dut.USoc.UFir.OutputOwner)
                        2'd0: HoldNone <= HoldNone + 1;
                        2'd1: HoldAxi <= HoldAxi + 1;
                        2'd2: HoldDma <= HoldDma + 1;
                        default: $fatal(1, "invalid FIR output owner");
                    endcase
                end
                if (MemoryRValid && MemoryRReady &&
                    Dut.USoc.FdInValid && Dut.USoc.FdInReady &&
                    MemoryWValid && MemoryWReady) PerfRfwOverlap <= PerfRfwOverlap + 1;
                if (RdActive && !MemoryRValid) PerfRdGap <= PerfRdGap + 1;
                if (MemoryRValid && MemoryRReady &&
                    Dut.USoc.FdInValid && Dut.USoc.FdInReady)
                    PerfRfOverlap <= PerfRfOverlap + 1;
                if (Dut.USoc.FdInValid && Dut.USoc.FdInReady &&
                    MemoryWValid && MemoryWReady)
                    PerfFwOverlap <= PerfFwOverlap + 1;
                if (Dut.USoc.FdOutValid && Dut.USoc.FdOutReady &&
                    MemoryWValid && MemoryWReady)
                    PerfOutwOverlap <= PerfOutwOverlap + 1;
                if (EndEvent) begin
                    PerfEndCycle <= CycleCount;
                    PerfDone <= 1'b1;
                    PerfActive <= 1'b0;
                end
            end
        end
    end

    always_ff @(posedge PeripheralClock or negedge ARESETn) begin : DdrModel
        integer               WordIndex;
        if (!ARESETn) begin
            WrActive <= 1'b0;
            RdActive <= 1'b0;
            WrAddrQ <= DdrBase;
            RdAddrQ <= DdrBase;
            WrSizeQ <= 3'd0;
            RdSizeQ <= 3'd0;
            WrBurstQ <= 2'b01;
            RdBurstQ <= 2'b01;
            WrLenQ <= 8'd0;
            RdLenQ <= 8'd0;
            WrCount <= 9'd0;
            RdCount <= 9'd0;
            RdWait <= 2'd0;
            RdIsPayload <= 1'b0;
            RdStallQ <= 1'b0;
            RdstallData <= 32'd0;
            RdstallLast <= 1'b0;
            IdealprevHandshake <= 1'b0;
            MemoryBValid <= 1'b0;
            MemoryRValid <= 1'b0;
            MemoryRData <= 32'd0;
            MemoryRLast <= 1'b0;
            CycleCount <= 0;
            FirstRdCycle <= 0;
            LastWrCycle <= 0;
            SawPayloadRead <= 1'b0;
            SawPayloadWrite <= 1'b0;
            WrIsPayload <= 1'b0;
            RdBurstCount <= 0;
            WrBurstCount <= 0;
            IdealBacktoback <= 0;
            IdealContinuations <= 0;
            IdealReadyLow <= 0;
            PayloadReadBytes <= 0;
            PayloadWriteBytes <= 0;
            PayloadReadBeats <= 0;
            PayloadWriteBeats <= 0;
            PayloadReadAr <= 0;
            PayloadWriteAw <= 0;
        end else begin
            CycleCount <= CycleCount + 1;

            if (RdStallQ && (!MemoryRValid || MemoryRData !== RdstallData ||
                               MemoryRLast !== RdstallLast))
                $fatal(1, "DDR read payload changed while RVALID was stalled");
            RdStallQ <= MemoryRValid && !MemoryRReady;
            if (MemoryRValid && !MemoryRReady) begin
                RdstallData <= MemoryRData;
                RdstallLast <= MemoryRLast;
            end

            if (DdrIdeal && MemoryRValid && MemoryRReady && IdealprevHandshake)
                IdealBacktoback <= IdealBacktoback + 1;
            IdealprevHandshake <= MemoryRValid && MemoryRReady;
            if (DdrIdeal && RdActive && MemoryRValid && !MemoryRReady)
                IdealReadyLow <= IdealReadyLow + 1;

            if (MemoryAwValid && MemoryAwReady) begin
                if (MemoryAwBurst != 2'b01 && MemoryAwBurst != 2'b00)
                    $fatal(1, "DDR write burst type %0d is unsupported", MemoryAwBurst);
                if (MemoryAwSize > 3'd2 || MemoryAwAddr < DdrBase ||
                    BurstCrossesPage(MemoryAwAddr, MemoryAwSize, MemoryAwLen))
                    $fatal(1, "DDR write request has invalid size/address/boundary");
                WrActive <= 1'b1;
                WrAddrQ <= MemoryAwAddr;
                WrSizeQ <= MemoryAwSize;
                WrBurstQ <= MemoryAwBurst;
                WrLenQ <= MemoryAwLen;
                WrCount <= 9'd0;
                WrIsPayload <= (SawPayloadRead && MemoryAwBurst == 2'b01 &&
                                  MemoryAwAddr >= DstAddr &&
                                  MemoryAwAddr < DstAddr + (TxnCount * 2));
                if (SawPayloadRead && MemoryAwAddr >= SrcAddr &&
                    MemoryAwAddr < SrcAddr + (TxnCount * 2))
                    $fatal(1, "DDR source buffer write after DMA read start addr=0x%08x len=%0d",
                           MemoryAwAddr, MemoryAwLen);
                if (SawPayloadRead && MemoryAwBurst == 2'b01 &&
                    MemoryAwAddr >= DstAddr &&
                    MemoryAwAddr < DstAddr + (TxnCount * 2)) begin
                    if (MemoryAwSize != 3'd2 || MemoryAwAddr != DstAddr + PayloadWriteBytes ||
                        MemoryAwAddr[1:0] != 2'b00)
                        $fatal(1, "DDR payload write path mismatch addr=0x%08x size=%0d expected_addr=0x%08x",
                               MemoryAwAddr, MemoryAwSize, DstAddr + PayloadWriteBytes);
                    PayloadWriteAw <= PayloadWriteAw + 1;
                    PayloadWriteBytes <= PayloadWriteBytes + ((MemoryAwLen + 1) << MemoryAwSize);
                end
                if (MemoryAwBurst == 2'b01 && MemoryAwLen != 0)
                    WrBurstCount <= WrBurstCount + 1;
            end

            if (MemoryWValid && MemoryWReady) begin
                WordIndex = (WrAddrQ - DdrBase) >> 2;
                case (WrSizeQ)
                    3'd0: begin
                        case (WrAddrQ[1:0])
                            2'd0: DdrMem[WordIndex][7:0] <= MemoryWData[7:0];
                            2'd1: DdrMem[WordIndex][15:8] <= MemoryWData[15:8];
                            2'd2: DdrMem[WordIndex][23:16] <= MemoryWData[23:16];
                            default: DdrMem[WordIndex][31:24] <= MemoryWData[31:24];
                        endcase
                    end
                    3'd1: begin
                        if (WrAddrQ[1])
                            DdrMem[WordIndex][31:16] <= MemoryWData[31:16];
                        else
                            DdrMem[WordIndex][15:0] <= MemoryWData[15:0];
                    end
                    default: DdrMem[WordIndex] <= MemoryWData;
                endcase
                if (MemoryWLast != (WrCount == {1'b0, WrLenQ}))
                    $fatal(1, "DDR write WLAST mismatch beat=%0d len=%0d", WrCount, WrLenQ);
                if (MemoryWLast || WrCount == {1'b0, WrLenQ}) begin
                    WrActive <= 1'b0;
                    MemoryBValid <= 1'b1;
                end else begin
                    WrCount <= WrCount + 1'b1;
                    if (WrBurstQ == 2'b01)
                        WrAddrQ <= WrAddrQ + (32'd1 << WrSizeQ);
                end
                if (WrIsPayload)
                    PayloadWriteBeats <= PayloadWriteBeats + 1;
            end
            if (MemoryBValid && MemoryBReady) begin
                MemoryBValid <= 1'b0;
                if (WrIsPayload) begin
                    LastWrCycle <= CycleCount;
                    SawPayloadWrite <= 1'b1;
                end
            end

            if (MemoryArValid && MemoryArReady) begin
                if (MemoryArBurst != 2'b01 && MemoryArBurst != 2'b00)
                    $fatal(1, "DDR read burst type %0d is unsupported", MemoryArBurst);
                if (MemoryArSize > 3'd2 || MemoryArAddr < DdrBase ||
                    BurstCrossesPage(MemoryArAddr, MemoryArSize, MemoryArLen))
                    $fatal(1, "DDR read request has invalid size/address/boundary");
                RdActive <= 1'b1;
                RdAddrQ <= MemoryArAddr;
                RdSizeQ <= MemoryArSize;
                RdBurstQ <= MemoryArBurst;
                RdLenQ <= MemoryArLen;
                RdCount <= 9'd0;
                RdIsPayload <= (MemoryArBurst == 2'b01 &&
                                  MemoryArAddr >= SrcAddr &&
                                  MemoryArAddr < SrcAddr + (TxnCount * 2));
                if (MemoryArBurst == 2'b01 &&
                    MemoryArAddr >= SrcAddr &&
                    MemoryArAddr < SrcAddr + (TxnCount * 2)) begin
                    if (MemoryArSize != 3'd2 || MemoryArAddr != SrcAddr + PayloadReadBytes ||
                        MemoryArAddr[1:0] != 2'b00)
                        $fatal(1, "DDR payload read path mismatch addr=0x%08x size=%0d expected_addr=0x%08x",
                               MemoryArAddr, MemoryArSize, SrcAddr + PayloadReadBytes);
                    PayloadReadAr <= PayloadReadAr + 1;
                    PayloadReadBytes <= PayloadReadBytes + ((MemoryArLen + 1) << MemoryArSize);
                end
                RdWait <= DdrIdeal ? 2'd0 : 2'd2;
                if (!SawPayloadRead && MemoryArBurst == 2'b01 &&
                    MemoryArAddr == SrcAddr) begin
                    FirstRdCycle <= CycleCount;
                    SawPayloadRead <= 1'b1;
                end
                if (MemoryArBurst == 2'b01 && MemoryArLen != 0)
                    RdBurstCount <= RdBurstCount + 1;
            end

            if (RdActive && !MemoryRValid) begin
                if (RdWait != 0) begin
                    RdWait <= RdWait - 1'b1;
                end else begin
                    MemoryRData <= ReadPayload(RdAddrQ, RdSizeQ);
                    MemoryRLast <= (RdCount == {1'b0, RdLenQ});
                    MemoryRValid <= 1'b1;
                end
            end
            if (MemoryRValid && MemoryRReady) begin
                if (RdIsPayload)
                    PayloadReadBeats <= PayloadReadBeats + 1;
                if (RdCount == {1'b0, RdLenQ} || MemoryRLast) begin
                    MemoryRValid <= 1'b0;
                    RdActive <= 1'b0;
                end else begin
                    RdCount <= RdCount + 1'b1;
                    if (DdrIdeal)
                        IdealContinuations <= IdealContinuations + 1;
                    if (RdBurstQ == 2'b01) begin
                        RdAddrQ <= RdAddrQ + (32'd1 << RdSizeQ);
                        if (DdrIdeal)
                            MemoryRData <= ReadPayload(
                                RdAddrQ + (32'd1 << RdSizeQ), RdSizeQ);
                    end else if (DdrIdeal) begin
                        MemoryRData <= ReadPayload(RdAddrQ, RdSizeQ);
                    end
                    if (DdrIdeal) begin
                        MemoryRLast <= (RdCount + 1'b1 == {1'b0, RdLenQ});
                        MemoryRValid <= 1'b1;
                        RdWait <= 2'd0;
                    end else begin
                        MemoryRValid <= 1'b0;
                        RdWait <= 2'd2;
                    end
                end
            end
        end
    end

    initial begin
        bit                   Passed;
        logic          [31:0] ActualWord;
        logic          [15:0] ActualSample;
        logic          [15:0] ExpectedSample;
        integer signed        ExpectedInputSample;
        integer               SampleIndex;
        integer               ExtraFields;
        string CsvRow;
        string SummaryRow;
        logic          [31:0] ExpectedInputHash;
        logic          [31:0] ExpectedOutputHash;
        Passed = 1'b0;
        TxnFile = DefaultTxnFile;
        if ($value$plusargs("TXN_FILE=%s", TxnFile) == 0)
            TxnFile = DefaultTxnFile;
        TxnFd = $fopen(TxnFile, "r");
        if (TxnFd == 0)
            $fatal(1, "cannot open transaction file: %s", TxnFile);
        TxnFields = $fscanf(TxnFd, "%s %d %d %d", TxnCaseId,
                             TxnAmplitude, TxnHalfPeriod, TxnCount);
        if (TxnFields != 4) begin
            $fclose(TxnFd);
            $fatal(1, "invalid transaction file %s: expected case_id amplitude half_period count [quiet]", TxnFile);
        end
        TxnQuiet = 0;
        ExtraFields = $fscanf(TxnFd, "%s", TxnMode);
        if (ExtraFields == 1 && TxnMode == "quiet") begin
            TxnQuiet = 1;
            ExtraFields = $fscanf(TxnFd, "%s", ExtraToken);
        end
        $fclose(TxnFd);
        if (ExtraFields != -1)
            $fatal(1, "invalid transaction file %s: optional fifth field must be quiet and final", TxnFile);
        if (TxnAmplitude < 1 || TxnAmplitude > 32767 ||
            TxnHalfPeriod < 1 || TxnHalfPeriod > 128 ||
            TxnCount < 2 || TxnCount > 65536 || (TxnCount % 2) != 0 ||
            (!TxnQuiet && TxnCount > 256))
            $fatal(1, "invalid transaction %s: amplitude=%0d half_period=%0d count=%0d is outside firmware limits", TxnCaseId, TxnAmplitude, TxnHalfPeriod, TxnCount);
        $display("TESTCASE id=%s amplitude=%0d half_period=%0d count=%0d mode=%s",
                 TxnCaseId, TxnAmplitude, TxnHalfPeriod, TxnCount,
                 TxnQuiet ? "quiet" : "csv");
        fork
            UartCapture();
        join_none
        repeat (8) @(posedge PeripheralClock);
        @(negedge PeripheralClock);
        ARESETn = 1'b1;
        // Version metadata precedes the help text; allow its UART wire time.
        for (Cycles = 0; Cycles < 600 * 10 * UartBitCycles + UartReportGuardCycles &&
             !UartContains("Defaults: square 12000 8 64; filter avg9\r\n");
             Cycles = Cycles + 1)
            @(posedge PeripheralClock);
        if (!UartContains("Defaults: square 12000 8 64; filter avg9\r\n"))
            $fatal(1, "firmware did not finish UART help banner bytes=%0d mailbox=%08x lockup=%b bus_error=%b",
                   UartLogCount, MailboxValue, Lockup, BusError);
        repeat (5000) @(posedge PeripheralClock);
        UartSendText($sformatf("square %0d %0d %0d\r\n",
                                TxnAmplitude, TxnHalfPeriod, TxnCount));
        for (Cycles = 0; Cycles < 1000000 &&
             !UartContains("OK square\r\n"); Cycles = Cycles + 1)
            @(posedge PeripheralClock);
        if (!UartContains("OK square\r\n"))
            $fatal(1, "firmware did not acknowledge square command");
        UartSendText("filter avg9\r\n");
        for (Cycles = 0; Cycles < 1000000 &&
             !UartContains("OK filter avg9\r\n"); Cycles = Cycles + 1)
            @(posedge PeripheralClock);
        if (!UartContains("OK filter avg9\r\n"))
            $fatal(1, "firmware did not acknowledge filter command");
        UartSendText(TxnQuiet ? "start quiet\r\n" : "start\r\n");
        // UART returns one CSV line per sample. Scale the timeout with the
        // transaction length rather than silently limiting coverage to 64.
        for (Cycles = 0; Cycles < (TxnQuiet ?
                                  UartFixedReportBytes * 10 * UartBitCycles + UartReportGuardCycles + TxnCount * 2000 :
                                  UartFixedReportBytes * 10 * UartBitCycles +
                                  UartReportGuardCycles + TxnCount * 32 * 10 * UartBitCycles);
             Cycles = Cycles + 1) begin
            @(posedge PeripheralClock);
            if (MailboxValue === PassMagic) begin
                Passed = 1'b1;
                break;
            end
            if ((MailboxValue & 32'hffff_ff00) == FailPrefix)
                $fatal(1, "DDR FIR firmware failed stage=%0d mailbox=0x%08x",
                       MailboxValue[7:0], MailboxValue);
            if (Lockup)
                $fatal(1, "Cortex-M0 LOCKUP during DDR FIR test");
            if (BusError)
                $fatal(1, "Cortex-M0 bus error during DDR FIR test pc=0x%08x r0=0x%08x r1=0x%08x r2=0x%08x r3=0x%08x",
                       {Dut.VisPc, 1'b0}, Dut.VisR0, Dut.VisR1,
                       Dut.VisR2, Dut.VisR3);
        end
        if (!Passed)
            $fatal(1, "DDR FIR firmware timeout mailbox=0x%08x pc=0x%08x r0=0x%08x r1=0x%08x r2=0x%08x r3=0x%08x uart_bytes=%0d ok_square=%0b ok_filter=%0b err_square=%0b err_cmd=%0b summary=%0b pass=%0b",
                   MailboxValue, {Dut.VisPc, 1'b0}, Dut.VisR0,
                   Dut.VisR1, Dut.VisR2, Dut.VisR3, UartLogCount,
                   UartContains("OK square\r\n"),
                   UartContains("OK filter avg9\r\n"),
                   UartContains("ERR square range/format\r\n"),
                   UartContains("ERR command; send help\r\n"),
                   UartContains("SUMMARY,"),
                   UartContains("DDR FIR PASS\r\n"));
        Uartobsendcycle = CycleCount;
        // Two 16-bit samples occupy one 32-bit word, so a legal transfer
        // uses a single AXI beat (LEN=0), not a multi-beat INCR burst.
        if (TxnCount > 2 && (RdBurstCount == 0 || WrBurstCount == 0))
            $fatal(1, "DMA did not issue INCR bursts reads=%0d writes=%0d",
                   RdBurstCount, WrBurstCount);
        if (!SawPayloadRead || !SawPayloadWrite ||
            LastWrCycle < FirstRdCycle)
            $fatal(1, "DDR behavior-model performance window was not observed read=%0b write=%0b first=%0d last=%0d",
                   SawPayloadRead, SawPayloadWrite,
                   FirstRdCycle, LastWrCycle);
        if (PayloadReadBytes != TxnCount * 2 || PayloadWriteBytes != TxnCount * 2 ||
            PayloadReadBeats != TxnCount / 2 || PayloadWriteBeats != TxnCount / 2 ||
            PayloadReadAr == 0 || PayloadWriteAw == 0)
            $fatal(1, "DDR payload accounting mismatch read_bytes=%0d write_bytes=%0d read_beats=%0d write_beats=%0d read_ar=%0d write_aw=%0d expected_bytes=%0d expected_beats=%0d",
                   PayloadReadBytes, PayloadWriteBytes,
                   PayloadReadBeats, PayloadWriteBeats,
                   PayloadReadAr, PayloadWriteAw,
                   TxnCount * 2, TxnCount / 2);
        if (!Uartobsseen || Uartobsstartcycle <= LastWrCycle ||
            Uartobsendcycle < Uartobsstartcycle ||
            UartLogCount < Uartobsstartbytes)
            $fatal(1, "UART observation window was not observed after DDR write start=%0b start_cycle=%0d end_cycle=%0d start_bytes=%0d total_bytes=%0d",
                   Uartobsseen, Uartobsstartcycle, Uartobsendcycle,
                   Uartobsstartbytes, UartLogCount);

        ExpectedInputHash = 32'h811c_9dc5;
        ExpectedOutputHash = 32'h811c_9dc5;
        for (SampleIndex = 0; SampleIndex < TxnCount; SampleIndex = SampleIndex + 1) begin
            ActualWord = DdrMem[((SrcAddr - DdrBase) >> 2) + (SampleIndex >> 1)];
            ActualSample = SampleIndex[0] ? ActualWord[31:16] : ActualWord[15:0];
            ExpectedInputSample = ExpectedInput(SampleIndex);
            ExpectedInputHash = HashSample(ExpectedInputHash,
                                              ExpectedInputSample[15:0]);
            if (ActualSample !== ExpectedInputSample[15:0])
                $fatal(1, "DDR FIR input mismatch sample=%0d got=0x%04x expected=0x%04x", SampleIndex, ActualSample, ExpectedInputSample[15:0]);

            ActualWord = DdrMem[((DstAddr - DdrBase) >> 2) + (SampleIndex >> 1)];
            ActualSample = SampleIndex[0] ? ActualWord[31:16] : ActualWord[15:0];
            ExpectedSample = ExpectedAvg9(SampleIndex);
            ExpectedOutputHash = HashSample(ExpectedOutputHash,
                                               ExpectedSample);
            if (ActualSample !== ExpectedSample)
                $fatal(1, "DDR FIR output mismatch sample=%0d got=0x%04x expected=0x%04x",
                       SampleIndex, ActualSample, ExpectedSample);
            if (!TxnQuiet) begin
                CsvRow = $sformatf("%0d,%0d,%0d\r\n", SampleIndex,
                                    ExpectedInputSample, $signed(ExpectedSample));
                if (!UartContains(CsvRow))
                    $fatal(1, "UART CSV row mismatch/missing sample=%0d expected=\"%s\"", SampleIndex, CsvRow);
            end
        end
        if (TxnQuiet) begin
            SummaryRow = $sformatf("SUMMARY,%0d,avg9,%08x,%08x\r\n",
                                    TxnCount, ExpectedInputHash,
                                    ExpectedOutputHash);
            if (!UartContains(SummaryRow) ||
                !UartContains("DDR FIR PASS\r\n"))
                $fatal(1, "UART response is missing/mismatching quiet summary");
        end else if (!UartContains($sformatf("BEGIN,%0d,avg9\r\n", TxnCount)) ||
                     !UartContains("END\r\nDDR FIR PASS\r\n")) begin
            $fatal(1, "UART response is missing BEGIN/CSV/END markers");
        end
        if (DdrIdeal && TxnCount == 256 && IdealContinuations < 2)
            $fatal(1, "DDR_IDEAL did not schedule continuous burst beats count=%0d",
                   IdealContinuations);
        if (!UartContains($sformatf("PERF_BOARD_CPU samples=%0d cycles=", TxnCount)) ||
            UartContains("PERF_BOARD_INVALID") ||
            UartContains(" cycles=0\r\n"))
            $fatal(1, "firmware did not report a valid SysTick CPU timing window");
        if (!UartContains($sformatf("BOARD_DDR_SMOKE firmware=2.0.0 soc_mhz=%0d cpu_mhz=%0d fir_mhz=%0d memory=DDR3 axi_data_bits=32 fir_taps=81 fir_coeff_count=41 dma_pipe_perf=v3\r\n", SplitClock ? 100 : 50, SplitClock ? 72 : 50, SplitClock ? 100 : 50)) ||
            !UartContains("PERF_DMA_PIPE cycles=") ||
            !UartContains(" axi_r_first_wait=") ||
            !UartContains(" axi_r_interbeat_bubble=") ||
            !UartContains(" axi_w_source_gap=") ||
            !UartContains(" axi_r_data_active=") ||
            !UartContains(" axi_w_data_active=") ||
            !UartContains(" axi_rw_union_active=") ||
            !UartContains(" axi_rw_overlap_active=") ||
            !UartContains("PERF_DMA_E2E samples_per_cycle_milli=") ||
            !UartContains("PERF_DMA_ACTIVE read_MBps_x100=") ||
            !UartContains("PERF_DMA_ENGINE read_accept_permille=") ||
            !UartContains("PERF_PIPE_UTIL r_payload_permille="))
            $fatal(1, "firmware version or DMA performance v3 report is missing");
        if (EnablePerfCounters) begin
            if (!UartContains($sformatf("PERF_FIR_HW accepted=%0d produced=%0d\r\n",
                                         TxnCount, TxnCount)))
                $fatal(1, "FIR hardware counters mismatch or missing for enabled build");
            if (!UartContains($sformatf("PERF_DMA_HW bytes=%0d readbeats=%0d writebeats=%0d\r\n",
                                         TxnCount * 2, TxnCount / 2, TxnCount / 2)))
                $fatal(1, "DMA hardware counters mismatch or missing for enabled build");
            if (!UartContains($sformatf(" axi_r_valid_beats=%0d ", TxnCount / 2)) ||
                !UartContains($sformatf(" axi_w_valid_beats=%0d ", TxnCount / 2)) ||
                !UartContains($sformatf(" fir_in_handshakes=%0d ", TxnCount)) ||
                !UartContains($sformatf(" fir_out_handshakes=%0d ", TxnCount)))
                $fatal(1, "DMA pipe v3 handshake counters mismatch or missing");
            if (Dut.USoc.UDma.PipePerfCount[17] !=
                    Dut.USoc.UDma.PipePerfCount[3] +
                    Dut.USoc.UDma.PipePerfCount[2] +
                    Dut.USoc.UDma.PipePerfCount[14] ||
                Dut.USoc.UDma.PipePerfCount[18] !=
                    Dut.USoc.UDma.PipePerfCount[6] +
                    Dut.USoc.UDma.PipePerfCount[7] +
                    Dut.USoc.UDma.PipePerfCount[16] ||
                Dut.USoc.UDma.PipePerfCount[19] !=
                    Dut.USoc.UDma.PipePerfCount[17] +
                    Dut.USoc.UDma.PipePerfCount[18] -
                    Dut.USoc.UDma.PipePerfCount[20])
                $fatal(1, "DMA pipe v3 active-cycle identities failed");
            if (Dut.USoc.UDma.PipePerfCount[16] != 0)
                $fatal(1, "DMA write source unexpectedly inserted bubbles");
        end else begin
            if (!UartContains("PERF_FIR_HW accepted=0 produced=0\r\n"))
                $fatal(1, "FIR hardware counters are non-zero or missing with counters disabled");
            if (!UartContains("PERF_DMA_HW bytes=0 readbeats=0 writebeats=0\r\n"))
                $fatal(1, "DMA hardware counters are non-zero or missing with counters disabled");
            if (!UartContains(" axi_r_valid_beats=0 ") ||
                !UartContains(" axi_w_valid_beats=0 ") ||
                !UartContains(" fir_in_handshakes=0 ") ||
                !UartContains(" fir_out_handshakes=0 ") ||
                !UartContains(" axi_w_source_gap=0 ") ||
                !UartContains(" axi_r_data_active=0 ") ||
                !UartContains(" axi_w_data_active=0 ") ||
                !UartContains(" axi_rw_union_active=0 ") ||
                !UartContains(" axi_rw_overlap_active=0\r\n"))
                $fatal(1, "DMA pipe v3 counters are non-zero or missing with counters disabled");
        end
        $display("PERF_DDR_PAYLOAD src=0x%08x dst=0x%08x samples=%0d bytes_read=%0d bytes_write=%0d r_beats=%0d w_beats=%0d ar=%0d aw=%0d",
                 SrcAddr, DstAddr, TxnCount,
                 PayloadReadBytes, PayloadWriteBytes,
                 PayloadReadBeats, PayloadWriteBeats,
                 PayloadReadAr, PayloadWriteAw);
        $display("PERF_SYSTEM case=%s samples=%0d cycles=%0d (behavior DDR model)",
                 TxnCaseId, TxnCount,
                 LastWrCycle - FirstRdCycle + 1);
        $display("PERF_UART_OBSERVE start=%0d end=%0d cycles=%0d start_bytes=%0d bytes=%0d total_bytes=%0d",
                 Uartobsstartcycle, Uartobsendcycle,
                 Uartobsendcycle - Uartobsstartcycle + 1,
                 Uartobsstartbytes,
                 UartLogCount - Uartobsstartbytes,
                 UartLogCount);
        if (PerfFinClear + PerfFinCore + PerfFinOther != PerfFinBp)
            $fatal(1, "FIR input backpressure attribution mismatch clear=%0d core=%0d other=%0d total=%0d",
                   PerfFinClear, PerfFinCore, PerfFinOther, PerfFinBp);
        if (CauseDdr + CauseInbank + CauseOutbank + CauseOther != PerfFinStarve)
            $fatal(1, "FIR input starvation attribution mismatch ddr=%0d inbank=%0d outbank=%0d other=%0d total=%0d",
                   CauseDdr, CauseInbank, CauseOutbank, CauseOther, PerfFinStarve);
        $display("PERF_FIN_STARVE_CAUSE window=first_ddr_src_ar_to_last_ddr_dst_b ddr_fill=%0d wait_input_bank=%0d wait_output_bank=%0d other=%0d total=%0d",
                 CauseDdr, CauseInbank, CauseOutbank, CauseOther,
                 PerfFinStarve);
        $display("PERF_INPUT_CAUSE window=first_ddr_src_ar_to_last_ddr_dst_b start=%0d end=%0d cycles=%0d dma_clear=%0d fir_core_not_ready=%0d other=%0d total=%0d",
                 PerfStartCycle, PerfEndCycle, PerfWindowCycles,
                 PerfFinClear, PerfFinCore, PerfFinOther, PerfFinBp);
        $display("PERF_OUTPUT_HOLD window=first_ddr_src_ar_to_last_ddr_dst_b start=%0d end=%0d cycles=%0d owner_none=%0d owner_axi=%0d owner_dma=%0d total=%0d",
                 PerfStartCycle, PerfEndCycle, PerfWindowCycles,
                 HoldNone, HoldAxi, HoldDma,
                 HoldNone + HoldAxi + HoldDma);
        if (HoldDma != PerfFoutBp)
            $fatal(1, "FIR/DMA output backpressure count mismatch core=%0d dma=%0d",
                   HoldDma, PerfFoutBp);
        // Guard against the former one-owner-arbitration bubble per sample.
        // A block may still need an initial owner selection after a gap.
        if (TxnCount == 256 && HoldNone > PayloadReadAr * 2)
            $fatal(1, "FIR output owner bubbles regressed hold=%0d bursts=%0d",
                   HoldNone, PayloadReadAr);
        $display("PERF_BREAKDOWN mode=%s window=first_ddr_src_ar_to_last_ddr_dst_b start=%0d end=%0d cycles=%0d r_beats=%0d w_beats=%0d ar=%0d aw=%0d fir_in=%0d fir_out=%0d r_stall=%0d w_stall=%0d fin_starve=%0d fin_bp=%0d fout_starve=%0d fout_bp=%0d rfw_overlap=%0d rd_model_gap=%0d rf_overlap=%0d fw_overlap=%0d",
                 DdrModeName,
                 PerfStartCycle, PerfEndCycle, PerfWindowCycles,
                 PerfRBeats, PerfWBeats, PerfAr, PerfAw,
                 PerfFirIn, PerfFirOut, PerfRStall, PerfWStall,
                 PerfFinStarve, PerfFinBp,
                 PerfFoutStarve, PerfFoutBp,
                 PerfRfwOverlap, PerfRdGap, PerfRfOverlap,
                 PerfFwOverlap);
        if (DdrIdeal)
            $display("DDR_IDEAL_COVERAGE scheduled_continuations=%0d ready_low_cycles=%0d consecutive_handshakes=%0d",
                     IdealContinuations, IdealReadyLow, IdealBacktoback);
        // Same-edge overlap depends on the DDR model's burst phase and is
        // diagnostic, not a correctness condition.  Gate the end-to-end
        // window instead so a return to every-other-cycle W is caught.
        $display("PERF_PIPE_OVERLAP mode=%s r_fir_in=%0d fir_out_w=%0d r_fir_in_w=%0d",
                 DdrModeName, PerfRfOverlap, PerfOutwOverlap, PerfRfwOverlap);
        if (TxnCount == 256 &&
            ((!DdrIdeal && PerfWindowCycles > 690) ||
             (DdrIdeal && PerfWindowCycles > 400)))
            $fatal(1, "256-sample DDR/FIR write throughput regressed mode=%s cycles=%0d",
                   DdrModeName, PerfWindowCycles);
        $display("TESTCASE id=%s PASS samples=%0d mailbox=0x%08x cycles=%0d AXI_INCR_read=%0d AXI_INCR_write=%0d UART_bytes=%0d",
                 TxnCaseId, TxnCount,
                 MailboxValue, Cycles, RdBurstCount, WrBurstCount, UartLogCount);
        if ($value$plusargs("UART_CAPTURE=%s", UartCaptureFile)) begin
            CaptureFd = $fopen(UartCaptureFile, "w");
            if (CaptureFd == 0)
                $fatal(1, "cannot open UART capture file %s", UartCaptureFile);
            for (CaptureIndex = 0; CaptureIndex < UartLogCount;
                 CaptureIndex = CaptureIndex + 1)
                $fwrite(CaptureFd, "%c", UartLog[CaptureIndex]);
            $fclose(CaptureFd);
        end
        $finish;
    end
endmodule

`default_nettype wire
