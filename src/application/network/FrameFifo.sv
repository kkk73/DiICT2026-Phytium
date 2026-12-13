`default_nettype none

// 完整结果组跨时钟，不逐位同步数据。两侧复位必须一起断言。
module FrameFifo #(
    parameter int unsigned Width = 176,
    parameter int unsigned AddrBits = 4
) (
    input  logic                    SClk,
    input  logic                    SResetN,
    input  logic                    SValid,
    output logic                    SReady,
    input  logic        [Width-1:0] SData,
    input  logic                    MClk,
    input  logic                    MResetN,
    output logic                    MValid,
    input  logic                    MReady,
    output logic        [Width-1:0] MData
);
    localparam int unsigned PtrBits = AddrBits + 1;
    (* ram_style = "distributed" *) logic [Width-1:0] Memory [0:(1<<AddrBits)-1];
    logic [PtrBits-1:0] WritePtr, ReadPtr, WriteGray, ReadGray;
    logic [PtrBits-1:0] WriteNext, ReadNext, WriteGrayNext, ReadGrayNext;
    (* ASYNC_REG = "TRUE" *) logic [PtrBits-1:0] ReadMeta, ReadSync;
    (* ASYNC_REG = "TRUE" *) logic [PtrBits-1:0] WriteMeta, WriteSync;
    logic Full, Empty;

    assign SReady = !Full;
    assign MValid = !Empty;
    assign MData = Memory[ReadPtr[AddrBits-1:0]];
    assign WriteNext = WritePtr + PtrBits'(SValid && SReady);
    assign ReadNext = ReadPtr + PtrBits'(MValid && MReady);
    assign WriteGrayNext = (WriteNext >> 1) ^ WriteNext;
    assign ReadGrayNext = (ReadNext >> 1) ^ ReadNext;

    // RAM 数据不复位，独立写口让 Vivado 使用 LUTRAM；复位只清指针和有效状态。

    always_ff @(posedge SClk) begin
        if (SValid && SReady)
            Memory[WritePtr[AddrBits-1:0]] <= SData;
    end

    always_ff @(posedge SClk or negedge SResetN) begin
        if (!SResetN) begin
            WritePtr <= 0;
            WriteGray <= 0;
            ReadMeta <= 0;
            ReadSync <= 0;
            Full <= 1'b0;
        end else begin
            ReadMeta <= ReadGray;
            ReadSync <= ReadMeta;
            WritePtr <= WriteNext;
            WriteGray <= WriteGrayNext;
            Full <= WriteGrayNext == {~ReadSync[PtrBits-1:PtrBits-2], ReadSync[PtrBits-3:0]};
        end
    end

    always_ff @(posedge MClk or negedge MResetN) begin
        if (!MResetN) begin
            ReadPtr <= 0;
            ReadGray <= 0;
            WriteMeta <= 0;
            WriteSync <= 0;
            Empty <= 1'b1;
        end else begin
            WriteMeta <= WriteGray;
            WriteSync <= WriteMeta;
            ReadPtr <= ReadNext;
            ReadGray <= ReadGrayNext;
            Empty <= ReadGrayNext == WriteSync;
        end
    end

    initial assert (AddrBits >= 2) else $fatal(1, "Frame FIFO needs at least four slots");

endmodule

`default_nettype wire
