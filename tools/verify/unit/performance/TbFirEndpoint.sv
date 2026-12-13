// Stage 02 self-checking testbench for fir_axi_endpoint.
//
// This testbench drives the project AXI subset one channel at a time where
// useful (AW and W are deliberately separated), and uses the integrated FFA
// core through its scalar compatibility wrapper. The centre coefficient is
// set to one and
// OUTPUT_SHIFT is zero, making the expected stream a 40-sample history delay.
/* verilator lint_off TIMESCALEMOD */
/* verilator lint_off BLKSEQ */
/* verilator lint_off SYNCASYNCNET */
/* verilator lint_off INITIALDLY */

module TbFirEndpoint;
  localparam logic [31:0] FirBase = 32'h4002_0000;
  localparam logic [1:0]  Okay     = 2'b00;
  localparam logic [1:0]  Slverr   = 2'b10;
  localparam int Timeout = 2000;
  localparam int Nsamples = 48;

  logic               Clk;
  logic               ResetN;

  logic               SAwValid;
  logic               SAwReady;
  logic        [31:0] SAwAddr;
  logic        [2:0]  SAwSize;
  logic        [1:0]  SAwBurst;
  logic        [7:0]  SAwLen;
  logic               SWValid;
  logic               SWReady;
  logic        [31:0] SWData;
  logic               SWLast;
  logic               SBValid;
  logic               SBReady;
  logic        [1:0]  SBResp;
  logic               SArValid;
  logic               SArReady;
  logic        [31:0] SArAddr;
  logic        [2:0]  SArSize;
  logic        [1:0]  SArBurst;
  logic        [7:0]  SArLen;
  logic               SRValid;
  logic               SRReady;
  logic        [31:0] SRData;
  logic        [1:0]  SRResp;
  logic               SRLast;
  logic               Irq;
  logic               DmaInValid;
  logic               DmaInReady;
  logic        [15:0] DmaInData;
  logic               DmaInLast;
  logic               DmaOutValid;
  logic               DmaOutReady;
  logic        [15:0] DmaOutData;
  logic        [31:0] DmaOutEpoch;
  logic               DmaClearValid;
  logic               DmaClearReady;

  logic        [31:0] SentSample [0:Nsamples-1];
  int                 Errors;
  int                 WriteTransactions;
  int                 ReadTransactions;
  int                 SampleBeats;
  int                 OutputBeats;
  logic [31:0] ExpectedEpoch = 1;
  logic               ReadLastSeen;

  FirEndpoint Dut (
    .Clk        (Clk),
    .ResetN      (ResetN),
    .SAwValid  (SAwValid),
    .SAwReady  (SAwReady),
    .SAwAddr   (SAwAddr),
    .SAwSize   (SAwSize),
    .SAwBurst  (SAwBurst),
    .SAwLen    (SAwLen),
    .SWValid   (SWValid),
    .SWReady   (SWReady),
    .SWData    (SWData),
    .SWLast    (SWLast),
    .SBValid   (SBValid),
    .SBReady   (SBReady),
    .SBResp    (SBResp),
    .SArValid  (SArValid),
    .SArReady  (SArReady),
    .SArAddr   (SArAddr),
    .SArSize   (SArSize),
    .SArBurst  (SArBurst),
    .SArLen    (SArLen),
    .SRValid   (SRValid),
    .SRReady   (SRReady),
    .SRData    (SRData),
    .SRResp    (SRResp),
    .SRLast    (SRLast),
    .Irq        (Irq),
    .DmaInValid(DmaInValid),
    .DmaInReady(DmaInReady),
    .DmaInData (DmaInData),
    .DmaInLast (DmaInLast),
    .DmaOutValid(DmaOutValid),
    .DmaOutReady(DmaOutReady),
    .DmaOutData(DmaOutData),
    .DmaOutEpoch(DmaOutEpoch),
    .DmaClearValid(DmaClearValid),
    .DmaClearReady(DmaClearReady)
  );

  always #5 Clk = ~Clk;

  task automatic Fail(input string Msg);
    begin
      Errors = Errors + 1;
      $display("[FAIL @%0t] %s", $time, Msg);
      $fatal(1, "fir_axi_endpoint testbench failure");
    end
  endtask

  task automatic ExpectResp(input logic [1:0] Actual,
                             input logic  [1:0]  ExpectedLocal,
                             input string What);
    if (Actual !== ExpectedLocal)
      Fail($sformatf("%s response %b, expected %b", What, Actual, ExpectedLocal));
  endtask

  task automatic WaitBResponse(output logic [1:0] Response);
    int                 Cycles;
    begin
      Cycles = 0;
      // Sample on a falling edge, then consume on the following rising edge.
      // This avoids a race with the endpoint's nonblocking assignments.
      while (!SBValid) begin
        @(negedge Clk);
        Cycles = Cycles + 1;
        if (Cycles > Timeout) Fail("timeout waiting for BVALID");
      end
      Response = SBResp;
      @(posedge Clk);
      if (!SBValid)
        Fail("BVALID dropped before BREADY handshake");
    end
  endtask

  task automatic AxiWriteCustom(
      input logic  [31:0] Addr,
      input logic  [31:0] Data,
      input logic  [7:0]  Len,
      input logic  [2:0]  Size,
      input logic  [1:0]  Burst,
      input logic         LastBit,
      output logic [1:0]  Response);
    begin
      SBReady = 1'b1;
      SAwAddr = Addr;
      SAwSize = Size;
      SAwBurst = Burst;
      SAwLen = Len;
      SAwValid = 1'b1;
      while (1) begin
        @(posedge Clk);
        if (SAwReady) break;
      end
      @(negedge Clk);
      SAwValid = 1'b0;
      SWData = Data;
      SWLast = LastBit;
      SWValid = 1'b1;
      while (1) begin
        @(posedge Clk);
        if (SWReady) break;
      end
      @(negedge Clk);
      SWValid = 1'b0;
      WaitBResponse(Response);
      @(negedge Clk);
      SBReady = 1'b0;
      WriteTransactions = WriteTransactions + 1;
    end
  endtask

  task automatic AxiWriteSingle(input logic [31:0] Addr,
                                   input logic  [31:0] Data,
                                   output logic [1:0]  Response);
    AxiWriteCustom(Addr, Data, 8'd0, 3'd2, 2'b00, 1'b1, Response);
  endtask

  task automatic AxiWriteBurst(input logic [31:0] Addr,
                                  input int           unsigned Beats,
                                  input logic  [1:0]  Burst,
                                  input logic         EarlyLast,
                                  input logic         MissingLast,
                                  input int           unsigned StartIndex,
                                  output logic [1:0]  Response);
    int                 I;
    int                 Cycles;
    begin
      if (Beats < 1 || Beats > 256) Fail("bad test burst length");
      SBReady = 1'b1;
      SAwAddr = Addr;
      SAwSize = 3'd2;
      SAwBurst = Burst;
      SAwLen = 8'(Beats - 1);
      SAwValid = 1'b1;
      while (1) begin
        @(posedge Clk);
        if (SAwReady) break;
      end
      @(negedge Clk);
      SAwValid = 1'b0;
      for (I = 0; I < Beats; I = I + 1) begin
        SWData = SentSample[StartIndex + I];
        SWLast = MissingLast ? 1'b0 : (EarlyLast ? (I == 0) : (I == Beats-1));
        SWValid = 1'b1;
        Cycles = 0;
        while (1) begin
          @(posedge Clk);
          if (SWReady) break;
          Cycles = Cycles + 1;
          if (Cycles > Timeout) Fail("timeout waiting for WREADY");
        end
        @(negedge Clk);
        SWValid = 1'b0;
        // An early WLAST terminates the endpoint transaction.  Do not drive
        // extra beats into a new transaction in this recovery test.
        if (EarlyLast) break;
      end
      WaitBResponse(Response);
      @(negedge Clk);
      SBReady = 1'b0;
      WriteTransactions = WriteTransactions + 1;
    end
  endtask

  task automatic AxiReadCustom(input logic [31:0] Addr,
                                 input logic  [7:0]  Len,
                                 input logic  [2:0]  Size,
                                 input logic  [1:0]  Burst,
                                 output logic [1:0]  Response,
                                 output logic [31:0] Data);
    int                 Cycles;
    begin
      SRReady = 1'b1;
      SArAddr = Addr;
      SArSize = Size;
      SArBurst = Burst;
      SArLen = Len;
      SArValid = 1'b1;
      while (1) begin
        @(posedge Clk);
        if (SArReady) break;
      end
      @(negedge Clk);
      SArValid = 1'b0;
      Cycles = 0;
      while (!SRValid) begin
        @(negedge Clk);
        Cycles = Cycles + 1;
        if (Cycles > Timeout) Fail("timeout waiting for RVALID");
      end
      Response = SRResp;
      Data = SRData;
      ReadLastSeen = SRLast;
      @(posedge Clk);
      if (!SRValid)
        Fail("RVALID dropped before RREADY handshake");
      @(negedge Clk);
      SRReady = 1'b0;
      ReadTransactions = ReadTransactions + 1;
    end
  endtask

  task automatic AxiReadSingle(input logic [31:0] Addr,
                                  output logic [1:0]  Response,
                                  output logic [31:0] Data);
    AxiReadCustom(Addr, 8'd0, 3'd2, 2'b00, Response, Data);
    if (ReadLastSeen !== 1'b1)
      Fail("single-beat read did not assert RLAST");
  endtask

  task automatic ReadOutputBurst(input int unsigned Beats,
                                   input logic  [1:0]  Burst,
                                   input bit           HoldFirst,
                                   output int          Got);
    int                 I;
    int                 Cycles;
    logic        [31:0] D;
    logic        [31:0] ExpectedLocal;
    logic        [31:0] HeldData;
    logic               HeldLast;
    begin
      SArAddr = FirBase + 32'h0800;
      SArSize = 3'd2;
      SArBurst = Burst;
      SArLen = 8'(Beats - 1);
      SArValid = 1'b1;
      while (1) begin
        @(posedge Clk);
        if (SArReady) break;
      end
      @(negedge Clk);
      SArValid = 1'b0;
      Got = 0;
      for (I = 0; I < Beats; I = I + 1) begin
        SRReady = (HoldFirst && I == 0) ? 1'b0 : 1'b1;
        Cycles = 0;
        while (!SRValid) begin
          @(negedge Clk);
          Cycles = Cycles + 1;
          if (Cycles > Timeout) Fail("timeout waiting for output RVALID");
        end
        D = SRData;
        HeldData = SRData;
        HeldLast = SRLast;
        if (HoldFirst && I == 0) begin
          repeat (3) begin
            @(negedge Clk);
            if (!SRValid || SRData !== HeldData || SRLast !== HeldLast ||
                SRResp !== Okay)
              Fail("R payload/LAST/RESP changed while RREADY was low");
          end
          SRReady = 1'b1;
        end
        ExpectedLocal = (I < 40) ? 32'd0 : SentSample[I-40];
        if (SRResp !== Okay)
          Fail($sformatf("output beat %0d returned response %b", I, SRResp));
        if (D !== ExpectedLocal)
          Fail($sformatf("output beat %0d data %h, expected %h", I, D, ExpectedLocal));
        if (SRLast !== (I == Beats-1))
          Fail($sformatf("output beat %0d RLAST mismatch", I));
        @(posedge Clk);
        if (!SRValid)
          Fail("RVALID dropped before output handshake");
        Got = Got + 1;
        OutputBeats = OutputBeats + 1;
        @(negedge Clk);
      end
      SRReady = 1'b0;
      ReadTransactions = ReadTransactions + 1;
    end
  endtask

  task automatic WaitForEpoch(input logic [31:0] Epoch);
    logic        [1:0]  R;
    logic        [31:0] D;
    int                 I;
    begin
      for (I = 0; I < Timeout; I = I + 1) begin
        AxiReadSingle(FirBase + 32'h0010, R, D);
        ExpectResp(R, Okay, "COEFF_EPOCH read");
        if (D == Epoch) return;
      end
      Fail("timeout waiting for coefficient epoch");
    end
  endtask

  task automatic CheckStatic(input logic [31:0] Addr,
                              input logic  [31:0] ExpectedLocal,
                              input string What);
    logic        [1:0]  R;
    logic        [31:0] D;
    begin
      AxiReadSingle(FirBase + Addr, R, D);
      ExpectResp(R, Okay, What);
      if (D !== ExpectedLocal)
        Fail($sformatf("%s data %h, expected %h", What, D, ExpectedLocal));
    end
  endtask

  task automatic DmaPush(input logic [15:0] Data, input logic LastBit);
    int                 Cycles;
    begin
      DmaInData  = Data;
      DmaInLast  = LastBit;
      DmaInValid = 1'b1;
      Cycles = 0;
      while (1) begin
        @(posedge Clk);
        if (DmaInReady) break;
        Cycles = Cycles + 1;
        if (Cycles > Timeout) Fail("timeout waiting for DMA FIR input ready");
      end
      @(negedge Clk);
      DmaInValid = 1'b0;
      DmaInLast  = 1'b0;
    end
  endtask

  task automatic DmaClear;
    int                 Cycles;
    begin
      DmaClearValid = 1'b1;
      Cycles = 0;
      while (1) begin
        @(posedge Clk);
        if (DmaClearReady) break;
        Cycles = Cycles + 1;
        if (Cycles > Timeout) Fail("timeout waiting for DMA FIR clear ready");
      end
      @(negedge Clk);
      DmaClearValid = 1'b0;
    end
  endtask

  // The first output handshake is deliberately observed with DMA ready and
  // then (on selected beats) stalled.  The registered endpoint owner must
  // keep valid/data/epoch unchanged through that backpressure.
  task automatic DmaPopStream(input int Count, input int ExpectedBase);
    int                 I;
    int                 Cycles;
    logic        [15:0] HeldData;
    logic        [31:0] HeldEpoch;
    logic        [15:0] ExpectedLocal;
    begin
      for (I = 0; I < Count; I = I + 1) begin
        DmaOutReady = 1'b1;
        Cycles = 0;
        while (!DmaOutValid) begin
          @(negedge Clk);
          Cycles = Cycles + 1;
          if (Cycles > Timeout) Fail("timeout waiting for DMA FIR output valid");
        end
        HeldData  = DmaOutData;
        HeldEpoch = DmaOutEpoch;
        if (HeldEpoch !== ExpectedEpoch)
          Fail($sformatf("DMA output beat %0d epoch %0d, expected %0d",
                         I, HeldEpoch, ExpectedEpoch));
        DmaOutReady = ((I % 3) == 1) ? 1'b0 : 1'b1;
        if ((I % 3) == 1) begin
          repeat (3) begin
            @(negedge Clk);
            if (!DmaOutValid || DmaOutData !== HeldData
                || DmaOutEpoch !== HeldEpoch)
              Fail("DMA FIR output changed while ready was low");
          end
          DmaOutReady = 1'b1;
          #1;
        end
        if (ExpectedBase < 0)
          ExpectedLocal = 16'd0;
        else if (I < 40)
          ExpectedLocal = 16'd0;
        else
          ExpectedLocal = SentSample[ExpectedBase + I - 40][15:0];
        if (DmaOutData !== ExpectedLocal)
          Fail($sformatf("DMA output beat %0d data %h, expected %h",
                         I, DmaOutData, ExpectedLocal));
        @(posedge Clk);
        if (!DmaOutValid)
          Fail("DMA output valid dropped before handshake");
        @(negedge Clk);
      end
      DmaOutReady = 1'b0;
    end
  endtask

  initial begin : TestMain
    logic        [1:0]  Resp;
    logic        [31:0] Data;
    int                 Got;
    int                 I;

    Clk = 1'b0;
    ResetN = 1'b0;
    SAwValid = 1'b0;
    SAwAddr = 32'd0;
    SAwSize = 3'd2;
    SAwBurst = 2'b00;
    SAwLen = 8'd0;
    SWValid = 1'b0;
    SWData = 32'd0;
    SWLast = 1'b0;
    SBReady = 1'b0;
    SArValid = 1'b0;
    SArAddr = 32'd0;
    SArSize = 3'd2;
    SArBurst = 2'b00;
    SArLen = 8'd0;
    SRReady = 1'b0;
    DmaInValid = 1'b0;
    DmaInData = 16'd0;
    DmaInLast = 1'b0;
    DmaOutReady = 1'b0;
    DmaClearValid = 1'b0;
    Errors = 0;
    WriteTransactions = 0;
    ReadTransactions = 0;
    SampleBeats = 0;
    OutputBeats = 0;
    for (I = 0; I < Nsamples; I = I + 1)
      SentSample[I] = 32'd0;

    repeat (4) @(posedge Clk);
    ResetN = 1'b1;
    repeat (2) @(posedge Clk);

    CheckStatic(32'h0000, 32'h4649_5231, "ID");
    CheckStatic(32'h0030, 32'd3, "core lanes");
    CheckStatic(32'h0034, 32'd12, "core latency");
    CheckStatic(32'h003c, 32'd82, "maximum taps");
    AxiWriteSingle(FirBase+32'h0038, 32'd0, Resp); ExpectResp(Resp, Slverr, "tap count");
    AxiWriteSingle(FirBase+32'h0038, 32'd83, Resp); ExpectResp(Resp, Slverr, "tap count");
    AxiWriteSingle(FirBase+32'h0038, 32'd82, Resp); ExpectResp(Resp, Okay, "tap count");
    CheckStatic(32'h0038, 32'd82, "staged 82 taps");
    CheckStatic(32'h0040, 32'd81, "length applies on commit");
    AxiWriteSingle(FirBase+32'h0038, 32'd81, Resp); ExpectResp(Resp, Okay, "tap count");
    CheckStatic(32'h0010, 32'd0, "initial COEFF_EPOCH");
    CheckStatic(32'h0014, 32'd0, "initial ACCEPTED_COUNT");
    CheckStatic(32'h0018, 32'd0, "initial PRODUCED_COUNT");
    CheckStatic(32'h0028, 32'd0, "initial IRQ_STATUS");

    // AXI shape, direction and decode error checks.
    AxiWriteCustom(FirBase + 32'h0000, 32'h1234, 8'd0, 3'd2, 2'b00, 1'b1, Resp);
    ExpectResp(Resp, Slverr, "write to ID");
    AxiWriteCustom(FirBase + 32'h000c, 32'd0, 8'd0, 3'd1, 2'b00, 1'b1, Resp);
    ExpectResp(Resp, Slverr, "non-32-bit write");
    AxiWriteCustom(FirBase + 32'h000c, 32'd0, 8'd0, 3'd2, 2'b10, 1'b1, Resp);
    ExpectResp(Resp, Slverr, "WRAP write");
    AxiWriteCustom(FirBase + 32'h000c, 32'd0, 8'd0, 3'd2, 2'b00, 1'b0, Resp);
    ExpectResp(Resp, Slverr, "missing WLAST");
    AxiReadCustom(FirBase + 32'h0004, 8'd0, 3'd2, 2'b00, Resp, Data);
    ExpectResp(Resp, Slverr, "read CONTROL");
    if (^Data === 1'bx) Fail("read CONTROL returned X payload");
    AxiReadCustom(FirBase + 32'h0000, 8'd0, 3'd1, 2'b00, Resp, Data);
    ExpectResp(Resp, Slverr, "non-32-bit read");
    if (^Data === 1'bx) Fail("bad-size read returned X payload");
    AxiReadCustom(FirBase + 32'h0000, 8'd0, 3'd2, 2'b10, Resp, Data);
    ExpectResp(Resp, Slverr, "WRAP read");
    if (^Data === 1'bx) Fail("WRAP read returned X payload");

    // Configure an identity-like delayed response: h[40] = 1, shift = 0.
    AxiWriteSingle(FirBase + 32'h000c, 32'd0, Resp);
    ExpectResp(Resp, Okay, "OUTPUT_SHIFT write");
    CheckStatic(32'h000c, 32'd0, "OUTPUT_SHIFT");
    for (I = 0; I < 41; I = I + 1) begin
      AxiWriteSingle(FirBase + 32'h0100 + I*4,
                       (I == 40) ? 32'h0000_0001 : 32'd0, Resp);
      ExpectResp(Resp, Okay, $sformatf("COEFF[%0d] write", I));
    end
    AxiWriteSingle(FirBase + 32'h002c, 32'h0000_0005, Resp);
    ExpectResp(Resp, Okay, "IRQ_ENABLE write");
    AxiWriteSingle(FirBase + 32'h0004, 32'h0000_0003, Resp);
    ExpectResp(Resp, Slverr, "illegal CONTROL combination");
    AxiWriteSingle(FirBase + 32'h0004, 32'h0000_0001, Resp);
    ExpectResp(Resp, Okay, "COMMIT write");
    WaitForEpoch(32'd1);
    CheckStatic(32'h0028, 32'h0000_0001, "COMMIT_DONE IRQ_STATUS");
    if (!Irq) Fail("commit IRQ was not asserted");
    AxiWriteSingle(FirBase + 32'h0028, 32'h0000_0001, Resp);
    ExpectResp(Resp, Okay, "COMMIT_DONE W1C");
    CheckStatic(32'h0028, 32'd0, "cleared COMMIT_DONE IRQ_STATUS");

    // Send 48 samples as one INCR burst.  The output is intentionally read
    // with its first beat stalled to exercise natural output backpressure and
    // R payload stability.
    for (I = 0; I < Nsamples; I = I + 1)
      SentSample[I] = (I < 8) ? (32'd1 + I) : (32'hffff_ff00 + I);
    // Start the output read address before the input burst.  This is required
    // for a finite output FIFO: waiting for the whole input burst first would
    // intentionally deadlock once the FIR output FIFO becomes full.
    fork
      begin
        AxiWriteBurst(FirBase + 32'h0400, 2, 2'b00, 1'b0, 1'b0, 0, Resp);
        ExpectResp(Resp, Okay, "INPUT_DATA FIXED burst");
        AxiWriteBurst(FirBase + 32'h0404, 6, 2'b01, 1'b0, 1'b0, 2, Resp);
        ExpectResp(Resp, Okay, "short INPUT_DATA INCR burst");
        // The first eight accepted samples leave the FIR busy while the
        // output is still in its pipeline.  OUTPUT_SHIFT is idle-only and
        // must therefore return SLVERR at this point.
        AxiWriteSingle(FirBase + 32'h000c, 32'd1, Resp);
        ExpectResp(Resp, Slverr, "OUTPUT_SHIFT write while busy");
        AxiWriteBurst(FirBase + 32'h0420, Nsamples-8, 2'b01, 1'b0, 1'b0, 8, Resp);
        ExpectResp(Resp, Okay, "INPUT_DATA INCR burst");
        SampleBeats = Nsamples;
      end
      begin
        ReadOutputBurst(Nsamples, 2'b00, 1'b1, Got);
      end
    join
    if (Got != Nsamples) Fail("did not consume all expected output beats");

    // OUTPUT_AVAILABLE remains sticky until W1C, even after the output FIFO is
    // empty.  Verify counters and IRQ behaviour after all output handshakes.
    CheckStatic(32'h0014, Nsamples, "ACCEPTED_COUNT");
    CheckStatic(32'h0018, Nsamples, "PRODUCED_COUNT");
    CheckStatic(32'h0028, 32'h0000_0004, "OUTPUT_AVAILABLE IRQ_STATUS");
    if (!Irq) Fail("output IRQ was not asserted");
    AxiWriteSingle(FirBase + 32'h0028, 32'h0000_0004, Resp);
    ExpectResp(Resp, Okay, "OUTPUT_AVAILABLE W1C");
    CheckStatic(32'h0028, 32'd0, "cleared OUTPUT_AVAILABLE IRQ_STATUS");

    // Establish a deterministic history before the direct-sideband tests.
    DmaClear();

    // Direct DMA input wins over a simultaneous AXI INPUT_DATA beat.  The
    // AXI W channel must remain stalled for the DMA handshake, then accept
    // its own beat after DMA releases the stream.
    SBReady = 1'b1;
    SAwAddr = FirBase + 32'h0400;
    SAwSize = 3'd2;
    SAwBurst = 2'b00;
    SAwLen = 8'd0;
    SAwValid = 1'b1;
    while (1) begin
      @(posedge Clk);
      if (SAwReady) break;
    end
    @(negedge Clk);
    SAwValid = 1'b0;
    SWData = 32'h0000_2222;
    SWLast = 1'b1;
    SWValid = 1'b1;
    DmaInData = 16'h1111;
    DmaInLast = 1'b1;
    DmaInValid = 1'b1;
    #1;
    if (SWReady !== 1'b0)
      Fail("AXI input was not backpressured by DMA input");
    if (DmaInReady !== 1'b1)
      Fail("DMA input was not granted over AXI input");
    @(posedge Clk);
    #1;
    DmaInValid = 1'b0;
    DmaInLast = 1'b0;
    #1;
    if (SWReady !== 1'b1)
      Fail("AXI input did not resume after DMA input handshake");
    @(posedge Clk);
    @(negedge Clk);
    SWValid = 1'b0;
    WaitBResponse(Resp);
    ExpectResp(Resp, Okay, "AXI input after DMA arbitration");
    @(negedge Clk);
    SBReady = 1'b0;
    CheckStatic(32'h0014, 50, "accepted count after DMA/AXI input arbitration");
    DmaPopStream(2, -1);

    // 末组不足三点也输出实际样本；提交后仍保留真实历史，不推进补零位置。
    DmaPush(16'h3333, 1'b1);
    DmaPopStream(1, -1);
    AxiWriteSingle(FirBase + 32'h01a0, 32'h0000_0001, Resp);
    ExpectResp(Resp, Okay, "inactive center coefficient");
    AxiWriteSingle(FirBase + 32'h0004, 32'h0000_0001, Resp);
    ExpectResp(Resp, Okay, "COMMIT after partial group output");
    WaitForEpoch(32'd2);
    ExpectedEpoch = 2;
    DmaClear();

    // DMA state-clear also wins over a simultaneous AXI RESET_STATE.  This
    // tests the other sideband conflict and verifies that DMA clear is not
    // confused with dma_in_last.
    SBReady = 1'b1;
    SAwAddr = FirBase + 32'h0004;
    SAwSize = 3'd2;
    SAwBurst = 2'b00;
    SAwLen = 8'd0;
    SAwValid = 1'b1;
    while (1) begin
      @(posedge Clk);
      if (SAwReady) break;
    end
    @(negedge Clk);
    SAwValid = 1'b0;
    SWData = 32'h0000_0002;
    SWLast = 1'b1;
    SWValid = 1'b1;
    DmaClearValid = 1'b1;
    #1;
    if (SWReady !== 1'b0)
      Fail("AXI RESET_STATE was not backpressured by DMA clear");
    if (DmaClearReady !== 1'b1)
      Fail("DMA state-clear was not granted over AXI RESET_STATE");
    @(posedge Clk);
    #1;
    DmaClearValid = 1'b0;
    #1;
    if (SWReady !== 1'b1)
      Fail("AXI RESET_STATE did not resume after DMA clear handshake");
    @(posedge Clk);
    @(negedge Clk);
    SWValid = 1'b0;
    WaitBResponse(Resp);
    ExpectResp(Resp, Okay, "AXI RESET_STATE after DMA arbitration");
    @(negedge Clk);
    SBReady = 1'b0;

    // DMA末组触发输出，不清历史。
    // With center-tap identity
    // coefficients and an explicit clear, the first 40 outputs are zero and
    // output 40 is the first input sample even though dma_in_last is asserted
    // on that block's final input.
    for (I = 0; I < 42; I = I + 1)
      SentSample[I] = 32'h0000_0100 + I;
    fork
      begin
        for (I = 0; I < 42; I = I + 1)
          DmaPush(SentSample[I][15:0], I == 41);
      end
      begin
        DmaPopStream(42, 0);
      end
    join

    // Invalid multi-beat register access and input WLAST recovery.
    AxiWriteCustom(FirBase + 32'h000c, 32'd0, 8'd1, 3'd2, 2'b01, 1'b1, Resp);
    ExpectResp(Resp, Slverr, "register burst");
    AxiWriteBurst(FirBase + 32'h0400, 2, 2'b01, 1'b1, 1'b0, 0, Resp);
    ExpectResp(Resp, Slverr, "early WLAST input burst");
    AxiWriteBurst(FirBase + 32'h0400, 2, 2'b01, 1'b0, 1'b1, 0, Resp);
    ExpectResp(Resp, Slverr, "missing WLAST input burst");

    // Window-end crossing must be rejected without accepting a partial burst.
    AxiWriteBurst(FirBase + 32'h07fc, 2, 2'b01, 1'b0, 1'b0, 0, Resp);
    ExpectResp(Resp, Slverr, "input window crossing burst");
    AxiReadCustom(FirBase + 32'h0bfc, 8'd1, 3'd2, 2'b01, Resp, Data);
    ExpectResp(Resp, Slverr, "output window crossing burst");

    $display("PASS: fir_axi_endpoint transactions=%0d reads=%0d input_beats=%0d output_beats=%0d",
             WriteTransactions, ReadTransactions, SampleBeats, OutputBeats);
    $finish;
  end
endmodule
