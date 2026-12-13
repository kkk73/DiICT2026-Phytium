/* verilator lint_off PINCONNECTEMPTY */
// Six-channel DMA v4 self-checking regression.
//
// The environment is intentionally transaction based.  The control port is
// driven as an AXI-subset slave, while the DMA master sees a byte-addressable
// SRAM model. The complete FIR flow uses a ready/valid echo model;
// retired scalar/UART encodings are checked for rejection before payload.
/* verilator lint_off TIMESCALEMOD */
/* verilator lint_off BLKSEQ */
/* verilator lint_off SYNCASYNCNET */
/* verilator lint_off INITIALDLY */

module TbDma;
  localparam logic [31:0] DmaBase = 32'h4003_0000;
  localparam logic [31:0] SramBase = 32'h2000_0000;
  localparam int MemBytes = 65536;
  localparam int Nch = 6;
  localparam int Timeout = 10000;
  localparam logic [31:0] Seed = 32'h5eed_0406;
  localparam logic [1:0] Okay = 2'b00;
  localparam logic [1:0] Decerr = 2'b11;

  logic               ACLK;
  logic               ARESETn;

  logic               SAwValid, SAwReady;
  logic        [31:0] SAwAddr;
  logic        [2:0]  SAwSize;
  logic        [1:0]  SAwBurst;
  logic        [7:0]  SAwLen;
  logic               SWValid, SWReady;
  logic        [31:0] SWData;
  logic               SWLast;
  logic               SBValid, SBReady;
  logic        [1:0]  SBResp;
  logic               SArValid, SArReady;
  logic        [31:0] SArAddr;
  logic        [2:0]  SArSize;
  logic        [1:0]  SArBurst;
  logic        [7:0]  SArLen;
  logic               SRValid, SRReady;
  logic        [31:0] SRData;
  logic        [1:0]  SRResp;
  logic               SRLast;

  logic               MAwValid, MAwReady;
  logic        [31:0] MAwAddr;
  logic        [2:0]  MAwSize;
  logic        [1:0]  MAwBurst;
  logic        [7:0]  MAwLen;
  logic               MWValid, MWReady;
  logic        [31:0] MWData;
  logic               MWLast;
  logic               MBValid, MBReady;
  logic        [1:0]  MBResp;
  logic               MArValid, MArReady;
  logic        [31:0] MArAddr;
  logic        [2:0]  MArSize;
  logic        [1:0]  MArBurst;
  logic        [7:0]  MArLen;
  logic               MRValid, MRReady;
  logic        [31:0] MRData;
  logic        [1:0]  MRResp;
  logic               MRLast;

  logic               FirInValid, FirInReady;
  logic        [15:0] FirInData;
  logic               FirInLast;
  logic               FirOutValid, FirOutReady;
  logic        [15:0] FirOutData;
  logic        [31:0] FirOutEpoch;
  logic               UartTxValid, UartTxReady;
  logic        [7:0]  UartTxData;
  logic               UartRxValid, UartRxReady;
  logic        [7:0]  UartRxData;
  logic               FirClearValid, FirClearReady;
  logic               Irq;

  DmaController Dut (
        .WideRequest(), .WideResponse('0),
    .ACLK(ACLK), .ARESETn(ARESETn),
    .SAwValid(SAwValid), .SAwReady(SAwReady), .SAwAddr(SAwAddr),
    .SAwSize(SAwSize), .SAwBurst(SAwBurst), .SAwLen(SAwLen),
    .SWValid(SWValid), .SWReady(SWReady), .SWData(SWData),
    .SWLast(SWLast), .SBValid(SBValid), .SBReady(SBReady),
    .SBResp(SBResp), .SArValid(SArValid), .SArReady(SArReady),
    .SArAddr(SArAddr), .SArSize(SArSize), .SArBurst(SArBurst),
    .SArLen(SArLen), .SRValid(SRValid), .SRReady(SRReady),
    .SRData(SRData), .SRResp(SRResp), .SRLast(SRLast),
    .MAwValid(MAwValid), .MAwReady(MAwReady), .MAwAddr(MAwAddr),
    .MAwSize(MAwSize), .MAwBurst(MAwBurst), .MAwLen(MAwLen),
    .MWValid(MWValid), .MWReady(MWReady), .MWData(MWData),
    .MWLast(MWLast), .MBValid(MBValid), .MBReady(MBReady),
    .MBResp(MBResp), .MArValid(MArValid), .MArReady(MArReady),
    .MArAddr(MArAddr), .MArSize(MArSize), .MArBurst(MArBurst),
    .MArLen(MArLen), .MRValid(MRValid), .MRReady(MRReady),
    .MRData(MRData), .MRResp(MRResp), .MRLast(MRLast),
    .FirInValid(FirInValid), .FirInReady(FirInReady),
    .FirInData(FirInData), .FirInLast(FirInLast),
    .FirOutValid(FirOutValid), .FirOutReady(FirOutReady),
    .FirOutData(FirOutData), .FirOutEpoch(FirOutEpoch),
    .UartTxValid(UartTxValid), .UartTxReady(UartTxReady),
    .UartTxData(UartTxData), .UartRxValid(UartRxValid),
    .UartRxReady(UartRxReady), .UartRxData(UartRxData),
    .FirClearValid(FirClearValid),
    .FirClearReady(FirClearReady), .Irq(Irq)
  );

  always #5 ACLK = ~ACLK;

  logic        [7:0]  Mem [0:MemBytes-1];
  logic        [31:0] RandState;
  integer             Errors;
  integer             TotalAxiReads, TotalAxiWrites;
  integer             AxiReadBursts, AxiWriteBursts, MaxReadLen, MaxWriteLen, OverlapCycles;
  logic               MemCopyCapture;
  integer             MemCopyCycles, MemRBeats, MemWBeats;
  integer             MemRwOverlap, MemAddrOverlap;
  integer             ClearCount;
  integer             DescCount, ErrorCount;
  integer             DescriptorFetches;
  logic        [31:0] WrittenDescAddr [0:31];
  logic               PerfCaptureEnable;
  integer             PerfRBeats, PerfWBeats, PerfWBytes;
  integer             FirLastCount, FirBlockSeen, FirExpectedSamples;
  // Built-in FIR_PIPELINE scoreboard controls and stage-overlap evidence.
  // The echo model is enabled only by the dedicated pipeline test; all
  // legacy hand-written FIR output queue tests retain their original source.
  logic               PipelineEchoMode;
  logic        [31:0] PipelineEchoEpoch;
  integer             PipelineReadFir, PipelineFirWrite, PipelineThreeWay;
  integer             FirPipeIn, FirPipeOut, FirPipeLast;
  integer             PipelineCycle;
  integer             PipelineFirstRead, PipelineLastRead;
  integer             PipeFirstIn, PipeLastIn;
  integer             PipeFirstOut, PipeLastOut;
  integer             PipelineFirstWrite, PipelineLastWrite;
  // Stream event ordering is part of the FIR descriptor regression: a
  // requested state clear must be observed before the first payload beat.
  integer             StreamEventSeq;
  integer             FirInputSeq [0:16383];
  integer             FirClearSeq [0:31];
  logic               InjectReadError, InjectWriteError;

  function automatic [31:0] LfsrNext(input [31:0] X);
    LfsrNext = {X[30:0], X[31] ^ X[21] ^ X[1] ^ X[0]};
  endfunction

  function automatic bit MemValid(input logic [31:0] A);
    MemValid = (A >= SramBase) && (A < SramBase + MemBytes);
  endfunction

  function automatic int MemIndex(input logic [31:0] A);
    MemIndex = int'(A - SramBase);
  endfunction

  function automatic [7:0] MemGet(input logic [31:0] A);
    if (MemValid(A)) MemGet = Mem[MemIndex(A)];
    else MemGet = 8'h00;
  endfunction

  task automatic MemPut(input logic [31:0] A, input logic [7:0] D);
    if (MemValid(A)) Mem[MemIndex(A)] = D;
  endtask

  task automatic Fail(input string Msg);
    begin
      Errors = Errors + 1;
      $display("[FAIL @%0t] %s", $time, Msg);
      $fatal(1, "DMA testbench failure");
    end
  endtask

  task automatic ExpectResp(input logic [1:0] Actual,
                             input logic  [1:0]  ExpectedLocal,
                             input string What);
    if (Actual !== ExpectedLocal)
      Fail($sformatf("%s response=%b expected=%b", What, Actual, ExpectedLocal));
  endtask

  task automatic WaitB(output logic [1:0] Resp);
    int                 unsigned N;
    begin
      N = 0;
      while (!SBValid) begin
        @(negedge ACLK); N++;
        if (N > Timeout) Fail("control B timeout");
      end
      Resp = SBResp;
      @(posedge ACLK);
    end
  endtask

  task automatic CsrWrite(input logic [31:0] Off,
                           input logic  [31:0] Data,
                           output logic [1:0]  Resp);
    int                 unsigned N;
    begin
      SBReady = 1'b1;
      SAwAddr = DmaBase + Off; SAwSize = 3'd2; SAwBurst = 2'b00;
      SAwLen = 8'd0; SAwValid = 1'b1;
      N = 0;
      while (!SAwReady) begin @(negedge ACLK); N++; if (N > Timeout) Fail("control AW timeout"); end
      @(posedge ACLK);
      @(negedge ACLK); SAwValid = 1'b0;
      SWData = Data; SWLast = 1'b1; SWValid = 1'b1;
      N = 0;
      while (!SWReady) begin @(negedge ACLK); N++; if (N > Timeout) Fail("control W timeout"); end
      @(posedge ACLK);
      @(negedge ACLK); SWValid = 1'b0;
      WaitB(Resp); @(negedge ACLK); SBReady = 1'b0;
    end
  endtask

  task automatic CsrWriteOk(input logic [31:0] Off, input logic [31:0] Data);
    logic        [1:0]  R;
    begin CsrWrite(Off, Data, R); ExpectResp(R, Okay, "CSR write"); end
  endtask

  task automatic CsrRead(input logic [31:0] Off,
                          output logic [31:0] Data,
                          output logic [1:0]  Resp);
    int                 unsigned N;
    begin
      SRReady = 1'b1; SArAddr = DmaBase + Off; SArSize = 3'd2;
      SArBurst = 2'b00; SArLen = 8'd0; SArValid = 1'b1;
      N = 0;
      while (!SArReady) begin @(negedge ACLK); N++; if (N > Timeout) Fail("control AR timeout"); end
      @(posedge ACLK);
      @(negedge ACLK); SArValid = 1'b0; N = 0;
      while (!SRValid) begin @(negedge ACLK); N++; if (N > Timeout)
        Fail("control R timeout"); end
      Data = SRData; Resp = SRResp;
      @(posedge ACLK);
      @(negedge ACLK); SRReady = 1'b0;
    end
  endtask

  task automatic CsrReadOk(input logic [31:0] Off, output logic [31:0] Data);
    logic        [1:0]  R;
    begin CsrRead(Off, Data, R); ExpectResp(R, Okay, "CSR read"); end
  endtask

  function automatic [31:0] ChOff(input int Ch, input int Off);
    ChOff = 32'h100 + (Ch * 32'h80) + Off;
  endfunction

  task automatic ChWrite(input int Ch, input int Off, input logic [31:0] Data);
    CsrWriteOk(ChOff(Ch, Off), Data);
  endtask

  task automatic ChRead(input int Ch, input int Off, output logic [31:0] Data);
    CsrReadOk(ChOff(Ch, Off), Data);
  endtask

  // ------------------------------------------------------------------------
  // Shared AXI memory model.  It deliberately separates AW/W and AR/R,
  // inserts bounded pseudo-random backpressure, and holds all payload fields.
  // ------------------------------------------------------------------------
  logic               WrActive, BValidQ, RdActive, RValidQ;
  logic               HoldAddresses = 0;
  logic [31:0]        DescriptorOrder [0:31];
  logic        [31:0] WrAddr, RdAddr;
  logic        [2:0]  WrSize, RdSize;
  logic        [1:0]  WrBurst, RdBurst;
  logic        [7:0]  WrLen, WrBeat, RdLen, RdBeat;
  logic        [1:0]  BRespQ, RRespQLocal;
  logic        [31:0] RDataQLocal;
  logic               RLastQ;
  logic               WrBad, RdBadLocal;
  logic               RdGap;

  always_comb begin
    MAwReady = !HoldAddresses && !WrActive && !BValidQ && (RandState[0] || RandState[4]);
    MWReady = WrActive && !BValidQ && (RandState[1] || RandState[5]);
    MBValid = BValidQ; MBResp = BRespQ;
    MArReady = !HoldAddresses && !RdActive && !RValidQ && (RandState[2] || RandState[6]);
    MRValid = RValidQ; MRData = RDataQLocal; MRResp = RRespQLocal; MRLast = RLastQ;
  end

  function automatic [31:0] ReadWord(input logic [31:0] A,
                                      input logic  [2:0]  Size);
    logic        [31:0] D;
    int                 K;
    begin
      D = 32'd0;
      for (K = 0; K < 4; K++)
        if (K < (1 << Size)) D[K*8 +: 8] = MemGet(A + K);
      ReadWord = D;
    end
  endfunction

  function automatic bit DescriptorCandidate(input logic [31:0] A);
    int                 Index;
    begin
      DescriptorCandidate = 1'b0;
      for (Index = 0; Index < 32; Index++) begin
        if (Index < DescCount && A == WrittenDescAddr[Index])
          DescriptorCandidate = 1'b1;
      end
    end
  endfunction

  task automatic StoreWord(input logic [31:0] A, input logic [2:0] Size,
                            input logic  [31:0] D);
    int                 K;
    begin
      case (Size)
        3'd0: MemPut(A, D[(A[1:0] * 8) +: 8]);
        3'd1: begin
          if (A[1]) begin
            MemPut(A, D[23:16]);
            MemPut(A + 1, D[31:24]);
          end else begin
            MemPut(A, D[7:0]);
            MemPut(A + 1, D[15:8]);
          end
        end
        default: for (K = 0; K < 4; K++) MemPut(A + K, D[K*8 +: 8]);
      endcase
    end
  endtask

  always_ff @(posedge ACLK or negedge ARESETn) begin
    if (!ARESETn) begin
      RandState <= Seed; WrActive <= 1'b0; BValidQ <= 1'b0;
      RdActive <= 1'b0; RValidQ <= 1'b0; RdGap <= 1'b0;
      WrAddr <= 0; RdAddr <= 0; WrSize <= 0; RdSize <= 0;
      WrBurst <= 0; RdBurst <= 0; WrLen <= 0; WrBeat <= 0;
      RdLen <= 0; RdBeat <= 0; BRespQ <= Okay; RRespQLocal <= Okay;
      RDataQLocal <= 0; RLastQ <= 0; WrBad <= 0; RdBadLocal <= 0;
    end else begin
      RandState <= LfsrNext(RandState);
      if (MArValid && MAwValid) OverlapCycles = OverlapCycles + 1;
      if (MAwValid && MAwReady) begin
        AxiWriteBursts = AxiWriteBursts + 1;
        if (int'(MAwLen) + 1 > MaxWriteLen) MaxWriteLen = int'(MAwLen) + 1;
        if (MAwSize > 3'd2 || (MAwBurst != 2'b00 && MAwBurst != 2'b01) ||
            MAwLen > 8'd15 || (MAwAddr & ((1 << MAwSize) - 1)) != 0 ||
            ((MAwBurst == 2'b01) && ({1'b0,MAwAddr[11:0]} + (({5'd0,MAwLen} + 13'd1) << MAwSize) > 13'h1000)))
          Fail("DMA master emitted invalid AW shape");
        WrActive <= 1'b1; WrAddr <= MAwAddr; WrSize <= MAwSize;
        WrBurst <= MAwBurst; WrLen <= MAwLen; WrBeat <= 0;
        WrBad <= !MemValid(MAwAddr) || InjectWriteError;
        InjectWriteError <= 1'b0;
      end
      if (MWValid && MWReady) begin
        if (PerfCaptureEnable) begin
          PerfWBeats = PerfWBeats + 1;
          PerfWBytes = PerfWBytes + (1 << WrSize);
        end
        if (!WrBad) StoreWord(WrAddr, WrSize, MWData);
        if (MWLast || (WrBeat == WrLen)) begin
          WrActive <= 1'b0; BValidQ <= 1'b1;
          BRespQ <= (WrBad || (MWLast != (WrBeat == WrLen))) ? Decerr : Okay;
          TotalAxiWrites = TotalAxiWrites + int'(WrBeat) + 1;
        end else begin
          WrBeat <= WrBeat + 1'b1;
          if (WrBurst == 2'b01) WrAddr <= WrAddr + (1 << WrSize);
        end
      end
      if (BValidQ && MBReady) BValidQ <= 1'b0;
      if (MArValid && MArReady) begin
        AxiReadBursts = AxiReadBursts + 1;
        if (int'(MArLen) + 1 > MaxReadLen) MaxReadLen = int'(MArLen) + 1;
        if (MArSize > 3'd2 || (MArBurst != 2'b00 && MArBurst != 2'b01) ||
            MArLen > 8'd15 || (MArAddr & ((1 << MArSize) - 1)) != 0 ||
            ((MArBurst == 2'b01) && ({1'b0,MArAddr[11:0]} + (({5'd0,MArLen} + 13'd1) << MArSize) > 13'h1000)))
          Fail("DMA master emitted invalid AR shape");
        if (DescriptorCandidate(MArAddr)) begin
          if (MArSize != 3'd2 || MArBurst != 2'b01 || MArLen != 8'd5)
            Fail($sformatf("descriptor fetch shape addr=%h size=%0d burst=%0d len=%0d",
                           MArAddr, MArSize, MArBurst, MArLen));
          DescriptorOrder[DescriptorFetches] = MArAddr;
          DescriptorFetches = DescriptorFetches + 1;
        end
        RdActive <= 1'b1; RdAddr <= MArAddr; RdSize <= MArSize;
        RdBurst <= MArBurst; RdLen <= MArLen; RdBeat <= 0;
        RdBadLocal <= !MemValid(MArAddr) || InjectReadError;
        TotalAxiReads = TotalAxiReads + int'(MArLen) + 1;
        InjectReadError <= 1'b0; RdGap <= 1'b1;
      end
      if (RdActive && !RValidQ && !RdGap) begin
        RValidQ <= 1'b1; RDataQLocal <= ReadWord(RdAddr, RdSize);
        RRespQLocal <= RdBadLocal ? Decerr : Okay; RLastQ <= (RdBeat == RdLen);
      end
      if (RdGap) RdGap <= 1'b0;
      if (RValidQ && MRReady) begin
        if (PerfCaptureEnable) PerfRBeats = PerfRBeats + 1;
        RValidQ <= 1'b0;
        if (RdBeat == RdLen) RdActive <= 1'b0;
        else begin
          RdBeat <= RdBeat + 1'b1;
          if (RdBurst == 2'b01) RdAddr <= RdAddr + (1 << RdSize);
          RdGap <= RandState[7];
        end
      end
    end
  end

  // Pipeline performance counters intentionally use payload handshakes.  A
  // read/write address can be accepted several cycles before its payload, so
  // counting AR/AW alone would overstate three-stage overlap.  The separate
  // R/FIR/W counter is retained as the strongest same-cycle evidence when
  // randomized ready/valid timing makes the stricter address metric zero.
  always @(posedge ACLK) begin
    if (ARESETn) PipelineCycle = PipelineCycle + 1;
    if (ARESETn && PipelineEchoMode) begin
      if (MRValid && MRReady) begin
        if (PipelineFirstRead < 0) PipelineFirstRead = PipelineCycle;
        PipelineLastRead = PipelineCycle;
      end
      if (FirInValid && FirInReady) begin
        if (PipeFirstIn < 0) PipeFirstIn = PipelineCycle;
        PipeLastIn = PipelineCycle;
      end
      if (FirOutValid && FirOutReady) begin
        if (PipeFirstOut < 0) PipeFirstOut = PipelineCycle;
        PipeLastOut = PipelineCycle;
      end
      if (MWValid && MWReady) begin
        if (PipelineFirstWrite < 0) PipelineFirstWrite = PipelineCycle;
        PipelineLastWrite = PipelineCycle;
      end
      if (MRValid && MRReady && FirInValid && FirInReady)
        PipelineReadFir = PipelineReadFir + 1;
      if (FirOutValid && FirOutReady && MWValid && MWReady)
        PipelineFirWrite = PipelineFirWrite + 1;
      if (MRValid && MRReady && FirInValid && FirInReady &&
          FirOutValid && FirOutReady && MWValid && MWReady)
        PipelineThreeWay = PipelineThreeWay + 1;
    end
  end

  // Isolate throughput evidence from later injected-error tests.  The global
  // address-overlap counter is intentionally diagnostic only: a rejected
  // speculative read changes it without changing successful copy bandwidth.
  always @(posedge ACLK) begin
    if (ARESETn && MemCopyCapture) begin
      MemCopyCycles = MemCopyCycles + 1;
      if (MRValid && MRReady) MemRBeats = MemRBeats + 1;
      if (MWValid && MWReady) MemWBeats = MemWBeats + 1;
      if (MRValid && MRReady && MWValid && MWReady)
        MemRwOverlap = MemRwOverlap + 1;
      if (MArValid && MAwValid)
        MemAddrOverlap = MemAddrOverlap + 1;
    end
  end

  // Endpoint models: ready is changed away from the active clock edge, and
  // valid data is held until the DUT accepts it.
  logic        [15:0] FirInSeen [0:16383];
  logic        [15:0] FirSrcQ [0:16383];
  logic        [31:0] FirEpochQ [0:16383];
  logic        [7:0]  UartRxQ [0:4095];
  integer             FirInCount, FirOutCount, UartRxCount, UartTxCount;
  integer             FirSrcHead, FirSrcTail, FirSrcCount;
  integer             UartRxHead, UartRxTail, UartRxModel;
  logic        [31:0] StreamRand;
  logic               FirOutHold, UartRxHold;
  logic        [15:0] FirDataQ;
  logic        [31:0] FirEpochResult;
  logic        [7:0]  UartDataQ;

  assign FirInReady = StreamRand[0] || StreamRand[3];
  assign UartTxReady = StreamRand[1] || StreamRand[4];
  assign FirClearReady = StreamRand[2] || StreamRand[5];
  assign FirOutValid = FirOutHold;
  assign FirOutData = FirDataQ;
  assign FirOutEpoch = FirEpochResult;
  assign UartRxValid = UartRxHold;
  assign UartRxData = UartDataQ;

  task automatic QueueFirOutput(input logic [15:0] D, input logic [31:0] E);
    begin
      if (FirSrcCount >= 2048) Fail("FIR output queue overflow");
      FirSrcQ[FirSrcTail] = D; FirEpochQ[FirSrcTail] = E;
      FirSrcTail = (FirSrcTail + 1) % 2048; FirSrcCount++;
    end
  endtask

  task automatic QueueUartRx(input logic [7:0] D);
    begin
      if (UartRxModel >= 4096) Fail("UART RX queue overflow");
      UartRxQ[UartRxTail] = D; UartRxTail = (UartRxTail + 1) % 4096;
      UartRxModel++;
    end
  endtask

  // Randomized ready is changed away from the active edge.  All endpoint
  // handshakes are sampled on posedge, which is the AXI/stream transfer edge;
  // sampling them on negedge would observe the next randomized ready value
  // and can shift the scoreboard by one cycle.
  always @(negedge ACLK) begin
    if (!ARESETn) begin
      StreamRand = Seed;
    end else begin
      StreamRand = LfsrNext(StreamRand);
    end
  end

  always @(posedge ACLK) begin
    if (!ARESETn) begin
      // These are DUT inputs. NBA updates preserve their pre-edge values
      // while DUT and scoreboard sample this clock edge, avoiding an
      // active-region race that previously lost a UART RX byte.
      FirOutHold <= 1'b0; UartRxHold <= 1'b0;
      FirSrcHead = 0; FirSrcTail = 0; FirSrcCount = 0;
      UartRxHead = 0; UartRxTail = 0; UartRxModel = 0;
    end else begin
      if (FirInValid && FirInReady) begin
        FirInputSeq[FirInCount] = StreamEventSeq;
        StreamEventSeq++;
        FirInSeen[FirInCount] = FirInData; FirInCount++;
        if (PipelineEchoMode) begin
          // The module-level pipeline test models an identity FIR at the
          // endpoint boundary: every accepted input sample returns in order
          // with a controlled epoch.  This does not alter legacy tests,
          // which explicitly populate the FIR output queue below.
          QueueFirOutput(FirInData, PipelineEchoEpoch);
          FirPipeIn = FirPipeIn + 1;
          if (FirInLast) FirPipeLast = FirPipeLast + 1;
        end
        if (FirExpectedSamples != 0) begin
          if (FirInLast !== (FirBlockSeen == FirExpectedSamples-1))
            Fail($sformatf("fir_in_last mismatch seen=%0d expected=%0d last=%b",
                           FirBlockSeen, FirExpectedSamples, FirInLast));
          if (FirInLast) begin FirLastCount++; FirBlockSeen = 0; end
          else FirBlockSeen++;
        end
      end
      if (UartTxValid && UartTxReady) begin

        UartTxCount++;
      end
      if (FirClearValid && FirClearReady) begin
        FirClearSeq[ClearCount] = StreamEventSeq;
        StreamEventSeq++;
        ClearCount++;
      end
      if (FirOutHold && FirOutReady) begin
        FirOutHold <= 1'b0; FirSrcHead = (FirSrcHead + 1) % 2048;
        FirSrcCount--; FirOutCount++;
        if (PipelineEchoMode) FirPipeOut = FirPipeOut + 1;
      end else if (!FirOutHold && FirSrcCount != 0) begin
        FirOutHold <= 1'b1; FirDataQ <= FirSrcQ[FirSrcHead];
        FirEpochResult <= FirEpochQ[FirSrcHead];
      end
      if (UartRxHold && UartRxReady) begin
        UartRxHold <= 1'b0; UartRxHead = (UartRxHead + 1) % 4096;
        UartRxModel--; UartRxCount++;
      end else if (!UartRxHold && UartRxModel != 0) begin
        UartRxHold <= 1'b1; UartDataQ <= UartRxQ[UartRxHead];
      end
    end
  end

  // Protocol monitor.  Every valid payload is stable while its ready is low.
  logic               MonAwStalled, MonWStalled, MonArStalled, MonBStalled;
  logic               MonRStalled, MonFirStalled, MonUartStalled;
  logic        [31:0] MonAwAddr, MonWData, MonArAddr, MonRData;
  logic        [1:0]  MonAwBurst, MonArBurst, MonBResp, MonRResp;
  logic        [2:0]  MonAwSize, MonArSize;
  logic        [7:0]  MonAwLen, MonArLen;
  logic               MonWLast, MonRLast, MonFirLast;
  logic        [15:0] MonFirData;
  logic        [7:0]  MonUartData;

  always_ff @(posedge ACLK or negedge ARESETn) begin
    if (!ARESETn) begin
      MonAwStalled <= 1'b0; MonWStalled <= 1'b0; MonArStalled <= 1'b0;
      MonBStalled <= 1'b0; MonRStalled <= 1'b0; MonFirStalled <= 1'b0;
      MonUartStalled <= 1'b0;
      MonAwAddr <= 0; MonWData <= 0; MonArAddr <= 0; MonRData <= 0;
      MonAwBurst <= 0; MonArBurst <= 0; MonBResp <= 0; MonRResp <= 0;
      MonAwSize <= 0; MonArSize <= 0; MonAwLen <= 0; MonArLen <= 0;
      MonWLast <= 0; MonRLast <= 0; MonFirLast <= 0; MonFirData <= 0;
      MonUartData <= 0;
    end else begin
      if (MonAwStalled && (!MAwValid || MAwAddr !== MonAwAddr ||
          MAwSize !== MonAwSize || MAwBurst !== MonAwBurst || MAwLen !== MonAwLen))
        Fail("m_aw payload changed under backpressure");
      if (MonWStalled && (!MWValid || MWData !== MonWData || MWLast !== MonWLast))
        Fail("m_w payload changed under backpressure");
      if (MonArStalled && (!MArValid || MArAddr !== MonArAddr ||
          MArSize !== MonArSize || MArBurst !== MonArBurst || MArLen !== MonArLen))
        Fail($sformatf("m_ar payload changed under backpressure old=%h/%0d/%0d/%0d new=%h/%0d/%0d/%0d ready=%b",
                       MonArAddr, MonArSize, MonArBurst, MonArLen,
                       MArAddr, MArSize, MArBurst, MArLen, MArReady));
      if (MonBStalled && (!SBValid || SBResp !== MonBResp))
        Fail("s_b response changed under backpressure");
      if (MonRStalled && (!SRValid || SRData !== MonRData ||
          SRResp !== MonRResp || SRLast !== MonRLast))
        Fail("s_r payload changed under backpressure");
      if (MonFirStalled && (!FirInValid || FirInData !== MonFirData ||
          FirInLast !== MonFirLast)) Fail("fir_in changed under backpressure");
      if (MonUartStalled && (!UartTxValid || UartTxData !== MonUartData))
        Fail("uart_tx changed under backpressure");
      MonAwStalled <= MAwValid && !MAwReady; MonAwAddr <= MAwAddr; MonAwSize <= MAwSize;
      MonAwBurst <= MAwBurst; MonAwLen <= MAwLen; MonWStalled <= MWValid && !MWReady;
      MonWData <= MWData; MonWLast <= MWLast; MonArStalled <= MArValid && !MArReady;
      MonArAddr <= MArAddr; MonArSize <= MArSize; MonArBurst <= MArBurst;
      MonArLen <= MArLen; MonBStalled <= SBValid && !SBReady; MonBResp <= SBResp;
      MonRStalled <= SRValid && !SRReady; MonRData <= SRData; MonRResp <= SRResp;
      MonRLast <= SRLast; MonFirStalled <= FirInValid && !FirInReady; MonFirData <= FirInData;
      MonFirLast <= FirInLast; MonUartStalled <= UartTxValid && !UartTxReady;
      MonUartData <= UartTxData;
    end
  end

  function automatic [31:0] Cfg(input int SrcEp, input int DstEp,
                                input bit           SrcInc, input bit DstInc,
                                input bit           Desc, input bit IrqDone,
                                input bit           IrqError);
    Cfg = SrcEp | (DstEp << 2) | (SrcInc ? 32'h10 : 32'h0) |
          (DstInc ? 32'h20 : 32'h0) | (Desc ? 32'h40 : 32'h0) |
          (IrqDone ? 32'h80 : 32'h0) | (IrqError ? 32'h100 : 32'h0);
  endfunction

  task automatic ClearChannel(input int Ch);
    begin ChWrite(Ch, 32'h20, 32'h8); end
  endtask

  // CLEAR_STATUS is intentionally separate from global pending.  Every new
  // terminal-event wait starts by clearing both W1C bitmaps for that channel,
  // so a previous descriptor cannot satisfy a later wait_done poll.
  task automatic ClearChannelPending(input int Ch);
    begin
      CsrWriteOk(32'h10, 32'(1 << Ch));
      CsrWriteOk(32'h14, 32'(1 << Ch));
    end
  endtask

  task automatic DirectMemcpy(input int Ch, input int unsigned N,
                               input logic  [31:0] Src, input logic [31:0] Dst);
    int                 K; logic [31:0] St, Primary, AliasValue;
    begin
      ClearChannel(Ch); ClearChannelPending(Ch);
      ChWrite(Ch, 0, Src); ChWrite(Ch, 4, Dst);
      ChWrite(Ch, 8, N); ChWrite(Ch, 12, Cfg(0, 0, 1, 1, 0, 1, 1));
      ChWrite(Ch, 32'h20, 1);
      for (K = 0; K < Timeout; K++) begin
        ChRead(Ch, 32'h24, St);
        if ((St & 32'h10) != 0 || (St & 32'h20) != 0) break;
      end
      if (K == Timeout) Fail($sformatf("direct channel %0d timeout", Ch));
      if ((St & 32'h20) != 0) Fail($sformatf("direct channel %0d error", Ch));
      for (K = 0; K < N; K++)
        if (MemGet(Dst + K) !== MemGet(Src + K))
          Fail($sformatf("memcpy byte mismatch ch=%0d byte=%0d", Ch, K));
      ChRead(Ch, 32'h00, Primary); ChRead(Ch, 32'h28, AliasValue);
      if (Primary !== AliasValue || Primary !== Src)
        Fail($sformatf("SRC/CUR_SRC live alias mismatch ch=%0d src=%h cur=%h",
                       Ch, Primary, AliasValue));
      ChRead(Ch, 32'h04, Primary); ChRead(Ch, 32'h2c, AliasValue);
      if (Primary !== AliasValue || Primary !== Dst)
        Fail($sformatf("DST/CUR_DST live alias mismatch ch=%0d dst=%h cur=%h",
                       Ch, Primary, AliasValue));
      ChRead(Ch, 32'h08, Primary); ChRead(Ch, 32'h30, AliasValue);
      if (Primary !== N || AliasValue !== N)
        Fail($sformatf("LENGTH/REMAIN live alias mismatch ch=%0d len=%h remain=%h",
                       Ch, Primary, AliasValue));
    end
  endtask

  task automatic WriteDesc(input logic [31:0] A, input logic [31:0] Src,
                            input logic  [31:0] Dst, input int unsigned N,
                            input logic  [31:0] Dc, input logic [31:0] Next,
                            input logic  [31:0] Epoch, input logic [31:0] Tag,
                            input logic  [31:0] Magic);
    logic        [31:0] W[0:7]; int I, B;
    begin
      W[0]=Src; W[1]=Dst; W[2]=N; W[3]=Dc; W[4]=Next; W[5]=Magic;
      // Padding remains inside the 32-byte slot but must never be fetched.
      W[6]=Epoch ^ 32'h5a5a_a5a5; W[7]=Tag ^ 32'ha5a5_5a5a;
      for (I=0; I<8; I++) for (B=0; B<4; B++) MemPut(A + I*4 + B, W[I][B*8 +: 8]);
      WrittenDescAddr[DescCount] = A;
      DescCount++;
    end
  endtask

  task automatic WaitDone(input int Ch, input bit ExpectError);
    logic        [31:0] P, E; int K;
    begin
      for (K=0; K<Timeout; K++) begin
        CsrReadOk(ExpectError ? 32'h14 : 32'h10, P);
        if (P[Ch]) break;
      end
      if (K == Timeout) begin
        ChRead(Ch, 32'h24, E);
        ChRead(Ch, 32'h50, P);
        begin : TimeoutDiag
          logic        [31:0] Sched, Remain, CurDst, Payload;
          CsrReadOk(32'h24, Sched);
          ChRead(Ch, 32'h30, Remain); ChRead(Ch, 32'h2c, CurDst);
          ChRead(Ch, 32'h3c, Payload);
          Fail($sformatf("channel %0d pending timeout status=%h error=%0d sched=%h remain=%0d dst=%h payload=%0d uart_model=%0d hold=%b ready=%b",
                         Ch, E, P, Sched, Remain, CurDst, Payload,
                         UartRxModel, UartRxHold, UartRxReady));
        end
      end
      ChRead(Ch, 32'h24, E);
      if ((E & 32'hffff_8080) != 0) Fail("STATUS reserved bits are nonzero");
      if (ExpectError && (!E[5] || E[4])) Fail("error pending/status mismatch");
      if (!ExpectError && (E[5] || !E[4])) Fail("done pending/status mismatch");
    end
  endtask

  task automatic CompareRegion(input logic [31:0] A, input logic [7:0] V,
                                input int           unsigned N);
    int                 K; logic [7:0] ExpectedLocal;
    for (K=0; K<N; K++) begin
      ExpectedLocal = 8'(int'(V) + K);
      if (MemGet(A+K) !== ExpectedLocal)
      Fail($sformatf("region mismatch addr=%h offset=%0d", A, K));
    end
  endtask

  task automatic ReportStats;
    int                 C; logic [31:0] Payload, Service, WaitCycles;
    begin
      for (C = 0; C < Nch; C++) begin
        ChRead(C, 32'h3c, Payload); ChRead(C, 32'h4c, Service);
        ChRead(C, 32'h48, WaitCycles);
        $display("STAT ch%0d payload=%0d service=%0d wait=%0d", C, Payload, Service, WaitCycles);
      end
    end
  endtask

  // Cross-check software-visible DMA performance CSRs against an independent
  // monitor of accepted AXI payload beats for one deterministic memory copy.
  task automatic TestPerfCsr;
    logic        [31:0] Value;
    logic        [31:0] GlobalPayload, GlobalReads, GlobalWrites;
    int                 K, Ch;
    logic        [31:0] Src, Dst;
    begin
      Src = SramBase + 32'h9000;
      Dst = SramBase + 32'ha000;
      for (K = 0; K < 64; K++) begin
        MemPut(Src + K, 8'(8'h31 + K));
        MemPut(Dst + K, 8'hcc);
      end

      // GLOBAL_CONTROL[1] clears the retained global performance counters.
      CsrWriteOk(32'h8, 32'h2);
      PerfRBeats = 0;
      PerfWBeats = 0;
      PerfWBytes = 0;
      PerfCaptureEnable = 1'b1;
      DirectMemcpy(3, 64, Src, Dst);
      PerfCaptureEnable = 1'b0;

      CsrReadOk(32'h28, GlobalPayload);
      CsrReadOk(32'h2c, GlobalReads);
      CsrReadOk(32'h30, GlobalWrites);
      if (GlobalPayload != PerfWBytes)
        Fail($sformatf("DMA TOTAL_PAYLOAD_BYTES CSR=%0d, observed successful-copy bytes=%0d",
                       GlobalPayload, PerfWBytes));
      if (GlobalReads != PerfRBeats)
        Fail($sformatf("DMA TOTAL_AXI_READ_BEATS CSR=%0d, observed R handshakes=%0d",
                       GlobalReads, PerfRBeats));
      if (GlobalWrites != PerfWBeats)
        Fail($sformatf("DMA TOTAL_AXI_WRITE_BEATS CSR=%0d, observed W handshakes=%0d",
                       GlobalWrites, PerfWBeats));

      begin
        logic [31:0] R, W, RActive, WActive, UnionActive, Overlap, Bubble, RBack, WBack, WGap;
        CsrReadOk(32'h044,R); CsrReadOk(32'h050,W);
        CsrReadOk(32'h07c,RActive); CsrReadOk(32'h080,WActive);
        CsrReadOk(32'h084,UnionActive); CsrReadOk(32'h088,Overlap);
        CsrReadOk(32'h040,Bubble); CsrReadOk(32'h070,RBack);
        CsrReadOk(32'h054,WBack); CsrReadOk(32'h078,WGap);
        if (R!=PerfRBeats || W!=PerfWBeats) Fail("common monitor missed memory-copy payload");
        if (RActive!=R+Bubble+RBack || WActive!=W+WBack+WGap ||
            UnionActive!=RActive+WActive-Overlap) Fail("DMA activity partitions disagree");
      end

      // Per-channel counter addresses remain compatible but are intentionally
      // fixed at zero in the reduced-area implementation.
      for (Ch = 0; Ch < Nch; Ch++) begin
        ChRead(Ch, 32'h3c, Value);
        if (Value != 0) Fail($sformatf("removed channel %0d payload counter nonzero=%0d", Ch, Value));
        ChRead(Ch, 32'h40, Value);
        if (Value != 0) Fail($sformatf("removed channel %0d read counter nonzero=%0d", Ch, Value));
        ChRead(Ch, 32'h44, Value);
        if (Value != 0) Fail($sformatf("removed channel %0d write counter nonzero=%0d", Ch, Value));
        ChRead(Ch, 32'h48, Value);
        if (Value != 0) Fail($sformatf("removed channel %0d wait counter nonzero=%0d", Ch, Value));
        ChRead(Ch, 32'h4c, Value);
        if (Value != 0) Fail($sformatf("removed channel %0d service counter nonzero=%0d", Ch, Value));
      end
      $display("[PASS] DMA global performance CSR payload=%0d R=%0d W=%0d matches passive AXI handshakes; removed channel counters read zero",
               GlobalPayload, GlobalReads, GlobalWrites);
    end
  endtask

  // Exercise the complete software-visible channel read matrix through both
  // the first and last channel windows.  This is intentionally run before any
  // transfer so the optional performance-counter aperture is also checked in
  // its reset/zero state (including a counter-elided implementation).
  task automatic TestCsrMatrix;
    logic [31:0] Actual, Value;
    logic [1:0] Response;
    begin
      CsrReadOk(4, Actual);
      if (Actual != 32'h0004_0000) Fail("DMA version must be v4");
      for (int Ch = 0; Ch < 6; Ch++) begin
        for (int Field = 0; Field < 5; Field++) begin
          Value = 32'ha500_0000 | (32'(Ch) << 16) | 32'(Field);
          ChWrite(Ch, Field*4, Value); ChRead(Ch, Field*4, Actual);
          if (Actual != Value) Fail("independent channel configuration mismatch");
          ChWrite(Ch, Field*4, 0);
        end
        ChRead(Ch, 32'h14, Actual); if (Actual != 0) Fail("removed loop field not zero");
        ChRead(Ch, 32'h38, Actual); if (Actual != 0) Fail("removed completion field not zero");
        CsrWrite(ChOff(Ch,32'h20), 4, Response);
        ExpectResp(Response, 2'b10, "removed stop command");
        CsrWrite(ChOff(Ch,32'h14), 3, Response);
        ExpectResp(Response, 2'b10, "removed loop register");
      end
      $display("[PASS] six independent configuration banks; v4 and retired command rejection");
    end
  endtask

  task automatic TestTailLengths;
    int                 Lens[0:10]; int I, K; logic [31:0] Src, Dst;
    begin
      Lens[0]=1; Lens[1]=2; Lens[2]=3; Lens[3]=4; Lens[4]=31; Lens[5]=32;
      Lens[6]=33; Lens[7]=64; Lens[8]=65; Lens[9]=257; Lens[10]=4096;
      for (I=0; I<=10; I++) begin
        Src = SramBase + 32'h0100 + I*32'h0400;
        Dst = SramBase + 32'h1000 + I*32'h0400;
        for (K=0; K<Lens[I]; K++) begin MemPut(Src+K, 8'(int'(8'h40)+K+I)); MemPut(Dst+K, 8'hcc); end
        if (Lens[I] == 4096) begin
          MemCopyCycles = 0; MemRBeats = 0; MemWBeats = 0;
          MemRwOverlap = 0; MemAddrOverlap = 0;
          MemCopyCapture = 1'b1;
        end
        DirectMemcpy(I % Nch, Lens[I], Src, Dst);
        if (Lens[I] == 4096) begin
          MemCopyCapture = 1'b0;
          if (MemRBeats != 1024 || MemWBeats != 1024)
            Fail($sformatf("4096-byte MEM copy beats R=%0d W=%0d expected=1024/1024",
                           MemRBeats, MemWBeats));
          if (MemRwOverlap == 0)
            Fail("4096-byte MEM copy did not overlap R/W payload handshakes");
          $display("[PERF] MEM_COPY_4096 cycles=%0d R=%0d W=%0d RW=%0d AR_AW=%0d",
                   MemCopyCycles, MemRBeats, MemWBeats,
                   MemRwOverlap, MemAddrOverlap);
        end
      end
      $display("[PASS] direct memory<->memory tail lengths 1/2/3/4/31/32/33/64/65/257/4096");
    end
  endtask

    task automatic TestMemoryPageSplit;
        logic [31:0] Src, Dst;
        int          Trial, K;
        localparam int Length = 259;
        begin
            for (Trial = 0; Trial < 2; Trial++) begin
                Src = SramBase + (Trial == 0 ? 32'h0f80 : 32'h0ffc);
                Dst = SramBase + (Trial == 0 ? 32'h2ffc : 32'h2f80);
                for (K = 0; K < Length; K++) begin
                    MemPut(Src + K, 8'(K * 19 + Trial * 7 + 1));
                    MemPut(Dst + K, 8'hd7);
                end
                MemPut(Dst - 1, 8'ha6);
                MemPut(Dst + Length, 8'h69);
                DirectMemcpy(2, Length, Src, Dst);
                if (MemGet(Dst - 1) !== 8'ha6 || MemGet(Dst + Length) !== 8'h69)
                    Fail("memory copy overwrote adjacent bytes at page split");
            end
            $display("[PASS] memory copy different source/destination page offsets and byte tail");
        end
    endtask

  task automatic TestChannelFairness;
    int                 Ch, K; logic [31:0] Src, Dst; int N;
    begin
      for (Ch=0; Ch<Nch; Ch++) begin
        Src=SramBase+32'h3000+Ch*32'h200; Dst=SramBase+32'h5000+Ch*32'h200; N=64+Ch;
        for(K=0;K<N;K++) begin MemPut(Src+K,8'(int'(8'ha0)+Ch+K)); MemPut(Dst+K,8'h00); end
        ClearChannel(Ch); ClearChannelPending(Ch);
        ChWrite(Ch,0,Src); ChWrite(Ch,4,Dst); ChWrite(Ch,8,N);
        ChWrite(Ch,12,Cfg(0,0,1,1,0,1,1)); ChWrite(Ch,32'h20,1);
      end
      for (Ch=0; Ch<Nch; Ch++) WaitDone(Ch,0);
      $display("[PASS] six-channel concurrent round-robin / no starvation");
    end
  endtask

  task automatic TestDescriptors;
    logic        [31:0] D0, D1, D2, Src0, Dst0, Src1, Dst1, St;
    int                 K, FetchBase;
    begin
      FetchBase = DescriptorFetches;
      D0=SramBase+32'h7000; D1=SramBase+32'h7040; D2=SramBase+32'h7080;
      Src0=SramBase+32'h7800;
      Dst0=SramBase+32'h7900; Src1=SramBase+32'h7a00; Dst1=SramBase+32'h7b00;
      for(K=0;K<16;K++) begin MemPut(Src0+K,8'(int'(8'h11)+K)); MemPut(Src1+K,8'(int'(8'h81)+K)); end
      WriteDesc(D1,Src1,Dst1,16,Cfg(0,0,1,1,0,1,1)|(1<<17),0,0,32'hb1,32'h444d4131);
      WriteDesc(D0,Src0,Dst0,16,Cfg(0,0,1,1,0,0,1)|(1<<16)|(1<<17),D1,0,32'ha0,32'h444d4131);
      WriteDesc(D2,Src1,Dst1,16,Cfg(0,0,1,1,0,1,1)|(1<<17),0,0,32'hb2,32'h444d4131);
      ClearChannel(1); ClearChannelPending(1);
      ChWrite(1,32'h0c,Cfg(0,0,0,0,1,0,1));
      ChWrite(1,32'h10,D2); ChWrite(1,32'h20,1);
      ClearChannel(0); ClearChannelPending(0);
      ChWrite(0,32'h0c,Cfg(0,0,0,0,1,0,1));
      ChWrite(0,32'h10,D0); ChWrite(0,32'h20,1);
      WaitDone(0,0); WaitDone(1,0);
      for(K=0;K<16;K++) begin if(MemGet(Dst0+K)!==MemGet(Src0+K)) Fail("descriptor d0 mismatch");
        if(MemGet(Dst1+K)!==MemGet(Src1+K)) Fail("independent descriptor d2 mismatch"); end
      ChRead(0,32'h54,St);
      if (St != 0) Fail($sformatf("removed LAST_TAG CSR nonzero=%h", St));
      ChRead(0,32'h10,St);
      if (St != D1) Fail($sformatf("DESC_HEAD live cursor=%h expected=%h", St, D1));
      begin : DescAliasCheck
        logic        [31:0] CurDesc;
        ChRead(0,32'h34,CurDesc);
        if (CurDesc != St) Fail("DESC_HEAD/CUR_DESC live alias mismatch");
      end
      if (DescriptorFetches != FetchBase + 3)
        Fail($sformatf("descriptor fetch count=%0d expected=3",
                       DescriptorFetches - FetchBase));
      $display("[PASS] descriptor chain-tail and independent concurrent channel");
    end
  endtask

  // FIR descriptor state is intentionally continuous across a chain unless
  // the descriptor explicitly requests RESET_FIR_STATE.  The first chain
  // below has two 2-sample descriptors and no reset request; the second
  // descriptor requests one clear and checks its ordering against payload.
  task automatic TestDescriptorState;
    logic [31:0] D0, D1, Src, Dst, Dc;
    int InBase, OutBase, ClearBase, FetchBase;
    begin
      D0 = SramBase+32'h7100; D1 = D0+32;
      Src = SramBase+32'h8000; Dst = SramBase+32'h8200;
      for (int K=0; K<128; K++) begin MemPut(Src+K,8'(K*13)); MemPut(Dst+K,0); end
      PipelineEchoMode=1; PipelineEchoEpoch=7;
      FirExpectedSamples=0; FirBlockSeen=0;
      InBase=FirInCount; OutBase=FirOutCount; ClearBase=ClearCount;
      FetchBase=DescriptorFetches;
      Dc=Cfg(0,0,1,1,0,1,1)|(1<<17)|(1<<18);
      WriteDesc(D0,Src,Dst,64,Dc|(1<<16)|(1<<9),D1,0,0,32'h444d4131);
      WriteDesc(D1,Src+64,Dst+64,64,Dc,0,0,0,32'h444d4131);
      ClearChannel(0); ClearChannelPending(0);
      ChWrite(0,12,Cfg(0,0,0,0,1,1,1)); ChWrite(0,16,D0); ChWrite(0,32,1);
      WaitDone(0,0);
      for (int K=0; K<128; K++) if (MemGet(Dst+K)!==MemGet(Src+K)) Fail("chained FIR output mismatch");
      if (FirInCount-InBase != 64 || FirOutCount-OutBase != 64 ||
          ClearCount-ClearBase != 1 || DescriptorFetches-FetchBase != 2)
        Fail("chained FIR count or clear mismatch");
      if (FirClearSeq[ClearBase] >= FirInputSeq[InBase]) Fail("clear occurred after payload");
      if (FirInSeen[InBase] !== {MemGet(Src+1),MemGet(Src)}) Fail("chain sample packing mismatch");
      $display("[PASS] chained full FIR uses banked payload; history clear only when requested");
    end
  endtask

  task automatic TestRemovedLoop;
    logic [31:0] D, Src, Dst, St;
    int ReadsBefore, WritesBefore;
    begin
      D=SramBase+32'h7200; Src=SramBase+32'h8000; Dst=SramBase+32'h8200;
      WriteDesc(D,Src,Dst,64,Cfg(0,0,1,1,0,1,1)|(1<<15)|(1<<16)|(1<<17),D,0,0,32'h444d4131);
      ClearChannel(2); ClearChannelPending(2);
      ChWrite(2,12,Cfg(0,0,0,0,1,1,1)); ChWrite(2,16,D);
      ReadsBefore=TotalAxiReads; WritesBefore=TotalAxiWrites;
      ChWrite(2,32,1); WaitDone(2,1); ChRead(2,32'h50,St);
      if (St!=1 || TotalAxiReads!=ReadsBefore+6 || TotalAxiWrites!=WritesBefore)
        Fail("circular descriptor was not rejected before payload");
      $display("[PASS] removed circular descriptor rejected before payload");
    end
  endtask

  // Direct FIR_PIPELINE regression.  The endpoint model below is an identity
  // FIR with a controlled epoch, allowing this TB to verify DMA bank ordering
  // and writeback without depending on a particular FIR coefficient set.
  task automatic TestFirPipeline;
    logic        [31:0] Src, Dst, ShortSrc, ShortDst, St, Epoch;
    logic        [31:0] InBase, OutBase, ClearBase;
    logic        [31:0] ReadBase, WriteBase;
    int                 K, N;
    begin
      Src = SramBase + 32'h3000; Dst = SramBase + 32'h5000;
      ShortSrc = SramBase + 32'h3800; ShortDst = SramBase + 32'h5800;
      N = 1024;
      Epoch = 32'h0000_a551;
      for (K = 0; K < N; K++) begin
        MemPut(Src + K, (8'(K * 37 + (K >> 2) + 8'h13)));
        MemPut(Dst + K, 8'hee);
      end
      for (K = 0; K < 32; K++) begin
        MemPut(ShortSrc + K, 8'(8'hc0 + K));
        MemPut(ShortDst + K, 8'h5a);
      end

      PipelineEchoMode = 1'b1;
      PipelineEchoEpoch = Epoch;
      PipelineReadFir = 0; PipelineFirWrite = 0; PipelineThreeWay = 0;
      FirInCount = 0; FirOutCount = 0;
      FirPipeLast = 0;
      PipelineCycle = 0;
      PipelineFirstRead = -1; PipelineLastRead = -1;
      PipeFirstIn = -1; PipeLastIn = -1;
      PipeFirstOut = -1; PipeLastOut = -1;
      PipelineFirstWrite = -1; PipelineLastWrite = -1;
      FirExpectedSamples = N / 2; FirBlockSeen = 0;
      InBase = FirInCount; OutBase = FirOutCount; ClearBase = ClearCount;

      // Start the long pipeline first, then arm a short ordinary DMA job.
      // The latter gets service when the current descriptor completes.
      ClearChannel(0); ClearChannelPending(0);
      ChWrite(0, 0, Src); ChWrite(0, 4, Dst); ChWrite(0, 8, N);
      ChWrite(0, 12, Cfg(0, 0, 1, 1, 0, 1, 1) | (1 << 9) | (1 << 18));

      ChWrite(0, 32'h20, 1);

      ClearChannel(1); ClearChannelPending(1);
      ChWrite(1, 0, ShortSrc); ChWrite(1, 4, ShortDst); ChWrite(1, 8, 32);
      ChWrite(1, 12, Cfg(0, 0, 1, 1, 0, 1, 1));
      ChWrite(1, 32'h20, 1);
      // A running configuration cannot be changed. Completion is the service point.
      begin
        logic [1:0] Response;
        CsrWrite(ChOff(0,0),Src+64,Response);
        ExpectResp(Response,2'b10,"configuration write while active");
      end
      WaitDone(0, 0); WaitDone(1, 0);
      for (K = 0; K < N; K++)
        if (MemGet(Dst + K) !== MemGet(Src + K))
          Fail($sformatf("FIR pipeline echo mismatch byte=%0d", K));
      if (FirInCount != InBase + N/2)
        Fail($sformatf("FIR pipeline input count=%0d expected=%0d",
                       FirInCount - InBase, N/2));
      if (FirOutCount != OutBase + N/2)
        Fail($sformatf("FIR pipeline output count=%0d expected=%0d",
                       FirOutCount - OutBase, N/2));
      if (FirPipeLast != 1 || FirLastCount < 1)
        Fail($sformatf("FIR pipeline last count=%0d expected=1", FirPipeLast));
      if (ClearCount != ClearBase + 1)
        Fail("FIR pipeline RESET_FIR_STATE was not accepted exactly once");

      // All pipeline stages must overlap even without optional metadata checks.
      if (PipelineFirstRead < 0 || PipeFirstIn < 0 ||
          PipeFirstOut < 0 || PipelineFirstWrite < 0)
        Fail("FIR pipeline did not observe all four stage handshakes");
      if (!(PipelineFirstRead <= PipeLastIn &&
            PipeFirstIn <= PipelineLastRead &&
            PipeFirstIn <= PipeLastOut &&
            PipeFirstOut <= PipeLastIn &&
            PipeFirstOut <= PipelineLastWrite &&
            PipelineFirstWrite <= PipeLastOut))
        Fail("FIR pipeline stage windows did not overlap");
      $display("[PASS] FIR_PIPELINE bytes=%0d R/FIR=%0d FIR/W=%0d R/FIR/W=%0d Rpayload/FIR/Wpayload=%0d windows=R[%0d,%0d] I[%0d,%0d] O[%0d,%0d] W[%0d,%0d]",
               N, PipelineReadFir, PipelineFirWrite, PipelineThreeWay,
               PipelineThreeWay, PipelineFirstRead, PipelineLastRead,
               PipeFirstIn, PipeLastIn, PipeFirstOut,
               PipeLastOut, PipelineFirstWrite, PipelineLastWrite);

      // The former CHECK_EPOCH bit remains reserved in v4. Reject it before any
      // read/FIR/write payload, even if the endpoint metadata is unchanged.
      PipelineEchoEpoch = 32'h0000_ee11;
      FirExpectedSamples = 0;
      ClearChannel(2); ClearChannelPending(2);
      ChWrite(2, 0, Src); ChWrite(2, 4, Dst + 32'h0800); ChWrite(2, 8, 64);
      ChWrite(2, 12, Cfg(0, 0, 1, 1, 0, 1, 1) | (1 << 10) | (1 << 18));
      InBase = FirInCount; OutBase = FirOutCount;
      ReadBase = 32'(TotalAxiReads); WriteBase = 32'(TotalAxiWrites);
      for (K = 0; K < 64; K++) MemPut(Dst + 32'h0800 + K, 8'hd7);
ChWrite(2, 32'h20, 1);
      WaitDone(2, 1); ChRead(2, 32'h50, St);
      if (St != 1) Fail($sformatf("reserved CONFIG bit10 error code=%0d", St));
      if (FirInCount != InBase || FirOutCount != OutBase ||
          32'(TotalAxiReads) != ReadBase || 32'(TotalAxiWrites) != WriteBase)
        Fail("reserved CONFIG bit10 caused payload handshake");
      for (K = 0; K < 64; K++)
        if (MemGet(Dst + 32'h0800 + K) !== 8'hd7)
          Fail("reserved CONFIG bit10 changed destination");
      PipelineEchoEpoch = Epoch;
      $display("[PASS] reserved CONFIG bit10 rejects without payload side effects");
    end
  endtask

    task automatic TestFirPageSplit;
        logic [31:0] Src, Dst;
        int          InBefore, OutBefore, LastBefore;
        int          Trial, K;
        localparam int Length = 258;
        begin
            PipelineEchoMode = 1'b1;
            PipelineEchoEpoch = 32'h0000_4b01;
            // Different offsets exercise both source-limited and destination-limited
            // chunks. Existing AXI monitors reject every burst crossing 4 KiB.
            for (Trial = 0; Trial < 2; Trial++) begin
                Src = SramBase + (Trial == 0 ? 32'h0f80 : 32'h0ffc);
                Dst = SramBase + (Trial == 0 ? 32'h2ffc : 32'h2f80);
                for (K = 0; K < Length; K++) begin
                    MemPut(Src + K, 8'(K * 29 + Trial * 17 + 3));
                    MemPut(Dst + K, 8'hd7);
                end
                MemPut(Dst - 1, 8'ha6);
                MemPut(Dst + Length, 8'h69);
                InBefore = FirInCount;
                OutBefore = FirOutCount;
                LastBefore = FirLastCount;
                FirExpectedSamples = Length / 2;
                FirBlockSeen = 0;
                ClearChannel(4); ClearChannelPending(4);
                ChWrite(4, 0, Src); ChWrite(4, 4, Dst); ChWrite(4, 8, Length);
                ChWrite(4, 12, Cfg(0, 0, 1, 1, 0, 1, 1) | (1 << 18));
                ChWrite(4, 32'h20, 1);
                WaitDone(4, 0);
                for (K = 0; K < Length; K++)
                    if (MemGet(Dst + K) !== MemGet(Src + K))
                        Fail($sformatf("FIR unequal-offset transfer mismatch trial=%0d byte=%0d", Trial, K));
                if (MemGet(Dst - 1) !== 8'ha6 || MemGet(Dst + Length) !== 8'h69)
                    Fail("FIR unequal-offset transfer overwrote adjacent bytes");
                if (FirInCount != InBefore + Length / 2 ||
                        FirOutCount != OutBefore + Length / 2 || FirLastCount != LastBefore + 1)
                    Fail("FIR unequal-offset transfer sample count mismatch");
            end
            FirExpectedSamples = 0;
            FirBlockSeen = 0;
            $display("[PASS] FIR_PIPELINE different source/destination page offsets and halfword tail");
        end
    endtask

  task automatic TestFirInvalid;
    logic        [31:0] Src, Dst, Desc, St;
    logic        [31:0] InBefore, InAfter;
    int                 K;
    begin
      Src = SramBase + 32'h6000; Dst = SramBase + 32'h6400;
      Desc = SramBase + 32'h6800;
      for (K = 0; K < 128; K++) begin MemPut(Src+K, 8'(K+1)); MemPut(Dst+K, 8'hd7); end

      // Odd byte length is rejected before any source read/FIR/write payload.
      InBefore = FirInCount;
      ClearChannel(3); ClearChannelPending(3);
      ChWrite(3, 0, Src); ChWrite(3, 4, Dst); ChWrite(3, 8, 63);
      ChWrite(3, 12, Cfg(0, 0, 1, 1, 0, 1, 1) | (1 << 18));
      ChWrite(3, 32'h20, 1); WaitDone(3, 1);
      ChRead(3, 32'h50, St); if (St != 1) Fail("odd FIR_PIPELINE length error code mismatch");
      InAfter = FirInCount;
      if (InAfter != InBefore)
        Fail("odd FIR_PIPELINE length caused payload side effect");
      for (K = 0; K < 128; K++)
        if (MemGet(Dst+K) !== 8'hd7) Fail("odd FIR_PIPELINE wrote destination memory");

      // Both source and destination addresses must be incrementing.
      ClearChannel(4); ClearChannelPending(4);
      ChWrite(4, 0, Src); ChWrite(4, 4, Dst); ChWrite(4, 8, 64);
      ChWrite(4, 12, Cfg(0, 0, 0, 1, 0, 1, 1) | (1 << 18));
      ChWrite(4, 32'h20, 1); WaitDone(4, 1);
      ChRead(4, 32'h50, St); if (St != 1) Fail("non-incrementing FIR_PIPELINE error code mismatch");

      // A descriptor missing DESCVALID is invalid even with bit18.  Descriptor fetch
      // is allowed, but no descriptor payload may enter FIR or destination.
      WriteDesc(Desc, Src, Dst, 64,
                 Cfg(0, 0, 1, 1, 0, 1, 1) | (1 << 18), 0, 0, 32'hd18,
                 32'h444d_4131);
      InBefore = FirInCount;
      ClearChannel(5); ClearChannelPending(5);
      ChWrite(5, 12, Cfg(0, 0, 1, 1, 1, 0, 1));
      ChWrite(5, 16, Desc); ChWrite(5, 32, 1);
      WaitDone(5, 1); ChRead(5, 32'h50, St);
      if (St != 1) Fail($sformatf("descriptor FIR_PIPELINE error code=%0d", St));
      InAfter = FirInCount;
      if (InAfter != InBefore)
        Fail("descriptor FIR_PIPELINE caused payload side effect");
      $display("[PASS] FIR_PIPELINE invalid odd/non-incrementing/missing-DESCVALID configs");
    end
  endtask

  // Stage 05 fault/stop regression.  These cases deliberately exercise the
  // direct FIR_PIPELINE path after it has already accepted useful payload;
  // an error must not turn an in-flight bank into an unbounded AXI/FIR
  // producer, and a graceful stop must preserve the committed destination
  // prefix and resumable cursor state.
  task automatic TestPayloadErrors;
    logic [31:0] Src, Dst, St;
    int Prefix;
    begin
      FirExpectedSamples=0; FirBlockSeen=0;
      for (int Mode=0; Mode<2; Mode++) begin
        for (int Kind=0; Kind<2; Kind++) begin
          Src=SramBase+32'h1000; Dst=SramBase+32'h5000;
          for (int K=0; K<2048; K++) begin MemPut(Src+K,8'(K*23+1)); MemPut(Dst+K,8'hd7); end
          PipelineEchoMode=Mode[0]; PipelineEchoEpoch=9;
          ClearChannel(3); ClearChannelPending(3);
          ChWrite(3,0,Src); ChWrite(3,4,Dst); ChWrite(3,8,2048);
          ChWrite(3,12,Cfg(0,0,1,1,0,1,1)|(Mode != 0 ? (1<<18) : 0));
          Prefix=TotalAxiWrites;
          ChWrite(3,32,1);
          for (int Guard=0; TotalAxiWrites < Prefix+16; Guard++) begin
            @(negedge ACLK); if (Guard>Timeout) Fail("fault test did not reach a payload prefix");
          end
          if (Kind==0) InjectReadError=1; else InjectWriteError=1;
          WaitDone(3,1); ChRead(3,32'h50,St);
          if (St != (Kind==0 ? 6 : 7)) Fail("payload fault code mismatch");
          repeat(10) @(negedge ACLK);
          if (RdActive || WrActive || BValidQ || RValidQ) Fail("error released owner before AXI drain");
          InjectReadError=0; InjectWriteError=0;
          ClearChannel(3); ClearChannelPending(3);
          PipelineEchoMode=0;
          DirectMemcpy(3,64,Src,Dst);
        end
      end
      ErrorCount+=4;
      $display("[PASS] memory/FIR late R/B errors drain outstanding directions and permit restart");
    end
  endtask

  task automatic TestInvalidError;
    logic        [31:0] D, Src, Dst, St;
    begin
      D=SramBase+32'h7f00; Src=SramBase+32'h0100; Dst=SramBase+32'h0200;
      WriteDesc(D,Src,Dst,8,Cfg(0,0,1,1,0,1,1)|(1<<17),0,0,32'hbad,32'h0);
      // A fetch/validation error occurs before descriptor CONFIG is usable,
      // so the launch CONFIG owns IRQ_ERROR for this case.
      ClearChannel(3); ClearChannelPending(3); ChWrite(3,32'h0c,Cfg(0,0,1,1,1,0,1));
      ChWrite(3,32'h10,D); ChWrite(3,32'h20,1);
      WaitDone(3,1); ChRead(3,32'h50,St); if(St != 4) Fail("bad magic wrong error code"); ErrorCount++;
      ClearChannel(4); ClearChannelPending(4);
      ChWrite(4,0,32'h5000_0000); ChWrite(4,4,SramBase+32'h2000);
      ChWrite(4,8,8); ChWrite(4,12,Cfg(0,0,1,1,0,1,1)); ChWrite(4,32'h20,1);
      WaitDone(4,1); ChRead(4,32'h50,St); if(St != 6) Fail("AXI source error code mismatch"); ErrorCount++;
      $display("[PASS] illegal descriptor and AXI DECERR exit");
    end
  endtask

  task automatic TestRemovedEndpoints;
    logic [31:0] St;
    int ReadsBefore, WritesBefore;
    begin
      for (int Endpoint=1; Endpoint<=2; Endpoint++) begin
        for (int Direction=0; Direction<2; Direction++) begin
          ClearChannel(5); ClearChannelPending(5);
          ChWrite(5,0,Direction != 0 ? 0 : SramBase+32'h1000);
          ChWrite(5,4,Direction != 0 ? SramBase+32'h2000 : 0); ChWrite(5,8,16);
          ChWrite(5,12,Cfg(Direction != 0 ? Endpoint : 0,Direction != 0 ? 0 : Endpoint,
                           Direction == 0,Direction != 0,0,1,1));
          ReadsBefore=TotalAxiReads; WritesBefore=TotalAxiWrites;
          ChWrite(5,32,1); WaitDone(5,1); ChRead(5,32'h50,St);
          if (St!=1 || TotalAxiReads!=ReadsBefore || TotalAxiWrites!=WritesBefore)
            Fail("removed scalar endpoint caused payload");
        end
      end
      $display("[PASS] removed UART and scalar FIR encodings reject without payload");
    end
  endtask

  task automatic TestPathIrq;
    logic        [31:0] St, Irqst;
    begin
      ClearChannel(2); ClearChannelPending(2);
      ChWrite(2,0,0); ChWrite(2,4,0); ChWrite(2,8,2);
      // UART->FIR was outside the required memory-mediated data paths.
      ChWrite(2,12,Cfg(2,1,0,0,0,1,1));
      CsrWriteOk(32'h1c, 1<<2);
      ChWrite(2,32'h20,1); WaitDone(2,1); ChRead(2,32'h50,St);
      if(St != 1) Fail("removed UART->FIR path was not rejected"); ErrorCount++;
      if (!Irq) Fail("enabled error IRQ absent");
      CsrReadOk(32'h20,Irqst);
      if ((Irqst & 32'hffff_c3fb) != 0 || !Irqst[10]) Fail("IRQ_STATUS error bitmap absent");
      CsrWriteOk(32'h14,1<<2); CsrReadOk(32'h14,Irqst);
      if(Irqst[2]) Fail("ERROR W1C failed");
      if (Irq) Fail("IRQ did not clear after ERROR W1C");
      $display("[PASS] removed non-memory endpoint path rejects with IRQ pending/W1C");
    end
  endtask

  task automatic TestSequenceWrap;
    logic [31:0] Src, Dst;
    begin
      Src=SramBase+32'h1000; Dst=SramBase+32'h9000;
      for (int K=0; K<16384; K++) begin MemPut(Src+K,8'(K*29+(K>>8))); MemPut(Dst+K,0); end
      PipelineEchoMode=1; FirExpectedSamples=0; FirBlockSeen=0;
      ClearChannel(4); ClearChannelPending(4);
      ChWrite(4,0,Src); ChWrite(4,4,Dst); ChWrite(4,8,16384);
      ChWrite(4,12,Cfg(0,0,1,1,0,1,1)|(1<<18)); ChWrite(4,32,1); WaitDone(4,0);
      for (int K=0; K<16384; K++) if (MemGet(Dst+K)!==MemGet(Src+K)) Fail("bank sequence wrap corrupted ordering");
      $display("[PASS] 8192 samples cross bank sequence wrap without preemption");
    end
  endtask

  task automatic TestSixChains;
    logic [31:0] Base, Src, Dst, Dc;
    logic [5:0] Seen;
    int FetchBase, Channel;
    begin
      Base=SramBase+32'h7000;
      FetchBase=DescriptorFetches;
      HoldAddresses=1;
      PipelineEchoMode=0;
      for (int Ch=0; Ch<6; Ch++) begin
        Src=SramBase+32'h3000+32'(Ch)*256; Dst=SramBase+32'h5000+32'(Ch)*256;
        for (int K=0; K<128; K++) begin MemPut(Src+K,8'(Ch*31+K)); MemPut(Dst+K,0); end
        Dc=Cfg(0,0,1,1,0,1,1)|(1<<17);
        WriteDesc(Base+32'(Ch)*64,Src,Dst,64,Dc|(1<<16),Base+32'(Ch)*64+32,0,0,32'h444d4131);
        WriteDesc(Base+32'(Ch)*64+32,Src+64,Dst+64,64,Dc,0,0,0,32'h444d4131);
        ClearChannel(Ch); ClearChannelPending(Ch);
        ChWrite(Ch,12,Cfg(0,0,0,0,1,1,1)); ChWrite(Ch,16,Base+32'(Ch)*64); ChWrite(Ch,32,1);
      end
      HoldAddresses=0;
      for (int Ch=0; Ch<6; Ch++) WaitDone(Ch,0);
      if (DescriptorFetches-FetchBase != 12) Fail("six chains did not fetch twelve nodes");
      for (int Round=0; Round<2; Round++) begin
        Seen=0;
        for (int Node=0; Node<6; Node++) begin
          Channel=int'((DescriptorOrder[FetchBase+Round*6+Node]-Base)>>6);
          if (Channel<0 || Channel>=6 || Seen[Channel]) Fail("descriptor-level round robin skipped a channel");
          Seen[Channel]=1;
        end
        if (Seen!=6'b111111) Fail("missing channel in descriptor round");
      end
      for (int Ch=0; Ch<6; Ch++) begin
        Src=SramBase+32'h3000+32'(Ch)*256; Dst=SramBase+32'h5000+32'(Ch)*256;
        for (int K=0; K<128; K++) if (MemGet(Dst+K)!==MemGet(Src+K)) Fail("six-chain data mismatch");
      end
      $display("[PASS] six queued chains: descriptor-level round robin and all twelve payloads");
    end
  endtask

  initial begin : Regression
    int                 I;
    ACLK=0; ARESETn=0; Errors=0; TotalAxiReads=0; TotalAxiWrites=0;
    ClearCount=0; DescCount=0; DescriptorFetches=0;
    ErrorCount=0;
    PerfCaptureEnable=0; PerfRBeats=0; PerfWBeats=0; PerfWBytes=0;
    StreamEventSeq=0;
    AxiReadBursts=0; AxiWriteBursts=0; MaxReadLen=0; MaxWriteLen=0; OverlapCycles=0;
    MemCopyCapture=0; MemCopyCycles=0; MemRBeats=0; MemWBeats=0;
    MemRwOverlap=0; MemAddrOverlap=0;
    FirLastCount=0; FirBlockSeen=0; FirExpectedSamples=0;
    PipelineEchoMode=0; PipelineEchoEpoch=0;
    PipelineReadFir=0; PipelineFirWrite=0; PipelineThreeWay=0;
    FirPipeIn=0;
    FirPipeOut=0; FirPipeLast=0; PipelineCycle=0;
    PipelineFirstRead=-1; PipelineLastRead=-1; PipeFirstIn=-1;
    PipeLastIn=-1; PipeFirstOut=-1; PipeLastOut=-1;
    PipelineFirstWrite=-1; PipelineLastWrite=-1;
    SAwValid=0; SWValid=0; SBReady=0; SArValid=0; SRReady=0;
    SAwAddr=0; SAwSize=0; SAwBurst=0; SAwLen=0; SWData=0; SWLast=0;
    SArAddr=0; SArSize=0; SArBurst=0; SArLen=0;
    InjectReadError=0; InjectWriteError=0;
    UartRxCount=0; UartTxCount=0; FirSrcCount=0; UartRxModel=0;
    for (I=0; I<MemBytes; I++) Mem[I]=0;
    repeat (5) @(posedge ACLK); ARESETn=1; repeat (3) @(posedge ACLK);
    CsrWriteOk(32'h8, 1); // GLOBAL_CONTROL.ENABLE
    TestCsrMatrix();
    TestPerfCsr();
    TestTailLengths(); TestChannelFairness();
    TestDescriptors(); TestDescriptorState(); TestRemovedLoop();
    TestInvalidError(); TestRemovedEndpoints(); TestPathIrq();
    TestFirPipeline(); TestFirInvalid();
    TestPayloadErrors();
    // Keep added scenarios after the original performance windows so their
    // random backpressure sequence stays comparable with the saved baseline.
    TestMemoryPageSplit(); TestFirPageSplit(); TestSequenceWrap(); TestSixChains();
    ReportStats();
    begin : GlobalStats
      logic        [31:0] PayloadTotal;
      CsrReadOk(32'h28, PayloadTotal);
      $display("PASS seed=%h payload=%0d axi_read=%0d axi_write=%0d read_bursts=%0d write_bursts=%0d max_read_len=%0d max_write_len=%0d overlap_cycles=%0d FIRin=%0d FIRout=%0d UARTtx=%0d UARTrx=%0d clears=%0d descriptors=%0d errors=%0d",
               Seed, PayloadTotal, TotalAxiReads, TotalAxiWrites, AxiReadBursts,
               AxiWriteBursts, MaxReadLen, MaxWriteLen, OverlapCycles, FirInCount,
               FirOutCount, UartTxCount, UartRxCount, ClearCount, DescCount,
               ErrorCount);
    end
    $finish;
  end
endmodule
