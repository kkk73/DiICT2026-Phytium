`timescale 1ns/1ps
`default_nettype none
module TbUdpTransmitter #(parameter int ConsolePackets=0);
    logic NetClk = 0, NetResetN = 0;
    always #4 NetClk = !NetClk;
    logic SValid = 0, SReady, NetTxValid, Done;
    logic [7:0] NetTxData;
    logic [175:0] SData = 0;
    logic [175:0] ConfigData = {48'h001122334455,48'hffffffffffff,32'hc0a80004,32'hc0a800ff,16'd8080};
    int DoneCount = 0;
    UdpTransmitter #(.EnableConsole(ConsolePackets != 0)) Dut (.Clk(NetClk), .ResetN(NetResetN), .SValid, .SReady,
        .SData, .ConfigData, .TxValid(NetTxValid), .TxData(NetTxData), .Done);
    `include "tools/verify/unit/application/NetworkCapture.svh"
    always @(posedge NetClk) if (Done) DoneCount++;
    initial begin
        repeat (5) @(negedge NetClk); NetResetN = 1;
        for (int Frame = 0; Frame < 16; Frame++) begin
            @(negedge NetClk);
            SData[175:128] = {32'(Frame + 32'h12340000), 8'hff, 8'd0};
            for (int Channel = 0; Channel < 8; Channel++)
                SData[127-16*Channel -: 16] = 16'(Frame*100-Channel*70);
            SValid = 1;
            do @(posedge NetClk); while (!SReady);
            @(negedge NetClk); SValid = 0;
        end
        for (int Log=0;Log<ConsolePackets;Log++) begin
            @(negedge NetClk);
            SData={32'(Log),8'd0,8'd3,128'h48690a00000000000000000000000000};
            SValid=1;do @(posedge NetClk);while(!SReady);
            @(negedge NetClk);SValid=0;
        end
        wait (DoneCount == 16+ConsolePackets && CapturedFrames == 16+ConsolePackets);
        $fclose(CaptureFile);
        $display("PASS UDP_TRANSMITTER frames=16 full frame capture, repeated packets and IFG");
        $finish;
    end
    initial begin #100000; $fatal(1, "UDP transmitter timeout"); end
endmodule
`default_nettype wire
