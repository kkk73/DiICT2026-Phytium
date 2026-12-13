`timescale 1ns/1ps
`default_nettype none
`include "tools/verify/unit/application/AdcModel.svh"
module TbApplicationStream;
    logic Clk = 0, ResetN = 0, NetClk = 0, NetResetN = 0;
    wire RxClk = NetClk;
    logic RxValid = 0, RxError = 0;
    logic [7:0] RxData = 0;
    logic NetClockEnabled = 1;
    always #(125.0/18.0) Clk = !Clk; // 72 MHz nominal
    always #4 if (NetClockEnabled) NetClk = !NetClk;
    `include "tools/verify/unit/application/AxiRegisterSignals.svh"
    logic [15:0] AdcData;
    logic AdcBusy, AdcFirst, AdcCsN, AdcReadN, AdcConvst, AdcReset, Irq, NetTxValid;
    logic [7:0] NetTxData;
    logic [31:0] Value;
    int AcceptedGroups = 0, ReturnedGroups = 0;
    int Cycles = 0, LastTrigger = 0, TriggerCount = 0, MaxComputeCycles = 0;
    int InputCycle [0:4095];
    logic PreviousConvst = 0;
    bit RateCheck = 0;
    always @(posedge Clk) begin
        Cycles++;
        PreviousConvst <= AdcConvst;
        if (RateCheck && AdcConvst && !PreviousConvst) begin
            if (LastTrigger != 0 && Cycles-LastTrigger != 360)
                $fatal(1, "ADC sampling interval changed: %0d", Cycles-LastTrigger);
            LastTrigger = Cycles;
            TriggerCount++;
        end
    end
    int Expected [0:4095][0:7];
    int Coefficients [0:7][0:81];
    int History [0:7][0:81];
    int ExpectedFrame [0:4095];
    logic [7:0] ExpectedSaturated [0:4095];
    integer GoldenFile;
    string GoldenPath;
    ApplicationStream Dut (
        /* verilator lint_off PINCONNECTEMPTY */
        .SdClk(), .SdCsN(), .SdMosi(), .SdMiso(1'b1),
        /* verilator lint_on PINCONNECTEMPTY */
        .ACLK(Clk), .ARESETn(ResetN),
        .SAwValid, .SAwReady, .SAwAddr, .SAwSize, .SAwBurst, .SAwLen,
        .SWValid, .SWReady, .SWData, .SWLast, .SBValid, .SBReady, .SBResp,
        .SArValid, .SArReady, .SArAddr, .SArSize, .SArBurst, .SArLen,
        .SRValid, .SRReady, .SRData, .SRResp, .SRLast,
        .RxClk, .RxResetN(NetResetN), .RxValid, .RxError, .RxData,
        .NetClk, .NetResetN, .AdcData, .AdcBusy, .AdcFirst,
        .AdcCsN, .AdcReadN, .AdcConvst, .AdcReset,
        .TxValid(NetTxValid), .TxData(NetTxData), .Irq
    );
    AdcModel #(.SquareMode(1), .DataDelayNs(10.0), .FirstDelayNs(9.0)) Model (
        .Clk, .ResetN, .Convst(AdcConvst), .AdcReset,
        .CsN(AdcCsN), .ReadN(AdcReadN), .SuppressBusy(1'b0), .WrongFirst(1'b0),
        .Busy(AdcBusy), .Data(AdcData), .First(AdcFirst));
    `include "tools/verify/unit/application/AxiRegisterTasks.svh"
    `include "tools/verify/unit/application/NetworkCapture.svh"
    `include "tools/verify/unit/application/NetworkInput.svh"

    always @(posedge Clk) begin
        if (ResetN && Dut.InputValid && Dut.InputReady) begin
            if (AcceptedGroups >= 4096) $fatal(1, "stream scoreboard full");
            InputCycle[AcceptedGroups] = Cycles;
            ExpectedFrame[AcceptedGroups] = int'(Dut.InputFrame);
            ExpectedSaturated[AcceptedGroups] = 0;
            for (int Channel = 0; Channel < 8; Channel++) begin
                longint signed Sum, Rounded;
                for (int Tap = 81; Tap > 0; Tap--) History[Channel][Tap] = History[Channel][Tap-1];
                History[Channel][0] = int'(Dut.InputData[Channel]);
                Sum = 0;
                for (int Tap = 0; Tap < 82; Tap++)
                    Sum += 64'(History[Channel][Tap]) * 64'(Coefficients[Channel][Tap]);
                Rounded = Sum < 0 ? -((-Sum+16384) >>> 15) : (Sum+16384) >>> 15;
                Expected[AcceptedGroups][Channel] = int'(Rounded < -32768 ? -32768 : Rounded > 32767 ? 32767 : Rounded);
                ExpectedSaturated[AcceptedGroups][Channel] = Rounded < -32768 || Rounded > 32767;
            end
            AcceptedGroups++;
        end
        if (ResetN && Dut.ResultValid && Dut.ResultReady) begin
            if (Dut.ResultChannels != 8'hff) $fatal(1, "Configured channel mask mismatch");
            if (ReturnedGroups >= AcceptedGroups || int'(Dut.ResultFrame) != ExpectedFrame[ReturnedGroups])
                $fatal(1, "Result frame mismatch");
            if (Dut.ResultSaturated != ExpectedSaturated[ReturnedGroups]) $fatal(1, "Saturation flags mismatch");
            $fwrite(GoldenFile, "%0d,%0d,%0d", Dut.ResultFrame, Dut.ResultChannels, ExpectedSaturated[ReturnedGroups]);
            for (int Channel = 0; Channel < 8; Channel++) begin
                if (int'(Dut.Results[Channel]) != Expected[ReturnedGroups][Channel])
                    $fatal(1, "FIR result mismatch group=%0d ch=%0d actual=%0d expected=%0d", ReturnedGroups, Channel, Dut.Results[Channel], Expected[ReturnedGroups][Channel]);
                $fwrite(GoldenFile, ",%0d", Expected[ReturnedGroups][Channel]);
            end
            $fwrite(GoldenFile, "\n");
            $fflush(GoldenFile);
            if (RateCheck) begin
                if (Cycles-InputCycle[ReturnedGroups] >= 360)
                    $fatal(1, "ADC/FIR missed 200 ksample/s interval");
                if (Cycles-InputCycle[ReturnedGroups] > MaxComputeCycles)
                    MaxComputeCycles = Cycles-InputCycle[ReturnedGroups];
            end
            ReturnedGroups++;
        end
    end

    initial begin
        if (!$value$plusargs("GoldenFile=%s", GoldenPath)) $fatal(1, "GoldenFile argument required");
        GoldenFile = $fopen(GoldenPath, "w");
        for (int Channel = 0; Channel < 8; Channel++)
            for (int Tap = 0; Tap < 82; Tap++) begin
                Coefficients[Channel][Tap] = 0;
                History[Channel][Tap] = 0;
            end
        repeat (8) @(negedge Clk); ResetN = 1; NetResetN = 1;
        repeat (30) @(negedge Clk);
        ReadReg(0, Value);
        if (Value != 32'h41505031) $fatal(1, "Wrong application ID");
        begin
            string Request;
            Request = "@42 *IDN?\n";
            SendInput(Request);
            do ReadReg(16'h0140, Value); while (!Value[0]);
            if (Value[15:8] != 8'(Request.len())) $fatal(1, "RX/AXI command length");
            for (int Index = 0; Index < Request.len(); Index++) begin
                WriteReg(16'h0144, 32'(Index));
                ReadReg(16'h0148, Value);
                if (Value != 32'(Request.getc(Index))) $fatal(1, "RX/AXI command data");
            end
            WriteReg(16'h014c, 1);
            $display("PASS APPLICATION_RX_AXIMAILBOX no CPU, UDP input and AXI readback");
        end
        WriteReg(0, 0, 2'b10);
        ReadReg(16'h00fc, Value, 2'b10);
        WriteReg(16'h0008, 1, 2'b10); // 未配置完整时不能启动。
        WriteReg(16'h0024, 3);
        for (int Channel = 0; Channel < 8; Channel++) begin
            int Offset;
            WriteReg(16'h0010, 32'(Channel));
            WriteReg(16'h0014, Channel < 4 ? 32'h1f01 : 32'h0701);
            Offset = 0;
            for (int Segment = 0; Segment < (Channel < 4 ? 5 : 3); Segment++) begin
                int Taps;
                Taps = Segment < 2 ? 10 : Segment == 2 ? 20 : Segment == 3 ? 40 : 2;
                for (int Tap = 0; Tap < Taps; Tap++) begin
                    int Coefficient;
                    Coefficient = (Offset + Tap) == 0 ? 16384 : ((Offset + Tap) % 7 == 0 ? 101 : -53);
                    Coefficients[Channel][Offset+Tap] = Coefficient;
                    WriteReg(16'h0018, 32'(Segment*64+Tap));
                    WriteReg(16'h001c, {16'd0,16'(Coefficient)});
                end
                Offset += Taps;
            end
        end
        WriteReg(16'h0050, 32'hc0a80063);
        WriteReg(16'h005c, 32'h33445566);
        WriteReg(16'h0060, 32'h0222);
        WriteReg(16'h0020, 4);
        WaitIdle();
        WriteReg(16'h0028, 3);
        WriteReg(16'h0008, 1);
        WriteReg(16'h0014, 0, 2'b10); // 正在运行时拒绝配置，但后续访问可以继续。
        RateCheck = 1;
        wait (ReturnedGroups >= 2048);
        RateCheck = 0;
        $display("PERF_APP_RATE groups=%0d triggers=%0d interval_cycles=360 clock_hz=72000000 max_fir_cycles=%0d", ReturnedGroups, TriggerCount, MaxComputeCycles);
        WriteReg(16'h0008, 0);
        WaitIdle();
        if (AcceptedGroups != ReturnedGroups || CapturedFrames != ReturnedGroups)
            $fatal(1, "Acquisition/FIR/network counts disagree");
        ReadReg(16'h0068, Value);
        if (Value != 0) $fatal(1, "ADC failed normal operation %h", Value);
        if (!Irq) $fatal(1, "Application interrupt missing");
        WriteReg(16'h0024, 3);
        if (Irq) $fatal(1, "W1C interrupt did not clear");

        // 停止网口时钟，让整组 FIFO 填满；ADC 保留已发布组并锁存错误。
        @(negedge NetClk); NetClockEnabled = 0;
        WriteReg(16'h0008, 1);
        repeat (14000) @(negedge Clk);
        ReadReg(16'h0068, Value);
        if (!Value[0]) $fatal(1, "No error after network FIFO filled");
        WriteReg(16'h0008, 0);
        NetClockEnabled = 1;
        WaitIdle();
        WriteReg(16'h0020, 2);
        ReadReg(16'h0068, Value);
        if (Value != 0) $fatal(1, "ADC recovery failed");
        if (AcceptedGroups != ReturnedGroups || CapturedFrames != ReturnedGroups)
            $fatal(1, "Drain lost a previously accepted group");

        // 显式清历史，装载高增益系数，再通过软件测试入口覆盖正负饱和。
        WaitIdle();
        for (int Channel = 0; Channel < 8; Channel++) begin
            int Offset;
            WriteReg(16'h0010, 32'(Channel));
            WriteReg(16'h0020, 1);
            for (int Tap = 0; Tap < 82; Tap++) begin
                History[Channel][Tap] = 0;
                Coefficients[Channel][Tap] = 0;
            end
            Offset = 0;
            for (int Segment = 0; Segment < (Channel < 4 ? 5 : 3); Segment++) begin
                int Taps;
                Taps = Segment < 2 ? 10 : Segment == 2 ? 20 : Segment == 3 ? 40 : 2;
                for (int Tap = 0; Tap < Taps; Tap++) begin
                    Coefficients[Channel][Offset+Tap] = 32767;
                    WriteReg(16'h0018, 32'(Segment*64+Tap));
                    WriteReg(16'h001c, 32767);
                end
                Offset += Taps;
            end
        end
        WriteReg(16'h0008, 3);
        for (int Frame = 0; Frame < 128; Frame++) begin
            do ReadReg(16'h000c, Value); while (Value[5]); // 等待上一次注入被调度器接收。
            WriteReg(16'h006c, 32'(1000+Frame));
            for (int Channel = 0; Channel < 8; Channel++)
                WriteReg(16'(16'h0070 + 4*Channel), Frame < 32 ? 32767 : 32768);
            WriteReg(16'h00b0, 1);
        end
        WriteReg(16'h0008, 2);
        WaitIdle();
        if (AcceptedGroups != ReturnedGroups || CapturedFrames != ReturnedGroups)
            $fatal(1, "Injected stream did not drain");
        for (int Offset = 'h38; Offset <= 'h40; Offset += 4) begin
            ReadReg(16'(Offset), Value);
            if (Value != 0) $fatal(1, "Removed application counter must read zero");
        end
        ReadReg(16'h00b4, Value);
        if (Value != 0) $fatal(1, "Removed wait counter must read zero");
        $fclose(CaptureFile); $fclose(GoldenFile);
        $display("PASS APPLICATION_STREAM groups=%0d bit-exact FIR, physical ADC model, AXI commands, CDC, overflow stop and drain", ReturnedGroups);
        $finish;
    end
    initial begin #20000000; $fatal(1, "Application stream timeout"); end
endmodule
`default_nettype wire
