`timescale 1ns/1ps
`default_nettype none
/* verilator lint_off DECLFILENAME */
module FirManualCase #(
    parameter logic [4:0] Mask = 5'b11111
) (
    input logic               Clk,
    output logic              Done
);
    localparam int TotalTaps = (Mask[0] ? 10 : 0) + (Mask[1] ? 10 : 0) +
                              (Mask[2] ? 20 : 0) + (Mask[3] ? 40 : 0) + (Mask[4] ? 2 : 0);
    logic                     ResetN = 0, Run = 0;
    logic                     SValid = 0, SReady;
    logic signed       [15:0] SData = 0, MData;
    logic                     MValid, MReady = 1;
    logic signed       [42:0] MRaw;
    logic                     MSaturated;
    logic                     CoeffValid = 0, CoeffReady;
    logic              [2:0]  CoeffSegment = 0;
    logic              [5:0]  CoeffIndex = 0;
    logic signed       [15:0] CoeffData = 0;
    logic                     StateClearValid = 0, StateClearReady;
    logic                     ClearStatus = 0, Configured, ConfigError, Busy;
    logic signed       [15:0] RefHistory [0:TotalTaps-1];
    logic signed       [15:0] RefCoefficients [0:TotalTaps-1];
    longint signed ExpectedRaw [0:4095];
    longint signed ExpectedValue [0:4095];
    bit                       ExpectedSat [0:4095];
    int                       InputTime [0:4095];
    int                       Head = 0, Tail = 0, Cycles = 0, ReadyMode = 0;
    logic              [31:0] RandomState = 32'ha789_1234 + TotalTaps;
    bit                       Hold = 0, Throughput = 0, Started = 0;
    logic signed       [15:0] HeldData;
    logic signed       [42:0] HeldRaw;
    logic                     HeldSat;
    int                       ThroughputCycles = 0, ThroughputSamples = 0, Stalls = 0;

    FirManual #(.EnableSegments(Mask)) Dut (.SampleData(SData), .*);
    function automatic logic [31:0] NextRandom(input logic [31:0] Value);
        return {Value[30:0],Value[31]^Value[21]^Value[1]^Value[0]};
    endfunction
    always @(negedge Clk) begin
        RandomState = NextRandom(RandomState);
        MReady = ReadyMode == 0 || (ReadyMode == 1 && (RandomState[1] || RandomState[5]));
    end
    always @(posedge Clk) begin
        Cycles++;
        if (!ResetN) begin
            Head = 0; Tail = 0; Hold = 0; Started = 0; Stalls = 0;
            for (int Tap = 0; Tap < TotalTaps; Tap++) RefHistory[Tap] = 0;
        end else begin
            if (Hold && (!MValid || MRaw !== HeldRaw || MData !== HeldData || MSaturated !== HeldSat))
                $fatal(1,"manual %0d changed blocked output",TotalTaps);
            Hold = MValid && !MReady; HeldData = MData; HeldRaw = MRaw; HeldSat = MSaturated;
            if (Hold) Stalls++;
            if ((Run || Busy) && (CoeffReady || StateClearReady))
                $fatal(1,"manual config before all arithmetic drained");
            if (StateClearValid && StateClearReady) begin
                if (Head != Tail) $fatal(1,"manual clear before drain");
                for (int Tap = 0; Tap < TotalTaps; Tap++) RefHistory[Tap] = 0;
            end
            if (SValid && SReady) begin
                longint signed Acc, Absolute, Value;
                Acc = longint'(SData) * longint'(RefCoefficients[0]);
                for (int Tap = 1; Tap < TotalTaps; Tap++)
                    Acc += longint'(RefHistory[Tap-1]) * longint'(RefCoefficients[Tap]);
                ExpectedRaw[Tail] = Acc;
                Absolute = Acc < 0 ? -Acc : Acc;
                Value = (Absolute + 16384) / 32768;
                if (Acc < 0) Value = -Value;
                ExpectedSat[Tail] = Value < -32768 || Value > 32767;
                if (Value < -32768) Value = -32768;
                if (Value > 32767) Value = 32767;
                ExpectedValue[Tail] = Value;
                InputTime[Tail] = Cycles; Tail++;
                for (int Tap = TotalTaps-1; Tap > 0; Tap--) RefHistory[Tap] = RefHistory[Tap-1];
                RefHistory[0] = SData;
            end
            if (MValid && MReady) begin
                if (Head == Tail || longint'(MRaw) !== ExpectedRaw[Head] ||
                    longint'(MData) != ExpectedValue[Head] || MSaturated !== ExpectedSat[Head])
                    $fatal(1,"manual %0d sample=%0d raw=%0d expected=%0d output=%0d expected=%0d",
                           TotalTaps,Head,MRaw,ExpectedRaw[Head],MData,ExpectedValue[Head]);
                if (Throughput && Cycles - InputTime[Head] != 12)
                    $fatal(1,"manual latency not twelve cycles");
                Head++;
            end
            if (Throughput) begin
                if (MValid && MReady) Started = 1;
                if (Started) begin
                    ThroughputCycles++;
                    if (!(MValid && MReady)) $fatal(1,"manual throughput gap");
                    ThroughputSamples++;
                    if (ThroughputSamples == 160) begin
                        Throughput = 0;
                        $display("PERF_FIR_MANUAL taps=%0d samples=160 cycles=%0d latency=12",TotalTaps,ThroughputCycles);
                    end
                end
            end
        end
    end

    task automatic WriteCoefficient(input logic [2:0] Segment, input logic [5:0] Index,
                                    input logic signed [15:0] Value);
        @(negedge Clk); CoeffSegment = Segment; CoeffIndex = Index; CoeffData = Value; CoeffValid = 1;
        do @(posedge Clk); while (!CoeffReady);
        @(negedge Clk); CoeffValid = 0;
    endtask
    task automatic Load(input int Kind);
        int                       Offset, Count;
        logic signed       [15:0] Value;
        Offset = 0;
        for (int Segment = 0; Segment < 5; Segment++) begin
            Count = Segment < 2 ? 10 : Segment == 2 ? 20 : Segment == 3 ? 40 : 2;
            if (Mask[Segment]) begin
                for (int Tap = 0; Tap < Count; Tap++) begin
                    if (Kind == 0) Value = TotalTaps == 1 ? 16'sh7fff : 16'(32768 / TotalTaps);
                    else if (Kind == 1) Value = 16'(int'(RandomState[15:0]) % 2048 - 1024);
                    else if (Kind == 2) Value = Tap[0] ? 16'sh8000 : 16'sh7fff;
                    else Value = Offset+Tap == TotalTaps-1 ? 16'sh7fff : 16'sd0;
                    WriteCoefficient(3'(Segment),6'(Tap),Value);
                    RefCoefficients[Offset+Tap] = Value;
                end
                Offset += Count;
            end
        end
        if (!Configured) $fatal(1,"manual coefficient mask incomplete");
    endtask
    task automatic Send(input int Count, input int Kind);
        @(negedge Clk); SValid = 1;
        for (int Sample = 0; Sample < Count; Sample++) begin
            if (Kind == 0) SData = Sample == 0 ? 16'sh7fff : 16'sd0;
            else if (Kind == 1) SData = Sample % 16 < 8 ? 16'sd12000 : -16'sd12000;
            else if (Kind == 2) SData = Sample[0] ? 16'sh8000 : 16'sh7fff;
            else SData = 16'(RandomState);
            if (Kind == 3 && RandomState[4:2] == 0) begin
                SValid = 0; repeat (2) @(negedge Clk); SValid = 1;
            end
            do @(posedge Clk); while (!SReady);
            @(negedge Clk);
        end
        SValid = 0;
    endtask
    task automatic Drain;
        int                       Guard;
        for (Guard = 0; Guard < 10000; Guard++) begin @(negedge Clk); if (!Busy) break; end
        if (Guard == 10000 || Head != Tail) $fatal(1,"manual %0d drain",TotalTaps);
    endtask
    task automatic ClearHistory;
        @(negedge Clk); Run = 0; StateClearValid = 1;
        do @(posedge Clk); while (!StateClearReady);
        @(negedge Clk); StateClearValid = 0;
    endtask

    initial begin
        Done = 0;
        repeat (4) @(negedge Clk); ResetN = 1;
        WriteCoefficient(7,0,1);
        if (!ConfigError || Configured) $fatal(1,"invalid segment not rejected");
        ClearStatus = 1; @(negedge Clk); ClearStatus = 0;
        Load(3);
        @(negedge Clk); Run = 1;
        Send(2*TotalTaps+3,0); Drain();
        @(negedge Clk); Run = 0; Load(0); ClearHistory();
        @(negedge Clk); Run = 1;
        Throughput = 1;
        Send(160,1); Drain();
        ReadyMode = 1;
        Send(517,3); Drain();
        @(negedge Clk); Run = 0; Load(2);
        @(negedge Clk); Run = 1;
        Send(133,2); Drain();
        @(negedge Clk); Run = 0; Load(1); ClearHistory();
        @(negedge Clk); Run = 1;
        Send(109,3); Drain();
        ReadyMode = 2;
        Send(3,3);
        while (!MValid) @(negedge Clk);
        Run = 0; CoeffValid = 1; StateClearValid = 1;
        repeat (8) begin
            @(negedge Clk);
            if (CoeffReady || StateClearReady || !Busy) $fatal(1,"manual accepted blocked reconfiguration");
        end
        CoeffValid = 0; StateClearValid = 0;
        if (Stalls == 0) $fatal(1,"no manual output backpressure observed");
        ResetN = 0;
        repeat (3) @(negedge Clk); ResetN = 1; ReadyMode = 0;
        repeat (3) begin @(negedge Clk); if (Busy || MValid || Configured) $fatal(1,"manual reset state"); end
        Load(1);
        @(negedge Clk); Run = 1;
        Send(97,3); Drain();
        $display("PASS FIR_MANUAL taps=%0d mask=%05b independent serial convolution matched",TotalTaps,Mask);
        Done = 1;
    end
endmodule
/* verilator lint_on DECLFILENAME */
module TbFirManual;
    logic                     Clk = 0;
    logic              [7:0]  Done;
    always #5 Clk = ~Clk;
    FirManualCase #(.Mask(5'b11111)) U82 (.Clk(Clk),.Done(Done[0]));
    FirManualCase #(.Mask(5'b01100)) U60 (.Clk(Clk),.Done(Done[1]));
    FirManualCase #(.Mask(5'b01101)) U70 (.Clk(Clk),.Done(Done[2]));
    FirManualCase #(.Mask(5'b00011)) U20 (.Clk(Clk),.Done(Done[3]));
    FirManualCase #(.Mask(5'b10000)) U2  (.Clk(Clk),.Done(Done[4]));
    FirManualCase #(.Mask(5'b00001)) U10 (.Clk(Clk),.Done(Done[5]));
    FirManualCase #(.Mask(5'b01000)) U40 (.Clk(Clk),.Done(Done[6]));
    FirManualCase #(.Mask(5'b01111)) U80 (.Clk(Clk),.Done(Done[7]));
    initial begin wait (&Done); $display("PASS FIR_MANUAL all manual combinations"); $finish; end
    initial begin repeat (50000) @(posedge Clk); $fatal(1,"manual timeout"); end
endmodule
`default_nettype wire
