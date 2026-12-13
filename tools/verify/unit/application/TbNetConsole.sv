`timescale 1ns/1ps
`default_nettype none
module TbNetConsole;
    logic Clk=0, ResetN=0, WriteValid=0, WriteError, ReadError;
    logic [15:0] WriteAddr=0, ReadAddr=16'h100;
    logic [31:0] WriteData=0, ReadData;
    logic MValid, MReady=0;
    logic [175:0] MData;
    integer Packets=0;
    always #5 Clk=~Clk;
    NetConsole Dut (.*);
    assert property (@(posedge Clk) disable iff (!ResetN)
        MValid && !MReady |=> MValid && $stable(MData));
    task automatic Write(input logic [15:0] Addr, input logic [31:0] Data, input bit Error=0);
        @(negedge Clk); WriteAddr=Addr; WriteData=Data; WriteValid=1;
        #1; assert (WriteError==Error) else $fatal(1,"console write response");
        @(negedge Clk); WriteValid=0;
    endtask
    task automatic Receive(input logic [7:0] Length, input logic [127:0] Expected);
        assert (MValid && MData=={32'(Packets),8'd0,Length,Expected}) else $fatal(1,"console packet mismatch %h",MData);
        repeat(4) @(negedge Clk);
        MReady=1; @(negedge Clk); MReady=0; Packets++;
    endtask
    initial begin
        repeat(3) @(negedge Clk);ResetN=1;
        for(int Index=0;Index<16;Index++) Write(16'h104,32'(Index+65));
        Write(16'h104,32'd90,1);
        Receive(16,128'h4142434445464748494a4b4c4d4e4f50);
        Write(16'h104,32'd72);Write(16'h104,32'd105);Write(16'h104,32'd10);
        Receive(3,128'h48690a00000000000000000000000000);
        Write(16'h104,32'd88);Write(16'h108,1);
        Receive(1,128'h58000000000000000000000000000000);
        Write(16'h108,1);assert(!MValid) else $fatal(1,"empty flush");
        Write(16'h104,256,1);Write(16'h108,2,1);
        ReadAddr=16'h10c;#1;assert(ReadData==3&&!ReadError) else $fatal(1,"sequence");
        ReadAddr=16'h110;#1;assert(ReadError) else $fatal(1,"unknown read");
        @(negedge Clk);ResetN=0;@(negedge Clk);ResetN=1;ReadAddr=16'h100;
        #1;assert(ReadData==1&&!MValid) else $fatal(1,"reset");
        $display("PASS NET_CONSOLE packets=3 full/newline/flush/backpressure/errors/reset");$finish;
    end
endmodule
`default_nettype wire
