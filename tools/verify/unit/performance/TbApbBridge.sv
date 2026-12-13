// Self-checking verification environment for axi_apb_bridge.
// The APB model deliberately exercises setup/access separation, wait states,
// stable payloads, PSLVERR, and AXI response backpressure.
/* verilator lint_off TIMESCALEMOD */
/* verilator lint_off BLKSEQ */
/* verilator lint_off SYNCASYNCNET */
`default_nettype none

module TbApbBridge #(parameter bit FastAddressCheck = 1'b0);
  localparam int Timeout = 50000;
  localparam int Seed = 32'h5eed_0301;
  localparam logic [1:0] Okay = 2'b00;
  localparam logic [1:0] Slverr = 2'b10;
  localparam logic [1:0] Decerr = 2'b11;

  logic                Clk;
  logic                aresetn = 1'b0;
  logic                ApbResetLocalN = 1'b0;
  always #5 Clk = ~Clk;

  logic                SAwValid, SAwReady;
  logic         [31:0] SAwAddr;
  logic         [2:0]  SAwSize;
  logic         [1:0]  SAwBurst;
  logic         [7:0]  SAwLen;
  logic                SWValid, SWReady;
  logic         [31:0] SWData;
  logic                SWLast;
  logic                SBValid, SBReady;
  logic         [1:0]  SBResp;
  logic                SArValid, SArReady;
  logic         [31:0] SArAddr;
  logic         [2:0]  SArSize;
  logic         [1:0]  SArBurst;
  logic         [7:0]  SArLen;
  logic                SRValid, SRReady;
  logic         [31:0] SRData;
  logic         [1:0]  SRResp;
  logic                SRLast;

  logic         [31:0] PaddrLocal, PwdataLocal, PrdataLocal;
  logic         [3:0]  PstrbLocal;
  logic                PwriteLocal, PselLocal, PenableLocal, PreadyLocal, PslverrLocal;

  AxiApbBridge #(.FastAddressCheck(FastAddressCheck)) Dut (
    .ACLK(Clk), .ARESETn(aresetn),
    .SAwValid(SAwValid), .SAwReady(SAwReady), .SAwAddr(SAwAddr),
    .SAwSize(SAwSize), .SAwBurst(SAwBurst), .SAwLen(SAwLen),
    .SWValid(SWValid), .SWReady(SWReady), .SWData(SWData),
    .SWLast(SWLast), .SBValid(SBValid), .SBReady(SBReady),
    .SBResp(SBResp), .SArValid(SArValid), .SArReady(SArReady),
    .SArAddr(SArAddr), .SArSize(SArSize), .SArBurst(SArBurst),
    .SArLen(SArLen), .SRValid(SRValid), .SRReady(SRReady),
    .SRData(SRData), .SRResp(SRResp), .SRLast(SRLast),
    .Paddr(PaddrLocal), .Pwrite(PwriteLocal),
    .Pwdata(PwdataLocal), .Pstrb(PstrbLocal), .Psel(PselLocal), .Penable(PenableLocal),
    .Pready(PreadyLocal), .Prdata(PrdataLocal), .Pslverr(PslverrLocal)
  );

  logic         [31:0] ApbAddrQ, ApbWDataQ;
  logic         [3:0]  ApbStrbQ;
  logic                ApbWriteQ, ApbActiveQ;
  integer              WaitCount;
  integer              ApbTransfers;
  integer              ApbErrors;
  integer              AxiTxns, AxiBeats;
  integer              MaxAxiWait, MaxApbWait;
  logic                ApbStableSeen;

  function automatic [31:0] ModelRead(input [31:0] A);
    ModelRead = 32'ha500_0000 ^ A;
  endfunction

  function automatic integer WaitFor(input [9:0] A);
    begin
      // Address-selected deterministic waits make failures reproducible.
      WaitFor = ({28'd0,A[5:2]} ^ {28'd0,A[9:6]} ^
                  {30'd0,A[1:0]} ^ {28'd0,Seed[3:0]}) % 5;
    end
  endfunction

  always_comb begin
    PreadyLocal = PselLocal && PenableLocal && (WaitCount == 0);
    PrdataLocal = ModelRead(PaddrLocal);
    PslverrLocal = (PaddrLocal[11:0] == 12'he00);
  end

  always_ff @(posedge Clk or negedge ApbResetLocalN) begin
    if (!ApbResetLocalN) begin
      WaitCount <= 0;
      ApbAddrQ <= 0;
      ApbWDataQ <= 0;
      ApbStrbQ <= 0;
      ApbWriteQ <= 0;
      ApbActiveQ <= 0;
      // Statistics intentionally survive the mid-run reset test.
    end else begin
      if (PselLocal && !PenableLocal) begin
        if (ApbActiveQ) $fatal(1, "APB setup overlapped previous transfer");
        ApbActiveQ <= 1'b1;
        ApbAddrQ <= PaddrLocal;
        ApbWDataQ <= PwdataLocal;
        ApbStrbQ <= PstrbLocal;
        ApbWriteQ <= PwriteLocal;
        WaitCount <= WaitFor(PaddrLocal[9:0]);
        if (WaitFor(PaddrLocal[9:0]) > MaxApbWait)
          MaxApbWait <= WaitFor(PaddrLocal[9:0]);
      end
      if (PselLocal && PenableLocal) begin
        if (PaddrLocal !== ApbAddrQ || PwdataLocal !== ApbWDataQ ||
            PstrbLocal !== ApbStrbQ || PwriteLocal !== ApbWriteQ)
          $fatal(1, "APB payload changed while waiting");
        ApbStableSeen <= 1'b1;
        if (!PreadyLocal) begin
          if (WaitCount > 0) WaitCount <= WaitCount - 1;
        end else begin
          ApbTransfers <= ApbTransfers + 1;
          if (PslverrLocal) ApbErrors <= ApbErrors + 1;
          ApbActiveQ <= 1'b0;
          WaitCount <= 0;
        end
      end
    end
  end

  // A compact protocol checker for response stability and APB phase order.
  logic         [31:0] RDataHold;
  logic         [1:0]  RRespHold;
  logic                RLastHold, RholdValid;
  logic         [1:0]  BRespHold;
  logic                BholdValid;
  always_ff @(posedge Clk) begin
    if (!aresetn) begin
      RholdValid <= 0; BholdValid <= 0;
    end else begin
      if (SRValid && !SRReady) begin
        if (RholdValid && ({SRData,SRResp,SRLast} !==
                            {RDataHold,RRespHold,RLastHold}))
          $fatal(1, "R payload changed during backpressure");
        RDataHold <= SRData; RRespHold <= SRResp; RLastHold <= SRLast;
        RholdValid <= 1;
      end else RholdValid <= 0;
      if (SBValid && !SBReady) begin
        if (BholdValid && SBResp !== BRespHold)
          $fatal(1, "B payload changed during backpressure");
        BRespHold <= SBResp; BholdValid <= 1;
      end else BholdValid <= 0;
    end
  end

  task automatic ResetDut;
    begin
      // Force an actual X/1 -> 0 transition so asynchronous reset also
      // initializes simulators that start undriven logic at zero.
      aresetn = 1; ApbResetLocalN = 1; #1;
      aresetn = 0; ApbResetLocalN = 0;
      SAwValid = 0; SWValid = 0; SBReady = 0;
      SArValid = 0; SRReady = 0;
      SAwAddr = 0; SAwSize = 0; SAwBurst = 0; SAwLen = 0;
      SWData = 0; SWLast = 0; SArAddr = 0; SArSize = 0;
      SArBurst = 0; SArLen = 0;
      repeat (4) @(posedge Clk);
      aresetn = 1; ApbResetLocalN = 1;
      repeat (2) @(posedge Clk);
      @(negedge Clk);
    end
  endtask

  task automatic SendAw(input [31:0] A, input [2:0] Z,
                          input [1:0] Bt, input [7:0] Ln);
    integer              T;
    begin
      SAwAddr = A; SAwSize = Z; SAwBurst = Bt; SAwLen = Ln[7:0];
      @(negedge Clk); SAwValid = 1; T = 0;
      #1;
      while (!SAwReady) begin @(posedge Clk); T++; if (T > Timeout) begin
        $fatal(1,"AW timeout"); end end
      @(posedge Clk); @(negedge Clk); SAwValid = 0;
      if (T > MaxAxiWait) MaxAxiWait = T;
    end
  endtask

  task automatic SendW(input [31:0] D, input bit Last, input bit HoldFirst);
    integer              T;
    begin
      SWData = D; SWLast = Last; @(negedge Clk); SWValid = 1; T = 0;
      // The first beat is held only to make W independent from AW's
      // payload; the caller has already completed the AW handshake here.
      if (HoldFirst) #1;
      #1;
      while (!SWReady) begin @(posedge Clk); T++; if (T > Timeout) $fatal(1,"W timeout"); end
      @(posedge Clk); @(negedge Clk); SWValid = 0;
    end
  endtask

  task automatic WriteBurst(input [31:0] A, input [2:0] Z, input [1:0] Bt,
                             input integer        Beats, input bit EarlyLast,
                             input bit            MissingLast, input [1:0] ExpectedLocal);
    integer              I, T; reg [7:0] Len8; reg [31:0] Aa;
    begin
      AxiTxns = AxiTxns + 1; Len8 = Beats[7:0]; Len8 = Len8 - 1'b1;
      SendAw(A,Z,Bt,Len8); Aa = A;
      for (I=0;I<Beats && !(EarlyLast && (I>0));I=I+1) begin
        SendW(32'h1100_0000 + I, EarlyLast ? (I==0) :
               (MissingLast ? 1'b0 : (I==Beats-1)), (I==0));
        AxiBeats = AxiBeats + 1;
        if (Bt == 2'b01) Aa = Aa + (1 << Z);
      end
      SBReady = 0; repeat (2) @(posedge Clk); SBReady = 1; T=0;
      while (!SBValid) begin @(posedge Clk); T++; if(T>Timeout)$fatal(1,"B timeout"); end
      if (SBResp !== ExpectedLocal) $fatal(1,"write response addr=%h %b expected %b",A,SBResp,ExpectedLocal);
      @(posedge Clk); SBReady = 0;
    end
  endtask

  task automatic WriteBeforeAw;
    integer              T;
    begin
      AxiTxns = AxiTxns + 1;
      SWData = 32'hface_1234; SWLast = 1'b1;
      @(negedge Clk); SWValid = 1'b1;
      repeat (3) begin
        @(posedge Clk); #1;
        if (SWReady) $fatal(1, "WREADY asserted before AW capture");
      end
      SAwAddr=32'h4000_0120; SAwSize=3'd2; SAwBurst=2'b00; SAwLen=0;
      @(negedge Clk); SAwValid=1'b1; #1;
      T=0; while (!SAwReady) begin @(posedge Clk); T=T+1; if(T>Timeout)$fatal(1,"AW timeout"); end
      @(posedge Clk); @(negedge Clk); SAwValid=1'b0;
      #1; T=0; while (!SWReady) begin @(posedge Clk); T=T+1; if(T>Timeout)$fatal(1,"W timeout"); end
      @(posedge Clk); @(negedge Clk); SWValid=1'b0;
      SBReady=1'b0; repeat(2) @(posedge Clk); @(negedge Clk); SBReady=1'b1;
      T=0; while(!SBValid) begin @(posedge Clk); T=T+1; if(T>Timeout)$fatal(1,"B timeout"); end
      if(SBResp!==Okay) $fatal(1,"W-before-AW response %b",SBResp);
      @(posedge Clk); @(negedge Clk); SBReady=1'b0;
    end
  endtask

  task automatic ReadBurst(input [31:0] A, input [2:0] Z, input [1:0] Bt,
                            input integer        Beats, input [1:0] ExpectedLocal);
    integer              I,T; reg [7:0] Len8; reg [31:0] Aa; reg [31:0] Exp;
    begin
      AxiTxns = AxiTxns + 1; Aa=A; SArAddr=A; SArSize=Z; SArBurst=Bt;
      Len8 = Beats[7:0]; Len8 = Len8 - 1'b1;
      SArLen=Len8; @(negedge Clk); SArValid=1; T=0; #1;
      while(!SArReady) begin @(posedge Clk); T++; if(T>Timeout)$fatal(1,"AR timeout"); end
      @(posedge Clk); @(negedge Clk); SArValid=0; if(T>MaxAxiWait)MaxAxiWait=T;
      SRReady=0;
      for(I=0;I<Beats;I=I+1) begin
        repeat ((I&1)+1) @(posedge Clk); SRReady=1; T=0;
        while(!SRValid) begin @(posedge Clk); T++; if(T>Timeout)$fatal(1,"R timeout"); end
        Exp = ModelRead(Aa);
        if (SRResp !== ExpectedLocal) $fatal(1,"read response %b expected %b",SRResp,ExpectedLocal);
        if (ExpectedLocal == Okay && SRData !== (Exp >> (8*(Aa[1:0]))))
          $fatal(1,"read data %h expected %h at %h",SRData,(Exp>>(8*Aa[1:0])),Aa);
        if (SRLast !== (I==Beats-1)) $fatal(1,"RLAST mismatch beat %0d",I);
        AxiBeats=AxiBeats+1; @(posedge Clk); SRReady=0;
        if(Bt==2'b01) Aa=Aa+(1<<Z);
      end
    end
  endtask

  initial begin
    Clk=0; AxiTxns=0; AxiBeats=0; MaxAxiWait=0; MaxApbWait=0;
    ApbTransfers=0; ApbErrors=0; ApbStableSeen=0;
    ResetDut();
    // Single byte/halfword/word and FIXED/INCR bursts.
    WriteBeforeAw();
    WriteBurst(32'h4000_0010,0,2'b00,1,0,0,Okay);
    WriteBurst(32'h4000_0020,1,2'b01,2,0,0,Okay);
    WriteBurst(32'h4000_0040,2,2'b01,4,0,0,Okay);
    WriteBurst(32'h4000_0080,2,2'b01,16,0,0,Okay);
    WriteBurst(32'h4000_0100,2,2'b01,256,0,0,Okay);
    // Simultaneous independent read/write requests exercise transaction-level
    // round-robin selection and ensure neither response channel is starved.
    fork
      WriteBurst(32'h4000_0180,2,2'b01,4,0,0,Okay);
      ReadBurst(32'h4000_01a0,2,2'b01,4,Okay);
    join
    ReadBurst(32'h4000_0011,0,2'b00,1,Okay);
    ReadBurst(32'h4000_0022,1,2'b01,2,Okay);
    ReadBurst(32'h4000_0040,2,2'b01,4,Okay);
    // Invalid address/size/alignment/burst and 4 KiB boundary must not APB access.
    WriteBurst(32'h5000_0000,2,2'b01,1,0,0,Decerr);
    ReadBurst(32'h5000_0000,2,2'b01,1,Decerr);
    WriteBurst(32'h4000_0001,1,2'b00,1,0,0,Slverr);
    WriteBurst(32'h4000_0100,3,2'b00,1,0,0,Slverr);
    ReadBurst(32'h4000_0ffc,2,2'b01,2,Slverr);
    // APB error slot and WLAST protocol errors.
    WriteBurst(32'h4000_0e00,2,2'b00,1,0,0,Slverr);
    // The first APB beat errors, while the final beat is OKAY.  The bridge
    // must accumulate the error instead of replacing it on the final beat.
    WriteBurst(32'h4000_0e00,2,2'b01,2,0,0,Slverr);
    WriteBurst(32'h4000_0300,2,2'b01,4,1,0,Slverr);
    WriteBurst(32'h4000_0340,2,2'b01,4,0,1,Slverr);
    // Response backpressure and a mid-run reset recovery.
    ReadBurst(32'h4000_0060,2,2'b01,4,Okay);
    aresetn=0; ApbResetLocalN=0; repeat(3) @(posedge Clk); aresetn=1; ApbResetLocalN=1;
    ReadBurst(32'h4000_0070,2,2'b01,2,Okay);
    $display("PASS time=%0t axi_apb_bridge txns=%0d beats=%0d apb=%0d errors=%0d max_axi_wait=%0d max_apb_wait=%0d stable=%0d seed=%h",
             $time,AxiTxns,AxiBeats,ApbTransfers,ApbErrors,MaxAxiWait,MaxApbWait,ApbStableSeen,Seed);
    if (!ApbStableSeen) $fatal(1,"APB wait-state stability was not exercised");
    $finish;
  end
endmodule
`default_nettype wire
