`timescale 1ns/1ps
`default_nettype none

module TbCpuIrq #(
    parameter string IrqImage = "workspace/application/firmware/Irq.hex"
);
    logic          ACLK = 1'b0, ARESETn = 1'b0;
    logic          UartTxPin;
    logic   [31:0] MailboxValue;
    logic          Lockup, BusError;
    localparam logic [31:0] IrqPass = 32'h49525150;
    localparam logic [31:0] IrqFail = 32'h49525146;

    always #5 ACLK = ~ACLK;

    CpuSystem #(.ProgramHex(IrqImage)) Dut (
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

    integer        Cycles;
    initial begin
        bit            Passed;
        Passed = 1'b0;
        repeat (8) @(posedge ACLK);
        @(negedge ACLK); ARESETn = 1'b1;
        for (Cycles = 0; Cycles < 300000; Cycles = Cycles + 1) begin
            @(posedge ACLK);
            if (MailboxValue === IrqPass) begin
                $display("[PASS] Cortex-M0 DMA IRQ smoke mailbox=0x%08x cycles=%0d",
                         MailboxValue, Cycles);
                Passed = 1'b1;
                break;
            end
            if (MailboxValue === IrqFail)
                $fatal(1, "Cortex-M0 DMA IRQ firmware reported failure at cycle %0d", Cycles);
            if (Lockup)
                $fatal(1, "Cortex-M0 LOCKUP during DMA IRQ smoke");
            if (BusError)
                $fatal(1, "Cortex-M0 bus error during DMA IRQ smoke");
        end
        if (!Passed)
            $fatal(1, "Cortex-M0 DMA IRQ smoke timeout mailbox=0x%08x", MailboxValue);
        $finish;
    end
endmodule

`default_nettype wire
