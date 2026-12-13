// Self-checking AXI-subset verification for axi_sram.
/* verilator lint_off TIMESCALEMOD */
/* verilator lint_off BLKSEQ */
/* verilator lint_off SYNCASYNCNET */
`default_nettype none

module TbAxiSram;
  localparam logic [31:0] Base = 32'h2000_0000;
  localparam int MemBytes = 16384;
  localparam int Timeout = 3000;
  localparam logic [1:0] Okay = 2'b00;
  localparam logic [1:0] Slverr = 2'b10;
  localparam logic [1:0] Decerr = 2'b11;

  logic                Clk;
  logic                aresetn = 1'b0;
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

  AxiSram #(.MemBytes(MemBytes), .BaseAddr(Base)) Dut (
    .ACLK(Clk), .ARESETn(aresetn),
    .SAwValid(SAwValid), .SAwReady(SAwReady), .SAwAddr(SAwAddr),
    .SAwSize(SAwSize), .SAwBurst(SAwBurst), .SAwLen(SAwLen),
    .SWValid(SWValid), .SWReady(SWReady), .SWData(SWData),
    .SWLast(SWLast), .SBValid(SBValid), .SBReady(SBReady),
    .SBResp(SBResp), .SArValid(SArValid), .SArReady(SArReady),
    .SArAddr(SArAddr), .SArSize(SArSize), .SArBurst(SArBurst),
    .SArLen(SArLen), .SRValid(SRValid), .SRReady(SRReady),
    .SRData(SRData), .SRResp(SRResp), .SRLast(SRLast)
  );

  logic         [7:0]  Model [0:MemBytes-1];
  integer              Checks;
  integer              Errors;
  integer              I;
  logic         [31:0] RandState;

  function automatic [31:0] NextRand(input [31:0] X);
    NextRand = {X[30:0], X[31] ^ X[21] ^ X[1] ^ X[0]};
  endfunction

  function automatic [31:0] ModelWord(input logic [31:0] Addr,
                                        input logic   [2:0]  Size);
    integer              O;
    begin
      O = Addr - Base;
      case (Size)
        3'd0: ModelWord = {24'd0, Model[O]};
        3'd1: ModelWord = {16'd0, Model[O+1], Model[O]};
        default: ModelWord = {Model[O+3], Model[O+2], Model[O+1], Model[O]};
      endcase
    end
  endfunction

  task automatic Fail(input string Msg);
    begin
      Errors = Errors + 1;
      $display("FAIL @%0t: %s", $time, Msg);
    end
  endtask

  task automatic Check(input logic Condition, input string Msg);
    begin
      Checks = Checks + 1;
      if (!Condition) Fail(Msg);
    end
  endtask

  // Response backpressure is independent in each direction.  This runs on a
  // half cycle so it cannot create a combinational valid/ready loop.
  always @(negedge Clk) begin
    RandState = NextRand(RandState);
    SBReady = RandState[0] | RandState[3];
    SRReady = RandState[1] | RandState[5];
  end

  task automatic WriteTxn(
      input logic   [31:0] Addr,
      input logic   [2:0]  Size,
      input logic   [1:0]  Burst,
      input logic   [7:0]  Len,
      input logic   [31:0] SeedLocal,
      input logic   [1:0]  ExpectedResp,
      input integer        LastMode
  );
    integer              Beats, K, WaitCount, O;
    logic         [31:0] Data;
    logic         [31:0] BeatAddr;
    logic                LastValue;
    begin
      Beats = {24'd0, Len} + 1;
      @(negedge Clk);
      SAwAddr = Addr; SAwSize = Size; SAwBurst = Burst; SAwLen = Len;
      SAwValid = 1'b1;
      WaitCount = 0;
      while (WaitCount < Timeout) begin
        @(posedge Clk); WaitCount = WaitCount + 1;
        if (SAwValid && SAwReady) break;
      end
      Check(WaitCount < Timeout, "AW handshake timeout");
      @(negedge Clk); SAwValid = 1'b0;

      for (K = 0; K < Beats; K = K + 1) begin
        Data = SeedLocal ^ (32'h0101_0101 * (K + 1));
        // mode 1 deliberately asserts WLAST one beat early; mode 2 omits it
        // on the expected final beat to exercise the recovery path.
        if (LastMode == 1)
          LastValue = (K == Beats - 2);
        else if (LastMode == 2)
          LastValue = 1'b0;
        else
          LastValue = (K == Beats - 1);
        @(negedge Clk);
        SWData = Data; SWLast = LastValue; SWValid = 1'b1;
        WaitCount = 0;
        while (WaitCount < Timeout) begin
          @(posedge Clk); WaitCount = WaitCount + 1;
          if (SWValid && SWReady) break;
        end
        Check(WaitCount < Timeout, "W handshake timeout");
        if (LastMode == 0 && ExpectedResp == Okay) begin
          if (Burst == 2'b01) BeatAddr = Addr + (K << Size);
          else BeatAddr = Addr;
          O = BeatAddr - Base;
            case (Size)
            3'd0: begin
              // No WSTRB exists in the project AXI subset.  The address
              // selects the active WDATA lane (the M0 adapter is a direct
              // HWDATA-to-WDATA path), while reads are right aligned.
              Model[O] = Data[(BeatAddr[1:0] * 8) +: 8];
            end
            3'd1: begin
              if (BeatAddr[1]) begin
                Model[O] = Data[23:16];
                Model[O+1] = Data[31:24];
              end else begin
                Model[O] = Data[7:0];
                Model[O+1] = Data[15:8];
              end
            end
            3'd2: begin
              Model[O] = Data[7:0]; Model[O+1] = Data[15:8];
              Model[O+2] = Data[23:16]; Model[O+3] = Data[31:24];
            end
            default: ;
          endcase
        end
        @(negedge Clk); SWValid = 1'b0;
        if (LastMode == 1 && K == Beats - 2) break;
        if (LastMode == 2 && K == Beats - 1) break;
      end

      WaitCount = 0;
      while (WaitCount < Timeout) begin
        @(posedge Clk); WaitCount = WaitCount + 1;
        if (SBValid) break;
      end
      Check(WaitCount < Timeout, "B response timeout");
      Check(SBResp == ExpectedResp, "unexpected B response");
      if (!(SBValid && SBReady)) begin
        while (WaitCount < Timeout) begin
          @(posedge Clk); WaitCount = WaitCount + 1;
          if (SBValid && SBReady) break;
        end
      end
      Check(WaitCount < Timeout, "B handshake timeout");
    end
  endtask

  task automatic ReadTxn(
      input logic   [31:0] Addr,
      input logic   [2:0]  Size,
      input logic   [1:0]  Burst,
      input logic   [7:0]  Len,
      input logic   [1:0]  ExpectedResp
  );
    integer              Beats, K, WaitCount, O;
    logic         [31:0] ExpectedData;
    begin
      Beats = {24'd0, Len} + 1;
      @(negedge Clk);
      SArAddr = Addr; SArSize = Size; SArBurst = Burst; SArLen = Len;
      SArValid = 1'b1;
      WaitCount = 0;
      while (WaitCount < Timeout) begin
        @(posedge Clk); WaitCount = WaitCount + 1;
        if (SArValid && SArReady) break;
      end
      Check(WaitCount < Timeout, "AR handshake timeout");
      @(negedge Clk); SArValid = 1'b0;
      for (K = 0; K < Beats; K = K + 1) begin
        WaitCount = 0;
        while (WaitCount < Timeout) begin
          @(posedge Clk); WaitCount = WaitCount + 1;
          if (SRValid && SRReady) break;
        end
        Check(WaitCount < Timeout, "R handshake timeout");
        if (ExpectedResp == Okay) begin
          O = (Burst == 2'b01) ? (Addr - Base) + (K << Size) : (Addr - Base);
          ExpectedData = ModelWord(Base + O, Size);
        end else ExpectedData = 32'd0;
        Check(SRData == ExpectedData, "unexpected R data");
        Check(SRResp == ExpectedResp, "unexpected R response");
        Check(SRLast == (K == Beats - 1), "unexpected RLAST");
        // Advance to the next cycle after a handshake; otherwise a still
        // asserted VALID/READY pair would be counted twice in one timestep.
        @(negedge Clk);
      end
    end
  endtask

  initial begin
    Clk = 1'b0;
    RandState = 32'h5eed_0501;
    SAwValid = 0; SWValid = 0; SBReady = 0;
    SArValid = 0; SRReady = 0;
    SAwAddr = 0; SAwSize = 0; SAwBurst = 0; SAwLen = 0;
    SWData = 0; SWLast = 0; SArAddr = 0; SArSize = 0;
    SArBurst = 0; SArLen = 0;
    Checks = 0; Errors = 0;
    for (I = 0; I < MemBytes; I = I + 1) Model[I] = 0;

    #2 aresetn = 1'b1;
    repeat (3) @(posedge Clk);

    // 32-bit INCR burst and a FIXED burst.
    WriteTxn(Base + 32'h0100, 3'd2, 2'b01, 8'd3, 32'h1000_0000, Okay, 0);
    ReadTxn (Base + 32'h0100, 3'd2, 2'b01, 8'd3, Okay);
    WriteTxn(Base + 32'h0120, 3'd2, 2'b00, 8'd2, 32'h2000_0000, Okay, 0);
    ReadTxn (Base + 32'h0120, 3'd2, 2'b00, 8'd2, Okay);

    // Sub-word writes use the WDATA lane selected by the byte address.  Start
    // with a sentinel word and update each destination byte lane independently;
    // the final word read proves lane selection and preservation of other lanes.
    WriteTxn(Base + 32'h0200, 3'd2, 2'b00, 8'd0, 32'ha5a5_5a5a, Okay, 0);
    WriteTxn(Base + 32'h0200, 3'd0, 2'b00, 8'd0, 32'h1100_00c1, Okay, 0);
    WriteTxn(Base + 32'h0201, 3'd0, 2'b00, 8'd0, 32'h2200_d200, Okay, 0);
    WriteTxn(Base + 32'h0202, 3'd0, 2'b00, 8'd0, 32'h33e3_0000, Okay, 0);
    WriteTxn(Base + 32'h0203, 3'd0, 2'b00, 8'd0, 32'hf400_0000, Okay, 0);
    ReadTxn (Base + 32'h0200, 3'd2, 2'b00, 8'd0, Okay);

    // A halfword at +0 uses WDATA[15:0]; at +2 it uses WDATA[31:16].
    // The untouched halfword remains the sentinel after each write.
    WriteTxn(Base + 32'h0220, 3'd2, 2'b00, 8'd0, 32'hbbaa_5566, Okay, 0);
    WriteTxn(Base + 32'h0220, 3'd1, 2'b00, 8'd0, 32'h7788_1234, Okay, 0);
    WriteTxn(Base + 32'h0222, 3'd1, 2'b00, 8'd0, 32'habcd_ef01, Okay, 0);
    ReadTxn (Base + 32'h0220, 3'd2, 2'b00, 8'd0, Okay);

    // Illegal address, shape, boundary and WRAP requests.  All are drained
    // and must leave the model unchanged.
    WriteTxn(Base + 32'h3ffc, 3'd2, 2'b01, 8'd1, 32'h5000_0000, Slverr, 0);
    WriteTxn(Base + 32'h4000, 3'd2, 2'b00, 8'd0, 32'h5050_0000, Decerr, 0);
    WriteTxn(32'h1000_0000, 3'd2, 2'b01, 8'd0, 32'h5100_0000, Decerr, 0);
    WriteTxn(Base + 32'h0101, 3'd2, 2'b00, 8'd0, 32'h5200_0000, Slverr, 0);
    WriteTxn(Base + 32'h0300, 3'd2, 2'b10, 8'd0, 32'h5300_0000, Slverr, 0);
    WriteTxn(Base + 32'h0400, 3'd2, 2'b01, 8'd3, 32'h5400_0000, Slverr, 1);
    ReadTxn (Base + 32'h3ffc, 3'd2, 2'b01, 8'd1, Slverr);
    ReadTxn (Base + 32'h4000, 3'd2, 2'b00, 8'd0, Decerr);
    ReadTxn (32'h1000_0000, 3'd2, 2'b01, 8'd0, Decerr);
    ReadTxn (Base + 32'h0101, 3'd2, 2'b00, 8'd0, Slverr);
    ReadTxn (Base + 32'h0300, 3'd2, 2'b10, 8'd0, Slverr);

    // Missing WLAST is recognized at the expected final beat and recovers.
    WriteTxn(Base + 32'h0500, 3'd2, 2'b01, 8'd1, 32'h5500_0000, Slverr, 2);
    // Read and write channels operate independently.
    fork
      WriteTxn(Base + 32'h0600, 3'd2, 2'b01, 8'd7, 32'h6000_0000, Okay, 0);
      ReadTxn (Base + 32'h0100, 3'd2, 2'b01, 8'd3, Okay);
    join

    // Reset while a write data beat is held, then prove the slave accepts a
    // fresh transaction.  The interrupted transaction must not deadlock.
    @(negedge Clk);
    SAwAddr = Base + 32'h0700; SAwSize = 3'd2; SAwBurst = 2'b00; SAwLen = 0;
    SAwValid = 1;
    @(posedge Clk); @(negedge Clk); SAwValid = 0;
    SWData = 32'hdead_beef; SWLast = 1; SWValid = 1;
    #2 aresetn = 0;
    #3 aresetn = 1;
    @(negedge Clk); SWValid = 0;
    WriteTxn(Base + 32'h0700, 3'd2, 2'b00, 0, 32'h7700_0000, Okay, 0);
    ReadTxn (Base + 32'h0700, 3'd2, 2'b00, 0, Okay);

    if (Errors != 0) $fatal(1, "axi_sram: %0d errors after %0d checks", Errors, Checks);
    $display("PASS: axi_sram %0d checks", Checks);
    $finish;
  end
endmodule

`default_nettype wire
