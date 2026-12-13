`timescale 1ns/1ps
`default_nettype none

// Standalone counter regression: no FIR arithmetic or AXI endpoint required.
module TbFirPerf;
    logic              Clk = 1'b0;
    logic              ResetN = 1'b0;
    logic              ClearStatus = 1'b0;
    logic              AcceptedEvent = 1'b0;
    logic              ProducedEvent = 1'b0;
    logic              ActiveEvent = 1'b0;
    logic              OutputStallEvent = 1'b0;
    logic              SaturationEvent = 1'b0;
    logic       [31:0] AcceptedCount;
    logic       [31:0] ProducedCount;
    logic       [31:0] ActiveCycles;
    logic       [31:0] OutputStallCycles;
    logic       [31:0] SaturationCount;

    FirPerfCounter Dut (.*);

    always #5 Clk = ~Clk;

    task automatic CheckValues(
        input logic [31:0] Accepted,
        input logic [31:0] Produced,
        input logic [31:0] Active,
        input logic [31:0] Stalled,
        input logic [31:0] Saturated
    );
        if ({AcceptedCount, ProducedCount, ActiveCycles,
             OutputStallCycles, SaturationCount} !==
            {Accepted, Produced, Active, Stalled, Saturated})
            $fatal(1, "FIR counter mismatch: got %0d/%0d/%0d/%0d/%0d expected %0d/%0d/%0d/%0d/%0d",
                   AcceptedCount, ProducedCount, ActiveCycles,
                   OutputStallCycles, SaturationCount,
                   Accepted, Produced, Active, Stalled, Saturated);
    endtask

    initial begin
        repeat (2) @(negedge Clk);
        CheckValues(0, 0, 0, 0, 0);
        ResetN = 1'b1;

        AcceptedEvent = 1'b1;
        ProducedEvent = 1'b1;
        ActiveEvent = 1'b1;
        SaturationEvent = 1'b1;
        @(negedge Clk);
        CheckValues(1, 1, 1, 0, 1);

        ProducedEvent = 1'b0;
        SaturationEvent = 1'b0;
        OutputStallEvent = 1'b1;
        @(negedge Clk);
        CheckValues(2, 1, 2, 1, 1);

        // Clear wins over every asserted event on the same edge.
        ClearStatus = 1'b1;
        ProducedEvent = 1'b1;
        SaturationEvent = 1'b1;
        @(negedge Clk);
        CheckValues(0, 0, 0, 0, 0);

        ClearStatus = 1'b0;
        AcceptedEvent = 1'b0;
        ProducedEvent = 1'b0;
        ActiveEvent = 1'b0;
        OutputStallEvent = 1'b0;
        SaturationEvent = 1'b0;
        @(negedge Clk);
        CheckValues(0, 0, 0, 0, 0);

        ResetN = 1'b0;
        #1;
        CheckValues(0, 0, 0, 0, 0);
        $display("PASS: fir_perf_counter reset/events/clear priority");
        $finish;
    end
endmodule

`default_nettype wire
