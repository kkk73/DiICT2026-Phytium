/* verilator lint_off TIMESCALEMOD */
/* verilator lint_off BLKSEQ */
/* verilator lint_off SYNCASYNCNET */
module TbFirFfa2;
    localparam int Coeffs = 41;
    localparam int History = 80;
    localparam int ExpDepth = 4096;
    localparam int Timeout = 30000;

    logic                      Clk;
    logic                      ResetN;
    logic                      SValid;
    logic                      SReady;
    logic signed        [15:0] SData0;
    logic signed        [15:0] SData1;
    logic                      MValid;
    logic                      MReady;
    logic signed        [15:0] MData0;
    logic signed        [15:0] MData1;
    logic               [31:0] MEpoch;
    logic                      MSaturated0;
    logic                      MSaturated1;
    logic                      CoeffValid;
    logic                      CoeffReady;
    logic               [5:0]  CoeffIndex;
    logic signed        [15:0] CoeffData;
    logic                      CommitValid;
    logic                      CommitReady;
    logic                      CommitDone;
    logic                      ShiftValid;
    logic                      ShiftReady;
    logic               [4:0]  ShiftData;
    logic                      StateClearValid;
    logic                      StateClearReady;
    logic                      Busy;
    logic                      ActiveBank;
    logic               [31:0] CoeffEpoch;
    logic                      CommitPending;
    logic                      ConfigError;
    logic                      ClearStatus;

    FirFfa2 Dut (
        .Clk(Clk), .ResetN(ResetN),
        .SValid(SValid), .SReady(SReady),
        .SData0(SData0), .SData1(SData1),
        .MValid(MValid), .MReady(MReady),
        .MData0(MData0), .MData1(MData1), .MEpoch(MEpoch),
        .MSaturated0(MSaturated0), .MSaturated1(MSaturated1),
        .CoeffValid(CoeffValid), .CoeffReady(CoeffReady),
        .CoeffIndex(CoeffIndex), .CoeffData(CoeffData),
        .CommitValid(CommitValid), .CommitReady(CommitReady),
        .CommitDone(CommitDone),
        .ShiftValid(ShiftValid), .ShiftReady(ShiftReady),
        .ShiftData(ShiftData),
        .StateClearValid(StateClearValid),
        .StateClearReady(StateClearReady),
        .Busy(Busy), .ActiveBank(ActiveBank),
        .CoeffEpoch(CoeffEpoch), .CommitPending(CommitPending),
        .ConfigError(ConfigError), .ClearStatus(ClearStatus)
    );

    task automatic CheckQuantization(input longint signed Value, input int Shift);
        longint signed Rounded;
        logic Saturated;
        logic [16:0] Expected;
        begin
            if (Value < -(64'sd1 <<< 41) || Value >= (64'sd1 <<< 41)) return;
            if (Shift == 0) Rounded = Value;
            else if (Value < 0) Rounded = -((-Value + (64'sd1 <<< (Shift - 1))) >>> Shift);
            else Rounded = (Value + (64'sd1 <<< (Shift - 1))) >>> Shift;
            Saturated = Rounded > 32767 || Rounded < -32768;
            if (Rounded > 32767) Rounded = 32767;
            if (Rounded < -32768) Rounded = -32768;
            Expected = {Saturated, 16'(Rounded)};
            if (Dut.QuantizedResult(42'(Value), 5'(Shift)) !== Expected)
                $fatal(1, "Quantization mismatch value=%0d shift=%0d", Value, Shift);
        end
    endtask

    initial begin : QuantizationReference
        longint signed Value;
        integer Cases;
        Cases = 0;
        for (int Shift = 0; Shift < 32; Shift++) begin
            CheckQuantization(-(64'sd1 <<< 41), Shift);
            CheckQuantization((64'sd1 <<< 41) - 1, Shift);
            for (int Level = 32766; Level < 32771; Level++) begin
                for (int Delta = -2; Delta <= 2; Delta++) begin
                    Value = (64'(Level) <<< Shift) + (Shift == 0 ? 0 : (64'sd1 <<< (Shift-1))) + 64'(Delta);
                    CheckQuantization(Value, Shift);
                    CheckQuantization(-Value, Shift);
                end
            end
            for (int Index = 0; Index < 2000; Index++) begin
                Value = $signed({$urandom, $urandom});
                Value = (Value <<< 22) >>> 22;
                CheckQuantization(Value, Shift);
                Cases++;
            end
        end
        $display("QUANTIZATION PASS random_cases=%0d shifts=32 saturation_limits=checked", Cases);
    end

    logic signed        [15:0] ExpData0 [0:ExpDepth-1];
    logic signed        [15:0] ExpData1 [0:ExpDepth-1];
    logic               [31:0] ExpEpoch [0:ExpDepth-1];
    int                        unsigned ExpHead;
    int                        unsigned ExpTail;
    int                        unsigned ExpCount;

    logic signed        [15:0] RefHist [0:History-1];
    logic signed        [15:0] RefBank0 [0:Coeffs-1];
    logic signed        [15:0] RefBank1 [0:Coeffs-1];
    logic signed        [15:0] RefCoeff [0:Coeffs-1];
    logic                      RefActive;
    logic               [31:0] RefEpoch;
    logic               [4:0]  RefShift;
    logic               [31:0] RandState;
    int                        ReadyMode;
    int                        Errors;
    int                        CommitsSeen;
    int                        SaturationFlagsSeen;

    logic                      SampleFire;
    logic                      OutputFire;
    logic                      OutputStall;
    logic                      CoeffFire;
    logic                      StateFire;
    logic                      ShiftFire;
    logic signed        [15:0] Sample0Q;
    logic signed        [15:0] Sample1Q;
    logic signed        [15:0] Output0Q;
    logic signed        [15:0] Output1Q;
    logic               [31:0] OutputEpochQ;
    logic               [5:0]  CoeffIndexQ;
    logic signed        [15:0] CoeffDataQ;
    logic               [4:0]  ShiftDataQ;
    logic                      CommitDoneQ;
    logic                      StallSeen;
    logic signed        [15:0] StallData0;
    logic signed        [15:0] StallData1;
    logic               [31:0] StallEpoch;
    logic                      ThroughputActive;
    logic                      ThroughputStarted;
    int                        ThroughputOutputs;
    int                        ThroughputCycles;
    int                        ClockCount;
    int                        FirstThroughputInput;
    int                        FirstThroughputOutput;

    function automatic [31:0] LfsrNext(input [31:0] Value);
        LfsrNext = {Value[30:0], Value[31] ^ Value[21] ^ Value[1] ^ Value[0]};
    endfunction

    function automatic logic signed [15:0] ModelCalc(
        input logic signed  [15:0] Sample
    );
        longint signed Acc;
        longint signed Product;
        longint signed Magnitude;
        longint signed RoundedMag;
        longint signed Rounded;
        int                        K;
        logic               [5:0]  Hidx;
        begin
            Acc = 64'sd0;
            for (K = 0; K < 81; K = K + 1) begin
                Hidx = 6'((K <= 40) ? K : 80-K);
                if (K == 0)
                    Product = $signed(Sample) * $signed(RefCoeff[Hidx]);
                else
                    Product = $signed(RefHist[K-1]) * $signed(RefCoeff[Hidx]);
                Acc = Acc + Product;
            end
            if (RefShift == 0) begin
                Rounded = Acc;
            end else begin
                Magnitude = (Acc < 0) ? -Acc : Acc;
                RoundedMag = (Magnitude + (64'sd1 <<< (RefShift - 1)))
                            >>> RefShift;
                Rounded = (Acc < 0) ? -RoundedMag : RoundedMag;
            end
            if (Rounded > 64'sd32767)
                ModelCalc = 16'sh7fff;
            else if (Rounded < -64'sd32768)
                ModelCalc = 16'sh8000;
            else
                ModelCalc = Rounded[15:0];
        end
    endfunction

    task automatic Fail(input string Message);
        begin
            Errors = Errors + 1;
            $display("[FAIL @%0t] %s", $time, Message);
            $fatal(1, "FFA2 FIR test failure");
        end
    endtask

    task automatic ClearHistory;
        begin
            for (int K = 0; K < History; K = K + 1)
                RefHist[K] = 16'sd0;
        end
    endtask

    task automatic ModelSample(
        input logic signed  [15:0] Sample,
        output logic signed [15:0] Result
    );
        begin
            Result = ModelCalc(Sample);
            for (int K = History-1; K > 0; K = K - 1)
                RefHist[K] = RefHist[K-1];
            RefHist[0] = Sample;
        end
    endtask

    task automatic ModelPair(
        input logic signed  [15:0] Value0,
        input logic signed  [15:0] Value1
    );
        logic signed        [15:0] Result0;
        logic signed        [15:0] Result1;
        begin
            if (ExpCount >= ExpDepth)
                Fail("expected ring overflow");
            ModelSample(Value0, Result0);
            ModelSample(Value1, Result1);
            ExpData0[ExpTail] = Result0;
            ExpData1[ExpTail] = Result1;
            ExpEpoch[ExpTail] = RefEpoch;
            ExpTail = (ExpTail + 1) % ExpDepth;
            ExpCount = ExpCount + 1;
        end
    endtask

    always #5 Clk = ~Clk;

    always @(negedge Clk) begin
        if (!ResetN) begin
            MReady = 1'b0;
        end else if (ReadyMode == 0) begin
            MReady = 1'b1;
        end else if (ReadyMode == 1) begin
            RandState = LfsrNext(RandState);
            MReady = RandState[0] | RandState[4];
        end else begin
            MReady = 1'b0;
        end
    end

    always @(posedge Clk) begin
        ClockCount = ClockCount + 1;
        SampleFire = SValid && SReady;
        OutputFire = MValid && MReady;
        OutputStall = MValid && !MReady;
        CoeffFire = CoeffValid && CoeffReady;
        StateFire = StateClearValid && StateClearReady;
        ShiftFire = ShiftValid && ShiftReady;
        Sample0Q = SData0;
        Sample1Q = SData1;
        Output0Q = MData0;
        Output1Q = MData1;
        OutputEpochQ = MEpoch;
        CoeffIndexQ = CoeffIndex;
        CoeffDataQ = CoeffData;
        ShiftDataQ = ShiftData;
        CommitDoneQ = CommitDone;
        #1;
        if (!ResetN) begin
            ExpHead = 0;
            ExpTail = 0;
            ExpCount = 0;
            RefActive = 1'b0;
            RefEpoch = 32'd0;
            RefShift = 5'd15;
            CommitsSeen = 0;
            SaturationFlagsSeen = 0;
            StallSeen = 1'b0;
            ThroughputStarted = 1'b0;
            ThroughputOutputs = 0;
            ThroughputCycles = 0;
            FirstThroughputInput = -1;
            FirstThroughputOutput = -1;
            ClearHistory();
            for (int K = 0; K < Coeffs; K = K + 1) begin
                RefBank0[K] = 16'sd0;
                RefBank1[K] = 16'sd0;
                RefCoeff[K] = 16'sd0;
            end
        end else begin
            // commit_done precedes the first newly accepted block, so update
            // the serial model before processing a same-edge input handshake.
            if (CommitDoneQ) begin
                if (ExpCount != 0)
                    Fail("commit_done before prior outputs drained");
                RefActive = ~RefActive;
                for (int K = 0; K < Coeffs; K = K + 1)
                    RefCoeff[K] = RefActive ? RefBank1[K] : RefBank0[K];
                RefEpoch = RefEpoch + 32'd1;
                CommitsSeen = CommitsSeen + 1;
            end

            if (SampleFire)
                ModelPair(Sample0Q, Sample1Q);

            if (CoeffFire) begin
                if (CoeffIndexQ <= 6'd40) begin
                    if (RefActive)
                        RefBank0[CoeffIndexQ] = CoeffDataQ;
                    else
                        RefBank1[CoeffIndexQ] = CoeffDataQ;
                end
            end
            if (ShiftFire)
                RefShift = ShiftDataQ;
            if (StateFire)
                ClearHistory();

            if (OutputFire) begin
                SaturationFlagsSeen = SaturationFlagsSeen
                                      + int'(MSaturated0) + int'(MSaturated1);
                if (ExpCount == 0)
                    Fail("unexpected output block");
                if ((Output0Q !== ExpData0[ExpHead])
                    || (Output1Q !== ExpData1[ExpHead])
                    || (OutputEpochQ !== ExpEpoch[ExpHead])) begin
                    Fail($sformatf("output mismatch: got (%0d,%0d,e%0d), expected (%0d,%0d,e%0d)",
                         Output0Q, Output1Q, OutputEpochQ,
                         ExpData0[ExpHead], ExpData1[ExpHead], ExpEpoch[ExpHead]));
                end
                ExpHead = (ExpHead + 1) % ExpDepth;
                ExpCount = ExpCount - 1;
            end

            if (OutputStall) begin
                if (StallSeen && ((Output0Q !== StallData0)
                    || (Output1Q !== StallData1)
                    || (OutputEpochQ !== StallEpoch)))
                    Fail("output payload changed under backpressure");
                StallSeen = 1'b1;
                StallData0 = Output0Q;
                StallData1 = Output1Q;
                StallEpoch = OutputEpochQ;
            end else begin
                StallSeen = 1'b0;
            end

            if (ThroughputActive) begin
                if (SampleFire && FirstThroughputInput < 0)
                    FirstThroughputInput = ClockCount;
                if (!ThroughputStarted && OutputFire) begin
                    ThroughputStarted = 1'b1;
                    FirstThroughputOutput = ClockCount;
                end
                if (ThroughputStarted) begin
                    ThroughputCycles = ThroughputCycles + 1;
                    if (!OutputFire)
                        Fail("bubble in continuous output window");
                    ThroughputOutputs = ThroughputOutputs + 1;
                end
            end
            if (CommitPending && SReady)
                Fail("input ready asserted while commit pending");
        end
    end

    task automatic WriteCoeff(
        input logic         [5:0]  Index,
        input logic signed  [15:0] Value
    );
        begin
            @(negedge Clk);
            CoeffIndex = 6'(Index);
            CoeffData = Value;
            CoeffValid = 1'b1;
            do @(posedge Clk); while (!CoeffReady);
            @(negedge Clk);
            CoeffValid = 1'b0;
        end
    endtask

    task automatic LoadCoeff(input int Mode);
        logic signed        [15:0] Value;
        begin
            for (int K = 0; K < Coeffs; K = K + 1) begin
                case (Mode)
                    0: Value = (K == 0) ? 16'sd16384 : 16'sd0;
                    1: Value = 16'sd256;
                    2: begin
                        RandState = LfsrNext(RandState);
                        Value = $signed(RandState[15:0]);
                    end
                    3: Value = (K == 40) ? 16'sd16384 : 16'sd0;
                    default: begin
                        if (K == 0)
                            Value = 16'sh7fff;
                        else if (K == 40)
                            Value = 16'sh8000;
                        else
                            Value = K[0] ? -16'sd4096 : 16'sd4096;
                    end
                endcase
                WriteCoeff(6'(K), Value);
            end
        end
    endtask

    task automatic DoCommit;
        int                        Prior;
        begin
            Prior = CommitsSeen;
            @(negedge Clk);
            CommitValid = 1'b1;
            do @(posedge Clk); while (!CommitReady);
            @(negedge Clk);
            CommitValid = 1'b0;
            if (!CommitPending)
                Fail("accepted commit did not become pending");
            ReadyMode = 0;
            while (CommitsSeen == Prior) @(posedge Clk);
            if ((CoeffEpoch !== RefEpoch) || (ActiveBank !== RefActive))
                Fail("commit status disagrees with reference state");
        end
    endtask

    task automatic SetShift(input logic [4:0] Value);
        begin
            @(negedge Clk);
            ShiftData = Value;
            ShiftValid = 1'b1;
            do @(posedge Clk); while (!ShiftReady);
            @(negedge Clk);
            ShiftValid = 1'b0;
        end
    endtask

    task automatic ClearState;
        begin
            @(negedge Clk);
            StateClearValid = 1'b1;
            do @(posedge Clk); while (!StateClearReady);
            @(negedge Clk);
            StateClearValid = 1'b0;
        end
    endtask

    task automatic SendPair(
        input logic signed  [15:0] Value0,
        input logic signed  [15:0] Value1
    );
        begin
            @(negedge Clk);
            SData0 = Value0;
            SData1 = Value1;
            SValid = 1'b1;
            do @(posedge Clk); while (!SReady);
            @(negedge Clk);
            SValid = 1'b0;
        end
    endtask

    task automatic WaitDrain;
        begin
            while ((ExpCount != 0) || Busy) @(posedge Clk);
            repeat (2) @(posedge Clk);
        end
    endtask

    task automatic SendRandom(input int Blocks);
        logic signed        [15:0] Value0;
        logic signed        [15:0] Value1;
        begin
            for (int K = 0; K < Blocks; K = K + 1) begin
                RandState = LfsrNext(RandState);
                Value0 = $signed(RandState[15:0]);
                RandState = LfsrNext(RandState);
                Value1 = $signed(RandState[31:16]);
                SendPair(Value0, Value1);
            end
        end
    endtask

    task automatic ContinuousRun(input int Blocks);
        begin
            ReadyMode = 0;
            ThroughputActive = 1'b1;
            ThroughputStarted = 1'b0;
            ThroughputOutputs = 0;
            ThroughputCycles = 0;
            FirstThroughputInput = -1;
            FirstThroughputOutput = -1;
            @(negedge Clk);
            SValid = 1'b1;
            for (int K = 0; K < Blocks; K = K + 1) begin
                RandState = LfsrNext(RandState);
                SData0 = $signed(RandState[15:0]);
                RandState = LfsrNext(RandState);
                SData1 = $signed(RandState[31:16]);
                @(posedge Clk);
                if (!SReady)
                    Fail("input was not accepted in continuous window");
                @(negedge Clk);
            end
            SValid = 1'b0;
            while (ThroughputOutputs < Blocks) @(posedge Clk);
            ThroughputActive = 1'b0;
            if (ThroughputOutputs != Blocks || ThroughputCycles != Blocks)
                Fail("continuous throughput count mismatch");
            if (FirstThroughputOutput - FirstThroughputInput != 8)
                Fail("unexpected input-to-output latency in continuous run");
            $display("PERF_FFA_CORE blocks=%0d samples=%0d cycles=%0d stalls=0",
                     ThroughputOutputs, 2 * ThroughputOutputs, ThroughputCycles);
            $display("PERF_FFA_LATENCY cycles=%0d",
                     FirstThroughputOutput - FirstThroughputInput);
            WaitDrain();
        end
    endtask

    task automatic CommitBlockedOutput;
        logic [31:0] PriorEpoch;
        logic        PriorBank;
        int          PriorCommits;
        begin
            ReadyMode = 2;
            SendPair(16'sd3210, -16'sd7654);
            SendPair(-16'sh8000, 16'sh7fff);
            while (!MValid) @(posedge Clk);
            LoadCoeff(2);
            PriorEpoch = CoeffEpoch;
            PriorBank = ActiveBank;
            PriorCommits = CommitsSeen;
            @(negedge Clk);
            CommitValid = 1'b1;
            do @(posedge Clk); while (!CommitReady);
            @(negedge Clk);
            CommitValid = 1'b0;
            repeat (16) begin
                @(posedge Clk);
                #2;
                if (CommitDone || CoeffEpoch != PriorEpoch || ActiveBank != PriorBank)
                    Fail("coefficient switch completed while old output was blocked");
                if (!CommitPending || SReady)
                    Fail("pending coefficient switch accepted another input");
            end
            ReadyMode = 0;
            while (CommitsSeen == PriorCommits) @(posedge Clk);
            WaitDrain();
            SendRandom(12);
            WaitDrain();
            $display("[PASS] coefficient version held while output blocked, then switched after drain");
        end
    endtask

    task automatic CheckEveryShift;
        begin
            ReadyMode = 1;
            for (int ShiftIndex = 0; ShiftIndex < 32; ShiftIndex = ShiftIndex + 1) begin
                SetShift(5'(ShiftIndex));
                SendPair(16'sh7fff, 16'sh8000);
                SendPair(16'sd1, -16'sd1);
                SendRandom(4);
                WaitDrain();
            end
            $display("[PASS] all output shifts 0..31 match serial FIR model");
        end
    endtask

    task automatic ResetBlockedOutput;
        begin
            ReadyMode = 2;
            SendPair(16'sh7fff, 16'sh8000);
            SendPair(16'sd12345, -16'sd23456);
            while (!MValid) @(posedge Clk);
            @(negedge Clk);
            CommitValid = 1'b1;
            do @(posedge Clk); while (!CommitReady);
            @(negedge Clk);
            CommitValid = 1'b0;
            if (!CommitPending)
                Fail("reset test did not create a pending commit");
            ResetN = 1'b0;
            repeat (3) @(posedge Clk);
            #2;
            if (MValid || Busy || CommitPending || CoeffEpoch != 0)
                Fail("reset did not discard outstanding data and pending commit");
            @(negedge Clk);
            ResetN = 1'b1;
            ReadyMode = 0;
            repeat (3) begin
                @(posedge Clk);
                #2;
                if (MValid)
                    Fail("old arithmetic data escaped after reset");
            end
            LoadCoeff(2);
            DoCommit();
            SetShift(5'd15);
            ClearState();
            SendPair(16'sh7fff, 16'sh8000);
            SendRandom(24);
            WaitDrain();
            if (CommitsSeen != 1 || CoeffEpoch != 1)
                Fail("coefficient version did not restart cleanly after reset");
            $display("[PASS] reset discards blocked output and pending commit; new data matches model");
        end
    endtask

    initial begin
        Clk = 1'b0;
        ResetN = 1'b0;
        SValid = 1'b0;
        SData0 = 16'sd0;
        SData1 = 16'sd0;
        CoeffValid = 1'b0;
        CoeffIndex = 6'd0;
        CoeffData = 16'sd0;
        CommitValid = 1'b0;
        ShiftValid = 1'b0;
        ShiftData = 5'd15;
        StateClearValid = 1'b0;
        ClearStatus = 1'b0;
        MReady = 1'b0;
        ReadyMode = 0;
        RandState = 32'h1ace_beef;
        Errors = 0;
        ThroughputActive = 1'b0;
        ClockCount = 0;

        repeat (5) @(posedge Clk);
        @(negedge Clk);
        ResetN = 1'b1;

        // Impulse and center/zero-history behavior.
        LoadCoeff(0);
        DoCommit();
        ClearState();
        SendPair(16'sh7fff, 16'sd0);
        for (int K = 0; K < 44; K = K + 1)
            SendPair(16'sd0, 16'sd0);
        WaitDrain();

        // Step response plus an explicit one-block-per-cycle throughput gate.
        LoadCoeff(1);
        DoCommit();
        ClearState();
        for (int K = 0; K < 24; K = K + 1)
            SendPair(16'sd1000, 16'sd1000);
        WaitDrain();
        ContinuousRun(96);

        // Build a blocked output queue, then request a coefficient switch.
        // commit must drain those old-epoch blocks before seeding new P1.
        ReadyMode = 2;
        SendPair(16'sd321, -16'sd654);
        SendPair(-16'sd777, 16'sd222);
        SendPair(16'sh7fff, 16'sh8000);

        // Preserve nonzero history across this coefficient switch. This case
        // specifically checks the new-bank P1 seed used by y[2m].
        LoadCoeff(2);
        DoCommit();
        SetShift(5'd20);
        ReadyMode = 1;
        SendRandom(120);
        WaitDrain();

        // Isolate the center tap and its forty-sample delay.
        LoadCoeff(3);
        DoCommit();
        SetShift(5'd15);
        ClearState();
        SendPair(16'sd12345, -16'sd23456);
        for (int K = 0; K < 44; K = K + 1)
            SendPair(16'sd0, 16'sd0);
        WaitDrain();

        // Full-scale signs, saturation, and random output backpressure.
        LoadCoeff(4);
        DoCommit();
        SetShift(5'd0);
        for (int K = 0; K < 40; K = K + 1) begin
            if (K[0])
                SendPair(16'sh8000, 16'sh7fff);
            else
                SendPair(16'sh7fff, 16'sh8000);
        end
        WaitDrain();

        // state_clear must remove retained history without changing epoch.
        ClearState();
        SendPair(16'sd1, -16'sd1);
        WaitDrain();

        if (CommitsSeen != 5)
            Fail($sformatf("expected five commits, saw %0d", CommitsSeen));
        if (ConfigError)
            Fail("unexpected config_error");
        if (SaturationFlagsSeen == 0)
            Fail("expected saturation flags during full-scale test");
        CommitBlockedOutput();
        CheckEveryShift();
        ResetBlockedOutput();
        if (ConfigError)
            Fail("unexpected config_error after reset and shift tests");
        if (Errors != 0)
            Fail($sformatf("completed with %0d errors", Errors));
        $display("[PASS] FFA2 FIR: bit-exact pairs, 1 block/cycle, backpressure, commit seed, epoch, clear, reset, shifts");
        $finish;
    end

    initial begin
        repeat (Timeout) @(posedge Clk);
        Fail("timeout");
    end
endmodule
