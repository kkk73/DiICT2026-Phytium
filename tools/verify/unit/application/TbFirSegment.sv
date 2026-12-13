`timescale 1ns/1ps
`default_nettype none
/* verilator lint_off DECLFILENAME */
module FirSegmentCase #(
    parameter int Taps = 10
) (input logic Clk, output logic Done);
    logic ResetN = 0, LoadValid = 0, SValid = 0, SReady, SActive = 0;
    logic [5:0] LoadIndex = 0;
    logic signed [15:0] LoadSamples [0:3], LoadCoefficients [0:3];
    logic MValid, MReady = 1, Busy;
    logic signed [39:0] MData;
    logic [31:0] RandomState = 32'h1632_59ad;
    longint signed Expected;
    int Cycles = 0, Start;
    FirSegment #(.TapCount(Taps)) Dut (.*);
    always @(posedge Clk) begin
        Cycles++;
        RandomState = {RandomState[30:0],RandomState[31]^RandomState[21]^RandomState[1]^RandomState[0]};
    end
    initial begin
        Done = 0;
        repeat (4) @(negedge Clk); ResetN = 1;
        for (int Job = 0; Job < 256; Job++) begin
            Expected = 0;
            for (int Index = 0; Index < Taps; Index += 4) begin
                @(negedge Clk); LoadValid = 1; LoadIndex = 6'(Index);
                for (int Lane = 0; Lane < 4; Lane++) begin
                    LoadSamples[Lane] = Job % 3 == 0 ? 16'sh8000 : 16'(int'(RandomState)+Lane*79);
                    LoadCoefficients[Lane] = Job % 7 == 0 ? 16'sh8000 : 16'(int'(RandomState)^Lane*217);
                    if (Index+Lane < Taps) Expected += longint'(LoadSamples[Lane])*longint'(LoadCoefficients[Lane]);
                end
            end
            @(negedge Clk); LoadValid = 0; SValid = 1; SActive = Job % 11 != 0;
            if (!SActive) Expected = 0;
            Start = Cycles;
            @(posedge Clk); if (!SReady) $fatal(1,"segment not ready");
            @(negedge Clk); SValid = 0; MReady = Job % 13 != 0;
            while (!MValid) @(negedge Clk);
            if (MData !== 40'(Expected) || Cycles-Start != 1+$clog2(Taps)) $fatal(1,"segment dot product/latency taps=%0d got=%0d expected=%0d",Taps,MData,Expected);
            if (!MReady) begin
                repeat (5) begin
                    @(negedge Clk);
                    if (!MValid || MData !== 40'(Expected)) $fatal(1,"segment stalled result changed");
                end
                MReady = 1;
            end
            @(negedge Clk);
            while (Busy) @(negedge Clk);
            if (Job == 127) begin
                ResetN = 0; repeat (3) @(negedge Clk); ResetN = 1;
            end
        end
        $display("PASS FIR_SEGMENT taps=%0d samples=256 latency=%0d original arithmetic, inactive, stall and reset",Taps,1+$clog2(Taps));
        Done = 1;
    end
endmodule
/* verilator lint_on DECLFILENAME */
module TbFirSegment;
    logic Clk = 0;
    logic [4:0] Done;
    always #5 Clk = ~Clk;
    FirSegmentCase #(.Taps(1)) U1 (.Clk,.Done(Done[0]));
    FirSegmentCase #(.Taps(2)) U2 (.Clk,.Done(Done[4]));
    FirSegmentCase #(.Taps(10)) U10 (.Clk,.Done(Done[1]));
    FirSegmentCase #(.Taps(20)) U20 (.Clk,.Done(Done[2]));
    FirSegmentCase #(.Taps(40)) U40 (.Clk,.Done(Done[3]));
    initial begin wait (&Done); $display("PASS FIR_SEGMENT all cases"); $finish; end
    initial begin repeat (20000) @(posedge Clk); $fatal(1,"segment timeout"); end
endmodule
`default_nettype wire
