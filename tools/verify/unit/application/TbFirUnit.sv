`timescale 1ns/1ps
`default_nettype none
/* verilator lint_off DECLFILENAME */
module FirUnitCase #(
    parameter int unsigned Taps = 10
) (
    input logic         Clk,
    output logic        Done
);
    logic               ResetN = 1'b0;
    logic               Run = 1'b0;
    logic               SValid = 1'b0, SReady;
    logic signed [15:0] SData = 16'sd0;
    logic               MValid, MReady = 1'b1;
    logic signed [39:0] MData;
    logic signed [15:0] DelayData;
    logic               CoeffValid = 1'b0, CoeffReady;
    logic        [5:0]  CoeffIndex = 0;
    logic signed [15:0] CoeffData = 0;
    logic               StateClearValid = 0, StateClearReady;
    logic               ClearStatus = 0, Configured, ConfigError, Busy;
    int                 ReadyMode = 0;
    logic        [31:0] RandomState = 32'h8123_4567 + Taps;
    logic signed [15:0] RefHistory [0:Taps-1];
    logic signed [15:0] RefCoeff [0:Taps-1];
    longint signed Expected [0:4095];
    int                 InputTime [0:4095];
    int                 Head = 0, Tail = 0, ClockCount = 0;
    int                 Accepted = 0, Produced = 0, Stalls = 0;
    bit                 Hold = 0, Throughput = 0;
    bit                 Started = 0;
    logic signed [39:0] HeldData;
    logic signed [15:0] HeldDelay;
    int                 ThroughputOutputs = 0, ThroughputCycles = 0;

    FirUnit #(.TapCount(Taps)) Dut (.SampleData(SData), .*);

    function automatic logic [31:0] NextRandom(input logic [31:0] Value);
        return {Value[30:0], Value[31] ^ Value[21] ^ Value[1] ^ Value[0]};
    endfunction

    always @(negedge Clk) begin
        RandomState = NextRandom(RandomState);
        if (ReadyMode == 0) MReady = 1'b1;
        else if (ReadyMode == 1) MReady = RandomState[0] || RandomState[3];
        else MReady = 1'b0;
    end

    always @(posedge Clk) begin
        ClockCount++;
        if (!ResetN) begin
            Head = 0; Tail = 0; Hold = 0;
            Accepted = 0; Produced = 0; Stalls = 0;
            Started = 0;
            for (int Tap = 0; Tap < Taps; Tap++) begin
                RefHistory[Tap] = 0;
                RefCoeff[Tap] = 0;
            end
        end else begin
            if (Hold && (!MValid || MData !== HeldData || DelayData !== HeldDelay))
                $fatal(1,"unit %0d changed blocked output/history",Taps);
            Hold = MValid && !MReady;
            HeldData = MData;
            HeldDelay = DelayData;
            if (Hold) Stalls++;
            if ((Run || Busy) && (CoeffReady || StateClearReady))
                $fatal(1,"unit %0d configuration accepted while running or busy",Taps);
            if (CoeffValid && CoeffReady && int'(CoeffIndex) < int'(Taps))
                RefCoeff[int'(CoeffIndex)] = CoeffData;
            if (StateClearValid && StateClearReady) begin
                if (Head != Tail) $fatal(1,"clear before drain");
                for (int Tap = 0; Tap < Taps; Tap++) RefHistory[Tap] = 0;
            end
            if (SValid && SReady) begin
                longint signed Acc;
                if (DelayData !== RefHistory[Taps-1])
                    $fatal(1,"raw-delay mismatch taps=%0d",Taps);
                Acc = longint'(SData) * longint'(RefCoeff[0]);
                for (int Tap = 1; Tap < Taps; Tap++)
                    Acc += longint'(RefHistory[Tap-1]) * longint'(RefCoeff[Tap]);
                Expected[Tail] = Acc;
                InputTime[Tail] = ClockCount;
                Tail++; Accepted++;
                for (int Tap = Taps-1; Tap > 0; Tap--)
                    RefHistory[Tap] = RefHistory[Tap-1];
                RefHistory[0] = SData;
            end
            if (MValid && MReady) begin
                if (Head == Tail || longint'(MData) !== Expected[Head])
                    $fatal(1,"unit %0d output %0d got=%0d expected=%0d",Taps,Head,MData,Expected[Head]);
                if (Throughput && ClockCount - InputTime[Head] != 8)
                    $fatal(1,"unit %0d latency changed",Taps);
                Head++; Produced++;
            end
            if (Throughput) begin
                if (MValid && MReady) Started = 1;
                if (Started) begin
                    ThroughputCycles++;
                    if (!(MValid && MReady)) $fatal(1,"unit %0d throughput gap",Taps);
                    ThroughputOutputs++;
                    if (ThroughputOutputs == 128) begin
                        Throughput = 0;
                        $display("PERF_FIR_UNIT taps=%0d samples=128 cycles=%0d latency=8",Taps,ThroughputCycles);
                    end
                end
            end
        end
    end

    task automatic WriteCoefficient(input logic [5:0] Index, input logic signed [15:0] Value);
        @(negedge Clk);
        CoeffIndex = Index; CoeffData = Value; CoeffValid = 1;
        do @(posedge Clk); while (!CoeffReady);
        @(negedge Clk); CoeffValid = 0;
    endtask

    task automatic Load(input int Kind);
        for (int Tap = 0; Tap < Taps; Tap++) begin
            if (Kind == 0) WriteCoefficient(6'(Tap), Tap == Taps-1 ? 16'sh7fff : 16'sd0);
            else if (Kind == 1) WriteCoefficient(6'(Tap), (Taps == 1 || Tap[0]) ? 16'sh8000 : 16'sh7fff);
            else WriteCoefficient(6'(Tap), 16'(RandomState));
        end
    endtask

    task automatic Send(input int Count, input int Kind);
        @(negedge Clk); SValid = 1;
        for (int Sample = 0; Sample < Count; Sample++) begin
            if (Kind == 0) SData = Sample == 0 ? 16'sh7fff : 16'sd0;
            else if (Kind == 1) SData = Sample[0] ? 16'sh8000 : 16'sh7fff;
            else if (Kind == 2) SData = 16'sh8000;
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
        int                 Guard;
        for (Guard = 0; Guard < 10000; Guard++) begin
            @(negedge Clk);
            if (!Busy) break;
        end
        if (Guard == 10000 || Head != Tail) $fatal(1,"unit %0d drain failed",Taps);
    endtask

    task automatic ClearHistory;
        @(negedge Clk); Run = 0; StateClearValid = 1;
        CoeffValid = 1; CoeffIndex = 0; CoeffData = 16'sd7;
        do @(posedge Clk); while (!StateClearReady);
        if (CoeffReady) $fatal(1,"clear did not take priority over coefficient write");
        @(negedge Clk); StateClearValid = 0; CoeffValid = 0;
        if (DelayData !== 0 || !Configured) $fatal(1,"clear lost coefficients/history not zero");
    endtask

    initial begin
        Done = 0;
        repeat (4) @(negedge Clk); ResetN = 1;
        Run = 1; SValid = 1;
        repeat (3) begin @(negedge Clk); if (SReady || MValid) $fatal(1,"unconfigured unit ran"); end
        SValid = 0; Run = 0;
        WriteCoefficient(63,16'sd1);
        if (!ConfigError || Configured) $fatal(1,"invalid coefficient not reported");
        ClearStatus = 1; @(negedge Clk); ClearStatus = 0;
        Load(0);
        if (!Configured) $fatal(1,"unit not configured");
        @(negedge Clk); Run = 1;
        Send(96,0); Drain();
        // Stop is not an implicit history clear; new coefficients must see
        // the same history when the stream resumes.
        @(negedge Clk); Run = 0; Load(1);
        ClearHistory();
        @(negedge Clk); Run = 1;
        Throughput = 1; Started = 0;
        Send(128,1); Drain();
        if (ThroughputCycles != 128) $fatal(1,"throughput record incomplete");
        ReadyMode = 1;
        Send(513,3); Drain();
        @(negedge Clk); Run = 0; Load(2);
        @(negedge Clk); Run = 1;
        Send(75,3); Drain();
        @(negedge Clk); Run = 0; ClearHistory();
        @(negedge Clk); Run = 1;
        Send(89,2); Drain();
        // Refuse reconfiguration while an old result is blocked.
        ReadyMode = 2;
        Send(4,3);
        while (!MValid) @(negedge Clk);
        Run = 0; CoeffValid = 1; CoeffIndex = 0; CoeffData = 16'sd3;
        StateClearValid = 1;
        repeat (8) begin
            @(negedge Clk);
            if (CoeffReady || StateClearReady || !Busy) $fatal(1,"blocked unit accepted config");
        end
        CoeffValid = 0; StateClearValid = 0;
        ReadyMode = 0; Drain();
        // A reset drops unfinished work; old unreset arithmetic must not leak.
        @(negedge Clk); Run = 1; ReadyMode = 2;
        Send(3,3);
        while (!MValid) @(negedge Clk);
        ResetN = 0; Run = 0;
        repeat (3) @(negedge Clk);
        ResetN = 1; ReadyMode = 0;
        repeat (3) begin @(negedge Clk); if (MValid || Busy || Configured) $fatal(1,"reset leaked state"); end
        Load(2);
        @(negedge Clk); Run = 1;
        Send(97,3); Drain();
        if (Accepted != Produced) $fatal(1,"sample loss");
        $display("PASS FIR_UNIT taps=%0d checked final_epoch=%0d samples",Taps,Produced);
        Done = 1;
    end
endmodule
/* verilator lint_on DECLFILENAME */

module TbFirUnit;
    logic               Clk = 0;
    logic        [4:0]  Done;
    always #5 Clk = ~Clk;
    FirUnitCase #(.Taps(2)) U2 (.Clk(Clk),.Done(Done[4]));
    FirUnitCase #(.Taps(1))  U1  (.Clk(Clk),.Done(Done[0]));
    FirUnitCase #(.Taps(10)) U10 (.Clk(Clk),.Done(Done[1]));
    FirUnitCase #(.Taps(20)) U20 (.Clk(Clk),.Done(Done[2]));
    FirUnitCase #(.Taps(40)) U40 (.Clk(Clk),.Done(Done[3]));
    initial begin
        wait (&Done);
        $display("PASS FIR_UNIT all supported tap counts");
        $finish;
    end
    initial begin
        repeat (50000) @(posedge Clk);
        $fatal(1,"FIR unit timeout");
    end
endmodule
`default_nettype wire
