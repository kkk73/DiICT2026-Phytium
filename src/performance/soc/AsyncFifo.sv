`default_nettype none

// 双时钟 LUTRAM FIFO。只同步已寄存的 Gray 指针，数据写完后才发布有效位。
// 两端由同一个全局复位断言，各自同步释放；不支持单独复位其中一端。
module AsyncFifo #(
    parameter int unsigned Width    = 32,
    parameter int unsigned AddrBits = 3
) (
    input  logic             SClk,
    input  logic             SResetN,
    input  logic             SValid,
    output logic             SReady,
    input  logic [Width-1:0] SData,
    input  logic             MClk,
    input  logic             MResetN,
    output logic             MValid,
    input  logic             MReady,
    output logic [Width-1:0] MData
);
    localparam int PtrBits = AddrBits + 1;
    (* ram_style = "distributed" *) logic [Width-1:0] Memory [0:(1<<AddrBits)-1];
    logic [PtrBits-1:0] WritePtr, ReadPtr, WriteGray, ReadGray;
    logic [PtrBits-1:0] WriteNext, ReadNext, WriteGrayNext, ReadGrayNext;
    (* ASYNC_REG = "TRUE" *) logic [PtrBits-1:0] ReadMeta, ReadSync;
    (* ASYNC_REG = "TRUE" *) logic [PtrBits-1:0] WriteMeta, WriteSync;
    logic Full, Empty, OutputValid, Prefetch;
    logic [Width-1:0] OutputData;

    assign SReady        = SResetN && !Full;
    assign MValid        = MResetN && OutputValid;
    assign MData         = OutputData;
    assign Prefetch      = (!OutputValid || MReady) && !Empty;
    assign WriteNext     = WritePtr + PtrBits'(SValid && SReady);
    assign ReadNext      = ReadPtr + PtrBits'(Prefetch);
    assign WriteGrayNext = (WriteNext >> 1) ^ WriteNext;
    assign ReadGrayNext  = (ReadNext >> 1) ^ ReadNext;

    // RAM 无需复位；写地址在 SClk 域，读地址在 MClk 域。
    always_ff @(posedge SClk) begin
        if (SValid && SReady)
            Memory[WritePtr[AddrBits-1:0]] <= SData;
    end

    // 先在接收域寄存 RAM 数据，再送入地址译码和状态机。
    // 输出被接收的同拍可以预取下一项，连续传输仍可每拍一项。
    always_ff @(posedge MClk) begin
        if (MResetN && Prefetch)
            OutputData <= Memory[ReadPtr[AddrBits-1:0]];
    end

    always_ff @(posedge SClk or negedge SResetN) begin
        if (!SResetN) begin
            WritePtr  <= '0;
            WriteGray <= '0;
            ReadMeta  <= '0;
            ReadSync  <= '0;
            Full      <= 1'b0;
        end else begin
            ReadMeta  <= ReadGray;
            ReadSync  <= ReadMeta;
            WritePtr  <= WriteNext;
            WriteGray <= WriteGrayNext;
            Full      <= WriteGrayNext == {~ReadSync[PtrBits-1:PtrBits-2], ReadSync[PtrBits-3:0]};
        end
    end

    always_ff @(posedge MClk or negedge MResetN) begin
        if (!MResetN) begin
            ReadPtr   <= '0;
            ReadGray  <= '0;
            WriteMeta <= '0;
            WriteSync <= '0;
            Empty     <= 1'b1;
            OutputValid <= 1'b0;
        end else begin
            WriteMeta <= WriteGray;
            WriteSync <= WriteMeta;
            ReadPtr   <= ReadNext;
            ReadGray  <= ReadGrayNext;
            Empty     <= ReadGrayNext == WriteSync;
            if (!OutputValid || MReady)
                OutputValid <= !Empty;
        end
    end

    initial assert (AddrBits >= 2) else $fatal(1, "Async FIFO requires at least four entries");
endmodule

`default_nettype wire
