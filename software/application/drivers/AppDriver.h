#ifndef DIICT_APP_DRIVER_H
#define DIICT_APP_DRIVER_H

#include <stdint.h>

enum {
    AppId = 0x000, AppVersion = 0x004, AppControl = 0x008, AppStatus = 0x00c,
    AppChannel = 0x010, AppChannelConfig = 0x014, AppCoeffAddress = 0x018,
    AppCoeffData = 0x01c, AppCommand = 0x020, AppIrqStatus = 0x024,
    AppIrqEnable = 0x028, AppPeriod = 0x02c, AppLastFrame = 0x030,
    AppLastFlags = 0x034, AppSent = 0x044, AppPort = 0x048,
    AppSourceIp = 0x04c, AppDestinationIp = 0x050,
    AppSourceMacLow = 0x054, AppSourceMacHigh = 0x058,
    AppDestinationMacLow = 0x05c, AppDestinationMacHigh = 0x060,
    AppClockHz = 0x064, AppAdcError = 0x068, AppTestFrame = 0x06c,
    AppTestData = 0x070, AppResultData = 0x090, AppTestCommit = 0x0b0
};

uint32_t AppRead(uint32_t Offset);
void AppWrite(uint32_t Offset, uint32_t Value);
int AppWaitIdle(uint32_t Limit);
int AppLoadChannel(uint32_t Channel, uint32_t Segments, const int16_t *Coefficients);
int AppSetNetwork(uint32_t DestinationIp, uint32_t MacHigh, uint32_t MacLow, uint32_t Port);
int AppInject(uint32_t Frame, const int16_t Samples[8]);

#endif
