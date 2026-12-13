// Project-owned APB UART.  The serial interface and the APB register file
// deliberately share one clock domain; rv_fifo provides the only FIFO state.
module Uart #(
    parameter int unsigned TxFifoDepth = 4,
    parameter int unsigned RxFifoDepth = 8
) (
    input logic                     Pclk,
    input logic                     ApbResetN,

    input logic                     Psel,
    input logic                     Penable,
    input logic                     Pwrite,
    input logic  [31:0]             Paddr,
    input logic  [31:0]             Pwdata,
    input logic  [3:0]              Pstrb,
    output logic                    Pready,
    output logic [31:0]             Prdata,
    output logic                    Pslverr,

    input logic                     Rx,
    output logic                    Tx,

    output logic                    TxIrq,
    output logic                    RxIrq,
    output logic                    ErrIrq,
    output logic                    Irq,
    output logic                    TxDmaReq,
    output logic                    RxDmaReq,

    // FIFO-level DMA sidebands.  These ports share the APB-visible FIFOs;
    // they are not a second buffering path.
    input logic                     DmaTxValid,
    output logic                    DmaTxReady,
    input logic  [7:0]              DmaTxData,
    output logic                    DmaRxValid,
    input logic                     DmaRxReady,
    output logic [7:0]              DmaRxData
);
    localparam int unsigned TxLevelWidth = (TxFifoDepth < 2) ? 1 : $clog2(TxFifoDepth + 1);
    localparam int unsigned RxLevelWidth = (RxFifoDepth < 2) ? 1 : $clog2(RxFifoDepth + 1);
    localparam logic [TxLevelWidth-1:0] TxFifoCount = TxLevelWidth'(TxFifoDepth);
    localparam logic [RxLevelWidth-1:0] RxFifoCount = RxLevelWidth'(RxFifoDepth);

    localparam logic [31:0] AddrData       = 32'h0000_0000;
    localparam logic [31:0] AddrStatus     = 32'h0000_0004;
    localparam logic [31:0] AddrControl    = 32'h0000_0008;
    localparam logic [31:0] AddrBaudDiv   = 32'h0000_000c;
    localparam logic [31:0] AddrFifoLevel = 32'h0000_0010;
    localparam logic [31:0] AddrWatermark  = 32'h0000_0014;
    localparam logic [31:0] AddrIrqStatus = 32'h0000_0018;
    localparam logic [31:0] AddrIrqEnable = 32'h0000_001c;
    localparam logic [31:0] AddrVersion    = 32'h0000_0020;

    logic        [15:0]             BaudDivReg;
    logic                           TxEnReg;
    logic                           RxEnReg;
    logic                           ParityEnReg;
    logic                           ParityOddReg;
    logic        [4:0]              TxLowReg;
    logic        [4:0]              RxHighReg;
    logic        [5:0]              IrqEnableReg;

    logic                           RxOverflowSticky;
    logic                           RxUnderflowSticky;
    logic                           FrameErrorSticky;
    logic                           ParityErrorSticky;

    logic        [7:0]              TxFifoIn;
    logic                           TxSValid;
    logic                           TxSReady;
    logic                           TxMValid;
    logic                           TxMReady;
    logic        [7:0]              TxMData;
    logic        [TxLevelWidth-1:0] TxLevel;

    logic        [7:0]              RxFifoIn;
    logic                           RxSValid;
    logic                           RxSReady;
    logic                           RxMValid;
    logic                           RxMReady;
    logic        [7:0]              RxMData;
    logic        [RxLevelWidth-1:0] RxLevel;

    logic                           RxFrameDone;
    logic        [7:0]              RxFrameData;
    logic                           FrameErrorEvt;
    logic                           ParityErrorEvt;

    logic                           ApbAccess;
    logic                           ApbWrite;
    logic        [31:0]             ApbAddrOffset;
    logic                           ApbDataWrite;
    logic                           ApbWriteRequest;
    logic                           ApbDataRead;
    logic                           WriteControlValid;
    logic                           WriteBaudValid;
    logic                           WriteWatermarkValid;
    logic                           WriteStatusValid;
    logic                           WriteEnableValid;
    logic                           TxFull;
    logic                           TxEmpty;
    logic                           RxFull;
    logic                           RxEmpty;
    logic                           TxBusy;
    logic                           RxBusy;
    logic        [5:0]              IrqStatusValue;
    logic                           RxFrameError;
    logic                           RxParityError;
    logic                           RxOverflowEvent;
    logic                           RxUnderflowEvent;
    logic                           RxDmaOwner;

    assign TxEmpty = (TxLevel == '0);
    assign TxFull  = (TxLevel == TxFifoCount);
    assign RxEmpty = (RxLevel == '0);
    assign RxFull  = (RxLevel == RxFifoCount);
    assign RxFrameError = FrameErrorEvt;
    assign RxParityError = ParityErrorEvt;

    assign ApbAddrOffset = Paddr & 32'h0000_0fff;
    assign ApbWrite     = Psel && Penable && Pwrite;
    assign ApbDataWrite = ApbWrite && (ApbAddrOffset == AddrData) && Pstrb[0];
    // Reserve the shared TX FIFO for any DATA write access, including an
    // invalid-strobe write which will return PSLVERR.  This makes APB
    // priority deterministic for the whole access phase.
    assign ApbWriteRequest = ApbWrite && (ApbAddrOffset == AddrData);
    assign ApbDataRead  = Psel && Penable && !Pwrite && (ApbAddrOffset == AddrData);

    // A full TX FIFO makes a DATA write wait.  rv_fifo permits a push when a
    // simultaneous pop is possible, so a byte need not wait an extra cycle.
    // Once DMA owns the RX FIFO head, an APB DATA read waits rather than
    // stealing that word.  The owner is released only by a DMA handshake.
    assign Pready = !(ApbDataWrite && !TxSReady) &&
                    !(ApbDataRead && RxDmaOwner);
    assign ApbAccess = Psel && Penable && Pready;

    assign WriteControlValid = (ApbAddrOffset == AddrControl) &&
                                 (Pstrb == 4'b1111) && (Pwdata[31:4] == '0);
    assign WriteBaudValid = (ApbAddrOffset == AddrBaudDiv) &&
                              (Pstrb == 4'b1111) && (Pwdata[31:16] == '0);
    assign WriteWatermarkValid = (ApbAddrOffset == AddrWatermark) &&
                                   (Pstrb == 4'b1111) &&
                                   (Pwdata[31:13] == '0) &&
                                   (Pwdata[7:5] == '0) &&
                                   ({27'b0, Pwdata[4:0]} < TxFifoDepth) &&
                                   (Pwdata[12:8] != '0) &&
                                   ({27'b0, Pwdata[12:8]} < RxFifoDepth);
    assign WriteStatusValid = (ApbAddrOffset == AddrIrqStatus) &&
                                    (Pstrb == 4'b1111) && (Pwdata[31:6] == '0);
    assign WriteEnableValid = (ApbAddrOffset == AddrIrqEnable) &&
                                    (Pstrb == 4'b1111) && (Pwdata[31:6] == '0);

    always_comb begin
        Prdata = 32'h0000_0000;
        case (ApbAddrOffset)
            AddrData: begin
                if (RxMValid) Prdata[7:0] = RxMData;
            end
            AddrStatus: begin
                Prdata[0] = TxEmpty;
                Prdata[1] = TxFull;
                Prdata[2] = RxEmpty;
                Prdata[3] = RxFull;
                Prdata[4] = TxBusy;
                Prdata[5] = RxBusy;
                Prdata[6] = RxOverflowSticky;
                Prdata[7] = RxUnderflowSticky;
                Prdata[8] = FrameErrorSticky;
                Prdata[9] = ParityErrorSticky;
            end
            AddrControl: begin
                Prdata[3:0] = {ParityOddReg, ParityEnReg, RxEnReg, TxEnReg};
            end
            AddrBaudDiv: begin
                Prdata[15:0] = BaudDivReg;
            end
            AddrFifoLevel: begin
                Prdata[7:0]  = {{(8-TxLevelWidth){1'b0}}, TxLevel};
                Prdata[15:8] = {{(8-RxLevelWidth){1'b0}}, RxLevel};
            end
            AddrWatermark: begin
                Prdata[4:0]  = TxLowReg;
                Prdata[12:8] = RxHighReg;
            end
            AddrIrqStatus: begin
                Prdata[5:0] = IrqStatusValue;
            end
            AddrIrqEnable: begin
                Prdata[5:0] = IrqEnableReg;
            end
            AddrVersion: begin
                Prdata = 32'h5541_5231;
            end
            default: Prdata = 32'h0000_0000;
        endcase
    end

    always_comb begin
        Pslverr = 1'b0;
        if (ApbAccess) begin
            if (!Pwrite) begin
                if ((ApbAddrOffset == AddrData) && RxEmpty) begin
                    Pslverr = 1'b1;
                end else if ((ApbAddrOffset != AddrData) &&
                    (ApbAddrOffset != AddrStatus) &&
                    (ApbAddrOffset != AddrControl) &&
                    (ApbAddrOffset != AddrBaudDiv) &&
                    (ApbAddrOffset != AddrFifoLevel) &&
                    (ApbAddrOffset != AddrWatermark) &&
                    (ApbAddrOffset != AddrIrqStatus) &&
                    (ApbAddrOffset != AddrIrqEnable) &&
                    (ApbAddrOffset != AddrVersion)) begin
                    Pslverr = 1'b1;
                end
            end else begin
                if (ApbAddrOffset == AddrData) begin
                    Pslverr = !Pstrb[0];
                end else if (ApbAddrOffset == AddrControl) begin
                    Pslverr = !WriteControlValid;
                end else if (ApbAddrOffset == AddrBaudDiv) begin
                    Pslverr = !WriteBaudValid || TxBusy || RxBusy;
                end else if (ApbAddrOffset == AddrWatermark) begin
                    Pslverr = !WriteWatermarkValid;
                end else if (ApbAddrOffset == AddrIrqStatus) begin
                    Pslverr = !WriteStatusValid;
                end else if (ApbAddrOffset == AddrIrqEnable) begin
                    Pslverr = !WriteEnableValid;
                end else begin
                    Pslverr = 1'b1;
                end
            end
        end
    end

    // APB DATA writes own the TX FIFO whenever present.  A DMA transfer is
    // accepted only when no APB DATA write is in its access phase.
    assign TxSValid = (ApbAccess && ApbDataWrite) ||
                             (DmaTxValid && !ApbWriteRequest);
    assign TxFifoIn      = (ApbAccess && ApbDataWrite) ? Pwdata[7:0] : DmaTxData;
    assign DmaTxReady    = !ApbWriteRequest && TxSReady;
    // APB DATA reads own the RX FIFO.  Otherwise a DMA sink may pop one
    // word per cycle.  dma_rx_valid is independent of dma_rx_ready, so both
    // valid and data remain stable while the DMA applies backpressure.
    assign DmaRxValid    = RxDmaOwner && RxMValid;
    assign DmaRxData     = RxMData;
    assign RxMReady = RxDmaOwner ? DmaRxReady :
                             (ApbAccess && ApbDataRead);
    assign RxSValid = RxFrameDone;
    assign RxFifoIn      = RxFrameData;

    // A DMA-ready request reserves an unowned FIFO head.  APB wins when its
    // DATA read is already in this access phase.  Once selected, DMA remains
    // the owner through arbitrary ready backpressure.
    always_ff @(posedge Pclk or negedge ApbResetN) begin
        if (!ApbResetN) begin
            RxDmaOwner <= 1'b0;
        end else if (RxDmaOwner) begin
            if (DmaRxValid && DmaRxReady)
                RxDmaOwner <= 1'b0;
        end else if (RxMValid && !ApbDataRead && DmaRxReady) begin
            RxDmaOwner <= 1'b1;
        end
    end

    ReadyValidFifo #(.DataWidth(8), .Depth(TxFifoDepth)) TxFifo (
        .Clk(Pclk), .ResetN(ApbResetN),
        .SValid(TxSValid), .SReady(TxSReady), .SData(TxFifoIn),
        .MValid(TxMValid), .MReady(TxMReady), .MData(TxMData),
        .Level(TxLevel)
    );

    ReadyValidFifo #(.DataWidth(8), .Depth(RxFifoDepth)) RxFifo (
        .Clk(Pclk), .ResetN(ApbResetN),
        .SValid(RxSValid), .SReady(RxSReady), .SData(RxFifoIn),
        .MValid(RxMValid), .MReady(RxMReady), .MData(RxMData),
        .Level(RxLevel)
    );

    UartTx TxEngine (
        .Clk(Pclk), .ResetN(ApbResetN), .EnableLocal(TxEnReg),
        .BaudDivLocal(BaudDivReg), .ParityEnable(ParityEnReg),
        .ParityOdd(ParityOddReg), .FifoValid(TxMValid),
        .FifoData(TxMData), .FifoReady(TxMReady),
        .Busy(TxBusy), .TxLocal(Tx)
    );

    UartRx RxEngine (
        .Clk(Pclk), .ResetN(ApbResetN), .EnableLocal(RxEnReg),
        .BaudDivLocal(BaudDivReg), .ParityEnable(ParityEnReg),
        .ParityOdd(ParityOddReg), .RxLocal(Rx), .Busy(RxBusy),
        .FrameValid(RxFrameDone), .FrameData(RxFrameData),
        .FrameErrorEvt(FrameErrorEvt), .ParityErrorEvt(ParityErrorEvt)
    );

    assign RxOverflowEvent   = RxFrameDone && !RxSReady;
    assign RxUnderflowEvent  = ApbAccess && ApbDataRead && RxEmpty;

    always_comb begin
        IrqStatusValue = 6'b0;
        IrqStatusValue[0] = (TxLevel <= TxLevelWidth'(TxLowReg));
        IrqStatusValue[1] = (RxLevel >= RxLevelWidth'(RxHighReg));
        IrqStatusValue[2] = RxOverflowSticky;
        IrqStatusValue[3] = RxUnderflowSticky;
        IrqStatusValue[4] = FrameErrorSticky;
        IrqStatusValue[5] = ParityErrorSticky;
    end

    assign TxIrq = IrqEnableReg[0] && IrqStatusValue[0];
    assign RxIrq = IrqEnableReg[1] && IrqStatusValue[1];
    assign ErrIrq = |(IrqEnableReg[5:2] & IrqStatusValue[5:2]);
    assign Irq = TxIrq || RxIrq || ErrIrq;
    assign TxDmaReq = TxEnReg && (TxLevel <= TxLevelWidth'(TxLowReg)) && !TxFull;
    assign RxDmaReq = RxEnReg && (RxLevel >= RxLevelWidth'(RxHighReg)) && !RxEmpty;

    // Configuration registers and APB-visible sticky bits.
    always_ff @(posedge Pclk or negedge ApbResetN) begin
        if (!ApbResetN) begin
            BaudDivReg  <= 16'd26;
            TxEnReg     <= 1'b0;
            RxEnReg     <= 1'b0;
            ParityEnReg <= 1'b0;
            ParityOddReg <= 1'b0;
            TxLowReg    <= 5'd2;
            RxHighReg   <= 5'd1;
            IrqEnableReg <= 6'b0;
        end else if (ApbAccess && ApbWrite) begin
            if (WriteControlValid) begin
                TxEnReg      <= Pwdata[0];
                RxEnReg      <= Pwdata[1];
                ParityEnReg  <= Pwdata[2];
                ParityOddReg <= Pwdata[3];
            end
            if (WriteBaudValid && !TxBusy && !RxBusy) BaudDivReg <= Pwdata[15:0];
            if (WriteWatermarkValid) begin
                TxLowReg  <= Pwdata[4:0];
                RxHighReg <= Pwdata[12:8];
            end
            if (WriteEnableValid) IrqEnableReg <= Pwdata[5:0];
        end
    end

    always_ff @(posedge Pclk or negedge ApbResetN) begin
        if (!ApbResetN) begin
            RxOverflowSticky <= 1'b0;
            RxUnderflowSticky <= 1'b0;
            FrameErrorSticky <= 1'b0;
            ParityErrorSticky <= 1'b0;
        end else begin
            if (ApbAccess && ApbWrite && WriteStatusValid) begin
                if (Pwdata[2]) RxOverflowSticky <= 1'b0;
                if (Pwdata[3]) RxUnderflowSticky <= 1'b0;
                if (Pwdata[4]) FrameErrorSticky <= 1'b0;
                if (Pwdata[5]) ParityErrorSticky <= 1'b0;
            end
            if (RxOverflowEvent) RxOverflowSticky <= 1'b1;
            if (RxUnderflowEvent) RxUnderflowSticky <= 1'b1;
            if (RxFrameError) FrameErrorSticky <= 1'b1;
            if (RxParityError) ParityErrorSticky <= 1'b1;
        end
    end

    initial begin
        if (TxFifoDepth < 2 || (TxFifoDepth & (TxFifoDepth - 1)) != 0)
            $error("apb_uart TX_FIFO_DEPTH must be a power of two and at least two");
        if (RxFifoDepth < 2 || (RxFifoDepth & (RxFifoDepth - 1)) != 0)
            $error("apb_uart RX_FIFO_DEPTH must be a power of two and at least two");
    end
endmodule
