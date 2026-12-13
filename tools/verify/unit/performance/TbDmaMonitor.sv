`timescale 1ns/1ps
`default_nettype none
/* verilator lint_off SYNCASYNCNET */
module TbDmaMonitor;
    logic Clk = 0, ResetN = 0, Clear = 0, Active = 0;
    logic [20:0] Flags = 0;
    logic [31:0] Count [0:20], Disabled [0:20];
    logic [31:0] Payload, Reads, Writes, Waits;
    logic [31:0] OffPayload, OffReads, OffWrites, OffWaits;
    logic [31:0] Expected [0:20];
    logic SavedActive = 0, SavedClear = 0;
    logic [20:0] SavedFlags = 0;
    logic [31:0] Random = 32'h5eed1040;
    always #5 Clk = ~Clk;

    DmaMonitor Dut (
        .Clk, .ResetN, .Clear, .Active, .EventFlags(Flags),
        .ReadEvent(Active && Flags[3]), .WriteEvent(Active && Flags[6]),
        .WriteBeats(5'd1), .PayloadEvent(Active && Flags[6]), .PayloadBytes(9'd4),
        .Count, .TotalPayload(Payload), .TotalReadBeats(Reads),
        .TotalWriteBeats(Writes), .TotalWaitCycles(Waits)
    );
    DmaMonitor #(.Enable(0)) Off (
        .Clk, .ResetN, .Clear, .Active, .EventFlags(Flags),
        .ReadEvent(Active && Flags[3]), .WriteEvent(Active && Flags[6]),
        .WriteBeats(5'd1), .PayloadEvent(Active && Flags[6]), .PayloadBytes(9'd4),
        .Count(Disabled), .TotalPayload(OffPayload), .TotalReadBeats(OffReads),
        .TotalWriteBeats(OffWrites), .TotalWaitCycles(OffWaits)
    );

    task automatic Step;
        if (SavedClear) begin
            for (int Index=0; Index<21; Index++) Expected[Index]=0;
        end else if (SavedActive) begin
            Expected[0]++;
            for (int Index=1; Index<21; Index++) if (SavedFlags[Index]) Expected[Index]++;
        end
        SavedActive=Active; SavedClear=Clear; SavedFlags=Flags;
        @(negedge Clk);
        for (int Index=0; Index<21; Index++) begin
            assert (Count[Index] == Expected[Index]) else $fatal(1,"monitor count %0d mismatch",Index);
            assert (Disabled[Index] == 0) else $fatal(1,"disabled monitor changed");
        end
        assert ((OffPayload | OffReads | OffWrites | OffWaits) == 0);
    endtask

    initial begin
        for (int Index=0; Index<21; Index++) Expected[Index]=0;
        repeat(2) @(negedge Clk);
        ResetN=1;
        for (int Trial=0; Trial<500; Trial++) begin
            Random={Random[30:0],Random[31]^Random[21]^Random[1]^Random[0]};
            Active=Random[0]; Flags=Random[21:1]; Clear=(Trial==25 || Trial==210);
            Step();
        end
        Active=0; Flags=0; Clear=0; Step(); Step(); Step();
        assert (Payload != 0 && Reads != 0 && Writes != 0 && Waits != 0);
        assert (Payload == Writes*4) else $fatal(1,"committed payload total mismatch");
        Clear=1; Step(); Clear=0; Step(); Step();
        assert ((Payload | Reads | Writes | Waits) == 0);
        $display("PASS DMA common monitor: overlaps, active gaps, clear and disabled counters");
        $finish;
    end
endmodule
`default_nettype wire
