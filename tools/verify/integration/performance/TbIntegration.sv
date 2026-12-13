/* verilator lint_off PINCONNECTEMPTY */
`timescale 1ns/1ps
`default_nettype none

// Stage 05 CPU-free end-to-end integration test.
//
// This environment deliberately uses only the public cpu_* AXI boundary.  In
// particular, SRAM, DMA payload memory and UART/FIR FIFOs are never modified
// hierarchically by the test.  A small serial driver/decoder is included for
// the UART path; the other paths use the same transaction-level AXI master
// for setup and observation.
/* verilator lint_off TIMESCALEMOD */
/* verilator lint_off BLKSEQ */
/* verilator lint_off INITIALDLY */
/* verilator lint_off SYNCASYNCNET */
/* verilator lint_off WIDTHEXPAND */
/* verilator lint_off WIDTHTRUNC */
/* verilator lint_off UNUSEDPARAM */
/* verilator lint_off UNUSEDSIGNAL */
/* verilator lint_off PROCASSINIT */

module TbIntegration #(parameter bit SplitClock = 1'b0, parameter bit UseDataMemory = 1'b0, parameter int DataBytes = 16384, parameter int DataClockHz = 100000000, parameter int WideDataBits = 32);
  localparam logic [31:0] SramBase = 32'h2000_0000;
  localparam logic [31:0] ApbBase  = 32'h4000_0000;
  localparam logic [31:0] FirBase  = 32'h4002_0000;
  localparam logic [31:0] DmaBase  = 32'h4003_0000;
  localparam logic [31:0] UartData = 32'h4000_4000;
  localparam logic [1:0] Okay   = 2'b00;
  localparam logic [1:0] Slverr = 2'b10;
  localparam logic [1:0] Decerr = 2'b11;
  localparam int Timeout = 3000;
  localparam logic [31:0] Seed = 32'h5eed_0505;

  logic               ACLK = 1'b0, ARESETn = 1'b0;
  logic DataClock = 1'b0;
  always #(500000000.0 / DataClockHz) DataClock = ~DataClock;
  always #(SplitClock ? 6.944 : 5.000) ACLK = ~ACLK;
  wire PeripheralClock = SplitClock ? DataClock : ACLK;

  logic               CpuAwValid, CpuAwReady;
  logic        [31:0] CpuAwAddr; logic [2:0] CpuAwSize; logic [1:0] CpuAwBurst; logic [7:0] CpuAwLen;
  logic               CpuWValid, CpuWReady; logic [31:0] CpuWData; logic CpuWLast;
  logic               CpuBValid, CpuBReady; logic [1:0] CpuBResp;
  logic               CpuArValid, CpuArReady;
  logic        [31:0] CpuArAddr; logic [2:0] CpuArSize; logic [1:0] CpuArBurst; logic [7:0] CpuArLen;
  logic               CpuRValid, CpuRReady; logic [31:0] CpuRData; logic [1:0] CpuRResp; logic CpuRLast;
  logic               UartRxPin, UartTxPin;
  logic               DmaIrq, FirIrq, UartTxIrq, UartRxIrq, UartErrIrq, UartIrq;
  logic               UartTxReq, UartRxReq;
  logic               MemoryAwValid, MemoryAwReady; logic [31:0] MemoryAwAddr;
  logic        [2:0]  MemoryAwSize; logic [1:0] MemoryAwBurst; logic [7:0] MemoryAwLen;
  logic               MemoryWValid, MemoryWReady; logic [31:0] MemoryWData; logic MemoryWLast;
  logic               MemoryBValid, MemoryBReady; logic [1:0] MemoryBResp;
  logic               MemoryArValid, MemoryArReady; logic [31:0] MemoryArAddr;
  logic        [2:0]  MemoryArSize; logic [1:0] MemoryArBurst; logic [7:0] MemoryArLen;
  logic               MemoryRValid, MemoryRReady; logic [31:0] MemoryRData; logic [1:0] MemoryRResp; logic MemoryRLast;

  SocSystem #(.SplitClock(SplitClock), .MemoryEnable(UseDataMemory), .WideDataBits(WideDataBits), .DataBytes(DataBytes)) Dut (
        .WideRequest(DmaWideRequest), .WideResponse(DmaWideResponse),
        .CpuClk(ACLK), .CpuAresetn(ARESETn),
    .ACLK(PeripheralClock), .ARESETn,
    .CpuAwValid, .CpuAwReady, .CpuAwAddr, .CpuAwSize, .CpuAwBurst, .CpuAwLen,
    .CpuWValid, .CpuWReady, .CpuWData, .CpuWLast, .CpuBValid, .CpuBReady, .CpuBResp,
    .CpuArValid, .CpuArReady, .CpuArAddr, .CpuArSize, .CpuArBurst, .CpuArLen,
    .CpuRValid, .CpuRReady, .CpuRData, .CpuRResp, .CpuRLast,
    .UartRxPin, .UartTxPin, .DmaIrq, .FirIrq, .UartTxIrq, .UartRxIrq,
    .UartErrIrq, .UartIrq, .UartTxReq, .UartRxReq,
    .MemoryAwValid, .MemoryAwReady, .MemoryAwAddr, .MemoryAwSize, .MemoryAwBurst, .MemoryAwLen,
    .MemoryWValid, .MemoryWReady, .MemoryWData, .MemoryWLast, .MemoryBValid, .MemoryBReady, .MemoryBResp,
    .MemoryArValid, .MemoryArReady, .MemoryArAddr, .MemoryArSize, .MemoryArBurst, .MemoryArLen,
    .MemoryRValid, .MemoryRReady, .MemoryRData, .MemoryRResp, .MemoryRLast
  );

  WideTypes::RequestT DmaWideRequest, StorageRequest, SeenMemoryRequest, SeenMasterRequest;
  WideTypes::ResponseT DmaWideResponse, StorageResponse, SeenMemoryResponse, SeenMasterResponse;
  logic HoldWide = 0, WideCheckTrace = 0, ThrottleWide = 0;
  logic [31:0] WideRandom=32'h71ac9235;
  always @(negedge PeripheralClock) WideRandom=LfsrNext(WideRandom);
  integer WideDescCount=0;
  logic [31:0] WideDescOrder [0:15];
  WideTypes::RequestT HubWideRequest;
  WideTypes::ResponseT HubWideResponse;
  always_comb begin
    HubWideRequest=DmaWideRequest;
    if (ThrottleWide) begin
      HubWideRequest.WValid=DmaWideRequest.WValid && WideRandom[0];
      HubWideRequest.RReady=DmaWideRequest.RReady && WideRandom[1];
      HubWideRequest.BReady=DmaWideRequest.BReady && WideRandom[2];
    end
    if (HoldWide) HubWideRequest='0;
  end
  localparam int CopyBeatCount = 4096/(WideDataBits/8);
  if (UseDataMemory) begin : GDataMemory
    AxiTypes::RequestT Request;
    AxiTypes::ResponseT Response;
    assign Request.AwValid = MemoryAwValid;
    assign Request.AwAddr = MemoryAwAddr;
    assign Request.AwSize = MemoryAwSize;
    assign Request.AwBurst = MemoryAwBurst;
    assign Request.AwLen = MemoryAwLen;
    assign Request.WValid = MemoryWValid;
    assign Request.WData = MemoryWData;
    assign Request.WLast = MemoryWLast;
    assign Request.BReady = MemoryBReady;
    assign Request.ArValid = MemoryArValid;
    assign Request.ArAddr = MemoryArAddr;
    assign Request.ArSize = MemoryArSize;
    assign Request.ArBurst = MemoryArBurst;
    assign Request.ArLen = MemoryArLen;
    assign Request.RReady = MemoryRReady;
    assign MemoryAwReady = Response.AwReady;
    assign MemoryWReady = Response.WReady;
    assign MemoryBValid = Response.BValid;
    assign MemoryBResp = Response.BResp;
    assign MemoryArReady = Response.ArReady;
    assign MemoryRValid = Response.RValid;
    assign MemoryRData = Response.RData;
    assign MemoryRResp = Response.RResp;
    assign MemoryRLast = Response.RLast;
    if (WideDataBits > 32) begin : GWideMemory
      WideMemoryBus #(.DataBits(WideDataBits)) UBus (
        .Clk(PeripheralClock), .ResetN(ARESETn), .NarrowRequest(Request), .NarrowResponse(Response),
        .WideRequest(HubWideRequest), .WideResponse(HubWideResponse),
        .MemoryRequest(StorageRequest), .MemoryResponse(StorageResponse)
      );
      WideDataMemory #(.MemBytes(DataBytes), .DataBits(WideDataBits)) UMemory (
        .Clk(PeripheralClock), .ResetN(ARESETn), .Request(StorageRequest), .Response(StorageResponse)
      );
      always_comb begin
        DmaWideResponse=HubWideResponse;
        if (ThrottleWide) begin
          DmaWideResponse.WReady=HubWideResponse.WReady && WideRandom[0];
          DmaWideResponse.RValid=HubWideResponse.RValid && WideRandom[1];
          DmaWideResponse.BValid=HubWideResponse.BValid && WideRandom[2];
        end
        if (HoldWide) DmaWideResponse='0;
      end
      assign SeenMemoryRequest=StorageRequest;
      assign SeenMemoryResponse=StorageResponse;
    end else begin : GNarrowMemory
      AxiDataMemory #(.MemBytes(DataBytes)) UMemory (.Clk(PeripheralClock), .ResetN(ARESETn), .Request, .Response);
      assign DmaWideResponse='0;
      assign HubWideResponse='0;
      assign SeenMemoryRequest='0;
      assign SeenMemoryResponse='0;
    end
  end else begin : GNoDataMemory
  assign DmaWideResponse='0;
      assign HubWideResponse='0;
  assign SeenMemoryRequest='0;
  assign SeenMemoryResponse='0;
  // Slot 6 is disabled in this CPU-free BRAM-baseline integration test.
  assign MemoryAwReady = 1'b0; assign MemoryWReady = 1'b0; assign MemoryBValid = 1'b0;
  assign MemoryBResp = 2'b11; assign MemoryArReady = 1'b0; assign MemoryRValid = 1'b0;
  assign MemoryRData = 32'd0; assign MemoryRResp = 2'b11; assign MemoryRLast = 1'b1;

  end

  // 地址等待按真正的AXI引脚核对，正常R/W传输不能混入地址背压。
  always @(posedge PeripheralClock) if (ARESETn && (Dut.UDma.PipeMode || Dut.UDma.MemActive)) begin
    assert (Dut.UDma.PerfEvent[4] == (Dut.UDma.MArValid && !Dut.UDma.MArReady))
      else $fatal(1, "AR wait event differs from AXI pins");
    assert (Dut.UDma.PerfEvent[5] == (Dut.UDma.MAwValid && !Dut.UDma.MAwReady))
      else $fatal(1, "AW wait event differs from AXI pins");
  end

  always_comb begin
    SeenMasterRequest='0; SeenMasterResponse='0;
    SeenMasterRequest.AwValid = Dut.UDma.MAwValid;
    SeenMasterRequest.AwAddr = Dut.UDma.MAwAddr;
    SeenMasterRequest.AwSize = Dut.UDma.MAwSize;
    SeenMasterRequest.AwBurst = Dut.UDma.MAwBurst;
    SeenMasterRequest.AwLen = Dut.UDma.MAwLen;
    SeenMasterRequest.WValid = Dut.UDma.MWValid;
    SeenMasterRequest.WData = 128'(Dut.UDma.MWData);
    SeenMasterRequest.WLast = Dut.UDma.MWLast;
    SeenMasterRequest.BReady = Dut.UDma.MBReady;
    SeenMasterRequest.ArValid = Dut.UDma.MArValid;
    SeenMasterRequest.ArAddr = Dut.UDma.MArAddr;
    SeenMasterRequest.ArSize = Dut.UDma.MArSize;
    SeenMasterRequest.ArBurst = Dut.UDma.MArBurst;
    SeenMasterRequest.ArLen = Dut.UDma.MArLen;
    SeenMasterRequest.RReady = Dut.UDma.MRReady;
    SeenMasterResponse.AwReady = Dut.UDma.MAwReady;
    SeenMasterResponse.WReady = Dut.UDma.MWReady;
    SeenMasterResponse.BValid = Dut.UDma.MBValid;
    SeenMasterResponse.BResp = Dut.UDma.MBResp;
    SeenMasterResponse.ArReady = Dut.UDma.MArReady;
    SeenMasterResponse.RValid = Dut.UDma.MRValid;
    SeenMasterResponse.RData = 128'(Dut.UDma.MRData);
    SeenMasterResponse.RResp = Dut.UDma.MRResp;
    SeenMasterResponse.RLast = Dut.UDma.MRLast;
    if (Dut.UDma.WideActive) begin
      SeenMasterRequest=DmaWideRequest; SeenMasterResponse=DmaWideResponse;
    end
  end
  logic WideWriteHeld=0;
  logic [127:0] WideHeldData=0;
  logic WideHeldLast=0;
  always @(posedge PeripheralClock) begin
    if (ARESETn && WideWriteHeld)
      assert (DmaWideRequest.WValid && DmaWideRequest.WData==WideHeldData && DmaWideRequest.WLast==WideHeldLast)
        else $fatal(1,"wide DMA W payload changed during backpressure");
    WideWriteHeld=ARESETn && DmaWideRequest.WValid && !DmaWideResponse.WReady;
    WideHeldData=DmaWideRequest.WData; WideHeldLast=DmaWideRequest.WLast;
    if (ARESETn && ThrottleWide && DmaWideRequest.WValid)
      assert (HubWideResponse.WReady) else $fatal(1,"test throttle cannot bypass a real downstream W stall");
  end
  always @(posedge PeripheralClock) if (ARESETn && WideCheckTrace &&
      Dut.UDma.MArValid && Dut.UDma.MArReady && Dut.UDma.MArLen==5) begin
    WideDescOrder[WideDescCount]=Dut.UDma.MArAddr;
    WideDescCount++;
  end
  integer DataTicks = 0, CopyFirst = 0, CopyCycles = 0;
  integer CopyReads = 0, CopyWrites = 0, CopyOverlap = 0;
  logic CopyMonitor = 0, CopyStarted = 0;
  integer CopyMasterFirst=0, CopyMasterCycles=0, CopyMasterReads=0, CopyMasterWrites=0;
  logic CopyMasterStarted=0, CopyReadPending=0, CopyReadSeen=0;
  logic CopyWritePending=0, CopyResponsePending=0;
  logic [31:0] CopyExpected [0:20] = '{default:0};
  integer PeriodFirst = 0, PeriodCycles = 0, PeriodReads = 0, PeriodWrites = 0;
  logic PeriodMonitor = 0, PeriodStarted = 0;
  logic signed [15:0] PeriodValues [0:255];
  function automatic logic [15:0] PeriodExpected(input int Index);
    longint signed Sum, Rounded;
    Sum = 0;
    for (int Tap = 0; Tap < 81; Tap++)
      if (Index >= Tap) Sum += 64'($signed(PeriodValues[(Index-Tap)%256])) *
                                  64'($signed(FirCoeffRef[Tap <= 40 ? Tap : 80-Tap]));
    Rounded = Sum < 0 ? -((-Sum + 16384) >>> 15) : ((Sum + 16384) >>> 15);
    if (Rounded > 32767) Rounded = 32767;
    if (Rounded < -32768) Rounded = -32768;
    return 16'(Rounded);
  endfunction
  always @(posedge PeripheralClock) begin
    DataTicks++;
    if (ARESETn && PeriodMonitor) begin
      if (!PeriodStarted && MemoryArValid && MemoryArReady) begin
        PeriodStarted = 1;
        PeriodFirst = DataTicks;
      end
      if (PeriodStarted) begin
        if (MemoryRValid && MemoryRReady) PeriodReads++;
        if (MemoryWValid && MemoryWReady) PeriodWrites++;
        if (MemoryBValid && MemoryBReady && PeriodWrites == DataBytes/8)
          PeriodCycles = DataTicks - PeriodFirst + 1;
      end
    end
    if (ARESETn && CopyMonitor) begin
      begin : MasterObserver
        logic [20:0] Events;
        Events=0;
        Events[1]=CopyReadPending && !CopyReadSeen && !SeenMasterResponse.RValid;
        Events[2]=CopyReadPending && CopyReadSeen && !SeenMasterResponse.RValid;
        Events[3]=SeenMasterResponse.RValid && SeenMasterRequest.RReady;
        Events[4]=SeenMasterRequest.ArValid && !SeenMasterResponse.ArReady;
        Events[5]=SeenMasterRequest.AwValid && !SeenMasterResponse.AwReady;
        Events[6]=SeenMasterRequest.WValid && SeenMasterResponse.WReady;
        Events[7]=CopyWritePending && SeenMasterRequest.WValid && !SeenMasterResponse.WReady;
        Events[8]=CopyResponsePending && !SeenMasterResponse.BValid;
        Events[14]=CopyReadPending && SeenMasterResponse.RValid && !SeenMasterRequest.RReady;
        Events[16]=CopyWritePending && !SeenMasterRequest.WValid;
        Events[17]=CopyReadPending && (CopyReadSeen || SeenMasterResponse.RValid);
        Events[18]=CopyWritePending;
        Events[19]=Events[17] || Events[18];
        Events[20]=Events[17] && Events[18];
        for (int Index=1; Index<21; Index++) if (Events[Index]) CopyExpected[Index]++;
        if (!CopyMasterStarted && SeenMasterRequest.ArValid && SeenMasterResponse.ArReady) begin
          CopyMasterStarted=1; CopyMasterFirst=DataTicks;
        end
        if (Events[3]) begin
          CopyMasterReads++;
          CopyReadSeen=1;
          if (SeenMasterResponse.RLast) CopyReadPending=0;
        end
        if (SeenMasterRequest.ArValid && SeenMasterResponse.ArReady) begin
          CopyReadPending=1; CopyReadSeen=0;
        end
        if (SeenMasterRequest.AwValid && SeenMasterResponse.AwReady) CopyWritePending=1;
        if (Events[6]) begin
          CopyMasterWrites++;
          if (SeenMasterRequest.WLast) begin CopyWritePending=0; CopyResponsePending=1; end
        end
        if (SeenMasterResponse.BValid && SeenMasterRequest.BReady) begin
          CopyResponsePending=0;
          if (CopyMasterWrites==CopyBeatCount) CopyMasterCycles=DataTicks-CopyMasterFirst+1;
        end
      end
      if (!CopyStarted && (WideDataBits>32 ? SeenMemoryRequest.ArValid : MemoryArValid) && (WideDataBits>32 ? SeenMemoryResponse.ArReady : MemoryArReady)) begin
        CopyFirst = DataTicks;
        CopyStarted = 1;
      end
      if (CopyStarted) begin
        if ((WideDataBits>32 ? SeenMemoryResponse.RValid : MemoryRValid) && (WideDataBits>32 ? SeenMemoryRequest.RReady : MemoryRReady)) CopyReads++;
        if ((WideDataBits>32 ? SeenMemoryRequest.WValid : MemoryWValid) && (WideDataBits>32 ? SeenMemoryResponse.WReady : MemoryWReady)) CopyWrites++;
        if ((WideDataBits>32 ? SeenMemoryResponse.RValid : MemoryRValid) && (WideDataBits>32 ? SeenMemoryRequest.RReady : MemoryRReady) && (WideDataBits>32 ? SeenMemoryRequest.WValid : MemoryWValid) && (WideDataBits>32 ? SeenMemoryResponse.WReady : MemoryWReady)) CopyOverlap++;
        if ((WideDataBits>32 ? SeenMemoryResponse.BValid : MemoryBValid) && (WideDataBits>32 ? SeenMemoryRequest.BReady : MemoryBReady) && CopyWrites == CopyBeatCount)
          CopyCycles = DataTicks - CopyFirst + 1;
      end
    end
  end

  integer             Errors = 0;
  integer             CycleCount = 0;
  integer             DmaReadEvents = 0, FirAcceptEvents = 0, FirProduceEvents = 0, DmaWriteEvents = 0;
  integer             ReadFirOverlap = 0, FirWriteOverlap = 0, ThreeWayOverlap = 0;
  integer             PipeDmaReads = 0, PipeFirAccept = 0;
  integer             PipeFirProduce = 0, PipeDmaWrites = 0;
  integer             DmaReadPay = 0, DmaWritePay = 0;
  integer             PipeReadFir = 0, PipeFirWrite = 0;
  integer             PipeFirAw = 0;
  integer             PipeThreeWay = 0, PipeAwThree = 0;
  integer             ReadPayFir = 0;
  integer             PipePayloadThree = 0;
  logic               PipelineMeasureActive = 1'b0;
  integer             CpuStabilityErrors = 0;
  integer             CpuBStalls = 0, CpuRStalls = 0, CpuDmaCompete = 0;
  integer             CpuRrun = 0, CpuRmaxRun = 0;
  integer             DmaReadBytes = 0, DmaWriteBytes = 0;
  integer             StagedMemBytes = 0;
  logic        [31:0] RandState = Seed;
  function automatic [31:0] LfsrNext(input [31:0] X);
    LfsrNext = {X[30:0], X[31] ^ X[21] ^ X[1] ^ X[0]};
  endfunction
  function automatic integer AxiPayloadBytes(input logic [7:0] Axlen,
                                                input logic  [2:0]  Axsize);
    AxiPayloadBytes = (Axlen + 1) * (1 << Axsize);
  endfunction

  // READY/VALID stability monitor for the externally driven CPU channels.
  logic               AwHold, WHold, ArHold, CpuRhold;
  logic        [31:0] RholdDataQ;
  logic        [1:0]  RholdRespQ;
  logic               RholdLastQ;
  logic               CpuAwFire, CpuWFire, CpuArFire, CpuBFire, CpuRFire;
  logic        [31:0] CpuRDataQ; logic [1:0] CpuBresp2Q, CpuRRespQ; logic CpuRLastQ;
  logic        [31:0] AwAddrQ, WDataQ, ArAddrQ;
  logic        [7:0]  AwLenQ, ArLenQ; logic [2:0] AwSizeQ, ArSizeQ;
  wire CpuDmaOverlap;
  if (SplitClock) begin : GLocalCompetition
    // 两个请求都在 CPU 本地域观察，包含 DMA 已经发起但尚未完成的事务。
    assign CpuDmaOverlap = (CpuAwValid || CpuArValid) &&
        (Dut.GSplitCpu.ULocal.MasterRequest[1].AwValid ||
         Dut.GSplitCpu.ULocal.MasterRequest[1].ArValid ||
         Dut.GSplitCpu.ULocal.ULocalBus.UCrossbar.WBusy[1] ||
         Dut.GSplitCpu.ULocal.ULocalBus.UCrossbar.RBusy[1]);
  end else begin : GUnifiedCompetition
    assign CpuDmaOverlap = (CpuArFire || CpuAwFire) &&
        (Dut.DmaMArValid || Dut.DmaMAwValid);
  end
  always @(posedge ACLK) begin
    CpuAwFire = CpuAwValid && CpuAwReady;
    CpuWFire  = CpuWValid && CpuWReady;
    CpuArFire = CpuArValid && CpuArReady;
    CpuBFire  = CpuBValid && CpuBReady;
    CpuRFire  = CpuRValid && CpuRReady;
    CpuBresp2Q  = CpuBResp;
    CpuRDataQ   = CpuRData;
    CpuRRespQ   = CpuRResp;
    CpuRLastQ   = CpuRLast;
    if (CpuRFire) begin
      CpuRrun = CpuRrun + 1;
      if (CpuRrun > CpuRmaxRun) CpuRmaxRun = CpuRrun;
    end else begin
      CpuRrun = 0;
    end
    if (CpuRhold && (!CpuRValid || CpuRData !== RholdDataQ ||
        CpuRResp !== RholdRespQ || CpuRLast !== RholdLastQ)) begin
      CpuStabilityErrors = CpuStabilityErrors + 1;
      $display("[FAIL] CPU R payload changed under backpressure");
    end
    CpuRhold = CpuRValid && !CpuRReady;
    RholdDataQ = CpuRData;
    RholdRespQ = CpuRResp;
    RholdLastQ = CpuRLast;
    RandState = LfsrNext(RandState);
    if (CpuBValid && !CpuBReady) CpuBStalls = CpuBStalls + 1;
    if (CpuRValid && !CpuRReady) CpuRStalls = CpuRStalls + 1;
    if (CpuDmaOverlap)
      CpuDmaCompete = CpuDmaCompete + 1;
    if (AwHold && (!CpuAwValid || CpuAwAddr !== AwAddrQ || CpuAwLen !== AwLenQ || CpuAwSize !== AwSizeQ)) begin
      CpuStabilityErrors = CpuStabilityErrors + 1; $display("[FAIL] AW payload changed under backpressure");
    end
    if (WHold && (!CpuWValid || CpuWData !== WDataQ)) begin
      CpuStabilityErrors = CpuStabilityErrors + 1; $display("[FAIL] W payload changed under backpressure");
    end
    if (ArHold && (!CpuArValid || CpuArAddr !== ArAddrQ || CpuArLen !== ArLenQ || CpuArSize !== ArSizeQ)) begin
      CpuStabilityErrors = CpuStabilityErrors + 1; $display("[FAIL] AR payload changed under backpressure");
    end
    AwHold <= CpuAwValid && !CpuAwReady; AwAddrQ <= CpuAwAddr; AwLenQ <= CpuAwLen; AwSizeQ <= CpuAwSize;
    WHold <= CpuWValid && !CpuWReady; WDataQ <= CpuWData;
    ArHold <= CpuArValid && !CpuArReady; ArAddrQ <= CpuArAddr; ArLenQ <= CpuArLen; ArSizeQ <= CpuArSize;
  end

  always @(posedge PeripheralClock) begin
    CycleCount = CycleCount + 1;
    if (Dut.DmaMArValid && Dut.DmaMArReady) DmaReadEvents = DmaReadEvents + 1;
    if (Dut.DmaMArValid && Dut.DmaMArReady)
      DmaReadBytes = DmaReadBytes + AxiPayloadBytes(Dut.DmaMArLen,Dut.DmaMArSize);
    if (Dut.FdInValid && Dut.FdInReady) FirAcceptEvents = FirAcceptEvents + 1;
    if (Dut.FdOutValid && Dut.FdOutReady) FirProduceEvents = FirProduceEvents + 1;
    if (Dut.DmaMAwValid && Dut.DmaMAwReady) DmaWriteEvents = DmaWriteEvents + 1;
    if (Dut.DmaMAwValid && Dut.DmaMAwReady)
      DmaWriteBytes = DmaWriteBytes + AxiPayloadBytes(Dut.DmaMAwLen,Dut.DmaMAwSize);
    if ((Dut.DmaMArValid && Dut.DmaMArReady) && (Dut.FdInValid && Dut.FdInReady)) ReadFirOverlap = ReadFirOverlap + 1;
    if ((Dut.FdOutValid && Dut.FdOutReady) && (Dut.DmaMAwValid && Dut.DmaMAwReady)) FirWriteOverlap = FirWriteOverlap + 1;
    if ((Dut.DmaMArValid && Dut.DmaMArReady) && (Dut.FdInValid && Dut.FdInReady) && (Dut.DmaMAwValid && Dut.DmaMAwReady)) ThreeWayOverlap = ThreeWayOverlap + 1;
    if (PipelineMeasureActive) begin
      if (Dut.DmaMArValid && Dut.DmaMArReady) PipeDmaReads = PipeDmaReads + 1;
      if (Dut.DmaMRValid && Dut.DmaMRReady) DmaReadPay = DmaReadPay + 1;
      if (Dut.FdInValid && Dut.FdInReady) PipeFirAccept = PipeFirAccept + 1;
      if (Dut.FdOutValid && Dut.FdOutReady) PipeFirProduce = PipeFirProduce + 1;
      if (Dut.DmaMAwValid && Dut.DmaMAwReady) PipeDmaWrites = PipeDmaWrites + 1;
      if (Dut.DmaMWValid && Dut.DmaMWReady) DmaWritePay = DmaWritePay + 1;
      if ((Dut.DmaMArValid && Dut.DmaMArReady) &&
          (Dut.FdInValid && Dut.FdInReady))
        PipeReadFir = PipeReadFir + 1;
      if ((Dut.FdOutValid && Dut.FdOutReady) &&
          (Dut.DmaMAwValid && Dut.DmaMAwReady))
        PipeFirAw = PipeFirAw + 1;
      // Payload overlaps use the actual AXI R/W data handshakes.  AW/AR
      // metrics above remain visible as strict address-channel evidence.
      if ((Dut.FdOutValid && Dut.FdOutReady) &&
          (Dut.DmaMWValid && Dut.DmaMWReady))
        PipeFirWrite = PipeFirWrite + 1;
      if ((Dut.DmaMArValid && Dut.DmaMArReady) &&
          (Dut.FdInValid && Dut.FdInReady) &&
          (Dut.DmaMWValid && Dut.DmaMWReady))
        PipeThreeWay = PipeThreeWay + 1;
      if ((Dut.DmaMArValid && Dut.DmaMArReady) &&
          (Dut.FdInValid && Dut.FdInReady) &&
          (Dut.DmaMAwValid && Dut.DmaMAwReady))
        PipeAwThree = PipeAwThree + 1;
      if ((Dut.DmaMRValid && Dut.DmaMRReady) &&
          (Dut.FdInValid && Dut.FdInReady))
        ReadPayFir = ReadPayFir + 1;
      if ((Dut.DmaMRValid && Dut.DmaMRReady) &&
          (Dut.FdInValid && Dut.FdInReady) &&
          (Dut.DmaMWValid && Dut.DmaMWReady))
        PipePayloadThree = PipePayloadThree + 1;
    end
  end

  task automatic Fail(input string Msg);
    begin Errors = Errors + 1; $display("[FAIL @%0t] %s", $time, Msg); $fatal(1, "soc integration failure"); end
  endtask
  task automatic CheckResp(input logic [1:0] Got, input logic [1:0] Want, input string Msg);
    if (Got !== Want) Fail($sformatf("%s got=%b want=%b", Msg, Got, Want));
  endtask
  task automatic WaitCycles(input int N);
    repeat (N) @(posedge ACLK);
  endtask

  task automatic WaitBResponse(output logic [1:0] Resp, input string Label);
    int                 N;
    begin
      // Force an initial bubble, then apply a deterministic LFSR pattern.
      // This exercises BVALID hold and makes the measured stall count
      // independent of simulator scheduling.
      @(negedge ACLK); CpuBReady=1'b0;
      N=0;
      while (1) begin
        @(posedge ACLK); #1;
        if (CpuBFire) break;
        N=N+1; if(N>Timeout) Fail($sformatf("%s B timeout",Label));
        @(negedge ACLK);
        RandState = LfsrNext(RandState);
        CpuBReady = (RandState[2:0] != 3'b000);
      end
      Resp=CpuBresp2Q; @(negedge ACLK); CpuBReady=1'b0;
    end
  endtask

  task automatic CpuWrite(input logic [31:0] Addr, input logic [31:0] Data,
                           input logic  [2:0]  Size, input logic [1:0] Burst,
                           input logic  [7:0]  Len, output logic [1:0] Resp);
    int                 N; int I;
    begin
      @(negedge ACLK);
      CpuAwAddr=Addr; CpuAwSize=Size; CpuAwBurst=Burst; CpuAwLen=Len; CpuAwValid=1'b1;
      N=0; while (1) begin @(posedge ACLK); #1; if (CpuAwFire) break; N=N+1; if(N>Timeout) Fail("CPU AW timeout"); end
      @(negedge ACLK); CpuAwValid=1'b0;
      CpuWValid=1'b1;
      for (I=0;I<=Len;I=I+1) begin
        CpuWData=Data + I; CpuWLast=(I==Len); N=0;
        while (1) begin @(posedge ACLK); #1; if (CpuWFire) break; N=N+1; if(N>Timeout) Fail("CPU W timeout"); end
        @(negedge ACLK);
      end
      CpuWValid=1'b0; CpuWLast=1'b0;
      WaitBResponse(Resp,"CPU single");
    end
  endtask

  task automatic CpuWriteWords(input logic [31:0] Addr, input logic [31:0] WordsLocal[], input int Count, output logic [1:0] Resp);
    int                 N; int I;
    begin
      @(negedge ACLK);
      CpuAwAddr=Addr; CpuAwSize=3'd2; CpuAwBurst=2'b01; CpuAwLen=Count-1; CpuAwValid=1'b1;
      N=0; while (1) begin @(posedge ACLK); #1; if (CpuAwFire) break; N=N+1; if(N>Timeout) Fail("CPU burst AW timeout"); end
      @(negedge ACLK); CpuAwValid=1'b0; CpuWValid=1'b1;
      for(I=0;I<Count;I=I+1) begin
        CpuWData=WordsLocal[I]; CpuWLast=(I==Count-1); N=0;
        while(1) begin @(posedge ACLK); #1; if(CpuWFire) break; N=N+1; if(N>Timeout) Fail("CPU burst W timeout"); end
        @(negedge ACLK);
      end
      CpuWValid=0; CpuWLast=0;
      WaitBResponse(Resp,"CPU burst");
    end
  endtask

  task automatic CpuRead(input logic [31:0] Addr, input logic [2:0] Size,
                          input logic  [1:0]  Burst, input logic [7:0] Len,
                          output logic [1:0]  Resp);
    int                 N; int I;
    begin
      @(negedge ACLK);
      CpuArAddr=Addr; CpuArSize=Size; CpuArBurst=Burst; CpuArLen=Len; CpuArValid=1;
      N=0; while(1) begin @(posedge ACLK); #1; if(CpuArFire) break; N=N+1; if(N>Timeout) Fail("CPU AR timeout"); end
      @(negedge ACLK); CpuArValid=0; CpuRReady=0;
      for(I=0;I<=Len;I=I+1) begin
        N=0;
        while(1) begin
          @(negedge ACLK);
          RandState = LfsrNext(RandState);
          CpuRReady = (RandState[3:0] != 4'b0000);
          @(posedge ACLK); #1;
          if(CpuRFire) break;
          N=N+1; if(N>Timeout) Fail("CPU R timeout");
        end
        Rd[I]=CpuRDataQ; Resp=CpuRRespQ;
        if (CpuRLastQ !== (I==Len)) Fail($sformatf("CPU RLAST mismatch i=%0d len=%0d rlast=%b data=%08x",I,Len,CpuRLastQ,CpuRDataQ));
      end
      @(negedge ACLK); CpuRReady=0;
    end
  endtask

  task automatic CsrWrite(input logic [31:0] A, input logic [31:0] D);
    logic        [1:0]  R; begin CpuWrite(A,D,3'd2,2'b00,0,R); CheckResp(R,Okay,"CSR write"); end
  endtask
  task automatic CsrWriteResp(input logic [31:0] A, input logic [31:0] D, input logic [1:0] E);
    logic        [1:0]  R; begin CpuWrite(A,D,3'd2,2'b00,0,R); CheckResp(R,E,"CSR write response"); end
  endtask
  task automatic CsrRead(input logic [31:0] A, output logic [31:0] D);
    logic        [1:0]  R; begin CpuRead(A,3'd2,2'b00,0,R); CheckResp(R,Okay,"CSR read"); D=Rd[0]; end
  endtask
  task automatic DmaWrite(input int Ch, input int Off, input logic [31:0] D);
    CsrWrite(DmaBase + 32'h100 + Ch*32'h80 + Off,D);
  endtask
  task automatic DmaWaitDone(input int Ch);
    logic        [31:0] St, Code; int N;
    begin
      N=0; St=0;
      while ((St[4]===1'b0) && (St[5]===1'b0)) begin
        CsrRead(DmaBase+32'h100+Ch*32'h80+32'h24,St);
        WaitCycles(1); N=N+1;
        if(N>Timeout) Fail($sformatf("DMA%0d completion timeout status=%08x",Ch,St));
      end
      if(St[5]) begin
        CsrRead(DmaBase+32'h100+Ch*32'h80+32'h50,Code);
        Fail($sformatf("DMA%0d reported error status=%08x code=%0d",Ch,St,Code));
      end
    end
  endtask

  task automatic FirWrite(input int Off, input logic [31:0] D); begin CsrWrite(FirBase+Off,D); end endtask
  task automatic UartWrite(input int Off, input logic [31:0] D); begin CsrWrite(ApbBase+32'h4000+Off,D); end endtask

  // 8-N-1 serial stimulus. BAUD_DIV=0 means 16 ACLK cycles/bit.
  task automatic UartSendByte(input logic [7:0] B);
    int                 K; begin UartRxPin=0; repeat(16) @(posedge PeripheralClock); for(K=0;K<8;K=K+1) begin UartRxPin=B[K]; repeat(16) @(posedge PeripheralClock); end UartRxPin=1; repeat(16) @(posedge PeripheralClock); end
  endtask
  task automatic UartSendSamples8;
    int                 J;
    begin
      // UART carries each Q1.15 sample as little-endian low/high bytes.
      for (J=0;J<8;J=J+1) begin
        UartSendByte(FirSamples[J][7:0]);
        UartSendByte(FirSamples[J][15:8]);
      end
    end
  endtask
  logic               UartRxArmed, UartRxDone;
  logic        [7:0]  UartTxSeen[0:3];
  // Arm before DMA START while TXD is demonstrably idle-high. Each byte then
  // waits for a fresh high-to-low start transition and samples at bit center.
  task automatic UartRecvStream4;
    int                 K, J, N;
    begin
      UartRxArmed = 1'b0;
      UartRxDone = 1'b0;
      N = 0;
      while (UartTxPin !== 1'b1) begin @(posedge PeripheralClock); N=N+1; if(N>Timeout) Fail("UART TX idle-high arm timeout"); end
      UartRxArmed = 1'b1;
      for (J=0; J<4; J=J+1) begin
        N = 0;
        while (UartTxPin !== 1'b0) begin @(posedge PeripheralClock); N=N+1; if(N>Timeout) Fail($sformatf("UART TX byte %0d start timeout",J)); end
        // Falling edge marks the start-bit boundary; data bit 0 is centered
        // 1.5 bit periods later (8 + 16 cycles at BAUD_DIV=0).
        repeat(24) @(posedge PeripheralClock);
        for (K=0; K<8; K=K+1) begin UartTxSeen[J][K] = UartTxPin; repeat(16) @(posedge PeripheralClock); end
        if (UartTxPin !== 1'b1) Fail($sformatf("UART TX byte %0d stop bit error",J));
      end
      UartRxDone = 1'b1;
    end
  endtask

  logic        [31:0] WordsA[0:255]; logic [31:0] Rd[0:255];
  logic signed [15:0] FirSamples[0:255];
  logic signed [15:0] FirExpected[0:255];
  logic signed [15:0] FirCoeffRef[0:40];
  logic signed [15:0] StagedOut[0:7];
  logic        [7:0]  UartBytes[0:3];
  logic        [1:0]  Rr;
  integer             I;

  initial begin
    CpuAwValid=0; CpuWValid=0; CpuWLast=0; CpuBReady=0; CpuArValid=0; CpuRReady=0;
    CpuRhold=0; RholdDataQ=0; RholdRespQ=0; RholdLastQ=0;
    CpuAwAddr=0; CpuAwSize=0; CpuAwBurst=0; CpuAwLen=0; CpuWData=0;
    CpuArAddr=0; CpuArSize=0; CpuArBurst=0; CpuArLen=0; UartRxPin=1;
    repeat(5) @(posedge ACLK); ARESETn=1; repeat(3) @(posedge ACLK);

    // 1. Real SRAM burst path and terminating DECERR slot.
    for(I=0;I<8;I=I+1) WordsA[I]=32'h1000_0000+I*32'h0101_0101;
    CpuWriteWords(SramBase+32'h20,WordsA,8,Rr); CheckResp(Rr,Okay,"SRAM burst write");
    CpuRead(SramBase+32'h20,3'd2,2'b01,7,Rr); CheckResp(Rr,Okay,"SRAM burst read");
    if (CpuRmaxRun < 2)
      Fail($sformatf("CPU read test did not observe consecutive R handshakes max_run=%0d",CpuRmaxRun));
    $display("CPU R handshake coverage: consecutive_max=%0d",CpuRmaxRun);
    for(I=0;I<8;I=I+1) if(Rd[I]!==WordsA[I]) Fail($sformatf("SRAM mismatch beat %0d",I));
    CpuWrite(SramBase+32'h40,32'hdead_beef,3'd2,2'b00,0,Rr); CheckResp(Rr,Okay,"SRAM single write");
    CpuRead(32'h4001_0000,3'd2,2'b00,0,Rr); CheckResp(Rr,Decerr,"unimplemented slot DECERR read");

    // 2. DMA memory-to-memory, using only its CSR AXI port for configuration.
    // The 512-byte transfer is deliberately long enough to overlap a CPU
    // SRAM read.  Both transactions are checked through public AXI responses.
    for(I=0;I<128;I=I+1) WordsA[I]=32'hA500_0000+I*32'h0102_0304;
    CpuWriteWords(SramBase+32'h1000,WordsA,128,Rr);
    CsrWrite(DmaBase+32'h008,32'h1); // GLOBAL_ENABLE
    DmaWrite(0,32'h00,SramBase+32'h1000); DmaWrite(0,32'h04,SramBase+32'h2000);
    DmaWrite(0,32'h08,512); DmaWrite(0,32'h0c,32'h0000_00b0); DmaWrite(0,32'h20,1);
    // This read is issued while channel 0 is active and targets the same
    // SRAM slave, exercising crossbar arbitration and response ownership.
    CpuRead(SramBase+32'h1000,3'd2,2'b01,63,Rr); CheckResp(Rr,Okay,"CPU/DMA competing SRAM read");
    for(I=0;I<64;I=I+1) if(Rd[I]!==WordsA[I]) Fail($sformatf("CPU/DMA overlap read mismatch %0d",I));
    DmaWaitDone(0);
    CpuRead(SramBase+32'h2100,3'd2,2'b01,63,Rr); CheckResp(Rr,Okay,"DMA SRAM destination read");
    for(I=0;I<64;I=I+1) if(Rd[I]!==WordsA[64+I]) Fail($sformatf("DMA memory copy mismatch %0d",64+I));

    // 3. Real 512-byte MEMORY -> FIR -> MEMORY pipeline.  This is one DMA
    // channel using CONFIG.bit18, not two independent generic stream jobs.
    // The job crosses eight 64-byte pipeline blocks and therefore exercises
    // the four-bank fill/send/collect/drain machinery.
    FirWrite(32'h00c,15);
    for(I=0;I<41;I=I+1) begin
      FirCoeffRef[I]=16'sd0;
      if (I==0)  FirCoeffRef[I]=16'sd8192;
      if (I==1)  FirCoeffRef[I]=-16'sd4096;
      if (I==2)  FirCoeffRef[I]=16'sd4096;
      if (I==3)  FirCoeffRef[I]=-16'sd2048;
      if (I==10) FirCoeffRef[I]=16'sd16384;
      if (I==40) FirCoeffRef[I]=16'sd8192;
      FirWrite(32'h100+I*4,{{16{FirCoeffRef[I][15]}},FirCoeffRef[I]});
    end
    FirWrite(32'h004,1); // COMMIT
    for(I=0;I<256;I=I+1) begin
      FirSamples[I] = $signed(((I*977) % 24000) - 12000);
      if ((I % 11)==0) FirSamples[I] = -16'sd12000;
      if ((I % 17)==0) FirSamples[I] = 16'sd12000;
    end
    for(I=0;I<128;I=I+1) begin
      WordsA[I] = 32'd0;
      WordsA[I][15:0] = FirSamples[2*I];
      WordsA[I][31:16] = FirSamples[2*I+1];
    end
    CpuWriteWords(SramBase+32'h2800,WordsA,128,Rr);
    DmaWrite(0,32'h00,SramBase+32'h2800);
    DmaWrite(0,32'h04,SramBase+32'h3000);
    DmaWrite(0,32'h08,512);
    // MEM source/destination, source+destination increment, done IRQ,
    // RESET_FIR_STATE and FIR_PIPELINE.  CHECK_EPOCH is intentionally off;
    // the separate bit-exact result check below covers all 256 samples.
    DmaWrite(0,32'h0c,32'h0004_02b0);
    PipelineMeasureActive = 1'b1;
    DmaWrite(0,32'h20,1);
    if (SplitClock) begin
      CpuRead(SramBase+32'h2800,3'd2,2'b01,15,Rr);
      CheckResp(Rr,Okay,"CPU SRAM read during DMA");
    end
    DmaWaitDone(0);
    PipelineMeasureActive = 1'b0;
    CpuRead(SramBase+32'h3000,3'd2,2'b01,127,Rr); CheckResp(Rr,Okay,"FIR pipeline output read");

    // Independent 81-tap fixed-point and real-valued references.  The
    // integer path follows the documented half-away-from-zero rounding and
    // saturation rules; no DUT internal state is inspected.
    begin : FirReferenceBlock
      longint signed Acc, Sum, Prod, Mag, RoundedMag, Rounded;
      real RealAcc, RealTerm, Err, MaxErr;
      integer             SatRef;
      MaxErr = 0.0; SatRef = 0;
      for (I=0;I<256;I=I+1) begin
        Acc = 0; RealAcc = 0.0;
        for (int K=0;K<40;K=K+1) begin
          Sum = ((I-K)>=0 ? $signed(FirSamples[I-K]) : 0)
              + ((I-80+K)>=0 ? $signed(FirSamples[I-80+K]) : 0);
          Prod = Sum * $signed(FirCoeffRef[K]);
          Acc = Acc + Prod;
          RealTerm = (I-K)>=0 ? $itor($signed(FirSamples[I-K]))/32768.0 : 0.0;
          RealAcc = RealAcc + RealTerm * ($itor($signed(FirCoeffRef[K]))/32768.0);
          RealTerm = (I-80+K)>=0 ? $itor($signed(FirSamples[I-80+K]))/32768.0 : 0.0;
          RealAcc = RealAcc + RealTerm * ($itor($signed(FirCoeffRef[K]))/32768.0);
        end
        Prod = ((I-40)>=0 ? $signed(FirSamples[I-40]) : 0) * $signed(FirCoeffRef[40]);
        Acc = Acc + Prod;
        if ((I-40)>=0) RealAcc = RealAcc +
          ($itor($signed(FirSamples[I-40]))/32768.0) *
          ($itor($signed(FirCoeffRef[40]))/32768.0);
        if (Acc < 0) Mag = -Acc; else Mag = Acc;
        RoundedMag = (Mag + (64'sd1 <<< 14)) >>> 15;
        Rounded = (Acc < 0) ? -RoundedMag : RoundedMag;
        if (Rounded > 32767) begin FirExpected[I]=16'sh7fff; SatRef=SatRef+1; end
        else if (Rounded < -32768) begin FirExpected[I]=-16'sd32768; SatRef=SatRef+1; end
        else FirExpected[I]=Rounded[15:0];
        Err = ($itor($signed(FirExpected[I]))/32768.0) - RealAcc;
        if (Err < 0.0) Err = -Err;
        if (Err > MaxErr) MaxErr = Err;
      end
      for(I=0;I<256;I=I+1) begin
        if (Rd[I/2][(I%2)*16 +: 16] !== FirExpected[I])
          Fail($sformatf("FIR bit-exact mismatch %0d got=%04x want=%04x",I,Rd[I/2][(I%2)*16 +: 16],FirExpected[I]));
      end
      $display("FIR reference: samples=256 saturations=%0d max_abs_error_fs=%0.6f%%",SatRef,MaxErr*100.0);
      if ((MaxErr*100.0) >= 0.1) Fail("FIR real reference error exceeds 0.1% full scale");
    end
    $display("FIR pipeline window: samples_in=%0d samples_out=%0d DMA_AR=%0d DMA_R=%0d FIR_in=%0d FIR_out=%0d DMA_AW=%0d DMA_W=%0d",
             PipeFirAccept,PipeFirProduce,
             PipeDmaReads,DmaReadPay,
             PipeFirAccept,PipeFirProduce,
             PipeDmaWrites,DmaWritePay);
    $display("FIR pipeline address overlaps: AR/FIR=%0d FIR/AW=%0d AR/FIR/AW=%0d; mixed AR/FIR/W=%0d",
             PipeReadFir,PipeFirAw,
             PipeAwThree,PipeThreeWay);
    $display("FIR pipeline payload overlaps: R/FIR=%0d FIR/W=%0d R/FIR/W=%0d",
             ReadPayFir,PipeFirWrite,
             PipePayloadThree);
    if (PipeFirAccept != 256 || PipeFirProduce != 256)
      Fail($sformatf("FIR pipeline sample count mismatch in=%0d out=%0d",
                     PipeFirAccept,PipeFirProduce));
    // The fixed SRAM model can phase all FIR output handshakes ahead of W
    // after the DMA send/collect decoupling. Require real R/FIR payload
    // overlap here; the 256-sample DDR regression checks three-way overlap
    // under a fixed waiting model, and tb_dma_6ch checks stage windows.
    if (ReadPayFir == 0)
      Fail($sformatf("FIR pipeline read/FIR payload overlap missing R/FIR=%0d",
                     ReadPayFir));

    // UART remains a CPU peripheral; DMA scalar/UART encodings are not supported.
    begin
      logic [31:0] Status;
      DmaWrite(3,32'h08,4); DmaWrite(3,32'h0c,32'h0000_00a2); DmaWrite(3,32'h20,1);
      CsrRead(DmaBase+32'h280+32'h24,Status);
      while (!Status[5]) CsrRead(DmaBase+32'h280+32'h24,Status);
      DmaWrite(3,32'h20,8);
    end

    // CPU 通过跨域接口填充、DMA 在数据域搬运，再由 CPU 逐拍读回比较。
    if (UseDataMemory) begin
      for (int Chunk=0; Chunk<4; Chunk++) begin
        for (I=0; I<256; I=I+1) WordsA[I] = 32'h7ac0_0000 ^ ((Chunk*256+I) * 32'h0101_07);
        CpuWriteWords(32'h6000_0000 + 32'(Chunk*1024), WordsA, 256, Rr);
        CheckResp(Rr, Okay, "data BRAM initialization");
      end
      CsrWrite(DmaBase+32'h008,32'h2); // Explicit idle clear for the common DMA monitor.
      CopyMonitor = 1;
      DmaWrite(0,32'h20,8);
      DmaWrite(0,32'h00,32'h6000_0000);
      DmaWrite(0,32'h04,32'h6000_0000 + 32'(DataBytes/2));
      DmaWrite(0,32'h08,4096);
      DmaWrite(0,32'h0c,32'h0000_00b0);
      DmaWrite(0,32'h20,1);
      DmaWaitDone(0);
      CopyMonitor = 0;
      if (CopyReads != CopyBeatCount || CopyWrites != CopyBeatCount || CopyCycles <= 0 || CopyOverlap == 0)
        Fail("data BRAM copy counters mismatch");
      for (int Chunk=0; Chunk<4; Chunk++) begin
        CpuRead(32'h6000_0000 + 32'(DataBytes/2) + 32'(Chunk*1024),3'd2,2'b01,255,Rr);
        CheckResp(Rr, Okay, "data BRAM DMA readback");
        for (I=0; I<256; I=I+1)
          if (Rd[I] !== (32'h7ac0_0000 ^ ((Chunk*256+I) * 32'h0101_07)))
            Fail($sformatf("data BRAM copy mismatch chunk=%0d beat=%0d", Chunk, I));
      end
      begin : CopyCounterCheck
        logic [31:0] Counters [0:20];
        logic [31:0] Total;
        for (int Index=0; Index<21; Index++) CsrRead(DmaBase+32'h038+32'(Index*4),Counters[Index]);
        if (Counters[3]!=CopyReads || Counters[6]!=CopyWrites) Fail("common DMA monitor payload counts disagree");
        for (int Index=1; Index<21; Index++)
          if (Counters[Index]!=CopyExpected[Index]) Fail($sformatf("DMA counter %0d differs from independent master-port observer: %0d/%0d",Index,Counters[Index],CopyExpected[Index]));
        if (CopyMasterReads!=CopyBeatCount || CopyMasterWrites!=CopyBeatCount || CopyMasterCycles<=0)
          Fail("DMA master window missing payload");
        $display("PERF_DMA_MASTER cycles=%0d read_beats=%0d write_beats=%0d overlap=%0d data_hz=%0d",CopyMasterCycles,CopyMasterReads,CopyMasterWrites,Counters[20],DataClockHz);
        if (Counters[17]!=Counters[3]+Counters[2]+Counters[14] ||
            Counters[18]!=Counters[6]+Counters[7]+Counters[16] ||
            Counters[19]!=Counters[17]+Counters[18]-Counters[20]) Fail("common DMA data phase accounting mismatch");
        if (Counters[9]!=0 || Counters[11]!=0 || Counters[15]!=0) Fail("memory copy counted FIR or removed scheduling events");
        CsrRead(DmaBase+32'h028,Total); if (Total!=4096) Fail("memory copy committed byte count mismatch");
        $display("PERF_DMA_COPY cycles=%0d r_beats=%0d w_beats=%0d r_first=%0d r_bubble=%0d r_bp=%0d ar_wait=%0d aw_wait=%0d w_bp=%0d w_gap=%0d b_wait=%0d r_active=%0d w_active=%0d rw_union=%0d rw_overlap=%0d",
                 Counters[0],Counters[3],Counters[6],Counters[1],Counters[2],Counters[14],Counters[4],Counters[5],Counters[7],Counters[16],Counters[8],Counters[17],Counters[18],Counters[19],Counters[20]);
      end
      $display("PERF_DMA_WIDTH bits=%0d bytes=4096",WideDataBits);
      $display("PERF_BRAM_COPY bytes_per_direction=4096 cycles=%0d read_beats=%0d write_beats=%0d overlap=%0d data_hz=%0d", CopyCycles, CopyReads, CopyWrites, CopyOverlap, DataClockHz);
      $display("BRAM INTEGRATION PASS bytes=4096 cpu_hz=72000000 data_hz=%0d", DataClockHz);
      begin : PeriodTest
        logic [31:0] Random;
        Random = 32'h928ac415;
        for (int Index=0; Index<256; Index++) begin
          Random = Random * 32'd1664525 + 32'd1013904223;
          PeriodValues[Index] = 16'(Random >> 16);
        end
        PeriodValues[0] = 16'sh7fff; PeriodValues[1] = 16'sh8000;
        PeriodValues[2] = -16'sd1; PeriodValues[3] = 0;
        // CPU通过正常AXI填满输入区，使用完整int16，不缩窄数据或绕过BRAM。
        for (int Chunk=0; Chunk<DataBytes/2048; Chunk++) begin
          for (I=0; I<256; I++)
            WordsA[I] = {PeriodValues[(2*I+1)%256], PeriodValues[(2*I)%256]};
          CpuWriteWords(32'h60000000 + 32'(Chunk*1024), WordsA, 256, Rr);
          CheckResp(Rr, Okay, "periodic FIR input");
        end
        DmaWrite(0,32'h20,8);
        DmaWrite(0,32'h00,32'h60000000);
        DmaWrite(0,32'h04,32'h60000000 + 32'(DataBytes/2));
        DmaWrite(0,32'h08,32'(DataBytes/2));
        DmaWrite(0,32'h0c,32'h000402b0);
        PeriodMonitor = 1;
        DmaWrite(0,32'h20,1);
        DmaWaitDone(0);
        PeriodMonitor = 0;
        for (int Chunk=0; Chunk<DataBytes/2048; Chunk++) begin
          CpuRead(32'h60000000 + 32'(DataBytes/2+Chunk*1024),3'd2,2'b01,255,Rr);
          CheckResp(Rr, Okay, "periodic FIR readback");
          for (I=0; I<512; I++)
            if (Rd[I/2][(I%2)*16 +: 16] !== PeriodExpected(Chunk*512+I))
              Fail($sformatf("periodic FIR mismatch sample=%0d",Chunk*512+I));
        end
        if (PeriodReads != DataBytes/8 || PeriodWrites != DataBytes/8 || PeriodCycles == 0)
          Fail("periodic FIR payload accounting");
        $display("PERF_PERIODIC_FIR samples=%0d period=256 bits=16 cycles=%0d read_beats=%0d write_beats=%0d data_hz=%0d", DataBytes/4, PeriodCycles, PeriodReads, PeriodWrites, DataClockHz);
      end

    end

    if (UseDataMemory && WideDataBits>32) begin : WideChecks
      logic [31:0] Src, Dst, Desc, Status, Code;
      logic [5:0] Seen;
      integer Channel;
      HoldWide=1; WideCheckTrace=1; ThrottleWide=1;
      for (int Ch=0; Ch<6; Ch++) begin
        Src=32'h60000000+Ch*256; Dst=32'h60002000+Ch*256; Desc=32'h60001800+Ch*64;
        for (int K=0; K<32; K++) WordsA[K]=32'h53100000^(Ch<<16)^(K*32'h010307);
        CpuWriteWords(Src,WordsA,32,Rr); CheckResp(Rr,Okay,"wide chain input");
        WordsA[0]=Src; WordsA[1]=Dst; WordsA[2]=64; WordsA[3]=32'h000301b0;
        WordsA[4]=Desc+32; WordsA[5]=32'h444d4131; WordsA[6]=0; WordsA[7]=0;
        CpuWriteWords(Desc,WordsA,8,Rr); CheckResp(Rr,Okay,"wide chain first descriptor");
        WordsA[0]=Src+64; WordsA[1]=Dst+64; WordsA[3]=32'h000201b0; WordsA[4]=0;
        CpuWriteWords(Desc+32,WordsA,8,Rr); CheckResp(Rr,Okay,"wide chain tail");
        DmaWrite(Ch,32'h20,8); DmaWrite(Ch,32'h10,Desc);
        DmaWrite(Ch,32'h0c,32'h1c0); DmaWrite(Ch,32'h20,1);
      end
      HoldWide=0;
      // CPU narrow reads share the same physical BRAM while the DMA uses its wide port.
      CpuRead(32'h60000000,3'd2,2'b01,31,Rr); CheckResp(Rr,Okay,"CPU read during wide DMA");
      for (int K=0; K<32; K++) if (Rd[K] !== (32'h53100000^(K*32'h010307))) Fail("CPU/wide read data mixed");
      for (int Ch=0; Ch<6; Ch++) DmaWaitDone(Ch);
      WideCheckTrace=0;
      if (WideDescCount!=12) Fail("wide six-channel descriptor count");
      for (int Round=0; Round<2; Round++) begin
        Seen=0;
        for (int Node=0; Node<6; Node++) begin
          Channel=int'((WideDescOrder[Round*6+Node]-32'h60001800)>>6);
          if (Channel<0 || Channel>=6 || Seen[Channel]) Fail("wide descriptor scheduling order");
          Seen[Channel]=1;
        end
        if (Seen!=6'b111111) Fail("wide descriptor round missed channel");
      end
      for (int Ch=0; Ch<6; Ch++) begin
        CpuRead(32'h60002000+Ch*256,3'd2,2'b01,31,Rr); CheckResp(Rr,Okay,"wide chain output");
        for (int K=0; K<32; K++) if (Rd[K] !== (32'h53100000^(Ch<<16)^(K*32'h010307))) Fail("wide chain data mismatch");
      end
      $display("WIDE_CHAIN PASS bits=%0d channels=6 nodes=12 shared_cpu_reads=32",WideDataBits);
      // Different page offsets remain whole-wide-word aligned.
      for (int Trial=0; Trial<2; Trial++) begin
        Src=Trial==0 ? 32'h60000f80 : 32'h60000ff0;
        Dst=Trial==0 ? 32'h60002ff0 : 32'h60002f80;
        for (int K=0; K<128; K++) begin
          CpuWrite(Src+K*4,32'h9ad00000^(K*37)^Trial,3'd2,2'b01,0,Rr);
          CheckResp(Rr,Okay,"wide page split source");
        end
        DmaWrite(0,32'h20,8); DmaWrite(0,0,Src); DmaWrite(0,4,Dst);
        DmaWrite(0,8,512); DmaWrite(0,12,32'h1b0); DmaWrite(0,32'h20,1); DmaWaitDone(0);
        for (int K=0; K<128; K++) begin
          CpuRead(Dst+K*4,3'd2,2'b01,0,Rr); CheckResp(Rr,Okay,"wide page split readback");
          if (Rd[0] !== (32'h9ad00000^(K*37)^Trial)) Fail("wide page split data mismatch");
        end
      end
      // Legal start address, followed by a later out-of-range burst, tests real error responses.
      for (int Kind=0; Kind<2; Kind++) begin
        Src=Kind==0 ? 32'h60003f80 : 32'h60000000;
        Dst=Kind==0 ? 32'h60002000 : 32'h60003f80;
        DmaWrite(1,32'h20,8); DmaWrite(1,0,Src); DmaWrite(1,4,Dst);
        DmaWrite(1,8,512); DmaWrite(1,12,32'h1b0); DmaWrite(1,32'h20,1);
        for (int Guard=0; ; Guard++) begin
          CsrRead(DmaBase+32'h180+32'h24,Status);
          if (Status[5]) break;
          if (Guard>Timeout) Fail("wide error response did not drain");
        end
        CsrRead(DmaBase+32'h180+32'h50,Code);
        if (Code!=(Kind==0 ? 6 : 7) || Status[1]) Fail("wide error code/terminal state mismatch");
      end
      // A non-wide-aligned job uses the retained 32-bit engine, including byte tails.
      for (int K=0; K<32; K++) WordsA[K]=32'h7a110000+K;
      CpuWriteWords(32'h60000004,WordsA,32,Rr); CheckResp(Rr,Okay,"fallback source");
      DmaWrite(1,32'h20,8); DmaWrite(1,0,32'h60000004); DmaWrite(1,4,32'h60002004);
      DmaWrite(1,8,127); DmaWrite(1,12,32'h1b0); DmaWrite(1,32'h20,1); DmaWaitDone(1);
      CpuRead(32'h60002004,3'd2,2'b01,30,Rr); CheckResp(Rr,Okay,"fallback readback");
      for (int K=0; K<31; K++) if (Rd[K]!==WordsA[K]) Fail("fallback data mismatch");
      // FIR已接收32点后遇到后续读/写错误，部分三点组也必须排完真实输出。
      for (int Kind=0; Kind<2; Kind++) begin
        Src=Kind==0 ? 32'h60003fc0 : 32'h60000000;
        Dst=Kind==0 ? 32'h60002000 : 32'h60003fc0;
        DmaWrite(1,32'h20,8); DmaWrite(1,0,Src); DmaWrite(1,4,Dst);
        DmaWrite(1,8,256); DmaWrite(1,12,32'h402b0); DmaWrite(1,32'h20,1);
        for (int Guard=0; ; Guard++) begin
          CsrRead(DmaBase+32'h180+32'h24,Status);
          if (Status[5]) break;
          if (Guard>Timeout) Fail("partial FIR error response did not drain");
        end
        CsrRead(DmaBase+32'h180+32'h50,Code);
        if (Code!=(Kind==0 ? 6 : 7) || Status[1]) Fail("FIR error code/terminal state mismatch");
      end
      $display("FIR_ERRORS PASS partial_group_read_and_write_errors=2");
      $display("WIDE_ERRORS PASS bits=%0d page_splits=2 late_errors=2 fallback_bytes=127",WideDataBits);
    end

    if (CpuStabilityErrors != 0) Fail("CPU ready/valid stability monitor found a violation");
    if (CpuBStalls == 0 || CpuRStalls == 0) Fail("seeded CPU B/R backpressure did not stall");
    if (CpuDmaCompete == 0) Fail("CPU and DMA did not overlap on the local bus");
    $display("PASS: Stage05 SoC integration seed=%08x cycles=%0d",Seed,CycleCount);
    $display("events: DMA_AR=%0d FIR_accept=%0d FIR_produce=%0d DMA_AW=%0d overlaps(read/FIR=%0d FIR/write=%0d three=%0d)",DmaReadEvents,FirAcceptEvents,FirProduceEvents,DmaWriteEvents,ReadFirOverlap,FirWriteOverlap,ThreeWayOverlap);
    $display("CPU: B_stalls=%0d R_stalls=%0d CPU_DMA_compete=%0d",CpuBStalls,CpuRStalls,CpuDmaCompete);
    if (ThreeWayOverlap==0)
      $display("INFO: address-channel AR/FIR/AW overlap is zero; payload R/FIR/W overlap=%0d",
               PipePayloadThree);
    $finish;
  end
endmodule

`default_nettype wire
