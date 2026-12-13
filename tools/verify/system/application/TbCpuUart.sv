`timescale 1ns/1ps
`default_nettype none

module TbCpuUart #(
    parameter string UartImage = "workspace/application/firmware/Uart.hex"
);
    logic          ACLK = 1'b0, ARESETn = 1'b0;
    logic          UartTxPin;
    logic   [31:0] MailboxValue;
    logic          Lockup, BusError;
    localparam int BitCycles = 16; // firmware programs BAUD_DIV=0
    localparam string Expected = "M0 UART\n";
    localparam int ExpectedLen = 8;

    always #5 ACLK = ~ACLK;
    CpuSystem #(.ProgramHex(UartImage)) Dut (
        /* verilator lint_off PINCONNECTEMPTY */
        .SdClk(), .SdCsN(), .SdMosi(), .SdMiso(1'b1),
        /* verilator lint_on PINCONNECTEMPTY */
        .ACLK(ACLK), .ARESETn(ARESETn),
        .RxClk(1'b0), .RxResetN(1'b0), .RxValid(1'b0), .RxError(1'b0), .RxData(8'd0),
        .CpuResetN(1'b1), .NetClk(ACLK), .NetResetN(ARESETn),
        .AdcData(16'd0), .AdcBusy(1'b0), .AdcFirst(1'b0),
        .AdcCsN(), .AdcReadN(), .AdcConvst(), .AdcReset(), .NetTxValid(), .NetTxData(),
        .UartRxPin(1'b1),
        .DebugMailbox(MailboxValue),
        .DebugLockup(Lockup), .DebugBusError(BusError), .UartTxPin(UartTxPin)
    );

    integer        Errors = 0;
    integer        Decoded = 0;
    logic   [7:0]  Received;

    task automatic Fail(input string Message);
        begin Errors = Errors + 1; $display("[FAIL] %s", Message); end
    endtask

    task automatic ReceiveByte(output logic [7:0] Value);
        integer        I;
        begin
            @(negedge UartTxPin);
            repeat (BitCycles / 2) @(posedge ACLK);
            if (UartTxPin !== 1'b0) Fail("UART start bit");
            Value = 8'd0;
            for (I = 0; I < 8; I = I + 1) begin
                repeat (BitCycles) @(posedge ACLK);
                Value[I] = UartTxPin;
            end
            repeat (BitCycles) @(posedge ACLK);
            if (UartTxPin !== 1'b1) Fail("UART stop bit");
        end
    endtask

    initial begin : ResetAndDecode
        integer        I;
        repeat (8) @(posedge ACLK);
        @(negedge ACLK); ARESETn = 1'b1;
        for (I = 0; I < ExpectedLen; I = I + 1) begin
            ReceiveByte(Received);
            if (Received !== Expected[I])
                Fail($sformatf("UART byte %0d expected 0x%02x got 0x%02x",
                               I, Expected[I], Received));
            else
                $display("[UART] byte[%0d]=0x%02x", I, Received);
            Decoded = Decoded + 1;
        end
        if (Errors != 0)
            $fatal(1, "Cortex-M0 UART TX smoke failures=%0d decoded=%0d", Errors, Decoded);
        $display("[PASS] Cortex-M0 UART TX smoke decoded %0d bytes", Decoded);
        $finish;
    end

    initial begin
        repeat (200000) @(posedge ACLK);
        $fatal(1, "UART smoke timeout decoded=%0d errors=%0d txd=%b",
               Decoded, Errors, UartTxPin);
    end

    always @(posedge ACLK) begin
        if (Lockup) $fatal(1, "Cortex-M0 LOCKUP during UART smoke");
        if (BusError) $fatal(1, "Cortex-M0 bus error during UART smoke");
    end
endmodule

`default_nettype wire
