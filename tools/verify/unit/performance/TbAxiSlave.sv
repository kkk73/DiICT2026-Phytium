/* verilator lint_off TIMESCALEMOD */
/* verilator lint_off BLKSEQ */
/* verilator lint_off SYNCASYNCNET */

module TbAxiSlave;
  localparam int Timeout = 5000;

  logic        Clk;
  logic        aresetn;
  logic        AwValidLocal, AwReadyLocal;
  logic [31:0] AwAddrLocal;
  logic [2:0]  AwSizeLocal;
  logic [1:0]  AwBurstLocal;
  logic [7:0]  AwLenLocal;
  logic        WValidLocal, WReadyLocal;
  logic [31:0] WDataLocal2;
  logic        WLastLocal;
  logic        BValidLocal, BReadyLocal;
  logic [1:0]  BRespLocal;
  logic        ArValidLocal, ArReadyLocal;
  logic [31:0] ArAddrLocal;
  logic [2:0]  ArSizeLocal;
  logic [1:0]  ArBurstLocal;
  logic [7:0]  ArLenLocal;
  logic        RValidLocal, RReadyLocal;
  logic [31:0] RDataLocal2;
  logic [1:0]  RRespLocal;
  logic        RLastLocal;

  AxiErrorSlave Dut (
    .ACLK(Clk), .ARESETn(aresetn),
    .SAwValid(AwValidLocal), .SAwReady(AwReadyLocal), .SAwAddr(AwAddrLocal),
    .SAwSize(AwSizeLocal), .SAwBurst(AwBurstLocal), .SAwLen(AwLenLocal),
    .SWValid(WValidLocal), .SWReady(WReadyLocal), .SWData(WDataLocal2), .SWLast(WLastLocal),
    .SBValid(BValidLocal), .SBReady(BReadyLocal), .SBResp(BRespLocal),
    .SArValid(ArValidLocal), .SArReady(ArReadyLocal), .SArAddr(ArAddrLocal),
    .SArSize(ArSizeLocal), .SArBurst(ArBurstLocal), .SArLen(ArLenLocal),
    .SRValid(RValidLocal), .SRReady(RReadyLocal), .SRData(RDataLocal2),
    .SRResp(RRespLocal), .SRLast(RLastLocal)
  );

  always #5 Clk = ~Clk;

  task automatic Fail(input string Message);
    $display("FAIL: %s", Message);
    $fatal(1);
  endtask

  task automatic WaitWriteResponse(input int unsigned ExpectedBeats);
    int          unsigned Cycles;
    begin
      Cycles = 0;
      while (!BValidLocal) begin
        @(posedge Clk);
        Cycles++;
        if (Cycles > Timeout) Fail("write response timeout");
      end
      if (BRespLocal !== 2'b11) Fail("write response was not DECERR");
      // Hold BREADY low long enough to test response stability.
      repeat (3) begin
        @(negedge Clk);
        if (!BValidLocal || BRespLocal !== 2'b11) Fail("B payload changed under backpressure");
      end
      @(negedge Clk);
      BReadyLocal = 1'b1;
      @(posedge Clk);
      if (!BValidLocal) Fail("BVALID dropped before B handshake");
      @(negedge Clk);
      BReadyLocal = 1'b0;
      if (ExpectedBeats == 0) Fail("internal test parameter error");
    end
  endtask

  task automatic WriteTransaction(input logic [7:0] Len, input int BadMode);
    int          unsigned Beat;
    int          unsigned BeatsSent;
    logic        ThisLast;
    begin
      AwAddrLocal = 32'h6000_0100;
      AwSizeLocal = 3'd2;
      AwBurstLocal = 2'b01;
      AwLenLocal = Len;
      AwValidLocal = 1'b1;
      while (!AwReadyLocal) @(posedge Clk);
      @(posedge Clk);
      @(negedge Clk);
      AwValidLocal = 1'b0;

      Beat = 0;
      BeatsSent = 0;
      WValidLocal = 1'b1;
      while (1) begin
        ThisLast = (Beat == int'(Len));
        if (BadMode == 1 && Beat == 0 && Len != 0)
          ThisLast = 1'b1; // early WLAST
        else if (BadMode == 2)
          ThisLast = 1'b0; // absent WLAST, recover at advertised count
        WLastLocal = ThisLast;
        WDataLocal2 = 32'hd00d_0000 | Beat;
        while (!WReadyLocal) begin
          @(posedge Clk);
          if (Beat > 260) Fail("write beat wait runaway");
        end
        @(posedge Clk);
        BeatsSent++;
        if (ThisLast || Beat == int'(Len)) break;
        Beat++;
        @(negedge Clk);
      end
      @(negedge Clk);
      WValidLocal = 1'b0;
      WLastLocal = 1'b0;
      WaitWriteResponse(BeatsSent);
    end
  endtask

  task automatic WriteBeforeAw(input logic [7:0] Len);
    int          unsigned Beat;
    begin
      // W is presented first and must remain unaccepted until AW is captured.
      WDataLocal2 = 32'hfeed_0000;
      WLastLocal = 1'b0;
      WValidLocal = 1'b1;
      repeat (3) begin
        @(posedge Clk);
        if (WReadyLocal) Fail("WREADY asserted before AW capture");
      end
      // End the pre-AW presentation at a clock boundary, then issue the
      // address.  This still proves that WVALID/data were tolerated before
      // AW, without relying on a same-edge AW/W acceptance convention.
      @(negedge Clk);
      WValidLocal = 1'b0;
      AwAddrLocal = 32'h6000_0200;
      AwSizeLocal = 3'd2;
      AwBurstLocal = 2'b01;
      AwLenLocal = Len;
      AwValidLocal = 1'b1;
      while (!AwReadyLocal) @(posedge Clk);
      @(posedge Clk);
      @(negedge Clk);
      AwValidLocal = 1'b0;
      Beat = 0;
      WValidLocal = 1'b1;
      while (1) begin
        WDataLocal2 = 32'hfeed_0000 | Beat;
        WLastLocal = (Beat == int'(Len));
        while (!WReadyLocal) @(posedge Clk);
        @(posedge Clk);
        if (Beat == int'(Len)) break;
        Beat++;
        @(negedge Clk);
      end
      @(negedge Clk);
      WValidLocal = 1'b0;
      WLastLocal = 1'b0;
      WaitWriteResponse(int'(Len) + 1);
    end
  endtask

  task automatic ReadTransaction(input logic [7:0] Len);
    int          unsigned Beat;
    int          unsigned Cycles;
    begin
      ArAddrLocal = 32'hf000_0000;
      ArSizeLocal = 3'd2;
      ArBurstLocal = 2'b01;
      ArLenLocal = Len;
      ArValidLocal = 1'b1;
      while (!ArReadyLocal) @(posedge Clk);
      @(posedge Clk);
      @(negedge Clk);
      ArValidLocal = 1'b0;
      RReadyLocal = 1'b0;
      Beat = 0;
      Cycles = 0;
      while (Beat <= Len) begin
        @(negedge Clk);
        if (RValidLocal) begin
          if (RDataLocal2 !== 32'd0 || RRespLocal !== 2'b11)
            Fail("R payload was not zero/DECERR");
          if (RLastLocal !== (Beat == int'(Len))) Fail("RLAST beat count mismatch");
          // First response is held, then use a changing ready pattern.
          if (Beat == 0) RReadyLocal = 1'b0;
          else RReadyLocal = 1'b1;
        end
        if (Beat == 0 && RValidLocal) begin
          repeat (2) begin
            @(negedge Clk);
            if (!RValidLocal || RDataLocal2 !== 32'd0 || RRespLocal !== 2'b11 ||
                (RLastLocal !== (Beat == int'(Len))))
              Fail("R payload changed while stalled");
          end
          RReadyLocal = 1'b1;
        end
        @(posedge Clk);
        if (RValidLocal && RReadyLocal) Beat++;
        Cycles++;
        if (Cycles > Timeout) Fail("read response timeout");
      end
      @(negedge Clk);
      RReadyLocal = 1'b0;
      if (RValidLocal) Fail("RVALID remained asserted after final handshake");
    end
  endtask

  task automatic ResetDut;
    begin
      aresetn = 1'b0;
      repeat (3) @(posedge Clk);
      aresetn = 1'b1;
      @(posedge Clk);
      if (AwReadyLocal !== 1'b1 || ArReadyLocal !== 1'b1 || BValidLocal || RValidLocal)
        Fail("reset did not clear slave contexts");
    end
  endtask

  initial begin
    Clk = 1'b0;
    aresetn = 1'b0;
    AwValidLocal = 1'b0; AwAddrLocal = '0; AwSizeLocal = 3'd2; AwBurstLocal = 2'b01; AwLenLocal = '0;
    WValidLocal = 1'b0; WDataLocal2 = '0; WLastLocal = 1'b0; BReadyLocal = 1'b0;
    ArValidLocal = 1'b0; ArAddrLocal = '0; ArSizeLocal = 3'd2; ArBurstLocal = 2'b01; ArLenLocal = '0;
    RReadyLocal = 1'b0;

    ResetDut();
    WriteTransaction(8'd0, 0);   // 1 beat
    WriteTransaction(8'd1, 0);   // 2 beats
    WriteTransaction(8'd15, 0);  // 16 beats
    WriteTransaction(8'hff, 0);  // 256 beats
    WriteBeforeAw(8'd1);
    WriteTransaction(8'd3, 1);   // early WLAST
    WriteTransaction(8'd3, 2);   // missing WLAST

    ReadTransaction(8'd0);
    ReadTransaction(8'd1);
    ReadTransaction(8'd15);
    ReadTransaction(8'hff);

    // Read and write directions are independent and may be active together.
    fork
      WriteTransaction(8'd15, 0);
      ReadTransaction(8'd15);
    join

    // Reset in the middle of a stalled read and prove the next transaction
    // starts from a clean context.
    ArAddrLocal = 32'hf000_0100; ArSizeLocal = 3'd2; ArBurstLocal = 2'b01; ArLenLocal = 8'd15;
    ArValidLocal = 1'b1;
    while (!ArReadyLocal) @(posedge Clk);
    @(posedge Clk);
    @(negedge Clk); ArValidLocal = 1'b0; RReadyLocal = 1'b0;
    repeat (2) @(posedge Clk);
    aresetn = 1'b0;
    #1;
    if (RValidLocal || BValidLocal || !AwReadyLocal || !ArReadyLocal) Fail("async reset did not clear outputs");
    @(posedge Clk);
    aresetn = 1'b1;
    @(posedge Clk);
    if (RValidLocal || BValidLocal) Fail("stale response survived reset");
    ReadTransaction(8'd0);

    $display("PASS: axi_error_slave 1/2/16/256 beats, ordering, backpressure, concurrency, WLAST errors and reset recovery");
    $finish;
  end
endmodule
