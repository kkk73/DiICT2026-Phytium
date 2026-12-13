// Two-sample-per-cycle, 81-tap symmetric FFA FIR datapath.
/* verilator lint_off DECLFILENAME */
module FirMultiply33 #(
    parameter bit UseDsp = 1'b1
) (
    input logic signed  [16:0] A,
    input logic signed  [15:0] B,
    output logic signed [32:0] P
);
    generate
        if (UseDsp) begin : GDsp
            (* use_dsp = "yes" *) logic signed [32:0] Product;
            always_comb Product = A * B;
            always_comb P = Product;
        end else begin : GLut
            (* use_dsp = "no" *) logic signed [32:0] Product;
            always_comb Product = A * B;
            always_comb P = Product;
        end
    endgenerate
endmodule

module FirMultiply34 (
    input logic signed  [16:0] A,
    input logic signed  [16:0] B,
    output logic signed [33:0] P
);
    (* use_dsp = "yes" *) logic signed [33:0] Product;
    always_comb Product = A * B;
    always_comb P = Product;
endmodule
/* verilator lint_on DECLFILENAME */

module FirFfa2 (
    input logic                Clk,
    input logic                ResetN,

    input logic                SValid,
    output logic               SReady,
    input logic signed  [15:0] SData0,
    input logic signed  [15:0] SData1,
    output logic               MValid,
    input logic                MReady,
    output logic signed [15:0] MData0,
    output logic signed [15:0] MData1,
    output logic        [31:0] MEpoch,
    output logic               MSaturated0,
    output logic               MSaturated1,

    input logic                CoeffValid,
    output logic               CoeffReady,
    input logic         [5:0]  CoeffIndex,
    input logic signed  [15:0] CoeffData,
    input logic                CommitValid,
    output logic               CommitReady,
    output logic               CommitDone,
    input logic                ShiftValid,
    output logic               ShiftReady,
    input logic         [4:0]  ShiftData,
    input logic                StateClearValid,
    output logic               StateClearReady,

    output logic               Busy,
    output logic               ActiveBank,
    output logic        [31:0] CoeffEpoch,
    output logic               CommitPending,
    output logic               ConfigError,
    input logic                ClearStatus
);
    localparam int Coeffs = 41;
    localparam int BlockHist = 40;

    logic signed        [15:0] CoeffBank [0:1][0:Coeffs-1];
    logic signed        [15:0] AHist [0:BlockHist-1];
    logic signed        [15:0] BHist [0:BlockHist-1];
    logic               [4:0]  OutputShift;

    logic signed        [16:0] P0Input [0:20];
    logic signed        [16:0] P1Input [0:19];
    logic signed        [16:0] P2Input [0:40];
    logic signed        [15:0] P0Coeff [0:20];
    logic signed        [15:0] P1Coeff [0:19];
    logic signed        [16:0] P2Coeff [0:40];
    logic signed        [32:0] P0Product [0:20];
    logic signed        [32:0] P1Product [0:19];
    logic signed        [33:0] P2Product [0:40];

    logic signed        [41:0] Pipe0P0 [0:20];
    logic signed        [41:0] Pipe0P1 [0:19];
    logic signed        [41:0] Pipe0P2 [0:40];
    logic signed        [41:0] Pipe1P0 [0:10];
    logic signed        [41:0] Pipe1P1 [0:9];
    logic signed        [41:0] Pipe1P2 [0:20];
    logic signed        [41:0] Pipe2P0 [0:5];
    logic signed        [41:0] Pipe2P1 [0:4];
    logic signed        [41:0] Pipe2P2 [0:10];
    logic signed        [41:0] Pipe3P0 [0:2];
    logic signed        [41:0] Pipe3P1 [0:2];
    logic signed        [41:0] Pipe3P2 [0:5];
    logic signed        [41:0] Pipe4P0 [0:1];
    logic signed        [41:0] Pipe4P1 [0:1];
    logic signed        [41:0] Pipe4P2 [0:2];
    logic signed        [41:0] Pipe5P0;
    logic signed        [41:0] Pipe5P1;
    logic signed        [41:0] Pipe5P2 [0:1];
    logic signed        [41:0] Pipe6Even;
    logic signed        [41:0] Pipe6Odd;
    logic signed        [41:0] P1Previous;

    logic                      Pipe0Valid;
    logic                      Pipe1Valid;
    logic                      Pipe2Valid;
    logic                      Pipe3Valid;
    logic                      Pipe4Valid;
    logic                      Pipe5Valid;
    logic                      Pipe6Valid;
    logic                      Pipe0Seed;
    logic                      Pipe1Seed;
    logic                      Pipe2Seed;
    logic                      Pipe3Seed;
    logic                      Pipe4Seed;
    logic                      Pipe5Seed;

    logic                      OutValid;
    logic signed        [15:0] OutData0;
    logic signed        [15:0] OutData1;
    logic               [31:0] OutEpoch;
    logic                      OutSaturated0;
    logic                      OutSaturated1;
    logic                      PipeCe;
    logic                      DrainedNow;
    logic                      IdleNow;
    logic                      AcceptBlock;
    logic                      StartSeed;
    logic                      CoeffSel;
    logic signed        [41:0] P2Total;
    logic signed        [41:0] EvenRecombine;
    logic signed        [41:0] OddRecombine;
    logic signed        [15:0] EvenQuant;
    logic signed        [15:0] OddQuant;
    logic                      EvenSaturated;
    logic                      OddSaturated;

    // 先比较舍入后的幅值，再只对最终 16-bit 样本恢复符号。
    // 饱和前不会把大幅值截成 16 位，保留半值远离零的舍入和原有饱和标记。
    function automatic logic [16:0] QuantizedResult(
        input logic signed [41:0] Value,
        input logic        [4:0] Shift
    );
        logic [42:0] Magnitude, RoundedMag;
        logic Saturated;
        logic signed [15:0] Sample;
        begin
            Magnitude = Value[41] ? $unsigned(-$signed({Value[41], Value})) : {1'b0, Value};
            if (Shift == 0)
                RoundedMag = Magnitude;
            else
                RoundedMag = (Magnitude + (43'd1 << (Shift - 1'b1))) >> Shift;
            Saturated = Value[41] ? RoundedMag > 43'd32768 : RoundedMag > 43'd32767;
            if (Saturated)
                Sample = Value[41] ? 16'sh8000 : 16'sh7fff;
            else
                Sample = Value[41] ? -$signed(RoundedMag[15:0]) : $signed(RoundedMag[15:0]);
            QuantizedResult = {Saturated, Sample};
        end
    endfunction

    always_comb begin
        PipeCe = !OutValid || MReady;
        DrainedNow = !Pipe0Valid && !Pipe1Valid && !Pipe2Valid
                    && !Pipe3Valid && !Pipe4Valid && !Pipe5Valid
                    && !Pipe6Valid && !OutValid;
        IdleNow = DrainedNow && !CommitPending;
        StartSeed = CommitPending && DrainedNow;
        CoeffSel = StartSeed ? ~ActiveBank : ActiveBank;

        // A commit waits for old outputs to leave. Block new input while
        // commit_valid is presented, so no sample uses mixed coefficients.
        // An idle-only shift may coincide with accepting a new block: the
        // registered shift is used later when that block reaches quantization.
        // Keeping it out of this ready expression also avoids a combinational
        // ready/valid cycle in the scalar AXI adaptation.
        SReady = PipeCe && !CommitPending && !CommitValid;
        AcceptBlock = SValid && SReady;
        CoeffReady = !CommitPending;
        CommitReady = !CommitPending;
        ShiftReady = IdleNow;
        StateClearReady = IdleNow;
        Busy = !DrainedNow || CommitPending;

        MValid = OutValid;
        MData0 = OutData0;
        MData1 = OutData1;
        MEpoch = OutEpoch;
        MSaturated0 = OutSaturated0;
        MSaturated1 = OutSaturated1;

        P2Total = $signed(Pipe5P2[0]) + $signed(Pipe5P2[1]);
        // Recombination is registered separately from the variable shift,
        // magnitude rounding, and saturation in the output stage.
        EvenRecombine = $signed(Pipe5P0) + $signed(P1Previous);
        OddRecombine = $signed(P2Total) - $signed(Pipe5P0)
                      - $signed(Pipe5P1);
        {EvenSaturated, EvenQuant} = QuantizedResult(Pipe6Even, OutputShift);
        {OddSaturated, OddQuant} = QuantizedResult(Pipe6Odd, OutputShift);
    end

    // Build current A/B block histories and the three FFA branches. During a
    // commit seed cycle, P1 is instead fed B[m-1..m-40] with the new odd taps.
    integer                    C;
    logic               [5:0]  Eidx;
    logic               [5:0]  Oidx;
    always_comb begin
        for (C = 0; C < 21; C = C + 1) begin
            if (C == 20) begin
                P0Input[C] = $signed({AHist[19][15], AHist[19]});
            end else begin
                if (C == 0)
                    P0Input[C] = $signed({SData0[15], SData0})
                                + $signed({AHist[39][15], AHist[39]});
                else
                    P0Input[C] = $signed({AHist[C-1][15], AHist[C-1]})
                                + $signed({AHist[39-C][15], AHist[39-C]});
            end
            P0Coeff[C] = CoeffBank[CoeffSel][2*C];
        end
        for (C = 0; C < 20; C = C + 1) begin
            if (StartSeed) begin
                P1Input[C] = $signed({BHist[C][15], BHist[C]})
                            + $signed({BHist[39-C][15], BHist[39-C]});
            end else if (C == 0) begin
                P1Input[C] = $signed({SData1[15], SData1})
                            + $signed({BHist[38][15], BHist[38]});
            end else begin
                P1Input[C] = $signed({BHist[C-1][15], BHist[C-1]})
                            + $signed({BHist[38-C][15], BHist[38-C]});
            end
            P1Coeff[C] = CoeffBank[CoeffSel][2*C+1];
        end
        for (C = 0; C < 41; C = C + 1) begin
            if (C == 0)
                P2Input[C] = $signed({SData0[15], SData0})
                            + $signed({SData1[15], SData1});
            else
                P2Input[C] = $signed({AHist[C-1][15], AHist[C-1]})
                            + $signed({BHist[C-1][15], BHist[C-1]});
            Eidx = 6'((C <= 20) ? 2*C : 80-2*C);
            if (C == 40) begin
                P2Coeff[C] = $signed({CoeffBank[CoeffSel][Eidx][15],
                                       CoeffBank[CoeffSel][Eidx]});
            end else begin
                Oidx = 6'((C <= 19) ? 2*C+1 : 79-2*C);
                P2Coeff[C] = $signed({CoeffBank[CoeffSel][Eidx][15],
                                       CoeffBank[CoeffSel][Eidx]})
                            + $signed({CoeffBank[CoeffSel][Oidx][15],
                                       CoeffBank[CoeffSel][Oidx]});
            end
        end
    end

    generate
        for (genvar G = 0; G < 21; G = G + 1) begin : GP0
            // DSP count is intentionally unconstrained for this experiment:
            // keep the multiplier fabric out of LUTs to reduce logic area.
            FirMultiply33 #(.UseDsp(1'b1)) UMul (
                .A(P0Input[G]), .B(P0Coeff[G]), .P(P0Product[G])
            );
        end
        for (genvar G = 0; G < 20; G = G + 1) begin : GP1
            FirMultiply33 #(.UseDsp(1'b1)) UMul (
                .A(P1Input[G]), .B(P1Coeff[G]), .P(P1Product[G])
            );
        end
        for (genvar G = 0; G < 41; G = G + 1) begin : GP2
            FirMultiply34 UMul (
                .A(P2Input[G]), .B(P2Coeff[G]), .P(P2Product[G])
            );
        end
    endgenerate

    // Temporary arithmetic is read only when its matching Valid bit is set.
    // Keeping these registers free of reset lets the FPGA use DSP registers.
    // Valid samples advance on the same edges as before; stalled output
    // freezes the entire pipe, including every temporary result.
    always_ff @(posedge Clk) begin
        if (PipeCe) begin
            for (int StageIndex = 0; StageIndex < 21; StageIndex = StageIndex + 1)
                Pipe0P0[StageIndex] <= $signed({{9{P0Product[StageIndex][32]}}, P0Product[StageIndex]});
            for (int StageIndex = 0; StageIndex < 20; StageIndex = StageIndex + 1)
                Pipe0P1[StageIndex] <= $signed({{9{P1Product[StageIndex][32]}}, P1Product[StageIndex]});
            for (int StageIndex = 0; StageIndex < 41; StageIndex = StageIndex + 1)
                Pipe0P2[StageIndex] <= $signed({{8{P2Product[StageIndex][33]}}, P2Product[StageIndex]});

            for (int StageIndex = 0; StageIndex < 10; StageIndex = StageIndex + 1) begin
                Pipe1P0[StageIndex] <= $signed(Pipe0P0[2*StageIndex]) + $signed(Pipe0P0[2*StageIndex+1]);
                Pipe1P1[StageIndex] <= $signed(Pipe0P1[2*StageIndex]) + $signed(Pipe0P1[2*StageIndex+1]);
            end
            Pipe1P0[10] <= Pipe0P0[20];
            for (int StageIndex = 0; StageIndex < 20; StageIndex = StageIndex + 1)
                Pipe1P2[StageIndex] <= $signed(Pipe0P2[2*StageIndex]) + $signed(Pipe0P2[2*StageIndex+1]);
            Pipe1P2[20] <= Pipe0P2[40];

            for (int StageIndex = 0; StageIndex < 5; StageIndex = StageIndex + 1) begin
                Pipe2P0[StageIndex] <= $signed(Pipe1P0[2*StageIndex]) + $signed(Pipe1P0[2*StageIndex+1]);
                Pipe2P1[StageIndex] <= $signed(Pipe1P1[2*StageIndex]) + $signed(Pipe1P1[2*StageIndex+1]);
            end
            Pipe2P0[5] <= Pipe1P0[10];
            for (int StageIndex = 0; StageIndex < 10; StageIndex = StageIndex + 1)
                Pipe2P2[StageIndex] <= $signed(Pipe1P2[2*StageIndex]) + $signed(Pipe1P2[2*StageIndex+1]);
            Pipe2P2[10] <= Pipe1P2[20];

            for (int StageIndex = 0; StageIndex < 3; StageIndex = StageIndex + 1)
                Pipe3P0[StageIndex] <= $signed(Pipe2P0[2*StageIndex]) + $signed(Pipe2P0[2*StageIndex+1]);
            for (int StageIndex = 0; StageIndex < 2; StageIndex = StageIndex + 1)
                Pipe3P1[StageIndex] <= $signed(Pipe2P1[2*StageIndex]) + $signed(Pipe2P1[2*StageIndex+1]);
            Pipe3P1[2] <= Pipe2P1[4];
            for (int StageIndex = 0; StageIndex < 5; StageIndex = StageIndex + 1)
                Pipe3P2[StageIndex] <= $signed(Pipe2P2[2*StageIndex]) + $signed(Pipe2P2[2*StageIndex+1]);
            Pipe3P2[5] <= Pipe2P2[10];

            Pipe4P0[0] <= $signed(Pipe3P0[0]) + $signed(Pipe3P0[1]);
            Pipe4P0[1] <= Pipe3P0[2];
            Pipe4P1[0] <= $signed(Pipe3P1[0]) + $signed(Pipe3P1[1]);
            Pipe4P1[1] <= Pipe3P1[2];
            for (int StageIndex = 0; StageIndex < 3; StageIndex = StageIndex + 1)
                Pipe4P2[StageIndex] <= $signed(Pipe3P2[2*StageIndex]) + $signed(Pipe3P2[2*StageIndex+1]);

            Pipe5P0 <= $signed(Pipe4P0[0]) + $signed(Pipe4P0[1]);
            Pipe5P1 <= $signed(Pipe4P1[0]) + $signed(Pipe4P1[1]);
            Pipe5P2[0] <= $signed(Pipe4P2[0]) + $signed(Pipe4P2[1]);
            Pipe5P2[1] <= Pipe4P2[2];

            Pipe6Even <= EvenRecombine;
            Pipe6Odd <= OddRecombine;
        end
    end

    integer                    I;
    always_ff @(posedge Clk or negedge ResetN) begin
        if (!ResetN) begin
            ActiveBank <= 1'b0;
            CoeffEpoch <= 32'd0;
            CommitPending <= 1'b0;
            CommitDone <= 1'b0;
            ConfigError <= 1'b0;
            OutputShift <= 5'd15;
            Pipe0Valid <= 1'b0;
            Pipe1Valid <= 1'b0;
            Pipe2Valid <= 1'b0;
            Pipe3Valid <= 1'b0;
            Pipe4Valid <= 1'b0;
            Pipe5Valid <= 1'b0;
            Pipe6Valid <= 1'b0;
            Pipe0Seed <= 1'b0;
            Pipe1Seed <= 1'b0;
            Pipe2Seed <= 1'b0;
            Pipe3Seed <= 1'b0;
            Pipe4Seed <= 1'b0;
            Pipe5Seed <= 1'b0;

            OutValid <= 1'b0;
            OutData0 <= 16'sd0;
            OutData1 <= 16'sd0;
            OutEpoch <= 32'd0;
            OutSaturated0 <= 1'b0;
            OutSaturated1 <= 1'b0;
            P1Previous <= 42'sd0;
            for (I = 0; I < BlockHist; I = I + 1) begin
                AHist[I] <= 16'sd0;
                BHist[I] <= 16'sd0;
            end
            for (I = 0; I < Coeffs; I = I + 1) begin
                CoeffBank[0][I] <= 16'sd0;
                CoeffBank[1][I] <= 16'sd0;
            end
        end else begin
            CommitDone <= 1'b0;

            if (PipeCe) begin
                Pipe0Valid <= AcceptBlock || StartSeed;
                Pipe1Valid <= Pipe0Valid;
                Pipe2Valid <= Pipe1Valid;
                Pipe3Valid <= Pipe2Valid;
                Pipe4Valid <= Pipe3Valid;
                Pipe5Valid <= Pipe4Valid;
                Pipe6Valid <= Pipe5Valid && !Pipe5Seed;
                OutValid <= Pipe6Valid;
                Pipe0Seed <= StartSeed;
                Pipe1Seed <= Pipe0Seed;
                Pipe2Seed <= Pipe1Seed;
                Pipe3Seed <= Pipe2Seed;
                Pipe4Seed <= Pipe3Seed;
                Pipe5Seed <= Pipe4Seed;

                if (Pipe5Valid) begin
                    if (Pipe5Seed) begin
                        // This is P1[m-1] recomputed from retained B history
                        // with the inactive (soon active) coefficient bank.
                        P1Previous <= Pipe5P1;
                        ActiveBank <= ~ActiveBank;
                        CoeffEpoch <= CoeffEpoch + 32'd1;
                        CommitPending <= 1'b0;
                        CommitDone <= 1'b1;
                    end else begin

                        P1Previous <= Pipe5P1;
                    end
                end
                if (Pipe6Valid) begin
                    OutData0 <= EvenQuant;
                    OutData1 <= OddQuant;
                    // CoeffEpoch cannot change while valid data remains.
                    // Capture it here instead of copying it through 7 stages.
                    OutEpoch <= CoeffEpoch;
                    OutSaturated0 <= EvenSaturated;
                    OutSaturated1 <= OddSaturated;
                end
            end

            if (CoeffValid && CoeffReady) begin
                if (CoeffIndex <= 6'd40)
                    CoeffBank[~ActiveBank][CoeffIndex] <= CoeffData;
                else
                    ConfigError <= 1'b1;
            end
            if (CommitValid && CommitReady)
                CommitPending <= 1'b1;
            if (ShiftValid && ShiftReady)
                OutputShift <= ShiftData;

            if (StateClearValid && StateClearReady) begin
                for (I = 0; I < BlockHist; I = I + 1) begin
                    AHist[I] <= 16'sd0;
                    BHist[I] <= 16'sd0;
                end
                P1Previous <= 42'sd0;
            end else if (AcceptBlock) begin
                for (I = BlockHist-1; I > 0; I = I - 1) begin
                    AHist[I] <= AHist[I-1];
                    BHist[I] <= BHist[I-1];
                end
                AHist[0] <= SData0;
                BHist[0] <= SData1;
            end

            if (ClearStatus)
                ConfigError <= 1'b0;
        end
    end
endmodule
