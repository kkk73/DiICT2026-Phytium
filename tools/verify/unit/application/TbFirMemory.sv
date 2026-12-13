`timescale 1ns/1ps
`default_nettype none
module TbFirMemory;
    logic Clk = 0, ReadEn = 0, WriteEn = 0;
    logic [5:0] HistoryAddr = 0, CoeffAddr = 0, WriteAddr = 0;
    logic signed [15:0] HistoryData, CoeffData, WriteData = 0;
    logic signed [15:0] Reference [0:63], HeldHistory, HeldCoeff;
    logic [31:0] Random = 32'h5937a16b;
    int Reads = 0;
    always #5 Clk = !Clk;
    FirMemory #(.Depth(64)) Dut (.*);
    initial begin
        for (int Index = 0; Index < 64; Index++) begin
            @(negedge Clk);
            WriteEn = 1; WriteAddr = 6'(Index); WriteData = 16'(Index*3517-32768);
            Reference[Index] = WriteData;
        end
        @(negedge Clk); WriteEn = 0;
        for (int Cycle = 0; Cycle < 1024; Cycle++) begin
            Random = Random*32'd1664525+32'd1013904223;
            ReadEn = Cycle % 7 != 0;
            WriteEn = !ReadEn;
            HistoryAddr = Random[5:0]; CoeffAddr = Random[13:8];
            WriteAddr = Random[21:16]; WriteData = Random[31:16];
            HeldHistory = HistoryData; HeldCoeff = CoeffData;
            if (WriteEn) Reference[WriteAddr] = WriteData;
            @(negedge Clk);
            if (ReadEn) begin
                if (HistoryData !== Reference[HistoryAddr] || CoeffData !== Reference[CoeffAddr])
                    $fatal(1,"FIR memory synchronous read mismatch");
                Reads++;
            end else if (Cycle != 0 && (HistoryData !== HeldHistory || CoeffData !== HeldCoeff))
                $fatal(1,"FIR memory output changed while disabled");
        end
        ReadEn = 0; WriteEn = 0;
        $display("PASS FIR_MEMORY depth=64 reads=%0d dual-read, scheduled writes, signed data and output hold", Reads);
        $finish;
    end
endmodule
`default_nettype wire
