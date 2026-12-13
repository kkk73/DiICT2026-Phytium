`default_nettype none

// FPGA-only storage backend for axi_sram.  Each byte lane is an independent
// synchronous-read RAM, which gives Vivado a direct RAMB inference pattern
// while retaining byte-write enables for the project AXI subset.
module SramStorage #(
    parameter int unsigned Depth = 16384
) (
    input wire                       ACLK,
    input wire                       RdEn,
    input wire   [$clog2(Depth)-1:0] RdAddr,
    output logic [7:0]               RdData0,
    output logic [7:0]               RdData1,
    output logic [7:0]               RdData2,
    output logic [7:0]               RdData3,
    input wire                       WrEn0,
    input wire                       WrEn1,
    input wire                       WrEn2,
    input wire                       WrEn3,
    input wire   [$clog2(Depth)-1:0] WrAddr,
    input wire   [7:0]               WrData0,
    input wire   [7:0]               WrData1,
    input wire   [7:0]               WrData2,
    input wire   [7:0]               WrData3
);
    (* ram_style = "block" *) logic [7:0] Mem0 [0:Depth-1];
    (* ram_style = "block" *) logic [7:0] Mem1 [0:Depth-1];
    (* ram_style = "block" *) logic [7:0] Mem2 [0:Depth-1];
    (* ram_style = "block" *) logic [7:0] Mem3 [0:Depth-1];

    always_ff @(posedge ACLK) begin
        if (WrEn0) Mem0[WrAddr] <= WrData0;
        if (WrEn1) Mem1[WrAddr] <= WrData1;
        if (WrEn2) Mem2[WrAddr] <= WrData2;
        if (WrEn3) Mem3[WrAddr] <= WrData3;
        if (RdEn) begin
            RdData0 <= Mem0[RdAddr];
            RdData1 <= Mem1[RdAddr];
            RdData2 <= Mem2[RdAddr];
            RdData3 <= Mem3[RdAddr];
        end
    end
endmodule

`default_nettype wire
