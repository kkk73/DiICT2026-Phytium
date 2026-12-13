`timescale 1ns/1ps
`default_nettype none
module TbNetCommand #(parameter bit SlowRx = 0);
    logic Clk = 0, RxClk = 0, ResetN = 0, RxResetN = 0;
    always #(SlowRx ? 4 : 7) Clk = !Clk;
    always #(SlowRx ? 7 : 4) RxClk = !RxClk;
    logic RxValid = 0, RxError = 0, WriteValid = 0, WriteError, ReadError;
    logic [7:0] RxData = 0;
    logic [15:0] WriteAddr = 0, ReadAddr = 16'h0140;
    logic [31:0] WriteData = 0, ReadData;
    NetCommand Dut (.*);
    `include "tools/verify/unit/application/NetworkInput.svh"
    task automatic Write(input logic [15:0] Addr, input logic [31:0] Data);
        @(negedge Clk); WriteAddr = Addr; WriteData = Data; WriteValid = 1;
        #1; assert (!WriteError) else $fatal(1, "mailbox write failed");
        @(negedge Clk); WriteValid = 0;
    endtask
    task automatic ReadCommand(input string Text);
        ReadAddr = 16'h0140; #1;
        wait (ReadData[0]); #1;
        assert(!ReadError && ReadData[0] && ReadData[15:8] == 8'(Text.len())) else $fatal(1, "command length/status");
        for (int Index = 0; Index < Text.len(); Index++) begin
            Write(16'h0144, 32'(Index));
            ReadAddr = 16'h0148; #1;
            assert(!ReadError && ReadData == 32'(Text.getc(Index))) else $fatal(1, "command byte %0d", Index);
        end
        Write(16'h014c, 1);
        repeat (8) @(negedge Clk);
        ReadAddr = 16'h0140; #1;
        assert (!ReadData[0]) else $fatal(1, "release failed");
    endtask
    initial begin
        repeat (5) @(negedge Clk); ResetN = 1; RxResetN = 1;
        SendInput("@1 *IDN?\n");
        SendInput("@999 *RST\n"); // 邮箱未确认时，第二包不得覆盖第一包。
        ReadCommand("@1 *IDN?\n");
        for (int Fault = 1; Fault <= 5; Fault++) begin
            SendInput("@2 ACQ:START\n", Fault);
            ReadAddr = 16'h0140; #1;
            assert (!ReadData[0]) else $fatal(1, "bad Ethernet/IP/UDP packet accepted %0d", Fault);
        end
        SendInput("@2 ACQ:STOP\n"); ReadCommand("@2 ACQ:STOP\n");
        SendInput("@3 SYST:STAT?\n"); ReadCommand("@3 SYST:STAT?\n");
        @(negedge Clk); ResetN = 0; RxResetN = 0;
        repeat (5) @(negedge Clk); ResetN = 1; RxResetN = 1;
        begin
            string LongText;
            LongText = "";
            repeat (192) LongText = {LongText, "X"};
            SendInput(LongText); ReadCommand(LongText);
            SendInput({LongText, "Y"});
            ReadAddr = 16'h0140; #1;
            assert (!ReadData[0]) else $fatal(1, "oversize command accepted");
        end
        SendInput("@4 *IDN?\n"); ReadCommand("@4 *IDN?\n");
        $display("PASS NET_COMMAND CRC/IP/UDP/errors/odd-even lengths/mailbox/full/reset/CDC");
        $finish;
    end
    initial begin #1000000; $fatal(1,"command test timeout"); end
endmodule
`default_nettype wire
