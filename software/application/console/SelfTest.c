#include "SelfTest.h"
#include "FirConfig.h"
#include "AppDriver.h"
#include "diict_dma.h"

static volatile uint32_t Source[64], Destination[64];
static int16_t History[8][82];
uint32_t TestFrame, TestChannel;
int32_t TestExpected, TestActual;

/* 仅检查专用256-byte缓冲，不破坏正在使用的程序数据和栈。 */
int TestRam(void)
{
    for (uint32_t Pass = 0; Pass < 4; Pass++) {
        for (uint32_t Index = 0; Index < 64; Index++) Source[Index] = (0x01020408u * (Index + 1)) ^ (0xffffffffu >> Pass);
        for (uint32_t Index = 0; Index < 64; Index++)
            if (Source[Index] != ((0x01020408u * (Index + 1)) ^ (0xffffffffu >> Pass))) return 0;
    }
    return 1;
}
int TestDma(void)
{
    if (!FirStopped()) return 0;
    for (uint32_t Index = 0; Index < 64; Index++) { Source[Index] = 0xa5012345u ^ (Index * 0x1020304u); Destination[Index] = 0; }
    uint32_t Status;
    if (!diict_dma_enable() || !dma_status_clear(0) ||
        !dma_direct_config(0, (uint32_t)(uintptr_t)Source, (uint32_t)(uintptr_t)Destination,
                           sizeof(Source), DMA_CFG_SRCINC | DMA_CFG_DSTINC) ||
        !diict_dma_start(0) || !diict_dma_wait(0, 100000u, &Status) || !(Status & DMA_DONE)) {
        (void)diict_dma_stop(0);
        return 0;
    }
    for (uint32_t Index = 0; Index < 64; Index++) if (Source[Index] != Destination[Index]) return 0;
    return 1;
}
static int32_t Quantize(int64_t Sum)
{
    int64_t Rounded = Sum < 0 ? -((-Sum + 16384) >> 15) : (Sum + 16384) >> 15;
    if (Rounded > 32767) return 32767;
    if (Rounded < -32768) return -32768;
    return (int32_t)Rounded;
}
int TestFir(uint32_t Frames)
{
    if (Frames < 16 || Frames > 256 || ConfigurationPending || !FirStopped()) return 0;
    if (!FirClear(255)) return 0;
    for (uint32_t Channel = 0; Channel < 8; Channel++)
        for (uint32_t Tap = 0; Tap < 82; Tap++) History[Channel][Tap] = 0;
    AppWrite(AppIrqEnable, 0);
    AppWrite(AppIrqStatus, 3);
    if (!FirStart(1)) return 0;
    uint32_t Lengths[8];
    for (uint32_t Channel = 0; Channel < 8; Channel++) Lengths[Channel] = FirLength(ActiveConfiguration.Channels[Channel].Segments);
    uint32_t Random = 0x61234567u;
    int Passed = 1;
    TestChannel = 0; TestExpected = 0; TestActual = 0;
    for (TestFrame = 0; TestFrame < Frames && Passed; TestFrame++) {
        int16_t Samples[8];
        for (uint32_t Channel = 0; Channel < 8; Channel++) {
            Random = Random * 1664525u + 1013904223u;
            if (TestFrame == 0) Samples[Channel] = 32767;
            else if (TestFrame < 8) Samples[Channel] = 0;
            else if (TestFrame < 16) Samples[Channel] = -32768;
            else Samples[Channel] = (int16_t)(Random >> 16);
        }
        AppWrite(AppIrqStatus, 3);
        if (!AppInject(0x80000000u + TestFrame, Samples)) { Passed = 0; break; }
        uint32_t Limit = 100000u;
        while ((AppRead(AppIrqStatus) & 3u) == 0 && Limit) Limit--;
        if (!Limit || (AppRead(AppIrqStatus) & 2u) || AppRead(AppLastFrame) != 0x80000000u + TestFrame) { Passed = 0; break; }
        uint32_t ExpectedFlags = 0;
        for (TestChannel = 0; TestChannel < 8; TestChannel++) {
            const FirChannel *Selected = &ActiveConfiguration.Channels[TestChannel];
            if (!Selected->Enabled) continue;
            for (uint32_t Tap = 81; Tap > 0; Tap--) History[TestChannel][Tap] = History[TestChannel][Tap - 1];
            History[TestChannel][0] = Samples[TestChannel];
            int64_t Sum = 0;
            for (uint32_t Tap = 0; Tap < Lengths[TestChannel]; Tap++)
                Sum += (int32_t)History[TestChannel][Tap] * (int32_t)Selected->Coefficients[Tap];
            int64_t Rounded = Sum < 0 ? -((-Sum + 16384) >> 15) : (Sum + 16384) >> 15;
            ExpectedFlags |= 1u << TestChannel;
            if (Rounded > 32767 || Rounded < -32768) ExpectedFlags |= 1u << (TestChannel + 8);
            TestExpected = Quantize(Sum);
            TestActual = (int32_t)AppRead(AppResultData + 4u * TestChannel);
            if (TestExpected != TestActual) { Passed = 0; break; }
        }
        if (!Passed) break;
        TestActual = (int32_t)AppRead(AppLastFlags);
        TestExpected = (int32_t)ExpectedFlags;
        // 通道号8表示比较的是通道/饱和位图，0～7表示样本数据。
        if (TestActual != TestExpected) { TestChannel = 8; Passed = 0; break; }
    }
    /* 无论成功失败都停下并排空，留下可继续配置的状态。自检会清历史。 */
    if (!FirStop()) return 0;
    AppWrite(AppControl, 0);
    AppWrite(AppIrqStatus, 3);
    if (!FirClear(255)) return 0;
    return Passed;
}
