`timescale 1ns/1ps
`default_nettype none
`include "tools/verify/unit/application/AdcModel.svh"
`include "tools/verify/unit/application/SdCardModel.svh"
module TbCpuConsole #(
    parameter bit SdMode = 0
);
    logic ACLK = 0, ARESETn = 0, NetClk = 0, NetResetN = 0;
    logic RxClk = 0, RxResetN = 0, RxValid = 0, RxError = 0;
    logic [7:0] RxData = 0;
    always #(125.0/18.0) ACLK = !ACLK; // 72 MHz
    always #4 NetClk = !NetClk;
    always #5 RxClk = !RxClk;
    logic SdClk, SdCsN, SdMosi, SdMiso, UartTxPin;
    logic CpuResetN = 1;
    logic [15:0] AdcData;
    logic WrongFirst = 0;
    logic AdcBusy, AdcFirst, AdcCsN, AdcReadN, AdcConvst, AdcReset;
    logic NetTxValid, Lockup, BusError;
    logic [7:0] NetTxData;
    logic [31:0] Mailbox;
    if (SdMode) begin : GSd
        SdCardModel #(.ImageBytes(393728)) Card (.ResetN(ARESETn), .SdClk, .SdCsN, .SdMosi, .SdMiso);
    end else begin : GNoCard
        assign SdMiso = 1'b1;
    end
    CpuSystem #(.SdBootEnable(SdMode), .ProgramHex(SdMode ? "workspace/application/firmware/SdBoot.hex" : "workspace/application/firmware/BootControl.hex")) Dut (
        .ACLK, .ARESETn, .CpuResetN, .SdClk, .SdCsN, .SdMosi, .SdMiso,
        .RxClk, .RxResetN, .RxValid, .RxError, .RxData,
        .NetClk, .NetResetN, .AdcData, .AdcBusy, .AdcFirst,
        .AdcCsN, .AdcReadN, .AdcConvst, .AdcReset, .NetTxValid, .NetTxData,
        .UartRxPin(1'b1), .UartTxPin,
        .DebugMailbox(Mailbox), .DebugLockup(Lockup), .DebugBusError(BusError)
    );
    AdcModel #(.SquareMode(1), .DataDelayNs(10.0), .FirstDelayNs(9.0)) Model (.Clk(ACLK), .ResetN(ARESETn), .Convst(AdcConvst), .AdcReset,
        .CsN(AdcCsN), .ReadN(AdcReadN), .SuppressBusy(1'b0), .WrongFirst,
        .Busy(AdcBusy), .Data(AdcData), .First(AdcFirst));
    `include "tools/verify/unit/application/NetworkInput.svh"
    `include "tools/verify/unit/application/NetworkCapture.svh"
    int WireIndex = 0, TextLength = 0, Responses = 0, RecoveryBase = 0;
    logic [31:0] WireMagic = 0;
    string Line = "", Response = "";
    always @(posedge NetClk) begin
        if (NetResetN && NetTxValid) begin
            if (WireIndex >= 50 && WireIndex <= 53) WireMagic = {WireMagic[23:0], NetTxData};
            if (WireIndex == 58) TextLength = int'(NetTxData);
            if (WireMagic == 32'h4c4f4731 && WireIndex >= 62 && WireIndex < 62 + TextLength) begin
                if (NetTxData == 10) begin
                    if (Line.len() > 0 && Line.getc(0) == 8'h40) begin
                        Response = Line;
                        Responses++;
                        $display("CONTROL_REPLY %s", Response);
                        $fflush();
                    end
                    Line = "";
                end else Line = {Line, string'(NetTxData)};
            end
            WireIndex++;
        end else WireIndex = 0;
    end
    always @(posedge ACLK) if (ARESETn && (Lockup || BusError))
        $fatal(1,"console CPU error mailbox=%h pc=%h address=%h", Mailbox, Dut.VisPc, Dut.Haddr);
    task automatic Exchange(input string Request, input string Expected);
        int Before;
        Before = Responses;
        SendInput({Request, "\n"});
        wait (Responses > Before);
        if (Response.len() < Expected.len() || Response.substr(0, Expected.len()-1) != Expected)
            $fatal(1, "request=%s response=%s expected=%s", Request, Response, Expected);
    endtask
    initial begin
        repeat (8) @(negedge ACLK); ARESETn = 1; NetResetN = 1; RxResetN = 1;
        wait (Mailbox == 32'h41505052);
        if (Dut.USoc.UApplication.Run) $fatal(1,"control app must initially wait for START");
        Exchange("@0 SYST:SEQ?", "@0 OK 0");
        Exchange("@1 *IDN?", "@1 OK DIICT,APP1");
        SendInput("@2 ACQ:START\n", 1);
        repeat (3000) @(negedge ACLK);
        if (Dut.USoc.UApplication.Run) $fatal(1,"bad FCS executed a command");
        Exchange("@2 CONF:BEGIN", "@2 OK");
        Exchange("@3 FIR:SEGM 0,16", "@3 OK");
        Exchange("@4 FIR:COEF 0,0,16384,0", "@4 OK");
        Exchange("@5 CONF:COMMIT", "@5 OK 2");
        Exchange("@5 CONF:COMMIT", "@5 OK 2");
        Exchange("@5 ACQ:START", "@5 ERR 1001");
        Exchange("@6 FIR:COEF? 0,0,1", "@6 OK 16384");
        Exchange("@7 TEST:FIR? 16", "@7 OK 0,PASS");
        Exchange("@8 TEST:DMA?", "@8 OK 0,PASS");
        Exchange("@9 TEST:RAM?", "@9 OK 0,PASS");
        Exchange("@10 ACQ:START", "@10 OK");
        wait (CapturedFirFrames >= 224);
        Exchange("@11 ADC:STAT?", "@11 OK 0,0,0");
        $display("PASS ADC_SQUARE_CPU sd=%0d 2 kHz V1 input before fault injection", SdMode);
        RecoveryBase = CapturedFirFrames;
        $display("ADC_FAULT_INJECT sd=%0d previously_received=%0d", SdMode, RecoveryBase);
        // 模拟换信号时一次FRSTDATA不符；现有RTL仍会锁存4并停采。
        // 真实M0必须仅用现有寄存器恢复，不使用系统复位或调试后门清错。
        @(negedge ACLK); WrongFirst = 1;
        wait (Dut.USoc.UApplication.AdcError == 4);
        @(negedge ACLK); WrongFirst = 0;
        // 使用故障前的实际数量，不用可能已经超过的绝对门槛。
        wait (CapturedFirFrames >= RecoveryBase + 64);
        if (Dut.USoc.UApplication.AdcError != 0)
            $fatal(1, "ADC error did not clear through firmware recovery");
        $display("PASS ADC_AUTO_RECOVERY sd=%0d new_frames=%0d sampling resumed without RESET", SdMode, CapturedFirFrames-RecoveryBase);
        Exchange("@12 CONF:BEGIN", "@12 ERR -221");
        Exchange("@13 ACQ:STOP", "@13 OK");
        if (Dut.USoc.UApplication.Run || Dut.USoc.UApplication.FirBusy || Dut.USoc.UApplication.AdcActive || Dut.USoc.UApplication.InjectValid) $fatal(1,"STOP response before drain");
        Exchange("@14 FIR:CLEAR 255", "@14 OK");
        Exchange("@15 SYST:STAT?", "@15 OK 0,");
        Exchange("@16 *CLS", "@16 OK");
        Exchange("@17 BAD?", "@17 ERR -113");
        Exchange("@18 SYST:ERR?", "@18 OK -113,");
        Exchange("@19 SYST:ERR?", "@19 OK 0,");
        Exchange("@20 ADC:STAT?", "@20 OK 0,4,");
        Exchange("@21 ACQ:START", "@21 OK");
        Exchange("@22 ACQ:START", "@22 OK");
        Exchange("@23 ACQ:STOP", "@23 OK");
        // 收到文字的LF后仍有Ethernet填充及FCS，等整帧结束再关闭抓取。
        wait (!NetTxValid);
        repeat (2) @(negedge NetClk);
        $fclose(CaptureFile);
        $display("PASS CPU_CONSOLE sd=%0d replies=%0d FIR/DMA/RAM/configuration/retry/errors/UDP", SdMode, Responses);
        $finish;
    end
    initial begin #600000000; $fatal(1,"console system timeout mailbox=%h pc=%h response=%s ready=%b send=%b req=%b ack=%b rxindex=%d", Mailbox, Dut.VisPc, Response, Dut.USoc.UApplication.UCommand.Ready, Dut.USoc.UApplication.UCommand.Sending, Dut.USoc.UApplication.UCommand.Request, Dut.USoc.UApplication.UCommand.Acknowledge, Dut.USoc.UApplication.UCommand.UReceiver.Index); end
endmodule
`default_nettype wire
