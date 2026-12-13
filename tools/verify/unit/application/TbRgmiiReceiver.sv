`timescale 1ns/1ps
`default_nettype none
module TbRgmiiReceiver;
    logic Clk = 0, ResetN = 0, RxControl = 0;
    logic [3:0] RxData = 0;
    wire RefClk = Clk;
    wire RefResetN = ResetN;
    logic DelayReady;
    logic MValid, MError;
    logic [7:0] MData;
    int Received = 0;
    always #4 Clk = !Clk;
    RgmiiReceiver Dut (.*);
    always @(posedge Clk) begin
        #0.01;
        if (ResetN && MValid) begin
            if (MData != 8'(Received) || MError != (Received == 128)) $fatal(1, "RX DDR alignment %0d %h", Received, MData);
            Received++;
        end
    end
    initial begin
        repeat (5) @(negedge Clk); ResetN = 1;
        repeat (62) @(negedge Clk);
        if (DelayReady) $fatal(1, "IDELAY calibration reset too short");
        wait (DelayReady); @(negedge Clk);
        for (int Index = 0; Index < 256; Index++) begin
            #1; RxData = 4'(Index); RxControl = 1;
            @(posedge Clk); #1; RxData = 4'(Index >> 4); RxControl = Index != 128;
            @(negedge Clk);
        end
        #1; RxControl = 0; RxData = 0;
        @(posedge Clk); #1; RxControl = 0;
        repeat (5) @(negedge Clk);
        if (Received != 256) $fatal(1, "RX byte count %0d", Received);
        $display("PASS RGMII_RECEIVER bytes=256 nibble/control/error alignment"); $finish;
    end
endmodule
`default_nettype wire
