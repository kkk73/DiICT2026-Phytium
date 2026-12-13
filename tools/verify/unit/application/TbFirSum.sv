`timescale 1ns/1ps
`default_nettype none
module TbFirSum;
    logic               Clk = 0, ResetN = 0;
    logic               SValid = 0, SReady, MValid, MReady = 1, Busy;
    logic signed [39:0] SData [0:4];
    logic signed [42:0] MData;
    longint signed Expected [0:1023];
    int                 InputTime [0:1023];
    int                 Head = 0, Tail = 0, ClockCount = 0, Mode = 0;
    logic        [31:0] RandomState = 32'h1024_5543;
    bit                 Hold = 0;
    logic signed [42:0] HeldData;
    FirSum Dut (.PartialData(SData), .*);
    always #5 Clk = ~Clk;
    always @(negedge Clk) MReady = Mode == 0 || (Mode == 1 && ClockCount % 7 < 4);
    always @(posedge Clk) begin
        ClockCount++;
        if (!ResetN) begin Head = 0; Tail = 0; Hold = 0; end
        else begin
            if (Hold && (!MValid || MData !== HeldData)) $fatal(1,"sum changed during backpressure");
            Hold = MValid && !MReady; HeldData = MData;
            if (SValid && SReady) begin
                longint signed Acc;
                Acc = 0;
                for (int Lane = 0; Lane < 5; Lane++) Acc += longint'(SData[Lane]);
                Expected[Tail] = Acc; InputTime[Tail] = ClockCount; Tail++;
            end
            if (MValid && MReady) begin
                if (Head == Tail || longint'(MData) !== Expected[Head]) $fatal(1,"sum arithmetic mismatch");
                if (Mode == 0 && ClockCount - InputTime[Head] != 3) $fatal(1,"sum latency");
                Head++;
            end
        end
    end
    task automatic Send(input int Kind);
        @(negedge Clk); SValid = 1;
        for (int Lane = 0; Lane < 5; Lane++) begin
            RandomState = {RandomState[30:0],RandomState[31]^RandomState[21]^RandomState[1]^RandomState[0]};
            if (Kind == 0) SData[Lane] = 40'sh7f_ffff_ffff;
            else if (Kind == 1) SData[Lane] = 40'sh80_0000_0000;
            else SData[Lane] = $signed({RandomState,8'(Lane*29)});
        end
        do @(posedge Clk); while (!SReady);
        @(negedge Clk); SValid = 0;
    endtask
    task automatic Drain;
        int                 Guard;
        for (Guard = 0; Guard < 1000; Guard++) begin
            @(negedge Clk); if (!Busy) break;
        end
        if (Guard == 1000 || Head != Tail) $fatal(1,"sum drain failed");
    endtask
    initial begin
        for (int Lane = 0; Lane < 5; Lane++) SData[Lane] = 0;
        repeat (4) @(negedge Clk); ResetN = 1;
        Send(0); Send(1); Drain();
        Mode = 1;
        repeat (301) Send(2);
        Drain();
        Mode = 2; Send(0);
        while (!MValid) @(negedge Clk);
        repeat (9) @(negedge Clk);
        ResetN = 0; repeat (3) @(negedge Clk);
        ResetN = 1; Mode = 0;
        repeat (5) begin @(negedge Clk); if (MValid) $fatal(1,"sum reset leaked data"); end
        Send(1); Send(0); Drain();
        $display("PASS FIR_SUM full-range signs, backpressure, latency and reset");
        $finish;
    end
    initial begin repeat (10000) @(posedge Clk); $fatal(1,"sum timeout"); end
endmodule
`default_nettype wire
