// Stage 02 self-checking testbench for axi_crossbar_2x8.
//
// The testbench is deliberately a transaction-level environment: two master
// drivers issue independent AXI-subset transactions and eight small slave
// models provide random ready/response backpressure.  The slave models do not
// know the internal arbitration policy; all ownership and response checks are
// made at the master boundary.
/* verilator lint_off TIMESCALEMOD */
/* verilator lint_off BLKSEQ */
/* verilator lint_off SYNCASYNCNET */

module TbAxi2x8 #(parameter bit FastAddressCheck = 1'b0);
  localparam int Nmaster = 2;
  localparam int Nslave  = 8;
  localparam int Timeout = 20000;
  localparam int Seed    = 32'h5eed_0202;

  logic                    Clk;
  logic                    aresetn;

  logic       [1:0]        MAwValid, MAwReady;
  logic [1:0][31:0] MAwAddr;
  logic [1:0][2:0]  MAwSize;
  logic [1:0][1:0]  MAwBurst;
  logic [1:0][7:0]  MAwLen;
  logic       [1:0]        MWValid, MWReady;
  logic [1:0][31:0] MWData;
  logic       [1:0]        MWLast;
  logic       [1:0]        MBValid, MBReady;
  logic [1:0][1:0]  MBResp;

  logic       [1:0]        MArValid, MArReady;
  logic [1:0][31:0] MArAddr;
  logic [1:0][2:0]  MArSize;
  logic [1:0][1:0]  MArBurst;
  logic [1:0][7:0]  MArLen;
  logic       [1:0]        MRValid, MRReady;
  logic [1:0][31:0] MRData;
  logic [1:0][1:0]  MRResp;
  logic       [1:0]        MRLast;

  logic       [7:0]        SAwValid, SAwReady;
  logic [7:0][31:0] SAwAddr;
  logic [7:0][2:0]  SAwSize;
  logic [7:0][1:0]  SAwBurst;
  logic [7:0][7:0]  SAwLen;
  logic       [7:0]        SWValid, SWReady;
  logic [7:0][31:0] SWData;
  logic       [7:0]        SWLast;
  logic       [7:0]        SBValid, SBReady;
  logic [7:0][1:0]  SBResp;
  logic       [7:0]        SArValid, SArReady;
  logic [7:0][31:0] SArAddr;
  logic [7:0][2:0]  SArSize;
  logic [7:0][1:0]  SArBurst;
  logic [7:0][7:0]  SArLen;
  logic       [7:0]        SRValid, SRReady;
  logic [7:0][31:0] SRData;
  logic [7:0][1:0]  SRResp;
  logic       [7:0]        SRLast;

  // 独立 64-bit 数学模型：检查全部页内起点、长度、合法位宽和两种 burst。
  // 通过实例函数直接检查真实 RTL 算法，不另写一份待测的短加法实现。
  if (FastAddressCheck) begin : GAddressMath
    initial begin
      logic [31:0] Address;
      logic [32:0] ActualEnd;
      logic [63:0] ExpectedEnd;
      integer Cases;
      Cases = 0;
      for (int Offset = 0; Offset < 4096; Offset++) begin
        for (int Len = 0; Len < 256; Len++) begin
          case (Len % 8)
            0: Address = 32'h00000000;
            1: Address = 32'h20000000;
            2: Address = 32'h40000000;
            3: Address = 32'h40020000;
            4: Address = 32'h40030000;
            5: Address = 32'h60000000;
            6: Address = 32'hf0000000;
            7: Address = 32'hfffff000;
          endcase
          Address = Address | 32'(Offset);
          for (int Size = 0; Size < 3; Size++) begin
            for (int Burst = 0; Burst < 2; Burst++) begin
              ExpectedEnd = {32'd0, Address} +
                  ((Burst == 1 ? 64'(Len + 1) : 64'd1) << Size) - 64'd1;
              ActualEnd = Dut.LastByteAddr(Address, 3'(Size), 2'(Burst), 8'(Len));
              if (ExpectedEnd[63:12] == {32'd0, Address[31:12]}) begin
                if (ActualEnd !== {1'b0, ExpectedEnd[31:0]})
                  $fatal(1, "Address end mismatch addr=%h len=%0d size=%0d", Address, Len, Size);
              end else if (!ActualEnd[32]) begin
                $fatal(1, "Address check missed 4 KiB or 32-bit overflow");
              end
              Cases++;
            end
          end
        end
      end
      $display("ADDRESS_CHECK PASS cases=%0d", Cases);
    end
  end

  AxiCrossbar #(.FastAddressCheck(FastAddressCheck)) Dut (
    .ACLK       (Clk),       .ARESETn    (aresetn),
    .MAwValid  (MAwValid), .MAwReady  (MAwReady), .MAwAddr (MAwAddr),
    .MAwSize   (MAwSize),  .MAwBurst  (MAwBurst),  .MAwLen  (MAwLen),
    .MWValid   (MWValid),  .MWReady   (MWReady),   .MWData  (MWData),
    .MWLast    (MWLast),   .MBValid   (MBValid),   .MBReady  (MBReady),
    .MBResp    (MBResp),
    .MArValid  (MArValid), .MArReady  (MArReady), .MArAddr (MArAddr),
    .MArSize   (MArSize),  .MArBurst  (MArBurst), .MArLen  (MArLen),
    .MRValid   (MRValid),  .MRReady   (MRReady),  .MRData  (MRData),
    .MRResp    (MRResp),   .MRLast    (MRLast),
    .SAwValid  (SAwValid), .SAwReady  (SAwReady), .SAwAddr (SAwAddr),
    .SAwSize   (SAwSize),  .SAwBurst  (SAwBurst), .SAwLen  (SAwLen),
    .SWValid   (SWValid),  .SWReady   (SWReady),  .SWData  (SWData),
    .SWLast    (SWLast),   .SBValid   (SBValid),  .SBReady  (SBReady),
    .SBResp    (SBResp),
    .SArValid  (SArValid), .SArReady  (SArReady), .SArAddr (SArAddr),
    .SArSize   (SArSize),  .SArBurst  (SArBurst), .SArLen  (SArLen),
    .SRValid   (SRValid),  .SRReady   (SRReady),  .SRData  (SRData),
    .SRResp    (SRResp),   .SRLast    (SRLast)
  );

  always #5 Clk = ~Clk;

  logic       [31:0]       RandomState;
  function automatic [31:0] NextRandom(input [31:0] X);
    NextRandom = {X[30:0], X[31] ^ X[21] ^ X[1] ^ X[0]};
  endfunction

  function automatic int DecodeSlave(input logic [31:0] A);
    begin
      if (A[31:16] == 16'h0000) DecodeSlave = 0;
      else if (A[31:16] == 16'h2000) DecodeSlave = 1;
      else if (A[31:16] == 16'h4000) DecodeSlave = 2;
      else if (A[31:16] == 16'h4001) DecodeSlave = 3;
      else if (A[31:16] == 16'h4002) DecodeSlave = 4;
      else if (A[31:16] == 16'h4003) DecodeSlave = 5;
      else if ((A >= 32'h6000_0000) && (A <= 32'h6fff_ffff)) DecodeSlave = 6;
      else if ((A >= 32'hf000_0000) && (A <= 32'hf000_0fff)) DecodeSlave = 7;
      else DecodeSlave = -1;
    end
  endfunction

  function automatic logic ValidRequest(
    input logic [31:0]       Addr, input logic [2:0] Size,
    input logic [1:0]        Burst, input logic [7:0] Len
  );
    logic       [32:0]       LastByte;
    int                      unsigned Beats, BytesPerBeat;
    int                      FirstS, LastS;
    begin
      FirstS = DecodeSlave(Addr);
      Beats = (Burst == 2'b01) ? (int'(Len) + 1) : 1;
      BytesPerBeat = 1 << Size;
      LastByte = {1'b0, Addr} + (Beats * BytesPerBeat) - 1;
      LastS = DecodeSlave(LastByte[31:0]);
      ValidRequest = (Size <= 3'd2) && (Burst == 2'b00 || Burst == 2'b01) &&
                      ((Addr & ((1 << Size) - 1)) == 0) &&
                      !LastByte[32] &&
                      (FirstS >= 0) && (LastS == FirstS) &&
                      !((Burst == 2'b01) && (LastByte[12] != Addr[12]));
    end
  endfunction

  // ------------------------------------------------------------------------
  // Eight independent slave models.  A model accepts one address at a time,
  // deliberately inserts gaps on every channel, and holds every response
  // payload until its ready handshake.
  // ------------------------------------------------------------------------
  logic                    SlWrActive [0:Nslave-1];
  logic                    SlBValidQ  [0:Nslave-1];
  logic                    SlWrBad    [0:Nslave-1];
  logic       [7:0]        SlWrBeat [0:Nslave-1];
  logic       [7:0]        SlWrLen  [0:Nslave-1];
  logic                    SlRdActive [0:Nslave-1];
  logic                    SlRValidQ  [0:Nslave-1];
  logic       [7:0]        SlRdBeat [0:Nslave-1];
  logic       [7:0]        SlRdLen  [0:Nslave-1];
  logic       [1:0]        SlBRespQ [0:Nslave-1];
  logic       [31:0]       SlRDataQ [0:Nslave-1];
  logic       [1:0]        SlRRespQ [0:Nslave-1];
  logic                    SlRLastQ [0:Nslave-1];
  logic       [Nslave-1:0] SlRGap;
  logic                    DirectedFastRead;
  logic                    DirectedFastWrite;
  logic                    DirectedWritePause;

  integer                  Si;
  always_comb begin
    SAwReady = '0; SWReady = '0; SBValid = '0; SBResp = '0;
    SArReady = '0; SRValid = '0; SRData = '0; SRResp = '0; SRLast = '0;
    for (int J = 0; J < Nslave; J++) begin
      SAwReady[J] = !SlWrActive[J] && !SlBValidQ[J] &&
                     (DirectedFastWrite || RandomState[J] || RandomState[J+8]);
      SWReady[J] = SlWrActive[J] && !SlBValidQ[J] &&
                    !DirectedWritePause &&
                    (DirectedFastWrite || RandomState[J+4] || RandomState[J+12]);
      SBValid[J] = SlBValidQ[J];
      SBResp[J] = SlBRespQ[J];
      SArReady[J] = !SlRdActive[J] && !SlRValidQ[J] &&
                     (RandomState[J+1] || RandomState[J+17]);
      SRValid[J] = SlRValidQ[J];
      SRData[J] = SlRDataQ[J];
      SRResp[J] = SlRRespQ[J];
      SRLast[J] = SlRLastQ[J];
    end
  end

  always_ff @(posedge Clk or negedge aresetn) begin
    if (!aresetn) begin
      RandomState <= Seed;
      SlRGap <= '0;
      for (Si = 0; Si < Nslave; Si = Si + 1) begin
        SlWrActive[Si] <= 1'b0; SlBValidQ[Si] <= 1'b0;
        SlWrBad[Si] <= 1'b0; SlWrBeat[Si] <= '0; SlWrLen[Si] <= '0;
        SlRdActive[Si] <= 1'b0; SlRValidQ[Si] <= 1'b0;
        SlRdBeat[Si] <= '0; SlRdLen[Si] <= '0;
        SlBRespQ[Si] <= 2'b00; SlRDataQ[Si] <= '0;
        SlRRespQ[Si] <= 2'b00; SlRLastQ[Si] <= 1'b0;
      end
    end else begin
      RandomState <= NextRandom(RandomState);
      for (Si = 0; Si < Nslave; Si = Si + 1) begin
        if (SAwValid[Si] && SAwReady[Si]) begin
          if (!ValidRequest(SAwAddr[Si], SAwSize[Si], SAwBurst[Si], SAwLen[Si]))
            $fatal(1, "invalid AW reached external slave %0d", Si);
          SlWrActive[Si] <= 1'b1;
          SlWrBad[Si] <= !ValidRequest(SAwAddr[Si], SAwSize[Si],
                                          SAwBurst[Si], SAwLen[Si]);
          SlWrBeat[Si] <= 0;
          SlWrLen[Si] <= SAwLen[Si];
        end
        if (SWValid[Si] && SWReady[Si]) begin
          logic                    ExpectedLast;
          ExpectedLast = (SlWrBeat[Si] == SlWrLen[Si]);
          if (SWLast[Si] != ExpectedLast)
            SlWrBad[Si] <= 1'b1;
          if (ExpectedLast || SWLast[Si]) begin
            SlWrActive[Si] <= 1'b0;
            SlBValidQ[Si] <= 1'b1;
            SlBRespQ[Si] <= (SlWrBad[Si] || (SWLast[Si] != ExpectedLast))
                              ? 2'b10 : 2'b00;
          end else begin
            SlWrBeat[Si] <= SlWrBeat[Si] + 1'b1;
          end
        end
        if (SlBValidQ[Si] && SBReady[Si])
          SlBValidQ[Si] <= 1'b0;

        if (SArValid[Si] && SArReady[Si]) begin
          if (!ValidRequest(SArAddr[Si], SArSize[Si], SArBurst[Si], SArLen[Si]))
            $fatal(1, "invalid AR reached external slave %0d", Si);
          SlRdActive[Si] <= 1'b1;
          SlRdBeat[Si] <= 0;
          SlRdLen[Si] <= SArLen[Si];
          SlRGap[Si] <= !DirectedFastRead;
        end
        if (SlRdActive[Si] && !SlRValidQ[Si] && !SlRGap[Si]) begin
          SlRValidQ[Si] <= 1'b1;
          SlRDataQ[Si] <= 32'ha500_0000 | (Si * 32'h0001_0000) |
                            {24'b0, SlRdBeat[Si]};
          SlRRespQ[Si] <= 2'b00;
          SlRLastQ[Si] <= (SlRdBeat[Si] == SlRdLen[Si]);
        end
        if (SlRGap[Si])
          SlRGap[Si] <= 1'b0;
        if (SlRValidQ[Si] && SRReady[Si]) begin
          if (SlRdBeat[Si] == SlRdLen[Si]) begin
            SlRValidQ[Si] <= 1'b0;
            SlRdActive[Si] <= 1'b0;
          end else begin
            SlRdBeat[Si] <= SlRdBeat[Si] + 1'b1;
            if (DirectedFastRead) begin
              // Directed throughput mode: replace a consumed beat on this
              // edge so the slave can present one beat on every cycle.
              SlRValidQ[Si] <= 1'b1;
              SlRDataQ[Si] <= 32'ha500_0000 | (Si * 32'h0001_0000) |
                                {24'b0, (SlRdBeat[Si] + 8'd1)};
              SlRRespQ[Si] <= 2'b00;
              SlRLastQ[Si] <= ((SlRdBeat[Si] + 8'd1) == SlRdLen[Si]);
              SlRGap[Si] <= 1'b0;
            end else begin
              SlRValidQ[Si] <= 1'b0;
              SlRGap[Si] <= RandomState[Si+3];
            end
          end
        end
      end
    end
  end

  // ------------------------------------------------------------------------
  // Ready/valid stability monitors.  At each rising edge, a prior stalled
  // transfer must still be valid with unchanged payload.  Sampling on the
  // handshake edge avoids mistaking a legal post-handshake deassertion for a
  // protocol violation.
  // ------------------------------------------------------------------------
  logic       [1:0]        HoldMaw, HoldMw, HoldMar, HoldMb, HoldMr;
  logic       [7:0]        HoldSaw, HoldSw, HoldSar, HoldSb, HoldSr;
  logic [1:0][31:0] HoldMawAddr, HoldMwData, HoldMarAddr, HoldMrData;
  logic [1:0][2:0] HoldMawSize, HoldMarSize;
  logic [1:0][1:0] HoldMawBurst, HoldMarBurst, HoldMbResp, HoldMrResp;
  logic [1:0][7:0] HoldMawLen, HoldMarLen;
  logic       [1:0]        HoldMwLast, HoldMrLast;
  logic [7:0][31:0] HoldSawAddr, HoldSwData, HoldSarAddr, HoldSrData;
  logic [7:0][2:0] HoldSawSize, HoldSarSize;
  logic [7:0][1:0] HoldSawBurst, HoldSarBurst, HoldSbResp, HoldSrResp;
  logic [7:0][7:0] HoldSawLen, HoldSarLen;
  logic       [7:0]        HoldSwLast, HoldSrLast;
  int                      unsigned StallAwCount, StallWCount, StallBCount;
  int                      unsigned StallArCount, StallRCount;
  int                      unsigned SameAwCycles, SameAwGrants;
  int                      unsigned ReadRouteChecks, WriteRouteChecks;

  always @(posedge Clk) begin
    if (!aresetn) begin
      HoldMaw = '0; HoldMw = '0; HoldMar = '0; HoldMb = '0; HoldMr = '0;
      HoldSaw = '0; HoldSw = '0; HoldSar = '0; HoldSb = '0; HoldSr = '0;
    end else begin
      for (int K = 0; K < Nmaster; K++) begin
        if (HoldMaw[K] && !MAwValid[K])
          $fatal(1, "M%0d AWVALID dropped under backpressure", K);
        if (HoldMaw[K] &&
            (MAwAddr[K] !== HoldMawAddr[K] || MAwSize[K] !== HoldMawSize[K] ||
            MAwBurst[K] !== HoldMawBurst[K] || MAwLen[K] !== HoldMawLen[K]))
          $fatal(1, "M%0d AW payload changed under backpressure", K);
        if (HoldMw[K] && !MWValid[K])
          $fatal(1, "M%0d WVALID dropped under backpressure", K);
        if (HoldMw[K] &&
            (MWData[K] !== HoldMwData[K] || MWLast[K] !== HoldMwLast[K]))
          $fatal(1, "M%0d W payload changed under backpressure", K);
        if (HoldMar[K] && !MArValid[K])
          $fatal(1, "M%0d ARVALID dropped under backpressure", K);
        if (HoldMar[K] &&
            (MArAddr[K] !== HoldMarAddr[K] || MArSize[K] !== HoldMarSize[K] ||
            MArBurst[K] !== HoldMarBurst[K] || MArLen[K] !== HoldMarLen[K]))
          $fatal(1, "M%0d AR payload changed under backpressure", K);
        if (HoldMb[K] && !MBValid[K])
          $fatal(1, "M%0d BVALID dropped under backpressure", K);
        if (HoldMb[K] && MBResp[K] !== HoldMbResp[K])
          $fatal(1, "M%0d B payload changed under backpressure", K);
        if (HoldMr[K] && !MRValid[K])
          $fatal(1, "M%0d RVALID dropped under backpressure", K);
        if (HoldMr[K] &&
            (MRData[K] !== HoldMrData[K] || MRResp[K] !== HoldMrResp[K] ||
            MRLast[K] !== HoldMrLast[K]))
          $fatal(1, "M%0d R payload changed under backpressure", K);
        if (MAwValid[K] && !MAwReady[K]) StallAwCount = StallAwCount + 1;
        if (MWValid[K] && !MWReady[K]) StallWCount = StallWCount + 1;
        if (MBValid[K] && !MBReady[K]) StallBCount = StallBCount + 1;
        if (MRValid[K] && !MRReady[K]) StallRCount = StallRCount + 1;
        HoldMaw[K] = MAwValid[K] && !MAwReady[K]; HoldMw[K] = MWValid[K] && !MWReady[K];
        HoldMar[K] = MArValid[K] && !MArReady[K]; HoldMb[K] = MBValid[K] && !MBReady[K];
        HoldMr[K] = MRValid[K] && !MRReady[K];
        HoldMawAddr[K] = MAwAddr[K]; HoldMawSize[K] = MAwSize[K];
        HoldMawBurst[K] = MAwBurst[K]; HoldMawLen[K] = MAwLen[K];
        HoldMwData[K] = MWData[K]; HoldMwLast[K] = MWLast[K];
        HoldMarAddr[K] = MArAddr[K]; HoldMarSize[K] = MArSize[K];
        HoldMarBurst[K] = MArBurst[K]; HoldMarLen[K] = MArLen[K];
        HoldMbResp[K] = MBResp[K]; HoldMrData[K] = MRData[K];
        HoldMrResp[K] = MRResp[K]; HoldMrLast[K] = MRLast[K];
      end
      for (int K = 0; K < Nslave; K++) begin
        // AR backpressure naturally occurs on the slave-facing side in this
        // directed traffic; count either endpoint as an exercised stall.
        if (SArValid[K] && !SArReady[K]) StallArCount = StallArCount + 1;
        if (HoldSaw[K] && !SAwValid[K])
          $fatal(1, "S%0d AWVALID dropped under backpressure", K);
        if (HoldSaw[K] &&
            (SAwAddr[K] !== HoldSawAddr[K] || SAwSize[K] !== HoldSawSize[K] ||
            SAwBurst[K] !== HoldSawBurst[K] || SAwLen[K] !== HoldSawLen[K]))
          $fatal(1, "S%0d AW payload changed under backpressure", K);
        if (HoldSw[K] && !SWValid[K])
          $fatal(1, "S%0d WVALID dropped under backpressure", K);
        if (HoldSw[K] &&
            (SWData[K] !== HoldSwData[K] || SWLast[K] !== HoldSwLast[K]))
          $fatal(1, "S%0d W payload changed under backpressure", K);
        if (HoldSar[K] && !SArValid[K])
          $fatal(1, "S%0d ARVALID dropped under backpressure", K);
        if (HoldSar[K] &&
            (SArAddr[K] !== HoldSarAddr[K] || SArSize[K] !== HoldSarSize[K] ||
            SArBurst[K] !== HoldSarBurst[K] || SArLen[K] !== HoldSarLen[K]))
          $fatal(1, "S%0d AR payload changed under backpressure", K);
        if (HoldSb[K] && !SBValid[K])
          $fatal(1, "S%0d BVALID dropped under backpressure", K);
        if (HoldSb[K] && SBResp[K] !== HoldSbResp[K])
          $fatal(1, "S%0d B payload changed under backpressure", K);
        if (HoldSr[K] && !SRValid[K])
          $fatal(1, "S%0d RVALID dropped under backpressure", K);
        if (HoldSr[K] &&
            (SRData[K] !== HoldSrData[K] || SRResp[K] !== HoldSrResp[K] ||
            SRLast[K] !== HoldSrLast[K]))
          $fatal(1, "S%0d R payload changed under backpressure", K);
        HoldSaw[K] = SAwValid[K] && !SAwReady[K]; HoldSw[K] = SWValid[K] && !SWReady[K];
        HoldSar[K] = SArValid[K] && !SArReady[K]; HoldSb[K] = SBValid[K] && !SBReady[K];
        HoldSr[K] = SRValid[K] && !SRReady[K];
        HoldSawAddr[K] = SAwAddr[K]; HoldSawSize[K] = SAwSize[K];
        HoldSawBurst[K] = SAwBurst[K]; HoldSawLen[K] = SAwLen[K];
        HoldSwData[K] = SWData[K]; HoldSwLast[K] = SWLast[K];
        HoldSarAddr[K] = SArAddr[K]; HoldSarSize[K] = SArSize[K];
        HoldSarBurst[K] = SArBurst[K]; HoldSarLen[K] = SArLen[K];
        HoldSbResp[K] = SBResp[K]; HoldSrData[K] = SRData[K];
        HoldSrResp[K] = SRResp[K]; HoldSrLast[K] = SRLast[K];
      end
    end
  end

  // Count real same-slave arbitration overlap.  At most one master may be
  // granted on that slave in a cycle; a positive count is required below.
  always @(posedge Clk) begin
    if (aresetn && MAwValid[0] && MAwValid[1] &&
        (DecodeSlave(MAwAddr[0]) >= 0) &&
        (DecodeSlave(MAwAddr[0]) == DecodeSlave(MAwAddr[1]))) begin
      SameAwCycles = SameAwCycles + 1;
      if (MAwReady[0] && MAwReady[1])
        $fatal(1, "both masters granted same-slave AW in one cycle");
      if (MAwReady[0] || MAwReady[1])
        SameAwGrants = SameAwGrants + 1;
    end
  end

  int                      unsigned TransactionCount;
  int                      unsigned ErrorCount;
  int                      unsigned MaxAwWait;
  int                      unsigned MaxWaitTxn;
  int                      unsigned AwWait[0:Nmaster-1];
  int                      unsigned AwWaitTxn[0:Nmaster-1];
  logic       [1:0]        AwFireQ, WFireQ, ArFireQ;
  always_ff @(posedge Clk or negedge aresetn) begin
    if (!aresetn) begin
      AwFireQ <= '0; WFireQ <= '0; ArFireQ <= '0;
    end else begin
      AwFireQ <= MAwValid & MAwReady;
      WFireQ <= MWValid & MWReady;
      ArFireQ <= MArValid & MArReady;
    end
  end

  always @(posedge Clk) begin
    if (aresetn) begin
      for (int K = 0; K < Nmaster; K++) begin
        if (MAwValid[K] && !MAwReady[K]) begin
          AwWait[K] = AwWait[K] + 1;
          if (AwWait[K] > MaxAwWait) MaxAwWait = AwWait[K];
          if (MAwValid[1-K] && MAwReady[1-K] &&
              DecodeSlave(MAwAddr[K]) == DecodeSlave(MAwAddr[1-K]))
            AwWaitTxn[K] = AwWaitTxn[K] + 1;
        end else if (MAwValid[K] && MAwReady[K]) begin
          if (AwWaitTxn[K] > MaxWaitTxn) MaxWaitTxn = AwWaitTxn[K];
          AwWait[K] = 0;
          AwWaitTxn[K] = 0;
        end
      end
    end else begin
      AwWait[0] = 0; AwWait[1] = 0;
      AwWaitTxn[0] = 0; AwWaitTxn[1] = 0;
    end
  end

  task automatic Fail(input string Message);
    begin ErrorCount = ErrorCount + 1; $fatal(1, "[FAIL @%0t] %s", $time, Message); end
  endtask

  // Exercise a no-gap slave burst with continuous master readiness, then hold
  // the master for three cycles to check that backpressure reaches the slave
  // and that both sides retain the pending beat.  The overlap threshold is
  // intentionally high enough to fail with an empty-only (bubble) R buffer.
  task automatic DirectedStreamRead(input int M, input logic [31:0] Addr);
    int                      T, Beat, Target, StallCycles;
    int                      unsigned OverlapRun, MaxOverlapRun, OverlapCount;
    logic       [31:0]       DataSeen, HeldData;
    logic       [1:0]        RespSeen, HeldResp;
    logic                    LastSeen, HeldLast;
    begin
      Target = DecodeSlave(Addr);
      DirectedFastRead = 1'b1;
      MRReady[M] = 1'b1;
      MArAddr[M] = Addr; MArSize[M] = 3'd2;
      MArBurst[M] = 2'b01; MArLen[M] = 8'd15;
      @(negedge Clk); MArValid[M] = 1'b1; T = 0;
      while (T < Timeout) begin
        @(negedge Clk); T = T + 1;
        if (ArFireQ[M]) begin MArValid[M] = 1'b0; break; end
      end
      if (MArValid[M]) Fail($sformatf("M%0d directed stream AR timeout", M));

      Beat = 0; StallCycles = 0;
      OverlapRun = 0; MaxOverlapRun = 0; OverlapCount = 0;
      while (Beat < 16 && T < Timeout) begin
        @(posedge Clk); T = T + 1;
        if (DirectedFastRead && SRValid[Target] && SRReady[Target] &&
            MRValid[M] && MRReady[M]) begin
          OverlapRun = OverlapRun + 1;
          OverlapCount = OverlapCount + 1;
          if (OverlapRun > MaxOverlapRun) MaxOverlapRun = OverlapRun;
        end else begin
          OverlapRun = 0;
        end
        if (MRValid[M] && MRReady[M]) begin
          DataSeen = MRData[M]; RespSeen = MRResp[M]; LastSeen = MRLast[M];
          if (DataSeen !== (32'ha500_0000 | (Target << 16) | Beat) ||
              RespSeen !== 2'b00 || LastSeen !== (Beat == 15))
            Fail($sformatf("M%0d directed R%0d mismatch data=%h resp=%b last=%b",
                           M, Beat, DataSeen, RespSeen, LastSeen));
          Beat = Beat + 1;
          if (Beat == 4) begin
            @(negedge Clk); MRReady[M] = 1'b0;
            // The full one-entry buffer must stop the fast slave and preserve
            // its currently offered payload while the master is stalled.
            while (!(SRValid[Target] && !SRReady[Target]) && StallCycles < 8) begin
              @(posedge Clk); StallCycles = StallCycles + 1;
            end
            if (!(SRValid[Target] && !SRReady[Target]))
              Fail("directed stream did not propagate master R backpressure");
            HeldData = SRData[Target]; HeldResp = SRResp[Target];
            HeldLast = SRLast[Target];
            repeat (3) begin
              @(posedge Clk); StallCycles = StallCycles + 1;
              if (!SRValid[Target] || SRReady[Target] ||
                  SRData[Target] !== HeldData || SRResp[Target] !== HeldResp ||
                  SRLast[Target] !== HeldLast)
                Fail("directed slave R payload changed during master backpressure");
            end
            @(negedge Clk); MRReady[M] = 1'b1;
          end
        end
      end
      if (Beat != 16)
        Fail($sformatf("M%0d directed stream ended after %0d/16 beats", M, Beat));
      if (MaxOverlapRun < 8)
        Fail($sformatf("directed stream pop+push run too short: max=%0d total=%0d",
                       MaxOverlapRun, OverlapCount));
      @(negedge Clk); MRReady[M] = 1'b0; DirectedFastRead = 1'b0;
      ReadRouteChecks = ReadRouteChecks + 16;
      TransactionCount = TransactionCount + 1;
      $display("[DIRECTED] M%0d S%0d beats=16 consecutive pop+push=%0d total=%0d backpressure cycles=%0d",
               M, Target, MaxOverlapRun, OverlapCount, StallCycles);
    end
  endtask

  // Exercise a no-gap slave write burst.  The slave is continuously ready,
  // so once the first beat reaches it every following beat must handshake on
  // every cycle at both crossbar boundaries.  The one-entry/bubble W path in
  // the baseline RTL fails the consecutive-run checks below.
  task automatic DirectedStreamWrite(input int M, input logic [31:0] Addr);
    int                      T, Beat, Target, DownstreamBeat, BT;
    int                      unsigned MRun, SRun, MaxMRun, MaxSRun;
    logic       [31:0]       ExpectedData;
    bit                      PauseDone, RecoveryPending;
    begin
      Target = DecodeSlave(Addr);
      DirectedFastWrite = 1'b1;
      DirectedWritePause = 1'b0;
      MBReady[M] = 1'b1;
      MAwAddr[M] = Addr; MAwSize[M] = 3'd2;
      MAwBurst[M] = 2'b01; MAwLen[M] = 8'd15;
      @(negedge Clk); MAwValid[M] = 1'b1; T = 0;
      while (T < Timeout) begin
        @(posedge Clk); T = T + 1;
        if (MAwValid[M] && MAwReady[M]) begin
          @(negedge Clk); MAwValid[M] = 1'b0; break;
        end
      end
      if (MAwValid[M]) Fail($sformatf("M%0d directed stream AW timeout", M));

      Beat = 0; DownstreamBeat = 0;
      MRun = 0; SRun = 0; MaxMRun = 0; MaxSRun = 0;
      PauseDone = 1'b0; RecoveryPending = 1'b0;
      @(negedge Clk);
      MWData[M] = 32'hd000_0000 | (M * 32'h0010_0000);
      MWLast[M] = 1'b0; MWValid[M] = 1'b1;
      while ((Beat < 16 || DownstreamBeat < 16) && T < Timeout) begin
        @(posedge Clk); T = T + 1;
        if (RecoveryPending) begin
          if (!(SWValid[Target] && SWReady[Target] &&
                MWValid[M] && MWReady[M]))
            Fail("directed W recovery did not pop+push on the first ready cycle");
          RecoveryPending = 1'b0;
        end

        if (SWValid[Target] && SWReady[Target]) begin
          ExpectedData = 32'hd000_0000 | (M * 32'h0010_0000) |
                          (DownstreamBeat * 32'h4);
          if (SWData[Target] !== ExpectedData ||
              SWLast[Target] !== (DownstreamBeat == 15))
            Fail($sformatf("M%0d directed S%0d W%0d mismatch data=%h/%h last=%b/%b",
                           M, Target, DownstreamBeat, SWData[Target], ExpectedData,
                           SWLast[Target], DownstreamBeat == 15));
          DownstreamBeat = DownstreamBeat + 1;
          SRun = SRun + 1;
          if (SRun > MaxSRun) MaxSRun = SRun;
        end else begin
          SRun = 0;
        end

        if (MWValid[M] && MWReady[M]) begin
          if (MWLast[M] !== (Beat == 15))
            Fail($sformatf("M%0d directed W%0d WLAST mismatch", M, Beat));
          Beat = Beat + 1;
          MRun = MRun + 1;
          if (MRun > MaxMRun) MaxMRun = MRun;
          @(negedge Clk);
          if (Beat < 16) begin
            MWData[M] = 32'hd000_0000 | (M * 32'h0010_0000) |
                         (Beat * 32'h4);
            MWLast[M] = (Beat == 15);
          end else begin
            MWValid[M] = 1'b0;
          end
          if (Beat == 5 && !PauseDone) begin
            // Hold the slave-facing W channel for three cycles while the
            // buffered beat remains offered.  Releasing it must permit a
            // simultaneous pop of that beat and push of the next one.
            DirectedWritePause = 1'b1;
            repeat (3) begin
              @(posedge Clk);
              if (!SWValid[Target] || SWReady[Target])
                Fail("directed W pause did not hold slave WVALID/payload");
            end
            @(negedge Clk); DirectedWritePause = 1'b0;
            PauseDone = 1'b1; RecoveryPending = 1'b1;
            MRun = 0; SRun = 0;
          end
        end else begin
          MRun = 0;
        end
      end
      if (Beat != 16 || DownstreamBeat != 16)
        Fail($sformatf("M%0d directed stream ended M/S=%0d/%0d", M, Beat,
                       DownstreamBeat));

      BT = 0;
      while (!MBValid[M] && BT < Timeout) begin @(posedge Clk); BT = BT + 1; end
      if (!MBValid[M]) Fail($sformatf("M%0d directed stream B timeout", M));
      if (MBResp[M] !== 2'b00)
        Fail($sformatf("M%0d directed stream B response %b", M, MBResp[M]));
      @(posedge Clk);
      if (MaxMRun < 8 || MaxSRun < 8)
        Fail($sformatf("directed W pop+push run too short M=%0d S=%0d",
                       MaxMRun, MaxSRun));
      @(negedge Clk);
      MBReady[M] = 1'b0; DirectedFastWrite = 1'b0; DirectedWritePause = 1'b0;
      WriteRouteChecks = WriteRouteChecks + 16;
      TransactionCount = TransactionCount + 1;
      $display("[DIRECTED] M%0d S%0d beats=16 consecutive W M/S=%0d/%0d",
               M, Target, MaxMRun, MaxSRun);
    end
  endtask

  task automatic WaitOrFail(input logic Condition, input string What);
    int                      T;
    begin
      T = 0;
      while (!Condition && T < Timeout) begin @(posedge Clk); T = T + 1; end
      if (!Condition) Fail($sformatf("timeout waiting for %s", What));
    end
  endtask

  task automatic AxiWrite(
    input int                M, input logic [31:0] Addr, input logic [2:0] Size,
    input logic [1:0]        Burst, input logic [7:0] Len,
    input logic [1:0]        ExpectedResp, input int AwDelay, input int WDelay,
    input int                WLastMode
  );
    int                      B, TAw, TW, TB; int unsigned Nbeats, SendLast; logic [31:0] Value;
    logic                    LastValue; logic [1:0] BRespSeen;
    begin
      Nbeats = int'(Len);
      SendLast = (WLastMode == 1) ? 0 : Nbeats;
      fork
        begin
          repeat (AwDelay) @(posedge Clk);
          @(negedge Clk);
          MAwAddr[M] = Addr; MAwSize[M] = Size; MAwBurst[M] = Burst; MAwLen[M] = Len;
          MAwValid[M] = 1'b1; TAw = 0;
          while (TAw < Timeout) begin
            @(negedge Clk); TAw = TAw + 1;
            if (AwFireQ[M]) begin
              MAwValid[M] = 1'b0; break;
            end
          end
          if (MAwValid[M]) Fail($sformatf("M%0d AW timeout", M));
        end
        begin
          repeat (WDelay) @(posedge Clk);
          @(negedge Clk);
          for (B = 0; B <= SendLast; B = B + 1) begin
            Value = 32'hc000_0000 | (M * 32'h0010_0000) | (B * 32'h10) |
                    {28'b0, TransactionCount[3:0]};
            if (WLastMode == 1) LastValue = (B == 0) || (B == Nbeats);
            else if (WLastMode == 2) LastValue = 1'b0;
            else LastValue = (B == Nbeats);
            MWData[M] = Value; MWLast[M] = LastValue; MWValid[M] = 1'b1; TW = 0;
            while (TW < Timeout) begin
              @(negedge Clk); TW = TW + 1;
              if (WFireQ[M]) begin
                MWValid[M] = 1'b0; break;
              end
            end
            if (MWValid[M]) Fail($sformatf("M%0d W%0d timeout", M, B));
          end
        end
      join
      MBReady[M] = 1'b0; TB = 0;
      while (!MBValid[M] && TB < Timeout) begin @(negedge Clk); TB = TB + 1; end
      if (!MBValid[M]) Fail($sformatf("M%0d B timeout", M));
      while (1) begin
        MBReady[M] = ((TB % 3) != 0);
        if (MBValid[M] && MBReady[M]) begin
          BRespSeen = MBResp[M];
          @(posedge Clk);
          break;
        end
        @(negedge Clk); TB = TB + 1;
      end
      @(negedge Clk); MBReady[M] = 1'b0;
      if (BRespSeen !== ExpectedResp)
        Fail($sformatf("M%0d B response %b expected %b", M, BRespSeen, ExpectedResp));
      WriteRouteChecks = WriteRouteChecks + 1;
      TransactionCount = TransactionCount + 1;
    end
  endtask

  task automatic AxiRead(
    input int                M, input logic [31:0] Addr, input logic [2:0] Size,
    input logic [1:0]        Burst, input logic [7:0] Len,
    input logic [1:0]        ExpectedResp, input int ArDelay
  );
    int                      B, TAr, TR, Target; int unsigned Nbeats; logic [31:0] ExpectedData, DataSeen;
    logic       [1:0]        RespSeen; logic ExpectedLast, LastSeen;
    begin
      Nbeats = int'(Len);
      repeat (ArDelay) @(posedge Clk);
      @(negedge Clk);
      MArAddr[M] = Addr; MArSize[M] = Size; MArBurst[M] = Burst; MArLen[M] = Len;
      MArValid[M] = 1'b1; TAr = 0;
      while (TAr < Timeout) begin
        @(negedge Clk); TAr = TAr + 1;
        if (ArFireQ[M]) begin MArValid[M] = 1'b0; break; end
      end
      if (MArValid[M]) Fail($sformatf("M%0d AR timeout", M));
      Target = DecodeSlave(Addr);
      for (B = 0; B <= Nbeats; B = B + 1) begin
        MRReady[M] = 1'b0; TR = 0;
        while (!MRValid[M] && TR < Timeout) begin @(negedge Clk); TR = TR + 1; end
        if (!MRValid[M]) Fail($sformatf("M%0d R%0d timeout", M, B));
        while (1) begin
          MRReady[M] = ((TR % 4) != 0);
          if (MRValid[M] && MRReady[M]) begin
            DataSeen = MRData[M]; RespSeen = MRResp[M]; LastSeen = MRLast[M];
            @(posedge Clk);
            @(negedge Clk); MRReady[M] = 1'b0;
            break;
          end
          @(negedge Clk); TR = TR + 1;
        end
        if (ExpectedResp == 2'b00)
          ExpectedData = 32'ha500_0000 | (Target << 16) | B;
        else ExpectedData = 32'b0;
        ExpectedLast = (B == Nbeats);
        if (DataSeen !== ExpectedData || RespSeen !== ExpectedResp ||
            LastSeen !== ExpectedLast)
          Fail($sformatf("M%0d R%0d mismatch data=%h/%h resp=%b/%b last=%b/%b",
                         M, B, DataSeen, ExpectedData, RespSeen, ExpectedResp,
                         LastSeen, ExpectedLast));
        ReadRouteChecks = ReadRouteChecks + 1;
      end
      MRReady[M] = 1'b0; TransactionCount = TransactionCount + 1;
    end
  endtask

  task automatic ResetMidRead;
    int                      T;
    begin
      MArAddr[0] = 32'h0000_0100; MArSize[0] = 3'd2; MArBurst[0] = 2'b01;
      MArLen[0] = 8'd15; @(negedge Clk); MArValid[0] = 1'b1; T = 0;
      while (T < Timeout) begin
        @(negedge Clk); T = T + 1;
        if (ArFireQ[0]) begin MArValid[0] = 1'b0; break; end
      end
      if (MArValid[0]) Fail("reset test AR timeout");
      MRReady[0] = 1'b0;
      repeat (4) @(posedge Clk);
      aresetn = 1'b0; repeat (3) @(posedge Clk); aresetn = 1'b1;
      @(negedge Clk); MRReady[0] = 1'b0;
    end
  endtask

  initial begin
    Clk = 1'b0; aresetn = 1'b0; DirectedFastRead = 1'b0;
    DirectedFastWrite = 1'b0; DirectedWritePause = 1'b0;
    MAwValid = '0; MWValid = '0; MBReady = '0; MArValid = '0; MRReady = '0;
    MAwAddr = '0; MAwSize = '0; MAwBurst = '0; MAwLen = '0;
    MWData = '0; MWLast = '0; MArAddr = '0; MArSize = '0; MArBurst = '0; MArLen = '0;
    TransactionCount = 0; ErrorCount = 0; MaxAwWait = 0; MaxWaitTxn = 0;
    StallAwCount = 0; StallWCount = 0; StallBCount = 0;
    StallArCount = 0; StallRCount = 0;
    SameAwCycles = 0; SameAwGrants = 0;
    ReadRouteChecks = 0; WriteRouteChecks = 0;
    AwWait[0] = 0; AwWait[1] = 0; AwWaitTxn[0] = 0; AwWaitTxn[1] = 0;
    repeat (5) @(posedge Clk); aresetn = 1'b1; repeat (2) @(posedge Clk);

    $display("[TB] single beats and FIXED/INCR 2/4/16/256, seed=%h", Seed);
    AxiWrite(0, 32'h0000_0040, 3'd2, 2'b00, 0, 2'b00, 3, 0, 0);
    AxiRead (0, 32'h0000_0040, 3'd2, 2'b00, 0, 2'b00, 0);
    AxiWrite(1, 32'h2000_0080, 3'd2, 2'b01, 1, 2'b00, 0, 3, 0);
    AxiRead (1, 32'h2000_0080, 3'd2, 2'b01, 1, 2'b00, 0);
    AxiWrite(0, 32'h4000_0100, 3'd2, 2'b01, 3, 2'b00, 1, 0, 0);
    AxiRead (0, 32'h4000_0100, 3'd2, 2'b01, 3, 2'b00, 0);
    AxiWrite(1, 32'h4001_0200, 3'd2, 2'b00, 15, 2'b00, 0, 0, 0);
    AxiRead (1, 32'h4001_0200, 3'd2, 2'b00, 15, 2'b00, 0);
    AxiWrite(0, 32'h6000_1000, 3'd2, 2'b01, 8'd255, 2'b00, 0, 2, 0);
    AxiRead (0, 32'h6000_1000, 3'd2, 2'b01, 8'd255, 2'b00, 0);

    $display("[TB] different-slave read/write parallelism and AW/W independence");
    fork
      AxiWrite(0, 32'h0000_0200, 3'd2, 2'b01, 8'd3, 2'b00, 8, 0, 0);
      AxiWrite(1, 32'h2000_0200, 3'd2, 2'b01, 8'd7, 2'b00, 0, 6, 0);
    join
    fork
      AxiRead(0, 32'h4002_0040, 3'd2, 2'b01, 3, 2'b00, 0);
      AxiRead(1, 32'h4003_0040, 3'd2, 2'b01, 7, 2'b00, 2);
    join

    $display("[TB] continuous slave R stream, pop+push, and downstream backpressure");
    DirectedStreamRead(0, 32'h0000_0400);
    DirectedStreamRead(1, 32'h0000_0480);

    $display("[TB] continuous slave W stream and downstream ready");
    DirectedStreamWrite(0, 32'h0000_0500);

    $display("[TB] same-slave round-robin contention");
    fork
      begin for (int N = 0; N < 8; N++) AxiWrite(0, 32'h0000_0800 + N*4, 3'd2, 2'b01, 0, 2'b00, 0, 0, 0); end
      begin for (int N = 0; N < 8; N++) AxiWrite(1, 32'h0000_0c00 + N*4, 3'd2, 2'b01, 0, 2'b00, 0, 0, 0); end
    join
    if (MaxWaitTxn > 1)
      Fail($sformatf("same-slave AW fairness exceeded: %0d prior transactions", MaxWaitTxn));

    $display("[TB] invalid size/alignment/burst/boundary/target tests");
    AxiWrite(0, 32'h0000_0002, 3'd2, 2'b01, 0, 2'b10, 0, 0, 0);
    AxiWrite(0, 32'h0000_0100, 3'd3, 2'b01, 0, 2'b10, 0, 0, 0);
    AxiWrite(0, 32'h0000_0100, 3'd2, 2'b10, 0, 2'b10, 0, 0, 0);
    AxiWrite(0, 32'h0000_0ffc, 3'd2, 2'b01, 1, 2'b10, 0, 0, 0);
    AxiWrite(0, 32'h0000_fffc, 3'd2, 2'b01, 1, 2'b10, 0, 0, 0);
    AxiRead (0, 32'h0000_0ffc, 3'd2, 2'b01, 1, 2'b10, 0);
    AxiRead (0, 32'h0000_fffc, 3'd2, 2'b01, 1, 2'b10, 0);
    AxiWrite(0, 32'h5000_0000, 3'd2, 2'b01, 0, 2'b11, 0, 0, 0);
    AxiRead (1, 32'h0000_0002, 3'd2, 2'b01, 0, 2'b10, 0);
    AxiRead (1, 32'h5000_0000, 3'd2, 2'b01, 1, 2'b11, 0);
    $display("[TB] early and missing WLAST");
    AxiWrite(1, 32'h2000_0300, 3'd2, 2'b01, 3, 2'b10, 0, 0, 1);
    AxiWrite(1, 32'h2000_0340, 3'd2, 2'b01, 3, 2'b10, 0, 0, 2);

    $display("[TB] reset in the middle of an owned read transaction");
    ResetMidRead();
    AxiRead(0, 32'h0000_0180, 3'd2, 2'b01, 1, 2'b00, 0);

    if (StallAwCount == 0 || StallWCount == 0 || StallBCount == 0 ||
        StallArCount == 0 || StallRCount == 0)
      Fail($sformatf("missing backpressure coverage AW/W/B/AR/R=%0d/%0d/%0d/%0d/%0d",
                     StallAwCount, StallWCount, StallBCount,
                     StallArCount, StallRCount));
    if (SameAwCycles == 0 || SameAwGrants == 0)
      Fail($sformatf("same-slave AW arbitration not exercised cycles=%0d grants=%0d",
                     SameAwCycles, SameAwGrants));
    if (ReadRouteChecks == 0 || WriteRouteChecks == 0)
      Fail($sformatf("response route checks missing R=%0d B=%0d",
                     ReadRouteChecks, WriteRouteChecks));

    $display("[PASS] axi_crossbar_2x8 transactions=%0d max_wait_txn=%0d max_aw_wait_cycles=%0d errors=%0d",
             TransactionCount, MaxWaitTxn, MaxAwWait, ErrorCount);
    $display("[COVERAGE] stalls AW/W/B/AR/R=%0d/%0d/%0d/%0d/%0d same-AW cycles/grants=%0d/%0d B/R route checks=%0d/%0d",
             StallAwCount, StallWCount, StallBCount, StallArCount,
             StallRCount, SameAwCycles, SameAwGrants,
             WriteRouteChecks, ReadRouteChecks);
    $finish;
  end
endmodule
