`default_nettype none

// 通用同步1RW+1R存储口。A口写优先，读取拍不允许同时写；B口读取系数。
// FPGA推断双口BRAM；ASIC仅需在此处按相同读延迟接入实际SRAM宏。
module FirMemory #(
    parameter int unsigned Depth = 64,
    parameter int unsigned AddrWidth = $clog2(Depth)
) (
    input  logic                 Clk,
    input  logic                 ReadEn,
    input  logic [AddrWidth-1:0] HistoryAddr,
    input  logic [AddrWidth-1:0] CoeffAddr,
    output logic signed [15:0]  HistoryData,
    output logic signed [15:0]  CoeffData,
    input  logic                 WriteEn,
    input  logic [AddrWidth-1:0] WriteAddr,
    input  logic signed [15:0]  WriteData
);
    (* ram_style = "block" *) logic signed [15:0] Storage [0:Depth-1];
    wire [AddrWidth-1:0] PortAddr = WriteEn ? WriteAddr : HistoryAddr;
    always_ff @(posedge Clk) begin
        if (WriteEn)
            Storage[PortAddr] <= WriteData;
        else if (ReadEn)
            HistoryData <= Storage[PortAddr];
    end
    always_ff @(posedge Clk) begin
        if (ReadEn)
            CoeffData <= Storage[CoeffAddr];
    end
`ifndef SYNTHESIS
    always @(posedge Clk)
        assert (!(WriteEn && ReadEn)) else $fatal(1, "FIR memory read/write scheduling conflict");
`endif
endmodule

`default_nettype wire
