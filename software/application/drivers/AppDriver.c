#include "AppDriver.h"

#define APP_BASE UINT32_C(0x40020000)

uint32_t AppRead(uint32_t Offset)
{
    return *(volatile uint32_t *)(uintptr_t)(APP_BASE + Offset);
}

void AppWrite(uint32_t Offset, uint32_t Value)
{
    *(volatile uint32_t *)(uintptr_t)(APP_BASE + Offset) = Value;
}

int AppWaitIdle(uint32_t Limit)
{
    while (Limit-- != 0u) {
        if ((AppRead(AppStatus) & 2u) == 0u) {
            return 1;
        }
    }
    return 0;
}

int AppLoadChannel(uint32_t Channel, uint32_t Segments, const int16_t *Coefficients)
{
    static const uint8_t Taps[5] = {10, 10, 20, 40, 2};
    uint32_t Offset = 0;
    if (Channel >= 8u || Segments == 0u || Segments >= 32u ||
        (Channel >= 4u && (Segments & 24u) != 0u) ||
        (AppRead(AppControl) & 1u) != 0u || !AppWaitIdle(100000u)) {
        return 0;
    }
    AppWrite(AppChannel, Channel);
    AppWrite(AppChannelConfig, (Segments << 8) | 1u);
    for (uint32_t Segment = 0; Segment < 5u; Segment++) {
        if ((Segments & (1u << Segment)) == 0u) {
            continue;
        }
        for (uint32_t Index = 0; Index < Taps[Segment]; Index++) {
            AppWrite(AppCoeffAddress, (Segment << 6) | Index);
            AppWrite(AppCoeffData, (uint16_t)Coefficients[Offset++]);
        }
    }
    return 1;
}

int AppSetNetwork(uint32_t DestinationIp, uint32_t MacHigh, uint32_t MacLow, uint32_t Port)
{
    if (MacHigh >= 65536u || Port == 0u || Port >= 65536u ||
        (AppRead(AppControl) & 1u) != 0u || !AppWaitIdle(100000u)) {
        return 0;
    }
    AppWrite(AppDestinationIp, DestinationIp);
    AppWrite(AppDestinationMacHigh, MacHigh);
    AppWrite(AppDestinationMacLow, MacLow);
    AppWrite(AppPort, Port);
    AppWrite(AppCommand, 4u);
    return AppWaitIdle(100000u);
}

int AppInject(uint32_t Frame, const int16_t Samples[8])
{
    if ((AppRead(AppControl) & 3u) != 3u || (AppRead(AppStatus) & 32u) != 0u) {
        return 0;
    }
    AppWrite(AppTestFrame, Frame);
    for (uint32_t Channel = 0; Channel < 8u; Channel++) {
        AppWrite(AppTestData + 4u * Channel, (uint16_t)Samples[Channel]);
    }
    AppWrite(AppTestCommit, 1u);
    return 1;
}
