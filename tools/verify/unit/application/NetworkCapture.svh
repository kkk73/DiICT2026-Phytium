// 每行一帧，包含前导码和 FCS。独立 Python 校验 IP/UDP 和 zlib CRC32。
    integer CaptureFile, CaptureBytes = 0, CapturedFrames = 0, GapCycles = 12;
    string CapturePath;
    logic [31:0] CaptureMagic=0;
    integer CapturedFirFrames=0, CapturedLogFrames=0;
    initial begin
        if (!$value$plusargs("CaptureFile=%s", CapturePath))
            $fatal(1, "CaptureFile argument required");
        CaptureFile = $fopen(CapturePath, "w");
        if (CaptureFile == 0) $fatal(1, "Cannot open packet capture");
    end
    always @(posedge NetClk) begin
        if (NetResetN) begin
            if (NetTxValid) begin
                if (CaptureBytes == 0 && GapCycles < 12) $fatal(1, "Ethernet IFG shorter than 12 bytes");
                GapCycles = 0;
                $fwrite(CaptureFile, "%02x", NetTxData);
                if(CaptureBytes>=50 && CaptureBytes<=53) CaptureMagic={CaptureMagic[23:0],NetTxData};
                CaptureBytes++;
            end else begin
                GapCycles++;
                if (CaptureBytes != 0) begin
                if (CaptureBytes != 82) $fatal(1, "Unexpected GMII frame length %0d", CaptureBytes);
                $fwrite(CaptureFile, "\n");
                $fflush(CaptureFile);
                CapturedFrames++;
                if(CaptureMagic==32'h46495231) CapturedFirFrames++;
                if(CaptureMagic==32'h4c4f4731) CapturedLogFrames++;
                CaptureBytes = 0;
                end
            end
        end
    end
