`timescale 1ns/1ps
`default_nettype none
module TbFrameFifo;
    logic SClk = 0, MClk = 0, SResetN = 0, MResetN = 0;
    logic ReverseRatio = 0;
    always begin
        if (ReverseRatio) #4; else #7;
        SClk = !SClk;
    end
    always begin
        if (ReverseRatio) #7; else #4;
        MClk = !MClk;
    end
    logic SValid = 0, SReady, MValid, MReady = 0;
    logic [175:0] SData, MData;
    int Sent = 0, Received = 0;
    logic [175:0] Expected [0:4095];
    logic Hold = 0;
    logic [175:0] HoldData;
    FrameFifo Dut (.*);
    always @(posedge SClk) begin
        if (SResetN && SValid && SReady) begin
            Expected[Sent] = SData;
            Sent++;
        end
    end
    always @(posedge MClk) begin
        if (MResetN) begin
            if (Hold && (!MValid || MData !== HoldData)) $fatal(1, "CDC FIFO changed blocked data");
            Hold = MValid && !MReady;
            HoldData = MData;
            if (MValid && MReady) begin
                if (Received >= Sent || MData !== Expected[Received]) $fatal(1, "CDC FIFO order mismatch");
                Received++;
            end
        end else Hold = 0;
    end
    initial begin
        repeat (8) @(negedge SClk);
        SResetN = 1; MResetN = 1;
        for (int Cycle = 0; Cycle < 10000; Cycle++) begin
            @(negedge SClk);
            if (!SValid || SReady) begin
                SValid = Sent < 3000 && ($urandom_range(0, 3) != 0);
                SData = {32'(Sent), $urandom, $urandom, $urandom, $urandom, 16'($urandom)};
            end
            MReady = Cycle > 100 && ($urandom_range(0, 3) == 0);
        end
        @(negedge SClk); SValid = 0; MReady = 1;
        wait (Received == Sent);
        repeat (20) @(negedge MClk);
        if (MValid || Sent < 1000) $fatal(1, "CDC FIFO coverage incomplete");
        if (Sent != 3000 || Received != 3000) $fatal(1, "First clock ratio incomplete");

        // 留下八组未读数据再复位；两侧复位后不能发出旧组。
        @(negedge MClk); MReady = 0;
        @(negedge SClk); SValid = 1;
        SData = 176'h1234;
        wait (Sent == 3008);
        @(negedge SClk); SValid = 0;
        SResetN = 0; MResetN = 0;
        repeat (8) @(negedge SClk);
        Sent = 0; Received = 0;
        ReverseRatio = 1;
        SResetN = 1; MResetN = 1;
        repeat (10) @(negedge MClk);
        if (MValid) $fatal(1, "FIFO retained old groups after reset");
        for (int Cycle = 0; Cycle < 10000; Cycle++) begin
            @(negedge SClk);
            if (!SValid || SReady) begin
                SValid = Sent < 1000 && ($urandom_range(0, 3) != 0);
                SData = {32'(Sent), $urandom, $urandom, $urandom, $urandom, 16'($urandom)};
            end
            MReady = Cycle > 100 && ($urandom_range(0, 3) == 0);
        end
        @(negedge SClk); SValid = 0; MReady = 1;
        wait (Received == Sent);
        repeat (20) @(negedge MClk);
        if (MValid || Sent != 1000) $fatal(1, "Second clock ratio incomplete");
        $display("PASS FRAME_FIFO frames=4000 two reversed clock ratios, full, wrap, holds, reset with queued data and drain");
        $finish;
    end
    initial begin #500000; $fatal(1, "CDC FIFO test timeout"); end
endmodule
`default_nettype wire
