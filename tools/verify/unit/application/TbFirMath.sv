`timescale 1ns/1ps
`default_nettype none
module TbFirMath;
    logic Clk = 0, ResetN = 0, SValid = 0, SReady, SActive = 1;
    logic signed [15:0] Samples [0:9], Coefficients [0:9];
    logic MValid, MReady = 1, Busy;
    logic signed [39:0] MData;
    longint signed Expected [0:1023];
    int Head = 0, Tail = 0, Cycles = 0;
    logic [31:0] RandomState = 32'h1245_3456;
    bit Hold = 0;
    logic signed [39:0] HeldData;
    always #5 Clk = ~Clk;
    FirMath Dut (.*);
    always @(negedge Clk) MReady = Cycles % 9 != 0;
    always @(posedge Clk) begin
        Cycles++;
        if (ResetN) begin
            if (Hold && (!MValid || MData !== HeldData)) $fatal(1,"math blocked output changed");
            Hold = MValid && !MReady; HeldData = MData;
            if (SValid && SReady) begin
                longint signed Sum;
                Sum = 0;
                if (SActive)
                    for (int Tap = 0; Tap < 10; Tap++) Sum += longint'(Samples[Tap])*longint'(Coefficients[Tap]);
                Expected[Tail] = Sum; Tail++;
            end
            if (MValid && MReady) begin
                if (Head == Tail || longint'(MData) !== Expected[Head]) $fatal(1,"math mismatch");
                Head++;
            end
        end
    end
    initial begin
        logic signed [39:0] ProductHeld, SumHeld, OutputHeld, TailHeld;
        repeat (3) @(negedge Clk); ResetN = 1;
        for (int Job = 0; Job < 401; Job++) begin
            @(negedge Clk);
            RandomState = {RandomState[30:0],RandomState[31]^RandomState[21]^RandomState[1]^RandomState[0]};
            SValid = Job % 7 != 0; SActive = Job % 5 != 0;
            for (int Tap = 0; Tap < 10; Tap++) begin
                Samples[Tap] = 16'(Job*901+Tap*79);
                Coefficients[Tap] = 16'(int'(RandomState)+Tap*31);
            end
            // Hold a blocked transaction until accepted.
            do @(posedge Clk); while (!SReady);
        end
        @(negedge Clk); SValid = 0; MReady = 1;
        while (Busy) @(negedge Clk);
        if (Head != Tail) $fatal(1,"math lost tokens");
        // Finish with a known nonzero result so zeroing inactive products
        // cannot pass the register-hold check accidentally.
        @(negedge Clk); SValid = 1; SActive = 1;
        for (int Tap = 0; Tap < 10; Tap++) begin Samples[Tap] = 3; Coefficients[Tap] = 7; end
        do @(posedge Clk); while (!SReady);
        @(negedge Clk); SValid = 0;
        while (Busy) @(negedge Clk);
        ProductHeld = Dut.GStage[0].Data[0]; SumHeld = Dut.GStage[4].Data[0];
        TailHeld = Dut.GStage[7].Data[0];
        if (ProductHeld != 21 || TailHeld != 210) $fatal(1,"inactive hold setup failed");
        // Valid inactive tokens must produce zero, while the arithmetic
        // pipeline stays unchanged. The scoreboard still checks each token.
        for (int Job = 0; Job < 32; Job++) begin
            @(negedge Clk); SValid = 1; SActive = 0;
            for (int Tap = 0; Tap < 10; Tap++) begin
                Samples[Tap] = 16'(Job*971+Tap); Coefficients[Tap] = 16'(Job*17-Tap);
            end
            do @(posedge Clk); while (!SReady);
            @(negedge Clk); SValid = 0;
            if (Dut.GStage[0].Data[0] !== ProductHeld || Dut.GStage[4].Data[0] !== SumHeld ||
                Dut.GStage[7].Data[0] !== TailHeld)
                $fatal(1,"inactive token changed arithmetic registers");
        end
        while (Busy) @(negedge Clk);
        if (Head != Tail) $fatal(1,"inactive tokens lost");
        OutputHeld = MData;
        repeat (32) begin
            @(negedge Clk);
            for (int Tap = 0; Tap < 10; Tap++) begin Samples[Tap]++; Coefficients[Tap]--; end
            if (Dut.GStage[0].Data[0] !== ProductHeld || Dut.GStage[4].Data[0] !== SumHeld || MData !== OutputHeld)
                $fatal(1,"idle arithmetic register changed");
        end
        $display("PASS FIR_MATH active/inactive tokens, stalls, inactive and idle arithmetic holds");
        $finish;
    end
    initial begin repeat (10000) @(posedge Clk); $fatal(1,"math timeout"); end
endmodule
`default_nettype wire
