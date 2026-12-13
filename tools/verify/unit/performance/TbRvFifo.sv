/* verilator lint_off TIMESCALEMOD */
/* verilator lint_off BLKSEQ */
/* verilator lint_off SYNCASYNCNET */
`default_nettype none

module TbRvFifo;
  localparam int unsigned DataWidth = 16;
  localparam int unsigned Depth = 8;
  localparam int unsigned RandomCycles = 1500;
  localparam logic [31:0] RandomSeed = 32'h6d2b_79f5;
  localparam logic [$clog2(Depth+1)-1:0] DepthLevel =
      $clog2(Depth+1)'(Depth);

  logic                       Clk;
  logic                       ResetN;
  logic                       SValid;
  logic                       SReady;
  logic [DataWidth-1:0]       SData;
  logic                       MValid;
  logic                       MReady;
  logic [DataWidth-1:0]       MData;
  logic [$clog2(Depth+1)-1:0] Level;

  ReadyValidFifo #(
    .DataWidth(DataWidth),
    .Depth(Depth)
  ) Dut (
    .Clk(Clk),
    .ResetN(ResetN),
    .SValid(SValid),
    .SReady(SReady),
    .SData(SData),
    .MValid(MValid),
    .MReady(MReady),
    .MData(MData),
    .Level(Level)
  );

  // The driver holds an offered source beat until its ready/valid handshake.
  // The monitor below is the sole owner of this reference queue and checks
  // every accepted output against the oldest accepted input.
  logic [DataWidth-1:0]       ExpectedLocal [0:Depth-1];
  int                         unsigned SbHead;
  int                         unsigned SbTail;
  int                         unsigned SbCount;

  int                         unsigned InputBeats;
  int                         unsigned OutputBeats;
  int                         unsigned ResetDiscardedBeats;
  int                         unsigned SourceStallCycles;
  int                         unsigned SinkStallCycles;
  int                         unsigned SimultaneousCycles;
  int                         unsigned FullSimultaneousCycles;
  int                         unsigned EmptyCycles;
  int                         unsigned FullCycles;
  int                         unsigned MaxLevel;
  int                         unsigned MonitoredCycles;
  bit                         SourceStalledQ;
  logic [DataWidth-1:0]       SrcStallData;
  bit                         SinkStalledQ;
  logic [DataWidth-1:0]       DstStallData;

  logic [31:0]                RngState;
  logic                       RandomSrcFire;
  int                         unsigned GeneratedWord;

  always #5 Clk = ~Clk;

  function automatic logic [31:0] PrngNext(input logic [31:0] Value);
    logic [31:0]                X;
    begin
      X = Value;
      X = X ^ (X << 13);
      X = X ^ (X >> 17);
      X = X ^ (X << 5);
      PrngNext = X;
    end
  endfunction

  task automatic Fail(input string Message);
    begin
      $display("FAIL @%0t: %s", $time, Message);
      $fatal(1, "tb_rv_fifo failed");
    end
  endtask

  // Independent cycle monitor and scoreboard.
  always @(posedge Clk) begin
    if (!ResetN) begin
      ResetDiscardedBeats = ResetDiscardedBeats + SbCount;
      SbHead = 0;
      SbTail = 0;
      SbCount = 0;
      SourceStalledQ = 1'b0;
      SinkStalledQ = 1'b0;
    end else begin
      MonitoredCycles = MonitoredCycles + 1;

      if (Level !== SbCount[$clog2(Depth+1)-1:0])
        Fail($sformatf("level mismatch: DUT=%0d scoreboard=%0d", Level, SbCount));

      // AXI-stream style ready/valid stability: once stalled, valid and its
      // payload must remain unchanged until the transfer can complete.
      if (SourceStalledQ && (!SValid || SData !== SrcStallData))
        Fail("source changed valid/data before a ready/valid handshake");
      if (SinkStalledQ && (!MValid || MData !== DstStallData))
        Fail("FIFO changed valid/data before a ready/valid handshake");

      if (SbCount == 0)
        EmptyCycles = EmptyCycles + 1;
      if (SbCount == Depth)
        FullCycles = FullCycles + 1;
      if (SbCount > MaxLevel)
        MaxLevel = SbCount;

      if (SValid && !SReady)
        SourceStallCycles = SourceStallCycles + 1;
      if (MValid && !MReady)
        SinkStallCycles = SinkStallCycles + 1;

      // Process removal first so a full FIFO can accept a replacement word
      // in the same cycle without overflowing the reference queue.
      if (MValid && MReady) begin
        if (SbCount == 0)
          Fail("DUT produced a beat while the scoreboard was empty");
        if (MData !== ExpectedLocal[SbHead])
          Fail($sformatf("data/order mismatch: got 0x%0h expected 0x%0h",
                         MData, ExpectedLocal[SbHead]));
        SbHead = (SbHead + 1) % Depth;
        SbCount = SbCount - 1;
        OutputBeats = OutputBeats + 1;
      end

      if (SValid && SReady) begin
        if (SbCount >= Depth)
          Fail("scoreboard overflow on accepted input");
        ExpectedLocal[SbTail] = SData;
        SbTail = (SbTail + 1) % Depth;
        SbCount = SbCount + 1;
        InputBeats = InputBeats + 1;
      end

      if (SValid && SReady && MValid && MReady) begin
        SimultaneousCycles = SimultaneousCycles + 1;
        if (Level == DepthLevel)
          FullSimultaneousCycles = FullSimultaneousCycles + 1;
      end

      SourceStalledQ = SValid && !SReady;
      SrcStallData = SData;
      SinkStalledQ = MValid && !MReady;
      DstStallData = MData;
    end
  end

  // One offered transaction. Signals are changed only on falling edges,
  // leaving a full half-cycle for combinational ready/valid to settle.
  task automatic SendWord(input logic [DataWidth-1:0] Value);
    begin
      @(negedge Clk);
      SValid = 1'b1;
      SData = Value;
      do begin
        @(posedge Clk);
      end while (!SReady);
      @(negedge Clk);
      SValid = 1'b0;
      SData = '0;
    end
  endtask

  task automatic ResetFifo;
    begin
      @(negedge Clk);
      ResetN = 1'b0;
      SValid = 1'b0;
      SData = '0;
      MReady = 1'b0;
      repeat (2) @(negedge Clk);
      #1;
      if (Level !== '0 || MValid !== 1'b0)
        Fail("reset did not clear FIFO occupancy/output valid");
      ResetN = 1'b1;
      @(negedge Clk);
    end
  endtask

  task automatic RandomTraffic;
    int                         unsigned Cycle;
    begin
      RandomSrcFire = 1'b0;
      for (Cycle = 0; Cycle < RandomCycles; Cycle = Cycle + 1) begin
        @(negedge Clk);
        if (RandomSrcFire)
          SValid = 1'b0;
        if (!SValid) begin
          RngState = PrngNext(RngState);
          if (RngState[2:0] != 3'b000) begin
            SValid = 1'b1;
            SData = DataWidth'(GeneratedWord ^ RngState[15:0]);
            GeneratedWord = GeneratedWord + 1;
          end
        end
        RngState = PrngNext(RngState);
        MReady = (RngState[4:3] != 2'b00);

        @(posedge Clk);
        RandomSrcFire = SValid && SReady;
      end

      // Complete a possibly stalled source beat, then stop the source and
      // drain the scoreboard completely.
      @(negedge Clk);
      MReady = 1'b1;
      if (SValid && !RandomSrcFire) begin
        @(posedge Clk);
        @(negedge Clk);
      end
      SValid = 1'b0;
      SData = '0;
      while (SbCount != 0) @(negedge Clk);
      MReady = 1'b0;
      @(negedge Clk);
    end
  endtask

  initial begin
    Clk = 1'b0;
    ResetN = 1'b0;
    SValid = 1'b0;
    SData = '0;
    MReady = 1'b0;
    SbHead = 0;
    SbTail = 0;
    SbCount = 0;
    InputBeats = 0;
    OutputBeats = 0;
    ResetDiscardedBeats = 0;
    SourceStallCycles = 0;
    SinkStallCycles = 0;
    SimultaneousCycles = 0;
    FullSimultaneousCycles = 0;
    EmptyCycles = 0;
    FullCycles = 0;
    MaxLevel = 0;
    MonitoredCycles = 0;
    SourceStalledQ = 1'b0;
    SrcStallData = '0;
    SinkStalledQ = 1'b0;
    DstStallData = '0;
    RngState = RandomSeed;
    RandomSrcFire = 1'b0;
    GeneratedWord = 1;

    repeat (3) @(negedge Clk);
    ResetN = 1'b1;
    @(negedge Clk);

    // Empty behavior and fill-to-full boundary.
    if (MValid !== 1'b0 || SReady !== 1'b1 || Level !== '0)
      Fail("empty FIFO outputs are incorrect");
    for (int unsigned I = 0; I < Depth; I = I + 1)
      SendWord(DataWidth'(16'h1000 + I));
    #1;
    if (Level !== DepthLevel || MValid !== 1'b1 || SReady !== 1'b0)
      Fail("full FIFO boundary behavior is incorrect");

    // A full FIFO must accept a replacement word when its head is removed.
    @(negedge Clk);
    SValid = 1'b1;
    SData = 16'hbeef;
    MReady = 1'b1;
    #1;
    if (SReady !== 1'b1 || !MValid)
      Fail("full simultaneous push/pop was not made ready");
    @(posedge Clk);
    @(negedge Clk);
    SValid = 1'b0;
    SData = '0;
    // The simultaneous cycle consumed one output; drain the remaining depth.
    repeat (Depth) @(posedge Clk);
    @(negedge Clk);
    MReady = 1'b0;
    #1;
    if (Level !== '0 || MValid !== 1'b0)
      Fail("FIFO did not drain to empty");

    // Reset while occupied also discards the old reference contents.
    SendWord(16'hcafe);
    SendWord(16'h1234);
    ResetFifo();
    if (Level !== '0 || MValid !== 1'b0)
      Fail("mid-traffic reset did not return FIFO to empty");

    RandomTraffic();

    if (SbCount != 0)
      Fail($sformatf("scoreboard not empty at end: %0d beats", SbCount));
    if (InputBeats != (OutputBeats + ResetDiscardedBeats))
      Fail($sformatf("beat count mismatch: input=%0d output=%0d reset_discarded=%0d",
                     InputBeats, OutputBeats, ResetDiscardedBeats));
    if (InputBeats < 100 || OutputBeats < 100)
      Fail("random traffic did not exercise enough transfers");
    if (SourceStallCycles == 0 || SinkStallCycles == 0)
      Fail("random traffic did not exercise both sides of backpressure");
    if (SimultaneousCycles == 0 || FullSimultaneousCycles == 0)
      Fail("simultaneous transfer coverage was not reached");
    if (EmptyCycles == 0 || FullCycles == 0 || MaxLevel != Depth)
      Fail("empty/full occupancy coverage was not reached");

    $display("PASS: rv_fifo seed=0x%08x cycles=%0d in=%0d out=%0d reset_discarded=%0d",
             RandomSeed, MonitoredCycles, InputBeats, OutputBeats,
             ResetDiscardedBeats);
    $display("COVERAGE: max_level=%0d empty_cycles=%0d full_cycles=%0d",
             MaxLevel, EmptyCycles, FullCycles);
    $display("COVERAGE: source_stalls=%0d sink_stalls=%0d simultaneous=%0d full_simultaneous=%0d",
             SourceStallCycles, SinkStallCycles, SimultaneousCycles,
             FullSimultaneousCycles);
    $finish;
  end
endmodule

`default_nettype wire
