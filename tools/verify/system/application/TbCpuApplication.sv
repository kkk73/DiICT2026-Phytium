`timescale 1ns/1ps
`default_nettype none
`include "tools/verify/unit/application/AdcModel.svh"
`include "tools/verify/unit/application/SdCardModel.svh"
module TbCpuApplication #(
    parameter bit BootMode=0,
    parameter bit SdMode=0,
    parameter int SdFault=0,
    parameter bit SdRestart=0,
    parameter int SdExpectedError=0,
    parameter bit RejectBoot=0,
    parameter string ProgramImage = "workspace/application/firmware/ApplicationTest.hex"
);
    logic ACLK = 0, ARESETn = 0, NetClk = 0, NetResetN = 0;
    always #7 ACLK = !ACLK;
    always #4 NetClk = !NetClk;
    logic SdClk, SdCsN, SdMosi, SdMiso;
    logic CpuResetN = 1;
    integer SdBlocksRead, SdInitialisations;
    if (SdMode) begin : GSdCard
        SdCardModel #(.Fault(SdFault)) Card (.ResetN(ARESETn), .SdClk, .SdCsN, .SdMosi, .SdMiso);
        assign SdBlocksRead = Card.BlocksRead;
        assign SdInitialisations = Card.Initialisations;
    end else begin : GNoCard
        assign SdMiso = 1'b1;
        assign SdBlocksRead = 0;
        assign SdInitialisations = 0;
    end
    logic [15:0] AdcData;
    logic AdcBusy, AdcFirst, AdcCsN, AdcReadN, AdcConvst, AdcReset;
    logic NetTxValid, UartTxPin, Lockup, BusError;
    logic [7:0] NetTxData;
    logic [31:0] Mailbox;
    int AcquireMode = 0;
    CpuSystem #(.ProgramHex(ProgramImage), .SdBootEnable(SdMode)) Dut (
        .SdClk, .SdCsN, .SdMosi, .SdMiso,
        .ACLK, .ARESETn, .CpuResetN, .UartRxPin(1'b1), .UartTxPin,
        .RxClk(1'b0), .RxResetN(1'b0), .RxValid(1'b0), .RxError(1'b0), .RxData(8'd0),
        .NetClk, .NetResetN, .AdcData, .AdcBusy, .AdcFirst,
        .AdcCsN, .AdcReadN, .AdcConvst, .AdcReset, .NetTxValid, .NetTxData,
        .DebugMailbox(Mailbox), .DebugLockup(Lockup), .DebugBusError(BusError)
    );
    AdcModel Model (.Clk(ACLK), .ResetN(ARESETn), .Convst(AdcConvst), .AdcReset,
        .CsN(AdcCsN), .ReadN(AdcReadN), .SuppressBusy(1'b0), .WrongFirst(1'b0),
        .Busy(AdcBusy), .Data(AdcData), .First(AdcFirst));
    `include "tools/verify/unit/application/NetworkCapture.svh"
    integer GoldenFile;
    string GoldenPath;
    int ResultCount = 0;
    int SysTickVectorReads = 0;
    int History [0:7][0:81];
    initial begin
        if ($value$plusargs("AcquireMode=%d", AcquireMode)) begin end
        if (!$value$plusargs("GoldenFile=%s", GoldenPath)) $fatal(1, "GoldenFile argument required");
        GoldenFile = $fopen(GoldenPath, "w");
        for (int Channel = 0; Channel < 8; Channel++)
            for (int Tap = 0; Tap < 82; Tap++) History[Channel][Tap] = 0;
    end
    always @(posedge ACLK) begin
        if (ARESETn && Dut.Htrans[1] && Dut.Hready && !Dut.Hwrite && Dut.Haddr == 32'h3c)
            SysTickVectorReads++;
        if (ARESETn && (Lockup || BusError))
            $fatal(1, "M0 lockup or AXI error mailbox=%h PC=%h HADDR=%h HSIZE=%0d HRESP=%b",
                   Mailbox, Dut.VisPc, Dut.Haddr, Dut.Hsize, Dut.Hresp);
        if (ARESETn && Dut.USoc.UApplication.ResultValid && Dut.USoc.UApplication.ResultReady) begin
            $fwrite(GoldenFile, "%0d", Dut.USoc.UApplication.ResultFrame);
            for (int Channel = 0; Channel < 8; Channel++) begin
                longint signed Sum, Rounded;
                int Sample, Length, Coefficient;
                if (AcquireMode != 0) begin
                    Sample = 2000 + int'(Dut.USoc.UApplication.ResultFrame)*14 - Channel*600;
                    Length = Channel < 4 ? 82 : 40;
                    Coefficient = 32768 / Length;
                end else begin
                    Sample = 200 + int'(Dut.USoc.UApplication.ResultFrame)*20 - Channel*40;
                    Length = 1;
                    Coefficient = 16384;
                end
                for (int Tap = 81; Tap > 0; Tap--) History[Channel][Tap] = History[Channel][Tap-1];
                History[Channel][0] = Sample;
                Sum = 0;
                for (int Tap = 0; Tap < Length; Tap++) Sum += 64'(History[Channel][Tap]) * 64'(Coefficient);
                Rounded = Sum < 0 ? -((-Sum+16384) >>> 15) : (Sum+16384) >>> 15;
                if (int'(Dut.USoc.UApplication.Results[Channel]) != Rounded)
                    $fatal(1, "CPU-configured FIR result mismatch ch=%0d", Channel);
                $fwrite(GoldenFile, ",%0d", Rounded);
            end
            $fwrite(GoldenFile, "\n"); $fflush(GoldenFile);
            ResultCount++;
        end
    end
    initial begin
        repeat (8) @(negedge ACLK);
        ARESETn = 1; NetResetN = 1;
        if (SdExpectedError != 0) begin
            wait (Mailbox[31:8] == 24'h534445);
            if (Mailbox[7:0] != 8'(SdExpectedError)) $fatal(1,"SD error %h expected %0d",Mailbox,SdExpectedError);
            repeat (1000) @(negedge ACLK);
            if (ResultCount != 0 || Dut.USoc.UApplication.Run) $fatal(1,"invalid SD application started");
            $display("PASS SD_BOOT_REJECT error=%0d",SdExpectedError);
            $finish;
        end
        if (RejectBoot) begin
            wait (Mailbox == 32'h424f4f45);
            repeat (2000) @(negedge ACLK);
            if (ResultCount != 0 || !AdcConvst || Dut.USoc.UApplication.Run) $fatal(1,"invalid application started");
            $display("PASS BOOT_REJECT CRC failure prevents application execution");
            $finish;
        end
        if (AcquireMode != 0) begin
            // 等到至少两次SysTick，再选择结果和已发包数相等的时刻结束。
            wait (Mailbox == 32'h41505052 && CapturedFirFrames >= 64 &&
                  (!BootMode || SysTickVectorReads >= 2) && ResultCount == CapturedFirFrames);
        end else begin
            for (int Pass = 0; Pass <= int'(SdRestart); Pass++) begin
                wait ((Mailbox == 32'h4150504b && ResultCount >= 16*(Pass+1)) || Mailbox == 32'h41505045);
                if (Mailbox != 32'h4150504b || CapturedFirFrames != 16*(Pass+1) || ResultCount != 16*(Pass+1))
                    $fatal(1, "M0 application test failed mailbox=%h packets=%0d", Mailbox, CapturedFrames);
                if (SdRestart && Pass == 0) begin
                    @(negedge ACLK); CpuResetN = 0;
                    repeat (32) @(negedge ACLK);
                    CpuResetN = 1;
                end
            end
        end
        if (BootMode && CapturedLogFrames == 0) $fatal(1,"boot network log missing");
        if (BootMode && AcquireMode != 0 && SysTickVectorReads == 0)
            $fatal(1,"boot SysTick vector forwarding missing");
        if (SdMode) begin
            if (SdBlocksRead < 2 || SdInitialisations != 1+int'(SdRestart))
                $fatal(1,"SD read/restart count mismatch");
            $display("SD_BOOT_CHECK initialisations=%0d blocks=%0d restarts=%0d",SdInitialisations,SdBlocksRead,SdRestart);
        end
        if (BootMode) $display("BOOT_CHECK logs=%0d systick_vectors=%0d", CapturedLogFrames, SysTickVectorReads);
        $fclose(CaptureFile); $fclose(GoldenFile);
        $display("PASS CPU_APPLICATION mode=%0d packets=%0d real M0+C, configuration, eight FIR channels and UDP", AcquireMode, CapturedFrames);
        $finish;
    end
    initial begin #400000000; $fatal(1, "CPU application timeout mailbox=%h", Mailbox); end
endmodule
`default_nettype wire
