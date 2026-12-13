`timescale 1ns/1ps
`default_nettype none

module TbDmaPerf;
    logic              ACLK = 1'b0;
    logic              ARESETn = 1'b0;
    logic              ClearGlobal = 1'b0;
    logic              WaitEvt = 1'b0;
    logic              ReadEvt = 1'b0;
    logic              WriteEvt = 1'b0;
    logic       [4:0]  WriteBeats = 5'd0;
    logic              PayloadEvt = 1'b0;
    logic       [8:0]  PayloadBytes = 9'd0;
    logic       [31:0] TotalPayload, TotalReadBeats;
    logic       [31:0] TotalWriteBeats, TotalWaitCycles;
    logic       [127:0] PreviousExpected = '0;

    DmaPerfCounter Dut (.*);
    always #5 ACLK = ~ACLK;

    task automatic CheckTotals(
        input logic [31:0] Payload,
        input logic [31:0] Reads,
        input logic [31:0] Writes,
        input logic [31:0] Waits
    );
        if ({TotalPayload, TotalReadBeats, TotalWriteBeats, TotalWaitCycles} !==
            PreviousExpected)
            $fatal(1, "DMA global counters mismatch got=%0d/%0d/%0d/%0d expected=%0d/%0d/%0d/%0d",
                   TotalPayload, TotalReadBeats, TotalWriteBeats, TotalWaitCycles,
                   PreviousExpected[127:96], PreviousExpected[95:64],
                   PreviousExpected[63:32], PreviousExpected[31:0]);
        PreviousExpected = {Payload, Reads, Writes, Waits};
    endtask

    initial begin
        repeat (2) @(negedge ACLK);
        CheckTotals(0, 0, 0, 0);
        ARESETn = 1'b1;

        // Normalized scalar-source events may overlap in one cycle.
        ReadEvt = 1'b1;
        WriteEvt = 1'b1;
        WriteBeats = 5'd1;
        PayloadEvt = 1'b1;
        PayloadBytes = 9'd4;
        WaitEvt = 1'b1;
        @(negedge ACLK);
        CheckTotals(4, 1, 1, 1);

        ReadEvt = 1'b0;
        WriteEvt = 1'b0;
        PayloadEvt = 1'b0;
        WaitEvt = 1'b0;
        ReadEvt = 1'b1;
        WriteEvt = 1'b1;
        WriteBeats = 5'd3;
        PayloadEvt = 1'b1;
        PayloadBytes = 9'd12;
        @(negedge ACLK);
        CheckTotals(16, 2, 4, 1);

        WriteBeats = 5'd2;
        PayloadBytes = 9'd8;
        @(negedge ACLK);
        CheckTotals(24, 3, 6, 1);

        // Preserve legacy NBA priority: each event on a clear edge wins with
        // its old counter value rather than the just-cleared value.
        ClearGlobal = 1'b1;
        WaitEvt = 1'b1;
        WriteBeats = 5'd1;
        PayloadBytes = 9'd2;
        @(negedge ACLK);
        CheckTotals(26, 4, 7, 2);

        // A clear cycle without events resets every retained global counter.
        WaitEvt = 1'b0;
        ReadEvt = 1'b0;
        WriteEvt = 1'b0;
        PayloadEvt = 1'b0;
        @(negedge ACLK);
        CheckTotals(0, 0, 0, 0);

        ClearGlobal = 1'b0;
        @(negedge ACLK);
        CheckTotals(0, 0, 0, 0);
        ARESETn = 1'b0;
        #1;
        CheckTotals(0, 0, 0, 0);
        $display("PASS: dma_perf_counter events/global-clear-priority/reset");
        $finish;
    end
endmodule

`default_nettype wire
