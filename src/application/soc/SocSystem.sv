`default_nettype none
/* verilator lint_off UNUSEDSIGNAL */

// 功能版 SoC：CPU 总线、SRAM、UART、DMA 与 ADC→FIR→UDP；不使用 DDR。
//
// The cpu_* ports are the master-0 AXI subset used by the integration testbench
// and are intentionally kept flat at this boundary.  Master 1 is the shared
// AXI master emitted by dma_6ch.  The eight crossbar targets are connected to
// the real project implementations; no internal RAM or FIFO storage is
// exposed by this wrapper.
module SocSystem #(
    parameter int unsigned SramBytes      = 16384,
    // CPU-free configurations keep slot 0 as DECERR.  Cortex-M0 systems
    // enable this optional read-only program target.
    parameter bit SdBootEnable = 1'b0,
    parameter bit ProgramRomEnable      = 1'b0,
    parameter string ProgramHex           = ""
) (
    output logic        SdClk,
    output logic        SdCsN,
    output logic        SdMosi,
    input  logic        RxClk,
    input  logic        RxResetN,
    input  logic        RxValid,
    input  logic        RxError,
    input  logic [7:0]  RxData,
    input  logic        SdMiso,
    input logic         ACLK,
    input logic         ARESETn,

    input logic         CpuAwValid,
    output logic        CpuAwReady,
    input logic  [31:0] CpuAwAddr,
    input logic  [2:0]  CpuAwSize,
    input logic  [1:0]  CpuAwBurst,
    input logic  [7:0]  CpuAwLen,
    input logic         CpuWValid,
    output logic        CpuWReady,
    input logic  [31:0] CpuWData,
    input logic         CpuWLast,
    output logic        CpuBValid,
    input logic         CpuBReady,
    output logic [1:0]  CpuBResp,
    input logic         CpuArValid,
    output logic        CpuArReady,
    input logic  [31:0] CpuArAddr,
    input logic  [2:0]  CpuArSize,
    input logic  [1:0]  CpuArBurst,
    input logic  [7:0]  CpuArLen,
    output logic        CpuRValid,
    input logic         CpuRReady,
    output logic [31:0] CpuRData,
    output logic [1:0]  CpuRResp,
    output logic        CpuRLast,

    input  logic         NetClk,
    input  logic         NetResetN,
    input  logic [15:0]  AdcData,
    input  logic         AdcBusy,
    input  logic         AdcFirst,
    output logic         AdcCsN,
    output logic         AdcReadN,
    output logic         AdcConvst,
    output logic         AdcReset,
    output logic         NetTxValid,
    output logic [7:0]   NetTxData,
    input logic         UartRxPin,
    output logic        UartTxPin,
    output logic        DmaIrq,
    output logic        FirIrq,
    output logic        UartTxIrq,
    output logic        UartRxIrq,
    output logic        UartErrIrq,
    output logic        UartIrq,
    output logic        UartTxReq,
    output logic        UartRxReq
);

    // Crossbar master-side arrays.  Master 0 is the external CPU/testbench;
    // master 1 is the DMA data master.
    logic        [1:0]  MAwValid;
    logic        [1:0]  MAwReady;
    logic [1:0][31:0] MAwAddr;
    logic [1:0][2:0]  MAwSize;
    logic [1:0][1:0]  MAwBurst;
    logic [1:0][7:0]  MAwLen;
    logic        [1:0]  MWValid;
    logic        [1:0]  MWReady;
    logic [1:0][31:0] MWData;
    logic        [1:0]  MWLast;
    logic        [1:0]  MBValid;
    logic        [1:0]  MBReady;
    logic [1:0][1:0]  MBResp;
    logic        [1:0]  MArValid;
    logic        [1:0]  MArReady;
    logic [1:0][31:0] MArAddr;
    logic [1:0][2:0]  MArSize;
    logic [1:0][1:0]  MArBurst;
    logic [1:0][7:0]  MArLen;
    logic        [1:0]  MRValid;
    logic        [1:0]  MRReady;
    logic [1:0][31:0] MRData;
    logic [1:0][1:0]  MRResp;
    logic        [1:0]  MRLast;

    // Crossbar slave-side arrays, indexed by the fixed SoC address-map slot.
    logic        [7:0]  SAwValid;
    logic        [7:0]  SAwReady;
    logic [7:0][31:0] SAwAddr;
    logic [7:0][2:0]  SAwSize;
    logic [7:0][1:0]  SAwBurst;
    logic [7:0][7:0]  SAwLen;
    logic        [7:0]  SWValid;
    logic        [7:0]  SWReady;
    logic [7:0][31:0] SWData;
    logic        [7:0]  SWLast;
    logic        [7:0]  SBValid;
    logic        [7:0]  SBReady;
    logic [7:0][1:0]  SBResp;
    logic        [7:0]  SArValid;
    logic        [7:0]  SArReady;
    logic [7:0][31:0] SArAddr;
    logic [7:0][2:0]  SArSize;
    logic [7:0][1:0]  SArBurst;
    logic [7:0][7:0]  SArLen;
    logic        [7:0]  SRValid;
    logic        [7:0]  SRReady;
    logic [7:0][31:0] SRData;
    logic [7:0][1:0]  SRResp;
    logic        [7:0]  SRLast;

    // DMA data-master and CSR-slave signals.
    logic               DmaMAwValid;
    logic               DmaMAwReady;
    logic        [31:0] DmaMAwAddr;
    logic        [2:0]  DmaMAwSize;
    logic        [1:0]  DmaMAwBurst;
    logic        [7:0]  DmaMAwLen;
    logic               DmaMWValid;
    logic               DmaMWReady;
    logic        [31:0] DmaMWData;
    logic               DmaMWLast;
    logic               DmaMBValid;
    logic               DmaMBReady;
    logic        [1:0]  DmaMBResp;
    logic               DmaMArValid;
    logic               DmaMArReady;
    logic        [31:0] DmaMArAddr;
    logic        [2:0]  DmaMArSize;
    logic        [1:0]  DmaMArBurst;
    logic        [7:0]  DmaMArLen;
    logic               DmaMRValid;
    logic               DmaMRReady;
    logic        [31:0] DmaMRData;
    logic        [1:0]  DmaMRResp;
    logic               DmaMRLast;

    logic               DmaCsrAwValid;
    logic               DmaCsrAwReady;
    logic        [31:0] DmaCsrAwAddr;
    logic        [2:0]  DmaCsrAwSize;
    logic        [1:0]  DmaCsrAwBurst;
    logic        [7:0]  DmaCsrAwLen;
    logic               DmaCsrWValid;
    logic               DmaCsrWReady;
    logic        [31:0] DmaCsrWData;
    logic               DmaCsrWLast;
    logic               DmaCsrBValid;
    logic               DmaCsrBReady;
    logic        [1:0]  DmaCsrBResp;
    logic               DmaCsrArValid;
    logic               DmaCsrArReady;
    logic        [31:0] DmaCsrArAddr;
    logic        [2:0]  DmaCsrArSize;
    logic        [1:0]  DmaCsrArBurst;
    logic        [7:0]  DmaCsrArLen;
    logic               DmaCsrRValid;
    logic               DmaCsrRReady;
    logic        [31:0] DmaCsrRData;
    logic        [1:0]  DmaCsrRResp;
    logic               DmaCsrRLast;

    // FIR and APB target signals.
    logic               FirAwValid, FirAwReady;
    logic        [31:0] FirAwAddr;
    logic        [2:0]  FirAwSize;
    logic        [1:0]  FirAwBurst;
    logic        [7:0]  FirAwLen;
    logic               FirWValid, FirWReady;
    logic        [31:0] FirWData;
    logic               FirWLast;
    logic               FirBValid, FirBReady;
    logic        [1:0]  FirBResp;
    logic               FirArValid, FirArReady;
    logic        [31:0] FirArAddr;
    logic        [2:0]  FirArSize;
    logic        [1:0]  FirArBurst;
    logic        [7:0]  FirArLen;
    logic               FirRValid, FirRReady;
    logic        [31:0] FirRData;
    logic        [1:0]  FirRResp;
    logic               FirRLast;

    logic               ApbAwValid, ApbAwReady;
    logic        [31:0] ApbAwAddr;
    logic        [2:0]  ApbAwSize;
    logic        [1:0]  ApbAwBurst;
    logic        [7:0]  ApbAwLen;
    logic               ApbWValid, ApbWReady;
    logic        [31:0] ApbWData;
    logic               ApbWLast;
    logic               ApbBValid, ApbBReady;
    logic        [1:0]  ApbBResp;
    logic               ApbArValid, ApbArReady;
    logic        [31:0] ApbArAddr;
    logic        [2:0]  ApbArSize;
    logic        [1:0]  ApbArBurst;
    logic        [7:0]  ApbArLen;
    logic               ApbRValid, ApbRReady;
    logic        [31:0] ApbRData;
    logic        [1:0]  ApbRResp;
    logic               ApbRLast;

    logic        [31:0] Paddr;
    logic               Pwrite;
    logic        [31:0] Pwdata;
    logic        [3:0]  Pstrb;
    logic               Psel;
    logic               Penable;
    logic               Pready;
    logic        [31:0] Prdata;
    logic               Pslverr;
    logic        [31:0] UartPaddr;
    logic               UartPwrite;
    logic        [31:0] UartPwdata;
    logic        [3:0]  UartPstrb;
    logic               UartPsel;
    logic               UartPenable;
    logic               UartPready;
    logic        [31:0] UartPrdata;
    logic               UartPslverr;

    // DMA/FIR/UART sidebands.










    logic               UdTxValid;
    logic               UdTxReady;
    logic        [7:0]  UdTxData;
    logic               UdRxValid;
    logic               UdRxReady;
    logic        [7:0]  UdRxData;

    assign MAwValid[0] = CpuAwValid;
    assign MAwAddr[0]  = CpuAwAddr;
    assign MAwSize[0]  = CpuAwSize;
    assign MAwBurst[0] = CpuAwBurst;
    assign MAwLen[0]   = CpuAwLen;
    assign MWValid[0]  = CpuWValid;
    assign MWData[0]   = CpuWData;
    assign MWLast[0]   = CpuWLast;
    assign MBReady[0]  = CpuBReady;
    assign MArValid[0] = CpuArValid;
    assign MArAddr[0]  = CpuArAddr;
    assign MArSize[0]  = CpuArSize;
    assign MArBurst[0] = CpuArBurst;
    assign MArLen[0]   = CpuArLen;
    assign MRReady[0]  = CpuRReady;
    assign CpuAwReady  = MAwReady[0];
    assign CpuWReady   = MWReady[0];
    assign CpuBValid   = MBValid[0];
    assign CpuBResp    = MBResp[0];
    assign CpuArReady  = MArReady[0];
    assign CpuRValid   = MRValid[0];
    assign CpuRData    = MRData[0];
    assign CpuRResp    = MRResp[0];
    assign CpuRLast    = MRLast[0];

    assign MAwValid[1] = DmaMAwValid;
    assign MAwAddr[1]  = DmaMAwAddr;
    assign MAwSize[1]  = DmaMAwSize;
    assign MAwBurst[1] = DmaMAwBurst;
    assign MAwLen[1]   = DmaMAwLen;
    assign MWValid[1]  = DmaMWValid;
    assign MWData[1]   = DmaMWData;
    assign MWLast[1]   = DmaMWLast;
    assign MBReady[1]  = DmaMBReady;
    assign MArValid[1] = DmaMArValid;
    assign MArAddr[1]  = DmaMArAddr;
    assign MArSize[1]  = DmaMArSize;
    assign MArBurst[1] = DmaMArBurst;
    assign MArLen[1]   = DmaMArLen;
    assign MRReady[1]  = DmaMRReady;
    assign DmaMAwReady = MAwReady[1];
    assign DmaMWReady  = MWReady[1];
    assign DmaMBValid  = MBValid[1];
    assign DmaMBResp   = MBResp[1];
    assign DmaMArReady = MArReady[1];
    assign DmaMRValid  = MRValid[1];
    assign DmaMRData   = MRData[1];
    assign DmaMRResp   = MRResp[1];
    assign DmaMRLast   = MRLast[1];

    assign DmaCsrAwValid = SAwValid[5];
    assign DmaCsrAwAddr  = SAwAddr[5];
    assign DmaCsrAwSize  = SAwSize[5];
    assign DmaCsrAwBurst = SAwBurst[5];
    assign DmaCsrAwLen   = SAwLen[5];
    assign DmaCsrWValid  = SWValid[5];
    assign DmaCsrWData   = SWData[5];
    assign DmaCsrWLast   = SWLast[5];
    assign SAwReady[5]    = DmaCsrAwReady;
    assign SWReady[5]     = DmaCsrWReady;
    assign SBValid[5]     = DmaCsrBValid;
    assign SBResp[5]      = DmaCsrBResp;
    assign DmaCsrBReady  = SBReady[5];
    assign DmaCsrArValid = SArValid[5];
    assign DmaCsrArAddr  = SArAddr[5];
    assign DmaCsrArSize  = SArSize[5];
    assign DmaCsrArBurst = SArBurst[5];
    assign DmaCsrArLen   = SArLen[5];
    assign SArReady[5]    = DmaCsrArReady;
    assign SRValid[5]     = DmaCsrRValid;
    assign SRData[5]      = DmaCsrRData;
    assign SRResp[5]      = DmaCsrRResp;
    assign SRLast[5]      = DmaCsrRLast;
    assign DmaCsrRReady  = SRReady[5];

    assign FirAwValid = SAwValid[4]; assign FirAwAddr = SAwAddr[4];
    assign FirAwSize = SAwSize[4]; assign FirAwBurst = SAwBurst[4];
    assign FirAwLen = SAwLen[4]; assign FirWValid = SWValid[4];
    assign FirWData = SWData[4]; assign FirWLast = SWLast[4];
    assign SAwReady[4] = FirAwReady; assign SWReady[4] = FirWReady;
    assign SBValid[4] = FirBValid; assign SBResp[4] = FirBResp;
    assign FirBReady = SBReady[4];
    assign FirArValid = SArValid[4]; assign FirArAddr = SArAddr[4];
    assign FirArSize = SArSize[4]; assign FirArBurst = SArBurst[4];
    assign FirArLen = SArLen[4]; assign SArReady[4] = FirArReady;
    assign SRValid[4] = FirRValid; assign SRData[4] = FirRData;
    assign SRResp[4] = FirRResp; assign SRLast[4] = FirRLast;
    assign FirRReady = SRReady[4];

    assign ApbAwValid = SAwValid[2]; assign ApbAwAddr = SAwAddr[2];
    assign ApbAwSize = SAwSize[2]; assign ApbAwBurst = SAwBurst[2];
    assign ApbAwLen = SAwLen[2]; assign ApbWValid = SWValid[2];
    assign ApbWData = SWData[2]; assign ApbWLast = SWLast[2];
    assign SAwReady[2] = ApbAwReady; assign SWReady[2] = ApbWReady;
    assign SBValid[2] = ApbBValid; assign SBResp[2] = ApbBResp;
    assign ApbBReady = SBReady[2];
    assign ApbArValid = SArValid[2]; assign ApbArAddr = SArAddr[2];
    assign ApbArSize = SArSize[2]; assign ApbArBurst = SArBurst[2];
    assign ApbArLen = SArLen[2]; assign SArReady[2] = ApbArReady;
    assign SRValid[2] = ApbRValid; assign SRData[2] = ApbRData;
    assign SRResp[2] = ApbRResp; assign SRLast[2] = ApbRLast;
    assign ApbRReady = SRReady[2];



    AxiCrossbar UCrossbar (
        .ACLK(ACLK), .ARESETn(ARESETn),
        .MAwValid(MAwValid), .MAwReady(MAwReady), .MAwAddr(MAwAddr),
        .MAwSize(MAwSize), .MAwBurst(MAwBurst), .MAwLen(MAwLen),
        .MWValid(MWValid), .MWReady(MWReady), .MWData(MWData), .MWLast(MWLast),
        .MBValid(MBValid), .MBReady(MBReady), .MBResp(MBResp),
        .MArValid(MArValid), .MArReady(MArReady), .MArAddr(MArAddr),
        .MArSize(MArSize), .MArBurst(MArBurst), .MArLen(MArLen),
        .MRValid(MRValid), .MRReady(MRReady), .MRData(MRData),
        .MRResp(MRResp), .MRLast(MRLast),
        .SAwValid(SAwValid), .SAwReady(SAwReady), .SAwAddr(SAwAddr),
        .SAwSize(SAwSize), .SAwBurst(SAwBurst), .SAwLen(SAwLen),
        .SWValid(SWValid), .SWReady(SWReady), .SWData(SWData), .SWLast(SWLast),
        .SBValid(SBValid), .SBReady(SBReady), .SBResp(SBResp),
        .SArValid(SArValid), .SArReady(SArReady), .SArAddr(SArAddr),
        .SArSize(SArSize), .SArBurst(SArBurst), .SArLen(SArLen),
        .SRValid(SRValid), .SRReady(SRReady), .SRData(SRData),
        .SRResp(SRResp), .SRLast(SRLast)
    );

    AxiSram #(.MemBytes(SramBytes), .BaseAddr(32'h2000_0000)) USram (
        .ACLK(ACLK), .ARESETn(ARESETn),
        .SAwValid(SAwValid[1]), .SAwReady(SAwReady[1]), .SAwAddr(SAwAddr[1]),
        .SAwSize(SAwSize[1]), .SAwBurst(SAwBurst[1]), .SAwLen(SAwLen[1]),
        .SWValid(SWValid[1]), .SWReady(SWReady[1]), .SWData(SWData[1]), .SWLast(SWLast[1]),
        .SBValid(SBValid[1]), .SBReady(SBReady[1]), .SBResp(SBResp[1]),
        .SArValid(SArValid[1]), .SArReady(SArReady[1]), .SArAddr(SArAddr[1]),
        .SArSize(SArSize[1]), .SArBurst(SArBurst[1]), .SArLen(SArLen[1]),
        .SRValid(SRValid[1]), .SRReady(SRReady[1]), .SRData(SRData[1]),
        .SRResp(SRResp[1]), .SRLast(SRLast[1])
    );

    AxiApbBridge UApbBridge (
        .ACLK(ACLK), .ARESETn(ARESETn),
        .SAwValid(ApbAwValid), .SAwReady(ApbAwReady), .SAwAddr(ApbAwAddr),
        .SAwSize(ApbAwSize), .SAwBurst(ApbAwBurst), .SAwLen(ApbAwLen),
        .SWValid(ApbWValid), .SWReady(ApbWReady), .SWData(ApbWData), .SWLast(ApbWLast),
        .SBValid(ApbBValid), .SBReady(ApbBReady), .SBResp(ApbBResp),
        .SArValid(ApbArValid), .SArReady(ApbArReady), .SArAddr(ApbArAddr),
        .SArSize(ApbArSize), .SArBurst(ApbArBurst), .SArLen(ApbArLen),
        .SRValid(ApbRValid), .SRReady(ApbRReady), .SRData(ApbRData),
        .SRResp(ApbRResp), .SRLast(ApbRLast),
        .Paddr(Paddr), .Pwrite(Pwrite), .Pwdata(Pwdata), .Pstrb(Pstrb),
        .Psel(Psel), .Penable(Penable), .Pready(Pready), .Prdata(Prdata), .Pslverr(Pslverr)
    );

    ApbDecoder UApbDecoder (
        .Paddr(Paddr), .Pwrite(Pwrite), .Pwdata(Pwdata), .Pstrb(Pstrb),
        .Psel(Psel), .Penable(Penable), .Pready(Pready), .Prdata(Prdata), .Pslverr(Pslverr),
        .UartPaddr(UartPaddr), .UartPwrite(UartPwrite), .UartPwdata(UartPwdata),
        .UartPstrb(UartPstrb), .UartPsel(UartPsel), .UartPenable(UartPenable),
        .UartPready(UartPready), .UartPrdata(UartPrdata), .UartPslverr(UartPslverr)
    );

    Uart #(.TxFifoDepth(4), .RxFifoDepth(8)) UUart (
        .Pclk(ACLK), .ApbResetN(ARESETn), .Psel(UartPsel), .Penable(UartPenable),
        .Pwrite(UartPwrite), .Paddr(UartPaddr), .Pwdata(UartPwdata), .Pstrb(UartPstrb),
        .Pready(UartPready), .Prdata(UartPrdata), .Pslverr(UartPslverr),
        .Rx(UartRxPin), .Tx(UartTxPin), .TxIrq(UartTxIrq), .RxIrq(UartRxIrq),
        .ErrIrq(UartErrIrq), .Irq(UartIrq), .TxDmaReq(UartTxReq),
        .RxDmaReq(UartRxReq), .DmaTxValid(UdTxValid),
        .DmaTxReady(UdTxReady), .DmaTxData(UdTxData),
        .DmaRxValid(UdRxValid), .DmaRxReady(UdRxReady),
        .DmaRxData(UdRxData)
    );

    ApplicationStream UApplication (
        .SdClk, .SdCsN, .SdMosi, .SdMiso,
        .ACLK(ACLK), .ARESETn(ARESETn),
        .SAwValid(FirAwValid), .SAwReady(FirAwReady), .SAwAddr(FirAwAddr),
        .SAwSize(FirAwSize), .SAwBurst(FirAwBurst), .SAwLen(FirAwLen),
        .SWValid(FirWValid), .SWReady(FirWReady), .SWData(FirWData), .SWLast(FirWLast),
        .SBValid(FirBValid), .SBReady(FirBReady), .SBResp(FirBResp),
        .SArValid(FirArValid), .SArReady(FirArReady), .SArAddr(FirArAddr),
        .SArSize(FirArSize), .SArBurst(FirArBurst), .SArLen(FirArLen),
        .SRValid(FirRValid), .SRReady(FirRReady), .SRData(FirRData),
        .SRResp(FirRResp), .SRLast(FirRLast)
,
        .RxClk, .RxResetN, .RxValid, .RxError, .RxData,
        .NetClk, .NetResetN, .AdcData, .AdcBusy, .AdcFirst,
        .AdcCsN, .AdcReadN, .AdcConvst, .AdcReset,
        .TxValid(NetTxValid), .TxData(NetTxData), .Irq(FirIrq)
    );

    DmaController UDma (
        .ACLK(ACLK), .ARESETn(ARESETn),
        .SAwValid(DmaCsrAwValid), .SAwReady(DmaCsrAwReady), .SAwAddr(DmaCsrAwAddr),
        .SAwSize(DmaCsrAwSize), .SAwBurst(DmaCsrAwBurst), .SAwLen(DmaCsrAwLen),
        .SWValid(DmaCsrWValid), .SWReady(DmaCsrWReady), .SWData(DmaCsrWData),
        .SWLast(DmaCsrWLast), .SBValid(DmaCsrBValid), .SBReady(DmaCsrBReady),
        .SBResp(DmaCsrBResp), .SArValid(DmaCsrArValid), .SArReady(DmaCsrArReady),
        .SArAddr(DmaCsrArAddr), .SArSize(DmaCsrArSize), .SArBurst(DmaCsrArBurst),
        .SArLen(DmaCsrArLen), .SRValid(DmaCsrRValid), .SRReady(DmaCsrRReady),
        .SRData(DmaCsrRData), .SRResp(DmaCsrRResp), .SRLast(DmaCsrRLast),
        .MAwValid(DmaMAwValid), .MAwReady(DmaMAwReady), .MAwAddr(DmaMAwAddr),
        .MAwSize(DmaMAwSize), .MAwBurst(DmaMAwBurst), .MAwLen(DmaMAwLen),
        .MWValid(DmaMWValid), .MWReady(DmaMWReady), .MWData(DmaMWData),
        .MWLast(DmaMWLast), .MBValid(DmaMBValid), .MBReady(DmaMBReady),
        .MBResp(DmaMBResp), .MArValid(DmaMArValid), .MArReady(DmaMArReady),
        .MArAddr(DmaMArAddr), .MArSize(DmaMArSize), .MArBurst(DmaMArBurst),
        .MArLen(DmaMArLen), .MRValid(DmaMRValid), .MRReady(DmaMRReady),
        .MRData(DmaMRData), .MRResp(DmaMRResp), .MRLast(DmaMRLast),




        .UartTxValid(UdTxValid), .UartTxReady(UdTxReady),
        .UartTxData(UdTxData), .UartRxValid(UdRxValid),
        .UartRxReady(UdRxReady), .UartRxData(UdRxData),
        .Irq(DmaIrq)
    );

    generate
        if (ProgramRomEnable) begin : GProgramRom
            if (SdBootEnable) begin : GSdProgram
            AppProgramMemory #(.MemBytes(16384), .BaseAddr(32'h0000_0000),
                      .HexFile(ProgramHex)) UProgramRom (
                .ACLK(ACLK), .ARESETn(ARESETn),
                .SAwValid(SAwValid[0]), .SAwReady(SAwReady[0]),
                .SAwAddr(SAwAddr[0]), .SAwSize(SAwSize[0]),
                .SAwBurst(SAwBurst[0]), .SAwLen(SAwLen[0]),
                .SWValid(SWValid[0]), .SWReady(SWReady[0]),
                .SWData(SWData[0]), .SWLast(SWLast[0]),
                .SBValid(SBValid[0]), .SBReady(SBReady[0]),
                .SBResp(SBResp[0]), .SArValid(SArValid[0]),
                .SArReady(SArReady[0]), .SArAddr(SArAddr[0]),
                .SArSize(SArSize[0]), .SArBurst(SArBurst[0]),
                .SArLen(SArLen[0]), .SRValid(SRValid[0]),
                .SRReady(SRReady[0]), .SRData(SRData[0]),
                .SRResp(SRResp[0]), .SRLast(SRLast[0])
            );
            end else begin : GRomProgram
            AxiRom #(.MemBytes(16384), .BaseAddr(32'h0000_0000),
                      .HexFile(ProgramHex)) UProgramRom (
                .ACLK(ACLK), .ARESETn(ARESETn),
                .SAwValid(SAwValid[0]), .SAwReady(SAwReady[0]),
                .SAwAddr(SAwAddr[0]), .SAwSize(SAwSize[0]),
                .SAwBurst(SAwBurst[0]), .SAwLen(SAwLen[0]),
                .SWValid(SWValid[0]), .SWReady(SWReady[0]),
                .SWData(SWData[0]), .SWLast(SWLast[0]),
                .SBValid(SBValid[0]), .SBReady(SBReady[0]),
                .SBResp(SBResp[0]), .SArValid(SArValid[0]),
                .SArReady(SArReady[0]), .SArAddr(SArAddr[0]),
                .SArSize(SArSize[0]), .SArBurst(SArBurst[0]),
                .SArLen(SArLen[0]), .SRValid(SRValid[0]),
                .SRReady(SRReady[0]), .SRData(SRData[0]),
                .SRResp(SRResp[0]), .SRLast(SRLast[0])
            );
            end
        end
    endgenerate

    // Slots 3, 6, and 7 are deliberately terminating DECERR targets.  Slot
    // 0 remains DECERR unless the optional CPU program ROM is enabled above.
    genvar ErrorSlot;
    generate
        for (ErrorSlot = 0; ErrorSlot < 8; ErrorSlot = ErrorSlot + 1) begin : GError
            if (((ErrorSlot == 0) && !ProgramRomEnable) || (ErrorSlot == 3) ||
                (ErrorSlot == 6) || (ErrorSlot == 7)) begin : GMappedError
                AxiErrorSlave UError (
                    .ACLK(ACLK), .ARESETn(ARESETn),
                    .SAwValid(SAwValid[ErrorSlot]), .SAwReady(SAwReady[ErrorSlot]),
                    .SAwAddr(SAwAddr[ErrorSlot]), .SAwSize(SAwSize[ErrorSlot]),
                    .SAwBurst(SAwBurst[ErrorSlot]), .SAwLen(SAwLen[ErrorSlot]),
                    .SWValid(SWValid[ErrorSlot]), .SWReady(SWReady[ErrorSlot]),
                    .SWData(SWData[ErrorSlot]), .SWLast(SWLast[ErrorSlot]),
                    .SBValid(SBValid[ErrorSlot]), .SBReady(SBReady[ErrorSlot]),
                    .SBResp(SBResp[ErrorSlot]), .SArValid(SArValid[ErrorSlot]),
                    .SArReady(SArReady[ErrorSlot]), .SArAddr(SArAddr[ErrorSlot]),
                    .SArSize(SArSize[ErrorSlot]), .SArBurst(SArBurst[ErrorSlot]),
                    .SArLen(SArLen[ErrorSlot]), .SRValid(SRValid[ErrorSlot]),
                    .SRReady(SRReady[ErrorSlot]), .SRData(SRData[ErrorSlot]),
                    .SRResp(SRResp[ErrorSlot]), .SRLast(SRLast[ErrorSlot])
                );
            end
        end
    endgenerate

endmodule

/* verilator lint_on UNUSEDSIGNAL */
`default_nettype wire
