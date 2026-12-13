`timescale 1ns/1ps
`default_nettype none
module TbSdSpi;
    logic Clk = 0, ResetN = 0;
    always #5 Clk = !Clk;
    logic WriteValid = 0, WriteError, ReadError, SdClk, SdCsN, SdMosi;
    logic [15:0] WriteAddr = 0, ReadAddr = 0;
    logic [31:0] WriteData = 0, ReadData;
    logic SdMiso = 1;
    logic [7:0] Captured = 0;
    int Rising = 0, Falling = 0;
    SdSpi Dut (.*);
    always @(posedge SdClk) begin
        Captured = {Captured[6:0], SdMosi};
        Rising++;
    end
    always @(negedge SdClk) Falling++;
    task automatic Write(input logic [15:0] Address, input logic [31:0] Data, input bit Error);
        @(negedge Clk); WriteAddr = Address; WriteData = Data; WriteValid = 1;
        #1;
        if (WriteError != Error) $fatal(1,"SPI write validation %h", Address);
        @(negedge Clk); WriteValid = 0;
    endtask
    initial begin
        repeat (4) @(negedge Clk); ResetN = 1;
        if (!SdCsN || SdClk || !SdMosi) $fatal(1,"SPI reset pins");
        ReadAddr = 'h128; #1;
        if (ReadData != 0 || ReadError) $fatal(1,"SPI reset status");
        Write('h120, 'h800, 0);
        Write('h124, 'ha6, 0);
        Write('h120, 'h801, 1);
        Write('h124, 'hff, 1);
        wait (ReadData == 0); @(negedge Clk);
        if (Captured != 'ha6 || Rising != 8 || Falling != 8 || SdClk || SdCsN)
            $fatal(1,"SPI byte/edges %h %0d %0d",Captured,Rising,Falling);
        ReadAddr = 'h124; #1;
        if (ReadData != 'hff) $fatal(1,"SPI receive high");
        SdMiso = 0;
        repeat (4) @(negedge Clk);
        Write('h124, 'h3c, 0);
        ReadAddr = 'h128; #1; wait (ReadData == 0);
        ReadAddr = 'h124; #1;
        if (ReadData != 0 || Captured != 'h3c || Rising != 16) $fatal(1,"SPI receive low");
        Write('h120, 'h801, 0);
        Write('h120, 'h802, 1);
        Write('h124, 'h100, 1);
        Write('h128, 0, 1);
        ReadAddr = 'h12c; #1;
        if (!ReadError) $fatal(1,"SPI invalid read");
        Write('h124, 'h80, 0);
        repeat (5) @(negedge Clk); ResetN = 0;
        @(negedge Clk);
        if (!SdCsN || SdClk || !SdMosi) $fatal(1,"SPI reset during byte");
        $display("PASS SD_SPI MSB-first, eight clocks, receive, busy rejection, invalid registers, reset");
        $finish;
    end
    initial begin #100000; $fatal(1,"SPI timeout"); end
endmodule
`default_nettype wire
